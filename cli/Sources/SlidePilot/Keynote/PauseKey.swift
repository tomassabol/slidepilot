import Carbon
import Foundation

// Register only one system shortcut. Never read or log other keystrokes.
final class PauseKey {
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let onPause: () -> Void
    private let lock = NSLock()
    private var blocked = false
    var isBlocked: Bool { lock.withLock { blocked } }

    func stop() {
        lock.withLock { blocked = true }
        onPause()
    }
    func reset() { lock.withLock { blocked = false } }

    init(_ onPause: @escaping () -> Void) throws {
        self.onPause = onPause
        let ident = EventHotKeyID(signature: 0x5350_4c54, id: 1)
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let context else { return OSStatus(eventNotHandledErr) }
                Unmanaged<PauseKey>.fromOpaque(context).takeUnretainedValue().stop()
                return noErr
            }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr,
            RegisterEventHotKey(
                UInt32(kVK_ANSI_P), UInt32(controlKey | optionKey),
                ident, GetApplicationEventTarget(), 0, &key) == noErr
        else { throw Failure("Could not register Control-Option-P. Automatic mode unavailable.") }
    }

    deinit {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}
