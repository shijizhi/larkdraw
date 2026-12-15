import EditorCore
import UniformTypeIdentifiers

public enum DocumentIOModule {
    public static let name = "DocumentIO"
}

public struct DocumentPackageReference: Hashable, Sendable {
    public var fileName: String

    public init(fileName: String = "document.json") {
        self.fileName = fileName
    }
}

public enum DocumentPackageFileType {
    public static let fileExtension = "vdesign"

    public static var contentType: UTType {
        UTType(filenameExtension: fileExtension, conformingTo: .package) ?? .package
    }
}
