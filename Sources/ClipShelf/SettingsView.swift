import AppKit
import Carbon
import ClipShelfCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(\.appLanguage) private var language
    private var strings: Localizer { Localizer(language: language) }
    @Bindable var app: AppController
    @Environment(\.dismiss) private var dismiss
    @State private var loginEnabled = false
    @State private var clearConfirmation = false
    @State private var clearEverything = false
    @State private var error: InterfaceMessage?
    @State private var accessibility = AXIsProcessTrusted()

    private var page: Int { app.settingsPage }
    @State private var pending: RetentionChange?
    @State private var storageSize = "…"
    private let sections = ["General", "Appearance", "Keyboard", "History", "Privacy", "Advanced", "About"]
    private let symbols = ["gearshape", "paintbrush", "keyboard", "clock", "lock", "slider.horizontal.3", "info.circle"]
    private var prefs: Preferences { app.preferences }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(sections.indices, id: \.self) { i in
                    Button {
                        app.settingsPage = i
                    } label: {
                        Label(strings(sections[i]), systemImage: symbols[i])
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(9).contentShape(Rectangle())
                            .background(
                                page == i ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).shelfHover().accessibilityAddTraits(page == i ? .isSelected : [])
                }
                Spacer()
                Button(strings("Done")) { app.showSettings = false }.keyboardShortcut(.cancelAction).shelfHover()
            }.padding(14).frame(width: 195).background(.regularMaterial)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(strings(sections[page])).font(.title2.bold()).padding(.horizontal, 24).padding(.top, 18)
                Form {
                    switch page {
                    case 0: general
                    case 1: appearance
                    case 2: keyboard
                    case 3: history
                    case 4: privacy
                    case 5: advanced
                    default:
                        Section("ClipShelf") {
                            Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? strings("Development"))
                            Text(strings("History stays on this Mac"))
                        }
                    }
                    if let error { Text(error.text(strings: strings)).foregroundStyle(.red).textSelection(.enabled) }
                }.formStyle(.grouped)
            }
        }.frame(minWidth: 680, minHeight: 490)
            .accentColor(ShelfStyle.accent).tint(ShelfStyle.accent).iconActionTooltips()
            .onAppear { loginEnabled = prefs.launchAtLogin }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                accessibility = AXIsProcessTrusted()
                loginEnabled = prefs.launchAtLogin
            }
            .alert(
                strings("Change retention?"), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                presenting: pending
            ) { change in
                Button(strings("Cancel"), role: .cancel) {}
                Button(strings("Delete %ld items", change.count), role: .destructive) { apply(change) }
            } message: { _ in
                Text(strings("Favorites, snippets, and items in collections will be kept. This cannot be undone."))
            }
            .alert(
                clearEverything ? strings("Delete All Items?") : strings("Clear Regular History?"),
                isPresented: $clearConfirmation
            ) {
                Button(strings("Cancel"), role: .cancel) {}
                Button(strings("Delete"), role: .destructive) {
                    app.perform {
                        app.finishRemoval()
                        try app.repository.clear(includeProtected: clearEverything)
                        app.closePreviews()
                    }
                }
            } message: {
                Text(
                    clearEverything
                        ? strings(
                            "History, favorites, snippets, and items in collections will be deleted. Collections themselves will remain. This cannot be undone."
                        ) : strings("Favorites, snippets, and items in collections will be kept. This cannot be undone."))
            }
    }

    private struct RetentionChange {
        var limit: Int
        var days: Int
        var overrides: [String: Int]
        var count = 0
    }
    private func retention(_ field: Int, _ kind: String = "") -> Binding<Int> {
        Binding {
            field == 0 ? prefs.historyLimit : field == 1 ? prefs.retentionDays : prefs.overrides[kind] ?? 0
        } set: { value in
            var change = RetentionChange(limit: prefs.historyLimit, days: prefs.retentionDays, overrides: prefs.overrides)
            switch field {
            case 0: change.limit = value
            case 1: change.days = value
            default: change.overrides[kind] = value == 0 ? nil : value
            }
            change.count = app.repository.expired(limit: change.limit, days: change.days, overrides: change.overrides).count
            if change.count > 0 { pending = change } else { apply(change) }
        }
    }
    private func apply(_ change: RetentionChange) {
        app.perform {
            try app.repository.prune(limit: change.limit, days: change.days, overrides: change.overrides)
            prefs.historyLimit = change.limit
            prefs.retentionDays = change.days
            prefs.overrides = change.overrides
            if change.count > 0 { app.closePreviews() }
        }
    }

    private var general: some View {
        @Bindable var prefs = app.preferences
        return Section {
            Toggle(strings("Keep filters when reopening"), isOn: $prefs.rememberFilters)
            Toggle(
                strings("Pause History Recording"),
                isOn: Binding(
                    get: { prefs.paused },
                    set: {
                        app.monitor.ignoreCurrent()
                        prefs.paused = $0
                    }))

            Toggle(
                strings("Launch at Login"),
                isOn: Binding(
                    get: { loginEnabled },
                    set: { enabled in
                        do {
                            try prefs.setLaunchAtLogin(enabled)
                            loginEnabled = prefs.launchAtLogin
                        } catch {
                            self.error = InterfaceMessage(error: error)
                            loginEnabled = prefs.launchAtLogin
                        }
                    }))
            if SMAppService.mainApp.status == .requiresApproval {
                Text(strings("Approve launch at login in System Settings → General → Login Items.")).font(.caption)
                    .foregroundStyle(.secondary)
            }
        }

    }
    private var appearance: some View {
        @Bindable var prefs = app.preferences
        return Section {
            Picker(strings("Language"), selection: $prefs.language) {
                ForEach(AppLanguage.allCases, id: \.self) { Text($0.nativeName).tag($0) }
            }
            Picker(strings("Theme"), selection: $prefs.theme) {
                ForEach(AppTheme.allCases, id: \.self) { Text($0.label(strings: strings)).tag($0) }
            }

            Toggle(strings("Compact rows"), isOn: $prefs.compact)
            Stepper(strings("Text size: %ld pt", Int(prefs.fontSize)), value: $prefs.fontSize, in: 12...18)
        }
    }
    private var keyboard: some View {
        Section {
            HStack {
                Text(strings("Open ClipShelf"))
                Spacer()
                ShortcutRecorder(shortcut: prefs.shortcut, strings: strings, changed: app.setShortcut).frame(
                    width: 150, height: 28)
            }
            ForEach(ShelfStyle.shortcuts, id: \.key) { pair in
                LabeledContent(strings(pair.title), value: strings(pair.key))
            }
        }
    }
    private var history: some View {
        Group {
            Section {
                Picker(strings("Maximum Regular Items"), selection: retention(0)) {
                    ForEach([100, 500, 1000, 3000, 10000], id: \.self) { Text($0.formatted()).tag($0) }
                }
                Picker(strings("Keep Regular Items"), selection: retention(1)) {
                    ForEach([1, 7, 30, 90, 365], id: \.self) { Text(strings("%ld days", $0)).tag($0) }
                }
                ForEach(ClipKind.allCases, id: \.self) { kind in
                    Picker(kind.label(language: language), selection: retention(2, kind.rawValue)) {
                        Text(strings("Default")).tag(0)
                        ForEach([1, 7, 30, 90, 365], id: \.self) { Text(strings("%ld days", $0)).tag($0) }
                    }
                }
                Text(
                    strings(
                        "Favorites, snippets, and items in collections are never removed automatically. Images: up to 20 MB; text and formatting: up to 5 MB per format."
                    )
                ).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(strings("Clear Regular History…")) {
                        clearEverything = false
                        clearConfirmation = true
                    }.shelfHover()
                    .disabled(!app.repository.entries.contains { !$0.isProtected })
                    Spacer()
                    Button(strings("Delete All Items…"), role: .destructive) {
                        clearEverything = true
                        clearConfirmation = true
                    }.shelfHover()
                }
            }

            LabeledContent(strings("Storage used"), value: storageSize)
                .task(id: app.repository.entries.count) {
                    let root = app.repository.directory
                    let bytes = await Task.detached {
                        var total: Int64 = 0
                        if let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) {
                            while let url = files.nextObject() as? URL {
                                total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                            }
                        }
                        return total
                    }.value
                    storageSize = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                }
        }
    }
    private var privacy: some View {
        @Bindable var prefs = app.preferences
        return Group {
            Section {
                Toggle(strings("Blur contents"), isOn: $prefs.blur)
                Toggle(
                    strings("Unlock with Touch ID or Mac password"),
                    isOn: Binding(
                        get: { prefs.requireAuth },
                        set: { value in
                            app.authenticate { prefs.requireAuth = value }
                        }))
                Text(strings("Locks when you close the library. Files on disk are not encrypted by ClipShelf.")).font(.caption)
            }
            Section(strings("Permissions")) {
                HStack {
                    VStack(alignment: .leading) {
                        Text(strings("Clipboard Reading")).fixedSize(horizontal: false, vertical: true)
                        Text(app.monitor.status).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if #available(macOS 15.4, *) {
                        Button(strings("Request Access")) { app.monitor.requestAccess() }.shelfHover()
                        Button(strings("macOS Settings")) { app.openClipboardSettings() }.shelfHover()
                    }
                }
                HStack {
                    VStack(alignment: .leading) {
                        Text(strings("Automatic Paste"))
                        Text(
                            accessibility
                                ? strings("Access granted — press Enter to paste")
                                : strings("macOS has not allowed automatic paste yet")
                        ).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(strings("Set Up Pasting…")) { app.requestAccessibility() }.shelfHover()
                }
                if !accessibility {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(strings("1. Click “Set Up Pasting” to open System Settings."))
                        Text(strings("2. Enable ClipShelf under “%@”.", app.automationSettingsName))
                        Text(
                            strings(
                                "If the switch is already on, permission may belong to an older build. Select ClipShelf, click “−”, then “+”, and add the current app again."
                            ))
                        Button(strings("Show Current App in Finder")) { app.revealApplication() }.shelfHover()
                    }.font(.caption).foregroundStyle(.secondary)
                }
                if #available(macOS 15.4, *) {
                    Text(
                        strings(
                            "For background history, choose “Always Allow” for clipboard reading. If denied, the app will not ask again automatically."
                        )
                    ).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(strings("Clipboard reading does not require additional permission on this version of macOS.")).font(
                        .caption
                    ).foregroundStyle(.secondary)
                }
            }
            Section(strings("Excluded Apps")) {
                if let id = app.targetID, !prefs.exclusions.contains(id) {
                    Button(strings("Exclude %@", app.targetName ?? id)) {
                        app.monitor.ignoreCurrent()
                        prefs.exclusions.append(id)
                    }.shelfHover()
                }
                ForEach(prefs.exclusions, id: \.self) { id in
                    HStack {
                        Text(appName(for: id)).lineLimit(1)
                        Spacer()
                        Button {
                            prefs.exclusions.removeAll { $0 == id }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.plain)
                        .iconActionHelp(strings("Remove exclusion %@", id))
                    }
                }
                Button(strings("Add App…")) { pickExcludedApplication() }.shelfHover()
                Text(
                    strings(
                        "Items marked as confidential are skipped. If an app does not mark them, exclude it here. History is stored locally, without additional encryption."
                    )
                ).font(.caption).foregroundStyle(.secondary)
            }

        }
    }
    private var advanced: some View {
        Section {
            Text(strings("Exported files contain private data in plain form."))
            Button(strings("Export Library…")) { app.archive(export: true) }.shelfHover()
            Button(strings("Import Library…")) { app.archive(export: false) }.shelfHover()
            LabeledContent(strings("History"), value: "\(app.repository.entries.count)")
            LabeledContent(strings("Clipboard Reading"), value: app.monitor.status)
            LabeledContent(strings("Automatic Paste"), value: strings(accessibility ? "Enabled" : "Off"))
        }
    }
    private func appName(for id: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id
    }
    private func pickExcludedApplication() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.allowsMultipleSelection = true
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.prompt = strings("Exclude")
        if picker.runModal() == .OK {
            let identifiers = picker.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
            app.preferences.exclusions = Array(Set(app.preferences.exclusions + identifiers)).sorted()
            app.monitor.ignoreCurrent()
        }
    }
}

