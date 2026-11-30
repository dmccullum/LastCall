import Foundation
import Testing
@testable import LastCallKit

@Suite struct GeminiTests {
    let now = Date(timeIntervalSince1970: 1_795_000_000)

    // MARK: Fixtures

    /// Two groups as Google AI Pro reports them: Gemini with both windows, the third-party
    /// group with both windows but no reset times yet.
    let proBody = """
    {"response":{"groups":[
      {"displayName":"Gemini Models","buckets":[
        {"bucketId":"gemini-weekly","window":"weekly","remainingFraction":0.8,"resetTime":"2026-12-07T12:34:18Z"},
        {"bucketId":"gemini-5h","window":"5h","remainingFraction":0.25,"resetTime":"2026-11-30T17:34:18Z"}]},
      {"displayName":"Claude and GPT models","buckets":[
        {"bucketId":"3p-weekly","window":"weekly","remainingFraction":0.5},
        {"bucketId":"3p-5h","window":"5h","remainingFraction":1}]}],
     "description":"Within each group, models share a weekly limit and a 5-hour limit."}}
    """

    /// The free tier: weekly only.
    let freeBody = """
    {"response":{"groups":[
      {"displayName":"Gemini Models","buckets":[
        {"bucketId":"gemini-weekly","window":"weekly","remainingFraction":0.9,"resetTime":"2026-12-07T12:59:08Z"}]}]}}
    """

