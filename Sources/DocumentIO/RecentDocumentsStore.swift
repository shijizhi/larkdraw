import Foundation

public struct RecentDocumentRecord: Hashable, Codable, Sendable, Identifiable {
    public var packageURL: URL
    public var displayName: String
    public var lastOpenedAt: Date
    public var bookmarkData: Data?

    public init(
        packageURL: URL,
        displayName: String,
        lastOpenedAt: Date = .now,
        bookmarkData: Data? = nil
    ) {
        self.packageURL = packageURL.standardizedFileURL
        self.displayName = displayName
        self.lastOpenedAt = lastOpenedAt
        self.bookmarkData = bookmarkData
    }

    public var id: String {
        packageURL.standardizedFileURL.absoluteString
    }
}

public struct RecentDocumentsCatalog: Hashable, Codable, Sendable {
    public var records: [RecentDocumentRecord]

    public init(records: [RecentDocumentRecord] = []) {
        self.records = records
    }
}

public final class RecentDocumentsStore: @unchecked Sendable {
    private let catalogURL: URL
    private let maxEntries: Int

    public init(
        rootURL: URL = (try? DocumentStoragePaths.applicationSupportRoot())
            .map { $0.appendingPathComponent("recent-documents", isDirectory: true) }
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("larkdraw-recent-documents", isDirectory: true),
        maxEntries: Int = 12
    ) {
        self.catalogURL = rootURL.appendingPathComponent("recent.json")
        self.maxEntries = max(1, maxEntries)
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    public func recentDocuments(limit: Int? = nil) -> [RecentDocumentRecord] {
        let catalog = (try? loadCatalog()) ?? RecentDocumentsCatalog()
        let count = min(limit ?? maxEntries, maxEntries)
        return catalog.records
            .sorted { $0.lastOpenedAt > $1.lastOpenedAt }
            .prefix(count)
            .map { $0 }
    }

    public func recordOpen(
        packageURL: URL,
        displayName: String,
        lastOpenedAt: Date = .now,
        bookmarkData: Data? = nil,
        replacingPreviousURL: URL? = nil
    ) {
        do {
            var catalog = try loadCatalog()
            let normalizedURL = packageURL.standardizedFileURL
            let existingBookmark = catalog.records.first {
                $0.packageURL.standardizedFileURL == normalizedURL
            }?.bookmarkData
            // Only pass a previous URL after bookmark resolution has proved it
            // now refers to this destination. Save As does not imply relocation.
            let previousURL = replacingPreviousURL?.standardizedFileURL
            catalog.records.removeAll {
                $0.packageURL.standardizedFileURL == normalizedURL || $0.packageURL.standardizedFileURL == previousURL
            }
            catalog.records.append(
                RecentDocumentRecord(
                    packageURL: normalizedURL,
                    displayName: displayName,
                    lastOpenedAt: lastOpenedAt,
                    bookmarkData: bookmarkData ?? existingBookmark
                )
            )
            catalog.records.sort { $0.lastOpenedAt > $1.lastOpenedAt }
            if catalog.records.count > maxEntries {
                catalog.records = Array(catalog.records.prefix(maxEntries))
            }
            try saveCatalog(catalog)
        } catch {
            // Recent documents are best-effort only.
        }
    }

    public func remove(packageURL: URL) {
        do {
            var catalog = try loadCatalog()
            let normalizedURL = packageURL.standardizedFileURL
            catalog.records.removeAll { $0.packageURL.standardizedFileURL == normalizedURL }
            try saveCatalog(catalog)
        } catch {
            // Best-effort.
        }
    }

    public func clear() {
        try? FileManager.default.removeItem(at: catalogURL)
    }

    private func loadCatalog() throws -> RecentDocumentsCatalog {
        guard FileManager.default.fileExists(atPath: catalogURL.path) else {
            return RecentDocumentsCatalog()
        }
        let data = try Data(contentsOf: catalogURL)
        return try makeDecoder().decode(RecentDocumentsCatalog.self, from: data)
    }

    private func saveCatalog(_ catalog: RecentDocumentsCatalog) throws {
        let data = try makeEncoder(prettyPrinted: true).encode(catalog)
        try data.write(to: catalogURL, options: [.atomic])
    }

    private func makeEncoder(prettyPrinted: Bool) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = prettyPrinted ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
