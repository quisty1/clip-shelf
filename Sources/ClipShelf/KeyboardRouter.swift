import SwiftUI

struct KeyboardRouter: NSViewRepresentable {
    var command: (NSEvent) -> Bool
    var active: Bool
    var move: (Int) -> Void
    var submit: (Bool) -> Void
    var escape: () -> Void
    var focus: () -> Void
    final class Coordinator {
        var configuration: KeyboardRouter
        weak var view: NSView?
        var token: Any?
        init(_ configuration: KeyboardRouter) { self.configuration = configuration }
        func install() {
            token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, configuration.active, let window = view?.window, event.window === window, window.isKeyWindow,
                    window.attachedSheet == nil
                else { return event }
                if configuration.command(event) { return nil }
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([
                    .capsLock, .numericPad, .function,
                ])
                if flags.isEmpty {
                    switch event.keyCode {
                    case 125:
                        configuration.move(1)
                        return nil
                    case 126:
                        configuration.move(-1)
                        return nil
                    case 36, 76:
                        configuration.submit(false)
                        return nil
                    case 53:
                        configuration.escape()
                        return nil
                    default: break
                    }
                }
                if flags == .command {
                    if event.keyCode == 36 || event.keyCode == 76 {
                        configuration.submit(true)
                        return nil
                    }
                    if event.charactersIgnoringModifiers?.lowercased() == "f" {
                        configuration.focus()
                        return nil
                    }
                }
                return event
            }
        }
        func stop() {
            if let token {
                NSEvent.removeMonitor(token)
                self.token = nil
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        context.coordinator.install()
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) { context.coordinator.configuration = self }
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.stop() }
}
