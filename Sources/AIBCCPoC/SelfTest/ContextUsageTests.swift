import Foundation

/// CX-01: the size of a running conversation, read from the end of the
/// client's own transcript. The lines have the shape Claude Code and Codex
/// write (measured 2026-12-30), with made-up numbers and no text.
@MainActor
enum ContextUsageTests {
    static func run() async -> [TestResult] {
        [tail(), claude(), codex(), finding(), await caching(), wording(), sidecar(), await workspace()]
    }

    static let at = "2026-12-30T05:00:00.000Z"
    static let noon = Date(timeIntervalSince1970: 1_798_606_800)   // the same moment

    static func request(_ input: Int, _ write: Int, _ read: Int, at: String = at, side: Bool = false, model: String = "claude-opus-5-6") -> String {
        #"{"parentUuid":"p","isSidechain":\#(side),"type":"assistant","message":{"model":"\#(model)","id":"m","role":"assistant","content":[],"usage":{"input_tokens":\#(input),"cache_creation_input_tokens":\#(write),"cache_read_input_tokens":\#(read),"output_tokens":9}},"timestamp":"\#(at)"}"#
    }

    static let boundary = #"{"isSidechain":false,"type":"system","subtype":"compact_boundary","content":"c","compactMetadata":{"trigger":"manual","preTokens":180000,"postTokens":11000},"timestamp":"2026-12-30T05:01:00.000Z"}"#
    static let user = #"{"isSidechain":false,"type":"user","message":{"role":"user","content":"\"usage\" \"assistant\" \"compact_boundary\""},"timestamp":"2026-12-30T05:02:00.000Z"}"#

    static func count(_ input: Int, cached: Int, total: Int, at: String = at) -> String {
        #"{"timestamp":"\#(at)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\#(total),"total_tokens":\#(total)},"last_token_usage":{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"output_tokens":5,"total_tokens":\#(input + 5)}},"rate_limits":{}}}"#
    }

    static let compacted = #"{"timestamp":"2026-12-30T05:01:00.000Z","type":"compacted","payload":{"message":"","replacement_history":[]}}"#

