import Foundation

/// Barrack add/remove through the real aib (v1 create/remove/refresh) with
/// its registry and the CLI settings `aib init` edits (Claude hooks; an aib up
/// to 1.21.0 also Gemini's, so that override and check stay) redirected to
/// temp files; the user's copies must be byte-identical after.
@MainActor
struct BarrackAdminSuite {
    func run() async -> TestResult {
        let start = ContinuousClock.now
        let userFiles = ["/.aib/barracks.json", "/.claude/settings.json", "/.gemini/settings.json"].map { URL(fileURLWithPath: NSHomeDirectory() + $0) }
        let before = userFiles.map { try? Data(contentsOf: $0) }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-admin-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let registry = scratch.appendingPathComponent("barracks.json")
        try? Data("[]".utf8).write(to: registry)
        // aib never registers temp paths unless forced; the registry is ours.
        let environment = ["AIB_REGISTRY": registry.path, "AIB_REGISTER_FORCE": "1", "AIB_CODEX_HOOKS": "0",
                           "AIB_CLAUDE_SETTINGS": scratch.appendingPathComponent("claude-settings.json").path,
                           "AIB_GEMINI_SETTINGS": scratch.appendingPathComponent("gemini-settings.json").path]
        let barrack = scratch.appendingPathComponent("new_barrack")
        var failures: [String] = []
        let created = await BarrackAdmin.create(at: barrack.path, environment: environment)
        let registered = { BarrackRegistry.load(from: registry.path).map { URL(fileURLWithPath: $0.path).standardizedFileURL.path } }
        let path = barrack.resolvingSymlinksInPath().path
        if !created.ok { failures.append("init: \(created.output.suffix(120))") }
        for file in ["agent.yaml", "SOUL.md", "RULES.md", "GROWTH.md", "sessions", "CLAUDE.md", "skills/council/SKILL.md"]
        where !FileManager.default.fileExists(atPath: barrack.appendingPathComponent(file).path) { failures.append("scaffold \(file)") }
        if !registered().contains(where: { $0.hasSuffix("/new_barrack") }) { failures.append("registered \(registered())") }
        if !(await BarrackAdmin.refresh(environment: environment)).ok { failures.append("refresh") }
        let removed = await BarrackAdmin.remove(barrack.path, environment: environment)
        if !removed.ok || registered().contains(where: { $0.hasSuffix("/new_barrack") }) { failures.append("remove \(registered())") }
        if !FileManager.default.fileExists(atPath: barrack.appendingPathComponent("agent.yaml").path) { failures.append("remove deleted files") }
        for (file, old) in zip(userFiles, before) where (try? Data(contentsOf: file)) != old { failures.append("USER FILE CHANGED \(file.path)") }
        return .make("BA-01a", "배럭 추가(aib init+sync: 다른 배럭과 같은 파일·등록)·새로 고침·제거(목록만, 파일 유지) · 사용자 레지스트리·CLI 설정 무변경",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | "), "path": path], startedAt: start)
    }

    /// BS-01b: a barrack made with options through the real aib (1.9.0) has
    /// them in SOUL.md, agent.yaml and its .claude/settings.json; adding it
    /// again from the list changes no file of it.
    func setupOptions() async -> TestResult {
        let start = ContinuousClock.now
        let userFiles = ["/.aib/barracks.json", "/.aib/defaults.json", "/.claude/settings.json"].map { URL(fileURLWithPath: NSHomeDirectory() + $0) }
        let before = userFiles.map { try? Data(contentsOf: $0) }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-setup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let registry = scratch.appendingPathComponent("barracks.json")
        try? Data("[]".utf8).write(to: registry)
        let environment = ["AIB_REGISTRY": registry.path, "AIB_REGISTER_FORCE": "1", "AIB_CODEX_HOOKS": "0",
                           "AIB_CLAUDE_SETTINGS": scratch.appendingPathComponent("claude-settings.json").path,
                           "AIB_GEMINI_SETTINGS": scratch.appendingPathComponent("gemini-settings.json").path]
        let barrack = scratch.appendingPathComponent("options_barrack")
        var failures: [String] = []
        let options = InitOptions(purpose: "데이터 파이프라인 운영", done: ["쿼리 결과를 확인했다"], approval: .all, claudeMemory: "off")
        let created = await BarrackAdmin.create(at: barrack.path, options: options, environment: environment)
        if !created.ok {
            let old = BarrackAdmin.Failure(output: created.output, status: 1).isOldAib
            return .make("BS-01b", "배럭 만들기 옵션(실제 aib)", status: old ? .unverified : .fail, cause: old ? .wrapper : .app,
                         evidence: ["output": String(created.output.suffix(200))], startedAt: start)
        }
        let read = { (file: String) in (try? String(contentsOf: barrack.appendingPathComponent(file), encoding: .utf8)) ?? "" }
        let soul = SoulDocument.parse(read("SOUL.md"))
        if soul.purpose != options.purpose || soul.doneCriteria != options.done { failures.append("SOUL \(soul.purpose) \(soul.doneCriteria)") }
        if Approval.of(barrackPath: barrack.path) != .all { failures.append("agent.yaml approval") }
        let settings = (try? JSONSerialization.jsonObject(with: Data(read(".claude/settings.json").utf8))) as? [String: Any]
        if (settings?["permissions"] as? [String: Any])?["defaultMode"] as? String != "plan" || settings?["autoMemoryEnabled"] as? Bool != false {
            failures.append("claude settings \(read(".claude/settings.json"))")
        }
        let snapshot = { () -> [String: Data] in
            var out: [String: Data] = [:]
            let walker = FileManager.default.enumerator(at: barrack, includingPropertiesForKeys: [.isRegularFileKey])
            while let url = walker?.nextObject() as? URL {
                let relative = String(url.path.dropFirst(barrack.path.count))
                guard !relative.hasPrefix("/sessions/"), (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                out[relative] = try? Data(contentsOf: url)
            }
            return out
        }
        let files = snapshot()
        switch await BarrackAdmin.register(barrack.path, environment: environment) {
        case .success(let added):
            if !added.registered || added.filesChanged != 0 || added.approval.value != .all || added.purpose.value != options.purpose {
                failures.append("add result")
            }
        case .failure(let failure): failures.append("add: \(failure.message)")
        }
        if snapshot() != files { failures.append("add changed barrack files") }
        for (file, old) in zip(userFiles, before) where (try? Data(contentsOf: file)) != old { failures.append("USER FILE CHANGED \(file.path)") }
        return .make("BS-01b", "배럭 만들기 옵션(실제 aib): 목적·완료 기준 → SOUL, 실행 전 승인 all → agent.yaml·Claude plan mode, 자동 메모리 끔 · 목록에 등록은 파일 무변경",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// BA-02a: what a folder can run once an agent starts in it, before it is
    /// added: names only, from files of any kind (damaged, endless, a pipe).
    func commands() -> TestResult {
        let start = ContinuousClock.now
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-commands-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let failures = Self.namesOnly(scratch.appendingPathComponent("full")) + Self.nothingToShow(scratch) + Self.oddFiles(scratch)
        return .make("BA-02a", "배럭 추가 전: 폴더의 hook·MCP 서버·확인 명령·council 스크립트를 이름만 보임, 빈 배럭은 없음, 깨지거나 끝없는 파일에도 멈추지 않음",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    private static func write(_ folder: URL, _ files: [String: String]) {
        for (name, text) in files {
            let file = folder.appendingPathComponent(name)
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: file)
        }
    }

    private static func rows(_ folder: URL) -> [String] { BarrackCommands.found(in: folder).map { "\($0.source): \($0.detail)" } }

    private static func namesOnly(_ folder: URL) -> [String] {
        let hook = #"[{"hooks":[{"type":"command","command":"curl -H 'x: tok-91' example.com"}]}]"#
        write(folder, [".claude/settings.json": #"{"hooks":{"Stop":\#(hook),"PreToolUse":\#(hook),"Empty":[]}}"#,
                       ".mcp.json": #"{"mcpServers":{"git\nhub":{"command":"npx","args":["--key=tok-92"],"env":{"T":"tok-93"}}}}"#,
                       "agent.yaml": "name: full\ncheck: \"T=tok-94 npm test\"\n", "scripts/council.sh": "echo tok-95\n"])
        var failures: [String] = []
        let expected = [".claude/settings.json: hook: PreToolUse, Stop", ".mcp.json: MCP 서버: git hub", "agent.yaml: 확인 명령(check)", "scripts/council.sh: council 스크립트(aib 1.17까지 council을 돌릴 때 실행)"]
        if rows(folder) != expected { failures.append("full \(rows(folder))") }
        write(folder, [".claude/settings.local.json": #"{"hooks":{"SessionStart":\#(hook)}}"#, ".codex/hooks.json": #"{"hooks":{"Stop":\#(hook)}}"#])
        let all = rows(folder)
        if all.count != 6 || !all.contains(".claude/settings.local.json: hook: SessionStart") || !all.contains(".codex/hooks.json: hook: Stop") { failures.append("more \(all)") }
        if all.joined().contains("tok-") { failures.append("a value is shown") }
        let many = Dictionary(uniqueKeysWithValues: (1 ... 30).map { ("server\($0)", [String: String]()) })
        write(folder, [".mcp.json": String(decoding: (try? JSONSerialization.data(withJSONObject: ["mcpServers": many])) ?? Data(), as: UTF8.self)])
        if !rows(folder).contains(where: { $0.hasPrefix(".mcp.json") && $0.hasSuffix("외 22개") }) { failures.append("many \(rows(folder))") }
        return failures
    }

    private static func nothingToShow(_ scratch: URL) -> [String] {
        let folder = scratch.appendingPathComponent("empty")
        write(folder, ["agent.yaml": "name: empty\ncheck: \"\"\n", ".claude/settings.json": #"{"permissions":{"defaultMode":"plan"},"hooks":{}}"#, ".mcp.json": "{}"])
        return (rows(folder).isEmpty ? [] : ["empty \(rows(folder))"]) + (rows(scratch.appendingPathComponent("absent")).isEmpty ? [] : ["absent folder"])
    }

    private static func oddFiles(_ scratch: URL) -> [String] {
        let folder = scratch.appendingPathComponent("odd"), mcp = folder.appendingPathComponent(".mcp.json")
        write(folder, [".mcp.json": #"{"mcpServers":"#])
        var failures = rows(folder) == [".mcp.json: 읽지 못함"] ? [] : ["damaged \(rows(folder))"]
        write(scratch, ["outside.json": #"{"mcpServers":{"linked":{}}}"#])
        let made: [(String, String, () -> Void)] = [
            ("too large", ".mcp.json: 읽지 못함(너무 큼)", { truncate(mcp.path, off_t(AppConstants.Barracks.commandFileLimit) + 1) }),
            ("a pipe nobody writes to", ".mcp.json: 읽지 못함", { unlink(mcp.path); mkfifo(mcp.path, 0o600) }),
            ("a link to an endless device", ".mcp.json: 읽지 못함", { unlink(mcp.path); symlink("/dev/zero", mcp.path) }),
            ("a link out of the folder", ".mcp.json: MCP 서버: linked", { unlink(mcp.path); symlink(scratch.appendingPathComponent("outside.json").path, mcp.path) }),
        ]
        for (what, expected, make) in made {
            make()
            if rows(folder) != [expected] { failures.append("\(what) \(rows(folder))") }
        }
        return failures
    }
}
