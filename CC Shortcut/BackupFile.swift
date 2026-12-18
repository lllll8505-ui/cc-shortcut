//
//  BackupFile.swift
//  CC Shortcut
//

import Foundation

nonisolated struct BackupFile: Codable {
    var rules: [ShortcutRule]
    var mouse: MouseSettings?

    static func decode(_ data: Data) throws -> BackupFile {
        if let file = try? JSONDecoder().decode(BackupFile.self, from: data) {
            return file
        }
        // Backups from 1.1.3 and earlier are a bare array of rules.
        let rules = try JSONDecoder().decode([ShortcutRule].self, from: data)
        return BackupFile(rules: rules, mouse: nil)
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
