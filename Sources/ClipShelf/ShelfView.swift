import AppKit
import ClipShelfCore
import ImageIO
import SwiftUI

enum ShelfScope: Hashable {
    case history, favorites, snippets
    case collection(UUID)
}
struct CollectionDraft: Identifiable {
    let id = UUID()
    var collection: ClipCollection?
    var ids: Set<UUID> = []
}
struct SnippetDraft: Identifiable {
    let id = UUID()
    var entry: ClipEntry?
}

struct ShelfView: View {
    @Environment(\.appLanguage) var language
    var strings: Localizer { Localizer(language: language) }
    @Bindable var app: AppController
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityReduceTransparency) var solid
    @State var additional: Set<UUID> = []
    @State var source: String?
    @State var today = false
    @State var actions = false
    @State var query = ""
    @State var scope: ShelfScope = .history
    @State var kind: ClipKind?
    @State var selectedID: UUID?
    @State var collectionDraft: CollectionDraft?
    @State var snippetDraft: SnippetDraft?
    @State var clearConfirmation = false
    @State var editingPreviewID: UUID?
    @State var previewDraft = ""
    @FocusState var searchFocused: Bool

    var visible: [ClipEntry] {
        app.repository.search(query, kind: kind).filter { entry in
            if let source, entry.sourceName != source { return false }
            if today && !Calendar.current.isDateInToday(entry.lastCopiedAt) { return false }
            return switch scope {
            case .history: true
            case .favorites: entry.isFavorite
            case .snippets: entry.isSnippet
            case .collection(let id): entry.collectionIDs.contains(id)
            }
        }
    }
    var selected: ClipEntry? { visible.first { $0.id == selectedID } }
    var isEditingPreview: Bool { editingPreviewID != nil && editingPreviewID == selectedID }
    var scopeTitle: String {
        switch scope {
        case .history: strings("History")
        case .favorites: strings("Favorites")
        case .snippets: strings("Snippets")
        case .collection(let id): app.repository.collections.first { $0.id == id }?.name ?? strings("Collection")
        }
    }

    var ids: Set<UUID> { additional.union([selectedID].compactMap { $0 }) }
    var filters: Bool { kind != nil || source != nil || today || !query.isEmpty }
    var blurred: Bool { app.preferences.blur }
    var counts: [UUID: Int] {
        app.repository.entries.reduce(into: [:]) { result, entry in
            for id in entry.collectionIDs { result[id, default: 0] += 1 }
        }
    }
    var body: some View {
        Group {
            if app.isLocked {
                VStack(spacing: 20) {
                    Image(systemName: "lock").font(.largeTitle)
                    Button(strings("Unlock ClipShelf")) { app.authenticate { app.isLocked = false } }
                        .buttonStyle(.borderedProminent).disabled(app.authPending)
                    if let notice = app.notice { Text(notice.text(strings: strings)) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                library
            }
        }.tint(ShelfStyle.accent).accentColor(ShelfStyle.accent)
    }

    var library: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HSplitView {
                sidebar.frame(minWidth: 158, idealWidth: 188, maxWidth: 214)
                    .background { if !solid { Rectangle().fill(.regularMaterial) } }
                    .disabled(isEditingPreview)
                history.frame(minWidth: 342, maxWidth: .infinity).disabled(isEditingPreview)
                if selected != nil && !blurred {
                    preview.frame(minWidth: 300, idealWidth: 336, maxWidth: 600)
                }
            }
            Divider()
            footer
            if let notice = app.notice {
                HStack {
                    Image(systemName: "info.circle")
                    Text(notice.text(strings: strings)).textSelection(.enabled)
                    Spacer()
                    Button {
                        app.notice = nil
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .iconActionHelp(strings("Dismiss"))
                }.font(.callout).padding(12).background(.tint.opacity(0.12))
            }
            if let error = app.monitor.errorMessage {
                HStack {
                    Image(systemName: "exclamationmark.triangle")
                    Text(error.text(strings: strings))
                    Spacer()
                    Button(strings("Dismiss")) { app.monitor.errorMessage = nil }
                }
                .font(.callout).padding(10).background(Color.orange.opacity(0.14))
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .iconActionTooltips()
        .background(
            KeyboardRouter(
                command: handle,
                active: !isEditingPreview && !actions && !app.isLocked && app.pendingTemplate == nil && !app.showOnboarding
                    && collectionDraft == nil && snippetDraft == nil && !clearConfirmation,
                move: moveSelection,
                submit: { copy in
                    if !blurred, ids.count == 1, let selected { app.use(selected, copyOnly: copy || !app.pasteAllowed) }
                },
                escape: { app.hide() }, focus: { searchFocused = true })
        )
        .overlay(alignment: .bottom) {
            if !app.removed.isEmpty {
                HStack {
                    Text(strings("Removed: %ld", app.removed.count))
                    Button(strings("Undo")) { app.undoRemoval() }
                }.padding(10).background(.regularMaterial, in: Capsule()).padding(.bottom, 38)
            } else if let success = app.success {
                Label(success, systemImage: "checkmark.circle.fill").padding(10)
                    .background(.regularMaterial, in: Capsule()).padding(.bottom, 38)
            }
        }
        .animation(reduceMotion ? nil : ShelfStyle.motion, value: app.success)
        .onAppear { resetSearch() }
        .onChange(of: app.preferences.blur) { app.closePreviews() }
        .onChange(of: selectedID) { if !isEditingPreview { previewDraft = "" } }
        .onChange(of: app.presentationID) {
            if app.rememberFilters { searchFocused = !isEditingPreview } else { resetSearch() }
        }
        .onChange(of: visible.map(\.id)) {
            additional.formIntersection(visible.map(\.id))
            if !visible.contains(where: { $0.id == selectedID }) {
                if isEditingPreview { finishPreviewEditing() }
                selectedID = visible.first?.id
            }
        }
        .onChange(of: scope) {
            additional = []
            selectedID = visible.first?.id
            searchFocused = true
        }
        .alert(strings("Clear History?"), isPresented: $clearConfirmation) {
            Button(strings("Cancel"), role: .cancel) {}
            Button(strings("Clear History"), role: .destructive) {
                app.perform {
                    app.finishRemoval()
                    try app.repository.clear(includeProtected: false)
                    app.closePreviews()
                }
            }
        } message: {
            Text(strings("Favorites, snippets, and items in collections will be kept. This cannot be undone."))
        }
        .sheet(item: $app.pendingTemplate) { FillTemplate(app: app, request: $0) }
        .sheet(isPresented: $actions) { actionList }
        .sheet(isPresented: $app.showOnboarding) { OnboardingView(app: app) }
        .sheet(item: $collectionDraft) { draft in CollectionEditor(app: app, collection: draft.collection, adding: draft.ids) }
        .sheet(item: $snippetDraft) { draft in SnippetEditor(app: app, entry: draft.entry) }
    }

    var history: some View {
        VStack(spacing: 0) {
            HStack {
                Text(scopeTitle).font(.headline).lineLimit(1)
                Spacer()
                Text("\(visible.count)").font(.caption).foregroundStyle(.secondary)
                if scope == .history {
                    Button {
                        clearConfirmation = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .iconActionHelp(strings("Clear History…"))
                    .disabled(!app.repository.entries.contains { !$0.isProtected })
                }
            }.padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 12)
            if filters {
                HStack {
                    if let source { Text(source).lineLimit(1) }
                    if today { Text(strings("Today")) }
                    Spacer()
                    Button(strings("Reset Filters")) { resetSearch() }.buttonStyle(.link).shelfHover()
                }.font(.callout).padding(.horizontal, 16).padding(.bottom, 8)
            }
            Picker(strings("Content Type"), selection: $kind) {
                Text(strings("All")).tag(ClipKind?.none)
                ForEach(ClipKind.allCases, id: \.self) { Text($0.label(language: language)).tag(Optional($0)) }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 14).padding(.bottom, 14)
            if visible.isEmpty {
                empty
            } else if blurred {
                ZStack {
                    VStack {
                        ForEach(0..<min(visible.count, 8), id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 8).fill(.secondary.opacity(0.18)).frame(height: 54)
                        }
                        Spacer()
                    }.padding().blur(radius: 10).accessibilityHidden(true)
                    ContentUnavailableView(strings("Contents hidden"), systemImage: "eye.slash")
                }
            } else {
                rows
            }
        }.background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }

    var footer: some View {
        HStack(spacing: 7) {
            Circle().fill(app.preferences.paused ? Color.orange : (app.monitor.canRead ? Color.accentColor : .orange)).frame(
                width: 5, height: 5)
            Text(app.monitor.status).lineLimit(1)
            if !app.pasteAllowed && !isEditingPreview {
                Button(strings("Set Up Pasting")) {
                    app.settingsPage = 4
                    app.showSettings = true
                }.buttonStyle(.link).shelfHover()
            }
            Spacer()
            if isEditingPreview {
                Text(strings("⌘S save"))
            } else {
                if !blurred && ids.count == 1 && selected != nil {
                    Button(strings("More Actions") + " ⌘K") { actions = true }.buttonStyle(.plain).shelfHover()
                }
                Text(strings("↑ ↓ select")).padding(.trailing, 10)
                Text(strings("⌘↵ copy")).padding(.trailing, 10)
                Text(strings("esc close"))
            }
        }.font(ShelfStyle.metadata).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 9)
    }

    func monitorPause() {
        app.monitor.ignoreCurrent()
        app.preferences.paused.toggle()
    }
    func savePreview(_ entry: ClipEntry) {
        guard editingPreviewID == entry.id, !previewDraft.isEmpty, previewDraft != entry.text else { return }
        do {
            try app.repository.edit(entry, title: entry.title, text: previewDraft, snippet: entry.isSnippet)
            finishPreviewEditing()
        } catch { app.notify(error) }
    }
    func finishPreviewEditing() {
        editingPreviewID = nil
        previewDraft = ""
        searchFocused = true
    }
    func resetSearch() {
        if isEditingPreview { return }
        searchFocused = true
        query = ""
        kind = nil
        scope = .history
        additional = []
        today = false
        source = nil
        selectedID = app.repository.entries.first?.id
    }
    func moveSelection(_ delta: Int) {
        guard !visible.isEmpty else { return }
        additional = []
        searchFocused = false
        let index = selectedID.flatMap { id in visible.firstIndex { $0.id == id } } ?? 0
        selectedID = visible[min(max(index + delta, 0), visible.count - 1)].id
    }
}
