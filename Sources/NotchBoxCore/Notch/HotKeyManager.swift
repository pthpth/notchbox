import AppKit
import Carbon

public enum GlobalShortcutAction: UInt32, CaseIterable, Sendable {
    case toggleNotch = 1
    case commandPalette = 2
    case openClipboard = 3
    case screenOCR = 4
    case toggleMic = 5

    public var title: String {
        switch self {
        case .toggleNotch: return "Open / Close NotchBox"
        case .commandPalette: return "Open Command Palette"
        case .openClipboard: return "Open Clipboard History"
        case .screenOCR: return "Capture Screen Text (OCR)"
        case .toggleMic: return "Mute / Unmute Microphone"
        }
    }

    public var defaultKeyDisplay: String {
        switch self {
        case .toggleNotch: return "⌃⌥Space"
        case .commandPalette: return "⌃⌥K"
        case .openClipboard: return "⌃⌥V"
        case .screenOCR: return "⌃⌥O"
        case .toggleMic: return "⌃⌥M"
        }
    }

    public var defaultCarbonKey: (keyCode: UInt32, modifiers: UInt32) {
        let ctrlOpt = UInt32(controlKey | optionKey)
        switch self {
        case .toggleNotch: return (UInt32(kVK_Space), ctrlOpt)
        case .commandPalette: return (UInt32(kVK_ANSI_K), ctrlOpt)
        case .openClipboard: return (UInt32(kVK_ANSI_V), ctrlOpt)
        case .screenOCR: return (UInt32(kVK_ANSI_O), ctrlOpt)
        case .toggleMic: return (UInt32(kVK_ANSI_M), ctrlOpt)
        }
    }
}

@MainActor
public final class HotKeyManager {
    public static let shared = HotKeyManager()

    private var hotKeyRefs: [EventHotKeyRef?] = []
    private var eventHandlerRef: EventHandlerRef?
    public var onAction: ((GlobalShortcutAction) -> Void)?

    private let signature: OSType = 0x4E424F58 // 'NBOX'

    public func registerDefaults() {
        unregisterAll()
        installHandlerIfNeeded()

        for action in GlobalShortcutAction.allCases {
            let def = action.defaultCarbonKey
            let hotKeyID = EventHotKeyID(signature: signature, id: action.rawValue)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                def.keyCode,
                def.modifiers,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr {
                hotKeyRefs.append(ref)
            }
        }
    }

    public func unregisterAll() {
        for ref in hotKeyRefs {
            if let ref { UnregisterEventHotKey(ref) }
        }
        hotKeyRefs.removeAll()
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let handler: EventHandlerUPP = { _, eventRef, _ -> OSStatus in
            guard let eventRef else { return OSStatus(eventNotHandledErr) }
            var hkID = EventHotKeyID()
            let err = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hkID
            )
            if err == noErr, let action = GlobalShortcutAction(rawValue: hkID.id) {
                Task { @MainActor in
                    HotKeyManager.shared.onAction?(action)
                }
                return noErr
            }
            return OSStatus(eventNotHandledErr)
        }
        InstallEventHandler(GetApplicationEventTarget(), handler, 1, &eventSpec, nil, &eventHandlerRef)
    }
}
