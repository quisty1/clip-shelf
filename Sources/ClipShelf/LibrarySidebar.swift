import SwiftUI
import ClipShelfCore

extension ShelfView {
    var sidebar: some View {
        let totals = counts
        return sidebarContent(totals)
    }
    func sidebarContent(_ totals: [UUID: Int]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(strings("LIBRARY")).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).tracking(1).padding(
                .horizontal, 10
            ).padding(.bottom, 8)
            scopeButton(strings("History"), symbol: "clock", value: .history, count: app.repository.entries.count)
            scopeButton(
                strings("Favorites"), symbol: "star", value: .favorites, count: app.repository.entries.filter(\.isFavorite).count)
            scopeButton(
                strings("Snippets"), symbol: "text.badge.plus", value: .snippets,
                count: app.repository.entries.filter(\.isSnippet).count)
            HStack {
                Text(strings("COLLECTIONS")).font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(.secondary)
                Spacer()
                Button {
                    collectionDraft = CollectionDraft()
                } label: {
                    Image(systemName: "plus").frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .iconActionHelp(strings("Create Collection"))
            }.padding(.horizontal, 10).padding(.top, 28).padding(.bottom, 6)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(app.repository.collections, id: \.id) { collection in
                        scopeButton(
                            collection.name, symbol: collection.symbol, value: .collection(collection.id),
                            count: totals[collection.id, default: 0], color: ShelfStyle.colors[min(max(collection.color, 0), 5)]
                        )
                        .simultaneousGesture(
                            TapGesture(count: 2).onEnded { collectionDraft = CollectionDraft(collection: collection) }
                        )
                        .dropDestination(for: String.self) { items, _ in
                            let dropped = Set(
                                items.flatMap { $0.split(separator: ",").compactMap { UUID(uuidString: String($0)) } })
                            guard !dropped.isEmpty else { return false }
                            app.perform {
                                try app.repository.update(dropped, collection: collection.id, add: true)
                                app.confirm("Added to collection")
                            }
                            return true
                        }
                        .contextMenu {
                            Button(strings("Rename…")) { collectionDraft = CollectionDraft(collection: collection) }
                            Button(strings("Move Up")) { app.perform { try app.repository.move(collection, by: -1) } }
                            Button(strings("Move Down")) { app.perform { try app.repository.move(collection, by: 1) } }
                            Button(strings("Delete Collection"), role: .destructive) {
                                app.perform { try app.repository.deleteCollection(collection) }
                                if scope == .collection(collection.id) { scope = .history }
                            }
                        }
                    }
                    if app.repository.collections.isEmpty {
                        Text(strings("Organize what matters\nby topic")).font(.caption).foregroundStyle(.tertiary).frame(
                            maxWidth: .infinity, alignment: .leading
                        ).padding(10)
                    }
                }
            }
            Spacer(minLength: 8)
            Button {
                snippetDraft = SnippetDraft()
            } label: {
                Label(strings("New Snippet"), systemImage: "plus")
            }.buttonStyle(.bordered).shelfHover().frame(maxWidth: .infinity)
        }.padding(.horizontal, 12).padding(.vertical, 24)
    }

    func scopeButton(_ title: String, symbol: String, value: ShelfScope, count: Int, color: Color = ShelfStyle.accent)
        -> some View
    {
        Button {
            scope = value
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(color).frame(width: 16)
                Text(title).lineLimit(1)
                Spacer(minLength: 2)
                Text(count.formatted()).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }.font(.system(size: 13, weight: scope == value ? .semibold : .regular))
                .padding(.horizontal, 10).padding(.vertical, 10).contentShape(Rectangle())
                .background(scope == value ? Color.accentColor.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .foregroundStyle(scope == value ? Color.accentColor : Color.primary)
        }.buttonStyle(.plain).shelfHover().accessibilityAddTraits(scope == value ? .isSelected : [])
    }
}
