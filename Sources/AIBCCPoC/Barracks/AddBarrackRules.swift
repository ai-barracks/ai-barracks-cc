import Foundation

/// What the "배럭 추가" sheet allows at the moment, and the folder it is about.
struct AddBarrackRules {
    /// aib is registering, making or syncing a barrack.
    let running: Bool
    /// The look into the folder in the field now.
    let check: FolderCheck.State
    /// This Mac's defaults were asked for and answered (also by "none").
    let hasDefaults: Bool

    /// What aib answers is about the folder it was given: that one stays.
    var canChooseFolder: Bool { !running }
    var canRegister: Bool { !running && check != .looking }
    var canCreate: Bool { canRegister && hasDefaults }

    /// The last aib whose `aib init` may also add hooks to the global
    /// settings of CLIs other than Claude Code and Codex CLI; from the next
    /// release it sets only those two (Codex's can be opted out of).
    static let lastInitWithOtherHooks = "1.21.0"

    /// `aib init` needs the person's explicit go-ahead: an aib up to 1.21.0,
    /// or one whose version was not read (unsure = ask).
    static func initNeedsHookConsent(aib: ReleaseVersion?) -> Bool {
        guard let aib, let last = ReleaseVersion(lastInitWithOtherHooks) else { return true }
        return aib <= last
    }

    /// The folder as typed, made absolute once for the look, the preview and
    /// aib: aib runs in the home folder, the app somewhere else.
    static func folder(_ typed: String, home: String = NSHomeDirectory()) -> String {
        let path = (typed.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        return path.isEmpty || path.hasPrefix("/") ? path : (home as NSString).appendingPathComponent(path)
    }
}
