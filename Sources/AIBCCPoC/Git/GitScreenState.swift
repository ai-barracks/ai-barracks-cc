import Foundation
import Observation

/// What the Git screen shows, and for which barrack.
@MainActor
@Observable
final class GitScreenState {
    private(set) var info = GitRepository.Info()
    /// The repository's own filters, not read past until the user agrees.
    private(set) var question: GitRepository.Question?
    /// The barrack these were read for; nil until the first reading lands.
    private(set) var shownFor: Barrack.ID?

    /// Barracks with a commit, push or init under way, and the commit message
    /// being written in each. The screen goes on to another barrack meanwhile:
    /// that one is not held up, and does not commit with these words.
    private var working: Set<Barrack.ID> = []
    private var messages: [Barrack.ID: String] = [:]

    /// Numbers of the last reading asked for and of the one shown.
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var landed = 0

    func isWorking(in barrackID: Barrack.ID) -> Bool { working.contains(barrackID) }
    func begin(_ barrackID: Barrack.ID) { working.insert(barrackID) }
    func end(_ barrackID: Barrack.ID) { working.remove(barrackID) }

    func message(in barrackID: Barrack.ID) -> String { messages[barrackID] ?? "" }
    func write(_ message: String, in barrackID: Barrack.ID) { messages[barrackID] = message }
    /// Takes a message out of its box once it is committed, but not the next
    /// one, written there while the commit was under way.
    func clear(committed message: String, in barrackID: Barrack.ID) {
        if self.message(in: barrackID) == message { messages[barrackID] = nil }
    }

    /// Reads a barrack and shows the answer, unless the user has gone to
    /// another barrack or a reading asked for later is already shown. (Not
    /// "unless a later one was asked for": a folder that changes all the time
    /// would never be shown.)
    func load(_ barrackID: Barrack.ID, onScreen: () -> Bool, read: @MainActor () async -> GitRepository.Reading) async {
        guard onScreen() else { return }
        asked += 1
        let number = asked
        let reading = await read()
        guard !Task.isCancelled, onScreen(), number > landed else { return }
        landed = number
        switch reading {
        case let .info(loaded): (info, question) = (loaded, nil)
        case let .ask(asked): (info, question) = (GitRepository.Info(), asked)
        }
        shownFor = barrackID
    }
}
