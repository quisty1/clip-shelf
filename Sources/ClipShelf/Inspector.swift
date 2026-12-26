import SwiftUI
import ClipShelfCore

extension ShelfView {
    @ViewBuilder var preview: some View {
        if ids.count > 1, let primary = selected {
            VStack(spacing: 16) {
                Text(strings("Selected: %ld", ids.count)).font(.headline)
                Button(strings("Add to Favorites")) { app.perform { try app.repository.update(ids, add: true) } }.shelfHover()
                Button(strings("Remove from Favorites")) { app.perform { try app.repository.update(ids, add: false) } }.shelfHover()
                Menu(strings("Add to Collection")) { collectionMenu(primary) }.shelfHover()
                Button(strings("Delete %ld items", ids.count), role: .destructive) {
                    app.remove(ids)
                    additional = []
                }.shelfHover()
            }.padding()
        } else if let entry = selected {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(strings("PREVIEW")).font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(.secondary)
                    Spacer()
                    if !isEditingPreview {
                        if entry.kind != .image, let text = entry.text {
                            Button {
                                previewDraft = text
                                editingPreviewID = entry.id
                            } label: {
                                Image(systemName: "pencil").frame(width: 28, height: 28)
                            }
                            .buttonStyle(.plain)
                            .iconActionHelp(strings("Edit Text"))
                        }
                        Button {
                            app.perform { try app.repository.toggleFavorite(entry) }
                        } label: {
                            Image(systemName: entry.isFavorite ? "star.fill" : "star").frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(entry.isFavorite ? .orange : .secondary)
                        .iconActionHelp(strings(entry.isFavorite ? "Remove from Favorites" : "Add to Favorites"))
                        Button {
                            app.expand(entry)
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .iconActionHelp(strings("Expand Preview"))
                    }
                }
                PreviewContent(
                    entry: entry, repository: app.repository, expanded: false, draft: isEditingPreview ? $previewDraft : nil,
                    query: query, size: app.preferences.fontSize, app: app
                ).id(entry.id).transition(.opacity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if isEditingPreview {
                    if entry.rtf != nil || entry.html != nil {
                        Text(strings("Edits are saved as plain text.")).font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Spacer()
                        Button(strings("Cancel"), action: finishPreviewEditing).keyboardShortcut(.cancelAction).shelfHover()
                        Button(strings("Save")) { savePreview(entry) }
                            .keyboardShortcut("s", modifiers: .command)
                            .buttonStyle(.borderedProminent).shelfHover()
                            .disabled(previewDraft.isEmpty || previewDraft == entry.text)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        if !entry.collectionIDs.isEmpty {
                            Label(
                                app.repository.collections.filter { entry.collectionIDs.contains($0.id) }.map(\.name).joined(
                                    separator: ", "), systemImage: "folder"
                            ).lineLimit(1)
                        }
                        Label(
                            entry.lastCopiedAt.formatted(
                                Date.FormatStyle(date: .abbreviated, time: .shortened).locale(language.locale)),
                            systemImage: "clock")
                        if entry.rtf != nil || entry.html != nil {
                            Label(strings("Formatting preserved"), systemImage: "textformat")
                        }
                        if entry.isProtected { Label(strings("Kept until you delete it"), systemImage: "pin") }
                    }.font(.system(size: 11)).foregroundStyle(.secondary)
                    HStack {
                        Menu {
                            collectionMenu(entry)
                        } label: {
                            Label(strings("Add to Collection"), systemImage: "folder.badge.plus")
                        }.shelfHover()
                        Menu {
                            entryMenu(entry)
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .menuStyle(.borderlessButton)
                        .frame(width: 28)
                        .iconActionHelp(strings("More Actions"))
                    }
                    if app.pasteAllowed, let target = app.targetName {
                        Text(strings("Paste into %@", target)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        if app.pasteAllowed {
                            Button {
                                app.use(entry, copyOnly: true)
                            } label: {
                                Text(strings("Copy")).font(.callout).frame(height: 32)
                            }
                            .iconActionHelp(strings("Copy") + " ⌘↵")
                        }
                        Button {
                            app.use(entry, copyOnly: !app.pasteAllowed)
                        } label: {
                            HStack {
                                Text(app.pasteAllowed ? strings("Paste") : strings("Copy"))
                                    .lineLimit(1).truncationMode(.tail)
                                Spacer()
                                Text("↵")
                            }
                        }.buttonStyle(ShelfPrimaryButtonStyle()).shelfHover(radius: ShelfStyle.radius)
                    }
                }
            }.padding(ShelfStyle.inset)
                .animation(reduceMotion ? nil : ShelfStyle.motion, value: selectedID)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "viewfinder").font(.system(size: 35, weight: .ultraLight))
                Text(strings("Select an Item")).font(.callout)
                Text(strings("↑ ↓ to navigate\n↵ to paste")).font(.caption).multilineTextAlignment(.center)
            }.foregroundStyle(.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
