import DocumentIO
import EditorCore
import Foundation
import Testing

@MainActor
@Test func recoverySessionsRemainDistinctForPackagesWithIdenticalDocumentIDs() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DocumentRecoveryStore(rootURL: root)
    let packageID = UUID(), firstID = UUID(), secondID = UUID()
    let first = DocumentAutosaveCoordinator(recoveryStore: store)
    let second = DocumentAutosaveCoordinator(recoveryStore: store)
    first.noteChange(document: .init(metadata: .init(name: "First window")), documentID: packageID,
                     packageURL: nil, recoveryID: firstID)
    second.noteChange(document: .init(metadata: .init(name: "Second window")), documentID: packageID,
                      packageURL: nil, recoveryID: secondID)
    #expect(first.flush() == .recoveryOnly)
    #expect(second.flush() == .recoveryOnly)
    #expect(Set(try store.recoveryRecords().map(\.documentID)) == [firstID, secondID])
    #expect(try store.recoverDocument(documentID: firstID)?.metadata.name == "First window")
    #expect(try store.recoverDocument(documentID: secondID)?.metadata.name == "Second window")
    try store.clearRecovery(documentID: firstID)
    #expect(try store.recoverDocument(documentID: secondID)?.metadata.name == "Second window")
}

@MainActor
@Test func recoveredCopyAutosavesWithoutOverwritingOriginalPackage() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let originalURL = root.appendingPathComponent("original.vdesign")
    let original = DesignDocument(metadata: .init(name: "On disk"))
    _ = try DocumentPackageStore.save(document: original, to: originalURL)
    let originalBytes = try Data(contentsOf: originalURL.appendingPathComponent("document.json"))
    let originalManifest = try Data(contentsOf: originalURL.appendingPathComponent("manifest.json"))
    let store = DocumentRecoveryStore(rootURL: root.appendingPathComponent("recovery"))
    let sessionID = UUID()
    try store.beginApplicationSession()
    try store.recordAutosave(documentID: sessionID, packageURL: originalURL,
                             archive: .init(document: .init(metadata: .init(name: "Before crash"))))
    // New store instance represents a new process. Recovery retains the source
    // snapshot but the editable copy deliberately has no package destination.
    let relaunched = DocumentRecoveryStore(rootURL: root.appendingPathComponent("recovery"))
    #expect(relaunched.hasUncleanShutdown)
    let snapshot = try relaunched.recoverDocument(documentID: sessionID)
    let recovered = try #require(snapshot)
    let copy = DocumentAutosaveCoordinator(recoveryStore: relaunched)
    let newPackageID = UUID()
    copy.noteChange(document: recovered, documentID: newPackageID, packageURL: nil, recoveryID: sessionID)
    #expect(copy.flush() == .recoveryOnly)
    #expect(try Data(contentsOf: originalURL.appendingPathComponent("document.json")) == originalBytes)
    #expect(try Data(contentsOf: originalURL.appendingPathComponent("manifest.json")) == originalManifest)
    #expect(try relaunched.recoverDocument(documentID: sessionID)?.metadata.name == "Before crash")
    let destination = root.appendingPathComponent("recovered.vdesign")
    copy.noteChange(document: recovered, documentID: newPackageID, packageURL: destination, recoveryID: sessionID)
    #expect(copy.flush() == .saved)
    #expect(try DocumentPackageStore.load(from: destination).manifest.documentID == newPackageID)
    #expect(try Data(contentsOf: originalURL.appendingPathComponent("document.json")) == originalBytes)
    #expect(try Data(contentsOf: originalURL.appendingPathComponent("manifest.json")) == originalManifest)
}
