import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Darwin
import Foundation

public enum MacapePaths {
    public static var configDirectory: String {
        (NSHomeDirectory() as NSString).appendingPathComponent(".config/macape")
    }

    public static var lockPath: String { (configDirectory as NSString).appendingPathComponent("macape.lock") }
    public static var defaultConfigPath: String { (configDirectory as NSString).appendingPathComponent("macape.conf") }
}

public final class SingleInstanceLock {
    private var fileDescriptor: Int32

    public init?(path: String = MacapePaths.lockPath) {
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let desc = open(path, O_CREAT | O_RDWR, 0o600)
        guard desc >= 0 else { return nil }
        if flock(desc, LOCK_EX | LOCK_NB) != 0 { close(desc); return nil }
        fileDescriptor = desc
    }

    public func release() {
        guard fileDescriptor >= 0 else { return }
        flock(fileDescriptor, LOCK_UN)
        close(fileDescriptor)
        fileDescriptor = -1
    }

    deinit { release() }
}

public enum DaemonHostError: Error, LocalizedError {
    case alreadyRunning(String)

    public var errorDescription: String? {
        switch self {
        case let .alreadyRunning(path): "another instance is already running (lock: \(path))"
        }
    }
}

@MainActor
public final class DaemonHost {
    private enum PauseReason: Sendable { case sleep, display, session, lock }

    public let configPath: String
    public let statusUpdates: AsyncStream<EngineStatus>
    public private(set) var configErrors: [String] = []

    private let lockPath: String
    private let retryBaseDelay: Duration
    private let trustCheck: @Sendable () -> Bool
    private let statusContinuation: AsyncStream<EngineStatus>.Continuation

    private var config = Config.defaults
    private var lock: SingleInstanceLock?
    private var engine: Engine?
    private var retryTask: Task<Void, Never>?
    private var lifecycleTasks: [Task<Void, Never>] = []
    private var configWatchSources: [DispatchSourceFileSystemObject] = []
    private var pauses: Set<PauseReason> = []

    public convenience init(configPath: String = MacapePaths.defaultConfigPath) {
        self.init(configPath: configPath, lockPath: MacapePaths.lockPath)
    }

