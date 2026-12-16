import AppKit
import CryptoKit
import Foundation
import SwiftUI

// MARK: - Clipboard, Paste Stack, Snippets & Text Transforms

public struct ClipboardEntry: Identifiable, Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case text
        case url
        case colorHex
        case file
        case image
    }

    public let id: UUID
    public var kind: Kind
    public var text: String
    public var filePaths: [String]
    public var imageFilename: String?
    public var sourceApp: String
    public var isPinned: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        kind: Kind,
        text: String,
        filePaths: [String] = [],
        imageFilename: String? = nil,
        sourceApp: String = "macOS",
        isPinned: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.filePaths = filePaths
        self.imageFilename = imageFilename
        self.sourceApp = sourceApp
        self.isPinned = isPinned
        self.createdAt = createdAt
    }
}

public struct TextSnippet: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var keyword: String
    public var body: String

    public init(id: UUID = UUID(), title: String, keyword: String = "", body: String) {
        self.id = id
        self.title = title
        self.keyword = keyword
        self.body = body
    }

    public func expanded(clipboardText: String) -> String {
        let now = Date()
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .none
        let tf = DateFormatter()
        tf.dateStyle = .none
        tf.timeStyle = .short
        let dtf = ISO8601DateFormatter()

        return body
            .replacingOccurrences(of: "{date}", with: df.string(from: now))
            .replacingOccurrences(of: "{time}", with: tf.string(from: now))
            .replacingOccurrences(of: "{datetime}", with: dtf.string(from: now))
            .replacingOccurrences(of: "{clipboard}", with: clipboardText)
    }
}

public enum TextTransformKind: String, CaseIterable, Identifiable, Sendable {
    case uppercase = "UPPERCASE"
    case lowercase = "lowercase"
    case titleCase = "Title Case"
    case camelCase = "camelCase"
    case snakeCase = "snake_case"
    case trimLines = "Trim & Clean Lines"
    case deduplicateLines = "Remove Duplicate Lines"
    case sortLines = "Sort Lines A→Z"
    case joinSingleLine = "Join into One Line"
    case prettyJSON = "Pretty-Print JSON"
    case base64Encode = "Base64 Encode"
    case base64Decode = "Base64 Decode"
    case urlEncode = "URL Encode"
    case sha256 = "SHA-256 Digest"

    public var id: String { rawValue }

    public func apply(to input: String) -> String {
        switch self {
        case .uppercase:
            return input.uppercased()
        case .lowercase:
            return input.lowercased()
        case .titleCase:
            return input.capitalized
        case .camelCase:
            let parts = input.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
            guard let first = parts.first else { return input }
            return first.lowercased() + parts.dropFirst().map { $0.capitalized }.joined()
        case .snakeCase:
            let parts = input.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
            return parts.map { $0.lowercased() }.joined(separator: "_")
        case .trimLines:
            return input.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        case .deduplicateLines:
            var seen = Set<String>()
            return input.components(separatedBy: .newlines).filter { seen.insert($0).inserted }.joined(separator: "\n")
        case .sortLines:
            return input.components(separatedBy: .newlines).sorted().joined(separator: "\n")
        case .joinSingleLine:
            return input.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        case .prettyJSON:
            guard let data = input.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data),
                  let out = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
                  let str = String(data: out, encoding: .utf8) else {
                return input
            }
            return str
        case .base64Encode:
            return Data(input.utf8).base64EncodedString()
        case .base64Decode:
            guard let d = Data(base64Encoded: input.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let s = String(data: d, encoding: .utf8) else { return input }
            return s
        case .urlEncode:
            return input.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? input
        case .sha256:
            return SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }
}

@MainActor
public final class ClipboardStore: ObservableObject {
    public static let shared = ClipboardStore()

    @Published public var items: [ClipboardEntry] = []
    @Published public var snippets: [TextSnippet] = []
    @Published public var pasteStack: [String] = []
    @Published public var isPasteStackRecording: Bool = false
    @Published public var isPaused: Bool = false

    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    private var pollTimer: Timer?
    private let itemsFile = "clipboard-history.json"
    private let snippetsFile = "snippets.json"

    private let concealedTypes: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword"
    ]

