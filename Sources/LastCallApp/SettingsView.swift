import DMKit
import LastCallKit
import ServiceManagement
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @AppStorage(SettingsKey.menuBarStyle) private var claudeStyle: MenuBarStyle = .capsules
    @AppStorage(SettingsKey.codexMenuBarStyle) private var codexStyle: MenuBarStyle = .rings
    @AppStorage(SettingsKey.geminiMenuBarStyle) private var geminiStyle: MenuBarStyle = .ring
    @AppStorage(SettingsKey.claudeLabel) private var claudeLabel = "A"
    @AppStorage(SettingsKey.codexLabel) private var codexLabel = "O"
    @AppStorage(SettingsKey.geminiLabel) private var geminiLabel = "G"
    @AppStorage(SettingsKey.letterInsideRings) private var letterInsideRings = true
    @AppStorage(SettingsKey.showClaude) private var showClaude = true
    @AppStorage(SettingsKey.showCodex) private var showCodex = false
    @AppStorage(SettingsKey.showGemini) private var showGemini = false
    @AppStorage(SettingsKey.menuBarItems) private var menuBarItems: MenuBarItems = .combined
    @AppStorage(SettingsKey.selectedService) private var selectedService: Service = .claude
    @AppStorage(SettingsKey.menuBarDisplay) private var display: MenuBarDisplay = .session
    @AppStorage(SettingsKey.showPaceInMenuBar) private var showPace = false
    @AppStorage(SettingsKey.showAPIEquivalent) private var showAPIEquivalent = false

    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { general }
            Tab("Notifications", systemImage: "bell") { NotificationsTab() }
        }
    }

    private var enabled: [Service] { Service.enabled(claude: showClaude, codex: showCodex, gemini: showGemini) }

    private var severalOn: Bool { enabled.count > 1 }

    /// The service the single Style row describes.
    private var shownService: Service {
        Service.shown(selected: selectedService, enabled: enabled)
    }

    private func styleBinding(_ service: Service) -> Binding<MenuBarStyle> {
        switch service {
        case .claude: $claudeStyle
        case .codex: $codexStyle
        case .gemini: $geminiStyle
        }
    }

    private func labelBinding(_ service: Service) -> Binding<String> {
        switch service {
        case .claude: $claudeLabel
        case .codex: $codexLabel
        case .gemini: $geminiLabel
        }
    }

    private func enabledBinding(_ service: Service) -> Binding<Bool> {
        switch service {
        case .claude: $showClaude
        case .codex: $showCodex
        case .gemini: $showGemini
        }
    }

    /// The single Style row sets the style of the service shown; with several on, it sets
    /// all of them, so switching services doesn’t change the silhouette.
    private var sharedStyle: Binding<MenuBarStyle> {
        Binding(
            get: { styleBinding(shownService).wrappedValue },
            set: { newValue in
                for service in severalOn ? Service.allCases : [shownService] {
                    styleBinding(service).wrappedValue = newValue
                }
            }
        )
    }

    private var showsSeparateStyles: Bool { severalOn && menuBarItems == .separate }

    private func serviceDetail(_ service: Service) -> String {
        switch service {
        case .claude: "Reads Claude Code’s sign-in."
        case .codex: "Reads ~/.codex/sessions. No sign-in needed."
        case .gemini: "Asks the Gemini app and Antigravity while either is open. No sign-in needed."
        }
    }

    private var general: some View {
        Form {
            Section("General") {
                Toggle("Open at Login", isOn: loginBinding)
                if loginStatus == .requiresApproval {
                    Text("Approve Last Call in System Settings › General › Login Items.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Services") {
                ForEach(Service.allCases) { service in
                    Toggle(isOn: enabledBinding(service)) {
                        Text(service.title)
                        Text(serviceDetail(service))
                    }
                    // At least one service stays on.
                    .disabled(enabled == [service])
                }
            }
            Section("Menu Bar") {
                if severalOn {
                    Picker("Items", selection: $menuBarItems) {
                        ForEach(MenuBarItems.allCases) { Text($0.title).tag($0) }
                    }
                }
                if showsSeparateStyles {
                    ForEach(enabled) { service in
                        StyleRow(title: "\(service.title) Style", style: styleBinding(service), showPace: showPace)
                    }
                } else {
                    StyleRow(title: "Style", style: sharedStyle, showPace: showPace)
                }
                if severalOn {
                    LabeledContent {
                        HStack(spacing: 12) {
                            ForEach(enabled) { service in
                                LetterField(title: service.title, text: labelBinding(service))
                            }
                        }
                    } label: {
                        Text("Letters")
                        Text("Tell the services apart in the menu bar.")
                    }
                    if enabled.contains(where: { styleBinding($0).wrappedValue.holdsLetter }) {
                        Toggle("Put Letters Inside Rings", isOn: $letterInsideRings)
                    }
                }
                Picker("Shows", selection: $display) {
                    ForEach(MenuBarDisplay.allCases) { Text($0.title).tag($0) }
                }
                Toggle(isOn: $showPace) {
                    Text("Show Pace")
                    Text("Marks how much of each window has passed.")
                }
            }
            if showClaude {
                Section {
                    Toggle("Show in Popover", isOn: $showAPIEquivalent)
                } header: {
                    HStack(spacing: 6) {
                        Text("API Equivalent")
                        Text("Beta")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .background(.quaternary, in: .capsule)
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Estimated from Claude Code transcripts on this Mac at API list prices.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("Reads ~/.claude/projects. Excludes claude.ai, the Claude apps and other devices. Prices are built into Last Call and can go out of date.")
                }
            }
        }
        .formStyle(.grouped)
        // Narrower than DMLayout.settingsWidth (500): Last Call has a few short rows.
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: showAPIEquivalent) { _, on in if on { Task { await UsageModel.claude.scanCosts() } } }
        .onAppear {
            loginStatus = SMAppService.mainApp.status
            openAtLogin = loginStatus == .enabled
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
        }
        .alert("Couldn’t Change Open at Login", isPresented: Binding(get: { loginError != nil }, set: { if !$0 { loginError = nil } })) {
            Button("OK") { loginError = nil }
        } message: {
            Text(loginError ?? "")
        }
    }

    private var loginBinding: Binding<Bool> {
        Binding(
            get: { openAtLogin },
            set: { newValue in
                do {
                    if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                } catch {
                    loginError = error.localizedDescription
                }
                loginStatus = SMAppService.mainApp.status
                openAtLogin = loginStatus == .enabled || loginStatus == .requiresApproval
            }
        )
    }
}

/// A labeled row of the two style tiles.
/// One letter, uppercased. Empty shows no letter.
private struct LetterField: View {
    let title: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(.secondary)
            TextField(title, text: $text)
                .labelsHidden()
                .multilineTextAlignment(.center)
                .frame(width: 28)
                .onChange(of: text) { _, new in
                    let letter = String(new.trimmingCharacters(in: .whitespaces).suffix(1)).uppercased()
                    if letter != new { text = letter }
                }
        }
    }
}

