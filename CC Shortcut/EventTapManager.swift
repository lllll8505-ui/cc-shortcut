//
//  EventTapManager.swift
//  CC Shortcut
//
//  Captures global keyboard and mouse events via CGEventTap: remaps keys
//  based on the user's rules, and applies mouse scroll / button settings.
//

import Foundation
import CoreGraphics
import AppKit

nonisolated final class EventTapManager {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var rules: [ShortcutRule] = []
    private var mouse = MouseSettings()
    private var captureCallback: (@Sendable (Int, Modifiers) -> Void)?
    private let lock = NSLock()

    /// Tag stamped on events we synthesize, so we can recognize and skip them
    /// when they re-enter our callback (no infinite loop).
    private static let injectedTag: Int64 = 0x4343_5343_5343 // "CCSCSC"

    func updateRules(_ rules: [ShortcutRule]) {
        lock.lock()
        self.rules = rules.filter { $0.isComplete }
        let count = self.rules.count
        lock.unlock()
        NSLog("[CCShortcut] updateRules: \(count) active rule(s)")
    }

    func updateMouseSettings(_ settings: MouseSettings) {
        lock.lock()
        mouse = settings
        lock.unlock()
    }

    private func currentMouse() -> MouseSettings {
        lock.lock()
        defer { lock.unlock() }
        return mouse
    }

    /// Install a one-shot key-capture callback. While set, all key events are
    /// consumed (not remapped, not delivered to other apps) and the first
    /// keyDown is forwarded to the callback. Set to nil to leave capture mode.
    func setCaptureCallback(_ callback: (@Sendable (Int, Modifiers) -> Void)?) {
        lock.lock()
        captureCallback = callback
        lock.unlock()
        NSLog("[CCShortcut] setCaptureCallback: \(callback == nil ? "cleared" : "installed")")
    }

    private func currentRules() -> [ShortcutRule] {
        lock.lock()
        defer { lock.unlock() }
        return rules
    }

    private func currentCaptureCallback() -> (@Sendable (Int, Modifiers) -> Void)? {
        lock.lock()
        defer { lock.unlock() }
        return captureCallback
    }

    var isActive: Bool { eventTap != nil }

    func start() {
        NSLog("[CCShortcut] EventTapManager.start() called")

        guard eventTap == nil else {
            NSLog("[CCShortcut]   tap already exists — skipping")
            return
        }

        let trusted = AXIsProcessTrusted()
        NSLog("[CCShortcut]   AXIsProcessTrusted() = \(trusted)")

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.scrollWheel.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue) |
            (1 << CGEventType.otherMouseUp.rawValue) |
            (1 << CGEventType.otherMouseDragged.rawValue)

        let userInfo = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let manager = Unmanaged<EventTapManager>.fromOpaque(refcon).takeUnretainedValue()
                return manager.handle(type: type, event: event)
            },
            userInfo: userInfo
        ) else {
            NSLog("[CCShortcut]   ❌ CGEvent.tapCreate returned nil — Accessibility permission not effective for this process (likely signing/TCC mismatch)")
            return
        }

        self.eventTap = tap

        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        self.runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        NSLog("[CCShortcut]   ✓ event tap created at .cgSessionEventTap (head insert) and enabled")
    }

    func stop() {
        NSLog("[CCShortcut] EventTapManager.stop() called")
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout {
            NSLog("[CCShortcut] ⚠️ tap disabled by TIMEOUT — re-enabling")
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }
        if type == .tapDisabledByUserInput {
            NSLog("[CCShortcut] ⚠️ tap disabled by USER INPUT — re-enabling")
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .scrollWheel:
            handleScroll(event)
            return Unmanaged.passUnretained(event)
        case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            return handleMouseButton(type: type, event: event)
        case .keyDown, .keyUp:
            break
        default:
            return Unmanaged.passUnretained(event)
        }

        // Skip events we synthesized ourselves (otherwise infinite loop).
        if event.getIntegerValueField(.eventSourceUserData) == Self.injectedTag {
            let kc = Int(event.getIntegerValueField(.keyboardEventKeycode))
            let mds = Modifiers(cgFlags: event.flags)
            NSLog("[CCShortcut]   (our injected event keyCode=\(kc) mods='\(mds.symbolString)' raw=\(mds.rawValue) — pass through)")
            return Unmanaged.passUnretained(event)
        }

        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let mods = Modifiers(cgFlags: event.flags)
        let typeStr = type == .keyDown ? "DOWN" : "UP "

        NSLog("[CCShortcut] \(typeStr) keyCode=\(keyCode) mods='\(mods.symbolString)' (raw=\(mods.rawValue))")

        // Capture mode: consume the event and (on keyDown) forward to callback.
        if let capture = currentCaptureCallback() {
            NSLog("[CCShortcut]   → capture mode, forwarding")
            if type == .keyDown {
                capture(keyCode, mods)
            }
            return nil
        }

        // Remap: find a matching rule.
        let rules = currentRules()
        guard let rule = rules.first(where: {
            $0.triggerKeyCode == keyCode && $0.triggerModifiers == mods
        }), let targetKeyCode = rule.targetKeyCode else {
            NSLog("[CCShortcut]   → no rule match among \(rules.count) rules — pass through")
            return Unmanaged.passUnretained(event)
        }

        NSLog("[CCShortcut]   ★ MATCH! trigger='\(rule.triggerModifiers.symbolString)\(rule.triggerKeyCode ?? -1)' → target='\(rule.targetModifiers.symbolString)\(targetKeyCode)'")

        // Consume the trigger and post a fresh event with the target keycode
        // + flags.
        postKey(targetKeyCode, modifiers: rule.targetModifiers, down: type == .keyDown)
        return nil  // consume original
    }

    private func postKey(_ keyCode: Int, modifiers: Modifiers, down: Bool) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let newEvent = CGEvent(
            keyboardEventSource: source,
            virtualKey: CGKeyCode(keyCode),
            keyDown: down
        ) else {
            NSLog("[CCShortcut]   ❌ CGEvent creation failed for keyCode=\(keyCode)")
            return
        }
        newEvent.flags = modifiers.cgFlags
        newEvent.setIntegerValueField(.eventSourceUserData, value: Self.injectedTag)
        // Post at HID level so the event flows through the full chain
        // like a real keystroke, and arrives at the active app with the
        // flags we specified (instead of being "corrected" downstream).
        newEvent.post(tap: .cghidEventTap)
        NSLog("[CCShortcut]   ✓ posted synthesized \(down ? "DOWN" : "UP ") event keyCode=\(keyCode) flags='\(modifiers.symbolString)' via .cghidEventTap")
    }

    // MARK: - Mouse

    private func handleMouseButton(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        guard let action = currentMouse().buttonActions[button], action.isActive else {
            return Unmanaged.passUnretained(event)
        }
        guard type == .otherMouseDown else { return nil }

        if action == .missionControl {
            NSLog("[CCShortcut] mouse button \(button) → Mission Control")
            // Launching the app is more reliable than synthesizing ⌃↑, which
            // the system only honors with the fn flag a real arrow key carries.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    _ = NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
                }
            }
        } else if let keystroke = action.keystroke {
            NSLog("[CCShortcut] mouse button \(button) → '\(keystroke.modifiers.symbolString)\(keystroke.keyCode)'")
            postKey(keystroke.keyCode, modifiers: keystroke.modifiers, down: true)
            postKey(keystroke.keyCode, modifiers: keystroke.modifiers, down: false)
        }
        return nil
    }

    private func handleScroll(_ event: CGEvent) {
        // Continuous events come from trackpads / Magic Mouse; only touch
        // notched mouse wheels.
        guard event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 else { return }
        let s = currentMouse()
        if s.linearScroll {
            ScrollAxis.vertical.linearize(event, lines: s.linearLines)
            ScrollAxis.horizontal.linearize(event, lines: s.linearLines)
        }
        if s.reverseVertical { ScrollAxis.vertical.negate(event) }
        if s.reverseHorizontal { ScrollAxis.horizontal.negate(event) }
    }
}

