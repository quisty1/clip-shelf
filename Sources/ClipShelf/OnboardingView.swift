import AppKit
import ClipShelfCore
import SwiftUI

struct OnboardingView: View {
    @Bindable var app: AppController
    @State private var access = AXIsProcessTrusted()
    @State private var read = false
    private var strings: Localizer { app.strings }

    var body: some View {
        @Bindable var prefs = app.preferences
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Image(systemName: "square.on.square.fill").font(.largeTitle).foregroundStyle(.tint)
                Text("ClipShelf").font(.largeTitle.bold())
                Spacer()
                Picker(strings("Language"), selection: $prefs.language) {
                    ForEach(AppLanguage.allCases, id: \.self) { Text($0.nativeName).tag($0) }
                }.labelsHidden().fixedSize()
            }
            Text(strings("Copy text, links or images. Open history with %@.", prefs.shortcut.label))
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 16) {
                permission(read, "Clipboard Reading", "Choose Always Allow to record new items.") {
                    if #available(macOS 15.4, *) {
                        if NSPasteboard.general.accessBehavior == .alwaysDeny {
                            Button(strings("macOS Settings")) { app.openClipboardSettings() }
                        } else {
                            Button(strings("Allow Reading")) {
                                app.monitor.requestAccess()
                                read = app.monitor.canRead
                            }
                        }
                    }
                }
                Divider()
                permission(access, "Automatic Paste", "Optional. Press Enter to paste or use ⌘V manually.") {
                    Button(strings("Set Up Pasting")) { app.requestAccessibility() }
                }
            }.padding(18).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
            Label(strings("History stays on this Mac"), systemImage: "internaldrive")
            HStack {
                Text(strings("Existing clipboard content is not imported.")).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(strings("Get Started")) {
                    prefs.completedOnboarding = true
                    app.monitor.ignoreCurrent()
                    app.showOnboarding = false
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).controlSize(.large)
            }
        }.padding(30).frame(width: 570).fixedSize(horizontal: false, vertical: true)
            .tint(ShelfStyle.accent).interactiveDismissDisabled()
            .onAppear {
                read = app.monitor.canRead
                access = AXIsProcessTrusted()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                read = app.monitor.canRead
                access = AXIsProcessTrusted()
            }
    }

    private func permission(_ allowed: Bool, _ title: String, _ detail: String, @ViewBuilder action: () -> some View) -> some View
    {
        HStack(spacing: 12) {
            Image(systemName: allowed ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(allowed ? ShelfStyle.accent : .secondary)
                .accessibilityLabel(strings(allowed ? "Enabled" : "Off"))
            VStack(alignment: .leading, spacing: 4) {
                Text(strings(title)).bold()
                Text(strings(allowed ? "Enabled" : detail)).font(.callout).foregroundStyle(.secondary).fixedSize(
                    horizontal: false, vertical: true)
            }
            Spacer()
            if !allowed { action().fixedSize() }
        }
    }
}
