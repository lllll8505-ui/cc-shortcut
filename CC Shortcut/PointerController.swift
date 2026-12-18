//
//  PointerController.swift
//  CC Shortcut
//
//  Applies pointer acceleration / speed to connected mice (not trackpads)
//  through IOHIDServiceClient properties, and restores the original values
//  when the override is turned off or the app quits.
//

import Foundation
import IOKit.hid

@MainActor
final class PointerController {
    private static let accelerationKey = "HIDMouseAcceleration" as CFString
    private static let resolutionKey = "HIDPointerResolution" as CFString
    private static let defaultResolution = 400 * 65536

    private let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    private var settings = MouseSettings()
    private var originals: [UInt64: (acceleration: Int?, resolution: Int?)] = [:]
    // macOS resets these values when a mouse reconnects or wakes from sleep,
    // so re-check periodically while an override is active.
    private var timer: Timer?

    func apply(_ settings: MouseSettings) {
        self.settings = settings
        reapply()
        if settings.overridesPointer {
            if timer == nil {
                timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.reapply() }
                }
            }
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    func restoreAll() {
        var s = settings
        s.disablePointerAcceleration = false
        s.customPointerSpeed = false
        apply(s)
    }

    private func reapply() {
        for service in mice() {
            let id = registryID(of: service)
            if settings.overridesPointer {
                if originals[id] == nil {
                    originals[id] = (intProperty(service, Self.accelerationKey),
                                     intProperty(service, Self.resolutionKey))
                    NSLog("[CCShortcut] pointer: saved originals for \(id): \(originals[id]!)")
                }
                if settings.disablePointerAcceleration {
                    set(service, Self.accelerationKey, -65536)
                } else if let original = originals[id]?.acceleration {
                    set(service, Self.accelerationKey, original)
                }
                let speed = settings.customPointerSpeed ? settings.pointerSpeed : 1.0
                set(service, Self.resolutionKey, Int(400.0 / max(speed, 0.1) * 65536))
            } else if let original = originals.removeValue(forKey: id) {
                if let a = original.acceleration { set(service, Self.accelerationKey, a) }
                set(service, Self.resolutionKey, original.resolution ?? Self.defaultResolution)
                NSLog("[CCShortcut] pointer: restored originals for \(id)")
            }
        }
    }

    private func mice() -> [IOHIDServiceClient] {
        let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? []
        return services.filter { s in
            guard IOHIDServiceClientConformsTo(s, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Mouse)) != 0 else {
                return false
            }
            if IOHIDServiceClientConformsTo(s, UInt32(kHIDPage_Digitizer), UInt32(kHIDUsage_Dig_TouchPad)) != 0 {
                return false
            }
            let product = IOHIDServiceClientCopyProperty(s, kIOHIDProductKey as CFString) as? String ?? ""
            return !product.localizedCaseInsensitiveContains("trackpad")
        }
    }

    private func registryID(of service: IOHIDServiceClient) -> UInt64 {
        (IOHIDServiceClientGetRegistryID(service) as? NSNumber)?.uint64Value ?? 0
    }

    private func intProperty(_ service: IOHIDServiceClient, _ key: CFString) -> Int? {
        (IOHIDServiceClientCopyProperty(service, key) as? NSNumber)?.intValue
    }

    private func set(_ service: IOHIDServiceClient, _ key: CFString, _ value: Int) {
        guard intProperty(service, key) != value else { return }
        IOHIDServiceClientSetProperty(service, key, value as CFNumber)
    }
}
