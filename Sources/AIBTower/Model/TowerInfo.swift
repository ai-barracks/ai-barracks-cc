import Foundation

/// The app's names, in one place: the display name may still change.
enum TowerInfo {
    static let name = "AI Barracks Tower"
    static let short = "aibtw"
    /// A development build keeps its own record of what was looked at.
    static var supportFolder: String { Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true ? "aibtw-dev" : "aibtw" }
    /// aib with `aib items`.
    static let minimumAib = "1.17.0"
    static let commandCenterID = "com.aibarracks.commandcenter2"

    /// How far back results and sessions are read; open questions always are.
    static let days = 14
    static let refreshActive: Duration = .seconds(30)
    static let refreshBackground: Duration = .seconds(120)
    static let commandTimeout: TimeInterval = 60
    /// A question this old folds away: it may be long settled.
    static let oldQuestion: TimeInterval = 14 * 86400
    /// Before the first "확인함", only this much counts as new.
    static let firstLook: TimeInterval = 86400
    /// aib's own limit (AIB_LIVE_STALE_WORKING): silent longer is not "작업 중".
    static let workingFresh: TimeInterval = 180
}
