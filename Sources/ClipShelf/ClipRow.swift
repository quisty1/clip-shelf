import ClipShelfCore
import SwiftUI

enum ClipText {
    static func code(_ string: String) -> Bool {
        let start = string.prefix(128).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return [
            "{", "[{", "#!/", "import ", "func ", "const ", "let ", "select ", "def ", "git ", "$ ", "npm ", "sudo ", "<html",
        ].contains { start.hasPrefix($0) }
    }

    static func highlight(_ text: String, _ words: [String]) -> Text {
        guard !words.isEmpty else { return Text(verbatim: text) }
        var value = AttributedString(text)
        for word in words.prefix(12) {
            var remaining = 100
            var start = value.startIndex
            while remaining > 0, start < value.endIndex,
                let range = value[start...].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]), !range.isEmpty
            {
                value[range].backgroundColor = .yellow.opacity(0.38)
                start = range.upperBound
                remaining -= 1
            }
        }
        return Text(value)
    }

    static func excerpt(_ text: String, words: [String], titled: Bool) -> String {
        if let match = words.lazy.compactMap({ text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) }).first {
            let start = text.index(match.lowerBound, offsetBy: -24, limitedBy: text.startIndex) ?? text.startIndex
            return (start == text.startIndex ? "" : "…") + text[start...].prefix(140).replacingOccurrences(of: "\n", with: " ")
        }
        let lines = text.prefix(220).split(whereSeparator: \.isNewline)
        return lines.dropFirst(titled ? 0 : 1).joined(separator: " · ")
    }
}

struct ShelfPrimaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(scheme == .dark ? Color.black : .white)
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(
                ShelfStyle.accent.opacity(configuration.isPressed ? 0.8 : 1),
                in: RoundedRectangle(cornerRadius: ShelfStyle.radius))
    }
}

struct ClipRow<Actions: View>: View {
    let entry: ClipEntry
    let app: AppController
    let selected: Bool
    let query: String
    @ViewBuilder var actions: () -> Actions
    @Environment(\.appLanguage) var language
    @Environment(\.accessibilityReduceMotion) var reduce
    @Environment(\.colorSchemeContrast) var contrast
    @State var hover = false
    var body: some View {
        let words = SearchTerms(query).words
        let text = entry.text ?? ""
        let compact = app.preferences.compact
        let summary = compact ? "" : ClipText.excerpt(text, words: words, titled: !entry.title.isEmpty)
        let code = ClipText.code(text)
        let tint: Color = entry.isSnippet ? ShelfStyle.accent : entry.kind == .link ? .blue : code ? .purple : .secondary
        HStack(spacing: 11) {
            Group {
                if let url = app.repository.imageURL(for: entry) {
                    Thumbnail(url: url, maxPixel: 120)
                } else {
                    Image(
                        systemName: entry.isSnippet
                            ? "text.badge.plus" : code ? "chevron.left.forwardslash.chevron.right" : entry.kind.symbol
                    )
                    .font(.system(size: 17)).foregroundStyle(tint)
                }
            }.frame(width: compact ? 30 : 40, height: compact ? 30 : 40)
                .background(tint.opacity(0.1)).clipShape(RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 4) {
                ClipText.highlight(entry.displayTitle(language: language), words).font(
                    .system(size: app.preferences.fontSize, weight: .medium)
                ).lineLimit(1)
                if !compact && !summary.isEmpty {
                    ClipText.highlight(summary, words).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
            if hover || entry.isFavorite {
                Button {
                    app.perform { try app.repository.toggleFavorite(entry) }
                } label: {
                    Image(systemName: entry.isFavorite ? "star.fill" : "star")
                        .foregroundStyle(entry.isFavorite ? Color.orange : .secondary)
                        .symbolEffect(.bounce, options: .nonRepeating, value: !reduce && entry.isFavorite)
                        .frame(width: 28, height: 28)
                }.buttonStyle(.plain).iconActionHelp(app.strings(entry.isFavorite ? "Remove from Favorites" : "Add to Favorites"))
            }
            if hover {
                Button {
                    app.use(entry, copyOnly: true)
                } label: {
                    Image(systemName: "doc.on.doc").frame(width: 28, height: 28)
                }
                .buttonStyle(.plain).iconActionHelp(app.strings("Copy"))
                Menu {
                    actions()
                } label: {
                    Image(systemName: "ellipsis").frame(width: 28, height: 28)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .iconActionHelp(app.strings("More Actions"))
            }
        }.padding(.horizontal, 11).padding(.vertical, compact ? 6 : 10)
            .background(
                selected ? ShelfStyle.accent.opacity(0.14) : Color.secondary.opacity(hover ? 0.09 : 0),
                in: RoundedRectangle(cornerRadius: ShelfStyle.radius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: ShelfStyle.radius).strokeBorder(
                    selected ? ShelfStyle.accent.opacity(contrast == .increased ? 1 : 0.58) : .clear)
            }
            .onHover { hover = $0 }
            .animation(reduce ? nil : ShelfStyle.motion, value: hover)
            .animation(reduce ? nil : ShelfStyle.motion, value: selected)
    }
}
