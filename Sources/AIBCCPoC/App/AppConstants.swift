import Foundation

/// Every tunable value of the PoC lives here so views and tests never embed
/// magic numbers or paths.
enum AppConstants {
    enum Paths {
        /// aib's registry; `AIB_REGISTRY` points elsewhere, as it does for
        /// aib itself (demo data, isolated runs).
        static var barracksRegistry: String {
            ProcessInfo.processInfo.environment["AIB_REGISTRY"].flatMap { $0.isEmpty ? nil : $0 } ?? "~/.aib/barracks.json"
        }
        static let rendererDirectory = "MarkdownRenderer"
        static let rendererEntry = "index.html"
        static let fixturesDirectory = "Fixtures"
        static let recorderScript = "pty_recorder.py"
        static let floodScript = "flood_recorder.py"
        static let selectionScript = "selection_text.sh"
        static let python = "/usr/bin/python3"
        static let shell = "/bin/sh"
    }

    enum Environment {
        static let paneID = "AIBCC_PANE_ID"
        static let readyFile = "AIBCC_READY_FILE"
        static let signalFile = "AIBCC_SIGNAL_FILE"
        static let lang = "LANG"
        static let fallbackLocale = "en_US.UTF-8"
    }

    enum Terminal {
        static let fontSize: Float = 13
        static let minimumContrast = 1.3
        /// Points. Self-test cell math depends on these exact values.
        static let paddingX = 8
        static let paddingY = 6
        /// App shortcuts that must win over Ghostty's default keybinds
        /// (Cmd+Opt+I is Ghostty's inspector toggle; found by IN-11b).
        /// Cmd+V goes to the menu's Paste: macOS 15.4+ lets an app read what
        /// another app copied only for a user-started paste, which Ghostty's
        /// own Cmd+V binding is not taken for — pasting from a browser did
        /// nothing (beta.4 report, 2026-11-09).
        static let appReservedChords = [
            "super+alt+i", "super+alt+1", "super+alt+2", "super+alt+3", "super+alt+4", "super+alt+shift+l",
            "super+n", "super+shift+a", "super+shift+c", "super+k", "super+v",
            // Ghostty's close_window; here "정리하고 닫기".
            "super+shift+w",
        ]
        /// The Agents bar's skip-permissions checkbox (kept across launches).
        static let skipPermissionsKey = "agentSkipPermissions"
        /// Its "병렬 에이전트" checkbox (aib 1.16 `aib start --parallel`).
        static let parallelKey = "agentParallel"
        /// The agent list beside the grid: shown or hidden, and its width.
        static let agentListShownKey = "agentListShown"
        static let agentListWidthKey = "agentListWidth"
        static let agentListWidth: CGFloat = 240
        /// Slots narrower than this many columns show no size in the header.
        static let headerSizeMinColumns = 22
        /// The terminals keep this much beside the list; narrower, the list
        /// folds away (a minimum window with a wide Outputs, LY-02b).
        static let gridMinWidthBesideList: CGFloat = 480
        /// When, after a size change, the size is passed on to terminals
        /// opened inside a pane: once it settled, and again for an inner
        /// terminal that was still starting.
        static let nestedResizeDelays: [Duration] = [.milliseconds(200), .seconds(2)]
        /// How often the list rereads the aib session files' task lines.
        static let agentTaskRefresh: Duration = .seconds(2)
    }

