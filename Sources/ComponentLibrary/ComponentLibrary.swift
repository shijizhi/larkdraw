import EditorCore
import Foundation

public enum ComponentLibrarySourceFormat: String, Codable, Hashable, Sendable {
    case sketch
    case figma
    case larkdraw
}

public struct ComponentLibrarySource: Codable, Hashable, Sendable {
    public var format: ComponentLibrarySourceFormat
    public var location: URL?
    public var fileKey: String?
    public var libraryKey: String?
    public var version: String?
    public var checksum: String?

    public init(
        format: ComponentLibrarySourceFormat,
        location: URL? = nil,
        fileKey: String? = nil,
        libraryKey: String? = nil,
        version: String? = nil,
        checksum: String? = nil
    ) {
        self.format = format
        self.location = location?.standardizedFileURL
        self.fileKey = fileKey
        self.libraryKey = libraryKey
        self.version = version
        self.checksum = checksum
    }
}

public enum ComponentPropertyType: String, Codable, Hashable, Sendable {
    case boolean
    case text
    case instanceSwap
    case variant
    case slot
}

public struct ComponentPropertyDefinition: Codable, Hashable, Sendable {
    public var name: String
    public var type: ComponentPropertyType
    public var defaultValue: String?
    public var values: [String]
    /// Stable layer ID in the component definition. It is optional so older
    /// libraries remain lossless and can still expose metadata-only props.
    public var targetNodeID: NodeID?
    /// Explicit visibility targets for each variant value. A value may own
    /// multiple layers; an empty mapping means the property is metadata-only.
    public var valueTargetNodeIDs: [String: [NodeID]]
    /// Component source keys selectable by an instance-swap property. The key
    /// is the user-facing value and the value is resolved in the same library.
    public var valueComponentSourceKeys: [String: String]

    public init(
        name: String,
        type: ComponentPropertyType,
        defaultValue: String? = nil,
        values: [String] = [],
        targetNodeID: NodeID? = nil,
        valueTargetNodeIDs: [String: [NodeID]] = [:],
        valueComponentSourceKeys: [String: String] = [:]
    ) {
        self.name = name
        self.type = type
        self.defaultValue = defaultValue
        self.values = values
        self.targetNodeID = targetNodeID
        self.valueTargetNodeIDs = valueTargetNodeIDs
        self.valueComponentSourceKeys = valueComponentSourceKeys
    }
}

public struct ComponentDefinition: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var sourceKey: String
    public var name: String
    public var description: String?
    public var root: DesignNode
    public var properties: [ComponentPropertyDefinition]
    public var variantSetID: String?
    public var variantValues: [String: String]
    public var thumbnailPath: String?

    public init(
        id: String,
        sourceKey: String,
        name: String,
        description: String? = nil,
        root: DesignNode,
        properties: [ComponentPropertyDefinition] = [],
        variantSetID: String? = nil,
        variantValues: [String: String] = [:],
        thumbnailPath: String? = nil
    ) {
        self.id = id
        self.sourceKey = sourceKey
        self.name = name
        self.description = description
        self.root = root
        self.properties = properties
        self.variantSetID = variantSetID
        self.variantValues = variantValues
        self.thumbnailPath = thumbnailPath
    }
}

public struct ComponentDragPayload: Codable, Hashable, Sendable {
    public var libraryName: String
    public var component: ComponentDefinition

    public init(libraryName: String, component: ComponentDefinition) {
        self.libraryName = libraryName
        self.component = component
    }

    public func encodedString() throws -> String {
        String(data: try JSONEncoder().encode(self), encoding: .utf8) ?? ""
    }

    public static func decode(_ string: String) throws -> ComponentDragPayload {
        try JSONDecoder().decode(ComponentDragPayload.self, from: Data(string.utf8))
    }
}

public struct ComponentLibrary: Codable, Hashable, Sendable, Identifiable {
    public static let format = "com.larkdraw.component-library"
    public static let currentVersion = 1

    public var id: String
    public var name: String
    public var source: ComponentLibrarySource
    public var version: String?
    public var components: [ComponentDefinition]
    public var colorVariables: [ColorVariable]
    public var importedAt: Date

