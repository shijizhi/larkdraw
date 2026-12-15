import EditorCore
import DocumentIO
import Foundation
import Testing

@Test func bookmarkConfirmedRelocationReplacesAliasWithoutEvictingOtherRecents() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = RecentDocumentsStore(rootURL: root, maxEntries: 3)
    let old = URL(fileURLWithPath: "/tmp/old/location/Same.vdesign")
    let moved = URL(fileURLWithPath: "/tmp/new/location/Same.vdesign")
    let other = URL(fileURLWithPath: "/tmp/other/Same.vdesign")
    let copy = URL(fileURLWithPath: "/tmp/copy/Same.vdesign")
    store.recordOpen(packageURL: other, displayName: "Other", bookmarkData: Data([1]))
    store.recordOpen(packageURL: copy, displayName: "Save As copy", bookmarkData: Data([2]))
    store.recordOpen(packageURL: old, displayName: "Old", bookmarkData: Data([3]))
    store.recordOpen(packageURL: moved, displayName: "Moved", bookmarkData: Data([4]), replacingPreviousURL: old)
    let records = store.recentDocuments()
    #expect(records.count == 3)
    #expect(Set(records.map(\.packageURL)) == Set([moved, other, copy].map(\.standardizedFileURL)))
    #expect(records.first?.packageURL == moved.standardizedFileURL)
    #expect(records.first?.bookmarkData == Data([4]))
    #expect(records.first(where: { $0.packageURL == other })?.bookmarkData == Data([1]))
    #expect(records.first(where: { $0.packageURL == copy })?.bookmarkData == Data([2]))
}

@Test func ordinaryRecentRegistrationKeepsBothPathsForSaveAs() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = RecentDocumentsStore(rootURL: root)
    let source = root.appendingPathComponent("source/Same.vdesign")
    let copy = root.appendingPathComponent("copy/Same.vdesign")
    store.recordOpen(packageURL: source, displayName: "Same", bookmarkData: Data([7]))
    store.recordOpen(packageURL: copy, displayName: "Same", bookmarkData: Data([8]))
    #expect(Set(store.recentDocuments().map(\.packageURL)) == Set([source, copy]))
    #expect(store.recentDocuments().count == 2)
}

@MainActor
@Test func documentAutosaveCoordinatorWritesPackageWhenDocumentHasURL() throws {
    let recoveryRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let recoveryStore = DocumentRecoveryStore(rootURL: recoveryRoot)
    let coordinator = DocumentAutosaveCoordinator(recoveryStore: recoveryStore, delayNanoseconds: 1)

    let packageURL = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
        .appendingPathComponent("Autosave.vdesign", isDirectory: true)
    let documentID = UUID()

    let originalDocument = DesignDocument(
        metadata: .init(name: "Autosave"),
        pages: [
            DesignPage(name: "Page 1")
        ]
    )
    let changedDocument = DesignDocument(
        metadata: .init(name: "Autosave Updated"),
        pages: [
            DesignPage(name: "Page 1")
        ]
    )

    _ = try DocumentPackageStore.save(document: originalDocument, to: packageURL)
    coordinator.noteChange(document: changedDocument, documentID: documentID, packageURL: packageURL)
    coordinator.flush()

    let loaded = try DocumentPackageStore.load(from: packageURL)
    #expect(loaded.archive.document.metadata.name == "Autosave Updated")
}

@MainActor
@Test func documentAutosaveCoordinatorWritesRecoveryWhenDocumentHasNoURL() throws {
    let recoveryRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let recoveryStore = DocumentRecoveryStore(rootURL: recoveryRoot)
    let coordinator = DocumentAutosaveCoordinator(recoveryStore: recoveryStore, delayNanoseconds: 1)
    let documentID = UUID()

    let changedDocument = DesignDocument(
        metadata: .init(name: "Untitled Updated"),
        pages: [
            DesignPage(name: "Page 1")
        ]
    )

    coordinator.noteChange(document: changedDocument, documentID: documentID, packageURL: nil)
    coordinator.flush()

    let records = try recoveryStore.recoveryRecords()
    #expect(records.count == 1)
    #expect(records[0].documentID == documentID)
    #expect(records[0].packageURL == nil)

    let recovered = try recoveryStore.recoverDocument(documentID: documentID)
    #expect(recovered?.metadata.name == "Untitled Updated")
}

@MainActor
@Test func documentAutosaveCoordinatorReportsRecoveryWriteFailure() throws {
    let blockerURL = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
    try Data("file blocks recovery directory".utf8).write(to: blockerURL)

    let recoveryStore = DocumentRecoveryStore(
        rootURL: blockerURL.appendingPathComponent("recovery", isDirectory: true)
    )
    let coordinator = DocumentAutosaveCoordinator(recoveryStore: recoveryStore, delayNanoseconds: 1)
    var reportedFailure: String?
    coordinator.onFailure = { reportedFailure = $0.localizedDescription }

    coordinator.noteChange(
        document: DesignDocument(metadata: .init(name: "Unsaved")),
        documentID: UUID(),
        packageURL: nil
    )
    coordinator.flush()

    #expect(reportedFailure?.contains("自动恢复备份失败") == true)
}

@Test func recoveryJournalKeepsOnlyLatestSnapshot() throws {
    let recoveryRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let recoveryStore = DocumentRecoveryStore(rootURL: recoveryRoot)
    let documentID = UUID()

    for name in ["First", "Latest"] {
        let document = DesignDocument(
            metadata: .init(name: name),
            pages: [DesignPage(name: "Page 1")]
        )
        try recoveryStore.recordAutosave(
            documentID: documentID,
            packageURL: nil,
            archive: DocumentArchive(document: document)
        )
    }

    let journalURL = recoveryRoot
        .appendingPathComponent(documentID.uuidString, isDirectory: true)
        .appendingPathComponent("journal.jsonl")
    let journalData = try Data(contentsOf: journalURL)
    #expect(journalData.first == 123)
    #expect(journalData.last == 125)
    #expect(try recoveryStore.recoverDocument(documentID: documentID)?.metadata.name == "Latest")
}

@Test func recentDocumentsStoreKeepsMostRecentFirst() throws {
    let rootURL = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let store = RecentDocumentsStore(rootURL: rootURL, maxEntries: 5)

    let firstURL = URL(fileURLWithPath: "/tmp/first.vdesign")
    let secondURL = URL(fileURLWithPath: "/tmp/second.vdesign")

    store.recordOpen(packageURL: firstURL, displayName: "First")
    Thread.sleep(forTimeInterval: 0.01)
    store.recordOpen(packageURL: secondURL, displayName: "Second")

    let records = store.recentDocuments()
    #expect(records.count == 2)
    #expect(records[0].packageURL == secondURL.standardizedFileURL)
    #expect(records[0].displayName == "Second")
    #expect(records[1].packageURL == firstURL.standardizedFileURL)
}

@Test func recentDocumentsStoreDeduplicatesByPackageURL() throws {
    let rootURL = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let store = RecentDocumentsStore(rootURL: rootURL, maxEntries: 5)

    let packageURL = URL(fileURLWithPath: "/tmp/sample.vdesign")

    store.recordOpen(packageURL: packageURL, displayName: "Sample")
    Thread.sleep(forTimeInterval: 0.01)
    store.recordOpen(packageURL: packageURL, displayName: "Sample Updated")

    let records = store.recentDocuments()
    #expect(records.count == 1)
    #expect(records[0].packageURL == packageURL.standardizedFileURL)
    #expect(records[0].displayName == "Sample Updated")
}
