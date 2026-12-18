import AppKit
import ApplicationServices
import MacapeCore
import ServiceManagement

@MainActor
final class StatusController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let host = DaemonHost()
    private var status = EngineStatus(enabled: false, accessibilityTrusted: AXIsProcessTrusted())
    private var alreadyRunning = false

    private var isAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        refreshIcon()
        rebuildMenu()
    }

    func start() {
        if !AXIsProcessTrusted() {
            let key = "AXTrustedCheckOptionPrompt" as CFString
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        }

        host.onStatusChange = { [weak self] nextStatus in
            Task { @MainActor [weak self] in
                guard let self, nextStatus != self.status else { return }
                self.status = nextStatus
                self.refreshIcon()
                self.rebuildMenu()
            }
        }

        do {
            try host.start(waitForAccessibility: true)
            status = host.currentStatus
        } catch {
            alreadyRunning = true
        }
        refreshIcon()
        rebuildMenu()
    }

    func stop() {
        host.stop()
    }

    func menuWillOpen(_: NSMenu) {
        host.refresh()
        status = host.currentStatus
        refreshIcon()
        rebuildMenu()
    }

    private func refreshIcon() {
        guard let button = statusItem.button else { return }
        let image: NSImage?
        if alreadyRunning || status.starting || !status.accessibilityTrusted || (status.enabled && !status.tapAvailable) {
            button.appearsDisabled = false
            image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Macape")
        } else if !status.enabled || status.secureInputActive || status.pausedByPanic {
            button.appearsDisabled = true
            image = NSImage(systemSymbolName: "command.square", accessibilityDescription: "Macape")
        } else {
            button.appearsDisabled = false
            image = Self.activeMenuIcon
        }
        let resolved = image ?? NSImage(systemSymbolName: "command", accessibilityDescription: "Macape")
        resolved?.isTemplate = true
        button.image = resolved
    }

    private static let activeMenuIcon: NSImage = {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()
            let keycap = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 1.5, width: 15, height: 15), xRadius: 3.5, yRadius: 3.5)
            keycap.lineWidth = 1.5
            keycap.stroke()

            let config = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .semibold)
            if let cmd = NSImage(systemSymbolName: "command", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                let cmdSize = cmd.size
                let cmdOrigin = NSPoint(x: (18 - cmdSize.width) / 2, y: (18 - cmdSize.height) / 2 + 1.1)
                cmd.draw(in: NSRect(origin: cmdOrigin, size: cmdSize), from: .zero, operation: .sourceOver, fraction: 1.0)
            }

            let homingBar = NSBezierPath(roundedRect: NSRect(x: 6.5, y: 3.4, width: 5, height: 1.4), xRadius: 0.7, yRadius: 0.7)
            homingBar.fill()
            return true
        }
        img.isTemplate = true
        return img
    }()

    private var stateLabel: String {
        if alreadyRunning { return "Already Running" }
        if !status.accessibilityTrusted { return "Waiting for Accessibility…" }
        if status.pausedByPanic { return "Paused (Panic)" }
        if status.starting || (status.enabled && !status.tapAvailable) { return "Reconnecting…" }
        if status.secureInputActive { return "Paused: Secure Input" }
        return status.enabled ? "Active" : "Inactive"
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Macape: \(stateLabel)", action: nil, keyEquivalent: "")

        if !alreadyRunning, !status.accessibilityTrusted {
            menu.addItem(actionItem(title: "Grant Accessibility Permission…", action: #selector(requestAccessibility)))
        }

        menu.addItem(.separator())
        if status.pausedByPanic {
            menu.addItem(actionItem(title: "Resume", action: #selector(recoverFromPanic)))
        }
        menu.addItem(actionItem(title: "Open Config…", action: #selector(openConfig)))

        if isAppBundle {
            let serviceStatus = SMAppService.mainApp.status
            let title = serviceStatus == .requiresApproval ? "Open at Login (Needs Approval…)" : "Open at Login"
            let loginItem = actionItem(title: title, action: #selector(toggleOpenAtLogin))
            loginItem.state = serviceStatus == .enabled ? .on : .off
            menu.addItem(loginItem)
        }

        menu.addItem(.separator())
        menu.addItem(actionItem(title: "Quit", action: #selector(quit)))
        menu.delegate = self
        statusItem.menu = menu
    }

    private func actionItem(title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func recoverFromPanic() {
        host.recoverFromPanic()
    }

    @objc private func openConfig() {
        let path = host.configPath
        if !FileManager.default.fileExists(atPath: path) {
            try? FileManager.default.createDirectory(
                atPath: (path as NSString).deletingLastPathComponent,
                withIntermediateDirectories: true
            )
            let sample = """
            hold_timeout_ms = 220
            prior_idle_ms = 150
            quick_tap_ms = 150
            chordal_hold = true

            A = lcmd
            S = lalt
            D = lctl
            F = lsft
            J = rsft
            K = rctl
            L = ralt
            ; = rcmd

            [layer space]
            hold = space
            j = left
            k = down
            l = up
            ; = right

            [swap]
            caps_lock = escape
            right_command = left_control
            """
            try? sample.write(toFile: path, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    @objc private func requestAccessibility() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleOpenAtLogin() {
        guard isAppBundle else { return }
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            case .notRegistered, .notFound: try service.register()
            @unknown default: break
            }
        } catch {
            if service.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else {
                MacapeLog.err("macape: Open at Login failed: \(error.localizedDescription)")
            }
        }
        rebuildMenu()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}