private nonisolated enum ScrollAxis {
    case vertical, horizontal

    private var fields: (delta: CGEventField, fixed: CGEventField, point: CGEventField) {
        switch self {
        case .vertical:
            return (.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventPointDeltaAxis1)
        case .horizontal:
            return (.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventPointDeltaAxis2)
        }
    }

    /// Replace the (accelerated) wheel delta with a fixed number of lines per notch.
    func linearize(_ event: CGEvent, lines: Int) {
        let f = fields
        let delta = event.getIntegerValueField(f.delta)
        let fixed = event.getDoubleValueField(f.fixed)
        let point = event.getIntegerValueField(f.point)
        let magnitude = max(abs(fixed), Double(abs(delta)))
        let sign: Double = fixed != 0 ? (fixed > 0 ? 1 : -1)
            : delta != 0 ? (delta > 0 ? 1 : -1)
            : point != 0 ? (point > 0 ? 1 : -1) : 0
        guard sign != 0 else { return }

        let newPoint = magnitude > 0
            ? Double(point) * Double(lines) / magnitude
            : sign * Double(lines) * 10
        event.setIntegerValueField(f.delta, value: Int64(sign) * Int64(lines))
        event.setDoubleValueField(f.fixed, value: sign * Double(lines))
        event.setIntegerValueField(f.point, value: Int64(newPoint.rounded()))
    }

    func negate(_ event: CGEvent) {
        let f = fields
        let delta = event.getIntegerValueField(f.delta)
        let fixed = event.getDoubleValueField(f.fixed)
        let point = event.getIntegerValueField(f.point)
        event.setIntegerValueField(f.delta, value: -delta)
        event.setDoubleValueField(f.fixed, value: -fixed)
        event.setIntegerValueField(f.point, value: -point)
    }
}