    /// A throwaway folder for `body`.
    static func inFolder(_ body: (URL) -> Void) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-cx-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        body(root)
    }

    static func write(_ lines: [String], to file: URL, ending: String = "\n") {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data((lines.joined(separator: "\n") + ending).utf8).write(to: file)
    }

    static func result(_ id: String, _ title: String, _ failures: [String], _ start: ContinuousClock.Instant, _ more: [String: String] = [:]) -> TestResult {
        .make(id, title, status: failures.isEmpty ? .pass : .fail, cause: .app,
              evidence: ["failures": failures.joined(separator: " | ")].merging(more) { a, _ in a }, startedAt: start)
    }

    /// CX-01a: only the end of a file of any size; a line cut in the middle,
    /// one longer than a chunk, and the limit.
    static func tail() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = [], evidence: [String: String] = [:]
        inFolder { root in
            // 300 MB before the last lines (a hole: it takes no disk).
            let big = root.appendingPathComponent("big.jsonl")
            write([request(1, 1, 1)], to: big)
            if let handle = try? FileHandle(forWritingTo: big) {
                try? handle.truncate(atOffset: 300 << 20)
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(("\n" + request(2, 3_000, 179_000) + "\n" + user + "\n").utf8))
                try? handle.close()
            }
            let look = ContextUsage.look(at: big.path, client: .claude)
            evidence["bytes read of 300 MB"] = "\(look.bytesRead)"
            if look.usage != ContextUsage(tokens: 182_002, at: noon) { failures.append("large: \(String(describing: look.usage))") }
            if look.bytesRead == 0 || look.bytesRead > AppConstants.Context.chunkBytes { failures.append("large: read \(look.bytesRead) bytes") }

            // Claude is writing the last line right now.
            let cut = root.appendingPathComponent("cut.jsonl")
            write([request(2, 0, 100_000), String(request(2, 0, 200_000).prefix(210))], to: cut, ending: "")
            if ContextUsage.look(at: cut.path, client: .claude).usage?.tokens != 100_002 { failures.append("cut line") }
            // Complete, only its line break is not there yet.
            write([request(2, 0, 100_000), request(2, 0, 200_000)], to: cut, ending: "")
            if ContextUsage.look(at: cut.path, client: .claude).usage?.tokens != 200_002 { failures.append("no line break at the end") }

            // Lines longer than a chunk: the request itself, and one after it. Chunks also cut Korean letters.
            let long = root.appendingPathComponent("long.jsonl")
            let filler = String(repeating: "가나다", count: 400)
            let padded = request(5, 0, 70_000).replacingOccurrences(of: #""content":[]"#, with: #""content":["\#(filler)"]"#)
            write([request(1, 0, 1), padded, user.replacingOccurrences(of: "content\":\"", with: "content\":\"" + filler)], to: long)
            for chunk in [7, 64, 1000, 1 << 20] where ContextUsage.look(at: long.path, client: .claude, chunk: chunk).usage?.tokens != 70_005 {
                failures.append("long line, chunk \(chunk)")
            }
            let limited = ContextUsage.look(at: long.path, client: .claude, chunk: 512, limit: 2048)
            if limited.usage != nil || limited.bytesRead > 2048 { failures.append("limit: \(limited)") }

            for (name, lines) in [("empty", []), ("none", [user, user])] {
                write(lines, to: root.appendingPathComponent(name))
                if ContextUsage.look(at: root.appendingPathComponent(name).path, client: .claude).usage != nil { failures.append("\(name): not absent") }
            }
            if ContextUsage.look(at: root.path, client: .claude).usage != nil || ContextUsage.look(at: root.path + "/missing", client: .claude).usage != nil {
                failures.append("folder or missing file")
            }
        }
        return result("CX-01a", "대화 기록의 끝만 읽음: 300MB 파일, 쓰는 중에 잘린 줄, 조각보다 긴 줄, 읽는 한도", failures, start, evidence)
    }

    /// CX-01b: Claude: the last request of the main conversation.
    static func claude() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let cases: [(String, [String], Int?)] = [
            ("input + write + read", [request(1, 0, 5), request(2, 3_000, 179_000)], 182_002),
            ("a subagent's request", [request(2, 0, 90_000), request(1, 0, 7_000, side: true)], 90_002),
            ("an error Claude Code wrote itself", [request(2, 0, 90_000), request(0, 0, 0, model: "<synthetic>")], 90_002),
            ("words inside a message", [request(2, 0, 90_000), user], 90_002),
            ("after a compaction", [request(2, 0, 180_000), boundary, user], nil),
            ("the first request after a compaction", [request(2, 0, 180_000), boundary, user, request(3, 31_000, 0)], 31_003),
            ("a subagent's compaction", [request(2, 0, 90_000), boundary.replacingOccurrences(of: #""isSidechain":false"#, with: #""isSidechain":true"#)], 90_002),
            ("a request without usage", [request(2, 0, 90_000), request(0, 0, 0)], nil),
        ]
        inFolder { root in
            for (name, lines, want) in cases {
                let file = root.appendingPathComponent("c.jsonl")
                write(lines, to: file)
                let got = ContextUsage.look(at: file.path, client: .claude).usage?.tokens
                if got != want { failures.append("\(name): \(got.map(String.init) ?? "nil")") }
            }
        }
        return result("CX-01b", "Claude 문맥 크기 = 본 대화 마지막 요청의 입력+캐시 쓰기+캐시 읽기, 압축 뒤에는 다음 요청까지 비움", failures, start)
    }

    /// CX-01c: Codex: its input count has the cached part in it. It repeats
    /// the last count when a conversation is resumed: that is not a request.
    static func codex() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let later = "2026-12-30T09:00:00.000Z"
        let cases: [(String, [String], ContextUsage?)] = [
            ("cached included", [count(10, cached: 0, total: 10), count(120_000, cached: 110_000, total: 120_010)], .init(tokens: 120_000, at: noon)),
            ("repeated on resume", [count(9, cached: 0, total: 9), count(50_000, cached: 9, total: 50_009), count(50_000, cached: 9, total: 50_009, at: later)],
             .init(tokens: 50_000, at: noon)),
            ("limits only", [count(50_000, cached: 9, total: 50_009), #"{"timestamp":"\#(later)","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{}}}"#],
             .init(tokens: 50_000, at: noon)),
            ("after a compaction", [count(240_000, cached: 9, total: 240_009), compacted, count(0, cached: 0, total: 240_009)], nil),
            ("compaction just written", [count(240_000, cached: 9, total: 240_009), compacted], nil),
            ("resumed after a compaction", [count(240_000, cached: 9, total: 240_009), compacted, count(240_000, cached: 9, total: 240_009)], nil),
            ("next request", [count(240_000, cached: 9, total: 240_009), compacted, count(0, cached: 0, total: 240_009), count(20_000, cached: 5_000, total: 260_009)],
             .init(tokens: 20_000, at: noon)),
        ]
        inFolder { root in
            for (name, lines, want) in cases {
                let file = root.appendingPathComponent("rollout-x.jsonl")
                write(lines, to: file)
                let got = ContextUsage.look(at: file.path, client: .codex).usage
                if got != want { failures.append("\(name): \(String(describing: got))") }
            }
        }
        return result("CX-01c", "Codex 문맥 크기 = 마지막 요청의 input_tokens(캐시 포함), 이어 열 때 되풀이된 줄은 요청이 아님, 압축 뒤에는 비움", failures, start)
    }

    /// CX-01d: which file is this session's. Never another conversation's.
    static func finding() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        inFolder { root in
            let conversation = "0a1b2c3d-1111-4222-8333-444455556666", thread = "01a00000-0000-7000-8000-000000000001"
            let hash = "8b5a2db1d5e25e1e4d1ae1dcd47d5a3e2ed4bc0e4b8f8a0e3b7e8f8c5d8f0a11"
            let home = root.appendingPathComponent("claude"), other = root.appendingPathComponent("other"), codex = root.appendingPathComponent("codex")
            let file = home.appendingPathComponent("projects/-a/\(conversation).jsonl")
            write([request(1, 1, 1)], to: file)
            write([request(1, 1, 1)], to: home.appendingPathComponent("projects/-b/\(conversation)/subagents/agent-1.jsonl"))
            let moved = other.appendingPathComponent("projects/-c/\(conversation).jsonl")
            write([request(1, 1, 1)], to: moved)
            let environment = { @Sendable (pid: pid_t) in pid == 7 ? ["CLAUDE_CONFIG_DIR": other.path] : [:] }
            var finder = TranscriptFinder(claudeHome: home, codexHome: codex, environment: environment, open: { _ in [] })
            let claude = { (id: String, pid: pid_t) in ContextTarget(id: "t", source: .claude(conversation: id), pid: pid) }
            if finder.path(of: claude(conversation, 1)) != file.path { failures.append("claude \(finder.path(of: claude(conversation, 1)) ?? "nil")") }
            if finder.path(of: claude(conversation, 7)) != moved.path { failures.append("the agent's own CLAUDE_CONFIG_DIR") }
            for bad in ["../-a/\(conversation)", "", "*", "missing-conversation"] where finder.path(of: claude(bad, 1)) != nil { failures.append("claude '\(bad)'") }

            // Codex: aib names the session after the thread's hash, or notes the hash beside it.
            let name = "sessions/2026/12/30/rollout-2026-12-30T05-00-00-\(thread).jsonl"
            let rollout = codex.appendingPathComponent(name)
            write([count(1, cached: 0, total: 1)], to: rollout)
            let real = TranscriptFinder.hash(thread)
            if real.count != 64 || real == hash { failures.append("hash \(real)") }
            write(["1767070000000 42 \(hash) \(real)"], to: root.appendingPathComponent("b/sessions/.live/native/codex-20261230-1.wrapper"))
            let target = { (session: String?, pane: pid_t?) in
                ContextTarget(id: "t", source: .codex(session: session, barrackPath: root.appendingPathComponent("b").path), pid: 1, paneRoot: pane)
            }
            let same = { (path: String?) in path.map { CodexTranscript.canonical(URL(fileURLWithPath: $0)) } == CodexTranscript.canonical(rollout) }
            if !same(finder.path(of: target("codex-native-\(real)", nil))) { failures.append("codex by its hash") }
            if !same(finder.path(of: target("codex-20261230-1", nil))) { failures.append("codex by aib's note") }
            if finder.path(of: target("codex-native-\(hash)", nil)) != nil || finder.path(of: target("codex-20261230-2", nil)) != nil {
                failures.append("codex: another session's")
            }
            // No hash: what the pane's own process holds open, not a subagent's.
            let sub = codex.appendingPathComponent("sessions/2026/12/30/rollout-2026-12-30T05-09-00-01a00000-0000-7000-8000-000000000002.jsonl")
            write([#"{"type":"session_meta","payload":{"id":"x","source":{"subagent":{}},"thread_source":"subagent"}}"#], to: sub)
            finder.open = { $0 == 9 ? [rollout, sub] : [] }
            if !same(finder.path(of: target(nil, 9))) { failures.append("codex by open file") }
            if finder.path(of: target(nil, nil)) != nil || finder.path(of: target(nil, 8)) != nil { failures.append("codex: nothing open") }
        }
        return result("CX-01d", "세션의 대화 기록 찾기: Claude 대화 ID·CLAUDE_CONFIG_DIR, Codex 세션 해시·열린 파일, 모르면 없음", failures, start)
    }

    /// CX-01e: a file is read again only when its size or time changed.
    static func caching() async -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-cx-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("projects/-a/conversation-1.jsonl")
        write([request(1, 0, 10_000)], to: file)
        let reads = Counter()
        let finder = TranscriptFinder(claudeHome: root, codexHome: root, environment: { _ in [:] }, open: { _ in [] })
        let reader = ContextReader(finder: finder) { path, client in
            reads.add()
            return ContextUsage.look(at: path, client: client).usage
        }
        let known = ContextTarget(id: "a", source: .claude(conversation: "conversation-1"), pid: 1)
        let unknown = ContextTarget(id: "b", source: .claude(conversation: "conversation-2"), pid: 1)
        let first = await reader.read([known, unknown])
        let second = await reader.read([known, unknown])
        if first != ["a": ContextUsage(tokens: 10_001, at: noon)] || second != first { failures.append("values \(first) \(second)") }
        if reads.value != 1 { failures.append("unchanged file read \(reads.value) times") }
        write([request(1, 0, 10_000), request(1, 0, 20_000)], to: file)
        let third = await reader.read([known])
        if third["a"]?.tokens != 20_001 || reads.value != 2 { failures.append("changed: \(third), \(reads.value) reads") }
        // A file without an answer is not read over and over either.
        write([user], to: file)
        let fourth = await reader.read([known]), fifth = await reader.read([known])
        if !fourth.isEmpty || !fifth.isEmpty || reads.value != 3 { failures.append("no answer: \(fourth), \(reads.value) reads") }
        return result("CX-01e", "바뀌지 않은 대화 기록은 다시 읽지 않음, 모르는 세션은 값이 없음", failures, start, ["reads": "\(reads.value)"])
    }

    /// CX-01f: "문맥 182K · 12분 쉼".
    static func wording() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let usage = ContextUsage(tokens: 182_002, at: noon)
        let cases: [(ContextUsage, Bool, TimeInterval, String)] = [
            (usage, false, 12 * 60 + 5, "문맥 182K · 12분 쉼"), (usage, true, 12 * 60, "문맥 182K"), (usage, false, 59, "문맥 182K"),
            (usage, false, -30, "문맥 182K"), (usage, false, 3 * 3600 + 60, "문맥 182K · 3시간 쉼"), (usage, false, 50 * 3600, "문맥 182K · 2일 쉼"),
            (ContextUsage(tokens: 182_002, at: nil), false, 600, "문맥 182K"),
        ]
        for (usage, working, after, want) in cases {
            let got = usage.text(isWorking: working, now: noon.addingTimeInterval(after))
            if got != want { failures.append("\(want) ≠ \(got)") }
        }
        for (count, want) in [(0, "0"), (950, "950"), (1_000, "1K"), (4_486, "4.5K"), (9_960, "10K"), (182_002, "182K"), (999_499, "999K"), (999_600, "1M"),
                              (1_250_000, "1.3M"), (537_157_187, "537M"), (12_300_000_000, "12.3B")] where TokenCount.short(count) != want {
            failures.append("\(count) → \(TokenCount.short(count))")
        }
        return result("CX-01f", "표시: 문맥 크기 · 쉰 시간, 작업 중이면 크기만, 1분 미만은 쉰 시간 없음", failures, start)
    }

    /// CX-01g: aib's sidecar gives the conversation and the client; an older
    /// aib gives none, and nothing is shown then.
    static func sidecar() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        inFolder { root in
            let status = { (id: String, more: String) in
                #"{"session_id":"\#(id)","run_id":"r","state":"done","ts":1,"pid":0\#(more)}"#
            }
            write([status("claude-1", #","source":"claude_hook","conversation":"conversation-1""#)], to: root.appendingPathComponent("sessions/.live/claude-1.status"))
            write([status("claude-2", #","source":"claude_hook""#)], to: root.appendingPathComponent("sessions/.live/claude-2.status"))
            write([status("codex-3", #","source":"codex_hook""#)], to: root.appendingPathComponent("sessions/.live/codex-3.status"))
            let live = LivenessReader.read(barrackPath: root.path, now: 2, bootTime: 0)
            let sources = Dictionary(uniqueKeysWithValues: live.map { ($0.id, ContextTarget.source(of: $0, barrackPath: "/b")) })
            if sources["claude-1"] != .some(.claude(conversation: "conversation-1")) { failures.append("conversation") }
            if sources["claude-2"] != .some(nil) { failures.append("older aib") }
            if sources["codex-3"] != .some(.codex(session: "codex-3", barrackPath: "/b")) { failures.append("codex") }
        }
        return result("CX-01g", "aib 상태 파일의 conversation을 읽음, 옛 aib(없음)면 표시하지 않음", failures, start)
    }

    /// CX-01h: from aib's status file to the words in the list, for a real
    /// process with its own CLAUDE_CONFIG_DIR; a dead one is not looked at.
    static func workspace() async -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-cx-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let agent = Process()
        // Not a system binary: macOS hides the environment of those.
        agent.executableURL = Bundle.main.executableURL
        agent.arguments = [SelfTestProbe.argumentPrefix + SelfTestProbe.wait]
        agent.environment = ["CLAUDE_CONFIG_DIR": root.path]
        guard (try? agent.run()) != nil else { return result("CX-01h", "앱 연결", ["no child"], start) }
        defer { agent.terminate() }
        write([request(1, 0, 45_000, at: Date(timeIntervalSinceNow: -130).ISO8601Format())], to: root.appendingPathComponent("projects/-x/conversation-1.jsonl"))
        let now = Int(Date().timeIntervalSince1970)
        for (id, pid) in [("claude-1", agent.processIdentifier), ("claude-2", 999_999)] {
            write([#"{"session_id":"\#(id)","run_id":"r","state":"done","event":"Stop","ts":\#(now),"pid":\#(pid),"source":"claude_hook","conversation":"conversation-1"}"#],
                  to: root.appendingPathComponent("b/sessions/.live/\(id).status"))
        }
        let barrack = Barrack(name: "b", path: root.appendingPathComponent("b").path, description: nil)
        let model = WorkspaceModel(barracks: [barrack], daemon: nil)
        model.selectedBarrackID = barrack.id
        let targets = model.contextTargets
        if targets.count != 1 { failures.append("targets \(targets.map(\.id))") }
        await model.contexts.refresh(targets)
        let shown = model.liveness.sessions(of: barrack.id).sorted { $0.id < $1.id }.map { session in
            model.context(of: session, in: barrack).map { $0.usage.text(isWorking: $0.isWorking) }
        }
        if shown != ["문맥 45K · 2분 쉼", nil] { failures.append("shown \(shown)") }
        return result("CX-01h", "상태 파일 → 에이전트 자신의 CLAUDE_CONFIG_DIR → 목록의 글자, 끝난 프로세스는 보지 않음", failures, start)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}
