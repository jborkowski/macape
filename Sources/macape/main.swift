import Foundation
import MacapeCore

@main
enum MacapeMain {
    static func main() {
        let argv = CommandLine.arguments
        var configOverride: String?
        var idx = 1
        while idx < argv.count {
            switch argv[idx] {
            case "-c":
                guard idx + 1 < argv.count else {
                    MacapeLog.err("macape: -c requires a path")
                    exit(2)
                }
                configOverride = argv[idx + 1]
                idx += 2
            case "-h", "--help":
                print("Usage: \(argv[0]) [-c <config_path>]")
                print("Default config: ~/.config/macape/macape.conf")
                exit(0)
            default:
                MacapeLog.err("macape: unknown argument '\(argv[idx])'")
                exit(2)
            }
        }

        let host = DaemonHost(configPath: configOverride ?? MacapePaths.defaultConfigPath)
        do {
            try host.start(waitForAccessibility: false)
        } catch {
            MacapeLog.err("macape: \(error.localizedDescription)")
            MacapeLog.err("Grant Accessibility in System Settings > Privacy & Security > Accessibility, then re-run.")
            exit(1)
        }

        let runLoop = CFRunLoopGetMain()
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        let sources = [SIGINT, SIGTERM].map { DispatchSource.makeSignalSource(signal: $0, queue: .main) }
        for source in sources {
            source.setEventHandler { CFRunLoopStop(runLoop) }
            source.resume()
        }
        CFRunLoopRun()
        for source in sources { source.cancel() }
        host.stop()
    }
}
