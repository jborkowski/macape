import AppIntents

struct StartMacapeIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Macape"
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: MacapeApp.shared.startRemapping()))
    }
}

struct StopMacapeIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Macape"
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: MacapeApp.shared.stopRemapping()))
    }
}

struct RestartMacapeIntent: AppIntent {
    static let title: LocalizedStringResource = "Restart Macape"
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: MacapeApp.shared.restartRemapping()))
    }
}

struct QuitMacapeIntent: AppIntent {
    static let title: LocalizedStringResource = "Quit Macape"
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        MacapeApp.shared.quitApp()
        return .result(dialog: "Macape stopped")
    }
}

struct OpenMacapeConfigIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Macape Config"
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        MacapeApp.shared.openConfig()
        return .result()
    }
}

struct ToggleMacapeLoginIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Macape Open at Login"
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: MacapeApp.shared.toggleOpenAtLogin()))
    }
}

struct MacapeStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Macape Status"
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: MacapeApp.shared.statusSummary()))
    }
}

struct MacapeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartMacapeIntent(),
            phrases: ["Start \(.applicationName)", "Resume \(.applicationName)"],
            shortTitle: "Start",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: StopMacapeIntent(),
            phrases: ["Stop \(.applicationName)", "Pause \(.applicationName)"],
            shortTitle: "Stop",
            systemImageName: "pause.fill"
        )
        AppShortcut(
            intent: RestartMacapeIntent(),
            phrases: ["Restart \(.applicationName)", "Reload \(.applicationName)"],
            shortTitle: "Restart",
            systemImageName: "arrow.clockwise"
        )
        AppShortcut(
            intent: QuitMacapeIntent(),
            phrases: ["Quit \(.applicationName)", "Kill \(.applicationName)"],
            shortTitle: "Quit",
            systemImageName: "xmark.circle"
        )
        AppShortcut(
            intent: OpenMacapeConfigIntent(),
            phrases: ["Open \(.applicationName) Config"],
            shortTitle: "Open Config",
            systemImageName: "gearshape"
        )
        AppShortcut(
            intent: ToggleMacapeLoginIntent(),
            phrases: ["Toggle \(.applicationName) Login"],
            shortTitle: "Open at Login",
            systemImageName: "person.badge.key"
        )
        AppShortcut(
            intent: MacapeStatusIntent(),
            phrases: ["\(.applicationName) Status"],
            shortTitle: "Status",
            systemImageName: "info.circle"
        )
    }
}
