import AppKit
import ClipShelfCore
import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers

extension AppController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        guard notification.object is ShelfPanel else { return }
        lowerPreviews()
        if preferences.requireAuth { lock() }
    }

    func openSettings() {
        guard !isLocked, preferences.completedOnboarding else { return }
        if settingsWindow == nil {
            let window = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 700, height: 590),
                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.contentView = NSHostingView(rootView: InterfaceRoot(preferences: preferences) { SettingsView(app: self) })
            window.center()
            settingsWindow = window
        }
        settingsWindow?.title = strings("Settings")
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func lock() {
        isLocked = true
        ImageThumbnail.cache.removeAllObjects()
        pendingTemplate = nil
        showSettings = false
        closePreviews()
    }

    func authenticate(_ completion: @escaping () -> Void) {
        guard !authPending else { return }
        authPending = true
        Task {
            defer { authPending = false }
            do {
                let context = LAContext()
                if try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: strings("Unlock ClipShelf")) {
                    completion()
                }
            } catch { notify(error) }
        }
    }

    func pause(minutes: Int) {
        monitor.ignoreCurrent()
        preferences.pauseEnd = Date().addingTimeInterval(Double(minutes * 60))
        preferences.paused = true
    }

    func confirm(_ key: String) {
        successTask?.cancel()
        success = strings(key)
        successTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            if !Task.isCancelled { self?.success = nil }
        }
    }

    func remove(_ ids: Set<UUID>) {
        perform {
            finishRemoval()
            removed = try repository.detach(ids)
            closePreviews()
            undoTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { self?.finishRemoval() }
            }
        }
    }

    func undoRemoval() {
        perform {
            try repository.restore(removed)
            undoTask?.cancel()
            removed = []
        }
    }

    func finishRemoval() {
        undoTask?.cancel()
        let items = removed
        removed = []
        perform { try repository.discard(items) }
    }
}

struct TemplateRequest: Identifiable {
    let id = UUID()
    let text: String
    let copy: Bool
    let transform: TextTransform?
}

struct FillTemplate: View {
    let app: AppController
    let request: TemplateRequest
    @State private var values: [String: String] = [:]
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(app.strings("Fill in the fields")).font(.title2.bold())
            ScrollView {
                ForEach(Template.fields(request.text), id: \.self) { name in
                    LabeledContent(name) {
                        TextField(name, text: Binding(get: { values[name] ?? "" }, set: { values[name] = $0 })).labelsHidden()
                    }
                }
            }.frame(maxHeight: 260)
            HStack {
                Spacer()
                Button(app.strings("Cancel")) { app.pendingTemplate = nil }.keyboardShortcut(.cancelAction)
                Button(app.strings(request.copy ? "Copy" : "Paste")) {
                    let payload = ClipPayload(text: Template.fill(request.text, values: values))
                    app.pendingTemplate = nil
                    Task {
                        try? await Task.sleep(for: .milliseconds(250))
                        app.perform { try app.send(payload, copyOnly: request.copy, transform: request.transform) }
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 440)
            .onAppear { values["date"] = Date().formatted(date: .numeric, time: .omitted) }
    }
}

extension AppController {
    func archive(export: Bool) {
        guard !isLocked else { return }
        let dialog: NSSavePanel = export ? NSSavePanel() : NSOpenPanel()
        dialog.allowedContentTypes = [.json]
        if export { dialog.nameFieldStringValue = "ClipShelf.json" }
        guard dialog.runModal() == .OK, let url = dialog.url, !isLocked else { return }
        perform {
            if export {
                try repository.exportLibrary().write(to: url, options: .atomic)
            } else {
                try repository.importLibrary(Data(contentsOf: url))
            }
            let alert = NSAlert()
            alert.messageText = strings(export ? "Export complete" : "Import complete")
            alert.runModal()
        }
    }
}
