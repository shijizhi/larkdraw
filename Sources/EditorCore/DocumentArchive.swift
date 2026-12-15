import Foundation

public struct DocumentArchive: Hashable, Codable, Sendable {
    public var document: DesignDocument

    public init(document: DesignDocument) {
        self.document = document
    }

    public func encodedData(prettyPrinted: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = prettyPrinted ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> DocumentArchive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DocumentArchive.self, from: data)
    }

    public var index: DocumentIndex {
        document.index()
    }
}
