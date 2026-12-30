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
    /// Stands in for an agent's process: does nothing for a while.
    static let wait = "wait"
    /// `context:<barrack folder>` prints the size of each live conversation as
    /// the agent list would say it; `context:<transcript>` one file's, with
    /// the bytes and time it took. Numbers only, never text of a conversation.
    static let context = "context:"
    /// The unit suite without a window: nothing comes to the front, so it can
    /// run while the user works. One line per result, exit 1 on a failure.
    /// `unit:UB` prints only the IDs that start with UB (all of them still run).
    static let unit = "unit"

    /// Runs the requested probe and exits; returns when none was requested.
    static func runIfRequested(_ arguments: [String] = CommandLine.arguments) {
        guard let argument = arguments.first(where: { $0.hasPrefix(argumentPrefix) }) else { return }
        let name = String(argument.dropFirst(argumentPrefix.count))
        if name.hasPrefix(place) { printPlace(String(name.dropFirst(place.count))) }
        if name == wait { sleep(UInt32(AppConstants.SelfTest.probeTimeout)); exit(0) }
        if name.hasPrefix(context) { printContext(String(name.dropFirst(context.count))) }
        if name == unit || name.hasPrefix(unit + ":") { runUnit(prefix: String(name.dropFirst(unit.count + 1))) }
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

    private static func runUnit(prefix: String) -> Never {
        Task { @MainActor in
            let results = await SelfTestRunner.unitResults().filter { prefix.isEmpty || $0.id.hasPrefix(prefix) }
            let failed = results.filter { $0.status == .fail }
            for result in results { print(result.status.rawValue, result.id, result.status == .fail ? result.evidence.description : "") }
            print("unit: \(results.count - failed.count) of \(results.count) without failure")
            exit(failed.isEmpty && !results.isEmpty ? 0 : 1)
        }
        while true { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 1)) }
    }

    private static func printContext(_ path: String) -> Never {
        guard FileStamp(path) == nil else {
            let client: ContextClient = CodexTranscript.isTranscript(path) ? .codex : .claude
            let start = ContinuousClock.now
            let look = ContextUsage.look(at: path, client: client)
            let took = (ContinuousClock.now - start).milliseconds
            print("\(look.usage.map { "\($0.tokens) \(Int($0.at?.timeIntervalSince1970 ?? 0))" } ?? "unknown") · \(look.bytesRead) bytes · \(String(format: "%.2f", took)) ms")
            exit(0)
        }
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let live = LivenessReader.read(barrackPath: path).filter { $0.movedTo == nil && $0.pidState != .dead }
            let targets = live.compactMap { session in
                ContextTarget.source(of: session, barrackPath: path).map { ContextTarget(id: session.id, source: $0, pid: session.pid) }
            }
            let reader = ContextReader()
            for _ in 0..<2 {   // the second round finds nothing changed
                let start = ContinuousClock.now
                let usage = await reader.read(targets)
                print("\(targets.count) sessions, \(usage.count) known, \(String(format: "%.2f", (ContinuousClock.now - start).milliseconds)) ms")
                for session in live { print(" ", session.id, session.state.label, usage[session.id]?.text(isWorking: session.state.isRunning) ?? "-") }
            }
            done.signal()
        }
        done.wait()
        exit(0)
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
            if case let .tmux(tmux) = place { print(tmux.attachCommand ?? (tmux.canRevive ? "revive: " + tmux.reviveCommand : "no command")) }
            done.signal()
        }
        done.wait()
        exit(0)
    }
}
