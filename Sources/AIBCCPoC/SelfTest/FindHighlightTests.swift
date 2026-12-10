import Foundation
import AppKit
import WebKit

/// FD-01b: the bundled renderer paints the list-search words and the ⌘F
/// text in a real web view, as Highlight does in SwiftUI (FD-01a).
@MainActor
enum FindHighlightTests {
    static func webView() async -> TestResult {
        let start = ContinuousClock.now
        let title = "렌더된 문서: 검색어 밑줄·찾기 채움·현재 위치, 겹침, 글자 그대로, 재렌더 뒤 유지, 찾기 닫으면 검색어만"
        guard let directory = Bundle.main.resourceURL?.appendingPathComponent(AppConstants.Paths.rendererDirectory, isDirectory: true)
        else { return .make("FD-01b", title, status: .fail, cause: .app, evidence: ["reason": "no bundle"], startedAt: start) }
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        web.loadFileURL(directory.appendingPathComponent(AppConstants.Paths.rendererEntry), allowingReadAccessTo: directory)
        var waited = 0
        while true {
            let ready = (try? await web.evaluateJavaScript("typeof window.aibccMark")) as? String == "function"
            if ready, !web.isLoading { break }
            guard waited < 100 else {
                return .make("FD-01b", title, status: .fail, cause: .app, evidence: ["reason": "renderer did not load"], startedAt: start)
            }
            waited += 1
            try? await Task.sleep(for: .milliseconds(50))
        }
        var failures: [String] = []
        func js(_ script: String) async -> Any? { try? await web.evaluateJavaScript(script) }
        func run(_ label: String, _ call: String, count: Int, terms: Int) async {
            let result = await js(call) as? [String: Any]
            let got = [result?["count"] as? Int ?? -1, result?["terms"] as? Int ?? -1]
            if got != [count, terms] { failures.append("\(label) → \(got)") }
        }
        func expect(_ label: String, _ script: String, _ want: String) async {
            let got = await js(script).map { "\($0)" } ?? "nil"
            if got != want { failures.append("\(label) → \(got)") }
        }
        let source = "# Needle 제목\n\nA needle here and NEEDLE.\n\n찾기 a.b( 와 axb( 비교\n\n```\ncode needle\n```\n"
        let plain = "document.getElementById('doc').textContent"
        let show = { (marks: String, keep: Bool) in
            "window.aibccShow({source: \(Self.quoted(source)), keepScroll: \(keep), marks: \(marks)})"
        }
        // Words: every place, in headings and code too; one place each.
        await run("words", show("{terms: ['needle'], find: '', current: -1}", false), count: 4, terms: 4)
        await expect("words marks", "document.querySelectorAll('mark.aib-term').length", "4")
        await expect("text kept", "\(plain).includes('A needle here and NEEDLE.')", "1")
        // Find text: its places are what ⌘G steps; the current one is orange.
        await run("find", "window.aibccMark({terms: ['needle'], find: 'NEEDLE', current: 2, reveal: true})", count: 4, terms: 4)
        await expect("current", "Array.from(document.querySelectorAll('mark.aib-current')).map(m => m.textContent).join('|')", "NEEDLE")
        await expect("find fills", "document.querySelectorAll('mark.aib-find.aib-term').length", "4")
        // Overlap: the piece that is both keeps both looks; the rest is one or the other.
        await run("overlap", "window.aibccMark({terms: ['needle'], find: 'needle here', current: 0, reveal: false})", count: 1, terms: 4)
        await expect("both", "Array.from(document.querySelectorAll('mark.aib-term.aib-find')).map(m => m.textContent).join('|')", "needle")
        await expect("find only", "Array.from(document.querySelectorAll('mark.aib-find:not(.aib-term)')).map(m => m.textContent).join('|')", " here")
        await expect("current pieces", "Array.from(document.querySelectorAll('mark.aib-current')).map(m => m.textContent).join('')", "needle here")
        // ⌘G alone moves the current place and keeps the painted pieces.
        let before = await js("document.querySelectorAll('mark').length").map { "\($0)" } ?? "nil"
        await run("move", "window.aibccMark({terms: ['needle'], find: 'needle here', current: 0, reveal: true})", count: 1, terms: 4)
        await expect("move keeps", "document.querySelectorAll('mark').length", before)
        await run("move 2", "window.aibccMark({terms: ['needle'], find: 'NEEDLE', current: 3, reveal: true})", count: 4, terms: 4)
        await run("move 3", "window.aibccMark({terms: ['needle'], find: 'NEEDLE', current: 1, reveal: true})", count: 4, terms: 4)
        await expect("moved", "Array.from(document.querySelectorAll('mark.aib-current')).map(m => m.textContent).join('|')", "needle")
        await expect("one current", "document.querySelectorAll('mark.aib-current').length", "1")
        // Taken literally: "a.b(" is not a pattern.
        await run("literal", "window.aibccMark({terms: [], find: 'a.b(', current: 0, reveal: false})", count: 1, terms: 0)
        // A reload paints again with the same marks.
        await run("reload", show("{terms: ['needle'], find: 'needle', current: 1, reveal: false}", true), count: 4, terms: 4)
        await expect("reload current", "document.querySelectorAll('mark.aib-current').length", "1")
        // Closing find leaves the words; nothing marked leaves no marks and the same text.
        await run("closed", "window.aibccMark({terms: ['needle'], find: '', current: -1, reveal: false})", count: 4, terms: 4)
        await expect("no find", "document.querySelectorAll('mark.aib-find, mark.aib-current').length", "0")
        await run("none", "window.aibccMark({terms: [], find: '', current: -1, reveal: false})", count: 0, terms: 0)
        await expect("no marks", "document.querySelectorAll('mark').length", "0")
        await expect("text same", "\(plain).includes('A needle here and NEEDLE.') && \(plain).includes('code needle')", "1")
        // Within a block a match runs across code, bold and link edges; never across blocks or line breaks.
        let joined = "`aibccShow`는 렌더 뒤 **중요**한 [링크](https://example.com)를 연다\n\n문단 끝\n\n시작 문단\n\n첫 줄  \n둘째 줄\n"
        await run("joined", "window.aibccShow({source: \(Self.quoted(joined)), keepScroll: false, marks: {terms: ['중요한'], find: 'aibccShow는', current: 0}})",
                  count: 1, terms: 1)
        await expect("joined pieces", "Array.from(document.querySelectorAll('mark[data-place=\"0\"]')).map(m => m.textContent).join('|')", "aibccShow|는")
        await run("bold", "window.aibccMark({terms: [], find: '중요한 링크를', current: 0, reveal: false})", count: 1, terms: 0)
        await run("blocks", "window.aibccMark({terms: [], find: '끝시작', current: 0, reveal: false})", count: 0, terms: 0)
        await run("line break", "window.aibccMark({terms: [], find: '줄둘째', current: 0, reveal: false})", count: 0, terms: 0)
        // White space as shown: a line break inside a paragraph is one space.
        await run("soft break", "window.aibccShow({source: 'foo\\nbar  baz\\n\\nqux', keepScroll: false, marks: {terms: [], find: 'foo bar baz', current: 0}})",
                  count: 1, terms: 0)
        await run("no space", "window.aibccMark({terms: [], find: 'foobar', current: 0, reveal: false})", count: 0, terms: 0)
        let decomposed = "세션".decomposedStringWithCanonicalMapping
        await run("NFD", "window.aibccShow({source: \(Self.quoted("NFD " + decomposed + " 기록")), keepScroll: false, marks: {terms: [], find: '세션', current: 0}})",
                  count: 1, terms: 0)
        await run("finding class", "window.aibccMark({terms: ['기록'], find: '세션', current: 0, reveal: false})", count: 1, terms: 1)
        await expect("finding class on", "document.getElementById('doc').classList.contains('aib-finding')", "1")
        await run("restore link doc", "window.aibccShow({source: \(Self.quoted(joined)), keepScroll: false, marks: {terms: [], find: '', current: -1}})",
                  count: 0, terms: 0)
        await expect("finding class off", "document.getElementById('doc').classList.contains('aib-finding')", "0")
        await expect("link kept", "document.querySelector('a').getAttribute('href')", "https://example.com")
        // A long record and a one-letter search: painted fast enough to type through.
        let timing = await js("""
            (() => {
              const lines = Array.from({ length: 2000 }, (_, i) => `- 세션 기록 ${i} 줄에 a 하나`).join("\\n");
              window.aibccShow({ source: Array.from({ length: 5000 }, (_, i) => `줄 ${i} banana`).join("\\n\\n"), keepScroll: true, marks: { terms: [], find: "", current: -1 } });
              const wide = performance.now();
              const many = window.aibccMark({ terms: [], find: "a", current: 0, reveal: false });
              window.aibccLastWide = [Math.round(performance.now() - wide), many.count];
              window.aibccShow({ source: lines, keepScroll: true, marks: { terms: [], find: "", current: -1 } });
              const started = performance.now();
              const result = window.aibccMark({ terms: ["세션"], find: "a", current: 5, reveal: false });
              return [Math.round(performance.now() - started), result.count];
            })()
            """) as? [Int] ?? []
        let wide = await js("window.aibccLastWide") as? [Int] ?? []
        let paintLimit = 1000
        if timing.count != 2 || timing[1] != 2000 || timing[0] > paintLimit { failures.append("2000 places → \(timing) (limit \(paintLimit) ms)") }
        // A document opens at its top, even with the bar open and the text found in it.
        _ = await js("""
            window.aibccReveals = 0; window.aibccFrame = false;
            const reveal = Element.prototype.scrollIntoView;
            Element.prototype.scrollIntoView = function (...args) { window.aibccReveals += 1; return reveal.apply(this, args); };
            window.requestAnimationFrame(() => { window.aibccFrame = true; });
            // Frames do not run in a web view outside a window: queue them and run them by hand.
            window.aibccFrames = [];
            window.requestAnimationFrame = (callback) => window.aibccFrames.push(callback);
            window.cancelAnimationFrame = (id) => { window.aibccFrames[id - 1] = () => {}; };
            0
            """)
        let long = (1...200).map { "줄 \($0)" }.joined(separator: "\n\n") + "\n\nneedle 끝\n"
        await run("open with find", "window.aibccShow({source: \(Self.quoted(long)), keepScroll: false, marks: {terms: ['needle'], find: 'needle', current: 0}})",
                  count: 1, terms: 1)
        _ = await js("window.aibccFrames.splice(0).forEach((callback) => callback(0)); 0")
        await expect("no reveal on open", "window.aibccReveals", "0")
        let frames = await js("window.aibccFrame").map { "\($0)" } ?? "nil"
        await run("⌘G reveals", "window.aibccMark({terms: ['needle'], find: 'needle', current: 0, reveal: true})", count: 1, terms: 1)
        await expect("revealed", "window.aibccReveals", "1")
        // A reload restores its scroll a frame later; ⌘G in between must win.
        _ = await js("window.aibccFrames.splice(0); window.scrollTo(0, 0); 0")
        await run("reload", "window.aibccShow({source: \(Self.quoted(long)), keepScroll: true, marks: {terms: ['needle'], find: 'needle', current: 0}})",
                  count: 1, terms: 1)
        await run("⌘G before the frame", "window.aibccMark({terms: ['needle'], find: 'needle', current: 0, reveal: true})", count: 1, terms: 1)
        _ = await js("window.aibccFrames.splice(0).forEach((callback) => callback(0)); 0")
        await expect("reveal kept", "window.scrollY > 0", "1")
        // Dark: where a word and the find text overlap, the fill is still the find text's.
        web.appearance = NSAppearance(named: .darkAqua)
        await run("dark", show("{terms: ['needle'], find: 'needle', current: 1}", false), count: 4, terms: 4)
        await expect("dark applies", "window.matchMedia('(prefers-color-scheme: dark)').matches", "1")
        await expect("dark overlap fill", "getComputedStyle(document.querySelector('mark.aib-term.aib-find:not(.aib-current)')).backgroundColor", "rgba(255, 217, 51, 0.8)")
        await expect("dark current fill", "getComputedStyle(document.querySelector('mark.aib-current')).backgroundColor", "rgb(255, 159, 10)")
        await expect("dark word alone", "getComputedStyle(document.querySelector('mark.aib-term')).boxShadow.includes('46, 181, 165')", "1")
        return .make("FD-01b", title, status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | "), "paint_2000_ms": timing.first.map(String.init) ?? "-",
                                "paint_wide": wide.map(String.init).joined(separator: " ms / "), "animation_frames_run": frames],
                     startedAt: start)
    }

    /// No menu item already means ⌘F, ⌘G or ⇧⌘G (a menu key would beat the
    /// reader's find, or be shadowed by it).
    static func menus() -> TestResult {
        let start = ContinuousClock.now
        func items(_ menu: NSMenu?) -> [NSMenuItem] { (menu?.items ?? []).flatMap { [$0] + items($0.submenu) } }
        let clashes = items(NSApp.mainMenu).filter { item in
            let key = item.keyEquivalent.lowercased()
            var modifiers = item.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control])
            if item.keyEquivalent == "G" || item.keyEquivalent == "F" { modifiers.insert(.shift) }
            return (key == "f" && modifiers == [.command]) || (key == "g" && (modifiers == [.command] || modifiers == [.command, .shift]))
        }.map(\.title)
        return .make("FD-01d", "메뉴에 ⌘F·⌘G·⇧⌘G를 쓰는 다른 항목 없음(본문 찾기와 충돌 없음)",
                     status: clashes.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["menu_items": "\(items(NSApp.mainMenu).count)", "clashes": clashes.joined(separator: ", ")], startedAt: start)
    }

    /// A JavaScript string literal for `text`.
    private static func quoted(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text])) ?? Data("[\"\"]".utf8)
        return String((String(data: data, encoding: .utf8) ?? "[\"\"]").dropFirst().dropLast())
    }
}
