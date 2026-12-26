import AppKit
import Carbon
import ClipShelfCore

@main struct WindowChecks {
    @MainActor static func checkPasteShortcuts() {
        func manual(_ flags: CGEventFlags) -> Bool {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true) else { return false }
            event.flags = flags
            return RemoteImagePaste.isManualPaste(event)
        }
        guard manual(.maskCommand), manual(.maskControl), !manual([.maskCommand, .maskShift]), !manual([]),
            RemoteImagePaste.isImage([.png]),
            RemoteImagePaste.isImage([.tiff]),
            RemoteImagePaste.isImage([.png, .tiff, .init(CapturePolicy.ownType)]),
            !RemoteImagePaste.isImage([.string]),
            !RemoteImagePaste.isImage([.fileURL, .png]),
            !RemoteImagePaste.isImage([.tiff, .init("org.nspasteboard.ConcealedType")]),
            let remote = PasteShortcut.events(for: "com.microsoft.rdc.macos"),
            !remote.contains(where: { RemoteImagePaste.isManualPaste($0) }),
            remote.map(\.type) == [.flagsChanged, .keyDown, .keyUp, .flagsChanged],
            remote.map({ Int($0.getIntegerValueField(.keyboardEventKeycode)) }) == [
                kVK_Control, kVK_ANSI_V, kVK_ANSI_V, kVK_Control,
            ],
            remote.prefix(3).allSatisfy({ $0.flags.contains(.maskControl) && !$0.flags.contains(.maskCommand) }),
            remote.last?.flags == [],
            let local = PasteShortcut.events(for: "com.apple.TextEdit"),
            local.map(\.type) == [.keyDown, .keyUp],
            local.allSatisfy({ $0.flags == .maskCommand && $0.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_V })
        else {
            print("FAIL paste shortcut events")
            exit(1)
        }
    }

    @MainActor static func checkImageReuse(_ monitor: ClipboardMonitor, board: NSPasteboard) throws {
        var timing = RemotePasteTiming()
        let start = ContinuousClock.now
        timing.focused(now: start)
        timing.observe(1, now: start)
        timing.observe(1, now: start + .milliseconds(350))
        precondition(timing.remaining(for: 1, now: start + .milliseconds(500)) == .milliseconds(200))
        precondition(timing.remaining(for: 1, now: start + .seconds(1)) == .zero)
        timing.focused(now: start + .seconds(1))
        precondition(timing.remaining(for: 1, now: start + .milliseconds(1100)) == .milliseconds(80))
        precondition(timing.remaining(for: 2, now: start + .seconds(2)) == .milliseconds(700))

        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let extra = NSPasteboard.PasteboardType("test.screenshot.metadata")
        for format in [NSPasteboard.PasteboardType.png, .tiff] {
            board.clearContents()
            board.setData(bitmap.representation(using: format == .png ? .png : .tiff, properties: [:])!, forType: format)
            board.setData(Data([42]), forType: extra)
            let original = board.changeCount
            let payload = try PasteboardCodec.read(from: board)!
            let reused = try monitor.preparePaste(payload, transform: nil)
            precondition(reused == original && board.changeCount == original && board.data(forType: extra) == Data([42]))
        }
        let original = board.changeCount
        bitmap.bitmapData![0] = 255
        bitmap.bitmapData![3] = 255
        let different = ClipPayload(png: bitmap.representation(using: .png, properties: [:])!)
        let published = try monitor.preparePaste(different, transform: nil)
        precondition(published != original && board.data(forType: .png) == different.png)
        let reused = try monitor.preparePaste(different, transform: nil)
        precondition(reused == published && board.changeCount == published)
        print("PASS adaptive timing and external PNG, TIFF and ClipShelf image reuse")
    }

    @MainActor static func main() throws {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        application.finishLaunching()
        let suite = "ClipShelfWindowChecks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            for window in application.windows { window.orderOut(nil) }
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let prefs = Preferences(defaults: defaults)
        let controller = try AppController(directory: directory, preferences: prefs)
        prefs.language = .english
        if let path = ProcessInfo.processInfo.environment["CLIPSHELF_SNAPSHOTS"] {
            try snapshots(controller, folder: URL(fileURLWithPath: path))
            return
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("Before recording", forType: .string)
        let monitor = ClipboardMonitor(repository: controller.repository, preferences: prefs, board: board)
        prefs.completedOnboarding = true
        monitor.capturePending()
        guard controller.repository.entries.isEmpty else {
            print("FAIL imported existing clipboard")
            exit(1)
        }
        board.clearContents()
        board.setString("macOS clipboard check", forType: .string)
        monitor.capturePending()
        guard controller.repository.entries.count == 1,
            controller.repository.entries.first?.text == "macOS clipboard check",
            monitor.status == "Recording history"
        else {
            print("FAIL clipboard capture or recording status: \(monitor.status)")
            exit(1)
        }
        prefs.paused = true
        board.clearContents()
        board.setString("Paused clipboard", forType: .string)
        monitor.capturePending()
        prefs.pauseEnd = .distantPast
        monitor.capturePending()
        guard !prefs.paused, prefs.pauseEnd == nil else {
            print("FAIL timed pause")
            exit(1)
        }
        guard controller.repository.entries.count == 1 else {
            print("FAIL imported paused clipboard")
            exit(1)
        }
        print("PASS clipboard recording, status, existing and paused content exclusion")
        checkSecureInputPresentation(controller, application: application)
        prefs.completedOnboarding = false
        controller.show()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.4))
        controller.prepareForExternalSettings()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.4))
        controller.show()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.4))
        guard controller.showOnboarding, application.windows.contains(where: { $0 is ShelfPanel && $0.attachedSheet != nil })
        else {
            print("FAIL onboarding did not resume")
            exit(1)
        }
        controller.showOnboarding = false
        prefs.completedOnboarding = true
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.4))
        prefs.requireAuth = true
        controller.hide()
        controller.show()
        controller.openSettings()
        guard controller.isLocked && !controller.showSettings else {
            print("FAIL lock bypass")
            exit(1)
        }
        prefs.requireAuth = false
        controller.isLocked = false
        controller.hide()
        print("PASS resumed onboarding and locked library")
        try checkHotKeyDispatch()
        checkPasteShortcuts()
        try checkImageReuse(monitor, board: board)
        print("PASS remote image formats, delays and paste shortcuts")
        let highlighted = ClipText.highlight("Café cafe", ["cafe"])
        _ = highlighted
        guard ClipText.excerpt(String(repeating: "a", count: 500) + "needle", words: ["needle"], titled: false).contains("needle")
        else {
            print("FAIL matched context")
            exit(1)
        }
        try checkTextPreview(controller, application: application)
        let image = ClipEntry(payload: ClipPayload(png: Data([1])), imageName: nil, sourceName: "", sourceID: "", at: Date())
        controller.expand(image)
        controller.expand(image)
        let previews = application.windows.filter { $0.title == "Image" }
        guard previews.count == 2 else {
            print("FAIL: expected two open preview windows, got \(previews.count)")
            exit(1)
        }
        prefs.language = .russian
        guard previews.allSatisfy({ $0.title == "Изображение" }) else {
            print("FAIL: earlier preview title not translated: \(previews.map(\.title))")
            exit(1)
        }
        prefs.theme = .light
        guard application.appearance?.name == .aqua else {
            print("FAIL light appearance")
            exit(1)
        }
        prefs.theme = .dark
        guard application.appearance?.name == .darkAqua else {
            print("FAIL dark appearance")
            exit(1)
        }
        prefs.theme = .system
        guard application.appearance == nil else {
            print("FAIL system appearance override remains")
            exit(1)
        }
        guard application.mainMenu?.items.last?.title == "Правка" else {
            print("FAIL translated native menu")
            exit(1)
        }
        print("PASS multiple preview titles, live appearance mappings, native menus")
    }

    private static func checkTextPreview(_ controller: AppController, application: NSApplication) throws {
        let tail = "End of the long clipboard item"
        let original = "Clipboard heading\n" + String(repeating: "A line of copied text with spaces.\n", count: 400) + tail
        try controller.repository.capture(ClipPayload(text: original), sourceName: "Test source")
        controller.show()
        defer { controller.hide() }
        guard let panel = application.windows.first(where: { $0 is ShelfPanel && $0.isVisible }) else {
            print("FAIL clipboard preview panel is missing")
            exit(1)
        }

        panel.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        func showsFullText(_ view: NSView) -> Bool {
            view.accessibilityChildren()?.contains { child in
                let value: Any? = (child as AnyObject).accessibilityValue?()
                return (value as? String) == original
            } == true || view.subviews.contains { showsFullText($0) }
        }
        guard let content = panel.contentView, showsFullText(content) else {
            print("FAIL the preview does not expose the entire copied text")
            exit(1)
        }
        guard let entry = controller.repository.entries.first(where: { $0.text == original }) else {
            print("FAIL missing preview item")
            exit(1)
        }
        controller.expand(entry)
        defer { controller.closePreviews() }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        guard let preview = application.windows.first(where: { $0.title == entry.displayTitle && $0.isVisible }),
            panel.isVisible, preview.level.rawValue > panel.level.rawValue
        else {
            print("FAIL expanded preview must appear above the visible history panel")
            exit(1)
        }
        controller.hide()
        guard preview.level == .normal else {
            print("FAIL preview remained floating after hiding history")
            exit(1)
        }
        print("PASS full text and expanded preview above history")
    }

    private static func checkSecureInputPresentation(_ controller: AppController, application: NSApplication) {
        controller.isVerificationMode = true
        defer { controller.hide() }
        guard EnableSecureEventInput() == noErr else {
            print("FAIL could not enable Secure Input for the window check")
            exit(1)
        }
        controller.show()
        let protectedPanel = application.windows.first { $0 is ShelfPanel && $0.isVisible }
        let stillProtected = IsSecureEventInputEnabled()
        DisableSecureEventInput()
        guard stillProtected, protectedPanel?.styleMask.contains(.nonactivatingPanel) == true else {
            print("FAIL history did not open as a nonactivating panel during Secure Input")
            exit(1)
        }
        controller.hide()
        guard !IsSecureEventInputEnabled() else { return }
        controller.show()
        guard let regularPanel = application.windows.first(where: { $0 is ShelfPanel && $0.isVisible }),
            !regularPanel.styleMask.contains(.nonactivatingPanel)
        else {
            print("FAIL history did not return to its regular panel after Secure Input")
            exit(1)
        }
        print("PASS secure and regular history window presentation")
    }

    private static func checkHotKeyDispatch() throws {
        let hotKey = HotKeyService()
        defer { hotKey.stop() }
        var received = 0
        hotKey.onPress = { received += 1 }
        try hotKey.register(
            Shortcut(keyCode: UInt32(kVK_F19), modifiers: UInt32(cmdKey | shiftKey | controlKey), label: "⌃⇧⌘F19"))

        func dispatch(signature: OSType, shortcutID: UInt32) {
            var event: EventRef?
            guard
                CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), GetCurrentEventTime(), 0, &event)
                    == noErr,
                let event
            else {
                print("FAIL could not create hotkey event")
                exit(1)
            }
            defer { ReleaseEvent(event) }
            var id = EventHotKeyID(signature: signature, id: shortcutID)
            guard
                SetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    MemoryLayout<EventHotKeyID>.size, &id) == noErr
            else {
                print("FAIL could not set hotkey event ID")
                exit(1)
            }
            _ = SendEventToEventTarget(event, GetEventDispatcherTarget())
        }

        dispatch(signature: 0x5445_5354, shortcutID: 1)
        guard received == 0 else {
            print("FAIL an unrelated shortcut opened history")
            exit(1)
        }
        dispatch(signature: 0x434C_4950, shortcutID: 1)
        guard received == 1 else {
            print("FAIL the event dispatcher did not invoke the registered shortcut")
            exit(1)
        }
        try hotKey.register(
            Shortcut(keyCode: UInt32(kVK_F18), modifiers: UInt32(cmdKey | shiftKey | controlKey), label: "⌃⇧⌘F18"))
        dispatch(signature: 0x434C_4950, shortcutID: 1)
        guard received == 1 else {
            print("FAIL a replaced shortcut opened history")
            exit(1)
        }
        dispatch(signature: 0x434C_4950, shortcutID: 2)
        guard received == 2 else {
            print("FAIL the replacement shortcut did not open history")
            exit(1)
        }
        print("PASS registered shortcut dispatch and unrelated event rejection")
    }
}

