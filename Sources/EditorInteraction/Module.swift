import Foundation
import EditorCore

public enum EditorInteractionModule {
    public static let name = "EditorInteraction"
}

public struct CanvasEvent: Sendable {
    public var location: Point2D

    public init(location: Point2D = .init()) {
        self.location = location
    }
}

public struct KeyEvent: Sendable {
    public var characters: String

    public init(characters: String = "") {
        self.characters = characters
    }
}

public struct SelectionState: Hashable, Sendable {
    public var selectedNodeIDs: [NodeID]
    public var primaryNodeID: NodeID?
    public var editingNodeID: NodeID?
    public var selectedPathPointIDs: Set<UUID>

    public init(
        selectedNodeIDs: [NodeID] = [],
        primaryNodeID: NodeID? = nil,
        editingNodeID: NodeID? = nil,
        selectedPathPointIDs: Set<UUID> = []
    ) {
        self.selectedNodeIDs = selectedNodeIDs
        self.primaryNodeID = primaryNodeID
        self.editingNodeID = editingNodeID
        self.selectedPathPointIDs = selectedPathPointIDs
    }
}

public protocol EditorTool {
    mutating func mouseDown(_ event: CanvasEvent)
    mutating func mouseDragged(_ event: CanvasEvent)
    mutating func mouseUp(_ event: CanvasEvent)
    mutating func keyDown(_ event: KeyEvent)
    mutating func cancel()
}
