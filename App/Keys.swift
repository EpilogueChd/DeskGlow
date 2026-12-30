import Cocoa
import Carbon.HIToolbox

enum KeyAction: UInt32, CaseIterable {
    case brighter = 1, darker, louder, quieter, mute, preset1, preset2, preset3, preset4, reset
}

/// Shortcuts that work in any app and need no permission: Control-Option plus a key.
@MainActor enum Hotkeys {
    static func install() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let raw = id.id
            DispatchQueue.main.async { if let a = KeyAction(rawValue: raw) { AppModel.shared.perform(a) } }
            return noErr
        }, 1, &type, nil, nil)
        let keys: [(KeyAction, Int)] = [(.brighter, kVK_UpArrow), (.darker, kVK_DownArrow), (.louder, kVK_RightArrow), (.quieter, kVK_LeftArrow),
                                        (.mute, kVK_ANSI_M), (.preset1, kVK_ANSI_1), (.preset2, kVK_ANSI_2), (.preset3, kVK_ANSI_3), (.preset4, kVK_ANSI_4), (.reset, kVK_ANSI_0)]
        for (action, key) in keys {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x4447_4C57, id: action.rawValue), GetEventDispatcherTarget(), 0, &ref)
        }
    }
}

/// The keyboard's own brightness and volume keys. Needs the Accessibility permission.
@MainActor final class MediaKeys {
    static let shared = MediaKeys()
    fileprivate var tap: CFMachPort?

    func start() -> Bool {
        if tap != nil { return true }
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(prompt) else { return false }
        let mask = CGEventMask(1 << 14) | CGEventMask(1 << CGEventType.keyDown.rawValue) // 14 = system-defined (media keys)
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, _ in
            let handled = MainActor.assumeIsolated { MediaKeys.shared.handle(type, event) }
            return handled ? nil : Unmanaged.passUnretained(event)
        }, userInfo: nil)
        guard let tap = tap else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap = tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        tap = nil
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        var action: KeyAction?
        var pressed = true
        if type == .keyDown {
            switch event.getIntegerValueField(.keyboardEventKeycode) {
            case 144: action = .brighter
            case 145: action = .darker
            default: return false
            }
        } else if type.rawValue == 14, let e = NSEvent(cgEvent: event), e.subtype.rawValue == 8 {
            pressed = (e.data1 & 0xFF00) >> 8 == 0x0A
            switch (e.data1 & 0xFFFF_0000) >> 16 {
            case 0: action = .louder
            case 1: action = .quieter
            case 2: action = .brighter
            case 3: action = .darker
            case 7: action = .mute
            default: return false
            }
        }
        guard let a = action, AppModel.shared.canPerform(a) else { return false }
        if pressed { DispatchQueue.main.async { AppModel.shared.perform(a) } }
        return true
    }
}
