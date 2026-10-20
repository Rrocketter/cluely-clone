import Carbon.HIToolbox
import Foundation
import GlassCore

/// Global hotkeys via Carbon `RegisterEventHotKey` (needs no Accessibility permission).
@MainActor
final class HotkeyCenter {
    private static let signature: OSType = 0x474C4153 // 'GLAS'

    private var handlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var handler: ((HotkeyAction) -> Void)?

    /// Registers every binding; returns only the failures (e.g. `eventHotKeyExistsErr` when
    /// another app owns the combo). Unregisters anything registered earlier first.
    func register(_ bindings: HotkeyBindings, handler: @escaping (HotkeyAction) -> Void) -> [HotkeyAction: OSStatus] {
        unregisterAll()
        self.handler = handler

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hkID = EventHotKeyID()
                let err = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                            nil, MemoryLayout<EventHotKeyID>.size, nil, &hkID)
                guard err == noErr, hkID.signature == 0x474C4153 else { return OSStatus(eventNotHandledErr) }
                let index = Int(hkID.id)
                let center = Unmanaged<HotkeyCenter>.fromOpaque(userData)
                // Hop to the main actor explicitly rather than running the handler inside the Carbon callback.
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { center.takeUnretainedValue().fire(index) }
                }
                return noErr
            },
            1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handlerRef
        )
        guard status == noErr else {
            Log.app.error("InstallEventHandler failed: \(status, privacy: .public)")
            return Dictionary(uniqueKeysWithValues: HotkeyAction.allCases.map { ($0, status) })
        }

        var failures: [HotkeyAction: OSStatus] = [:]
        for (index, action) in HotkeyAction.allCases.enumerated() {
            guard let key = bindings.map[action] else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(index))
            let s = RegisterEventHotKey(key.keyCode, key.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref)
            if s == noErr, let ref {
                hotKeyRefs.append(ref)
            } else {
                failures[action] = s
                Log.app.error("hotkey \(action.rawValue, privacy: .public) \(key.display, privacy: .public) failed: \(s, privacy: .public)")
            }
        }
        return failures
    }

    func unregisterAll() {
        for ref in hotKeyRefs { UnregisterEventHotKey(ref) }
        hotKeyRefs.removeAll()
        if let handlerRef { RemoveEventHandler(handlerRef) }
        handlerRef = nil
        handler = nil
    }

    deinit {
        // userData is unretained; make sure Carbon can't call back into a freed object.
        let refs = hotKeyRefs
        let handler = handlerRef
        for ref in refs { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }

    private func fire(_ index: Int) {
        guard HotkeyAction.allCases.indices.contains(index) else { return }
        let action = HotkeyAction.allCases[index]
        Log.app.info("hotkey: \(action.rawValue, privacy: .public)")
        handler?(action)
    }
}
