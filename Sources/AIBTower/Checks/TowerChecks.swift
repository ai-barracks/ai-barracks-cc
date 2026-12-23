import Foundation

/// `aibtw --selftest`: the board's rules, without a window. This toolchain
/// has no XCTest (Command Line Tools only), so the checks live in the app,
/// as CommandCenter's do. Prints one line each; exit 1 when one fails.
struct TowerChecks {
    private var failures: [String] = []
    private var count = 0

    static func run() async -> Int32 {
        var checks = TowerChecks()
        checks.decisions(); checks.changes(); checks.seen(); checks.activity(); checks.times(); checks.store()
        await checks.commands()
        print(checks.failures.isEmpty ? "ALL PASS (\(checks.count))" : "\(checks.failures.count) of \(checks.count) FAILED")
        return checks.failures.isEmpty ? 0 : 1
    }

    private mutating func expect(_ ok: Bool, _ what: String, _ got: @autoclosure () -> String = "") {
        count += 1
        if !ok { failures.append(what) }
        print((ok ? "PASS " : "FAIL ") + what + (ok ? "" : ": " + got()))
    }

    private var board: Board? { Fixture.report.map { Board.make($0, seen: SeenState(), now: Fixture.now) } }

    private mutating func decisions() {
        guard let board else { return expect(false, "aib 1.17의 JSON을 읽는다") }
        expect(board.decisions.map(\.text) == ["문서 정리", "PR 4건을 올릴까요?"], "지금 입력을 기다리는 세션이 먼저, 그다음 질문", "\(board.decisions.map(\.text))")
        expect(board.decisions.first?.record == nil && board.decisions.first?.waiting == true, "질문을 적지 않고 멈춘 세션은 이유를 지어내지 않는다")
        expect(board.oldDecisions.map(\.text) == ["옛 질문"], "오래된 질문은 접지만 버리지 않는다")
        expect(board.decisions.last?.session?.done == "보고까지. 올리지 않는다", "질문 옆에 그 세션의 완료 기준이 있다")
        // The question's own session is waiting: one row, not two.
        guard var report = Fixture.report else { return }
        report = report.replacingLive(of: "claude-20261222-100000-aaaaaaaa", state: "blocked", ts: Fixture.now.timeIntervalSince1970 - 30)
        let both = Board.make(report, seen: SeenState(), now: Fixture.now).decisions.filter { $0.barrack == "open-source" }
        expect(both.count == 1 && both[0].waiting && both[0].record != nil, "질문을 적고 기다리는 세션은 한 줄이다", "\(both.count)")
    }

    private mutating func changes() {
        guard let board else { return }
        expect(board.changes.map(\.title) == ["aib 1.16.0 출시 완료", "리모트 토글은 조사만 하고 넣지 않기로 함"], "새 결과: 최신 먼저, 하지 않기로 한 것도 결과",
               "\(board.changes.map(\.title))")
        let release = board.changes.first { $0.title.hasPrefix("aib 1.16.0") }
        expect(release?.kind == .result && release?.gaps == ["실제 서버 확인 1건 미실시"], "완료와 확인하지 못한 것이 함께 보인다")
        expect(!board.changes.contains { $0.title == "문서 정리" }, "입력을 기다리는 세션은 결정할 것에만 있다")
        expect(!board.changes.contains { $0.title == "출시" }, "표식을 쓴 세션은 세션 줄로 또 나오지 않는다")
        expect(!(board.changes + board.looked).contains { $0.title.hasPrefix("codex-20261222") }, "아무것도 적지 않은 세션은 결과가 아니다")
        expect(!(board.changes + board.looked).contains { $0.title.contains("PR 4건") }, "답이 없는 질문은 결과에 섞이지 않는다")
        expect(board.unread.map(\.barrack) == ["gone"] && board.problems.map(\.barrack) == ["aib"], "읽지 못한 배럭과 틀린 참조를 따로 알린다", "\(board.unread) \(board.problems)")
        guard let report = Fixture.report else { return }
        // A result and a gap beside an open question: both show.
        let mixed = Board.make(report.adding(to: "a1a1a1a", ["id": "f6f6f6f", "kind": "gap", "text": "권한 확인 못 함", "details": [String](), "at": "2026-12-23T08:00", "session": "claude-20261222-100000-aaaaaaaa", "source": "sessions/claude-20261222-100000-aaaaaaaa.md:15"]), seen: SeenState(), now: Fixture.now)
        expect(mixed.decisions.contains { $0.text.hasPrefix("PR 4건") } && mixed.changes.contains { $0.kind == .gap && $0.gaps == ["권한 확인 못 함"] }, "질문에 딸린 미확인도 달라진 것에 나온다", "\(mixed.changes.map(\.title))")
        // The newest result is the title; what it settles stays beside it.
        let settled = Board.make(report.adding(to: "b2b2b2b", ["id": "9a9a9a9", "kind": "result", "text": "1.16.1도 출시함", "details": [String](), "at": "2026-12-23T09:00", "session": "claude-20261222-120000-bbbbbbbb", "source": "sessions/claude-20261222-120000-bbbbbbbb.md:40"]), seen: SeenState(), now: Fixture.now)
        let newest = settled.changes.first { $0.item?.id == "b2b2b2b" }
        expect(newest?.title == "1.16.1도 출시함" && newest?.detail == "앞서: aib 1.16.0 출시 완료", "새 결과가 제목이고 앞의 결과가 곁에 남는다", "\(newest?.title ?? "nil") / \(newest?.detail ?? "nil")")
        // What aib or another model saw fail is news of its own, also for a session already looked at.
        let failed = report.replacing("claude-20261222-120000-bbbbbbbb", ["run": ["origin": "aib_run", "at": "2026-12-23T09:30", "command": "make t", "result": "fail", "exit": 2, "seconds": 3.0] as [String: Any],
                                                                             "cross": ["origin": "reviewer", "by": "codex", "at": "2026-12-23T09:31", "verdict": "not_met", "summary": "빠진 것", "stale": false] as [String: Any]])
        let looked = SeenState().marking(board.changes, in: board, now: Fixture.now)
        let after = Board.make(failed, seen: looked, now: Fixture.now).changes
        expect(after.map(\.kind) == [.reviewed, .checkFailed] && after.map(\.origin) == [.reviewer, .aibRun], "확인한 뒤에 생긴 실패는 다시 알린다", "\(after.map(\.title))")
        expect(board.changes.allSatisfy { $0.origin == .agent }, "나머지는 에이전트의 말이다")
    }

