import EditorCore
import UniformTypeIdentifiers

public enum ImportExportModule {
    public static let name = "ImportExport"
}

public enum ImportedDocumentFormat: String, Hashable, Sendable {
    case sketch
}

public enum ImportExportFileType {
    public static let sketch: UTType = UTType(filenameExtension: "sketch") ?? .data
}

public struct ImportedDocument: Hashable, Sendable {
    public var format: ImportedDocumentFormat
    public var sourceURL: URL
    public var document: DesignDocument
    public var missingFontNames: [String]
    public var unresolvedSymbolIDs: [String]

    public init(
        format: ImportedDocumentFormat,
        sourceURL: URL,
        document: DesignDocument,
        missingFontNames: [String] = [],
        unresolvedSymbolIDs: [String] = []
    ) {
        self.format = format
        self.sourceURL = sourceURL.standardizedFileURL
        self.document = document
        self.missingFontNames = missingFontNames.sorted()
        self.unresolvedSymbolIDs = unresolvedSymbolIDs.sorted()
    }
}

public struct ExportRequest: Hashable, Sendable {
    public var format: String

    public init(format: String = "png") {
        self.format = format
    }
}
