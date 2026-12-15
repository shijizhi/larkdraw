import Foundation

public struct ComponentLibraryCatalogRecord: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var packageURL: URL
    public var source: ComponentLibrarySource
    public var version: String?
    public var componentCount: Int
    public var enabled: Bool
    public var modifiedAt: Date
    public var thumbnailPath: String?

    public init(
        library: ComponentLibrary,
        packageURL: URL,
        enabled: Bool = true,
        modifiedAt: Date = .now,
        thumbnailPath: String? = nil
    ) {
        id = library.id
        name = library.name
        self.packageURL = packageURL.standardizedFileURL
        source = library.source
        version = library.version
        componentCount = library.components.count
        self.enabled = enabled
        self.modifiedAt = modifiedAt
        self.thumbnailPath = thumbnailPath
    }
}

public struct ComponentLibraryCatalog: Codable, Hashable, Sendable {
    public var records: [ComponentLibraryCatalogRecord]

    public init(records: [ComponentLibraryCatalogRecord] = []) {
        self.records = records
    }

    public mutating func upsert(_ record: ComponentLibraryCatalogRecord) {
        if let index = records.firstIndex(where: { $0.id == record.id }) {
            let enabled = records[index].enabled
            records[index] = record
            records[index].enabled = enabled
        } else {
            records.append(record)
        }
        records.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    @discardableResult
    public mutating func remove(id: String) -> ComponentLibraryCatalogRecord? {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return nil }
        return records.remove(at: index)
    }
}

public struct ComponentLibraryDiff: Hashable, Sendable {
    public var added: [String]
    public var removed: [String]
    public var changed: [String]

    public init(added: [String] = [], removed: [String] = [], changed: [String] = []) {
        self.added = added.sorted()
        self.removed = removed.sorted()
        self.changed = changed.sorted()
    }

    public var hasChanges: Bool {
        !added.isEmpty || !removed.isEmpty || !changed.isEmpty
    }

    public static func compare(_ old: ComponentLibrary, _ new: ComponentLibrary) -> ComponentLibraryDiff {
        let oldByKey = Dictionary(uniqueKeysWithValues: old.components.map { ($0.sourceKey, $0) })
        let newByKey = Dictionary(uniqueKeysWithValues: new.components.map { ($0.sourceKey, $0) })
        let oldKeys = Set(oldByKey.keys)
        let newKeys = Set(newByKey.keys)
        let changed = oldKeys.intersection(newKeys).filter { oldByKey[$0] != newByKey[$0] }
        return ComponentLibraryDiff(
            added: Array(newKeys.subtracting(oldKeys)),
            removed: Array(oldKeys.subtracting(newKeys)),
            changed: Array(changed)
        )
    }
}

public enum ComponentLibraryCatalogStore {
    /// Install an independent copy while the caller still owns source access.
    /// A fresh package is completed before publishing the catalog atomically.
    @discardableResult
    public static func install(
        _ library: ComponentLibrary,
        thumbnailData: Data? = nil,
        catalogURL: URL
    ) throws -> ComponentLibraryCatalog {
        var catalog = try load(from: catalogURL)
        let packageURL = catalogURL.deletingLastPathComponent()
            .appendingPathComponent("packages", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try ComponentLibraryStore.save(library, to: packageURL)
            var thumbnailPath: String?
            if let thumbnailData {
                let thumbnailURL = packageURL.appendingPathComponent("thumbnail.png")
                try thumbnailData.write(to: thumbnailURL, options: .atomic)
                thumbnailPath = thumbnailURL.path
            }
            catalog.upsert(.init(library: library, packageURL: packageURL, thumbnailPath: thumbnailPath))
            try save(catalog, to: catalogURL)
            return catalog
        } catch {
            // Never remove or alter the previously registered package on failure.
            try? FileManager.default.removeItem(at: packageURL)
            throw error
        }
    }

    public static func defaultURL() throws -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let directory = base.appendingPathComponent("larkdraw", isDirectory: true)
            .appendingPathComponent("component-libraries", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("catalog.json")
    }

    public static func load(from url: URL) throws -> ComponentLibraryCatalog {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return ComponentLibraryCatalog()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ComponentLibraryCatalog.self, from: Data(contentsOf: url))
    }

    public static func save(_ catalog: ComponentLibraryCatalog, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(catalog).write(to: url, options: [.atomic])
    }
}

/// Resolves an instance reference through the user's enabled local libraries.
/// The lookup deliberately uses the serialized library name and source key;
/// it never guesses a component from its display name or geometry.
public enum ComponentLibraryResolver {
    public static func definition(
        libraryName: String,
        sourceKey: String,
        catalogURL: URL? = nil
    ) -> ComponentDefinition? {
        guard let url = try? (catalogURL ?? ComponentLibraryCatalogStore.defaultURL()),
              let catalog = try? ComponentLibraryCatalogStore.load(from: url),
              let record = catalog.records.first(where: { $0.name == libraryName && $0.enabled }),
              let library = try? ComponentLibraryStore.load(from: record.packageURL)
        else { return nil }
        return library.components.first(where: { $0.sourceKey == sourceKey })
    }
}
