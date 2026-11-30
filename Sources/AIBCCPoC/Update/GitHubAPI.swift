import Foundation

/// GitHub's REST API, for the two "latest release" checks (this app, aib).
/// Without a token GitHub allows 60 requests an hour per network address,
/// shared with everything else on it; past that it answers 403 and the
/// check said only "HTTP 403" (2026-11-30, user, right after 2.3.0). With
/// the user's own `gh` login, or GH_TOKEN / GITHUB_TOKEN, the limit is
/// 5,000 an hour; when GitHub still refuses, the message says when to try.
enum GitHubAPI {
    static let host = "api.github.com"
    typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    static let liveSend: Send = { try await URLSession.shared.data(for: $0) }

    struct Reply: Sendable {
        let data: Data
        /// nil for a local (file://) test feed.
        let response: HTTPURLResponse?
        let authenticated: Bool
    }

    /// The token goes to the API over https only: never to a local test
    /// feed, a download host, or a look-alike name.
    static func authorizes(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == host
    }

    static func request(_ url: URL, userAgent: String, token: String?) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: AppConstants.Update.requestTimeout)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let token, authorizes(url) { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    /// GET with the user's token when there is one. A token GitHub refuses
    /// (401: expired, revoked) is dropped and the request sent without it.
    static func get(_ url: URL, userAgent: String, tokens: TokenSource = .shared, send: Send = liveSend) async throws -> Reply {
        let token = authorizes(url) ? await tokens.value() : nil
        let (data, response) = try await send(request(url, userAgent: userAgent, token: token))
        let http = response as? HTTPURLResponse
        guard token != nil, http?.statusCode == 401 else { return Reply(data: data, response: http, authenticated: token != nil) }
        await tokens.forget()
        let (retried, again) = try await send(request(url, userAgent: userAgent, token: nil))
        return Reply(data: retried, response: again as? HTTPURLResponse, authenticated: false)
    }

    /// What a non-200 answer means for the user: a rate limit says when to
    /// check again (and, signed out, how to raise it); anything else is its
    /// status code.
    static func failure(_ response: HTTPURLResponse, authenticated: Bool, timeZone: TimeZone = .current) -> UpdateError {
        let status = response.statusCode
        guard status == 403 || status == 429 else { return .feed("HTTP \(status)") }
        if let wait = response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init) {
            return .rateLimited("GitHub가 요청을 잠시 막았습니다 — \(wait)초 뒤 다시 확인하세요.")
        }
        guard response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" else { return .feed("HTTP \(status)") }
        let limit = response.value(forHTTPHeaderField: "X-RateLimit-Limit").flatMap(Int.init).map { "(시간당 \($0)회)" } ?? ""
        let reset = response.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(TimeInterval.init)
            .map { " — \(clock(Date(timeIntervalSince1970: $0), timeZone)) 이후 다시 확인하세요" } ?? ""
        let hint = authenticated ? "" : " 터미널에서 gh auth login을 하면 한도가 늘어납니다."
        return .rateLimited("GitHub API 요청 한도\(limit)를 넘었습니다\(reset).\(hint)")
    }

    static func clock(_ date: Date, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// The last line of `gh auth token` output that is a GitHub token
    /// (rc files may print around it); anything else is not sent.
    static func token(in output: String) -> String? {
        output.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .last { $0.range(of: tokenPattern, options: .regularExpression) != nil }
    }

    static let tokenPattern = "^(gh[pousr]_[A-Za-z0-9]{20,251}|github_pat_[A-Za-z0-9_]{20,244}|[0-9a-f]{40})$"

    /// GH_TOKEN / GITHUB_TOKEN, else the user's `gh` login (login shell,
    /// so Homebrew's gh is on the PATH); nil when neither is there.
    static func lookupToken() async -> String? {
        let environment = ProcessInfo.processInfo.environment
        if let found = ["GH_TOKEN", "GITHUB_TOKEN"].lazy.compactMap({ environment[$0].flatMap(token(in:)) }).first { return found }
        let (output, status) = await ProcessOutput.runWithStatus(URL(fileURLWithPath: "/bin/zsh"),
                                                                 UserShell.loginArguments("gh auth token --hostname github.com"),
                                                                 in: NSHomeDirectory(), timeout: AppConstants.Update.tokenTimeout)
        return status == 0 ? token(in: output) : nil
    }

    /// Looks the token up when a check needs it and keeps one that was
    /// found; with none, the next check looks again (a later `gh auth
    /// login` counts without a relaunch).
    actor TokenSource {
        static let shared = TokenSource(lookup: GitHubAPI.lookupToken)
        private let lookup: @Sendable () async -> String?
        private(set) var cached: String?
        private(set) var lookups = 0

        init(lookup: @escaping @Sendable () async -> String?) { self.lookup = lookup }

        func value() async -> String? {
            if let cached { return cached }
            lookups += 1
            cached = await lookup()
            return cached
        }

        func forget() { cached = nil }
    }
}
