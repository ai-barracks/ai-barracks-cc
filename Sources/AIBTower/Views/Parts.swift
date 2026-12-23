import AIBShared
import AppKit
import SwiftUI

/// Small pieces the rows share.
struct BarrackTag: View {
    let name: String
    var body: some View {
        Text(name).font(Tokens.Font.meta).foregroundStyle(Tokens.teal).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Tokens.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
    }
}

struct SectionTitle: View {
    let title: String
    let count: Int
    var tint = Tokens.textSecondary
    var body: some View {
        HStack(spacing: Tokens.Spacing.s) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Tokens.textPrimary)
            Text("\(count)").font(Tokens.Font.numeric).foregroundStyle(count == 0 ? Tokens.textTertiary : tint)
            Spacer()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct Card<Content: View>: View {
    var accent: Color?
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Tokens.Spacing.m)
            .background(Tokens.panel, in: RoundedRectangle(cornerRadius: Tokens.Radius.card))
            .overlay(alignment: .leading) {
                if let accent { RoundedRectangle(cornerRadius: 2).fill(accent).frame(width: 3).padding(.vertical, 8) }
            }
            .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.card).strokeBorder(Tokens.line))
    }
}

struct QuietButton: View {
    let title: String
    let symbol: String
    var help = ""
    let action: () -> Void
    var body: some View {
        Button(action: action) { Label(title, systemImage: symbol).font(Tokens.Font.meta) }
            .buttonStyle(.borderless).foregroundStyle(Tokens.textSecondary).help(help.isEmpty ? title : help)
    }
}

/// What the app can open or copy. It answers nothing itself: the answer is
/// given in the conversation, and the agent writes it down.
@MainActor
enum Actions {
    static func openRecord(_ barrack: String, _ source: String) {
        let file = source.range(of: #":\d+$"#, options: .regularExpression).map { String(source[..<$0.lowerBound]) } ?? source
        guard file.hasPrefix("sessions/"), !file.contains("..") else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: barrack).appendingPathComponent(file))
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static var commandCenter: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: TowerInfo.commandCenterID) }

    /// CommandCenter shows this session: the pane that runs it, or its record
    /// and where it is open (2.13; an older one just comes to the front). Sent
    /// to that app by name: another app may claim the same scheme.
    static func openInCommandCenter(_ barrack: String, _ session: String) {
        guard let app = commandCenter, let link = sessionLink(barrack, session) else { return }
        NSWorkspace.shared.open([link], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    nonisolated static func sessionLink(_ barrack: String, _ session: String) -> URL? {
        var parts = URLComponents()
        (parts.scheme, parts.host) = ("aibcc", "session")
        parts.queryItems = [URLQueryItem(name: "barrack", value: barrack), URLQueryItem(name: "id", value: session)]
        return parts.url
    }

    /// Pasted into the agent's conversation, it says which question this answers.
    static func replyText(_ record: Item.Record) -> String { "질문 @\(record.id) \"\(record.text)\"에 대한 답: " }
}
