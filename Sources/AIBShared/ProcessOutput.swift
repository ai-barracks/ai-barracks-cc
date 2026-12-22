import Foundation

/// Runs a command in the user's login shell with their terminal PATH (UserShell), in a directory.
public enum AibShell {
    public static func run(_ command: String, in directory: String) async -> String {
        await ProcessOutput.run(URL(fileURLWithPath: "/bin/zsh"), UserShell.loginArguments(command), in: directory)
    }
}

/// Output of a child process, read while it runs: reading only after exit
/// deadlocks once the output fills the 64 KiB pipe (git status of a big
/// repo, a long lint).
public enum ProcessOutput {
    public static func run(_ executable: URL, _ arguments: [String], in directory: String) async -> String {
        await runWithStatus(executable, arguments, in: directory).output
    }

    /// Output (stdout and stderr together) and exit status. The child runs
    /// in its own process group under BoundedProcess: a deadline from the
    /// start, capped output, the group killed on timeout and after the root
    /// exits. Cannot start → -1; timed out → `unknownStatus`. (Foundation's
    /// waitUntilExit once hung a GCD worker forever, 2026-11-02; a
    /// background descendant holding the pipe hung the read, r5.)
    public static func runWithStatus(_ executable: URL, _ arguments: [String], in directory: String,
                              environment: [String: String] = [:], completeEnvironment: [String: String]? = nil,
                              timeout: TimeInterval = ChildProcessLimits.timeout) async -> (output: String, status: Int32) {
        let env = completeEnvironment ?? ProcessInfo.processInfo.environment.merging(environment) { $1 }
        let options = BoundedProcess.Options(timeout: timeout, outputLimit: ChildProcessLimits.outputLimit, mergeStderr: true)
        let result = await Task.detached {
            BoundedProcess.run(executable, arguments, cwd: URL(fileURLWithPath: directory), environment: env, options: options)
        }.value
        switch result {
        case let .success(output): return (String(decoding: output.stdout, as: UTF8.self), output.status)
        case .failure(.couldNotStart), .failure(.notStarted): return ("", -1)
        case .failure: return ("", ChildProcessLimits.unknownStatus)
        }
    }
}

/// Limits every child process of the apps runs under.
public enum ChildProcessLimits {
    /// From the start, not from the end of the output: a descendant that
    /// keeps the pipe open must not hold a caller forever (r5).
    public static let timeout: TimeInterval = 300
    public static let outputLimit = 16 * 1024 * 1024
    /// Timed out or cancelled: the exit status is unknown.
    public static let unknownStatus: Int32 = -2
}