    private mutating func seen() {
        guard let report = Fixture.report, let first = board else { return }
        let looked = SeenState().marking(first.changes, in: first, now: Fixture.now)
        let after = Board.make(report, seen: looked, now: Fixture.now)
        expect(after.changes.isEmpty && after.looked.count == first.changes.count + first.looked.count, "확인하면 비고, 지난 결과로 남는다")
        expect(after.decisions == first.decisions, "확인해도 답 없는 질문은 사라지지 않는다")
        let line: [String: Any] = ["id": "8b8b8b8", "kind": "gap", "text": "하나 더", "details": [String](), "at": "2026-12-23T09:20", "session": "claude-20261222-120000-bbbbbbbb", "source": "sessions/claude-20261222-120000-bbbbbbbb.md:41"]
        let moved = Board.make(report.adding(to: "b2b2b2b", line), seen: looked, now: Fixture.now)
        expect(moved.changes.map(\.title) == ["aib 1.16.0 출시 완료"], "본 뒤에 한 줄이 더 붙으면 다시 새 결과다", "\(moved.changes.map(\.title))")
        // A barrack that cannot be read this time keeps what it had, and says so.
        let broken = report.failing("/b/oss", "could not be read").keeping(report)
        let kept = Board.make(broken, seen: looked, now: Fixture.now)
        expect(kept.decisions == first.decisions && kept.unread.map(\.barrack) == ["open-source", "gone"], "읽지 못한 배럭의 질문은 사라지지 않는다", "\(kept.decisions.map(\.text)) \(kept.unread.map(\.barrack))")
        // One row only: the rest stays new.
        let one = SeenState().marking([first.changes[0]], in: first, now: Fixture.now)
        expect(Board.make(report, seen: one, now: Fixture.now).changes.count == first.changes.count - 1, "한 줄만 확인하면 나머지는 그대로다")
        // Much later, nothing seen yet: not everything of two weeks is news.
        let later = Board.make(report, seen: SeenState(), now: Fixture.now.addingTimeInterval(3 * 86400))
        expect(later.changes.isEmpty && !later.looked.isEmpty, "처음 열 때는 하루 안의 것만 새것이다")
    }

    private mutating func activity() {
        guard let board else { return }
        expect(board.activity.map(\.state) == [.waiting, .working, .quiet], "입력 대기, 작업 중, 조용함", "\(board.activity.map(\.state))")
        expect(board.activity.last?.since.map { When.span(since: $0, now: Fixture.now) } == "1일째", "오래 조용한 세션의 기간")
    }

    private mutating func times() {
        let cases = [("2026-12-23T09:42", "방금"), ("2026-12-23T09:12", "30분 전"), ("2026-12-23T01:05", "오늘 01:05"),
                     ("2026-12-22T23:59", "어제 23:59"), ("2026-12-19T10:12", "12-19 10:12"), ("2026-12-23T11:00", "오늘 11:00")]
        for (text, want) in cases { let got = When.label(When.date(text), now: Fixture.now); expect(got == want, "시각 \(text) → \(want)", got) }
        expect(When.date("2026-12-23T09:42").map { Calendar(identifier: .gregorian).component(.year, from: $0) } == 2026, "맥의 달력 설정과 상관없이 서기로 읽는다")
        expect(When.date("어제") == nil && When.label(nil, now: Fixture.now) == "시각 없음", "시각이 없으면 없다고 한다")
    }

