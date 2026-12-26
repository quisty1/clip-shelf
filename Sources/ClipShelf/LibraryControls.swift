import ClipShelfCore
import SwiftUI

extension ShelfView {
    var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "square.on.square.fill").foregroundStyle(.tint)
                Text("ClipShelf").font(.system(size: 16, weight: .semibold, design: .rounded))
            }.frame(width: 136, alignment: .leading)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(strings("Search history…"), text: $query)
                    .textFieldStyle(.plain).focused($searchFocused).font(.system(size: 14))
                    .accessibilityLabel(strings("Search history"))
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .iconActionHelp(strings("Clear search"))
                } else {
                    Text("⌘F").foregroundStyle(.secondary).font(.caption)
                }
                Menu {
                    Toggle(strings("Today"), isOn: $today)
                    Picker(strings("Source"), selection: $source) {
                        Text(strings("All")).tag(String?.none)
                        ForEach(Set(app.repository.entries.map(\.sourceName)).filter { !$0.isEmpty }.sorted(), id: \.self) {
                            name in
                            Text(name).tag(Optional(name))
                        }
                    }
                    Divider()
                    Text("app:Safari · type:image · is:favorite · in:…")
                    Button(strings("Reset Filters")) { resetSearch() }
                } label: {
                    Image(systemName: filters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }.menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().iconActionHelp(strings("Filters"))
            }.padding(.horizontal, 11).frame(height: 36)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
                .overlay {
                    RoundedRectangle(cornerRadius: 9).stroke(
                        searchFocused ? ShelfStyle.accent : .secondary.opacity(0.3), lineWidth: searchFocused ? 1.5 : 1)
                }
                .disabled(isEditingPreview)
            Button {
                app.preferences.blur.toggle()
            } label: {
                Image(systemName: blurred ? "eye.slash.fill" : "eye").frame(width: 28, height: 28)
            }.disabled(isEditingPreview).iconActionHelp(strings(blurred ? "Reveal contents" : "Blur contents"))
            Button {
                monitorPause()
            } label: {
                Image(systemName: app.preferences.paused ? "play.circle.fill" : "pause.circle").frame(width: 28, height: 28)
            }.iconActionHelp(strings(app.preferences.paused ? "Resume Recording" : "Pause Recording"))
                .contextMenu {
                    ForEach([5, 15, 30, 60], id: \.self) { duration in
                        Button(strings("Pause for %ld min", duration)) { app.pause(minutes: duration) }
                    }
                }
            Button {
                app.showSettings = true
            } label: {
                Image(systemName: "gearshape").frame(width: 28, height: 28)
            }
            .iconActionHelp(strings("Settings"))
        }.buttonStyle(.plain).font(.title3).padding(.horizontal, 18).padding(.vertical, 12)
    }

    @ViewBuilder var empty: some View {
        VStack(spacing: 14) {
            if filters {
                message("magnifyingglass", "No Results")
                Button(strings("Reset Filters")) { resetSearch() }.shelfHover()
            } else if scope == .favorites {
                message("star", "Star items to find them here.")
                Button(strings("History")) { resetSearch() }.shelfHover()
            } else if scope == .snippets {
                message("text.badge.plus", "Create your first snippet.")
                Button(strings("New Snippet")) { snippetDraft = SnippetDraft() }.shelfHover()
            } else if scope != .history {
                message("folder", "Drag items from history into this collection.")
                Button(strings("History")) { resetSearch() }.shelfHover()
            } else if app.preferences.paused {
                message("pause.circle", "Recording paused")
                Button(strings("Resume Recording")) { monitorPause() }.shelfHover()
            } else if !app.monitor.canRead && !app.isVerificationMode {
                message("lock", "Allow clipboard reading at all times to record history")
                Button(strings("Request Access")) {
                    app.settingsPage = 4
                    app.showSettings = true
                }.shelfHover()
            } else {
                message("square.on.square", "Your copies will appear here")
                Text(strings("Copy a line in another app, then press %@.", app.preferences.shortcut.label))
                    .foregroundStyle(.secondary)
            }
        }.multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    func message(_ icon: String, _ key: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 34)).foregroundStyle(.tint)
            Text(strings(key)).font(.headline)
        }
    }

    func select(_ entry: ClipEntry, in items: [ClipEntry]) {
        searchFocused = false
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift), let start = items.firstIndex(where: { $0.id == selectedID }),
            let end = items.firstIndex(where: { $0.id == entry.id })
        {
            additional = Set(items[min(start, end)...max(start, end)].map(\.id))
        } else if flags.contains(.command) {
            var group = ids
            if group.contains(entry.id) && group.count > 1 { group.remove(entry.id) } else { group.insert(entry.id) }
            selectedID = group.contains(entry.id) ? entry.id : group.first
            additional = group
        } else {
            additional = []
            selectedID = entry.id
        }
    }

    var rows: some View {
        let items = visible
        let chosen = ids
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(items, id: \.id) { entry in
                        let active = chosen.contains(entry.id)
                        ClipRow(entry: entry, app: app, selected: active, query: query) { entryMenu(entry) }
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { app.use(entry, copyOnly: !app.pasteAllowed) }
                            .onTapGesture { select(entry, in: items) }
                            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { select(entry, in: items) }
                            .contextMenu { entryMenu(entry) }
                            .draggable(active ? chosen.map(\.uuidString).joined(separator: ",") : entry.id.uuidString)
                            .transition(.opacity)
                            .id(entry.id)
                    }
                }.animation(reduceMotion ? nil : ShelfStyle.motion, value: items.count).padding(.horizontal, 9).padding(
                    .bottom, 12)
            }.onChange(of: selectedID) { if let selectedID { proxy.scrollTo(selectedID) } }
        }
    }

    func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags == .command && event.keyCode == 43 {
            app.showSettings = true
            return true
        }
        if flags == .command && event.keyCode == 45 {
            snippetDraft = SnippetDraft()
            return true
        }
        if flags == .command, event.keyCode == 6, !app.removed.isEmpty, !searchFocused || query.isEmpty {
            app.undoRemoval()
            return true
        }
        guard !blurred else { return false }
        if flags == .command, let key = event.charactersIgnoringModifiers, let index = Int(key), (1...9).contains(index) {
            let items = visible
            if items.count >= index { app.use(items[index - 1], copyOnly: !app.pasteAllowed) }
            return true
        }
        guard let entry = selected else { return false }
        if flags == .command && event.keyCode == 51 && (!searchFocused || query.isEmpty) {
            app.remove(ids)
            additional = []
            return true
        }
        guard ids.count == 1 else { return false }
        if flags.isEmpty && event.keyCode == 49 && !searchFocused {
            app.expand(entry)
            return true
        }
        if flags == .shift && event.keyCode == 36 && entry.text != nil {
            app.use(entry, copyOnly: !app.pasteAllowed, transform: .plain)
            return true
        }
        guard flags == .command else { return false }
        switch event.keyCode {
        case 2: app.perform { try app.repository.toggleFavorite(entry) }
        case 14:
            if let text = entry.text {
                previewDraft = text
                editingPreviewID = entry.id
            }
        case 40: actions = true
        default: return false
        }
        return true
    }

    @ViewBuilder var actionList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(strings("More Actions")).font(.title2.bold())
            if let entry = selected {
                action(app.pasteAllowed ? "Paste" : "Copy", "↵") { app.use(entry, copyOnly: !app.pasteAllowed) }
                if app.pasteAllowed { action("Copy", "⌘↵") { app.use(entry, copyOnly: true) } }
                action("Favorites", "⌘D") { app.perform { try app.repository.toggleFavorite(entry) } }
                action("Expand Preview", "Space") { app.expand(entry) }
                if entry.text != nil {
                    ForEach(TextTransform.allCases.filter { $0 != .cleanURL || entry.kind == .link }, id: \.self) { transform in
                        action(transform.label(language: language), "") {
                            app.use(entry, copyOnly: !app.pasteAllowed, transform: transform)
                        }
                    }
                    action("Save as Snippet…", "") { snippetDraft = SnippetDraft(entry: entry) }
                }
                Menu(strings("Collections")) {
                    ForEach(app.repository.collections, id: \.id) { collection in
                        Button(collection.name) {
                            app.perform { try app.repository.toggleCollection(collection.id, for: entry) }
                            actions = false
                        }
                    }
                }
                action("New Collection…", "") { collectionDraft = CollectionDraft(ids: [entry.id]) }
            }
            Button(strings("Cancel")) { actions = false }.keyboardShortcut(.cancelAction).shelfHover()
        }.padding(22).frame(width: 380)
    }
    func action(_ title: String, _ key: String, run: @escaping () -> Void) -> some View {
        Button {
            actions = false
            Task {
                try? await Task.sleep(for: .milliseconds(250))
                run()
            }
        } label: {
            HStack {
                Text(strings(title))
                Spacer()
                Text(strings(key)).foregroundStyle(.secondary)
            }
        }.shelfHover()
    }
}
