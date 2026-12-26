import SwiftUI
import ClipShelfCore

extension ShelfView {
    @ViewBuilder func collectionMenu(_ entry: ClipEntry) -> some View {
        ForEach(app.repository.collections, id: \.id) { collection in
            let group = ids.contains(entry.id) ? ids : [entry.id]
            let allIncluded = app.repository.entries.filter { group.contains($0.id) }.allSatisfy {
                $0.collectionIDs.contains(collection.id)
            }
            Button {
                app.perform {
                    try app.repository.update(group, collection: collection.id, add: !allIncluded)
                    app.confirm(allIncluded ? "Removed from collection" : "Added to collection")
                }
            } label: {
                if allIncluded { Label(collection.name, systemImage: "checkmark") } else { Text(collection.name) }
            }
        }
        if app.repository.collections.isEmpty { Text(strings("Create a collection first")) }
        Divider()
        Button(strings("New Collection…")) { collectionDraft = CollectionDraft(ids: ids.contains(entry.id) ? ids : [entry.id]) }
    }
    @ViewBuilder func entryMenu(_ entry: ClipEntry) -> some View {
        if app.pasteAllowed { Button(strings("Paste")) { app.use(entry) } }
        Button(strings("Copy")) { app.use(entry, copyOnly: true) }
        if entry.text != nil {
            Menu(strings("Transform and Paste")) {
                ForEach(TextTransform.allCases.filter { $0 != .cleanURL || entry.kind == .link }, id: \.self) { transform in
                    Button(transform.label(language: language)) {
                        app.use(entry, copyOnly: !app.pasteAllowed, transform: transform)
                    }
                }
            }
            Button(entry.isSnippet ? strings("Edit Snippet…") : strings("Save as Snippet…")) {
                snippetDraft = SnippetDraft(entry: entry)
            }
        }
        Button(entry.isFavorite ? strings("Remove from Favorites") : strings("Add to Favorites")) {
            app.perform { try app.repository.toggleFavorite(entry) }
        }
        Menu(strings("Collections")) { collectionMenu(entry) }
        Button(strings("Expand Preview")) { app.expand(entry) }
        Divider()
        Button(strings("Delete Item"), role: .destructive) { app.remove([entry.id]) }
    }
}
