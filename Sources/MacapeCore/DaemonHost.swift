import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Darwin
import Foundation

public enum MacapePaths {
    public static var configDirectory: String {
        (NSHomeDirectory() as NSString).appendingPathComponent(".config/macape")
    }

    public static var lockPath: String {
        (configDirectory as NSString).appendingPathComponent("macape.lock")
    }

    public static var defaultConfigPath: String {
        (configDirectory as NSString).appendingPathComponent("macape.conf")
    }
}

public final class SingleInstanceLock: @unchecked Sendable {
    private var fileDescriptor: Int32

    public init?(path: String = MacapePaths.lockPath) {
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let desc = open(path, O_CREAT | O_RDWR, 0o600)
        guard desc >= 0 else { return nil }
        if flock(desc, LOCK_EX | LOCK_NB) != 0 {
            close(desc)
            return nil
        }
        fileDescriptor = desc
    }

    public func release() {
        guard fileDescriptor >= 0 else { return }
        flock(fileDescriptor, LOCK_UN)
        close(fileDescriptor)
        fileDescriptor = -1
    }

    deinit {
        release()
    }
}

public enum DaemonHostError: Error, LocalizedError {
    case alreadyRunning(String)

    public var errorDescription: String? {
        switch self {
        case let .alreadyRunning(path):
            "another instance is already running (lock: \(path))"
        }
    }
}

@MainActor
public final class DaemonHost {
    public let configPath: String
    private var config = Config.defaults
    private var lock: SingleInstanceLock?
    private var engine: Engine?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var retryTimer: DispatchSourceTimer?
    private var configWatchSource: DispatchSourceFileSystemObject?
    private var retrySeconds = 1
    private enum PauseReason { case sleep, display, session, lock }
    private var pauses: Set<PauseReason> = []

    public var onStatusChange: (@Sendable (EngineStatus) -> Void)?

    public init(configPath: String = MacapePaths.defaultConfigPath) {
        self.configPath = configPath
    }

    public func start(waitForAccessibility: Bool) throws {
        guard let acquired = SingleInstanceLock() else {
            throw DaemonHostError.alreadyRunning(MacapePaths.lockPath)
        }
        lock = acquired

        let (loadedConfig, _, _) = Config.load(from: configPath)
        config = loadedConfig

        Poster.refreshLayout()

        installLifecycleObservers()
        installConfigWatcher()

        if !waitForAccessibility || AXIsProcessTrusted() {
            do {
                try startEngine()
            } catch {
                if !waitForAccessibility {
                    stop()
                    throw error
                }
                scheduleRetry()
            }
        } else {
            scheduleRetry()
        }

        onStatusChange?(currentStatus)
    }

    public func stop() {
        retryTimer?.cancel()
        retryTimer = nil
        configWatchSource?.cancel()
        configWatchSource = nil
        pauses.removeAll()
        retrySeconds = 1
        removeLifecycleObservers()
        engine?.stop()
        engine = nil
        lock?.release()
        lock = nil
    }

    public func recoverFromPanic() {
        guard let engine, engine.status.pausedByPanic else { return }
        engine.setEnabled(true)
    }

    public var currentStatus: EngineStatus {
        if let engine { return engine.status }
        var state = EngineStatus(enabled: false, accessibilityTrusted: AXIsProcessTrusted())
        state.starting = lock != nil
        state.tapAvailable = false
        return state
    }

    private func startEngine() throws {
        engine = try Engine.start(config: config, onStatusChange: onStatusChange)
        retryTimer?.cancel()
        retryTimer = nil
        retrySeconds = 1
    }

    public func refresh() {
        guard lock != nil, pauses.isEmpty else { return }
        if let engine {
            engine.refresh()
        } else if AXIsProcessTrusted() {
            do {
                try startEngine()
                onStatusChange?(currentStatus)
            } catch {
                onStatusChange?(currentStatus)
                scheduleRetry()
            }
        } else {
            scheduleRetry()
        }
    }

    // Only while permission or initial tap creation is outstanding. Opening
    // the menu or switching applications also retries immediately.
    private func scheduleRetry() {
        guard retryTimer == nil, engine == nil, pauses.isEmpty else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .seconds(retrySeconds), leeway: .milliseconds(100 * retrySeconds))
        retrySeconds = min(60, retrySeconds * 2)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.retryTimer = nil
            self.refresh()
        }
        retryTimer = timer
        timer.resume()
    }

    private func installConfigWatcher() {
        let dir = (configPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let desc = open(dir, O_EVTONLY)
        guard desc >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: desc,
            eventMask: [.write, .rename],
            queue: .main
        )
        source.setCancelHandler { close(desc) }
        source.setEventHandler { [weak self] in
            guard let self, self.lock != nil else { return }
            let (newConfig, loaded, errors) = Config.load(from: self.configPath)
            // Atomic saves can briefly leave the path missing or incomplete.
            guard loaded, errors.isEmpty, newConfig != self.config else { return }
            self.config = newConfig
            self.engine?.applyConfig(newConfig)
        }
        source.resume()
        configWatchSource = source
    }

    private func installLifecycleObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        let dist = DistributedNotificationCenter.default()

        // Reasons overlap: waking the display must not resume a locked session.
        let transitions: [(NotificationCenter, PauseReason, Notification.Name, Notification.Name)] = [
            (workspace, .sleep, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
            (workspace, .display, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
            (workspace, .session, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification),
            (dist, .lock, Notification.Name("com.apple.screenIsLocked"), Notification.Name("com.apple.screenIsUnlocked")),
        ]
        for (center, reason, pause, resume) in transitions {
            let pauseToken = center.addObserver(forName: pause, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.pauses.insert(reason).inserted, self.pauses.count == 1 else { return }
                    self.retryTimer?.cancel()
                    self.retryTimer = nil
                    self.engine?.handleLifecyclePause()
                }
            }
            let resumeToken = center.addObserver(forName: resume, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.pauses.remove(reason)
                    guard self.pauses.isEmpty else { return }
                    Poster.refreshLayout()
                    if let engine = self.engine { engine.handleLifecycleResume() }
                    else { self.refresh() }
                }
            }
            observers.append((center, pauseToken))
            observers.append((center, resumeToken))
        }

        let active = workspace.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        observers.append((workspace, active))

        let layoutToken = dist.addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { _ in
            Poster.refreshLayout()
        }
        observers.append((dist, layoutToken))
    }

    private func removeLifecycleObservers() {
        for (center, token) in observers {
            center.removeObserver(token)
        }
        observers.removeAll()
    }
}
