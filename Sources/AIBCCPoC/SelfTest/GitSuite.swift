import Foundation

/// Git destination (v1 git.rs parity + monorepo fix) on throwaway repos
/// under the temp directory, with the user's git config shut out.
@MainActor
struct GitSuite {
    private let environment = [
        "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@example.com",
        "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@example.com",
    ]

    func run() async -> [TestResult] {
        [parsing(), await monorepo(), loadingPhase(), await initialize()] + (await GitTrustTests.run()) + (await GitScreenTests.run()) + (await GitAutoTests.run())
    }

    /// GT-03a (issue #1 "Git 초기화가 안된 Barrack"): the Git screen makes a
    /// barrack that is in no repository one — no commit — and offers it only
    /// when git says so in English: never a repository nested in another,
    /// never over a refusal, and a Korean git does not hide the answer.
    private func initialize() async -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-gitinit-\(UUID().uuidString)")
        let barrack = root.appendingPathComponent("barrack")
        let inner = barrack.appendingPathComponent("inner")
        defer { try? FileManager.default.removeItem(at: root) }
        try? FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        var korean = environment
        korean["LANG"] = "ko_KR.UTF-8"
        korean["LC_ALL"] = "ko_KR.UTF-8"
        let repo = GitRepository(directory: barrack.path, environment: korean)
        let before = await repo.info()
        if before.isRepo {
            return check("GT-03a", "Git 저장소 만들기", ["temp folder is already in a repository: \(before.root)"], start)
        }
        if !before.canInitialize { failures.append("not offered: \(before.problem.prefix(80))") }
        let made = await repo.initialize()
        if !made.ok { failures.append("init: \(made.output.prefix(80))") }
        let after = await repo.info()
        if !after.isRepo || after.isSubPath { failures.append("after: repo \(after.isRepo), prefix '\(after.prefix)'") }
        if URL(fileURLWithPath: after.root).resolvingSymlinksInPath().path != barrack.resolvingSymlinksInPath().path {
            failures.append("root \(after.root)")
        }
        if await repo.run(["rev-parse", "--verify", "-q", "HEAD"]).ok { failures.append("a commit was made") }
        if after.canInitialize { failures.append("offered inside a repository") }
        if await repo.initialize().ok { failures.append("second init accepted") }
        let nested = await GitRepository(directory: inner.path, environment: environment).initialize()
        if nested.ok || FileManager.default.fileExists(atPath: inner.appendingPathComponent(".git").path) {
            failures.append("nested repository")
        }
        let answers: [(String, Bool)] = [
            ("fatal: not a git repository (or any of the parent directories): .git", true),
            ("fatal: detected dubious ownership in repository at '/x'", false),
            ("fatal: 깃 저장소가 아닙니다 (또는 상위 디렉터리 중 하나도): .git", false),
            ("", false),
        ]
        for (answer, want) in answers where GitRepository.notARepository(answer) != want {
            failures.append("'\(answer.prefix(30))' read as \(want ? "a refusal" : "no repository")")
        }
        return check("GT-03a", "Git 저장소가 아닌 배럭: 저장소 만들기(커밋 없음), 다시·다른 저장소 안에서는 안 만듦, 한국어 git에서도 판정",
                     failures, start)
    }

    /// GT-02a (2026-12-03: every time Git opened it said "Git 저장소가
    /// 아닙니다" for a moment, then showed the repository — the empty Info
    /// a load starts from read as "not a repository"). Until this barrack's
    /// info has arrived the view is loading; a refresh of the same barrack
    /// keeps what is shown.
    private func loadingPhase() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let repo = GitRepository.Info(isRepo: true)
        let none = GitRepository.Info()
        let cases: [(String?, String, GitRepository.Info, GitView.Phase)] = [
            (nil, "/a", none, .loading), (nil, "/a", repo, .loading),
            ("/b", "/a", repo, .loading), ("/b", "/a", none, .loading),
            ("/a", "/a", repo, .repository), ("/a", "/a", none, .notRepository),
        ]
        for (shown, barrack, info, want) in cases where GitView.phase(shownFor: shown, barrackID: barrack, info: info) != want {
            failures.append("\(shown ?? "nil")/\(barrack)/\(info.isRepo) → \(GitView.phase(shownFor: shown, barrackID: barrack, info: info))")
        }
        return check("GT-02a", "Git 화면: 이 배럭 정보를 받기 전에는 '불러오는 중'(저장소 아님으로 보이지 않음), 받은 뒤 저장소/아님",
                     failures, start)
    }

    private func check(_ id: String, _ title: String, _ failures: [String], _ start: ContinuousClock.Instant) -> TestResult {
        .make(id, title, status: failures.isEmpty ? .pass : .fail, cause: .app,
              evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    private func parsing() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let output = ["# branch.oid abc", "# branch.head main", "# branch.upstream origin/main", "# branch.ab +2 -1",
                      "1 M. N... 100644 100644 100644 a b sub/file one.md", "1 .D N... 100644 100644 000000 a b sub/gone.md",
                      "2 R. N... 100644 100644 100644 a b R100 sub/new.md", "sub/old.md",
                      "u UU N... 100644 100644 100644 100644 a b c sub/conflict.md", "? sub/new file.txt", ""].joined(separator: "\0")
        let state = GitState.parse(output)
        if state.branch != "main" || state.upstream != "origin/main" || state.ahead != 2 || state.behind != 1 { failures.append("branch") }
        if state.changes.map(\.path) != ["sub/file one.md", "sub/gone.md", "sub/new.md", "sub/conflict.md", "sub/new file.txt"] {
            failures.append("paths \(state.changes.map(\.path))")
        }
        if state.changes.first(where: { $0.kind == .renamed })?.originalPath != "sub/old.md" { failures.append("rename origin") }
        if state.staged != 3 || state.modified != 2 || state.untracked != 1 { failures.append("counts \(state.staged)/\(state.modified)/\(state.untracked)") }
        if GitState.parse("# branch.oid (initial)\0# branch.head main\0").upstream != nil { failures.append("no upstream") }
        return check("GT-01a", "git status porcelain v2 해석(분기·ahead/behind·이름 변경·충돌·공백 경로) = v1 카운트", failures, start)
    }

    private func monorepo() async -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-git-\(UUID().uuidString)")
        let barrack = root.appendingPathComponent("barrack")
        defer { try? FileManager.default.removeItem(at: root) }
        try? FileManager.default.createDirectory(at: barrack, withIntermediateDirectories: true)
        let write = { (url: URL, text: String) in try? Data(text.utf8).write(to: url) }
        let repo = GitRepository(directory: root.path, environment: environment)
        let sub = GitRepository(directory: barrack.path, environment: environment)
        write(root.appendingPathComponent("outside.txt"), "o\n")
        write(barrack.appendingPathComponent("a.md"), "a\n")
        _ = await repo.run(["init", "-q", "-b", "main"])
        // r5: never commit unless git really targets the fixture.
        let top = await repo.run(["rev-parse", "--show-toplevel"]).output
        guard URL(fileURLWithPath: top).resolvingSymlinksInPath().path == root.resolvingSymlinksInPath().path else {
            return check("GT-01b", "모노레포 배럭", ["fixture repo is not \(root.path): \(top)"], start)
        }
        _ = await repo.run(["add", "-A"])
        _ = await repo.run(["commit", "-q", "-m", "root: initial"])
        write(root.appendingPathComponent("outside.txt"), "o2\n")
        _ = await repo.run(["add", "outside.txt"])
        write(barrack.appendingPathComponent("a.md"), "a2\n")
        write(barrack.appendingPathComponent("b.md"), "b\n")
        let before = await sub.info()
        if before.prefix != "barrack/" || !before.isSubPath { failures.append("prefix \(before.prefix)") }
        if before.state.changes.map(\.path).sorted() != ["barrack/a.md", "barrack/b.md"] { failures.append("filtered \(before.state.changes.map(\.path))") }
        let committed = await sub.commit(message: "barrack: change")
        if !committed.ok { failures.append("commit: \(committed.output.prefix(80))") }
        let files = await repo.run(["show", "--name-only", "--format=", "HEAD"]).output.split(separator: "\n").map(String.init).sorted()
        if files != ["barrack/a.md", "barrack/b.md"] { failures.append("commit took \(files)") }
        if await repo.run(["diff", "--cached", "--name-only"]).output != "outside.txt" { failures.append("outside staging lost") }
        let after = await sub.info()
        if !after.state.changes.isEmpty || after.log.map(\.subject) != ["barrack: change", "root: initial"] { failures.append("after \(after.log.map(\.subject))") }
        if (await sub.commit(message: "  ")).ok { failures.append("empty message accepted") }
        let pushed = await sub.push(after.state)
        if pushed.ok { failures.append("push without remote succeeded") }
        if await GitRepository(directory: FileManager.default.temporaryDirectory.path, environment: environment).info().isRepo {
            failures.append("temp dir is a repo")
        }
        return check("GT-01b", "모노레포 배럭: 변경·로그·커밋이 배럭 경로만(밖의 staged 파일은 커밋에 안 들어감), 원격 없으면 push 실패(대기 없음)",
                     failures, start)
    }
}