    private func makeHome(_ files: [String: String]) throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: "gemini-tests-" + UUID().uuidString, directoryHint: .isDirectory)
        let daemon = home.appending(path: "daemon", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: daemon, withIntermediateDirectories: true)
        for (name, contents) in files {
            try Data(contents.utf8).write(to: daemon.appending(path: name))
        }
        return home
    }

    private func daemon(pid: Int, port: Int, token: String = "secret") -> String {
        "{\"pid\":\(pid),\"httpsPort\":\(port + 1),\"httpPort\":\(port),\"lsVersion\":\"2.36.0\",\"csrfToken\":\"\(token)\"}"
    }

    private static let paths: [Int32: String] = [
        100: "/Applications/Gemini.app/Contents/Helpers/agy",
        200: "/Applications/Antigravity.app/Contents/Resources/bin/language_server",
        300: "/usr/local/bin/language_server"
    ]

    /// Answers by port: 1000 is Gemini.app, 2000 Antigravity.app. A missing body refuses the connection.
    private func reader(home: URL, bodies: [Int: String], status: Int = 200, seen: Recorder? = nil) -> GeminiUsageReader {
        GeminiUsageReader(
            home: home,
            fetch: { request in
                await seen?.record(request)
                guard let port = request.url?.port, let body = bodies[port] else { throw URLError(.cannotConnectToHost) }
                let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
                return (Data(body.utf8), response)
            },
            executablePath: { Self.paths[$0] },
            now: { now }
        )
    }

    actor Recorder {
        var requests: [URLRequest] = []
        func record(_ request: URLRequest) { requests.append(request) }
    }

    // MARK: Decoding

    @Test func decodesGroupsAndWindows() throws {
        let groups = try GeminiUsageReader.groups(from: Data(proBody.utf8))
        #expect(groups.map(\.name) == ["Gemini Models", "Claude and GPT models"])
        let gemini = try #require(groups.first)
        #expect(abs(gemini.fiveHour!.utilization - 75) < 0.001)
        #expect(gemini.fiveHour?.resetsAt == ISODate.parse("2026-11-30T17:34:18Z"))
        #expect(abs(gemini.sevenDay!.utilization - 20) < 0.001)
        #expect(groups[1].sevenDay?.resetsAt == nil)
        #expect(groups[1].fiveHour?.utilization == 0)
    }

    @Test func missingRemainingFractionMeansNoneLeft() throws {
        let body = """
        {"response":{"groups":[{"displayName":"Gemini Models","buckets":[{"window":"5h","resetTime":"2026-11-30T17:34:18Z"}]}]}}
        """
        let groups = try GeminiUsageReader.groups(from: Data(body.utf8))
        #expect(groups.first?.fiveHour?.utilization == 100)
    }

    @Test func dropsUnknownWindowsAndEmptyGroups() throws {
        let body = """
        {"response":{"groups":[
          {"displayName":"Daily","buckets":[{"window":"daily","remainingFraction":0.5}]},
          {"displayName":"Gemini Models","buckets":[{"window":"weekly","remainingFraction":0.5},{"window":"monthly","remainingFraction":0}]}]}}
        """
        let groups = try GeminiUsageReader.groups(from: Data(body.utf8))
        #expect(groups.map(\.name) == ["Gemini Models"])
        #expect(groups.first?.fiveHour == nil)
        #expect(groups.first?.sevenDay?.utilization == 50)
    }

    @Test func hidesUnusedGroupsAfterTheFirst() throws {
        let body = """
        {"response":{"groups":[
          {"displayName":"Gemini Models","buckets":[{"window":"weekly","remainingFraction":1},{"window":"5h","remainingFraction":1}]},
          {"displayName":"Claude and GPT models","buckets":[{"window":"weekly","remainingFraction":1},{"window":"5h","remainingFraction":1}]},
          {"displayName":"Started","buckets":[{"window":"5h","remainingFraction":1,"resetTime":"2026-11-30T17:34:18Z"}]}]}}
        """
        let groups = try GeminiUsageReader.groups(from: Data(body.utf8))
        // The first group stays even unused; a group whose window has started stays at 0%.
        #expect(groups.map(\.name) == ["Gemini Models", "Started"])
    }

    @Test func unreadableBodyThrows() {
        #expect(throws: UsageError.unreadableResponse) { try GeminiUsageReader.groups(from: Data("not json".utf8)) }
    }

    @Test func snapshotTakesTheFirstGroupsWindows() throws {
        let groups = try GeminiUsageReader.groups(from: Data(proBody.utf8))
        let snapshot = GeminiUsageReader.snapshot(groups: groups, fetchedAt: now)
        #expect(abs(snapshot.fiveHour!.utilization - 75) < 0.001)
        // Gemini's weekly window (20%), though the third-party one (50%) is higher.
        #expect(abs(snapshot.sevenDay!.utilization - 20) < 0.001)
        #expect(snapshot.groups == groups)
    }

    // MARK: Servers

    @Test func skipsDeadAndMalformedServersAndOrdersByApp() async throws {
        let home = try makeHome([
            "hub_a.json": daemon(pid: 300, port: 3000),
            "hub_b.json": daemon(pid: 200, port: 2000),
            "hub_c.json": daemon(pid: 100, port: 1000),
            "hub_d.json": daemon(pid: 999, port: 4000),
            "hub_e.json": "{\"pid\":200}",
            "notes.txt": daemon(pid: 100, port: 5000)
        ])
        let servers = await GeminiUsageReader(home: home, executablePath: { Self.paths[$0] }).liveServers()
        #expect(servers.map(\.httpPort) == [1000, 2000, 3000])
        #expect(servers.map(\.source) == [.geminiApp, .antigravity, .other])
    }

    @Test func noServersReadsNil() async throws {
        let home = try makeHome([:])
        #expect(try await reader(home: home, bodies: [:]).read() == nil)
    }

    @Test func refusedConnectionsReadNil() async throws {
        let home = try makeHome(["hub.json": daemon(pid: 200, port: 2000)])
        #expect(try await reader(home: home, bodies: [:]).read() == nil)
    }

    @Test func sendsTheTokenToLoopbackOnly() async throws {
        let home = try makeHome(["hub.json": daemon(pid: 200, port: 2000, token: "abc123")])
        let recorder = Recorder()
        _ = try await reader(home: home, bodies: [2000: freeBody], seen: recorder).read()
        let request = try #require(await recorder.requests.first)
        #expect(request.url?.absoluteString == "http://127.0.0.1:2000/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "X-Codeium-Csrf-Token") == "abc123")
    }

    @Test func oneAccountKeepsGroupNames() async throws {
        let home = try makeHome([
            "hub_1.json": daemon(pid: 100, port: 1000),
            "hub_2.json": daemon(pid: 200, port: 2000)
        ])
        let snapshot = try #require(try await reader(home: home, bodies: [1000: proBody, 2000: proBody]).read())
        #expect(snapshot.groups.map(\.name) == ["Gemini Models", "Claude and GPT models"])
        #expect(snapshot.fetchedAt == now)
    }

    @Test func twoAccountsLabelEachGroupWithItsApp() async throws {
        let home = try makeHome([
            "hub_1.json": daemon(pid: 200, port: 2000),
            "hub_2.json": daemon(pid: 100, port: 1000)
        ])
        let snapshot = try #require(try await reader(home: home, bodies: [1000: proBody, 2000: freeBody]).read())
        #expect(snapshot.groups.map(\.name) == [
            "Gemini Models · Gemini",
            "Claude and GPT models · Gemini",
            "Gemini Models · Antigravity"
        ])
        #expect(abs(snapshot.sevenDay!.utilization - 20) < 0.001)
    }

    @Test func serverErrorThrowsWhenNothingAnswers() async throws {
        let home = try makeHome(["hub.json": daemon(pid: 200, port: 2000)])
        await #expect(throws: UsageError.server(status: 500)) {
            try await reader(home: home, bodies: [2000: "{}"], status: 500).read()
        }
    }

    // MARK: Formatting and alerts

    @Test func summaryHasOneLinePerGroup() throws {
        let groups = try GeminiUsageReader.groups(from: Data(proBody.utf8))
        let snapshot = GeminiUsageReader.snapshot(groups: groups, fetchedAt: now)
        let text = UsageFormat.summary(snapshot, locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!).plain
        #expect(text == """
        Gemini Models: Session 75%, resets 5:34 PM. Week 20%, resets Mon 12:34 PM.
        Claude and GPT models: Session 0%. Week 50%.
        """)
    }

    @Test func alertKeysArePrefixed() {
        let window = UsageWindow(utilization: 85, resetsAt: now.addingTimeInterval(3600))
        let alerts = AlertPlanner.alerts(
            previous: nil,
            current: UsageSnapshot(fiveHour: window, fetchedAt: now),
            settings: AlertSettings(sessionThresholds: [80]),
            fired: [],
            service: "gemini"
        )
        #expect(alerts.first?.key.hasPrefix("gm-s80|") == true)
    }
}
