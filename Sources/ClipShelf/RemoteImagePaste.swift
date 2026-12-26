import AppKit
import Carbon
import ClipShelfCore

/// Only attach to the foreground Windows App process. Never install a system-wide tap.
@MainActor final class RemoteImagePaste {
    private var tap: CFMachPort?
    private var pending: Task<Void, Never>?
    private var suppressRelease = false
    private weak var monitor: ClipboardMonitor?
    private var destination: NSRunningApplication?

    func activate(_ app: NSRunningApplication?, monitor: ClipboardMonitor) {
        stop()
        guard let app, app.bundleIdentifier == PasteShortcut.windowsApp, AXIsProcessTrusted() else { return }
        let mask = [CGEventType.keyDown, .keyUp, .leftMouseDown, .rightMouseDown].reduce(UInt64(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreateForPid(
            pid: app.processIdentifier, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let handler = Unmanaged<RemoteImagePaste>.fromOpaque(context).takeUnretainedValue()
                let handled = MainActor.assumeIsolated { handler.handle(type, event) }
                return handled ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return }
        self.monitor = monitor
        destination = app
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func stop() {
        pending?.cancel()
        pending = nil
        suppressRelease = false
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        destination = nil
    }

    static func isImage(_ types: Set<NSPasteboard.PasteboardType>) -> Bool {
        !types.isDisjoint(with: [.png, .tiff]) && !types.contains(.fileURL)
            && CapturePolicy.blockedTypes.subtracting([CapturePolicy.ownType]).isDisjoint(with: types.map(\.rawValue))
    }

    static func isManualPaste(_ event: CGEvent) -> Bool {
        let modifiers = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
        return event.type == .keyDown && event.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_V
            && (modifiers == .maskCommand || modifiers == .maskControl)
            && event.getIntegerValueField(.eventSourceUserData) != PasteShortcut.eventMarker
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            pending?.cancel()
            suppressRelease = false
            if let tap, type == .tapDisabledByTimeout { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        // Let ClipShelf's own Ctrl+V through, including its matching key-up.
        if event.getIntegerValueField(.eventSourceUserData) == PasteShortcut.eventMarker { return false }
        if type == .keyUp {
            guard suppressRelease, event.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_V else { return false }
            suppressRelease = false
            return true
        }
        guard Self.isManualPaste(event) else {
            pending?.cancel()
            return false
        }
        if suppressRelease && event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return true }
        guard let destination, destination.isActive, let monitor, monitor.canAssistPaste,
              !IsSecureEventInputEnabled(), AXIsProcessTrusted() else { return false }
        let board = NSPasteboard.general
        let version = board.changeCount
        guard Self.isImage(Set(board.types ?? [])), board.changeCount == version,
              let events = PasteShortcut.events(for: destination.bundleIdentifier) else { return false }

        suppressRelease = true
        pending?.cancel()
        let delay = monitor.imageDelay(for: version)
        pending = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, self?.monitor?.canAssistPaste == true, destination.isActive,
                  !IsSecureEventInputEnabled(), AXIsProcessTrusted(), board.changeCount == version else { return }
            for event in events { event.post(tap: .cghidEventTap) }
        }
        return true
    }
}
