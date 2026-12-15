import DocumentIO
import EditorCore
import Foundation
import Testing

@MainActor
@Test func cancelledAutosaveCannotRecreateRecoveryAfterCloseCleanup() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DocumentRecoveryStore(rootURL: root.appendingPathComponent("recovery"))
    let coordinator = DocumentAutosaveCoordinator(recoveryStore: store)
    let id = UUID()
    let package = root.appendingPathComponent("saved.vdesign")
    coordinator.noteChange(document: .init(metadata: .init(name: "Saved")), documentID: id, packageURL: package)
    #expect(coordinator.flush() == .saved)
    coordinator.cancel()
    try store.clearRecovery(documentID: id)
    // App termination and window-close callbacks can both finalize a window.
    // The second flush must not replay the snapshot after scopes were released.
    #expect(coordinator.flush() == .noChanges)
    #expect(try store.recoveryRecords().isEmpty)
    #expect(try DocumentPackageStore.load(from: package).archive.document.metadata.name == "Saved")
}

@MainActor
@Test func autosaveFailureKeepsRecoverableContentAndReportsRepeatedFlushResult() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let blocker = root.appendingPathComponent("not-a-directory")
    try Data("blocks package writes".utf8).write(to: blocker)
    let store = DocumentRecoveryStore(rootURL: root.appendingPathComponent("recovery"))
    let coordinator = DocumentAutosaveCoordinator(recoveryStore: store)
    let id = UUID()
    coordinator.noteChange(document: .init(metadata: .init(name: "Only recoverable copy")), documentID: id,
                           packageURL: blocker.appendingPathComponent("document.vdesign"))
    #expect(coordinator.flush(reportFailure: false) == .recoveryOnly)
    #expect(coordinator.flush(reportFailure: false) == .recoveryOnly)
    #expect(try store.recoverDocument(documentID: id)?.metadata.name == "Only recoverable copy")
    #expect(try store.recoveryRecords().map(\.documentID) == [id])
}

@MainActor
@Test func autosaveDistinguishesSavedDocumentFromUnsavedRecoveryAndTotalFailure() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = DocumentRecoveryStore(rootURL: root.appendingPathComponent("recovery"))
    let coordinator = DocumentAutosaveCoordinator(recoveryStore: store)
    #expect(coordinator.flush() == .noChanges)
    let document = DesignDocument(metadata: .init(name: "Latest content"))
    let id = UUID()
    coordinator.noteChange(document: document, documentID: id, packageURL: nil)
    #expect(coordinator.flush() == .recoveryOnly)
    let package = root.appendingPathComponent("saved.vdesign")
    coordinator.noteChange(document: document, documentID: id, packageURL: package)
    #expect(coordinator.flush() == .saved)
    #expect(try DocumentPackageStore.load(from: package).archive.document.metadata.name == "Latest content")

    let blocker = root.appendingPathComponent("blocker")
    try Data().write(to: blocker)
    let failing = DocumentAutosaveCoordinator(recoveryStore: .init(rootURL: blocker.appendingPathComponent("recovery")))
    var reports = 0
    failing.onFailure = { _ in reports += 1 }
    failing.noteChange(document: document, documentID: id, packageURL: blocker.appendingPathComponent("saved.vdesign"))
    #expect(failing.flush(reportFailure: false) == .failed)
    #expect(reports == 0)
    #expect(failing.flush() == .failed)
    #expect(reports == 1)
    #expect(failing.flush() == .failed)
    #expect(reports == 1)
}
