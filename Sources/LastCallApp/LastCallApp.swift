import AppKit
import DMKit
import SwiftUI

@main
struct LastCallApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(SettingsKey.showClaude) private var showClaude = true
    @AppStorage(SettingsKey.showCodex) private var showCodex = false
    @AppStorage(SettingsKey.showGemini) private var showGemini = false
    @AppStorage(SettingsKey.menuBarItems) private var menuBarItems: MenuBarItems = .combined
    @AppStorage(SettingsKey.selectedService) private var selectedService: Service = .claude

    init() {
        SettingsMigration.run()
        UsageModel.claude.followSettings()
        UsageModel.codex.followSettings()
        UsageModel.gemini.followSettings()
    }

    private var enabled: [Service] { Service.enabled(claude: showClaude, codex: showCodex, gemini: showGemini) }

    /// Combined mode: the only item, showing the selected service. Separate mode: the Claude item.
    private var firstItem: MenuBarItem { menuBarItems == .combined ? .combined : .service(.claude) }

    var body: some Scene {
        MenuBarExtra(isInserted: firstItemInserted) {
            PopoverView(item: firstItem)
        } label: {
            MenuBarItemLabel(item: firstItem)
        }
        .menuBarExtraStyle(.window)
        .commands {
            AboutCommands(appName: "Last Call")
        }

        // These exist only in separate mode.
        MenuBarExtra(isInserted: separateItemInserted(.codex)) {
            PopoverView(item: .service(.codex))
        } label: {
            MenuBarItemLabel(item: .service(.codex))
        }
        .menuBarExtraStyle(.window)

        MenuBarExtra(isInserted: separateItemInserted(.gemini)) {
            PopoverView(item: .service(.gemini))
        } label: {
            MenuBarItemLabel(item: .service(.gemini))
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
        }

        AboutScene(
            appName: "Last Call",
            links: AboutLinks(
                website: URL(string: "https://github.com/dmccullum/LastCall"),
                sourceCode: URL(string: "https://github.com/dmccullum/LastCall")
            )
        )
    }
}

extension LastCallApp {
    private var firstItemInserted: Binding<Bool> {
        Binding(
            get: { menuBarItems == .combined || showClaude },
            set: { inserted in
                // Dragging an item out of the menu bar turns its service off.
                guard !inserted else { return }
                switch menuBarItems {
                case .combined: turnOff(Service.shown(selected: selectedService, enabled: enabled))
                case .separate: turnOff(.claude)
                }
            }
        )
    }

    private func separateItemInserted(_ service: Service) -> Binding<Bool> {
        Binding(
            get: { menuBarItems == .separate && enabled.contains(service) },
            set: { inserted in
                guard !inserted, menuBarItems == .separate else { return }
                turnOff(service)
            }
        )
    }

    /// Leaves at least one service on.
    private func turnOff(_ service: Service) {
        guard enabled.count > 1 else { return }
        switch service {
        case .claude: showClaude = false
        case .codex: showCodex = false
        case .gemini: showGemini = false
        }
    }
}

/// With two menu bar items, SwiftUI quits the app when one popover closes while the other
/// opens, because for a moment no window is open. Last Call quits only from its Quit command.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// Brings an LSUIElement app’s window forward; without this a new window opens behind the frontmost app.
@MainActor
func activateApp() {
    NSApp.activate()
}
