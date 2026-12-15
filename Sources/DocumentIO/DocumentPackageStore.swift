import EditorCore
import Foundation
import OSLog

public enum DocumentPackageError: Error, LocalizedError, Sendable, Equatable {
    case missingDocument(URL)
    case missingManifest(URL)
    case unsupportedFormat(String)
    case unsupportedVersion(Int)
    case corruptedRecoveryJournal(URL)

    public var errorDescription: String? {
        switch self {
        case .missingDocument: return "文档包缺少 document.json，无法打开。"
        case .missingManifest: return "文档包缺少 manifest.json，无法打开。"
        case .unsupportedFormat(let format): return "不支持的文档包格式：\(format)"
        case .unsupportedVersion(let version): return "不支持的文档包版本：\(version)，当前支持版本为 1–\(DocumentStoragePaths.currentPackageVersion)。"
        case .corruptedRecoveryJournal: return "自动恢复记录已损坏，无法读取。"
        }
    }
}

public enum DocumentStoragePaths {
    public static let packageFormat = "com.larkdraw.document-package"
    public static let currentPackageVersion = 2

    public static func applicationSupportRoot() throws -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let root = base.appendingPathComponent("larkdraw", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    public static func recoveryRoot() throws -> URL {
        let root = try applicationSupportRoot().appendingPathComponent("recovery", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    public static func defaultRecoveryRootURL() -> URL {
        (try? recoveryRoot()) ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("larkdraw-recovery", isDirectory: true)
    }
}

public struct DocumentPackageManifest: Hashable, Codable, Sendable {
    public struct Generator: Hashable, Codable, Sendable {
        public var app: String
        public var version: String

        public init(app: String = "larkdraw", version: String = "0.1") {
            self.app = app
            self.version = version
        }
    }

    public var format: String
    public var version: Int
    public var minimumReaderVersion: Int
    public var documentID: UUID
    public var createdAt: Date
    public var modifiedAt: Date
    public var generator: Generator
    public var sourceURL: URL?

    public init(
        format: String = DocumentStoragePaths.packageFormat,
        version: Int = DocumentStoragePaths.currentPackageVersion,
        minimumReaderVersion: Int = 1,
        documentID: UUID = UUID(),
        createdAt: Date = .now,
        modifiedAt: Date = .now,
        generator: Generator = .init(),
        sourceURL: URL? = nil
    ) {
        self.format = format
        self.version = version
        self.minimumReaderVersion = minimumReaderVersion
        self.documentID = documentID
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.generator = generator
        self.sourceURL = sourceURL
    }
}

public struct DocumentPackage: Hashable, Sendable {
    public var manifest: DocumentPackageManifest
    public var archive: DocumentArchive

    public init(manifest: DocumentPackageManifest, archive: DocumentArchive) {
        self.manifest = manifest
        self.archive = archive
    }
}

public enum DocumentMigrationManager {
    public static func migrate(_ document: DesignDocument, from version: Int, to targetVersion: Int = DocumentStoragePaths.currentPackageVersion) throws -> DesignDocument {
        guard version <= targetVersion else {
            throw DocumentPackageError.unsupportedVersion(version)
        }

        var current = document
        var currentVersion = version
        while currentVersion < targetVersion {
            switch currentVersion {
            case 1:
                current = migrateV1ToV2(current)
            default:
                break
            }
            currentVersion += 1
        }
        return current
    }

    private static func migrateV1ToV2(_ document: DesignDocument) -> DesignDocument {
        document
    }
}

public enum DocumentPackageStore {
    private static let manifestFileName = "manifest.json"
    private static let documentFileName = "document.json"
    private static let recoveryMarkerFileName = "session.lock"

    public static func save(
        document: DesignDocument,
        to packageURL: URL,
        documentID: UUID? = nil,
        generator: DocumentPackageManifest.Generator = .init(),
        sourceURL: URL? = nil
    ) throws -> DocumentPackage {
        let manifest = DocumentPackageManifest(
            documentID: documentID ?? UUID(),
            createdAt: document.metadata.createdAt,
            modifiedAt: document.metadata.modifiedAt,
            generator: generator,
            sourceURL: sourceURL?.standardizedFileURL
        )
        let archive = DocumentArchive(document: document)
        try write(manifest: manifest, archive: archive, to: packageURL)
        return DocumentPackage(manifest: manifest, archive: archive)
    }

    public static func load(from packageURL: URL) throws -> DocumentPackage {
        var coordinationError: NSError?
        var result: Result<DocumentPackage, Error>?
        NSFileCoordinator().coordinate(readingItemAt: packageURL, options: [], error: &coordinationError) { url in
            result = Result { try loadUncoordinated(from: url) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    private static func loadUncoordinated(from packageURL: URL) throws -> DocumentPackage {
        let manifestURL = packageURL.appendingPathComponent(manifestFileName)
        let documentURL = packageURL.appendingPathComponent(documentFileName)
        let fileManager = FileManager.default

        let archive: DocumentArchive
        let manifest: DocumentPackageManifest

        if fileManager.fileExists(atPath: manifestURL.path) {
            manifest = try readManifest(from: manifestURL)
            guard fileManager.fileExists(atPath: documentURL.path) else {
                throw DocumentPackageError.missingDocument(documentURL)
            }
            guard manifest.format == DocumentStoragePaths.packageFormat else {
                throw DocumentPackageError.unsupportedFormat(manifest.format)
            }
            guard (1...DocumentStoragePaths.currentPackageVersion).contains(manifest.version) else {
                throw DocumentPackageError.unsupportedVersion(manifest.version)
            }
            guard (1...DocumentStoragePaths.currentPackageVersion).contains(manifest.minimumReaderVersion) else {
                throw DocumentPackageError.unsupportedVersion(manifest.minimumReaderVersion)
            }
            archive = try readArchive(from: documentURL)
        } else if fileManager.fileExists(atPath: documentURL.path) {
            archive = try readArchive(from: documentURL)
            manifest = DocumentPackageManifest(version: 1)
        } else {
            throw DocumentPackageError.missingManifest(manifestURL)
        }

        let migratedDocument = try DocumentMigrationManager.migrate(
            archive.document,
            from: manifest.version,
            to: DocumentStoragePaths.currentPackageVersion
        )
        var updatedManifest = manifest
        updatedManifest.version = DocumentStoragePaths.currentPackageVersion
        updatedManifest.modifiedAt = migratedDocument.metadata.modifiedAt
        return DocumentPackage(
            manifest: updatedManifest,
            archive: DocumentArchive(document: migratedDocument)
        )
    }

    public static func write(
        manifest: DocumentPackageManifest,
        archive: DocumentArchive,
        to packageURL: URL
    ) throws {
        // Encode both records before creating or changing anything on disk.
        let manifestData = try makeEncoder(prettyPrinted: true).encode(manifest)
        let archiveData = try archive.encodedData()
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: packageURL, options: .forReplacing, error: &coordinationError) { url in
            result = Result { try publish(manifestData: manifestData, archiveData: archiveData, to: url) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        try result.get()
    }

    private static func publish(manifestData: Data, archiveData: Data, to packageURL: URL) throws {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        let exists = fm.fileExists(atPath: packageURL.path, isDirectory: &isDirectory)
        if exists {
            guard isDirectory.boolValue,
                  try packageURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
        } else {
            try fm.createDirectory(at: packageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        // Foundation chooses a replacement area on the destination volume.
        let replacementRoot = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                         appropriateFor: packageURL, create: true)
        defer {
            do { try fm.removeItem(at: replacementRoot) }
            catch { Logger(subsystem: "com.larkdraw.visualeditormac", category: "DocumentPackage").error("Replacement cleanup failed: \(error.localizedDescription, privacy: .private)") }
        }
        let staged = replacementRoot.appendingPathComponent(packageURL.lastPathComponent, isDirectory: true)
        if exists {
            // Preserve auxiliary and unknown package entries without editing them.
            try fm.copyItem(at: packageURL, to: staged)
        } else {
            try fm.createDirectory(at: staged, withIntermediateDirectories: true)
        }
        for (name, data) in [(manifestFileName, manifestData), (documentFileName, archiveData)] {
            let destination = staged.appendingPathComponent(name)
            // Unlink an old entry (including any symlink) before writing locally.
            if (try? destination.resourceValues(forKeys: [.isSymbolicLinkKey])) != nil {
                try fm.removeItem(at: destination)
            }
            try data.write(to: destination, options: .atomic)
        }
        try fm.createDirectory(at: staged.appendingPathComponent("recovery", isDirectory: true), withIntermediateDirectories: true)
        if exists {
            _ = try fm.replaceItemAt(packageURL, withItemAt: staged)
        } else {
            try fm.moveItem(at: staged, to: packageURL)
        }
    }

    private static func readManifest(from url: URL) throws -> DocumentPackageManifest {
        let decoder = makeDecoder()
        return try decoder.decode(DocumentPackageManifest.self, from: Data(contentsOf: url))
    }

    private static func readArchive(from url: URL) throws -> DocumentArchive {
        try DocumentArchive.decode(Data(contentsOf: url))
    }

    private static func makeEncoder(prettyPrinted: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = prettyPrinted ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

public struct DocumentRecoveryRecord: Hashable, Codable, Sendable {
    public var documentID: UUID
    public var packageURL: URL?
    public var updatedAt: Date

    public init(documentID: UUID, packageURL: URL? = nil, updatedAt: Date = .now) {
        self.documentID = documentID
        self.packageURL = packageURL
        self.updatedAt = updatedAt
    }
}

public struct DocumentRecoveryCatalog: Hashable, Codable, Sendable {
    public var records: [DocumentRecoveryRecord]

    public init(records: [DocumentRecoveryRecord] = []) {
        self.records = records
    }
}

public struct RecoveredDocument: Hashable, Sendable {
    public var documentID: UUID
    public var packageURL: URL?
    public var document: DesignDocument

    public init(documentID: UUID, packageURL: URL?, document: DesignDocument) {
        self.documentID = documentID
        self.packageURL = packageURL
        self.document = document
    }
}

public final class DocumentRecoveryStore: @unchecked Sendable {
    private let rootURL: URL
    private let catalogURL: URL
    private let sessionLockURL: URL

    public init(rootURL: URL = DocumentStoragePaths.defaultRecoveryRootURL()) {
        self.rootURL = rootURL
        self.catalogURL = rootURL.appendingPathComponent("index.json")
        self.sessionLockURL = rootURL.appendingPathComponent("session.lock")
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    public var hasUncleanShutdown: Bool {
        FileManager.default.fileExists(atPath: sessionLockURL.path)
    }

    public func beginApplicationSession() throws {
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let data = Data("running".utf8)
        try data.write(to: sessionLockURL, options: [.atomic])
    }

    public func endApplicationSession() throws {
        if FileManager.default.fileExists(atPath: sessionLockURL.path) {
            try FileManager.default.removeItem(at: sessionLockURL)
        }
    }

    public func recordAutosave(documentID: UUID, packageURL: URL?, archive: DocumentArchive) throws {
        let entry = DocumentRecoveryEntry(documentID: documentID, packageURL: packageURL, timestamp: .now, archive: archive)
        let docDirectory = rootURL.appendingPathComponent(documentID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: docDirectory, withIntermediateDirectories: true)
        let journalURL = docDirectory.appendingPathComponent("journal.jsonl")
        let entryData = try makeEncoder(prettyPrinted: false).encode(entry)
        // Recovery only needs the newest document state. Replacing the journal
        // keeps autosave cost bounded instead of accumulating full archives.
        try entryData.write(to: journalURL, options: [.atomic])
        try updateCatalog(with: DocumentRecoveryRecord(documentID: documentID, packageURL: packageURL, updatedAt: .now))
    }

    public func recoverAllDocuments() throws -> [RecoveredDocument] {
        guard hasUncleanShutdown else { return [] }
        let catalog = try loadCatalog()
        let entries = catalog.records.sorted { $0.updatedAt > $1.updatedAt }
        var recovered: [RecoveredDocument] = []
        for record in entries {
            if let document = try recoverDocument(documentID: record.documentID) {
                recovered.append(RecoveredDocument(documentID: record.documentID, packageURL: record.packageURL, document: document))
            }
        }
        return recovered
    }

    public func recoveryRecords() throws -> [DocumentRecoveryRecord] {
        let catalog = try loadCatalog()
        return catalog.records.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func recoverDocument(documentID: UUID) throws -> DesignDocument? {
        let docDirectory = rootURL.appendingPathComponent(documentID.uuidString, isDirectory: true)
        let journalURL = docDirectory.appendingPathComponent("journal.jsonl")
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return nil }
        guard let data = try readLastJournalEntry(from: journalURL) else { return nil }
        let entry = try makeDecoder().decode(DocumentRecoveryEntry.self, from: data)
        return entry.archive.document
    }

    public func clearRecovery(documentID: UUID) throws {
        let docDirectory = rootURL.appendingPathComponent(documentID.uuidString, isDirectory: true)
        if FileManager.default.fileExists(atPath: docDirectory.path) {
            try FileManager.default.removeItem(at: docDirectory)
        }
        var catalog = try loadCatalog()
        catalog.records.removeAll { $0.documentID == documentID }
        try saveCatalog(catalog)
    }

    public func clearApplicationSessionMarker() throws {
        if FileManager.default.fileExists(atPath: sessionLockURL.path) {
            try FileManager.default.removeItem(at: sessionLockURL)
        }
    }

    private func updateCatalog(with record: DocumentRecoveryRecord) throws {
        var catalog = try loadCatalog()
        catalog.records.removeAll { $0.documentID == record.documentID }
        catalog.records.append(record)
        try saveCatalog(catalog)
    }

    private func loadCatalog() throws -> DocumentRecoveryCatalog {
        guard FileManager.default.fileExists(atPath: catalogURL.path) else {
            return DocumentRecoveryCatalog()
        }
        let data = try Data(contentsOf: catalogURL)
        return try makeDecoder().decode(DocumentRecoveryCatalog.self, from: data)
    }

    private func saveCatalog(_ catalog: DocumentRecoveryCatalog) throws {
        let data = try makeEncoder(prettyPrinted: true).encode(catalog)
        try data.write(to: catalogURL, options: [.atomic])
    }

    private func readLastJournalEntry(from url: URL) throws -> Data? {
        // Autosave replaces this file atomically with one complete JSON entry.
        // Reading it as a backwards-scanned JSONL file caused a large document
        // to be copied into an ever-growing array during startup recovery.
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        return data.isEmpty ? nil : data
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

public struct DocumentRecoveryEntry: Hashable, Codable, Sendable {
    public var documentID: UUID
    public var packageURL: URL?
    public var timestamp: Date
    public var archive: DocumentArchive

    public init(documentID: UUID, packageURL: URL? = nil, timestamp: Date = .now, archive: DocumentArchive) {
        self.documentID = documentID
        self.packageURL = packageURL
        self.timestamp = timestamp
        self.archive = archive
    }
}

public enum DocumentAutosaveResult: Equatable, Sendable {
    case noChanges
    case saved
    case recoveryOnly
    case failed
}

@MainActor
public final class DocumentAutosaveCoordinator {
    private struct PendingSnapshot {
        var recoveryID: UUID
        var documentID: UUID
        var packageURL: URL?
        var archive: DocumentArchive
    }

    private let recoveryStore: DocumentRecoveryStore
    private let delayNanoseconds: UInt64
    private var pendingSnapshot: PendingSnapshot?
    private var task: Task<Void, Never>?
    private var lastReportedFailure: String?

    public var onFailure: ((Error) -> Void)?

    public init(recoveryStore: DocumentRecoveryStore = .init(), delayNanoseconds: UInt64 = 750_000_000) {
        self.recoveryStore = recoveryStore
        self.delayNanoseconds = delayNanoseconds
    }

    /// `documentID` belongs to the saved package; `recoveryID` belongs to this
    /// editing session. Distinct windows must not share a recovery journal,
    /// even when their source packages carry the same document identity.
    public func noteChange(document: DesignDocument, documentID: UUID, packageURL: URL?, recoveryID: UUID? = nil) {
        pendingSnapshot = PendingSnapshot(recoveryID: recoveryID ?? documentID, documentID: documentID, packageURL: packageURL, archive: DocumentArchive(document: document))
        schedule()
    }

    @discardableResult
    public func flush(reportFailure: Bool = true) -> DocumentAutosaveResult {
        task?.cancel()
        task = nil
        guard let snapshot = pendingSnapshot else { return .noChanges }
        return persist(snapshot, reportFailure: reportFailure)
    }

    public func cancel() {
        task?.cancel()
        task = nil
        pendingSnapshot = nil
    }

    private func schedule() {
        task?.cancel()
        let snapshot = pendingSnapshot
        task = Task { [delayNanoseconds] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard !Task.isCancelled, let snapshot else { return }
            self.persist(snapshot)
        }
    }

    @discardableResult
    private func persist(_ snapshot: PendingSnapshot, reportFailure: Bool = true) -> DocumentAutosaveResult {
        var recoverySaved = false
        var packageSaved = false
        var failures: [String] = []
        do {
            try recoveryStore.recordAutosave(
                documentID: snapshot.recoveryID,
                packageURL: snapshot.packageURL,
                archive: snapshot.archive
            )
            recoverySaved = true
        } catch {
            failures.append("自动恢复备份失败：\(error.localizedDescription)")
        }

        if let packageURL = snapshot.packageURL {
            do {
                _ = try DocumentPackageStore.save(
                    document: snapshot.archive.document,
                    to: packageURL,
                    documentID: snapshot.documentID
                )
                packageSaved = true
            } catch {
                failures.append("文档自动保存失败：\(error.localizedDescription)")
            }
        }

        let result: DocumentAutosaveResult = packageSaved ? .saved : (recoverySaved ? .recoveryOnly : .failed)
        guard !failures.isEmpty else {
            lastReportedFailure = nil
            return result
        }

        let message = failures.joined(separator: "\n")
        if reportFailure, message != lastReportedFailure {
            lastReportedFailure = message
            onFailure?(DocumentAutosaveFailure(message: message))
        }
        return result
    }
}

public struct DocumentAutosaveFailure: Error, LocalizedError, Sendable {
    public let message: String

    public init(message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}