private struct StyleRow: View {
    let title: String
    @Binding var style: MenuBarStyle
    let showPace: Bool

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                ForEach(MenuBarStyle.allCases) { option in
                    StyleTile(style: option, showPace: showPace, isSelected: style == option) { style = option }
                }
            }
        }
    }
}

/// A selectable preview of a menu bar style, drawn with the real menu bar image.
private struct StyleTile: View {
    let style: MenuBarStyle
    let showPace: Bool
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(nsImage: MenuBarIcon.image(
                    session: 0.35,
                    weekly: 0.55,
                    sessionPace: showPace ? 0.6 : nil,
                    weeklyPace: showPace ? 0.75 : nil,
                    style: style
                ))
                .resizable()
                // Exactly 2x, so the styles keep their menu bar proportions to each other.
                .frame(width: MenuBarIcon.glyphSize(style).width * 2, height: MenuBarIcon.glyphSize(style).height * 2)
                .foregroundStyle(.primary)
                .frame(width: 64, height: 48)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2)
                }
                Text(style.title)
                    .font(.caption)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Picks which service’s notifications to edit when more than one is on.
private struct NotificationsTab: View {
    @AppStorage(SettingsKey.showClaude) private var showClaude = true
    @AppStorage(SettingsKey.showCodex) private var showCodex = false
    @AppStorage(SettingsKey.showGemini) private var showGemini = false
    @State private var chosen: Service = .claude

    var body: some View {
        let enabled = Service.enabled(claude: showClaude, codex: showCodex, gemini: showGemini)
        let service = Service.shown(selected: chosen, enabled: enabled)
        NotificationsSettings(service: service, enabled: enabled, selection: enabled.count > 1 ? $chosen : nil)
            .id(service)
            .transaction { $0.animation = nil }
    }
}

private struct NotificationsSettings: View {
    let service: Service
    let enabled: [Service]
    /// Set when more than one service is on, to show the service picker.
    let selection: Binding<Service>?

    @AppStorage private var sessionText: String
    @AppStorage private var weeklyText: String
    @AppStorage private var sessionReset: Bool
    @AppStorage private var weeklyReset: Bool