extension WindowChecks {
    static func snapshots(_ app: AppController, folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        app.isVerificationMode = true
        let prefs = app.preferences
        prefs.completedOnboarding = true
        let repo = app.repository
        let snippet = try repo.saveSnippet(title: "Ответ на письмо", text: "Здравствуйте, {{name}}!\nСпасибо за сообщение.")
        try repo.toggleFavorite(snippet)
        try repo.createCollection("Работа", adding: [snippet.id], symbol: "briefcase", color: 1)
        try repo.capture(ClipPayload(text: "https://developer.apple.com"), sourceName: "Safari", sourceID: "com.apple.Safari")
        try repo.capture(
            ClipPayload(text: "Идеи для проекта\n• Собрать референсы\n• Подготовить прототип"), sourceName: "Заметки",
            sourceID: "com.apple.Notes")
        let picture = NSImage(size: NSSize(width: 600, height: 400))
        picture.lockFocus()
        NSColor.systemTeal.setFill()
        NSRect(x: 0, y: 0, width: 600, height: 400).fill()
        NSColor.white.withAlphaComponent(0.6).setFill()
        NSBezierPath(ovalIn: NSRect(x: 280, y: 70, width: 260, height: 260)).fill()
        NSBezierPath(roundedRect: NSRect(x: 60, y: 80, width: 240, height: 240), xRadius: 45, yRadius: 45).fill()
        picture.unlockFocus()
        let png = NSBitmapImageRep(data: picture.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        try repo.capture(ClipPayload(png: png), sourceName: "Preview", sourceID: "com.apple.Preview")
        app.show()
        let panel = NSApp.windows.first { $0 is ShelfPanel }!
        func wait() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.45)) }
        func snapshot(_ name: String, _ window: NSWindow) throws {
            wait()
            let view = window.contentView!
            view.layoutSubtreeIfNeeded()
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            (prefs.theme == .dark ? NSColor(white: 0.13, alpha: 1) : .white).setFill()
            NSRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh).fill(using: .destinationOver)
            NSGraphicsContext.restoreGraphicsState()
            guard rep.pixelsWide > 300, rep.pixelsHigh > 240 else { throw CocoaError(.fileWriteUnknown) }
            let file = name + ".png"
            if let path = ProcessInfo.processInfo.environment["CLIPSHELF_BASELINE"] {
                let baseline = URL(fileURLWithPath: path).appendingPathComponent(file)
                guard let expected = NSBitmapImageRep(data: try Data(contentsOf: baseline)),
                    expected.pixelsWide == rep.pixelsWide, expected.pixelsHigh == rep.pixelsHigh
                else {
                    print("FAIL window size changed", name)
                    throw CocoaError(.fileReadCorruptFile)
                }
                // Sample in device pixels. Ignore antialiasing and clock changes.
                var different = 0
                var samples = 0
                for x in stride(from: 0, to: rep.pixelsWide, by: 6) {
                    for y in stride(from: 0, to: rep.pixelsHigh, by: 6) {
                        guard let lhs = expected.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                            let rhs = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
                        else { continue }
                        samples += 1
                        if abs(lhs.redComponent - rhs.redComponent) + abs(lhs.greenComponent - rhs.greenComponent)
                            + abs(lhs.blueComponent - rhs.blueComponent) > 0.36
                        {
                            different += 1
                        }
                    }
                }
                guard samples > 0, different * 100 < samples * 2 else {
                    print("FAIL visual regression", name, different, samples)
                    throw CocoaError(.fileReadCorruptFile)
                }
            }
            try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(file))
        }
        for lang in [AppLanguage.russian, .english] {
            prefs.language = lang
            prefs.theme = .light
            app.pasteAllowed = true
            panel.setContentSize(NSSize(width: 1080, height: 650))
            try snapshot(lang.rawValue + "-library", panel)
            app.settingsPage = 0
            app.showSettings = true
            try snapshot(lang.rawValue + "-settings", app.settingsWindow!)
            if lang == .russian {
                for section in 1...6 {
                    app.settingsPage = section
                    try snapshot("settings-\(section)", app.settingsWindow!)
                }
            }
            app.showSettings = false
            app.showOnboarding = true
            wait()
            guard let sheet = panel.attachedSheet else { throw CocoaError(.fileReadUnknown) }
            try snapshot(lang.rawValue + "-welcome", sheet)
            app.showOnboarding = false
            wait()
            prefs.theme = .dark
            panel.setContentSize(NSSize(width: 880, height: 530))
            try repo.capture(
                ClipPayload(text: "Идеи для проекта\n• Обновить дизайн\n• Протестировать поиск"), sourceName: "Заметки",
                sourceID: "com.apple.Notes")
            app.show()
            app.pasteAllowed = false
            try snapshot(lang.rawValue + "-small", panel)
        }
        try repo.clear(includeProtected: true)
        prefs.language = .russian
        prefs.theme = .light
        try snapshot("empty", panel)
        print("PASS library, settings, onboarding, empty and narrow snapshots")
    }
}