    /// Opt-in daemon PTY backend (persistence spike, known issue #4).
    enum Daemon {
        /// The daemon backend is the default (spec v1 decision 2).
        static let execArgument = "--backend=exec"
        static let backendArgument = "--backend=daemon"
        static let socketArgumentPrefix = "--ptyd-socket="
        static let executableName = "AIBCCPtyDaemon"
        /// The release app keeps its own folder (socket, saved layout,
        /// archive); the development build (self-tests, bench) keeps AIBCCPoC,
        /// so the two never share a daemon.
        static var supportDirectory: String {
            Bundle.main.bundleIdentifier == Release.bundleIdentifier
                ? "~/Library/Application Support/\(Release.supportFolder)" : "~/Library/Application Support/AIBCCPoC"
        }
        /// Self-tests never touch the user's sessions or saved layout.
        static let selfTestSocketName = "ptyd-selftest.sock"
        static let keepSessionsOnQuitKey = "keepSessionsOnQuit"
        static let sessionStoreSuffix = ".sessions.json"
        static let logSuffix = ".log"
        static let startTimeout: TimeInterval = 3
        /// A daemon from before 2.14.2, told to quit, goes on serving for 4 seconds.
        static let quitTimeout: TimeInterval = 8
        /// How long to wait for a daemon told to quit to give up its socket.
        static let releaseTimeout: TimeInterval = 0.5
        /// A daemon from before HELLO never answers it.
        static let helloTimeout: Double = 1
        static let legacyInputRefusal = "input refused:"
        /// How long an "input refused" warning stays on a pane.
        static let noticeDuration: Duration = .seconds(6)
        static let startPollMicroseconds: useconds_t = 50_000
        /// The in-memory backend ships no xterm-ghostty terminfo to children.
        static let term = "xterm-256color"
        static let colorTerm = "truecolor"
        static let termProgram = "AIBCC"
        static let commandShell = "/bin/sh"
        static let fallbackLoginShell = "/bin/zsh"
        static let placeholderColumns: UInt16 = 80
        static let placeholderRows: UInt16 = 24
        /// Unparsed terminal output at which the app stops reading the
        /// daemon socket (end-to-end back-pressure down to the child).
        static let parseBacklogHighWater = 8 * 1024 * 1024
        static let parseBacklogLowWater = 2 * 1024 * 1024
        /// Split drags change the grid on every mouse move; save after.
        static let persistDebounce: Duration = .milliseconds(400)
    }

    enum Maintenance {
        static let aibWriteLockPrefix = "aib-write-"
        /// Shared by the development and release apps (they write the same
        /// registry); self-tests keep theirs in their own support folder.
        static let sharedSupportDirectory = "~/Library/Application Support/AIBarracks"
        static let aibWriteLockPoll: Duration = .milliseconds(100)
    }

    enum Health {
        static let firstCheckDelay: Duration = .seconds(10)
        static let interval: TimeInterval = 30
        static let toastLifetime: Duration = .seconds(10)
        static let maxToasts = 4
        /// The part of a session's file read for its task (in the first lines).
        static let taskHeadBytes = 64 * 1024
        /// How long a clicked notification waits for terminals restored at launch.
        static let attachWait: Duration = .seconds(5)
        static let attachPoll: Duration = .milliseconds(100)
    }

    enum Documents {
        static let ruleFiles = ["RULES.md", "SOUL.md", "GROWTH.md", "agent.yaml"]
        static let listWidth: CGFloat = 240
        static let historyListWidth: CGFloat = 340
        /// A dragged list keeps at most this share of its screen's width.
        static let listMaxShare: CGFloat = 0.6
        static let historyListKey = "historyListWidth"
        static let archiveListKey = "archiveListWidth"
        static let documentListKey = "documentListWidth"
        static let skillListKey = "skillListWidth"
        /// How narrow a list beside a reader may get when the window is
        /// small. Fixed-width lists kept the center's minimum near the
        /// space a minimum-size window leaves it, and the split view then
        /// looped its constraint pass until AppKit aborted (UX-02).
        static let listMinWidth: CGFloat = 120
        /// The reader beside a list keeps this much while the list can
        /// still narrow (its toolbar and a line of text need about this).
        static let detailMinWidth: CGFloat = 320
    }

    enum Files {
        static let listKey = "filesListWidth"
        static let listWidth: CGFloat = 280
        static let showHiddenKey = "filesShowHidden"
        static let sortKeyKey = "filesSortKey"
        static let sortAscendingKey = "filesSortAscending"
        /// Indent per folder level in the tree.
        static let indent: CGFloat = 14
        /// Text and Markdown larger than this are not read into the
        /// reader (Finder is offered instead).
        static let maxTextBytes = 2 * 1024 * 1024
    }

    enum Liveness {
        static let refreshInterval: TimeInterval = 2
        /// done/crashed ring only this long after the event (seconds).
        static let attentionWindow = 12 * 3600
    }

