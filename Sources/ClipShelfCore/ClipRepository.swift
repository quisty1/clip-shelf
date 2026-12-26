import Foundation
import Observation

@MainActor @Observable public final class ClipRepository {
    public private(set) var entries: [ClipEntry] = []
    public private(set) var collections: [ClipCollection] = []
    @ObservationIgnored private var lastSearch: (query: String, kind: ClipKind?, items: [ClipEntry])?
    @ObservationIgnored private let storage: any SnapshotStorage
    public let directory: URL
    public var imageDirectory: URL { directory.appendingPathComponent("Images", isDirectory: true) }

    public init(directory: URL, inMemory: Bool = false, storage: (any SnapshotStorage)? = nil) throws {
        self.directory = directory
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("Images"), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        self.storage = try storage ?? CoreDataSnapshotStorage(directory: directory, inMemory: inMemory)
        try reload()
        try removeOrphanImages()
    }

    private struct LibrarySnapshot: Codable {
        var entries: [EntrySnapshot]
        var collections: [CollectionSnapshot]
    }
    private func reload() throws {
        guard let data = try storage.load() else {
            entries = []
            collections = []
            return
        }
        let library = try JSONDecoder().decode(LibrarySnapshot.self, from: data)
        entries = library.entries.map { $0.materialize() }.sorted { $0.lastCopiedAt > $1.lastCopiedAt }
        collections = library.collections.map { $0.materialize() }
    }
    private func commit() throws {
        lastSearch = nil
        do {
            let data = try JSONEncoder().encode(
                LibrarySnapshot(entries: entries.map(EntrySnapshot.init), collections: collections.map(CollectionSnapshot.init)))
            try storage.save(data)
            entries.sort { $0.lastCopiedAt > $1.lastCopiedAt }
        } catch {
            try? reload()
            throw error
        }
    }