    public init() {
        items = AppPaths.loadJSON([ClipboardEntry].self, from: itemsFile) ?? []
        if let savedSnippets = AppPaths.loadJSON([TextSnippet].self, from: snippetsFile), !savedSnippets.isEmpty {
            snippets = savedSnippets
        } else {
            snippets = [
                TextSnippet(title: "ISO Timestamp", keyword: "!now", body: "{datetime}"),
                TextSnippet(title: "Sign-off", keyword: "!sig", body: "Best regards,\nSent on {date} at {time}")
            ]
        }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkPasteboard()
            }
        }
    }

    public func copyText(_ text: String, record: Bool = true) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        if !record {
            lastChangeCount = pb.changeCount
        } else {
            checkPasteboard()
        }
    }

    public func popPasteStack() -> String? {
        guard !pasteStack.isEmpty else { return nil }
        let next = pasteStack.removeFirst()
        copyText(next, record: false)
        return next
    }

    public func togglePin(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isPinned.toggle()
        sortAndPersist()
    }

    public func delete(_ id: UUID) {
        items.removeAll { $0.id == id }
        AppPaths.saveJSON(items, to: itemsFile)
    }

    public func clearUnpinned() {
        items.removeAll { !$0.isPinned }
        AppPaths.saveJSON(items, to: itemsFile)
    }

    public func addSnippet(title: String, keyword: String, body: String) {
        guard !title.isEmpty, !body.isEmpty else { return }
        snippets.append(TextSnippet(title: title, keyword: keyword, body: body))
        AppPaths.saveJSON(snippets, to: snippetsFile)
    }

    public func deleteSnippet(_ id: UUID) {
        snippets.removeAll { $0.id == id }
        AppPaths.saveJSON(snippets, to: snippetsFile)
    }

    private func checkPasteboard() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChangeCount else { return }
        lastChangeCount = pb.changeCount
        guard !isPaused else { return }

        if AppSettings.shared.clipboardSkipConcealed,
           let types = pb.types,
           types.contains(where: { concealedTypes.contains($0.rawValue) }) {
            return
        }

        let frontApp = NSWorkspace.shared.frontmostApplication?.localizedName ?? "macOS"

        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            let label = urls.map(\.lastPathComponent).joined(separator: ", ")
            insertEntry(ClipboardEntry(kind: .file, text: label, filePaths: urls.map(\.path), sourceApp: frontApp))
            return
        }

        if let str = pb.string(forType: .string)?.trimmingCharacters(in: .newlines), !str.isEmpty {
            if isPasteStackRecording {
                pasteStack.append(str)
            }
            let kind: ClipboardEntry.Kind
            if str.range(of: #"^#?([0-9A-Fa-f]{6})$"#, options: .regularExpression) != nil {
                kind = .colorHex
            } else if str.hasPrefix("http://") || str.hasPrefix("https://") {
                kind = .url
            } else {
                kind = .text
            }
            insertEntry(ClipboardEntry(kind: kind, text: str, sourceApp: frontApp))
            return
        }

        if let tiff = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            let fname = "clip-\(UUID().uuidString.prefix(8)).png"
            let dest = AppPaths.subfolder("ClipboardImages").appendingPathComponent(fname)
            try? png.write(to: dest)
            var label = "Image (\(rep.pixelsWide)×\(rep.pixelsHigh))"
            if AppSettings.shared.clipboardOCRImages,
               let cg = rep.cgImage,
               let ocr = try? FileToolsEngine.recognizeTextInCGImage(cg),
               !ocr.isEmpty {
                label = ocr
            }
            insertEntry(ClipboardEntry(kind: .image, text: label, imageFilename: fname, sourceApp: frontApp))
        }
    }

    private func insertEntry(_ entry: ClipboardEntry) {
        items.removeAll { !$0.isPinned && $0.kind == entry.kind && $0.text == entry.text && entry.kind != .image }
        items.insert(entry, at: 0)
        sortAndPersist()
    }

    private func sortAndPersist() {
        let pinned = items.filter(\.isPinned)
        let unpinned = items.filter { !$0.isPinned }
        let limit = max(25, AppSettings.shared.clipboardMaxItems)
        items = pinned + Array(unpinned.prefix(limit))
        AppPaths.saveJSON(items, to: itemsFile)
    }
}

// MARK: - Notes, To-dos & Shelf Stores

public struct ScratchNote: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var content: String
    public var updatedAt: Date

    public init(id: UUID = UUID(), content: String, updatedAt: Date = Date()) {
        self.id = id
        self.content = content
        self.updatedAt = updatedAt
    }

    public var title: String {
        let first = content.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "").trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        return first ?? "Untitled Note"
    }
}

@MainActor
public final class NotesStore: ObservableObject {
    public static let shared = NotesStore()

    @Published public var notes: [ScratchNote] = []
    @Published public var selectedNoteID: UUID?

    private let file = "notes.json"

