import ClipShelfCore
import SwiftUI
import UniformTypeIdentifiers
import Vision

enum ImageThumbnail {
    static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()
    nonisolated static func decode(_ url: URL, _ limit: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
    nonisolated static func recognize(_ url: URL) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["ru-RU", "en-US"]
        try VNImageRequestHandler(url: url).perform([request])
        return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
    }
}

struct Thumbnail: View {
    let url: URL
    var maxPixel = 1200
    var scale: CGFloat? = nil
    @State private var image: NSImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image {
                if let scale {
                    Image(nsImage: image).resizable().frame(width: image.size.width * scale, height: image.size.height * scale)
                } else {
                    Image(nsImage: image).resizable().scaledToFit()
                }
            } else if failed {
                Image(systemName: "photo.badge.exclamationmark")
            } else {
                ProgressView().controlSize(.small)
            }
        }.task(id: url) {
            let key = "\(url.path):\(maxPixel)" as NSString
            if let cached = ImageThumbnail.cache.object(forKey: key) {
                image = cached
                return
            }
            let decoded = await Task.detached { ImageThumbnail.decode(url, maxPixel) }.value
            guard !Task.isCancelled else { return }
            guard let decoded else {
                failed = true
                return
            }
            let result = NSImage(cgImage: decoded, size: NSSize(width: decoded.width, height: decoded.height))
            ImageThumbnail.cache.setObject(result, forKey: key, cost: decoded.bytesPerRow * decoded.height)
            image = result
        }
    }
}

struct PicturePreview: View {
    let url: URL
    let expanded: Bool
    @Environment(\.appLanguage) var language
    @State var zoom: CGFloat?
    @State var detail = ""
    @State var recognized: String?
    @State var busy = false
    @State var error: String?
    var strings: Localizer { Localizer(language: language) }
    var body: some View {
        VStack(spacing: 8) {
            if let zoom {
                ScrollView([.vertical, .horizontal]) { Thumbnail(url: url, maxPixel: 32768, scale: zoom) }
            } else {
                Thumbnail(url: url, maxPixel: expanded ? 4096 : 1200)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(strings("Image Preview"))
            }
            if let recognized {
                ScrollView { Text(recognized).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(
                    maxHeight: 130)
            }
            if let error { Text(error).foregroundStyle(.red).lineLimit(2) }
            HStack {
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Menu {
                    Button(strings("Fit")) { zoom = nil }
                    ForEach([50, 100, 150, 200, 400], id: \.self) { value in
                        Button("\(value)%") { zoom = CGFloat(value) / 100 }
                    }
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }.fixedSize().shelfHover().accessibilityLabel(strings("Zoom"))
                Button {
                    let dialog = NSSavePanel()
                    dialog.allowedContentTypes = [.png]
                    dialog.nameFieldStringValue = "ClipShelf.png"
                    if dialog.runModal() == .OK, let destination = dialog.url {
                        do { try Data(contentsOf: url).write(to: destination, options: .atomic) } catch {
                            self.error = error.localizedDescription
                        }
                    }
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }.iconActionHelp(strings("Save Image…"))
                Button {
                    busy.toggle()
                } label: {
                    Image(systemName: busy ? "hourglass" : "text.viewfinder")
                }.disabled(busy).iconActionHelp(strings("Recognize Text"))
            }
        }.task(id: busy) {
            guard busy else { return }
            defer { busy = false }
            do {
                let value = try await Task.detached { try ImageThumbnail.recognize(url) }.value
                recognized = value.isEmpty ? strings("No Results") : value
            } catch { self.error = error.localizedDescription }
        }.onAppear {
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                let attributes = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = attributes[kCGImagePropertyPixelWidth] as? Int,
                let height = attributes[kCGImagePropertyPixelHeight] as? Int
            {
                let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                detail = "\(width)×\(height) · " + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
            }
        }
    }
}

struct PreviewContent: View {
    @Environment(\.appLanguage) var language
    let entry: ClipEntry
    let repository: ClipRepository
    let expanded: Bool
    var draft: Binding<String>? = nil
    var query = ""
    var size: Double = 15
    var app: AppController? = nil
    @FocusState var editorFocused: Bool
    @State var mono: Bool?
    var strings: Localizer { Localizer(language: language) }

    var body: some View {
        if let url = repository.imageURL(for: entry) {
            PicturePreview(url: url, expanded: expanded)
        } else {
            let text = entry.text ?? ""
            let fixed = mono ?? ClipText.code(text)
            VStack(alignment: .leading, spacing: 8) {
                if entry.kind == .link, let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                    draft == nil
                {
                    if let html = entry.html, let content = String(data: html, encoding: .utf8),
                        let match = content.firstMatch(of: /(?i)<title>([^<]+)<\/title>/)
                    {
                        Text(String(match.1)).font(.headline).lineLimit(2)
                    }
                    HStack {
                        Text(url.host ?? "").lineLimit(1).bold()
                        Spacer()
                        Link(strings("Open"), destination: url).shelfHover()
                        if let app {
                            Button {
                                app.use(entry, copyOnly: true, transform: .cleanURL)
                            } label: {
                                Image(systemName: "link")
                            }
                            .iconActionHelp(strings("Copy Clean Link"))
                        }
                    }
                }
                Group {
                    if let draft {
                        TextEditor(text: draft).scrollContentBackground(.hidden).autocorrectionDisabled()
                            .padding(10).accessibilityLabel(strings("Clipboard Text")).focused($editorFocused)
                            .onAppear { editorFocused = true }
                    } else {
                        ScrollView {
                            ClipText.highlight(text, SearchTerms(query).words)
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        }
                    }
                }.font(.system(size: size, design: fixed ? .monospaced : .default)).lineSpacing(4)
                    .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: ShelfStyle.radius))
                HStack {
                    Text(strings("%ld characters · %ld lines", text.count, text.utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 }))
                        .font(ShelfStyle.metadata).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        mono = !fixed
                    } label: {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                    }
                    .buttonStyle(.plain).foregroundStyle(fixed ? ShelfStyle.accent : .secondary).iconActionHelp(
                        strings("Monospaced"))
                }
            }
        }
    }
}

struct ExpandedPreview: View {
    let entry: ClipEntry
    let repository: ClipRepository
    var body: some View {
        PreviewContent(entry: entry, repository: repository, expanded: true).padding(20).frame(minWidth: 400, minHeight: 300)
    }
}