    /// "정리하고 닫기": the agent's session-end protocol before the close.
    enum WrapUp {
        /// One line (a newline would submit early). Names the barrack
        /// protocol's steps so it works in any barrack, Claude or Codex.
        /// Also what the app finds the request by in Codex's transcript.
        static let requestBody = "끝. 세션 종료 절차를 진행해 주세요 — 세션 파일의 Log·Decisions 마무리, GROWTH.md 기준 Growth Audit(wiki·RULES.md 반영, ## Wiki Extractions 작성), Ended 기록. 확인 질문 없이 끝까지 진행하세요."
        /// Said only when the app will close the terminal (2026-11-25: it
        /// was promised to a Codex whose turn end the app could not see).
        static let closingNote = "마치면 이 터미널은 앱이 닫습니다."
        static func request(closing: Bool) -> String {
            closing ? requestBody + " " + closingNote : requestBody
        }
        /// Codex without aib hooks: its transcript must show the request
        /// within this many seconds, or the app stops waiting to close.
        static let codexNotSeenTimeout: TimeInterval = 120
        /// How much of a Codex transcript's end tells whether a turn runs.
        static let transcriptTailBytes: UInt64 = 256 * 1024
        /// Codex transcripts written this recently (seconds) are watched
        /// when none is held by the terminal's own processes.
        static let recentTranscriptWindow: TimeInterval = 7 * 24 * 3600
        /// Enter goes separately, after the text: Codex treats an Enter
        /// inside a fast burst of characters as a pasted newline.
        static let submitDelay: Duration = .milliseconds(400)
        /// Seconds a finish must stand before the close: the turn's other
        /// Stop hooks and last screen settle (the real-agent run closed
        /// with "running stop hooks… 0/2" on screen).
        static let settleSeconds = 3
        /// Waiting this long (seconds) without the turn finishing gives up
        /// closing; the terminal stays.
        static let timeout: TimeInterval = 30 * 60
    }

    /// 앱 안 업데이트.
    enum Update {
        /// After launch, so the first check never slows the start.
        static let firstCheckDelay: Duration = .seconds(10)
        static let checkInterval: Duration = .seconds(24 * 3600)
        /// One GitHub API request (the latest-release lookups).
        static let requestTimeout: TimeInterval = 20
        /// `gh auth token` in the login shell; past this, check without a token.
        static let tokenTimeout: TimeInterval = 10
        /// After "aib 업데이트": reread `aib version` this often, this many times.
        static let aibWatchInterval: Duration = .seconds(5)
        static let aibWatchRounds = 120
        /// Download scratch and the one previous app kept as a backup.
        static var directory: URL {
            URL(fileURLWithPath: (Daemon.supportDirectory as NSString).expandingTildeInPath).appendingPathComponent("updates")
        }
    }

    enum Layout {
        static let minWindowWidth: CGFloat = 960
        static let minWindowHeight: CGFloat = 600
        static let sidebarMinWidth: CGFloat = 200
        static let defaultWindowWidth: CGFloat = 1440
        static let defaultWindowHeight: CGFloat = 900
        static let inspectorMinWidth: CGFloat = 300
        static let inspectorIdealWidth: CGFloat = 360
        /// Outputs may grow until only `centerReserveWidth` is left
        /// (2026-11-09 feedback: 640 pt was too narrow on a wide display).
        static let outputsMaxWidth: CGFloat = 4000
        /// Kept for the terminals and the Agents bar however wide Outputs is
        /// set (one pane ≈ 50 columns).
        static let centerReserveWidth: CGFloat = 420
        /// A sheet opened from an alert button waits for the alert to close.
        static let presentAfterAlert: TimeInterval = 0.35
        /// Narrower than this, Outputs folds away instead of squeezing in.
        static let outputsFoldWidth: CGFloat = 200
        static let outputsWidthKey = "outputsColumnWidth"
        /// What a minimum-size window leaves the center column (window
        /// minimum − sidebar − inspector). Center content must need no more
        /// (LY-01); it is not imposed as a frame — a fixed minimum made the
        /// columns' sum equal the window minimum, and a narrower window then
        /// looped AppKit's constraint pass until it aborted.
        static let detailMinWidth: CGFloat = 460
        static let barrackColumnsMinWidth: CGFloat = 640
        /// Title bar and toolbar above the columns (unified toolbar style).
        static let toolbarAllowance: CGFloat = 52
        /// A Markdown view's size when nothing is proposed.
        static let markdownIdealWidth: CGFloat = 480
        static let markdownIdealHeight: CGFloat = 400
        static let artifactListMinHeight: CGFloat = 90
        static let artifactListIdealHeight: CGFloat = 150
        static let artifactListMaxHeight: CGFloat = 260
        static let artifactDocumentMinHeight: CGFloat = 240
        static let paneSpacing: CGFloat = 1
        static let dividerHitWidth: CGFloat = 8
        static let focusHandoffAttempts = 40
        static let splitRatioRange: ClosedRange<CGFloat> = 0.2...0.8
    }

