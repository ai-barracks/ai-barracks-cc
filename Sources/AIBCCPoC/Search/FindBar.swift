import AppKit
import SwiftUI

/// What the rendered document paints (FD-01). A change of `reveal`
/// scrolls the current place into view.
struct DocumentMarks: Equatable {
    var terms: [String] = []
    var find = ""
    var current = -1
    var reveal = 0

    static let none = DocumentMarks()
}

/// What the document reported back: ⌘G places (the find text's, or the
/// words' while nothing is found), and places of the list-search words.
struct MarkResult: Equatable {
    let count: Int
    let terms: Int
}

/// The ⌘F bar of a reader, and stepping through the list-search words
/// (FD-01). The two never share a mode: ⌘G and Return step through the
/// find text only; the words have their own ↑↓ on the line under the
/// header, which shows while the bar is closed.
struct FindState: Equatable {
    var isPresented = false
    /// What is typed; searched once typing pauses (`settle`).
    var query = ""
    private(set) var settled = ""
    private(set) var settledAt: Date?
    var current = 0
    var count = 0
    /// Bumped to scroll the current place into view.
    private(set) var reveal = 0
    /// Bumped by ⌘F to put the cursor in the field again.
    private(set) var focus = 0
    /// The words' ↑↓ was used: their current place is shown.
    private(set) var steppingTerms = false
    /// What is painted changed and its places are not counted yet: `count`
    /// is the old text's, so stepping waits (`update` ends it).
    private(set) var counting = false

    var isFinding: Bool { isPresented && !Highlight.isBlank(settled) }

    /// The text to find, empty while the bar is closed or blank.
    var activeFind: String { isFinding ? settled : "" }

    /// The place painted orange: a find result, or a word being stepped.
    var activePlace: Int { isFinding || (steppingTerms && !isPresented) ? current : -1 }

    mutating func open() {
        if steppingTerms {
            steppingTerms = false
            current = 0
        }
        isPresented = true
        focus += 1
    }

    mutating func close() {
        isPresented = false
        current = 0
    }

    /// Searches what is typed, from its first place.
    mutating func settle(now: Date = .now) {
        guard settled != query else { return }
        take(now: now)
        reveal += 1
    }

    /// Another document or view: from the first place, words not stepped.
    /// What is typed is taken as it is, without a scroll — the pending
    /// `settle` of the bar then has nothing left to do.
    mutating func restart(reveal shouldReveal: Bool, now: Date = .now) {
        if settled != query { take(now: now) }
        current = 0
        steppingTerms = false
        counting = true
        if shouldReveal { reveal += 1 }
    }

    private mutating func take(now: Date) {
        let painted = activeFind
        settled = query
        settledAt = now
        current = 0
        if activeFind != painted { counting = true }
    }

    mutating func step(_ delta: Int) {
        guard count > 0, !counting else { return }
        current = ((current + delta) % count + count) % count
        reveal += 1
    }

    /// ⌘G or a button: a text typed but not yet searched is searched
    /// (its first place) instead of stepping the old one.
    mutating func advance(_ delta: Int) {
        guard settled == query else { return settle() }
        step(delta)
    }

    /// Return: the next place, except right after the text settled — a
    /// Return that committed a Hangul syllable must not skip the first one.
    mutating func submit(now: Date = .now) {
        settle(now: now)
        if let settledAt, now.timeIntervalSince(settledAt) < AppConstants.Find.commitGrace { return }
        step(1)
    }

    /// The words' ↑↓: the first press shows the first (or last) place.
    mutating func stepTerms(_ delta: Int) {
        guard count > 0, !isPresented, !counting else { return }
        if steppingTerms {
            step(delta)
        } else {
            steppingTerms = true
            current = delta < 0 ? count - 1 : 0
            reveal += 1
        }
    }

    mutating func update(count newCount: Int) {
        count = newCount
        counting = false
        if current >= newCount { current = 0 }
    }

    /// The orange place among a SwiftUI view's places (History sections):
    /// a find result, or a word stepped with ↑↓ while the bar is closed.
    func place(in places: [Highlight.Place]) -> Highlight.Place? {
        places.indices.contains(activePlace) ? places[activePlace] : nil
    }

    func marks(terms: [String]) -> DocumentMarks {
        DocumentMarks(terms: terms, find: activeFind, current: activePlace, reveal: reveal)
    }

