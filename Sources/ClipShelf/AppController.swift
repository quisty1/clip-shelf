import AppKit
import ApplicationServices
import Carbon
import ClipShelfCore
import Observation
import SwiftUI

final class ShelfPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@Observable final class AppController: NSObject {
    let repository: ClipRepository
    let preferences: Preferences
    let monitor: ClipboardMonitor
    var notice: InterfaceMessage?
    var strings: Localizer { Localizer(language: preferences.language) }
    var settingsPage = 0
    var rememberFilters: Bool { preferences.rememberFilters }
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    var settingsWindow: NSWindow?
    var isLocked = false
    var authPending = false
    var pasteAllowed = AXIsProcessTrusted()
    var targetName: String? { target?.localizedName }
    var targetID: String? { target?.bundleIdentifier }
    var pendingTemplate: TemplateRequest?
    var removed: [ClipEntry] = []
    var undoTask: Task<Void, Never>?
    var success: String?
    var successTask: Task<Void, Never>?
    var resumeSetup = false
    var setupObserver: NSObjectProtocol?
    var showSettings: Bool {
        get { settingsWindow?.isVisible == true }
        set { if newValue { openSettings() } else { settingsWindow?.close() } }
    }
    var showOnboarding = false
    var presentationID = UUID()
    @ObservationIgnored private let hotKey = HotKeyService()
    @ObservationIgnored private var statusItem: NSStatusItem?
    @ObservationIgnored private var panel: ShelfPanel?
    @ObservationIgnored private var target: NSRunningApplication?
    @ObservationIgnored private var pasteTask: Task<Void, Never>?
    @ObservationIgnored private var expandedPreviews: [(window: NSWindow, entry: ClipEntry)] = []
    @ObservationIgnored var isVerificationMode = false

