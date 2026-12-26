import Carbon
import CoreGraphics

enum PasteShortcut {
    static let eventMarker: Int64 = 0x434C495053484C46 // CLIPSHLF
    static let windowsApp = "com.microsoft.rdc.macos"

    static func events(for bundleID: String?) -> [CGEvent]? {
        func key(_ code: Int, down: Bool, flags: CGEventFlags) -> CGEvent? {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)
            event?.flags = flags
            event?.setIntegerValueField(.eventSourceUserData, value: eventMarker)
            return event
        }

        guard bundleID == windowsApp else {
            guard let down = key(kVK_ANSI_V, down: true, flags: .maskCommand),
                  let up = key(kVK_ANSI_V, down: false, flags: .maskCommand) else { return nil }
            return [down, up]
        }

        // RDP forwards key transitions. Include left Control itself as well as its flags.
        let control: CGEventFlags = [.maskControl, CGEventFlags(rawValue: UInt64(NX_DEVICELCTLKEYMASK))]
        guard let press = key(kVK_Control, down: true, flags: control),
              let down = key(kVK_ANSI_V, down: true, flags: control),
              let up = key(kVK_ANSI_V, down: false, flags: control),
              let release = key(kVK_Control, down: false, flags: []) else { return nil }
        return [press, down, up, release]
    }
}

// Local stability is a proxy: Windows App does not expose a clipboard acknowledgement.
struct RemotePasteTiming {
    private var version: Int?
    private var changedAt: ContinuousClock.Instant?
    private var focusedAt: ContinuousClock.Instant?

    mutating func observe(_ count: Int, now: ContinuousClock.Instant = .now) {
        guard count != version else { return }
        version = count
        changedAt = now
    }

    mutating func focused(now: ContinuousClock.Instant = .now) {
        focusedAt = now
    }

    mutating func remaining(for count: Int, now: ContinuousClock.Instant = .now) -> Duration {
        observe(count, now: now)
        // The two windows overlap. Re-selecting the same image must not restart either.
        let clipboard = Duration.milliseconds(700) - (changedAt ?? now).duration(to: now)
        let focus = Duration.milliseconds(180) - (focusedAt ?? now).duration(to: now)
        return max(.zero, clipboard, focus)
    }
}
