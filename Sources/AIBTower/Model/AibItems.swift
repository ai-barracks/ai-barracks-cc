import AIBShared
import Foundation

/// The only commands the app runs: read the items, and read or set the switch
/// that tells agents to mark their lines.
enum AibItems {
    typealias Runner = @Sendable (_ command: String) async -> (output: String, status: Int32)

    enum Failure: Error, Equatable, Sendable {
        case noAib
        /// aib without `items`.
        case tooOld
        case failed(String)
    }

    static let live: Runner = { command in
        await ProcessOutput.runWithStatus(URL(fileURLWithPath: "/bin/zsh"), UserShell.loginArguments(command), in: NSHomeDirectory(),
                                          timeout: TowerInfo.commandTimeout)
    }

    private static let aib = "AIB_NO_UPDATE_CHECK=1 AIB_NO_PROMPT=1 aib"
    static let readCommand = "\(aib) items --all --json --days \(TowerInfo.days)"
    static let switchCommand = "\(aib) defaults get --json"
    static let turnOnCommand = "\(aib) defaults set items on"

    static func read(_ runner: Runner = live) async -> Result<ItemsReport, Failure> {
        let result = await runner(readCommand)
        return classify(output: result.output, status: result.status)
    }

    static func classify(output: String, status: Int32) -> Result<ItemsReport, Failure> {
        if status == 0, let report = AibJSON.parse(output, as: ItemsReport.self) { return .success(report) }
        if output.contains("Unknown command: items") { return .failure(.tooOld) }
        if status == 127 || output.contains("command not found: aib") { return .failure(.noAib) }
        if status == ChildProcessLimits.unknownStatus { return .failure(.failed("aib가 \(Int(TowerInfo.commandTimeout))초 안에 답하지 않았습니다")) }
        let line = AibJSON.lastLine(output)
        return .failure(.failed(line.isEmpty ? "aib가 읽을 수 없는 답을 했습니다 (종료 \(status))" : line))
    }

    /// nil: could not be read (do not claim it is off).
    static func isOn(_ runner: Runner = live) async -> Bool? {
        struct Defaults: Decodable { let items: String? }
        return AibJSON.parse(await runner(switchCommand).output, as: Defaults.self)?.items.map { $0 == "on" }
    }

    static func turnOn(_ runner: Runner = live) async -> Bool { await runner(turnOnCommand).status == 0 }
}
