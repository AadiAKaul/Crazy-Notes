import AppKit
import LocalAuthentication
import Observation
import SwiftUI

enum Paper: String, CaseIterable, Codable, Identifiable {
    case lemon, mint, coral, sky, lavender, lilac, peach, lime, aqua, rose

    var id: Self { self }
    var name: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .lemon: Color(red: 1, green: 0.92, blue: 0.58)
        case .mint: Color(red: 0.67, green: 0.90, blue: 0.78)
        case .coral: Color(red: 1, green: 0.71, blue: 0.68)
        case .sky: Color(red: 0.65, green: 0.85, blue: 0.98)
        case .lavender: Color(red: 0.78, green: 0.74, blue: 0.98)
        case .lilac: Color(red: 0.91, green: 0.74, blue: 0.93)
        case .peach: Color(red: 1, green: 0.78, blue: 0.60)
        case .lime: Color(red: 0.82, green: 0.91, blue: 0.57)
        case .aqua: Color(red: 0.64, green: 0.90, blue: 0.91)
        case .rose: Color(red: 0.99, green: 0.76, blue: 0.84)
        }
    }
}

enum FolderColor: String, CaseIterable, Codable, Identifiable {
    case blue, green, purple, coral, amber, graphite

    var id: Self { self }
    var name: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .blue: Color(red: 0.20, green: 0.52, blue: 0.88)
        case .green: Color(red: 0.24, green: 0.65, blue: 0.39)
        case .purple: Color(red: 0.61, green: 0.42, blue: 0.80)
        case .coral: Color(red: 0.91, green: 0.38, blue: 0.34)
        case .amber: Color(red: 0.87, green: 0.60, blue: 0.18)
        case .graphite: Color(red: 0.48, green: 0.51, blue: 0.55)
        }
    }
}

enum NoteTextSize: String, CaseIterable, Codable, Identifiable {
    case small, regular, large

    var id: Self { self }
    var name: String { rawValue.capitalized }
    var points: CGFloat {
        switch self {
        case .small: 15
        case .regular: 18
        case .large: 22
        }
    }

    func scaled(_ baseSize: CGFloat) -> CGFloat {
        baseSize * points / Self.regular.points
    }
}

enum NoteSort: String, CaseIterable, Codable, Identifiable {
    case recent, newest

    var id: Self { self }
    var name: String { rawValue.capitalized }

    func date(for note: CrazyNote) -> Date {
        switch self {
        case .recent: note.modifiedAt
        case .newest: note.createdAt
        }
    }
}

struct NoteFolder: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var color: FolderColor
}

struct CrazyNote: Codable, Identifiable, Equatable {
    let id: UUID
    let createdAt: Date
    var modifiedAt: Date
    var title = ""
    var text = ""
    var paper = Paper.lemon
    var textSize = NoteTextSize.regular
    var bodyStyle: NoteBodyStyle?
    var isPinnedToTop = false
    var folderID: UUID?
    var isProtected = false

    private enum CodingKeys: String, CodingKey {
        case id, createdAt, modifiedAt, title, text, paper, textSize, folderID
        case bodyStyle, isPinnedToTop
        case isProtected = "isLocked"
    }

    init(id: UUID, createdAt: Date, modifiedAt: Date, title: String = "", text: String = "",
         paper: Paper = .lemon, textSize: NoteTextSize = .regular, folderID: UUID? = nil, isProtected: Bool = false) {
        self.id = id
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.title = title
        self.text = text
        self.paper = paper
        self.textSize = textSize
        self.folderID = folderID
        self.isProtected = isProtected
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        modifiedAt = try container.decode(Date.self, forKey: .modifiedAt)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        paper = try container.decodeIfPresent(Paper.self, forKey: .paper) ?? .lemon
        textSize = try container.decodeIfPresent(NoteTextSize.self, forKey: .textSize) ?? .regular
        bodyStyle = try container.decodeIfPresent(NoteBodyStyle.self, forKey: .bodyStyle)
        isPinnedToTop = try container.decodeIfPresent(Bool.self, forKey: .isPinnedToTop) ?? false
        folderID = try container.decodeIfPresent(UUID.self, forKey: .folderID)
        isProtected = try container.decodeIfPresent(Bool.self, forKey: .isProtected) ?? false
    }

    // Older notes only stored a size preset. Keep it until the first formatting change.
    var effectiveStyle: NoteBodyStyle { bodyStyle ?? NoteBodyStyle(points: Int(textSize.points)) }
    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var displayTitle: String { trimmedTitle.isEmpty ? "Untitled note" : trimmedTitle }
    var excerpt: String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}

