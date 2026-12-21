import Foundation

/// The maintenance queue's seal item reads `aib sessions verify`. Until 2.10
/// it ran `--quiet`, which prints nothing (exit code only), so "봉인 후 바뀐
/// 세션 기록" never appeared; SR-01d found it on a real barrack. The strings
/// are real aib 1.14.0 output, stdout and stderr together as
/// `MaintenanceScanner.run` gives them.
@MainActor
enum SealVerifyTests {
    static func run() -> [TestResult] { [problems()] }

    static let intact = "\u{1B}[0;32m[OK]\u{1B}[0m   All sealed session files match their seals"
    static let modified = """
        modified claude-20261221-010101-abcd1234
          modified = sealed content differs from the current file; deleted = sealed file is missing
          Review: git diff -- sessions/<id>.md    Approve an intended change: aib sessions seal <id>
        """
    static let mixed = "modified claude-1\ndeleted codex-native-2\ninvalid .seals\n"
        + "  modified = sealed content differs from the current file; deleted = sealed file is missing"

    /// MT-01e: the command has no `--quiet`; only problem lines count, not
    /// the "[OK]" line or the hints; one queue item per barrack with them.
    static func problems() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        if MaintenanceScanner.sealCommand.contains("--quiet") { failures.append("command: --quiet prints nothing") }
        if !MaintenanceScanner.sealProblems(intact).isEmpty { failures.append("intact: [OK] read as a problem") }
        if MaintenanceScanner.sealProblems(modified) != ["modified claude-20261221-010101-abcd1234"] {
            failures.append("modified: \(MaintenanceScanner.sealProblems(modified))")
        }
        if MaintenanceScanner.sealProblems(mixed) != ["modified claude-1", "deleted codex-native-2", "invalid .seals"] {
            failures.append("mixed: \(MaintenanceScanner.sealProblems(mixed))")
        }
        if !MaintenanceScanner.sealProblems("").isEmpty { failures.append("empty") }
        let item = MaintenanceScanner.parse(verify: modified, clean: "", gc: "", lint: "", skills: "",
                                            cliVersion: "aib v1.14.0", barrackVersion: "1.14.0", path: "/b")
            .first { $0.kind == .seal }
        if item?.count != 1 || item?.details != ["modified claude-20261221-010101-abcd1234"] || item?.command != "aib sessions verify" {
            failures.append("item: \(item.map { "\($0.count) \($0.details) \($0.command)" } ?? "none")")
        }
        let none = MaintenanceScanner.parse(verify: intact, clean: "", gc: "", lint: "", skills: "",
                                            cliVersion: "aib v1.14.0", barrackVersion: "1.14.0", path: "/b")
        if none.contains(where: { $0.kind == .seal }) { failures.append("intact: seal item") }
        return .make("MT-01e", "봉인 점검(aib sessions verify): --quiet 없이 실행, 문제 줄(modified·deleted·invalid)만 정비 항목, [OK]·안내 줄 제외",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: "; ")], startedAt: start)
    }
}
