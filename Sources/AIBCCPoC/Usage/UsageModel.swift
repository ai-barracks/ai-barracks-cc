import Foundation
import Observation

/// The "토큰 사용량" page's numbers. Shared: a first run takes a while, and
/// closing the page must neither lose it nor start a second one beside it.
@MainActor
@Observable
final class UsageModel {
    typealias Runner = @Sendable (_ days: Int) async -> Result<UsageReport, UsageClient.Failure>

    static let shared = UsageModel()

    /// The period on screen; `report` is of this period or nil.
    private(set) var days = AppConstants.Usage.defaultPeriod
    private(set) var report: UsageReport?
    private(set) var failure: UsageClient.Failure?
    private(set) var isLoading = false
    @ObservationIgnored private let runner: Runner

    init(runner: @escaping Runner = { await UsageClient.run(days: $0) }) { self.runner = runner }

    /// One aib at a time. A period picked meanwhile is read after it.
    func load(days wanted: Int) async {
        if wanted != days {
            days = wanted
            report = nil
        }
        failure = nil
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        var asked: Int
        var result: Result<UsageReport, UsageClient.Failure>
        repeat {
            asked = days
            result = await runner(asked)
        } while asked != days
        switch result {
        case let .success(read): report = read
        case let .failure(reason): failure = reason
        }
    }

    func reload() async { await load(days: days) }
}
