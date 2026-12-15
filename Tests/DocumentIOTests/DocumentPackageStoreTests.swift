import DocumentIO
import EditorCore
import Foundation
import Testing

@Test func documentPackageRoundTripWorks() throws {
    let pageID = NodeID()
    let document = DesignDocument(
        metadata: .init(name: "Sample"),
        pages: [
            DesignPage(
                id: pageID,
                name: "Page 1",
                rootLayers: [
                    DesignNode(
                        name: "Rectangle",
                        bounds: .init(origin: .init(x: 12, y: 24), size: .init(width: 120, height: 80)),
                        nodePayload: .rectangle(.init(cornerRadius: 8))
                    )
                ]
            )
        ]
    )

    let packageURL = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
        .appendingPathComponent("Sample.vdesign", isDirectory: true)

    let saved = try DocumentPackageStore.save(document: document, to: packageURL, documentID: UUID())
    let loaded = try DocumentPackageStore.load(from: packageURL)

    #expect(saved.manifest.format == DocumentStoragePaths.packageFormat)
    #expect(loaded.archive.document.metadata.name == "Sample")
    #expect(loaded.archive.document.pages.count == 1)
    #expect(loaded.archive.document.page(with: pageID)?.rootLayers.count == 1)
}

@Test func legacyDocumentWithoutEmbeddedFontsUsesEmptyResources() throws {
    let archive = DocumentArchive(document: DesignDocument(metadata: .init(name: "Legacy")))
    let object = try JSONSerialization.jsonObject(with: archive.encodedData()) as! [String: Any]
    var document = object["document"] as! [String: Any]
    document.removeValue(forKey: "embeddedFonts")
    var legacyObject = object
    legacyObject["document"] = document
    let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)

    let loaded = try DocumentArchive.decode(legacyData)
    #expect(loaded.document.embeddedFonts.isEmpty)
}

@Test func legacyPackageMigrates() throws {
    let pageID = NodeID()
    let document = DesignDocument(
        metadata: .init(name: "Legacy"),
        pages: [
            DesignPage(id: pageID, name: "Page 1")
        ]
    )

    let packageURL = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
        .appendingPathComponent("Legacy.vdesign", isDirectory: true)
    try FileManager.default.createDirectory(at: packageURL, withIntermediateDirectories: true)

    let manifest = DocumentPackageManifest(version: 1, minimumReaderVersion: 1, documentID: UUID())
    let manifestEncoder = JSONEncoder()
    manifestEncoder.dateEncodingStrategy = .iso8601
    let manifestData = try manifestEncoder.encode(manifest)
    let archiveData = try DocumentArchive(document: document).encodedData()
    try manifestData.write(to: packageURL.appendingPathComponent("manifest.json"), options: [.atomic])
    try archiveData.write(to: packageURL.appendingPathComponent("document.json"), options: [.atomic])

    let loaded = try DocumentPackageStore.load(from: packageURL)
    #expect(loaded.manifest.version == DocumentStoragePaths.currentPackageVersion)
    #expect(loaded.archive.document.metadata.name == "Legacy")
}

@Test func recoveryJournalReplaysLatestSnapshot() throws {
    let recoveryRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let store = DocumentRecoveryStore(rootURL: recoveryRoot)
    let documentID = UUID()

    try store.beginApplicationSession()
    try store.recordAutosave(
        documentID: documentID,
        packageURL: nil,
        archive: DocumentArchive(document: DesignDocument(metadata: .init(name: "First")))
    )
    try store.recordAutosave(
        documentID: documentID,
        packageURL: nil,
        archive: DocumentArchive(document: DesignDocument(metadata: .init(name: "Second")))
    )

    let recovered = try store.recoverAllDocuments()
    #expect(recovered.count == 1)
    #expect(recovered[0].document.metadata.name == "Second")
}