    private mutating func store() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aibtw-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SeenStore(url: folder.appendingPathComponent("a/seen.json"))
        expect(store.load() == SeenState(), "본 기록이 없으면 새로 시작한다")
        let state = SeenState(checkedAt: Date(timeIntervalSince1970: 1_797_900_000), revisions: ["/b#x": "r1"])
        do { try store.save(state) } catch { return expect(false, "본 기록 저장", "\(error)") }
        expect(store.load() == state, "본 기록이 그대로 돌아온다")
        // Another copy of the app looked at something else meanwhile.
        do { try store.save(SeenState(checkedAt: state.checkedAt, revisions: ["/b#y": "r2"])) } catch { return expect(false, "본 기록 저장", "\(error)") }
        expect(store.load()?.revisions == ["/b#x": "r1", "/b#y": "r2"], "다른 창에서 확인한 것을 지우지 않는다", "\(String(describing: store.load()?.revisions))")
        try? FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: store.url.path)
        expect(store.load() == nil, "읽지 못한 본 기록을 없는 것으로 치지 않는다")
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.url.path)
        try? Data(#"{"schema":2}"#.utf8).write(to: store.url)
        expect(store.load() == nil, "모르는 형식의 본 기록은 덮어쓰지 않는다")
    }

    private mutating func commands() async {
        expect(AibItems.classify(output: "[ERR]  Unknown command: items\nRun 'aib --help'", status: 1) == .failure(.tooOld), "옛 aib")
        expect(AibItems.classify(output: "zsh:1: command not found: aib", status: 127) == .failure(.noAib), "aib 없음")
        expect(AibItems.classify(output: "", status: -2) == .failure(.failed("aib가 60초 안에 답하지 않았습니다")), "시간 초과")
        expect(AibItems.classify(output: "\u{1B}[0;31m[ERR]\u{1B}[0m boom", status: 1) == .failure(.failed("[ERR] boom")), "실패한 이유")
        expect(AibItems.classify(output: #"{"schema":2,"barracks":[]}"#, status: 0) != .success(ItemsReport(schema: 2, barracks: [])), "모르는 schema는 읽지 않는다")
        let on = await AibItems.isOn { _ in ("notice\n" + #"{"schema":1,"items":"on"}"#, 0) }
        expect(ActivityLabel.text(.waiting, since: nil, now: Fixture.now) == "입력 대기 · 시각 없음", "시각을 몰라도 상태는 말한다")
        let old = await AibItems.isOn { _ in (#"{"schema":1,"recall":"off"}"#, 0) }
        expect(on == true && old == nil, "표식 스위치: 켜짐과 모름을 구분한다")
        let link = Actions.sessionLink("/b/한글 & 공백", "claude-1")
        let parts = link.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        expect(link?.scheme == "aibcc" && link?.host() == "session" && parts?.queryItems?.map(\.value) == ["/b/한글 & 공백", "claude-1"], "CommandCenter로 가는 링크", "\(String(describing: link))")
        expect(AibItems.readCommand == "AIB_NO_UPDATE_CHECK=1 AIB_NO_PROMPT=1 aib items --all --json --days 14", "읽기 명령", AibItems.readCommand)
    }
}

private extension ItemsReport {
    /// The same report with one JSON value changed (the types are read-only).
    func edited(_ change: (inout [String: Any], Bool) -> Void) -> ItemsReport {
        guard let raw = Fixture.report == self ? Fixture.raw : nil, var root = raw as? [String: Any], var barracks = root["barracks"] as? [[String: Any]] else { return self }
        for b in barracks.indices {
            for key in ["items", "sessions"] {
                guard var rows = barracks[b][key] as? [[String: Any]] else { continue }
                for r in rows.indices { change(&rows[r], key == "items") }
                barracks[b][key] = rows
            }
        }
        root["barracks"] = barracks
        return (try? JSONSerialization.data(withJSONObject: root)).flatMap { try? JSONDecoder().decode(ItemsReport.self, from: $0) } ?? self
    }

    func adding(to id: String, _ record: [String: Any]) -> ItemsReport {
        edited { row, isItem in
            guard isItem, row["id"] as? String == id, var records = row["records"] as? [[String: Any]] else { return }
            records.append(record)
            row["records"] = records
            if record["kind"] as? String == "gap" { row["open_gaps"] = (row["open_gaps"] as? [String] ?? []) + [record["id"] as? String ?? ""] }
        }
    }

    func replacing(_ session: String, _ values: [String: Any]) -> ItemsReport {
        edited { row, isItem in if !isItem, row["id"] as? String == session { row.merge(values) { $1 } } }
    }

    func failing(_ path: String, _ error: String) -> ItemsReport {
        ItemsReport(schema: schema, barracks: barracks.map { $0.path == path ? BarrackReport(name: $0.name, path: path, error: error) : $0 })
    }

    func replacingLive(of session: String, state: String, ts: TimeInterval) -> ItemsReport {
        edited { row, isItem in
            if !isItem, row["id"] as? String == session { row["live"] = ["origin": "hook", "state": state, "at": "x", "ts": ts, "running": true] as [String: Any] }
        }
    }
}
