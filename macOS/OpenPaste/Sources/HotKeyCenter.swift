import Carbon.HIToolbox
import AppKit
import Foundation

final class HotKeyCenter: @unchecked Sendable {
    static let shared = HotKeyCenter()

    private let state = Locked((
        registrations: [UInt32: Registration](),
        eventHandlerInstalled: false,
        maxIdentifier: UInt32(0)
    ))
    private let lock = NSLock()

    private struct Registration {
        let eventHotKeyRef: EventHotKeyRef
        let handler: @Sendable () -> Void
    }

    final class Locked<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: Value

        init(_ initialValue: Value) {
            self.storage = initialValue
        }

        var value: Value {
            get { lock.lock(); defer { lock.unlock() }; return storage }
            set { lock.lock(); defer { lock.unlock() }; storage = newValue }
        }

        func withLock<R>(_ body: (inout Value) throws -> R) rethrows -> R {
            lock.lock()
            defer { lock.unlock() }
            return try body(&storage)
        }
    }

    func register(keyCode: UInt32, modifiers: NSEvent.ModifierFlags, handler: @escaping @Sendable () -> Void) {
        installEventHandlerIfNeeded()

        var carbonModifiers = OptionBits(cmdKey)
        if modifiers.contains(.shift) { carbonModifiers |= OptionBits(shiftKey) }
        if modifiers.contains(.option) { carbonModifiers |= OptionBits(optionKey) }
        if modifiers.contains(.control) { carbonModifiers |= OptionBits(controlKey) }

        let identifier = nextIdentifier()
        var hotKeyRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            carbonModifiers,
            EventHotKeyID(signature: OSType(0x4F504B59), id: identifier),
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        guard status == noErr, let eventHotKeyRef = hotKeyRef else { return }
        state.withLock {
            $0.registrations[identifier] = Registration(eventHotKeyRef: eventHotKeyRef, handler: handler)
        }
    }

    private func nextIdentifier() -> UInt32 {
        state.withLock { current -> UInt32 in
            current.maxIdentifier += 1
            return current.maxIdentifier
        }
    }

    private func installEventHandlerIfNeeded() {
        guard !state.value.eventHandlerInstalled else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            let state = HotKeyCenter.shared.state
            let handler = state.withLock { $0.registrations[hotKeyID.id]?.handler }
            handler?()
            return noErr
        }, 1, &eventType, nil, nil)
        state.withLock { $0.eventHandlerInstalled = true }
    }
}
