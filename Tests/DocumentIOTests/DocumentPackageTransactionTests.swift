import DocumentIO
import EditorCore
import Foundation
import Testing

private func transactionRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

@Test func failedDocumentEncodingLeavesBothPackageRecordsUnchanged() throws {
    let root = try transactionRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("Saved.vdesign")
    _ = try DocumentPackageStore.save(document: .init(metadata: .init(name: "Original")), to: url)
    let before = try ["manifest.json", "document.json"].map { try Data(contentsOf: url.appendingPathComponent($0)) }
    let invalid = DesignDocument(metadata: .init(name: "Invalid"), pages: [.init(rootLayers: [
        DesignNode(bounds: .init(size: .init(width: .infinity, height: 20)))
    ])])
    #expect(throws: (any Error).self) { try DocumentPackageStore.save(document: invalid, to: url) }
    let after = try ["manifest.json", "document.json"].map { try Data(contentsOf: url.appendingPathComponent($0)) }
    #expect(after == before)
    let newURL = root.appendingPathComponent("New.vdesign")
    #expect(throws: (any Error).self) { try DocumentPackageStore.save(document: invalid, to: newURL) }
    #expect(!FileManager.default.fileExists(atPath: newURL.path))
}

@Test func failedPackagePreparationDoesNotPublishNewManifestOrContent() throws {
    let root = try transactionRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("Saved.vdesign")
    _ = try DocumentPackageStore.save(document: .init(metadata: .init(name: "Original")), to: url)
    try FileManager.default.removeItem(at: url.appendingPathComponent("recovery"))
    try Data("blocks recovery directory".utf8).write(to: url.appendingPathComponent("recovery"))
    let before = try ["manifest.json", "document.json", "recovery"].map { try Data(contentsOf: url.appendingPathComponent($0)) }
    #expect(throws: (any Error).self) {
        try DocumentPackageStore.save(document: .init(metadata: .init(name: "Must not publish")), to: url)
    }
    let after = try ["manifest.json", "document.json", "recovery"].map { try Data(contentsOf: url.appendingPathComponent($0)) }
    #expect(before == after)
    #expect(try DocumentPackageStore.load(from: url).archive.document.metadata.name == "Original")
}

@Test func packageReplacementPreservesAuxiliaryEntriesAndIdentity() throws {
    let root = try transactionRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("Saved.vdesign")
    let id = UUID()
    _ = try DocumentPackageStore.save(document: .init(metadata: .init(name: "Original")), to: url, documentID: id)
    let auxiliary = url.appendingPathComponent("extensions/vendor")
    try FileManager.default.createDirectory(at: auxiliary, withIntermediateDirectories: true)
    try Data([1, 2, 3]).write(to: auxiliary.appendingPathComponent("unknown.bin"))
    _ = try DocumentPackageStore.save(document: .init(metadata: .init(name: "Updated")), to: url, documentID: id)
    let loaded = try DocumentPackageStore.load(from: url)
    #expect(loaded.manifest.documentID == id)
    #expect(loaded.archive.document.metadata.name == "Updated")
    #expect(try Data(contentsOf: auxiliary.appendingPathComponent("unknown.bin")) == Data([1, 2, 3]))
}

@Test func savingPackageDoesNotWriteThroughReservedEntrySymlinks() throws {
    let root = try transactionRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("Saved.vdesign")
    _ = try DocumentPackageStore.save(document: .init(), to: url)
    let external = root.appendingPathComponent("external.json")
    let sentinel = Data("external content".utf8)
    try sentinel.write(to: external)
    let entry = url.appendingPathComponent("document.json")
    try FileManager.default.removeItem(at: entry)
    try FileManager.default.createSymbolicLink(at: entry, withDestinationURL: external)
    _ = try DocumentPackageStore.save(document: .init(metadata: .init(name: "New")), to: url)
    #expect(try Data(contentsOf: external) == sentinel)
    #expect(try entry.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false)
    #expect(try DocumentPackageStore.load(from: url).archive.document.metadata.name == "New")
}

@Test func savingOverPlainFileOrPackageSymlinkIsRejected() throws {
    let root = try transactionRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("plain-file")
    try Data([4, 5]).write(to: file)
    #expect(throws: (any Error).self) { try DocumentPackageStore.save(document: .init(), to: file) }
    #expect(try Data(contentsOf: file) == Data([4, 5]))
    let original = root.appendingPathComponent("Original.vdesign")
    _ = try DocumentPackageStore.save(document: .init(metadata: .init(name: "Original")), to: original)
    let link = root.appendingPathComponent("Link.vdesign")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
    #expect(throws: (any Error).self) { try DocumentPackageStore.save(document: .init(), to: link) }
    #expect(try DocumentPackageStore.load(from: original).archive.document.metadata.name == "Original")
}

@Test func packageReaderRejectsUnsupportedManifestBeforeDecodingContent() throws {
    let root = try transactionRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    try Data("invalid archive".utf8).write(to: root.appendingPathComponent("document.json"))
    for version in [0, 3] {
        let manifest = DocumentPackageManifest(minimumReaderVersion: version)
        try encoder.encode(manifest).write(to: root.appendingPathComponent("manifest.json"))
        #expect(throws: DocumentPackageError.unsupportedVersion(version)) { try DocumentPackageStore.load(from: root) }
    }
}

@Test func coordinatedReadersObserveCompletePackageGenerations() async throws {
    let root = try transactionRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("Shared.vdesign")
    func writeGeneration() throws {
        let id = UUID()
        _ = try DocumentPackageStore.save(document: .init(metadata: .init(name: id.uuidString)), to: url, documentID: id)
    }
    try writeGeneration()
    try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask { for _ in 0..<20 { try writeGeneration() } }
        for _ in 0..<3 {
            group.addTask {
                for _ in 0..<30 {
                    let package = try DocumentPackageStore.load(from: url)
                    #expect(package.archive.document.metadata.name == package.manifest.documentID.uuidString)
                }
            }
        }
        try await group.waitForAll()
    }
}
