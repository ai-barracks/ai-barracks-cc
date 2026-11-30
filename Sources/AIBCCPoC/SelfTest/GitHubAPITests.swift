import Foundation

/// UP-01d (2026-11-30, user: right after the 2.3.0 release the update
/// check said only "HTTP 403" — GitHub's 60-an-hour unauthenticated limit,
/// shared with everything on that address). The user's own token goes to
/// api.github.com only, a refused token is dropped, and a limit says when
/// to try again. No network: requests go to a stand-in.
enum GitHubAPITests {
    static let api = URL(string: "https://api.github.com/repos/ai-barracks/ai-barracks-cc/releases/latest")!
    static let token = "gho_" + String(repeating: "A1b2", count: 9)

    static func run() async -> TestResult {
        let start = ContinuousClock.now
        var failures = headers() + tokenParsing() + refusals()
        failures += await retries()
        return .make("UP-01d", "GitHub API: 사용자 토큰은 https api.github.com에만, 거부된 토큰(401)은 빼고 다시, 한도 초과(403·429)는 다시 확인할 시각과 gh auth login 안내",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    static func headers() -> [String] {
        var failures: [String] = []
        let sent = GitHubAPI.request(api, userAgent: "t", token: token)
        if sent.value(forHTTPHeaderField: "Authorization") != "Bearer \(token)" { failures.append("api without token") }
        let elsewhere = ["file:///tmp/feed.json", "http://api.github.com/x", "https://github.com/x", "https://api.github.com.example.com/x"]
        for text in elsewhere {
            guard let url = URL(string: text) else { failures.append("url \(text)"); continue }
            if GitHubAPI.request(url, userAgent: "t", token: token).value(forHTTPHeaderField: "Authorization") != nil {
                failures.append("token sent to \(text)")
            }
        }
        if GitHubAPI.request(api, userAgent: "t", token: nil).value(forHTTPHeaderField: "Authorization") != nil { failures.append("header without token") }
        return failures
    }

    static func tokenParsing() -> [String] {
        let cases: [(String, String?)] = [
            ("\(token)\n", token),
            ("Last login: Mon\nwelcome banner\n\(token)\n", token),
            ("github_pat_" + String(repeating: "x9_", count: 10) + "\n", "github_pat_" + String(repeating: "x9_", count: 10)),
            ("no oauth token found for github.com\n", nil),
            ("", nil),
            ("gho_short\n", nil),
            ("\(token) extra\n", nil),
        ]
        return cases.compactMap { output, expected in
            GitHubAPI.token(in: output) == expected ? nil : "token(in: \(output.prefix(30))) → \(GitHubAPI.token(in: output) ?? "nil")"
        }
    }

    static func refusals() -> [String] {
        var failures: [String] = []
        let seoul = TimeZone(identifier: "Asia/Seoul") ?? .current
        let reset = "1796017320"  // 2026-11-30T05:42:00Z = 14:42 KST
        let limited = response(403, ["X-RateLimit-Remaining": "0", "X-RateLimit-Limit": "60", "X-RateLimit-Reset": reset])
        let anonymous = GitHubAPI.failure(limited, authenticated: false, timeZone: seoul).message
        if !anonymous.contains("14:42") || !anonymous.contains("60") || !anonymous.contains("gh auth login") { failures.append("anonymous: \(anonymous)") }
        let signedIn = GitHubAPI.failure(limited, authenticated: true, timeZone: seoul).message
        if !signedIn.contains("14:42") || signedIn.contains("gh auth login") { failures.append("signed in: \(signedIn)") }
        let secondary = GitHubAPI.failure(response(429, ["Retry-After": "30"]), authenticated: true, timeZone: seoul).message
        if !secondary.contains("30초") { failures.append("retry-after: \(secondary)") }
        for (status, fields) in [(403, [String: String]()), (500, [:]), (403, ["X-RateLimit-Remaining": "12"])] {
            let error = GitHubAPI.failure(response(status, fields), authenticated: false, timeZone: seoul)
            if error != .feed("HTTP \(status)") { failures.append("\(status) \(fields) → \(error)") }
        }
        return failures
    }

    /// A refused token is dropped and the request sent again without it; a
    /// local feed never looks the token up.
    static func retries() async -> [String] {
        var failures: [String] = []
        let tokens = GitHubAPI.TokenSource { token }
        let recorder = Recorder()
        let feed = await UpdateTests.feedJSON(version: "9.9.9", base: "https://example.invalid/d")
        let send: GitHubAPI.Send = { request in
            await recorder.add(request)
            let status = request.value(forHTTPHeaderField: "Authorization") == nil ? 200 : 401
            return (feed, response(status, [:]))
        }
        do {
            let release = try await UpdateFeed.fetch(from: api, userAgent: "t", tokens: tokens, send: send)
            if release.version != ReleaseVersion("9.9.9") { failures.append("release \(release.version)") }
        } catch { failures.append("fetch threw \(error)") }
        let sent = await recorder.requests.map { $0.value(forHTTPHeaderField: "Authorization") != nil }
        if sent != [true, false] { failures.append("401 retry sent \(sent)") }
        if await tokens.cached != nil { failures.append("refused token kept") }
        let local = GitHubAPI.TokenSource { token }
        _ = try? await GitHubAPI.get(URL(fileURLWithPath: "/nonexistent/feed.json"), userAgent: "t", tokens: local, send: send)
        if await local.lookups != 0 { failures.append("local feed looked the token up") }
        return failures
    }

    static func response(_ status: Int, _ fields: [String: String]) -> HTTPURLResponse {
        HTTPURLResponse(url: api, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)
            ?? HTTPURLResponse()
    }

    actor Recorder {
        private(set) var requests: [URLRequest] = []
        func add(_ request: URLRequest) { requests = requests + [request] }
    }
}
