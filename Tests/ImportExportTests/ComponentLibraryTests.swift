import ComponentLibrary
import EditorCore
import Foundation
import Testing

@Test func componentLibraryRoundTripsComponentDefinitions() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("larkdraw-library-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let node = DesignNode(
        name: "Button/Primary",
        nodePayload: .group(.init(isSymbolMaster: true, symbolMasterID: "button-primary"))
    )
    let library = ComponentLibrary(
        id: "test-library",
        name: "Test Library",
        source: .init(format: .larkdraw),
        components: [
            ComponentDefinition(
                id: "larkdraw:button-primary",
                sourceKey: "button-primary",
                name: "Button/Primary",
                root: node,
                properties: [
                    .init(name: "Disabled", type: .boolean, defaultValue: "false")
                ]
            )
        ]
    )

    try ComponentLibraryStore.save(library, to: root)
    let loaded = try ComponentLibraryStore.load(from: root)
    #expect(loaded.id == library.id)
    #expect(loaded.name == library.name)
    #expect(loaded.source == library.source)
    #expect(loaded.components == library.components)
    #expect(loaded.components.first?.properties.first?.type == .boolean)
}

@Test func componentLibraryDiffUsesStableSourceKeys() {
    let source = ComponentLibrarySource(format: .larkdraw)
    func component(_ key: String, name: String) -> ComponentDefinition {
        ComponentDefinition(
            id: "larkdraw:\(key)",
            sourceKey: key,
            name: name,
            root: DesignNode(name: name)
        )
    }
    let old = ComponentLibrary(
        id: "library",
        name: "Library",
        source: source,
        components: [component("a", name: "A"), component("b", name: "B")]
    )
    let new = ComponentLibrary(
        id: "library",
        name: "Library",
        source: source,
        components: [component("b", name: "B changed"), component("c", name: "C")]
    )
    let diff = ComponentLibraryDiff.compare(old, new)
    #expect(diff.added == ["c"])
    #expect(diff.removed == ["a"])
    #expect(diff.changed == ["b"])
}

@Test func installedNativeLibrarySurvivesRemovalOfExternalSource() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("external/library")
    let catalogURL = root.appendingPathComponent("container/catalog.json")
    let library = ComponentLibrary(id: "../../external", name: "Independent copy", source: .init(format: .larkdraw),
        components: [.init(id: "button", sourceKey: "button", name: "Button", root: DesignNode(name: "Original"))])
    try ComponentLibraryStore.save(library, to: source)
    let preview = Data([1, 2, 3, 4])
    let sourceLibrary = try ComponentLibraryStore.load(from: source)
    let installed = try ComponentLibraryCatalogStore.install(sourceLibrary, thumbnailData: preview, catalogURL: catalogURL)
    let record = try #require(installed.records.first)
    #expect(record.packageURL.deletingLastPathComponent() == catalogURL.deletingLastPathComponent().appendingPathComponent("packages", isDirectory: true))
    #expect(record.packageURL != source)
    try FileManager.default.removeItem(at: source)
    #expect(try ComponentLibraryStore.load(from: record.packageURL) == sourceLibrary)
    #expect(try Data(contentsOf: URL(fileURLWithPath: #require(record.thumbnailPath))) == preview)
    #expect(ComponentLibraryResolver.definition(libraryName: library.name, sourceKey: "button", catalogURL: catalogURL)?.root.name == "Original")
}

@Test func failedLibraryInstallPreservesCatalogAndPreviousPackage() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let catalogURL = root.appendingPathComponent("catalog.json")
    var library = ComponentLibrary(id: "library", name: "Library", source: .init(format: .larkdraw))
    let catalog = try ComponentLibraryCatalogStore.install(library, catalogURL: catalogURL)
    let record = try #require(catalog.records.first)
    let catalogBytes = try Data(contentsOf: catalogURL)
    let oldBytes = try Data(contentsOf: record.packageURL.appendingPathComponent("library.json"))
    library.components = [.init(id: "bad", sourceKey: "bad", name: "Bad", root: DesignNode(bounds: .init(size: .init(width: .infinity, height: 10))))]
    #expect(throws: (any Error).self) {
        try ComponentLibraryCatalogStore.install(library, catalogURL: catalogURL)
    }
    #expect(try Data(contentsOf: catalogURL) == catalogBytes)
    #expect(try Data(contentsOf: record.packageURL.appendingPathComponent("library.json")) == oldBytes)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("packages").path).count == 1)
}

@Test func libraryReimportPublishesNewCopyAndRetainsDisabledPreference() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let catalogURL = root.appendingPathComponent("catalog.json")
    var library = ComponentLibrary(id: "same", name: "First", source: .init(format: .larkdraw))
    var catalog = try ComponentLibraryCatalogStore.install(library, catalogURL: catalogURL)
    let originalURL = try #require(catalog.records.first?.packageURL)
    catalog.records[0].enabled = false
    try ComponentLibraryCatalogStore.save(catalog, to: catalogURL)
    library.name = "Updated"
    let updated = try ComponentLibraryCatalogStore.install(library, catalogURL: catalogURL)
    #expect(updated.records.count == 1)
    #expect(updated.records.first?.enabled == false)
    #expect(updated.records.first?.name == "Updated")
    #expect(updated.records.first?.packageURL != originalURL)
    #expect(try ComponentLibraryStore.load(from: originalURL).name == "First")
}

@Test func corruptLibraryCatalogIsNotOverwrittenByImport() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let catalogURL = root.appendingPathComponent("catalog.json")
    let original = Data("broken catalog".utf8)
    try original.write(to: catalogURL)
    #expect(throws: (any Error).self) {
        try ComponentLibraryCatalogStore.install(.init(id: "new", name: "New", source: .init(format: .larkdraw)), catalogURL: catalogURL)
    }
    #expect(try Data(contentsOf: catalogURL) == original)
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("packages").path))
}
