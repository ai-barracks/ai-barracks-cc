import Foundation
import Observation

/// The look into a folder before it is added (`BarrackCommands`): which folder,
/// and how far it is. The sheet adds nothing while `state` is `.looking`.
@MainActor
@Observable
final class FolderCheck {
    enum State: Equatable {
        case looking
        case found([BarrackCommands.Found])
        /// The folder did not answer in time.
        case unread
    }

    private var path: String?
    private var last = State.looking

    /// Of the path in the field now: an answer about another one is no answer.
    func state(for path: String) -> State { path == self.path ? last : .looking }

    func run(_ path: String, delay: Duration = AppConstants.Barracks.commandDelay, limit: Duration = AppConstants.Barracks.commandWait,
             look: @escaping @Sendable (URL) -> [BarrackCommands.Found] = { BarrackCommands.found(in: $0) }) async {
        (self.path, last) = (path, .looking)
        guard !path.isEmpty else { return }
        try? await Task.sleep(for: delay)
        guard !Task.isCancelled else { return }
        let answer = await Self.answer(within: limit) { look(URL(fileURLWithPath: path)) }
        guard !Task.isCancelled, path == self.path else { return }
        last = answer.map(State.found) ?? .unread
    }

    /// nil: not in time. A read that hangs (a disk that is away) cannot be
    /// stopped; it is left behind on a thread of its own.
    private static func answer(within limit: Duration, _ look: @escaping @Sendable () -> [BarrackCommands.Found]) async -> [BarrackCommands.Found]? {
        let (answers, first) = AsyncStream<[BarrackCommands.Found]?>.makeStream()
        Thread.detachNewThread { first.yield(look()); first.finish() }
        let timer = Task { try? await Task.sleep(for: limit); first.yield(nil); first.finish() }
        defer { timer.cancel() }
        for await answer in answers { return answer }
        return nil
    }
}