    @discardableResult public func capture(
        _ payload: ClipPayload, sourceName: String = "", sourceID: String = "", at: Date = Date()
    ) throws -> ClipEntry {
        let fingerprint = payload.fingerprint
        if let existing = entries.first(where: { !$0.isSnippet && $0.fingerprint == fingerprint }) {
            existing.lastCopiedAt = at
            existing.sourceName = sourceName
            existing.sourceID = sourceID
            try commit()
            return existing
        }
        let filename = payload.png == nil ? nil : UUID().uuidString + ".png"
        if let filename, let png = payload.png {
            let url = imageDirectory.appendingPathComponent(filename)
            try png.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        let entry = ClipEntry(payload: payload, imageName: filename, sourceName: sourceName, sourceID: sourceID, at: at)
        entries.append(entry)
        do { try commit() } catch {
            if let filename { try? FileManager.default.removeItem(at: imageDirectory.appendingPathComponent(filename)) }
            throw error
        }
        return entry
    }

    public func search(_ query: String, kind: ClipKind? = nil) -> [ClipEntry] {
        let library = entries
        if query.isEmpty && kind == nil { return library }
        if let lastSearch, lastSearch.query == query && lastSearch.kind == kind { return lastSearch.items }
        let terms = SearchTerms(query)
        let folders =
            terms.folder.map { term in
                Set(collections.filter { $0.name.localizedCaseInsensitiveContains(term) }.map(\.id))
            } ?? []
        let matches = library.filter { entry in
            (kind == nil || entry.kind == kind) && (terms.kind == nil || entry.kind == terms.kind)
                && (!terms.favorite || entry.isFavorite)
                && (terms.app.map { entry.sourceName.localizedCaseInsensitiveContains($0) } ?? true)
                && (terms.folder == nil || !folders.isDisjoint(with: entry.collectionIDs))
                && terms.words.allSatisfy { term in
                    [entry.title, entry.text ?? "", entry.sourceName].contains {
                        $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                    }
                }
        }
        lastSearch = (query, kind, matches)
        return matches
    }

    public func imageURL(for entry: ClipEntry) -> URL? { entry.imageName.map { imageDirectory.appendingPathComponent($0) } }
    public func payload(for entry: ClipEntry) throws -> ClipPayload {
        ClipPayload(
            text: entry.text, rtf: entry.rtf, html: entry.html, png: try imageURL(for: entry).map { try Data(contentsOf: $0) })
    }
    public func toggleFavorite(_ entry: ClipEntry) throws {
        entry.isFavorite.toggle()
        try commit()
    }
    public func toggleCollection(_ id: UUID, for entry: ClipEntry) throws {
        guard collections.contains(where: { $0.id == id }) else { return }
        if entry.collectionIDs.contains(id) { entry.collectionIDs.removeAll { $0 == id } } else { entry.collectionIDs.append(id) }
        try commit()
    }
    @discardableResult public func createCollection(
        _ name: String, adding ids: Set<UUID> = [], symbol: String = "folder", color: Int = 0
    ) throws -> ClipCollection {
        try validate(name, except: nil)
        let collection = ClipCollection(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        collection.symbol = symbol
        collection.color = color
        for entry in entries where ids.contains(entry.id) { entry.collectionIDs.append(collection.id) }
        collections.append(collection)
        try commit()
        return collection
    }
    private func validate(_ raw: String, except: UUID?) throws {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty
            || collections.contains(where: { $0.id != except && $0.name.caseInsensitiveCompare(name) == .orderedSame })
        {
            throw LibraryError.name
        }
    }
    public func move(_ collection: ClipCollection, by offset: Int) throws {
        guard let index = collections.firstIndex(where: { $0.id == collection.id }),
            collections.indices.contains(index + offset)
        else { return }
        collections.swapAt(index, index + offset)
        try commit()
    }
    public func update(_ ids: Set<UUID>, collection: UUID? = nil, add: Bool) throws {
        for entry in entries where ids.contains(entry.id) {
            if let collection {
                entry.collectionIDs.removeAll { $0 == collection }
                if add { entry.collectionIDs.append(collection) }
            } else {
                entry.isFavorite = add
            }
        }
        try commit()
    }
    public func renameCollection(_ collection: ClipCollection, to name: String, symbol: String? = nil, color: Int? = nil) throws {
        try validate(name, except: collection.id)
        collection.symbol = symbol ?? collection.symbol
        collection.color = color ?? collection.color
        collection.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        try commit()
    }
    public func deleteCollection(_ collection: ClipCollection) throws {
        let id = collection.id
        for entry in entries { entry.collectionIDs.removeAll { $0 == id } }
        collections.removeAll { $0.id == collection.id }
        try commit()
    }
    public func edit(_ entry: ClipEntry, title: String, text: String, snippet: Bool) throws {
        if entry.text != text {
            entry.text = text
            entry.rtf = nil
            entry.html = nil
            entry.fingerprint = ClipPayload(text: text).fingerprint
            entry.kindRaw = ClipPayload(text: text).kind.rawValue
        }
        entry.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.isSnippet = snippet
        try commit()
    }
    @discardableResult public func saveSnippet(title: String, text: String) throws -> ClipEntry {
        let entry = ClipEntry(payload: ClipPayload(text: text), imageName: nil, sourceName: "", sourceID: "", at: Date())
        entry.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.isSnippet = true
        entries.append(entry)
        try commit()
        return entry
    }
    public func delete(_ entry: ClipEntry) throws { try deleteEntries([entry]) }
    private func deleteEntries(_ victims: [ClipEntry]) throws {
        let files = victims.compactMap { imageURL(for: $0) }
        let ids = Set(victims.map(\.id))
        entries.removeAll { ids.contains($0.id) }
        try commit()
        let used = Set(entries.compactMap(\.imageName))
        for file in files where !used.contains(file.lastPathComponent) {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
    }
    public func clear(includeProtected: Bool = false) throws {
        try deleteEntries(entries.filter { includeProtected || !$0.isProtected })
    }
    public func prune(limit: Int, days: Int, overrides: [String: Int] = [:], now: Date = Date()) throws {
        let victims = expired(limit: limit, days: days, overrides: overrides, now: now)
        if !victims.isEmpty { try deleteEntries(victims) }
    }
    public func expired(limit: Int, days: Int, overrides: [String: Int], now: Date = Date()) -> [ClipEntry] {
        var kept = 0
        let victims = entries.filter { entry in
            guard !entry.isProtected else { return false }
            if entry.lastCopiedAt < now.addingTimeInterval(-Double(max(1, overrides[entry.kind.rawValue] ?? days)) * 86400) {
                return true
            }
            kept += 1
            return kept > max(1, limit)
        }
        return victims
    }
    // Commit removal immediately. Keep image files only for the undo interval.
    public func detach(_ ids: Set<UUID>) throws -> [ClipEntry] {
        let removed = entries.filter { ids.contains($0.id) }
        entries.removeAll { ids.contains($0.id) }
        try commit()
        return removed
    }
    public func restore(_ removed: [ClipEntry]) throws {
        let valid = Set(collections.map(\.id))
        for entry in removed where !entries.contains(where: { $0.id == entry.id }) {
            entry.collectionIDs.removeAll { !valid.contains($0) }
            entries.append(entry)
        }
        try commit()
    }
    public func discard(_ removed: [ClipEntry]) throws {
        let used = Set(entries.compactMap(\.imageName))
        for entry in removed {
            if let file = imageURL(for: entry), !used.contains(file.lastPathComponent) {
                try FileManager.default.removeItem(at: file)
            }
        }
    }
    private func removeOrphanImages() throws {
        let used = Set(entries.compactMap(\.imageName))
        for file in try FileManager.default.contentsOfDirectory(at: imageDirectory, includingPropertiesForKeys: nil)
        where file.pathExtension == "png" && !used.contains(file.lastPathComponent) {
            try FileManager.default.removeItem(at: file)
        }
    }
}

extension ClipRepository {
    private struct Archive: Codable {
        var library: LibrarySnapshot
        var images: [String: Data]
    }

    public func exportLibrary() throws -> Data {
        let library = LibrarySnapshot(
            entries: entries.map(EntrySnapshot.init), collections: collections.map(CollectionSnapshot.init))
        var images: [String: Data] = [:]
        for entry in entries {
            if let url = imageURL(for: entry) { images[url.lastPathComponent] = try Data(contentsOf: url) }
        }
        return try JSONEncoder().encode(Archive(library: library, images: images))
    }

    // Merge by identity. Never use filenames from the archive as disk paths.
    public func importLibrary(_ data: Data) throws {
        let archive = try JSONDecoder().decode(Archive.self, from: data)
        var ids = Set(entries.map(\.id))
        var folders = collections
        var mapping: [UUID: UUID] = [:]
        for source in archive.library.collections {
            let folder = source.materialize()
            guard !folder.name.isEmpty else { throw LibraryError.name }
            if let match = folders.first(where: {
                $0.id == folder.id || $0.name.caseInsensitiveCompare(folder.name) == .orderedSame
            }) {
                mapping[folder.id] = match.id
            } else {
                folders.append(folder)
                mapping[folder.id] = folder.id
            }
        }
        var imported: [ClipEntry] = []
        var files: [URL] = []
        do {
            for source in archive.library.entries where ids.insert(source.id).inserted {
                let entry = source.materialize()
                let png = source.imageName.flatMap { archive.images[$0] }
                guard source.imageName == nil || png != nil, png != nil || entry.text != nil,
                    (png?.count ?? 0) <= 20 * 1024 * 1024
                else { throw CocoaError(.fileReadCorruptFile) }
                entry.imageName = nil
                if let png {
                    let name = UUID().uuidString + ".png"
                    let url = imageDirectory.appendingPathComponent(name)
                    try png.write(to: url, options: .withoutOverwriting)
                    files.append(url)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                    entry.imageName = name
                }
                let payload = ClipPayload(text: entry.text, rtf: entry.rtf, html: entry.html, png: png)
                entry.fingerprint = payload.fingerprint
                entry.kindRaw = payload.kind.rawValue
                entry.collectionIDs = Array(Set(source.collectionIDs.compactMap { mapping[$0] }))
                imported.append(entry)
            }
            collections = folders
            entries.append(contentsOf: imported)
            try commit()
        } catch {
            for url in files { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }
}
