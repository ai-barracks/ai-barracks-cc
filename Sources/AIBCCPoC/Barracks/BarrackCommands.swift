import Foundation
import SwiftUI

/// What working in a folder may run without anyone asking for it, shown before
/// the folder is added: hooks and MCP servers when an agent starts, the check
/// command when a session is checked, the council script by an aib before 1.18. It reads a few files and runs nothing. Names
/// only: a hook's command or a server's arguments and variables may hold secrets.
enum BarrackCommands {
    struct Found: Equatable, Sendable {
        /// The file, from the folder.
        let source: String
        let detail: String
    }

    private struct Settings {
        let file: String
        /// The JSON key whose names are listed, and what they are.
        let key: String
        let label: String
    }

    private static let settings = [".claude/settings.json", ".claude/settings.local.json", ".codex/hooks.json"]
        .map { Settings(file: $0, key: "hooks", label: "hook") } + [Settings(file: ".mcp.json", key: "mcpServers", label: "MCP 서버")]

    static func found(in folder: URL) -> [Found] {
        settings.compactMap { found($0, in: folder) } + [check(in: folder), council(in: folder)].compactMap { $0 }
    }

    private static func found(_ settings: Settings, in folder: URL) -> Found? {
        switch read(settings.file, in: folder) {
        case let .failure(failure): return unread(settings.file, failure)
        case let .success(data):
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return unread(settings.file, .unreadable) }
            guard let value = json[settings.key] else { return nil }
            guard let entries = value as? [String: Any] else { return unread(settings.file, .unreadable) }
            // An event with an empty list runs nothing.
            let names = entries.filter { ($0.value as? [Any])?.isEmpty != true }.keys.sorted()
            return names.isEmpty ? nil : Found(source: settings.file, detail: "\(settings.label): \(list(names))")
        }
    }

    private static func check(in folder: URL) -> Found? {
        let file = "agent.yaml"
        switch read(file, in: folder) {
        case let .failure(failure): return unread(file, failure)
        case let .success(data):
            let command = AgentYamlDocument.parse(String(decoding: data, as: UTF8.self)).check
            return command.trimmingCharacters(in: .whitespaces).isEmpty ? nil : Found(source: file, detail: "확인 명령(check)")
        }
    }

    private static func council(in folder: URL) -> Found? {
        let file = "scripts/council.sh"
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path, isDirectory: &isFolder), !isFolder.boolValue else { return nil }
        return Found(source: file, detail: "council 스크립트(aib 1.17까지 council을 돌릴 때 실행)")
    }

    private static func read(_ file: String, in folder: URL) -> Result<Data, BoundedFile.Failure> {
        BoundedFile.read(folder.appendingPathComponent(file).path, limit: AppConstants.Barracks.commandFileLimit)
    }

    /// Nothing to say of a file that is not there.
    private static func unread(_ file: String, _ failure: BoundedFile.Failure) -> Found? {
        switch failure {
        case .missing: nil
        case .tooLarge: Found(source: file, detail: "읽지 못함(너무 큼)")
        case .unreadable: Found(source: file, detail: "읽지 못함")
        }
    }

    private static func list(_ names: [String]) -> String {
        let limit = AppConstants.Barracks.commandNames
        return (names.prefix(limit).map { ShownLine.of($0, limit: 40) } + (names.count > limit ? ["외 \(names.count - limit)개"] : [])).joined(separator: ", ")
    }
}

/// The list in the add-barrack sheet. It tells; it does not stop anyone.
struct BarrackCommandsBox: View {
    let found: [BarrackCommands.Found]

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 4) {
                Label("이 폴더에서 작업하면 실행될 수 있는 것", systemImage: "exclamationmark.shield")
                    .font(Tokens.Font.bodyMedium).foregroundStyle(Tokens.orange)
                ForEach(found, id: \.source) { item in
                    HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.s) {
                        Text(item.source).font(.system(size: 11).monospaced()).frame(width: 190, alignment: .leading)
                        Text(item.detail).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("받아 온 폴더라면 추가하기 전에 파일을 열어 보세요. hook, MCP 서버, 확인 명령, council 스크립트만 찾습니다. 명령에는 비밀이 있을 수 있어 이름만 보입니다.")
                    .foregroundStyle(Tokens.textTertiary).fixedSize(horizontal: false, vertical: true)
            }
            .font(Tokens.Font.meta).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