private struct LibraryFile: Codable {
    var notes: [CrazyNote] = []
    var folders: [NoteFolder] = []
    var sort = NoteSort.recent
    var skipsUntitledWarning = false

    init(notes: [CrazyNote] = [], folders: [NoteFolder] = [], sort: NoteSort = .recent,
         skipsUntitledWarning: Bool = false) {
        self.notes = notes
        self.folders = folders
        self.sort = sort
        self.skipsUntitledWarning = skipsUntitledWarning
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        notes = try container.decodeIfPresent([CrazyNote].self, forKey: .notes) ?? []
        folders = try container.decodeIfPresent([NoteFolder].self, forKey: .folders) ?? []
        sort = try container.decodeIfPresent(NoteSort.self, forKey: .sort) ?? .recent
        skipsUntitledWarning = try container.decodeIfPresent(Bool.self, forKey: .skipsUntitledWarning) ?? false
    }
}

@MainActor
enum NoteAuthenticator {
    enum Action {
        case openNote
        case turnOffLock

        func reason(for title: String) -> String {
            switch self {
            case .openNote: "Unlock “\(title)” in Crazy Notes"
            case .turnOffLock: "Turn off the lock on “\(title)” in Crazy Notes"
            }
        }
    }

    enum Outcome {
        case authenticated
        case cancelled
        case failed(String)
    }

    #if DEBUG
    private static var testAttempts = 0
    private static var testDisableAttempts = 0
    #endif

    static func authenticate(noteTitle: String, action: Action) async -> Outcome {
        #if DEBUG
        if let mode = ProcessInfo.processInfo.environment["CRAZYNOTES_TEST_AUTH"] {
            testAttempts += 1
            switch mode {
            case "pass":
                return .authenticated
            case "fail-then-pass":
                return testAttempts == 1 ? .failed("Authentication failed. Try again.") : .authenticated
            case "disable-fail-then-pass":
                if action == .turnOffLock {
                    testDisableAttempts += 1
                    if testDisableAttempts == 1 { return .failed("Authentication failed. Try again.") }
                }
                return .authenticated
            case "cancel":
                return .cancelled
            default:
                break
            }
        }
        #endif

        let context = LAContext()
        context.touchIDAuthenticationAllowableReuseDuration = 0
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return .failed(error?.localizedDescription ?? "Touch ID and Mac password login are unavailable.")
        }
        do {
            let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: action.reason(for: noteTitle))
            return success ? .authenticated : .failed("Authentication failed. Try again.")
        } catch let laError as LAError where laError.code == .userCancel || laError.code == .appCancel || laError.code == .systemCancel {
            return .cancelled
        } catch {
            return .failed("Authentication failed. Try again.")
        }
    }
}

@MainActor
@Observable
final class CrazyNotesLibrary {
    private(set) var notes: [CrazyNote]
    private(set) var folders: [NoteFolder]
    private(set) var sort: NoteSort
    private(set) var skipsUntitledWarning: Bool
    private(set) var storageError: String?
    private var unlockedNotes: Set<UUID> = []
    @ObservationIgnored private var savedNotes: [UUID: CrazyNote]
    @ObservationIgnored private var pendingWrite: Task<Void, Never>?
    @ObservationIgnored private var canWrite = true
    @ObservationIgnored private var originalFile: Data?
    @ObservationIgnored private var persistedSnapshot: Data?
    @ObservationIgnored private var watcher: LibraryFileWatcher?
    @ObservationIgnored var onExternalReload: (() -> Void)?
    private var storage: LibraryLocation
    var location: URL { storage.file }
    var usesDefaultFolder: Bool { !storage.isExternal }

    convenience init(url: URL) { self.init(storage: LibraryLocation(file: url)) }

    convenience init(bookmark: Data) throws { self.init(storage: try LibraryLocation(bookmark: bookmark)) }

