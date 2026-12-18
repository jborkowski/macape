import AppKit
import MacapeCore

@main
struct MacapeBarApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusController: StatusController?
    private var terminationSignals: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_: Notification) {
        // Service managers send SIGTERM; use the same release path as Quit.
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApplication.shared.terminate(nil) }
            terminationSignals.append(source)
            source.resume()
        }
        statusController = StatusController()
        statusController?.start()
    }

    func applicationWillTerminate(_: Notification) {
        statusController?.stop()
        terminationSignals.forEach { $0.cancel() }
    }
}