    enum Artifacts {
        static let listLimit = 50
        static let fileExtension = "md"
        static let excludedDirectories: Set<String> = [
            ".git", "node_modules", ".build", "dist", ".venv", ".claude", ".agents",
        ]
        /// Fixed barrack knowledge files have their own dedicated viewers.
        static let dedicatedViewerFiles: Set<String> = [
            "RULES.md", "SOUL.md", "GROWTH.md", "AGENTS.md", "CLAUDE.md", "GEMINI.md", "SESSIONS.md",
        ]
        static let watchLatency: TimeInterval = 0.3
        static let rendererReadyTimeout: Duration = .seconds(3)
    }

    /// The shipped v2 identity (scripts/package-app.sh VARIANT=release).
    enum Release {
        static let bundleIdentifier = "com.aibarracks.commandcenter2"
        static let supportFolder = "CommandCenter2"
    }

    enum History {
        static let hideEmptyKey = "historyHideEmpty"
        /// Characters kept before a search match in a History row's line.
        static let snippetLead = 24
    }

    /// ⌘F in a reader (FD-01).
    enum Find {
        /// Typing pauses this long before the text is searched (a long
        /// record is painted once, not on every key).
        static let settleDelay = Duration.milliseconds(150)
        /// A Return this soon after the text settled only shows the first
        /// place: with Hangul the same Return commits the last syllable.
        static let commitGrace: TimeInterval = 0.25
    }

    enum Wiki {
        /// The Wiki list order the user last picked (WikiSort raw value).
        static let sortKey = "wikiSort"
        /// Characters kept before a search match in a Wiki row's body line.
        static let snippetLead = 24
    }

    enum CrossCheck {
        /// `aib verify` waits up to 300 s for the other client; a stuck
        /// login shell must not keep the button spinning past that.
        static let timeout: TimeInterval = 330
    }

    enum CheckRun {
        /// `aib check run --timeout`: aib ends the check command and its
        /// children first and keeps the record (aib 1.14 default is 600 s).
        static let aibTimeout = 600
        /// The app's limit on aib itself: aib's limit, its TERM→KILL grace,
        /// and a slow login shell.
        static let timeout: TimeInterval = 660
    }

    /// "문맥 182K · 12분 쉼": the end of the client's own transcript.
    enum Context {
        static let refresh: Duration = .seconds(2)
        /// Read from the end in pieces of this size (one is nearly always enough).
        static let chunkBytes = 256 * 1024
        /// Nothing found in this much of the end: the size stays unknown. The
        /// longest single lines seen are 2 MB; pasted images make longer ones.
        static let limitBytes = 16 * 1024 * 1024
        /// Of a rollout, to see whether a subagent wrote it.
        static let metaBytes = 8 * 1024
        /// A Codex rollout that was not found is looked for again after this.
        static let retry: TimeInterval = 30
        /// Slots narrower than this many columns show no context in the header.
        static let headerMinColumns = 56
        /// How often the rest is counted anew while nothing else changes.
        static let clock: TimeInterval = 15
    }

    /// "토큰 사용량" (aib 1.19 `aib usage --all --json`).
    enum Usage {
        static let periods = [7, 14, 30]
        static let defaultPeriod = 14
        /// The first run reads every transcript on this Mac (about 15 s here);
        /// later ones only what changed.
        static let timeout: TimeInterval = 180
        static let sheetWidth: CGFloat = 760
        static let sheetHeight: CGFloat = 600
        static let numberWidth: CGFloat = 78
        static let barHeight: CGFloat = 4
    }

    enum Places {
        /// A tmux server that hangs must not keep "찾는 중…" forever.
        static let tmuxTimeout: TimeInterval = 5
    }

    enum Handoff {
        /// `aib handoff` preview/write (perl search over the barrack): a
        /// stuck shell must not keep the sheet loading forever.
        static let timeout: TimeInterval = 20
        static let sheetWidth: CGFloat = 640
        static let sheetHeight: CGFloat = 620
        /// Lines of one entry of the summary; the rest is in its tooltip.
        static let summaryLines = 2
        /// `sessions/.handoff/log.jsonl` (aib's folder): the sheet's choice (E1).
        static let sessionsFolder = "sessions"
        static let logFolder = ".handoff"
        static let logFile = "log.jsonl"
        static let logMode: mode_t = 0o644
        /// aib's lock on that folder: wait this long in all (20 × 50 ms), then drop the line.
        static let lockFolder = ".lock"
        /// Our lock is made under this name + pid + a random number, with our pid
        /// already in it, then renamed to `.lock` only if no `.lock` exists.
        static let lockStagingPrefix = ".lock.app."
        static let lockPidFile = "pid"
        static let lockMode: mode_t = 0o700
        static let lockAttempts = 20
        static let lockWaitMicroseconds: useconds_t = 50_000
    }