    /// "3/12" or "없음" while finding, nothing otherwise.
    var label: String {
        guard isFinding else { return "" }
        return count > 0 ? "\(current + 1)/\(count)" : "없음"
    }

    /// What VoiceOver reads for `label`.
    var spokenLabel: String {
        guard isFinding else { return "" }
        return count > 0 ? "\(count)개 중 \(current + 1)번째" : "찾은 곳 없음"
    }

    /// The line under the header during a list search.
    func termLabel(places: Int) -> String {
        if steppingTerms, count > 0 { return "검색어 \(current + 1)/\(count)" }
        return "검색어 \(places)곳 강조 · ↑↓로 위치 이동, ⌘F로 찾기"
    }
}

/// The header button that opens the bar; ⌘F lives only while the reader is shown.
struct FindButton: View {
    @Binding var state: FindState

    var body: some View {
        Button { state.open() } label: { Label("찾기", systemImage: "magnifyingglass") }
            .keyboardShortcut("f", modifiers: .command)
            .help("본문에서 찾기 (⌘F) — 다음 ⌘G·Return, 이전 ⇧⌘G, 닫기 Esc")
    }
}

/// Above the text: the ⌘F bar while open; otherwise, during a list
/// search, how many places of the words the text shows, with ↑↓ to step
/// through them (or that it shows none: the list found the words elsewhere).
struct FindStrip: View {
    @Binding var state: FindState
    let terms: [String]
    /// Word places the text shows; nil until the text reported.
    let termCount: Int?
    /// Where else the list may have found the words, when the text shows none.
    var elsewhere = "이름·요약·파일 이름·링크 주소 등"

    var body: some View {
        if state.isPresented {
            FindBar(state: $state)
        } else if !terms.isEmpty, let termCount {
            HStack(spacing: Tokens.Spacing.s) {
                if termCount > 0 {
                    Text(state.termLabel(places: termCount)).lineLimit(1)
                    Group {
                        Button { state.stepTerms(-1) } label: { Image(systemName: "chevron.up") }.help("이전 검색어 위치")
                        Button { state.stepTerms(1) } label: { Image(systemName: "chevron.down") }.help("다음 검색어 위치")
                    }
                    .buttonStyle(.borderless)
                } else {
                    Text("표시된 본문에서 검색어를 찾지 못했습니다 — \(elsewhere)에서 일치했을 수 있습니다").lineLimit(1)
                }
            }
            .font(Tokens.Font.meta).foregroundStyle(Tokens.teal)
            .padding(.horizontal, Tokens.Spacing.m).padding(.bottom, Tokens.Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct FindBar: View {
    @Binding var state: FindState
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Tokens.Spacing.s) {
            TextField("본문에서 찾기", text: $state.query)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                // ⇧Return goes back; Return after the syllable a Hangul
                // Return committed stays on the first place (FindState.submit).
                .onSubmit {
                    if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { state.advance(-1) } else { state.submit() }
                }
                .onExitCommand { state.close() }
            Text(state.label).font(Tokens.Font.meta).monospacedDigit()
                .accessibilityLabel(state.spokenLabel)
                .foregroundStyle(state.isFinding && state.count == 0 ? Tokens.orange : Tokens.textSecondary)
                .fixedSize()
            Group {
                Button { state.advance(-1) } label: { Image(systemName: "chevron.up") }
                    .keyboardShortcut("g", modifiers: [.command, .shift]).help("이전 (⇧⌘G)")
                Button { state.advance(1) } label: { Image(systemName: "chevron.down") }
                    .keyboardShortcut("g", modifiers: .command).help("다음 (⌘G · Return)")
            }
            .disabled(!state.isFinding || state.count == 0)
            Button { state.close() } label: { Image(systemName: "xmark") }.help("닫기 (Esc)")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, Tokens.Spacing.m).padding(.bottom, Tokens.Spacing.s)
        .onChange(of: state.focus, initial: true) {
            // ⌘F again in the field: select what is there to type over it.
            if focused { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) } else { focused = true }
        }
        .task(id: state.query) {
            try? await Task.sleep(for: AppConstants.Find.settleDelay)
            guard !Task.isCancelled else { return }
            state.settle()
        }
    }
}
