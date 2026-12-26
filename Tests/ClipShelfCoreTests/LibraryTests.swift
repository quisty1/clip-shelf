import ClipShelfCore
import Foundation

@MainActor struct LibraryTests {
    private func check(_ block: (ClipRepository) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try block(ClipRepository(directory: folder, inMemory: true))
    }

    func commandsAndFolders() throws {
        try check { repo in
            let link = try repo.capture(ClipPayload(text: "https://example.org/"), sourceName: "Safari")
            let note = try repo.capture(ClipPayload(text: "Example"))
            let ids: Set = [link.id, note.id]
            let folder = try repo.createCollection("Work", adding: ids, symbol: "house", color: 2)
            expect(repo.search("app:safari in:Work type:link").first?.id == link.id)
            expect(repo.search("is:favorite").isEmpty)
            try repo.update(ids, add: true)
            expect(repo.search("is:favorite").count == 2)
            try repo.update(ids, collection: folder.id, add: false)
            expect(repo.search("in:work").isEmpty)
            do {
                try repo.createCollection(" WORK ")
                expect(false)
            } catch LibraryError.name {}
            let other = try repo.createCollection("Personal")
            try repo.move(other, by: -1)
            expect(repo.collections.first?.id == other.id)
            expect(repo.search("https://example.org").count == 1)
        }
    }

    func templates() {
        let text = "{{имя}} · {{date}} · {{имя}}"
        expect(Template.fields(text) == ["имя", "date"])
        expect(Template.fill(text, values: ["имя": "{{date}}", "date": "15.12"]) == "{{date}} · 15.12 · {{date}}")
        expect(
            TextTransform.cleanURL.apply("https://example.org/?utm_medium=x&v=a%2Bb&fbclid=1#ok")
                == "https://example.org/?v=a%2Bb#ok")
    }

    func undoRetentionAndArchive() throws {
        try check { repo in
            let past = Date().addingTimeInterval(-172800)
            let old = try repo.capture(ClipPayload(text: "old"), at: past)
            let image = try repo.capture(ClipPayload(png: Data([7])), at: past)
            let folder = try repo.createCollection("Work", adding: [image.id], symbol: "house", color: 2)
            let affected = repo.expired(limit: 100, days: 30, overrides: ["text": 1, "image": 1])
            expect(affected.map(\.id) == [old.id])
            expect(repo.entries.count == 2)
            let removed = try repo.detach([image.id])
            expect(repo.entries.count == 1)
            try repo.restore(removed)
            expect(try repo.payload(for: image).png == Data([7]))
            let archive = try repo.exportLibrary()
            try repo.clear(includeProtected: true)
            try repo.deleteCollection(folder)
            try repo.importLibrary(archive)
            try repo.importLibrary(archive)
            expect(repo.entries.count == 2 && repo.collections.first?.symbol == "house")
            let restored = try require(repo.search("in:work").first)
            expect(try repo.payload(for: restored).png == Data([7]))
            try repo.prune(limit: 100, days: 30, overrides: ["text": 1, "image": 1])
            expect(repo.entries.count == 1 && repo.entries.first?.id == image.id)
            let file = try require(repo.imageURL(for: restored))
            try repo.discard(repo.detach([restored.id]))
            expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    func largeLibrary() throws {
        try check { repo in
            try repo.capture(ClipPayload(text: "Seed"))
            var archive = try require(JSONSerialization.jsonObject(with: repo.exportLibrary()) as? [String: Any])
            var library = try require(archive["library"] as? [String: Any])
            let sample = try require((library["entries"] as? [[String: Any]])?.first)
            library["entries"] = (0..<10000).map { i in
                var item = sample
                item["id"] = UUID().uuidString
                item["text"] = "Entry #\(i)"
                return item
            }
            archive["library"] = library
            try repo.clear()
            try repo.importLibrary(JSONSerialization.data(withJSONObject: archive))
            let start = Date()
            expect(repo.search("entry #9999").count == 1)
            expect(repo.search("entry #9999").first?.text == "Entry #9999")
            print("10k search + cached lookup", Date().timeIntervalSince(start))
        }
    }
}
