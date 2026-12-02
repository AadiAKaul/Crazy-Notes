import Foundation

struct LibraryLocationError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

final class LibraryLocation {
    let file: URL
    private let folder: URL?

    init(file: URL) {
        self.file = file
        folder = nil
    }

    init(bookmark: Data) throws {
        var stale = false
        let folder = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                             relativeTo: nil, bookmarkDataIsStale: &stale)
        guard folder.startAccessingSecurityScopedResource() else {
            throw LibraryLocationError("macOS no longer grants access to this folder. Choose it again.")
        }
        self.folder = folder
        file = folder.appending(path: "library.json")
    }

    var isExternal: Bool { folder != nil }
    var fileExists: Bool {
        let manager = FileManager.default
        return manager.fileExists(atPath: file.path) || manager.isUbiquitousItem(at: file)
    }

    func read() throws -> Data? {
        if FileManager.default.isUbiquitousItem(at: file),
           try file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus == .notDownloaded {
            try FileManager.default.startDownloadingUbiquitousItem(at: file)
            throw LibraryLocationError("iCloud Drive is downloading the library. Try again when it is available.")
        }
        if !isExternal { return try Self.readFile(file) }
        let coordinator = NSFileCoordinator()
        var error: NSError?
        var result: Result<Data?, Error>?
        coordinator.coordinate(readingItemAt: file, options: .withoutChanges, error: &error) { url in
            result = Result { try Self.readFile(url) }
        }
        if let error { throw error }
        guard let result else { throw LibraryLocationError("The library could not be opened.") }
        return try result.get()
    }

    func write(_ data: Data, replacing expected: Data?) throws {
        if !isExternal {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.writeFile(data, to: file)
            return
        }
        let coordinator = NSFileCoordinator()
        var error: NSError?
        var result: Result<Void, Error>?
        coordinator.coordinate(writingItemAt: file, options: .forReplacing, error: &error) { url in
            result = Result {
                guard try Self.readFile(url) == expected else {
                    throw LibraryLocationError("The library changed on disk. Choose an empty folder to keep a copy of your edits.")
                }
                if FileManager.default.isUbiquitousItem(at: url),
                   NSFileVersion.unresolvedConflictVersionsOfItem(at: url)?.isEmpty == false {
                    throw LibraryLocationError("iCloud found two versions. Choose an empty folder to keep a copy of your edits.")
                }
                try Self.writeFile(data, to: url)
            }
        }
        if let error { throw error }
        guard let result else { throw LibraryLocationError("Crazy Notes could not write to this folder.") }
        try result.get()
    }

    private static func readFile(_ url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    private static func writeFile(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    deinit { folder?.stopAccessingSecurityScopedResource() }
}

final class LibraryFileWatcher: NSObject, NSFilePresenter {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let onChange: @Sendable () -> Void

    init(file: URL, onChange: @escaping @Sendable () -> Void) {
        presentedItemURL = file
        self.onChange = onChange
        super.init()
        presentedItemOperationQueue.maxConcurrentOperationCount = 1
    }

    func presentedItemDidChange() { onChange() }
}