    enum Activation {
        /// Settings re-reads the schedule this often while shown (v1: 5 s).
        static let settingsRefresh: Duration = .seconds(5)
        /// v1's support directory: v1 and v2 share activation.json and its lock.
        static var directory: URL {
            URL(fileURLWithPath: ("~/Library/Application Support/com.aibarracks.commandcenter" as NSString).expandingTildeInPath)
        }
    }

    /// Terminal output archive (v1 scrollback.rs defaults).
    enum Scrollback {
        static let directory = "scrollback"
        static let selfTestDirectory = "scrollback-selftest"
        static let maxBytesPerOutput = 1024 * 1024
        static let maxTotalBytes = 100 * 1024 * 1024
        static let retention: TimeInterval = 14 * 24 * 60 * 60
        static let gcInterval: TimeInterval = 60
    }

    enum Barracks {
        /// A settings file larger than this is not read when a folder is added.
        static let commandFileLimit = 1 << 20
        /// Names (hooks, MCP servers) listed from one file.
        static let commandNames = 8
        /// While a path is typed, the folders on the way are not looked into.
        static let commandDelay: Duration = .milliseconds(200)
        /// A look that takes longer (a slow disk) no longer holds the adding.
        static let commandWait: Duration = .seconds(5)
    }

    enum Git {
        /// Changes listed in the Git destination (the counts cover all).
        static let visibleChanges = 200
        /// Filter names listed before the Git screen reads a repository.
        static let visibleFilters = 8
        /// Files listed when automatic commit or push stopped at them.
        static let visibleAutoFiles = 10
        /// Of what git says when it cannot read the status.
        static let problemLength = 300
        /// git's exit code when it gives up, after one last `fatal:` line.
        static let fatalStatus: Int32 = 128
    }

    enum CodexHooks {
        /// A Codex pane still without aib state this long after its start
        /// gets the install/trust hint (SessionStart reports at once).
        static let hintDelay: Duration = .seconds(20)
    }

    /// The user's terminal PATH, read once at launch (UserShell).
    enum UserShell {
        /// An rc file that waits (a prompt, a tmux auto-attach) must not
        /// hold the read: past this, the PATH stays unknown.
        static let timeout: TimeInterval = 10
    }

    enum ChildProcess {
        /// From the start, not from the end of the output: a descendant that
        /// keeps the pipe open must not hold a caller forever (r5).
        static let timeout: TimeInterval = 300
        static let outputLimit = 16 * 1024 * 1024
        /// Timed out or cancelled: the exit status is unknown.
        static let unknownStatus: Int32 = -2
    }

    enum SelfTest {
        static let argument = "--selftest"
        static let onlyArgumentPrefix = "--selftest-only="
        /// Set by scripts/verify-standalone.sh: the build-path resource
        /// bundle it moved aside (PK-01b).
        static let standaloneArgumentPrefix = "--standalone-check="
        static let outputDirectoryEnv = "AIBCC_SELFTEST_OUT"
        static let defaultOutputDirectory = "~/Library/Application Support/AIBCCPoC/selftest"
        static let pollInterval: Duration = .milliseconds(25)
        static let captureTimeout: Duration = .seconds(4)
        static let captureRenderGrace: Duration = .milliseconds(250)
        static let changeGrace: Duration = .milliseconds(500)
        /// A sheet's show or hide animation (see SelfTestHarness.settleSheet).
        static let sheetAnimation: Duration = .milliseconds(450)
        /// A probe child (SelfTestProbe) gets this long before it counts as hung.
        static let probeTimeout: TimeInterval = 40
        /// Longer than Ghostty's multi-click interval so consecutive click
        /// tests are never counted as one double/triple click.
        static let clickReset: Duration = .milliseconds(700)
        static let minimumChildRuntime: Duration = .seconds(1)
        /// ST-02 pre-registered candidate (final value after the v1.6.1 baseline).
        static let latencyP95BudgetMs = 50.0
        static let latencySamples = 80
        static let latencyKeyInterval: Duration = .milliseconds(6)
        static let latencyMinimumValidSamples = 15
        static let readyTimeout: Duration = .seconds(10)
        static let settleTimeout: Duration = .seconds(3)
        static let stableWindow: Duration = .milliseconds(150)
        static let resizeConvergenceBudget: Duration = .milliseconds(300)
        static let resizeSteps = 20
        static let resizeLargeSize = CGSize(width: 1400, height: 900)
        static let resizeSmallSize = CGSize(width: 980, height: 620)
    }
}
