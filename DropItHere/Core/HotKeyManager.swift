import Carbon
import Foundation

/// Registers a global hotkey using Carbon's `RegisterEventHotKey`, which works
/// without requiring macOS Accessibility permissions.
final class HotKeyManager: @unchecked Sendable {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let hotKeyID = EventHotKeyID(signature: OSType(0x44494831), id: 1) // "DIH1"

    var onHotKeyPressed: (() -> Void)?

    func register(preset: HotkeyPreset) {
        unregister()

        guard preset != .disabled else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return noErr }
                var incomingID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &incomingID
                )
                if status == noErr {
                    let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                    if incomingID.id == manager.hotKeyID.id {
                        DispatchQueue.main.async {
                            manager.onHotKeyPressed?()
                        }
                    }
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPointer,
            &eventHandlerRef
        )

        let (keyCode, modifiers): (UInt32, UInt32) = switch preset {
        case .disabled:
            (0, 0)
        case .optionSpace:
            (UInt32(kVK_Space), UInt32(optionKey))
        case .optionD:
            (UInt32(kVK_ANSI_D), UInt32(optionKey))
        case .controlSpace:
            (UInt32(kVK_Space), UInt32(controlKey))
        case .optionShiftSpace:
            (UInt32(kVK_Space), UInt32(optionKey | shiftKey))
        case .commandShiftD:
            (UInt32(kVK_ANSI_D), UInt32(cmdKey | shiftKey))
        case .commandControlD:
            (UInt32(kVK_ANSI_D), UInt32(cmdKey | controlKey))
        case .controlOptionD:
            (UInt32(kVK_ANSI_D), UInt32(controlKey | optionKey))
        }

        RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    deinit {
        unregister()
    }
}
