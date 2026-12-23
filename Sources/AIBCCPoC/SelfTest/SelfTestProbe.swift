import Foundation

/// Checks that can wedge process-wide state (the process gate) run in a
/// child copy of the app; the parent self-test applies a watchdog, so a
/// regression is reported as a failure instead of hanging the run (r7).
enum SelfTestProbe {
    static let argumentPrefix = "--selftest-probe="
    static let activationGate = "activation-gate"
    static let layoutMinimums = "layout-minimums"
    static let crashTrace = "crash-trace"
    /// `place:<pid>:<barrack folder>` prints where that process is open, as
    /// History would say it. Looks only.
    static let place = "place:"

    /// Runs the requested probe and exits; returns when none was requested.
    static func runIfRequested(_ arguments: [String] = CommandLine.arguments) {
        guard let argument = arguments.first(where: { $0.hasPrefix(argumentPrefix) }) else { return }
        let name = String(argument.dropFirst(argumentPrefix.count))
        if name.hasPrefix(place) { printPlace(String(name.dropFirst(place.count))) }
        let failures: [String] = MainActor.assumeIsolated {
            switch name {
            case activationGate: ActivationSuite().endToEndFailures()
            case layoutMinimums: LayoutProbe.failures()
            case crashTrace: CrashTraceProbe.crash()
            default: ["unknown probe \(name)"]
            }
        }
        FileHandle.standardOutput.write(Data((failures.joined(separator: " | ") + "\n").utf8))
        exit(failures.isEmpty ? 0 : 1)
    }

    private static func printPlace(_ request: String) -> Never {
        let parts = request.split(separator: ":", maxSplits: 1).map(String.init)
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            await UserShell.resolve()
            let found = await SessionPlaceFinder().find(pid: pid_t(parts.first ?? "") ?? 0, barrackPath: parts.count > 1 ? parts[1] : "/")
            print(found)
            var place = found
            if case let .guess(inner, _) = found { place = inner }
            if case let .tmux(tmux) = place { print(tmux.attachCommand ?? (tmux.isSocketMissing ? "revive: " + tmux.reviveCommand : "no command")) }
            done.signal()
        }
        done.wait()
        exit(0)
    }
}
