//
//  MouseSettings.swift
//  CC Shortcut
//

import Foundation
import Combine
import Carbon.HIToolbox

nonisolated enum ButtonAction: Codable, Hashable, Sendable {
    case passthrough
    case back
    case forward
    case missionControl
    case shortcut(keyCode: Int?, modifiers: Modifiers)

    var keystroke: (keyCode: Int, modifiers: Modifiers)? {
        switch self {
        case .passthrough, .missionControl: return nil
        case .back: return (kVK_ANSI_LeftBracket, .command)
        case .forward: return (kVK_ANSI_RightBracket, .command)
        case let .shortcut(keyCode, modifiers):
            guard let keyCode else { return nil }
            return (keyCode, modifiers)
        }
    }

    var isActive: Bool { self == .missionControl || keystroke != nil }
}

nonisolated struct MouseSettings: Codable, Hashable, Sendable {
    var reverseVertical = false
    var reverseHorizontal = false
    var linearScroll = false
    var linearLines = 3
    var disablePointerAcceleration = false
    var customPointerSpeed = false
    var pointerSpeed = 1.0
    /// CGEvent button number (2 = middle, 3 = back, 4 = forward, 5 = MX Master thumb) → action.
    var buttonActions: [Int: ButtonAction] = [:]

    var overridesPointer: Bool { disablePointerAcceleration || customPointerSpeed }

    init() {}

    // Decode field-by-field so settings files from older versions still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MouseSettings()
        reverseVertical = try c.decodeIfPresent(Bool.self, forKey: .reverseVertical) ?? d.reverseVertical
        reverseHorizontal = try c.decodeIfPresent(Bool.self, forKey: .reverseHorizontal) ?? d.reverseHorizontal
        linearScroll = try c.decodeIfPresent(Bool.self, forKey: .linearScroll) ?? d.linearScroll
        linearLines = try c.decodeIfPresent(Int.self, forKey: .linearLines) ?? d.linearLines
        disablePointerAcceleration = try c.decodeIfPresent(Bool.self, forKey: .disablePointerAcceleration) ?? d.disablePointerAcceleration
        customPointerSpeed = try c.decodeIfPresent(Bool.self, forKey: .customPointerSpeed) ?? d.customPointerSpeed
        pointerSpeed = try c.decodeIfPresent(Double.self, forKey: .pointerSpeed) ?? d.pointerSpeed
        buttonActions = try c.decodeIfPresent([Int: ButtonAction].self, forKey: .buttonActions) ?? d.buttonActions
    }
}

@MainActor
final class MouseSettingsStore: ObservableObject {
    @Published var settings: MouseSettings {
        didSet { if settings != oldValue { persist() } }
    }

    private let storageURL: URL

    init() {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        let dir = support.appendingPathComponent("CC Shortcut", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        storageURL = dir.appendingPathComponent("mouse.json")

        if let data = try? Data(contentsOf: storageURL),
           let decoded = try? JSONDecoder().decode(MouseSettings.self, from: data) {
            settings = decoded
        } else {
            settings = MouseSettings()
        }
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(settings) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}