    init(directory: URL, preferences: Preferences = Preferences()) throws {
        self.preferences = preferences
        repository = try ClipRepository(directory: directory)
        monitor = ClipboardMonitor(repository: repository, preferences: preferences)
        super.init()
        preferences.interfaceChanged = { [weak self] in self?.refreshInterface() }
    }
    func start() {
        setupObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pasteAllowed = self.accessibilityAllowed
                if self.resumeSetup { self.show() }
            }
        }
        refreshInterface()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(
            systemSymbolName: preferences.paused ? "pause.circle.fill" : "square.on.square",
            accessibilityDescription: strings("ClipShelf — clipboard history"))
        item.button?.target = self
        item.button?.action = #selector(statusClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.toolTip = "ClipShelf · \(preferences.shortcut.label)"
        statusItem = item
        hotKey.onPress = { [weak self] in self?.toggle() }
        if !isVerificationMode {
            do { try hotKey.register(preferences.shortcut) } catch { notify(error) }
            monitor.start()
        }
        if !preferences.completedOnboarding { show() }
    }
    func refreshInterface() {
        settingsWindow?.title = strings("Settings")
        NSApp.appearance = preferences.theme.appearance
        statusItem?.button?.image = NSImage(
            systemSymbolName: preferences.paused ? "pause.circle.fill" : "square.on.square",
            accessibilityDescription: strings("ClipShelf — clipboard history"))
        expandedPreviews.removeAll { !$0.window.isVisible }
        for preview in expandedPreviews {
            preview.window.title = preview.entry.displayTitle(language: preferences.language)
        }
        let mainMenu = NSMenu()
        let appMenu = NSMenu()
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: strings("Quit ClipShelf"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        mainMenu.addItem(appItem)
        let editMenu = NSMenu(title: strings("Edit"))
        let editItem = NSMenuItem(title: strings("Edit"), action: nil, keyEquivalent: "")
        editItem.submenu = editMenu
        for (title, selector, key) in [
            ("Undo", Selector(("undo:")), "z"), ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ] {
            editMenu.addItem(withTitle: strings(title), action: selector, keyEquivalent: key)
        }
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }
    func stop() {
        if let setupObserver { NotificationCenter.default.removeObserver(setupObserver) }
        finishRemoval()
        pasteTask?.cancel()
        monitor.stop()
        hotKey.stop()
    }
    @objc private func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: strings("Open ClipShelf"), action: #selector(openFromMenu), keyEquivalent: "").target = self
            menu.addItem(
                withTitle: preferences.paused ? strings("Resume Recording") : strings("Pause Recording"),
                action: #selector(pauseFromMenu), keyEquivalent: ""
            ).target = self
            if !preferences.paused {
                for minutes in [5, 15, 30, 60] {
                    let option = menu.addItem(
                        withTitle: strings("Pause for %ld min", minutes), action: #selector(timedPause(_:)), keyEquivalent: "")
                    option.tag = minutes
                    option.target = self
                }
            }
            menu.addItem(withTitle: strings("Settings…"), action: #selector(settingsFromMenu), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: strings("Quit ClipShelf"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            statusItem?.menu = menu
            statusItem?.button?.performClick(nil)
            statusItem?.menu = nil
        } else {
            toggle()
        }
    }
    @objc private func openFromMenu() { show() }
    @objc private func pauseFromMenu() {
        monitor.ignoreCurrent()
        preferences.paused.toggle()
    }
    @objc private func timedPause(_ sender: NSMenuItem) { pause(minutes: sender.tag) }
    @objc private func settingsFromMenu() {
        show()
        showSettings = true
    }
    func toggle() {
        if panel?.isVisible == true && panel?.isKeyWindow == true { hide() } else { show() }
    }
    func show() {
        hideTask?.cancel()
        pasteTask?.cancel()
        resumeSetup = false
        pasteAllowed = accessibilityAllowed
        if !preferences.completedOnboarding { showOnboarding = true }
        if preferences.requireAuth && panel?.isVisible != true { isLocked = true }
        if !isVerificationMode { monitor.capturePending() }
        if !isVerificationMode, let front = NSWorkspace.shared.frontmostApplication,
            front.processIdentifier != ProcessInfo.processInfo.processIdentifier
        {
            target = front
        }
        let secureInput = IsSecureEventInputEnabled()
        if panel == nil || panel?.styleMask.contains(.nonactivatingPanel) != secureInput {
            // AppKit sets the nonactivating window-server behavior at initialization.
            // Keep the protected app active while presenting history over its password field.
            let previousFrame = panel?.frame
            panel?.setFrameAutosaveName("")
            panel?.close()
            var style: NSWindow.StyleMask = [.titled, .closable, .resizable, .fullSizeContentView]
            if secureInput { style.insert(.nonactivatingPanel) }
            let p = ShelfPanel(
                contentRect: NSRect(x: 0, y: 0, width: 1080, height: 650), styleMask: style, backing: .buffered, defer: false)
            p.title = "ClipShelf"
            p.titleVisibility = .hidden
            p.titlebarAppearsTransparent = true
            p.isReleasedWhenClosed = false
            p.isFloatingPanel = true
            p.level = .floating
            p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            p.minSize = NSSize(width: 880, height: 530)
            p.delegate = self
            p.contentView = NSHostingView(rootView: InterfaceRoot(preferences: preferences) { ShelfView(app: self) })
            if let previousFrame { p.setFrame(previousFrame, display: false) }
            if !isVerificationMode { p.setFrameAutosaveName("ClipShelfPanel") }
            panel = p
        }
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main,
            let p = panel, !p.isVisible
        {
            let rect = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: rect.midX - p.frame.width / 2, y: rect.midY - p.frame.height / 2 + 35))
        }
        presentationID = UUID()
        panel?.level = .floating
        if !secureInput { NSApp.activate() }
        if let panel {
            let animate =
                !panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !isVerificationMode
                && !preferences.requireAuth
            panel.alphaValue = animate ? 0 : 1
            panel.makeKeyAndOrderFront(nil)
            if animate {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.14
                    panel.animator().alphaValue = 1
                }
            }
        }
    }
    func lowerPreviews() {
        for preview in expandedPreviews { preview.window.level = .normal }
    }

    func hide() {
        lowerPreviews()
        if preferences.requireAuth { lock() }
        guard let panel, panel.isVisible, !isVerificationMode, !preferences.requireAuth,
            !resumeSetup, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else {
            panel?.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.10
            panel.animator().alphaValue = 0
        }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .milliseconds(105))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
            panel.alphaValue = 1
        }
    }
    func closePreviews() {
        for preview in expandedPreviews { preview.window.close() }
        expandedPreviews = []
    }
    func notify(_ key: String, _ arguments: String...) {
        displayNotice(InterfaceMessage(key: key, arguments: arguments))
    }
    func notify(_ error: any Error) { displayNotice(InterfaceMessage(error: error)) }
    private func displayNotice(_ message: InterfaceMessage) {
        if let sheet = panel?.attachedSheet ?? (showSettings ? settingsWindow : nil), sheet.attachedSheet == nil {
            let alert = NSAlert()
            alert.messageText = message.text(strings: strings)
            alert.beginSheetModal(for: sheet)
            return
        }
        notice = message
    }
    func perform(_ operation: () throws -> Void) {
        do { try operation() } catch { notify(error) }
    }
    func setShortcut(_ value: Shortcut) {
        guard value != preferences.shortcut else { return }
        do {
            try hotKey.register(value)
            preferences.shortcut = value
            statusItem?.button?.toolTip = "ClipShelf · \(value.label)"
        } catch { notify(error) }
    }
    var accessibilityAllowed: Bool { AXIsProcessTrusted() }
    var automationSettingsName: String {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
            ? strings("Device Control and Data Access")
            : strings("Accessibility")
    }
    func prepareForExternalSettings() {
        resumeSetup = !preferences.completedOnboarding
        showSettings = false
        showOnboarding = false
        panel?.level = .normal
        hide()
    }
    func requestAccessibility() {
        let opened = PermissionHelp.open(
            prepare: prepareForExternalSettings,
            hasAccess: { self.accessibilityAllowed },
            requestAccess: {
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            },
            openSettings: {
                NSWorkspace.shared.open(
                    URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
        )
        if !opened {
            show()
            notify("Open System Settings → Privacy & Security → %@.", automationSettingsName)
        }
    }
    func revealApplication() {
        prepareForExternalSettings()
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
    func openClipboardSettings() {
        guard #available(macOS 15.4, *) else { return }
        prepareForExternalSettings()
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard")!)
    }
    func use(_ entry: ClipEntry, copyOnly: Bool = false, transform: TextTransform? = nil) {
        guard !isLocked, !preferences.blur else { return }
        if entry.isSnippet, let text = entry.text, !Template.fields(text).isEmpty {
            pendingTemplate = TemplateRequest(text: text, copy: copyOnly, transform: transform)
            return
        }
        do { try send(repository.payload(for: entry), copyOnly: copyOnly, transform: transform) } catch { notify(error) }
    }
    func send(_ payload: ClipPayload, copyOnly: Bool, transform: TextTransform? = nil) throws {
        guard !isLocked else { return }
        let clipboardVersion: Int
        do {
            clipboardVersion = try monitor.preparePaste(payload, transform: transform)
        } catch {
            notify(error)
            return
        }
        guard !copyOnly else {
            hide()
            target?.activate(options: [])
            statusItem?.button?.image = NSImage(
                systemSymbolName: "checkmark.circle.fill", accessibilityDescription: strings("Copied"))
            Task {
                try? await Task.sleep(for: .milliseconds(1500))
                refreshInterface()
            }
            return
        }
        guard accessibilityAllowed else {
            notify(
                "Copied. To enable automatic paste, open ClipShelf Settings → “Set Up Pasting”. If ClipShelf is already enabled in macOS, remove the old entry and add the app again."
            )
            return
        }
        guard let destination = target, !destination.isTerminated else {
            notify("Copied. Switch to your app and press ⌘V.")
            return
        }
        let remoteImage = destination.bundleIdentifier == PasteShortcut.windowsApp && payload.png != nil
        hide()
        pasteTask?.cancel()
        pasteTask = Task { [weak self] in
            guard destination.isActive || destination.activate(options: []) else {
                self?.show()
                self?.notify("Copied, but could not switch to the app.")
                return
            }
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled else { return }
                guard !destination.isTerminated else {
                    self?.show()
                    self?.notify("Copied. The app closed — choose another app and press ⌘V.")
                    return
                }
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == destination.processIdentifier {
                    guard let monitor = self?.monitor, NSPasteboard.general.changeCount == clipboardVersion else { return }
                    let delay = remoteImage ? max(.milliseconds(60), monitor.imageDelay(for: clipboardVersion)) : .milliseconds(60)
                    try? await Task.sleep(for: delay)
                    guard !Task.isCancelled, NSPasteboard.general.changeCount == clipboardVersion else { return }
                    guard AXIsProcessTrusted(),
                        NSWorkspace.shared.frontmostApplication?.processIdentifier == destination.processIdentifier,
                        let events = PasteShortcut.events(for: destination.bundleIdentifier)
                    else {
                        self?.show()
                        self?.notify("Copied. Focus changed or access was revoked — paste with ⌘V.")
                        return
                    }
                    for event in events { event.post(tap: .cghidEventTap) }
                    return
                }
            }
            self?.show()
            self?.notify("Copied. The app did not receive focus — paste with ⌘V.")
        }
    }
    func expand(_ entry: ClipEntry) {
        let view = ExpandedPreview(entry: entry, repository: repository)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 580), styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false)
        if let panel, panel.isVisible {
            window.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        }
        window.title = entry.displayTitle(language: preferences.language)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: InterfaceRoot(preferences: preferences) { view })
        window.center()
        window.makeKeyAndOrderFront(nil)
        expandedPreviews.removeAll { !$0.window.isVisible }
        expandedPreviews.append((window, entry))
    }
}