    public init(
        id: String,
        name: String,
        source: ComponentLibrarySource,
        version: String? = nil,
        components: [ComponentDefinition] = [],
        colorVariables: [ColorVariable] = [],
        importedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.source = source
        self.version = version
        self.components = components
        self.colorVariables = colorVariables
        self.importedAt = importedAt
    }
}

public struct ComponentLibraryManifest: Codable, Hashable, Sendable {
    public var format: String
    public var version: Int
    public var libraryID: String
    public var name: String
    public var source: ComponentLibrarySource
    public var componentIDs: [String]
    public var createdAt: Date
    public var modifiedAt: Date

    public init(library: ComponentLibrary, createdAt: Date = .now, modifiedAt: Date = .now) {
        format = ComponentLibrary.format
        version = ComponentLibrary.currentVersion
        libraryID = library.id
        name = library.name
        source = library.source
        componentIDs = library.components.map(\.id)
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}

public enum ComponentLibraryError: Error, LocalizedError, Sendable, Equatable {
    case missingManifest(URL)
    case missingComponent(String)
    case unsupportedFormat(String)
    case unsupportedVersion(Int)
    case invalidPackage(URL)

    public var errorDescription: String? {
        switch self {
        case .missingManifest(let url): return "Missing component library manifest: \(url.lastPathComponent)"
        case .missingComponent(let id): return "Missing component library component: \(id)"
        case .unsupportedFormat(let format): return "Unsupported component library format: \(format)"
        case .unsupportedVersion(let version): return "Unsupported component library version: \(version)"
        case .invalidPackage(let url): return "Invalid component library package: \(url.lastPathComponent)"
        }
    }
}

public enum ComponentLibraryStore {
    private static let manifestName = "manifest.json"
    private static let libraryName = "library.json"
    private static let componentsDirectory = "components"

    public static func save(_ library: ComponentLibrary, to packageURL: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: packageURL, withIntermediateDirectories: true)
        let componentsURL = packageURL.appendingPathComponent(componentsDirectory, isDirectory: true)
        try fm.createDirectory(at: componentsURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        let manifest = ComponentLibraryManifest(library: library)
        try encoder.encode(manifest).write(to: packageURL.appendingPathComponent(manifestName), options: [.atomic])
        try encoder.encode(library).write(to: packageURL.appendingPathComponent(libraryName), options: [.atomic])
        for component in library.components {
            let file = componentsURL.appendingPathComponent("\(safeFileName(component.id)).json")
            try encoder.encode(component).write(to: file, options: [.atomic])
        }
    }

    public static func load(from packageURL: URL) throws -> ComponentLibrary {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifestURL = packageURL.appendingPathComponent(manifestName)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw ComponentLibraryError.missingManifest(manifestURL)
        }
        let manifest = try decoder.decode(ComponentLibraryManifest.self, from: Data(contentsOf: manifestURL))
        guard manifest.format == ComponentLibrary.format else {
            throw ComponentLibraryError.unsupportedFormat(manifest.format)
        }
        guard manifest.version <= ComponentLibrary.currentVersion else {
            throw ComponentLibraryError.unsupportedVersion(manifest.version)
        }

        let libraryURL = packageURL.appendingPathComponent(libraryName)
        if FileManager.default.fileExists(atPath: libraryURL.path) {
            return try decoder.decode(ComponentLibrary.self, from: Data(contentsOf: libraryURL))
        }

        var components: [ComponentDefinition] = []
        let componentsURL = packageURL.appendingPathComponent(componentsDirectory, isDirectory: true)
        for id in manifest.componentIDs {
            let file = componentsURL.appendingPathComponent("\(safeFileName(id)).json")
            guard FileManager.default.fileExists(atPath: file.path) else {
                throw ComponentLibraryError.missingComponent(id)
            }
            components.append(try decoder.decode(ComponentDefinition.self, from: Data(contentsOf: file)))
        }
        return ComponentLibrary(
            id: manifest.libraryID,
            name: manifest.name,
            source: manifest.source,
            components: components,
            importedAt: manifest.modifiedAt
        )
    }

    private static func safeFileName(_ value: String) -> String {
        value.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
    }
}
