import AppKit
import ApplicationServices
import MacapeCore
import ServiceManagement

@main @MainActor
final class MacapeApp: NSObject, NSApplicationDelegate {
    static let shared = MacapeApp()

    let host = DaemonHost()
    private var started = false
    private var terminationSignals: [DispatchSourceSignal] = []

    static func main() {
        let app = NSApplication.shared
        app.delegate = shared
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_: Notification) {
        terminationSignals = [SIGINT, SIGTERM].map { number in
            signal(number, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: number, queue: .main)
            src.setEventHandler { NSApplication.shared.terminate(nil) }
            src.resume()
            return src
        }
        _ = startRemapping()
        MacapeShortcuts.updateAppShortcutParameters()
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        _ = startRemapping()
        return false
    }

    func applicationWillTerminate(_: Notification) {
        host.stop()
        terminationSignals.forEach { $0.cancel() }
    }

    func startRemapping() -> String {
        if !AXIsProcessTrusted() {
            let key = "AXTrustedCheckOptionPrompt" as CFString
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        }
        if !started {
            do {
                try host.start(waitForAccessibility: true)
                started = true
            } catch {
                return "Macape is already running"
            }
        } else {
            host.setEnabled(true)
            host.refresh()
        }
        return AXIsProcessTrusted() ? "Macape started" : "Waiting for Accessibility permission"
    }

    func stopRemapping() -> String {
        host.setEnabled(false)
        return "Macape paused"
    }

    func restartRemapping() -> String {
        guard started else { return startRemapping() }
        host.restart()
        if let error = host.configErrors.first { return "Restarted with config error: \(error)" }
        return "Macape restarted"
    }

    func statusSummary() -> String {
        if let error = host.configErrors.first { return "Config error: \(error)" }
        let state = host.currentStatus
        if !state.accessibilityTrusted { return "Waiting for Accessibility permission" }
        if state.pausedByPanic { return "Paused (Emergency Stop)" }
        if state.starting || (state.enabled && !state.tapAvailable) { return "Reconnecting…" }
        if state.secureInputActive { return "Paused (Secure Input)" }
        return state.enabled ? "Active" : "Paused"
    }

    func quitApp() {
        host.stop()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            NSApplication.shared.terminate(nil)
        }
    }

    func openConfig() {
        NSWorkspace.shared.open(URL(fileURLWithPath: Config.ensureFile(at: host.configPath)))
    }

    func toggleOpenAtLogin() -> String {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return "Install Macape.app to use Open at Login"
        }
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
                return "Open at Login disabled"
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
                return "Open at Login needs approval in System Settings"
            case .notRegistered, .notFound:
                try service.register()
                return "Open at Login enabled"
            @unknown default:
                return "Open at Login status unchanged"
            }
        } catch where service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            return "Open at Login needs approval in System Settings"
        } catch {
            return "Open at Login failed: \(error.localizedDescription)"
        }
    }
}
