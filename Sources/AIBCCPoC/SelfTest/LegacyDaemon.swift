import Foundation
import PtyProtocol

/// Runs Fixtures/legacy_ptyd.py, the stand-in for an older or failing daemon.
enum LegacyDaemon {
    /// Returns once it listens; nil, with nothing left running, when it does not.
    static func start(at socket: String, alive: Int, _ options: [String] = []) -> Process? {
        guard let fixtures = Bundle.main.resourceURL?.appendingPathComponent(AppConstants.Paths.fixturesDirectory) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: AppConstants.Paths.python)
        process.arguments = [fixtures.appendingPathComponent("legacy_ptyd.py").path, socket, "\(alive)"] + options
        guard (try? process.run()) != nil else { return nil }
        for _ in 0 ..< 100 {
            if let fd = UnixSocket.connect(path: socket) {
                close(fd)
                return process
            }
            usleep(50_000)
        }
        stop(process)
        return nil
    }

    static func stop(_ process: Process?) {
        guard let process, process.isRunning else { return }
        process.terminate()
        process.waitUntilExit()
    }
}