struct ShortcutRecorder: NSViewRepresentable {
    var shortcut: Shortcut
    var strings: Localizer
    var changed: (Shortcut) -> Void
    final class Button: NSButton {
        var changed: ((Shortcut) -> Void)?
        var current = Shortcut()
        var strings = Localizer()
        private var recording = false
        func update(shortcut: Shortcut, strings: Localizer) {
            current = shortcut
            self.strings = strings
            title = recording ? strings("Press a shortcut…") : shortcut.label
            setAccessibilityLabel(strings("Change Keyboard Shortcut"))
        }
        override var acceptsFirstResponder: Bool { true }
        override func mouseDown(with event: NSEvent) {
            recording = true
            title = strings("Press a shortcut…")
            window?.makeFirstResponder(self)
        }
        override func resignFirstResponder() -> Bool {
            recording = false
            title = current.label
            return true
        }
        override func keyDown(with event: NSEvent) {
            guard recording else {
                super.keyDown(with: event)
                return
            }
            if event.keyCode == 53 {
                recording = false
                title = current.label
                return
            }
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            guard flags.contains(.command) || flags.contains(.control), let key = event.charactersIgnoringModifiers, !key.isEmpty,
                !key.unicodeScalars.contains(where: { $0.value >= 0xF700 && $0.value <= 0xF8FF })
            else {
                NSSound.beep()
                return
            }
            var modifiers: UInt32 = 0
            var label = ""
            if flags.contains(.control) {
                modifiers |= UInt32(controlKey)
                label += "⌃"
            }
            if flags.contains(.option) {
                modifiers |= UInt32(optionKey)
                label += "⌥"
            }
            if flags.contains(.shift) {
                modifiers |= UInt32(shiftKey)
                label += "⇧"
            }
            if flags.contains(.command) {
                modifiers |= UInt32(cmdKey)
                label += "⌘"
            }
            label += key.uppercased()
            recording = false
            changed?(Shortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers, label: label))
            title = current.label
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard recording, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
            keyDown(with: event)
            return true
        }
    }
    func makeNSView(context: Context) -> Button {
        let button = Button()
        button.bezelStyle = .rounded
        button.setAccessibilityLabel(strings("Change Keyboard Shortcut"))
        return button
    }
    func updateNSView(_ nsView: Button, context: Context) {
        nsView.update(shortcut: shortcut, strings: strings)
        nsView.changed = changed
    }
}
