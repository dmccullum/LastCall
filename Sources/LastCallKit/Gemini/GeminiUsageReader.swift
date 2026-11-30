import Darwin
import Foundation

/// Asks the running Gemini agent servers for the user's quota: the one Gemini.app runs
/// (`agy`) and the one Antigravity.app runs (`language_server`).
///
/// Each running server writes `daemon/<name>.json` under `~/.gemini/antigravity` with its
/// process ID, loopback HTTP port and CSRF token. The reader posts `RetrieveUserQuotaSummary`
/// to each live one on 127.0.0.1. It reads no other files and sends nothing off this Mac.
public actor GeminiUsageReader {
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// `~/.gemini/antigravity`, shared by Gemini.app and Antigravity.app.
    public static var defaultHome: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".gemini", directoryHint: .isDirectory)
            .appending(path: "antigravity", directoryHint: .isDirectory)
    }

    static let quotaPath = "/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary"
    static let timeout: TimeInterval = 5

    private let home: URL
    private let fetch: Fetch
    private let executablePath: @Sendable (Int32) -> String?
    private let now: @Sendable () -> Date

    public init(
        home: URL = GeminiUsageReader.defaultHome,
        fetch: Fetch? = nil,
        executablePath: @escaping @Sendable (Int32) -> String? = GeminiUsageReader.executablePath,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.home = home
        self.fetch = fetch ?? Self.urlSessionFetch
        self.executablePath = executablePath
        self.now = now
    }

    /// The current quota, or nil when no server is running or none answers.
    ///
    /// When the servers report different quotas (they're signed in to different accounts),
    /// each group's name gets the app it came from, e.g. “Gemini Models · Antigravity”.
    public func read() async throws -> UsageSnapshot? {
        let fetchedAt = now()
        var readings: [(source: Source, groups: [UsageGroup])] = []
        var lastError: UsageError?
        for server in liveServers() {
            do {
                let data = try await quotaSummary(from: server)
                let groups = try Self.groups(from: data)
                if !readings.contains(where: { $0.groups == groups }) {
                    readings.append((server.source, groups))
                }
            } catch let error as UsageError {
                // A server that refuses the connection has quit since writing its file.
                if error != .network { lastError = error }
            }
        }
        guard !readings.isEmpty else {
            if let lastError { throw lastError }
            return nil
        }
        let groups = readings.count == 1
            ? readings[0].groups
            : readings.flatMap { reading in
                reading.groups.map { group in
                    var named = group
                    named.name = "\(group.name) · \(reading.source.title)"
                    return named
                }
            }
        return Self.snapshot(groups: groups, fetchedAt: fetchedAt)
    }

    // MARK: Servers

    enum Source: Int, Comparable {
        case geminiApp
        case antigravity
        case other

        init(executable: String) {
            if executable.contains("/Gemini.app/") {
                self = .geminiApp
            } else if executable.contains("/Antigravity.app/") {
                self = .antigravity
            } else {
                self = .other
            }
        }

        var title: String {
            switch self {
            case .geminiApp: "Gemini"
            case .antigravity: "Antigravity"
            case .other: "Other"
            }
        }

        static func < (lhs: Source, rhs: Source) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    struct Server: Equatable {
        var pid: Int32
        var httpPort: Int
        var csrfToken: String
        var source: Source
    }

    private struct DaemonFile: Decodable {
        var pid: Int32
        var httpPort: Int
        var csrfToken: String
    }

    /// Servers whose process is still running: Gemini.app's, then Antigravity.app's, then any other.
    func liveServers() -> [Server] {
        let folder = home.appending(path: "daemon", directoryHint: .isDirectory)
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            return []
        }
        let decoder = JSONDecoder()
        var found: [Server] = []
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let file = try? decoder.decode(DaemonFile.self, from: data),
                  file.pid > 0, (1...65535).contains(file.httpPort), !file.csrfToken.isEmpty,
                  !found.contains(where: { $0.pid == file.pid && $0.httpPort == file.httpPort }),
                  let path = executablePath(file.pid)
            else { continue }
            found.append(Server(pid: file.pid, httpPort: file.httpPort, csrfToken: file.csrfToken, source: Source(executable: path)))
        }
        // Stable: servers from the same app keep file-name order.
        return found.enumerated().sorted { ($0.element.source, $0.offset) < ($1.element.source, $1.offset) }.map(\.element)
    }

    private func quotaSummary(from server: Server) async throws -> Data {
        guard let url = URL(string: "http://127.0.0.1:\(server.httpPort)\(Self.quotaPath)") else {
            throw UsageError.network
        }
        var request = URLRequest(url: url, timeoutInterval: Self.timeout)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue(server.csrfToken, forHTTPHeaderField: "X-Codeium-Csrf-Token")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await fetch(request)
        } catch {
            throw UsageError.network
        }
        guard let http = response as? HTTPURLResponse else { throw UsageError.unreadableResponse }
        guard http.statusCode == 200 else { throw UsageError.server(status: http.statusCode) }
        return data
    }

    /// The executable of a running process, or nil when no process has that ID.
    public static let executablePath: @Sendable (Int32) -> String? = { pid in
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static let urlSessionFetch: Fetch = { request in
        let configuration = URLSessionConfiguration.ephemeral
        // Loopback only: never route through a system proxy.
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: request)
    }

    // MARK: Decoding

    /// A snapshot whose own 5-hour and weekly windows are the first group's, the Gemini models.
    public static func snapshot(groups: [UsageGroup], fetchedAt: Date) -> UsageSnapshot {
        UsageSnapshot(
            fiveHour: groups.first?.fiveHour,
            sevenDay: groups.first?.sevenDay,
            groups: groups,
            fetchedAt: fetchedAt
        )
    }

    /// Decodes a `RetrieveUserQuotaSummary` body. The `5h` bucket becomes the 5-hour window
    /// and `weekly` the weekly one; other buckets and groups with neither are dropped.
    /// After the first group, groups that haven't been used are dropped too, so the
    /// “Claude and GPT models” group appears only once one of those models has run.
    public static func groups(from data: Data) throws -> [UsageGroup] {
        let body: Body
        do {
            body = try JSONDecoder().decode(Body.self, from: data)
        } catch {
            throw UsageError.unreadableResponse
        }
        let groups = decodedGroups(body)
        return groups.enumerated().filter { $0.offset == 0 || !isUnused($0.element) }.map(\.element)
    }

    /// No window has started and none shows usage.
    static func isUnused(_ group: UsageGroup) -> Bool {
        [group.fiveHour, group.sevenDay].compactMap { $0 }.allSatisfy { $0.resetsAt == nil && $0.utilization == 0 }
    }

    private static func decodedGroups(_ body: Body) -> [UsageGroup] {
        (body.response?.groups ?? []).compactMap { raw -> UsageGroup? in
            var group = UsageGroup(name: raw.displayName ?? "Models")
            for bucket in raw.buckets ?? [] {
                switch bucket.window {
                case "5h": group.fiveHour = bucket.usageWindow
                case "weekly": group.sevenDay = bucket.usageWindow
                default: continue
                }
            }
            return group.fiveHour == nil && group.sevenDay == nil ? nil : group
        }
    }

    private struct Body: Decodable {
        var response: Summary?
    }

    private struct Summary: Decodable {
        var groups: [Group]?
    }

    private struct Group: Decodable {
        var displayName: String?
        var buckets: [Bucket]?
    }

    private struct Bucket: Decodable {
        var window: String?
        var remainingFraction: Double?
        var resetTime: String?

        /// Protobuf JSON leaves out zero values, so a bucket without `remainingFraction` has
        /// none left. A bucket without `resetTime` hasn't started a window yet.
        var usageWindow: UsageWindow {
            let remaining = min(max(remainingFraction ?? 0, 0), 1)
            return UsageWindow(utilization: (1 - remaining) * 100, resetsAt: resetTime.flatMap(ISODate.parse))
        }
    }
}