    @State private var notificationStatus: UNAuthorizationStatus?

    init(service: Service, enabled: [Service], selection: Binding<Service>?) {
        let keys = ServiceSettings(service)
        self.service = service
        self.enabled = enabled
        self.selection = selection
        _sessionText = AppStorage(wrappedValue: "", keys.sessionThresholdsKey)
        _weeklyText = AppStorage(wrappedValue: "", keys.weeklyThresholdsKey)
        _sessionReset = AppStorage(wrappedValue: false, keys.sessionResetKey)
        _weeklyReset = AppStorage(wrappedValue: false, keys.weeklyResetKey)
    }

    private var model: UsageModel { UsageModel.model(for: service) }
    private var session: [Int] { ThresholdList.parse(sessionText) }
    private var weekly: [Int] { ThresholdList.parse(weeklyText) }

    private var sessionBinding: Binding<[Int]> {
        Binding(get: { session }, set: { sessionText = ThresholdList.format($0) })
    }

    private var weeklyBinding: Binding<[Int]> {
        Binding(get: { weekly }, set: { weeklyText = ThresholdList.format($0) })
    }

    var body: some View {
        Form {
            if let selection {
                Section {
                    Picker("Service", selection: selection) {
                        ForEach(enabled) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
            if notificationStatus == .denied {
                Section {
                    LabeledContent {
                        Button("Open System Settings…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.danielmccullum.LastCall") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    } label: {
                        Text("Notifications are off.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                header("Current Session", model.snapshot?.fiveHour?.utilization)
                BellBar(name: "Session", thresholds: sessionBinding, utilization: model.snapshot?.fiveHour?.utilization)
                Toggle("Notify When It Resets", isOn: $sessionReset)
            }
            Section {
                header("This Week", model.snapshot?.sevenDay?.utilization)
                BellBar(name: "Weekly", thresholds: weeklyBinding, utilization: model.snapshot?.sevenDay?.utilization)
                Toggle("Notify When It Resets", isOn: $weeklyReset)
            }
            Section("Next Notification") {
                HStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 16, height: 16)
                    Text(nextMessage)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .help(nextMessage)
                    Spacer(minLength: 8)
                    Button("Send Test") {
                        let message = nextMessage
                        Task {
                            await AlertCenter.shared.sendTest(message: message, service: service)
                            notificationStatus = await AlertCenter.shared.authorizationStatus()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .overlay { FloatingBellPill() }
        // Same width as the General tab.
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: sessionText) { old, new in
            if ThresholdList.parse(old).isEmpty && !ThresholdList.parse(new).isEmpty { requestNotifications() }
        }
        .onChange(of: weeklyText) { old, new in
            if ThresholdList.parse(old).isEmpty && !ThresholdList.parse(new).isEmpty { requestNotifications() }
        }
        .onChange(of: sessionReset) { _, on in if on { requestNotifications() } }
        .onChange(of: weeklyReset) { _, on in if on { requestNotifications() } }
        .onAppear { refreshNotificationStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshNotificationStatus()
        }
    }

    private func header(_ title: String, _ utilization: Double?) -> some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            if let utilization {
                Text("\(UsageFormat.percent(utilization))% used")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The nearest bell above current usage in either window, else a reset, else a note that none are set.
    private var nextMessage: String {
        let snapshot = model.snapshot
        let sessionUsed = snapshot?.fiveHour?.utilization ?? 0
        let weeklyUsed = snapshot?.sevenDay?.utilization ?? 0
        var candidates: [(distance: Double, message: String)] = []
        if let value = session.first(where: { Double($0) > sessionUsed }) {
            candidates.append((Double(value) - sessionUsed, AlertPlanner.sessionMessage(percent: value, resetsAt: snapshot?.fiveHour?.resetsAt)))
        }
        if let value = weekly.first(where: { Double($0) > weeklyUsed }) {
            candidates.append((Double(value) - weeklyUsed, AlertPlanner.weeklyMessage(percent: value, resetsAt: snapshot?.sevenDay?.resetsAt)))
        }
        if let next = candidates.min(by: { $0.distance < $1.distance }) { return next.message }
        if sessionReset { return AlertPlanner.sessionResetMessage }
        if weeklyReset { return AlertPlanner.weeklyResetMessage }
        return "No bells set."
    }

    private func refreshNotificationStatus() {
        Task { notificationStatus = await AlertCenter.shared.authorizationStatus() }
    }

    private func requestNotifications() {
        Task {
            await AlertCenter.shared.requestAuthorization()
            notificationStatus = await AlertCenter.shared.authorizationStatus()
        }
    }
}