    private init(storage: LibraryLocation) {
        self.storage = storage
        var file = LibraryFile()
        do {
            originalFile = try storage.read()
            if let originalFile { file = try JSONDecoder().decode(LibraryFile.self, from: originalFile) }
            persistedSnapshot = try Self.encode(file)
        } catch {
            canWrite = false
            storageError = "Crazy Notes could not read its library. \(error.localizedDescription)"
        }
        notes = file.notes
        folders = file.folders
        sort = file.sort
        skipsUntitledWarning = file.skipsUntitledWarning
        savedNotes = Dictionary(file.notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func watchLocation() {
        guard storage.isExternal, watcher == nil else { return }
        let file = storage.file
        let observer = LibraryFileWatcher(file: file) { [weak self] in
            Task { @MainActor in
                guard let self, self.location == file else { return }
                self.reloadExternalLibrary()
            }
        }
        watcher = observer
        NSFileCoordinator.addFilePresenter(observer)
    }

    func stopWatchingLocation() {
        if let watcher { NSFileCoordinator.removeFilePresenter(watcher) }
        watcher = nil
    }

    func switchLocation(to target: LibraryLocation, openingExisting: Bool) throws {
        let diskData: Data
        let snapshot: Data
        if openingExisting {
            guard let incoming = try target.read() else {
                throw LibraryLocationError("The library file is no longer available in this folder.")
            }
            let file = try JSONDecoder().decode(LibraryFile.self, from: incoming)
            snapshot = try Self.encode(file)
            diskData = incoming
            apply(file)
        } else {
            guard canWrite else { throw LibraryLocationError("Open a readable library before copying it.") }
            snapshot = try currentSnapshot()
            try target.write(snapshot, replacing: nil)
            diskData = snapshot
        }
        pendingWrite?.cancel()
        pendingWrite = nil
        stopWatchingLocation()
        storage = target
        persistedSnapshot = snapshot
        originalFile = diskData
        canWrite = true
        storageError = nil
        watchLocation()
    }

    func reloadExternalLibrary() {
        guard storage.isExternal else { return }
        do {
            if canWrite, try currentSnapshot() != persistedSnapshot { return }
            guard let data = try storage.read(), data != originalFile || !canWrite else { return }
            let file = try JSONDecoder().decode(LibraryFile.self, from: data)
            let snapshot = try Self.encode(file)
            let drafts = notes.filter { $0.trimmedTitle.isEmpty }
            apply(file)
            let draftIDs = Set(drafts.map(\.id))
            notes.removeAll { draftIDs.contains($0.id) }
            notes.append(contentsOf: drafts)
            originalFile = data
            persistedSnapshot = snapshot
            canWrite = true
            storageError = nil
            onExternalReload?()
        } catch {
            storageError = "Crazy Notes could not refresh your library. \(error.localizedDescription)"
        }
    }

    private func apply(_ file: LibraryFile) {
        notes = file.notes
        folders = file.folders
        sort = file.sort
        skipsUntitledWarning = file.skipsUntitledWarning
        savedNotes = Dictionary(file.notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        relockAll()
    }

    private static func encode(_ file: LibraryFile) throws -> Data {
        var canonical = file
        canonical.notes.sort { $0.id.uuidString < $1.id.uuidString }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(canonical)
    }

    private func currentSnapshot() throws -> Data {
        try Self.encode(LibraryFile(notes: Array(savedNotes.values), folders: folders, sort: sort,
                                   skipsUntitledWarning: skipsUntitledWarning))
    }

    func note(_ id: UUID) -> CrazyNote? { notes.first { $0.id == id } }

    func folder(_ id: UUID?) -> NoteFolder? { folders.first { $0.id == id } }

    func visibleNotes(folder id: UUID?) -> [CrazyNote] {
        notes.filter { id == nil || $0.folderID == id }.sorted { first, second in
            if first.isPinnedToTop != second.isPinnedToTop { return first.isPinnedToTop }
            let left = sort.date(for: first)
            let right = sort.date(for: second)
            return left == right ? first.id.uuidString < second.id.uuidString : left > right
        }
    }

    func recentNotes(limit: Int) -> [CrazyNote] {
        notes.filter { !$0.trimmedTitle.isEmpty }.sorted {
            $0.modifiedAt == $1.modifiedAt ? $0.id.uuidString < $1.id.uuidString : $0.modifiedAt > $1.modifiedAt
        }.prefix(limit).map { $0 }
    }

    @discardableResult
    func createNote(folder id: UUID? = nil, paper: Paper = .lemon, textSize: NoteTextSize = .regular) -> UUID {
        let now = Date()
        let note = CrazyNote(id: UUID(), createdAt: now, modifiedAt: now, paper: paper, textSize: textSize, folderID: id)
        notes.append(note)
        return note.id
    }

    func toggleListPin(_ id: UUID) {
        // Changing list order must not count as editing the note.
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].isPinnedToTop.toggle()
        if savedNotes[id] != nil {
            savedNotes[id]?.isPinnedToTop = notes[index].isPinnedToTop
            scheduleWrite()
        }
    }

    func edit(_ id: UUID, _ change: (inout CrazyNote) -> Void) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        var updated = notes[index]
        change(&updated)
        guard updated != notes[index] else { return }
        updated.modifiedAt = .now
        notes[index] = updated
        // An existing saved copy stays on disk until a newly untitled version is explicitly discarded.
        if !updated.trimmedTitle.isEmpty {
            savedNotes[id] = updated
            scheduleWrite()
        }
    }

    func isLocked(_ note: CrazyNote) -> Bool {
        note.isProtected && !unlockedNotes.contains(note.id)
    }

    func unlock(_ id: UUID) {
        guard note(id)?.isProtected == true else { return }
        unlockedNotes.insert(id)
    }

    func relock(_ id: UUID) {
        unlockedNotes.remove(id)
    }

    func relockAll() {
        unlockedNotes.removeAll()
    }

    func setProtection(_ id: UUID, enabled: Bool) {
        guard let index = notes.firstIndex(where: { $0.id == id }),
              notes[index].isProtected != enabled else { return }
        notes[index].isProtected = enabled
        relock(id)
        if !notes[index].trimmedTitle.isEmpty {
            savedNotes[id] = notes[index]
        } else if savedNotes[id] != nil {
            savedNotes[id]?.isProtected = enabled
        }
        if savedNotes[id] != nil { flush() }
    }

    @discardableResult
    func deleteUntitled(_ id: UUID, skipFutureWarnings: Bool = false) -> Bool {
        guard let note = note(id), note.trimmedTitle.isEmpty else { return false }
        return deleteNote(id, skipFutureWarnings: skipFutureWarnings)
    }

    func deleteNote(_ id: UUID) -> Bool {
        deleteNote(id, skipFutureWarnings: false)
    }

    private func deleteNote(_ id: UUID, skipFutureWarnings: Bool) -> Bool {
        let old = savedNotes.removeValue(forKey: id)
        let oldPreference = skipsUntitledWarning
        if skipFutureWarnings { skipsUntitledWarning = true }
        if (old != nil || oldPreference != skipsUntitledWarning), !flush() {
            savedNotes[id] = old
            skipsUntitledWarning = oldPreference
            return false
        }
        relock(id)
        notes.removeAll { $0.id == id }
        return true
    }

    func createFolder(named name: String, color: FolderColor) -> UUID? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let existing = folders.first(where: { $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }) {
            return existing.id
        }
        let folder = NoteFolder(id: UUID(), name: trimmed, color: color)
        folders.append(folder)
        scheduleWrite()
        return folder.id
    }

