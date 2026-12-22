import Foundation

/// `aib items --all --json` as aib 1.17 prints it (scripts/make-tower-demo.sh,
/// shortened): times relative to `now` are filled in by `report`.
enum Fixture {
    static let now = When.date("2026-12-23T09:42")!

    static let json = #"""
    {"schema":1,"as_of":"2026-12-23T09:42","barracks":[
     {"name":"open-source","path":"/b/oss","error":null,"issues":[],
      "items":[
       {"id":"a1a1a1a","revision":"r000001","state":"ask","text":"PR 4건을 올릴까요?","details":["권장: 두 건부터"],"origin":"agent","at":"2026-12-22T16:40","session":"claude-20261222-100000-aaaaaaaa","source":"sessions/claude-20261222-100000-aaaaaaaa.md:14","open_asks":["a1a1a1a"],"open_gaps":[],
        "records":[{"id":"a1a1a1a","kind":"ask","text":"PR 4건을 올릴까요?","details":["권장: 두 건부터"],"at":"2026-12-22T16:40","session":"claude-20261222-100000-aaaaaaaa","source":"sessions/claude-20261222-100000-aaaaaaaa.md:14","ref":null}]},
       {"id":"d4d4d4d","revision":"r000004","state":"ask","text":"옛 질문","details":[],"origin":"agent","at":"2026-11-01T10:00","session":"claude-20261101-100000-dddddddd","source":"sessions/claude-20261101-100000-dddddddd.md:9","open_asks":["d4d4d4d"],"open_gaps":[],
        "records":[{"id":"d4d4d4d","kind":"ask","text":"옛 질문","details":[],"at":"2026-11-01T10:00","session":"claude-20261101-100000-dddddddd","source":"sessions/claude-20261101-100000-dddddddd.md:9","ref":null}]}],
      "sessions":[
       {"id":"claude-20261222-100000-aaaaaaaa","source":"sessions/claude-20261222-100000-aaaaaaaa.md","client":"Claude Code","started":"2026-12-22 10:00","ended":null,"status":"active","task":"기여할 PR 고르기","done":"보고까지. 올리지 않는다","continues":null,"last":{"text":"[ask] PR 4건을 올릴까요?","at":"2026-12-22T16:40"},"revision":"s000001","changed":"2026-12-22T16:40","check":{"text":"시험 → 통과","result":"통과","origin":"agent"},"cross":null,"run":null,"live":null}]},
     {"name":"aib","path":"/b/aib","error":null,"issues":[{"source":"sessions/x.md:3","reason":"no record @0000000"}],
      "items":[
       {"id":"b2b2b2b","revision":"r000002","state":"result","text":"aib 1.16.0 출시 완료","details":[],"origin":"agent","at":"2026-12-23T08:10","session":"claude-20261222-120000-bbbbbbbb","source":"sessions/claude-20261222-120000-bbbbbbbb.md:20","open_asks":[],"open_gaps":["c3c3c3c"],
        "records":[{"id":"b2b2b2b","kind":"result","text":"aib 1.16.0 출시 완료","details":[],"at":"2026-12-22T21:21","session":"claude-20261222-120000-bbbbbbbb","source":"sessions/claude-20261222-120000-bbbbbbbb.md:20","ref":null},
                   {"id":"c3c3c3c","kind":"gap","text":"실제 서버 확인 1건 미실시","details":[],"at":"2026-12-23T08:10","session":"claude-20261222-120000-bbbbbbbb","source":"sessions/claude-20261222-120000-bbbbbbbb.md:22","ref":"b2b2b2b"}]},
       {"id":"e5e5e5e","revision":"r000005","state":"stopped","text":"리모트 토글은 조사만 하고 넣지 않기로 함","details":[],"origin":"agent","at":"2026-12-23T07:00","session":"claude-20261222-120000-bbbbbbbb","source":"sessions/claude-20261222-120000-bbbbbbbb.md:30","open_asks":[],"open_gaps":[],
        "records":[{"id":"e5e5e5e","kind":"stop","text":"리모트 토글은 조사만 하고 넣지 않기로 함","details":[],"at":"2026-12-23T07:00","session":"claude-20261222-120000-bbbbbbbb","source":"sessions/claude-20261222-120000-bbbbbbbb.md:30","ref":null}]}],
      "sessions":[
       {"id":"claude-20261222-120000-bbbbbbbb","source":"sessions/claude-20261222-120000-bbbbbbbb.md","client":"Claude Code","started":"2026-12-22 12:00","ended":null,"status":"active","task":"출시","done":"두 릴리스가 공개된다","continues":null,"last":{"text":"x","at":"2026-12-23T08:10"},"revision":"s000002","changed":"2026-12-23T08:10","check":{"text":"`make t` — aib check run, exit 0, 1초 → 통과","result":"통과","origin":"aib_run"},"run":{"origin":"aib_run","at":"2026-12-23T08:00","command":"make t","result":"pass","exit":0,"seconds":1.2},"cross":{"origin":"reviewer","by":"codex","at":"2026-12-22T22:00","verdict":"met","summary":"ok","stale":true},"live":{"origin":"hook","state":"working","at":"2026-12-23T09:41","ts":FRESH,"running":true}},
       {"id":"codex-20261223-080000-cccccccc","source":"sessions/codex-20261223-080000-cccccccc.md","client":"Codex CLI","started":"2026-12-23 08:00","ended":null,"status":"active","task":"문서 정리","done":null,"continues":null,"last":{"text":"세 곳 고침","at":"2026-12-23T09:00"},"revision":"s000003","changed":"2026-12-23T09:00","check":null,"run":null,"cross":null,"live":{"origin":"hook","state":"blocked","at":"2026-12-23T09:30","ts":BLOCKED,"running":true}},
       {"id":"codex-20261222-070000-dddddddd","source":"sessions/codex-20261222-070000-dddddddd.md","client":"Codex CLI","started":"2026-12-22 07:00","ended":null,"status":"active","task":null,"done":null,"continues":null,"last":null,"revision":"s000004","changed":"2026-12-22T07:00","check":null,"run":null,"cross":null,"live":{"origin":"hook","state":"working","at":"2026-12-22T07:00","ts":OLD,"running":true}}]},
     {"name":"gone","path":"/b/gone","error":"folder not found"}]}
    """#

    private static var data: Data {
        let t = now.timeIntervalSince1970
        return Data(json.replacingOccurrences(of: "FRESH", with: "\(Int(t - 60))").replacingOccurrences(of: "BLOCKED", with: "\(Int(t - 720))")
            .replacingOccurrences(of: "OLD", with: "\(Int(t - 95400))").utf8)
    }

    static var report: ItemsReport? { try? JSONDecoder().decode(ItemsReport.self, from: data) }
    static var raw: Any? { try? JSONSerialization.jsonObject(with: data) }
}