    init(
        configPath: String = MacapePaths.defaultConfigPath,
        lockPath: String = MacapePaths.lockPath,
        retryBaseDelay: Duration = .seconds(1),
        trustCheck: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() }
    ) {
        self.configPath = configPath
        self.lockPath = lockPath
        self.retryBaseDelay = retryBaseDelay
        self.trustCheck = trustCheck
        (statusUpdates, statusContinuation) = AsyncStream.makeStream(
            of: EngineStatus.self,
            bufferingPolicy: .bufferingNewest(1)
        )
    }

    public func start(waitForAccessibility: Bool) throws {
        guard let acquired = SingleInstanceLock(path: lockPath) else {
            throw DaemonHostError.alreadyRunning(lockPath)
        }
        lock = acquired
        let loaded = Config.load(from: configPath)
        config = loaded.config
        configErrors = loaded.errors
        Poster.refreshLayout()
        installLifecycleObservers()
        installConfigWatcher()

        if waitForAccessibility {
            if !tryStartEngine() { scheduleRetry() }
        } else {
            do { try startEngine() } catch { stop(); throw error }
        }
        statusContinuation.yield(currentStatus)
    }

    public func stop() {
        retryTask?.cancel(); retryTask = nil
        lifecycleTasks.forEach { $0.cancel() }; lifecycleTasks.removeAll()
        configWatchSources.forEach { $0.cancel() }; configWatchSources.removeAll()
        pauses.removeAll()
        engine?.stop(); engine = nil
        lock?.release(); lock = nil
        statusContinuation.finish()
    }

    public func setEnabled(_ enabled: Bool) {
        if enabled {
            if let engine { engine.setEnabled(true) } else { refresh() }
        } else {
            engine?.setEnabled(false)
        }
    }

    public func restart() {
        guard lock != nil else { return }
        retryTask?.cancel(); retryTask = nil
        pauses.removeAll()
        engine?.stop(); engine = nil
        let loaded = Config.load(from: configPath)
        config = loaded.config
        configErrors = loaded.errors
        Poster.refreshLayout()
        if !tryStartEngine() {
            statusContinuation.yield(currentStatus)
            scheduleRetry()
        }
    }

    public var currentStatus: EngineStatus {
        if let engine { return engine.status }
        var state = EngineStatus(enabled: false, accessibilityTrusted: trustCheck())
        state.starting = lock != nil
        state.tapAvailable = false
        return state
    }

    private func startEngine() throws {
        let continuation = statusContinuation
        engine = try Engine.start(config: config) { continuation.yield($0) }
        retryTask?.cancel(); retryTask = nil
    }

    @discardableResult
    private func tryStartEngine() -> Bool {
        guard trustCheck() else { return false }
        defer { statusContinuation.yield(currentStatus) }
        do { try startEngine(); return true } catch { return false }
    }

    public func refresh() {
        guard lock != nil, pauses.isEmpty else { return }
        if let engine { engine.refresh() } else if !tryStartEngine() { scheduleRetry() }
    }

    private func scheduleRetry() {
        guard retryTask == nil, engine == nil, pauses.isEmpty else { return }
        retryTask = Task { [weak self, retryBaseDelay] in
            var delay = retryBaseDelay
            while !Task.isCancelled {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self, self.engine == nil, self.pauses.isEmpty else { break }
                if self.tryStartEngine() { break }
                delay = min(delay * 2, .seconds(60))
            }
            if !Task.isCancelled { self?.retryTask = nil }
        }
    }

    private func installConfigWatcher() {
        let parent = (configPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        let linkDir = URL(fileURLWithPath: parent).resolvingSymlinksInPath().path
        let targetDir = URL(fileURLWithPath: configPath).resolvingSymlinksInPath()
            .deletingLastPathComponent().path
        watchDirectory(linkDir)
        if targetDir != linkDir { watchDirectory(targetDir) }
    }

    private func watchDirectory(_ dir: String) {
        let desc = open(dir, O_EVTONLY)
        guard desc >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: desc, eventMask: [.write, .rename], queue: .main
        )
        source.setCancelHandler { close(desc) }
        source.setEventHandler { [weak self] in
            guard let self, self.lock != nil else { return }
            let result = Config.load(from: self.configPath)
            // Atomic saves can briefly leave the path missing or incomplete.
            guard result.loaded else { return }
            self.configErrors = result.errors
            guard result.errors.isEmpty, result.config != self.config else { return }
            self.config = result.config
            self.engine?.applyConfig(result.config)
        }
        source.resume()
        configWatchSources.append(source)
    }

    private func handlePause(_ reason: PauseReason) {
        guard pauses.insert(reason).inserted, pauses.count == 1 else { return }
        retryTask?.cancel()
        retryTask = nil
        engine?.handleLifecyclePause()
    }

    private func handleResume(_ reason: PauseReason) {
        pauses.remove(reason)
        guard pauses.isEmpty else { return }
        Poster.refreshLayout()
        if let engine { engine.handleLifecycleResume() } else { refresh() }
    }

    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name, _ handler: @escaping @MainActor () -> Void
    ) {
        lifecycleTasks.append(Task { for await _ in center.notifications(named: name) { handler() } })
    }

    private func observePause(
        _ center: NotificationCenter, _ reason: PauseReason, _ pause: Notification.Name, _ resume: Notification.Name
    ) {
        observe(center, pause) { [weak self] in self?.handlePause(reason) }
        observe(center, resume) { [weak self] in self?.handleResume(reason) }
    }

    private func installLifecycleObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        let dist = DistributedNotificationCenter.default()
        observePause(workspace, .sleep, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification)
        observePause(
            workspace, .display, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification
        )
        observePause(
            workspace, .session,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification
        )
        observePause(
            dist, .lock, Notification.Name("com.apple.screenIsLocked"), Notification.Name("com.apple.screenIsUnlocked")
        )
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { [weak self] in self?.refresh() }
        let layoutChanged = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        observe(dist, layoutChanged) { Poster.refreshLayout() }
    }
}
