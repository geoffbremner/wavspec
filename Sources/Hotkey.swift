import Carbon

/// The system-wide Option-Space hotkey. The owner must keep this object alive.
final class Hotkey {
    private let handler: () -> Void
    private var handlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?

    init(handler: @escaping () -> Void) {
        self.handler = handler
    }

    /// False when macOS refuses the hotkey.
    func register() -> Bool {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        // A C callback can't capture, so `self` travels in userData.
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData -> OSStatus in
            let me = Unmanaged<Hotkey>.fromOpaque(userData!).takeUnretainedValue()
            me.handler()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
        if installed != noErr { return false }

        let id = EventHotKeyID(signature: OSType(0x57474C43), id: 1)    // "WGLC"
        let status = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), id,
                                         GetApplicationEventTarget(), 0, &hotKeyRef)
        return status == noErr
    }
}
