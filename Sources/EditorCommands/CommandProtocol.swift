import EditorCore

public protocol EditorCommand: Sendable {
    var name: String { get }
    func apply(to document: inout DesignDocument) throws -> (any EditorCommand)?
}

public enum CommandError: Error, Sendable {
    case pageNotFound(NodeID)
    case nodeNotFound(NodeID)
    case invalidPlacement
    case unsupportedPayloadChange
}