    public init() {
        if let saved = AppPaths.loadJSON([ScratchNote].self, from: file), !saved.isEmpty {
            notes = saved
        } else {
            notes = [
                ScratchNote(content: "# Welcome to NotchBox Notes\n- [ ] Drop files onto the Shelf or Files tab\n- [ ] Run `notchbox stats` from Terminal\n- [x] Everything runs 100% locally on your Mac")
            ]
        }
        selectedNoteID = notes.first?.id
    }

    public func createNote(initialText: String = "# New Note\n") {
        let note = ScratchNote(content: initialText)
        notes.insert(note, at: 0)
        selectedNoteID = note.id
        persist()
    }

    public func updateSelected(_ text: String) {
        guard let id = selectedNoteID, let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].content = text
        notes[idx].updatedAt = Date()
        persist()
    }

    public func delete(_ id: UUID) {
        notes.removeAll { $0.id == id }
        if notes.isEmpty {
            createNote()
        } else if selectedNoteID == id {
            selectedNoteID = notes.first?.id
        }
        persist()
    }

    private func persist() {
        AppPaths.saveJSON(notes, to: file)
    }
}

public struct TodoItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var text: String
    public var isDone: Bool
    public var createdAt: Date

    public init(id: UUID = UUID(), text: String, isDone: Bool = false, createdAt: Date = Date()) {
        self.id = id
        self.text = text
        self.isDone = isDone
        self.createdAt = createdAt
    }
}

@MainActor
public final class TodosStore: ObservableObject {
    public static let shared = TodosStore()

    @Published public var items: [TodoItem] = []
    private let file = "todos.json"

    public init() {
        items = AppPaths.loadJSON([TodoItem].self, from: file) ?? []
    }

    @discardableResult
    public func add(_ text: String) -> TodoItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let item = TodoItem(text: trimmed)
        items.insert(item, at: 0)
        persist()
        return item
    }

    public func toggle(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isDone.toggle()
        persist()
    }

    public func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }

    public func clearCompleted() {
        items.removeAll(where: \.isDone)
        persist()
    }

    private func persist() {
        AppPaths.saveJSON(items, to: file)
    }
}

public struct ShelfItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var path: String
    public var addedAt: Date

    public init(id: UUID = UUID(), path: String, addedAt: Date = Date()) {
        self.id = id
        self.path = path
        self.addedAt = addedAt
    }

    public var url: URL { URL(fileURLWithPath: path) }
    public var name: String { url.lastPathComponent }
    public var exists: Bool { FileManager.default.fileExists(atPath: path) }
}

@MainActor
public final class ShelfStore: ObservableObject {
    public static let shared = ShelfStore()

    @Published public var items: [ShelfItem] = []
    @Published public var selectedIDs: Set<UUID> = []
    private var floatingPanels: [NSPanel] = []
    private let file = "shelf.json"

    public init() {
        items = (AppPaths.loadJSON([ShelfItem].self, from: file) ?? []).filter(\.exists)
    }

    public func addURLs(_ urls: [URL]) {
        var added = 0
        for u in urls where FileManager.default.fileExists(atPath: u.path) {
            if !items.contains(where: { $0.path == u.path }) {
                items.insert(ShelfItem(path: u.path), at: 0)
                added += 1
            }
        }
        if added > 0 {
            persist()
            NoticeCenter.shared.post(NotchNotice(title: "Added to Shelf", subtitle: "\(added) item(s)", symbolName: "tray.and.arrow.down.fill", colorName: "blue", source: "Shelf"))
        }
    }

    public func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        selectedIDs.remove(id)
        persist()
    }

    public func clearAll() {
        items.removeAll()
        selectedIDs.removeAll()
        persist()
    }

    public var targetURLs: [URL] {
        let chosen = selectedIDs.isEmpty ? items : items.filter { selectedIDs.contains($0.id) }
        return chosen.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func pinFloatingImage(_ image: NSImage, title: String = "Pinned Reference") {
        let size = NSSize(width: min(420, max(180, image.size.width * 0.5)), height: min(340, max(140, image.size.height * 0.5)))
        let panel = NSPanel(
            contentRect: NSRect(x: 200, y: 250, width: size.width, height: size.height),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = title
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = .black
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let imgView = NSImageView(image: image)
        imgView.imageScaling = .scaleProportionallyUpOrDown
        panel.contentView = imgView
        panel.orderFrontRegardless()
        floatingPanels.append(panel)
    }

    private func persist() {
        AppPaths.saveJSON(items, to: file)
    }
}
