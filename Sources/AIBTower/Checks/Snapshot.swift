import AIBShared
import AppKit
import SwiftUI

/// `aibtw --snapshot <png> [--data <aib items --all --json file>] [--light]
/// [--items-off] [--first] [--open]`: draws the board into a file, off screen. For looking at the
/// design and for the README; no window, no permission, nothing is written
/// but the picture.
@MainActor
enum Snapshot {
    static func run(_ arguments: [String]) -> Int32 {
        guard let out = value("--snapshot", in: arguments) else { return 2 }
        let report: ItemsReport?, now: Date
        if let path = value("--data", in: arguments) {
            report = (try? String(contentsOfFile: path, encoding: .utf8)).flatMap { AibJSON.parse($0, as: ItemsReport.self) }
            now = .now
        } else {
            (report, now) = (Fixture.report, Fixture.now)
        }
        guard let report else { print("the data could not be read"); return 1 }
        let board = Board.make(report, seen: SeenState(), now: now)
        let opened: Set<String> = arguments.contains("--open") ? Set(board.changes.prefix(1).map(\.id) + ["activity"]) : []
        let content = BoardContent(board: board, itemsOn: !arguments.contains("--items-off"), note: nil, now: now, opened: opened)
            .frame(width: 820).background(Tokens.work)
        let light = arguments.contains("--light")
        NSApplication.shared.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        let host = NSHostingView(rootView: content.environment(\.colorScheme, light ? .light : .dark))
        host.appearance = NSApplication.shared.appearance
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 1 }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]), (try? png.write(to: URL(fileURLWithPath: out))) != nil else { return 1 }
        print("\(Int(host.bounds.width))x\(Int(host.bounds.height)) \(out)")
        return 0
    }

    private static func value(_ name: String, in arguments: [String]) -> String? {
        arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
    }
}
