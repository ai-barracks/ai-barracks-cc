import AIBShared
import Foundation

if CommandLine.arguments.contains("--selftest") { exit(await TowerChecks.run()) }
if CommandLine.arguments.contains("--snapshot") { exit(Snapshot.run(CommandLine.arguments)) }
// What the app would read now, in one line: the same PATH, command and rules.
if CommandLine.arguments.contains("--read") {
    await UserShell.resolve()
    switch await AibItems.read() {
    case let .success(report):
        let board = Board.make(report, seen: SeenStore.standard.load() ?? SeenState(), now: .now)
        print("barracks \(report.barracks.count) decisions \(board.decisions.count) old \(board.oldDecisions.count) changes \(board.changes.count) looked \(board.looked.count) activity \(board.activity.count) problems \(board.problems.count)")
        exit(0)
    case let .failure(failure): print(failure.message); exit(1)
    }
}
TowerApp.main()
