import AppKit
import SwiftUI
import ClipShelfCore

private struct AppLanguageKey: EnvironmentKey {
    static let defaultValue = AppLanguage.english
}
extension EnvironmentValues {
    var appLanguage: AppLanguage {
        get { self[AppLanguageKey.self] }
        set { self[AppLanguageKey.self] = newValue }
    }
}

struct InterfaceRoot<Content: View>: View {
    let preferences: Preferences
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .environment(\.appLanguage, preferences.language)
            .environment(\.locale, preferences.language.locale)
    }
}

extension AppTheme {
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
    func label(strings: Localizer) -> String {
        switch self {
        case .system: strings("System")
        case .light: strings("Light")
        case .dark: strings("Dark")
        }
    }
}

/// Keep error identity until presentation so changing language also updates visible errors.
struct InterfaceMessage {
    var key: String?
    var arguments: [String] = []
    var error: (any Error)?

    func text(strings: Localizer) -> String {
        let detail: String
        if let clipboardError = error as? ClipboardError { detail = clipboardError.message(language: strings.language) }
        else if error is ShortcutError { detail = strings("This shortcut is already in use. Choose another one in Settings.") }
        else { detail = error?.localizedDescription ?? "" }
        guard let key else { return detail }
        // Messages use object placeholders only; numeric UI formats are resolved directly.
        let format = strings(key)
        return String(format: format, locale: strings.language.locale, arguments: error == nil ? arguments : [detail])
    }
}

enum ShelfStyle {
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ? NSColor(srgbRed: 0.32, green: 0.83, blue: 0.72, alpha: 1)
        : NSColor(srgbRed: 0.09, green: 0.46, blue: 0.41, alpha: 1)
    })
    static let colors: [Color] = [accent, .blue, .purple, .orange, .pink, .green]
    static let icons = ["folder","briefcase","house","bookmark","terminal","heart","book"]
    static let shortcuts: [(title: String, key: String)] = [
        ("Paste","↵"), ("Copy","⌘↵"), ("Plain Text","⇧↵"), ("Quick Paste","⌘1–9"),
        ("Expand Preview","Space"), ("Favorites","⌘D"), ("Edit Text","⌘E"), ("New Snippet","⌘N"),
        ("Delete Item","⌘⌫"), ("More Actions","⌘K"), ("Settings","⌘,"), ("Search history","⌘F")
    ]
    static let radius: CGFloat = 10
    static let inset: CGFloat = 16
    static let metadata = Font.system(size: 11)
    static let motion = Animation.easeOut(duration: 0.14)
}

extension View {
    func shelfHover(scale: CGFloat = 1, radius: CGFloat = 7) -> some View {
        modifier(ShelfHover(scale: scale, radius: radius))
    }
}

private struct ShelfHover: ViewModifier {
    let scale: CGFloat
    let radius: CGFloat
    @State private var inside = false
    func body(content: Content) -> some View {
        content
            .modifier(ShelfHoverAppearance(inside: inside, scale: scale, radius: radius))
            .onHover { inside = $0 }
    }
}

struct ShelfHoverAppearance: ViewModifier {
    let inside: Bool
    let scale: CGFloat
    let radius: CGFloat
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let active = inside && enabled
        content
            .contentShape(Rectangle())
            .scaleEffect(active && !reduceMotion ? scale : 1)
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.primary.opacity(active ? 0.10 : 0))
                    .allowsHitTesting(false)
            }
            .animation(reduceMotion ? nil : ShelfStyle.motion, value: active)
    }
}