    @discardableResult
    func renameFolder(_ id: UUID, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = folders.firstIndex(where: { $0.id == id }),
              !folders.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }) else {
            return false
        }
        folders[index].name = trimmed
        flush()
        return true
    }

    func deleteFolder(_ id: UUID) {
        guard folders.contains(where: { $0.id == id }) else { return }
        folders.removeAll { $0.id == id }
        for index in notes.indices where notes[index].folderID == id {
            notes[index].folderID = nil
            if !notes[index].trimmedTitle.isEmpty {
                savedNotes[notes[index].id] = notes[index]
            }
        }
        flush()
    }

    func changeFolderColor(_ id: UUID, to color: FolderColor) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[index].color = color
        scheduleWrite()
    }

    func setSort(_ sort: NoteSort) {
        self.sort = sort
        scheduleWrite()
    }

    func setUntitledConfirmation(_ enabled: Bool) {
        skipsUntitledWarning = !enabled
        flush()
    }

    @discardableResult
    func flush() -> Bool {
        pendingWrite?.cancel()
        pendingWrite = nil
        guard canWrite else { return false }
        do {
            let data = try currentSnapshot()
            if data == persistedSnapshot { return true }
            try storage.write(data, replacing: originalFile)
            originalFile = data
            persistedSnapshot = data
            storageError = nil
            return true
        } catch let conflict as LibraryLocationError {
            storageError = conflict.localizedDescription
            return false
        } catch {
            storageError = "Crazy Notes could not save to its library. Your changes are still in this window."
            return false
        }
    }

    private func scheduleWrite() {
        pendingWrite?.cancel()
        pendingWrite = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) }
            catch { return }
            self?.flush()
        }
    }
}
