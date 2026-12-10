import Foundation
import SwiftUI

/// FD-01a (2026-12-10, user: "history나 wiki나 rules에서 본문내용을 확인할때
/// … cmd+f 눌러서 찾기 기능 … highlight도 … 검색기능에서 찾았을때도
/// highlight되면 왜 이 내용들이 검색기능에 의해 찾아진 본문인지"). The places
/// the list-search words and the find text paint, and what ⌘G steps through.
enum HighlightTests {
    static func run() -> [TestResult] { [places(), findState()] }

    /// (offset, length) pairs, so cases read as numbers.
    private static func spans(_ ranges: [Range<String.Index>], in text: String) -> [[Int]] {
        ranges.map { [text.distance(from: text.startIndex, to: $0.lowerBound), text.distance(from: $0.lowerBound, to: $0.upperBound)] }
    }

    static func places() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        func expect(_ label: String, _ got: [[Int]], _ want: [[Int]]) {
            if got != want { failures.append("\(label) → \(got)") }
        }
        // Any case, literally (no pattern syntax), not overlapping, nothing for blank.
        expect("case", spans(Highlight.ranges(of: "needle", in: "Needle a NEEDLE"), in: "Needle a NEEDLE"), [[0, 6], [9, 6]])
        expect("blank", spans(Highlight.ranges(of: "  ", in: "a  b"), in: "a  b"), [])
        expect("empty", spans(Highlight.ranges(of: "", in: "abc"), in: "abc"), [])
        expect("literal", spans(Highlight.ranges(of: "a.b", in: "axb a.b"), in: "axb a.b"), [[4, 3]])
        expect("paren", spans(Highlight.ranges(of: "f(", in: "f( f("), in: "f( f("), [[0, 2], [3, 2]])
        expect("repeat", spans(Highlight.ranges(of: "aa", in: "aaaa"), in: "aaaa"), [[0, 2], [2, 2]])
        expect("hangul", spans(Highlight.ranges(of: "세션", in: "이전 세션과 세션"), in: "이전 세션과 세션"), [[3, 2], [7, 2]])
        // Words that overlap or touch are one place.
        expect("merge", spans(Highlight.termRanges(["foo", "oob"], in: "foobar"), in: "foobar"), [[0, 4]])
        expect("touch", spans(Highlight.termRanges(["로그인", "버그"], in: "로그인버그 버그"), in: "로그인버그 버그"), [[0, 5], [6, 2]])
        expect("no words", spans(Highlight.termRanges([], in: "abc"), in: "abc"), [])
        // ⌘G steps through the find text, or the words while it is blank.
        let text = "xx foo bar foo"
        expect("targets words", spans(Highlight.targets(in: text, terms: ["foo"], find: " "), in: text), [[3, 3], [11, 3]])
        expect("targets find", spans(Highlight.targets(in: text, terms: ["foo"], find: "o b"), in: text), [[5, 3]])
        // Overlap: a piece can be a word and the find text at once.
        let pieces = Highlight.segments(of: text, terms: ["foo"], find: "oo b").map { segment in
            "\(text[segment.range])|\(segment.term ? "T" : "")\(segment.find ? "F" : "")\(segment.target.map(String.init) ?? "")"
        }
        let wantPieces = ["xx |", "f|T", "oo|TF0", " b|F0", "ar |", "foo|T"]
        if pieces != wantPieces { failures.append("segments \(pieces)") }
        let wordPieces = Highlight.segments(of: "a foo", terms: ["foo"], find: "").map { "\($0.target.map(String.init) ?? "-")" }
        if wordPieces != ["-", "0"] { failures.append("word targets \(wordPieces)") }
        if Highlight.segments(of: "", terms: ["x"], find: "x") != [] { failures.append("empty text has pieces") }
        // Places run across rows in order.
        let rows = [("Log#0", "a foo"), ("Log#1", "none"), ("Decisions#0", "foo FOO")]
        let found = Highlight.places(in: rows, terms: ["foo"], find: "").map { "\($0.row)/\($0.index)" }
        if found != ["Log#0/0", "Decisions#0/0", "Decisions#0/1"] { failures.append("places \(found)") }
        let findPlaces = Highlight.places(in: rows, terms: ["foo"], find: "none").map { "\($0.row)/\($0.index)" }
        if findPlaces != ["Log#1/0"] { failures.append("find places \(findPlaces)") }
        // The painted text keeps its characters; the current place is painted as such.
        let painted = Highlight.attributed("foo foo", terms: ["foo"], find: "", current: 1)
        if String(painted.characters) != "foo foo" { failures.append("painted text \(String(painted.characters))") }
        let backgrounds = painted.runs.map { $0[Highlight.Fill.self] }
        if backgrounds != [Highlight.termFill, nil, Highlight.currentFill] { failures.append("painted runs \(backgrounds.count)") }
        let finding = Highlight.attributed("foo bar", terms: ["foo"], find: "bar", current: 0).runs.map { $0[Highlight.Fill.self] }
        if finding != [nil, nil, Highlight.currentFill] { failures.append("words keep only the underline while finding \(finding.count)") }
        let plain = Highlight.attributed("abc", terms: [], find: "", current: nil)
        if plain.runs.count != 1 || plain.runs.first?[Highlight.Fill.self] != nil { failures.append("plain painted") }
        return .make("FD-01a", "찾기·강조 위치 = 대소문자 무시·글자 그대로·겹침 없이, 검색어는 겹치거나 붙으면 한 곳, 찾는 말이 비면 검색어 위치로 이동, 겹친 조각은 둘 다 표시",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// The bar's rules: typing is searched once it settles; Return right
    /// after (the Return that committed a Hangul syllable) stays on the
    /// first place; ⌘G wraps; the words step only with the bar closed and
    /// never mix with the find text; another document starts over.
    static func findState() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        func check(_ label: String, _ ok: Bool) { if !ok { failures.append(label) } }
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        var find = FindState()
        // The words: stepped from the line under the header while the bar is closed.
        find.update(count: 3)
        check("closed paints no place", find.marks(terms: ["a"]).current == -1)
        find.stepTerms(1)
        check("first word", find.activePlace == 0 && find.marks(terms: ["a"]).find.isEmpty)
        find.stepTerms(-1)
        check("words wrap back", find.current == 2)
        check("word label", find.termLabel(places: 3) == "검색어 3/3")
        let rows = [Highlight.Place(row: "Log#0", index: 0), Highlight.Place(row: "Log#1", index: 0), Highlight.Place(row: "Log#1", index: 1)]
        check("History shows the stepped word", find.place(in: rows) == rows[2])
        // Opening the bar leaves the words: no place until something is found.
        find.open()
        check("open clears words", find.activePlace == -1 && find.label.isEmpty && find.place(in: rows) == nil)
        find.stepTerms(1)
        check("words not stepped while open", find.activePlace == -1)
        find.query = "foo"
        check("typing alone does not search", !find.isFinding && find.activeFind.isEmpty)
        find.submit(now: t0)
        check("Return searches at once, first place", find.isFinding && find.activeFind == "foo" && find.current == 0)
        find.update(count: 4)
        find.submit(now: t0.addingTimeInterval(0.1))
        check("Return within the grace stays", find.current == 0)
        find.submit(now: t0.addingTimeInterval(1))
        check("Return steps", find.current == 1)
        find.step(-1); find.step(-1)
        check("⌘G wraps", find.current == 3 && find.label == "4/4" && find.spokenLabel == "4개 중 4번째")
        find.update(count: 2)
        check("fewer places clamp", find.current == 0)
        find.query = "foo  "
        find.settle(now: t0.addingTimeInterval(2))
        check("new text from the first place", find.current == 0 && find.activeFind == "foo  ")
        find.update(count: 0)
        check("nothing found", find.label == "없음")
        find.query = "   "
        find.settle(now: t0.addingTimeInterval(3))
        check("blank is not finding", !find.isFinding && find.activePlace == -1)
        find.query = "bar"
        find.advance(1)
        check("⌘G searches unsettled text first", find.activeFind == "bar" && find.current == 0)
        find.update(count: 2)
        find.advance(1)
        check("⌘G then steps", find.current == 1)
        // Another document while typing: what is typed is searched there, without a scroll.
        find.query = "baz"
        let revealBefore = find.marks(terms: []).reveal
        find.restart(reveal: false)
        find.settle(now: t0.addingTimeInterval(4))
        check("switch keeps typed text, no scroll", find.activeFind == "baz" && find.marks(terms: []).reveal == revealBefore)
        // Until the new text reports its count, ⌘G does not step with the old one.
        find.update(count: 2)
        find.query = "qux"
        find.settle(now: t0.addingTimeInterval(5))
        find.step(1)
        check("no stepping on the old count", find.current == 0)
        find.update(count: 5)
        find.step(1); find.step(1)
        check("steps once counted", find.current == 2)
        // A blank text changes nothing painted: it must not wait for a count.
        find.query = " "
        find.settle(now: t0.addingTimeInterval(6))
        check("clearing the find text repaints", find.counting)
        find.update(count: 3)  // the document reports the words' places
        find.query = "  "
        find.settle(now: t0.addingTimeInterval(7))
        find.close()
        find.stepTerms(1)
        check("words step after a blank text", find.activePlace == 0)
        find.open()
        find.close()
        check("closed", !find.isPresented && find.marks(terms: []).find.isEmpty)
        let reveal = find.marks(terms: []).reveal
        find.restart(reveal: true)
        check("restart reveals", find.marks(terms: []).reveal == reveal + 1 && find.current == 0)
        return .make("FD-01c", "찾기 막대: 입력이 멈추면 찾기, 한글 확정 Return은 첫 위치 유지, ⌘G 순환, 검색어 이동은 막대가 닫혔을 때만·찾기와 섞이지 않음",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }
}
