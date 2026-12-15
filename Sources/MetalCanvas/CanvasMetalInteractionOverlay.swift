import EditorCore
import EditorInteraction
import Foundation

public struct CanvasRadialGradientEditor: Hashable, Sendable {
    public var nodeID: NodeID
    public var fillIndex: Int
    public var center: Point2D
    public var axisEnd: Point2D
    public var ratioPoint: Point2D
    public var radius: Double

    public init(nodeID: NodeID, fillIndex: Int, center: Point2D, axisEnd: Point2D, ratioPoint: Point2D, radius: Double) {
        self.nodeID = nodeID
        self.fillIndex = fillIndex
        self.center = center
        self.axisEnd = axisEnd
        self.ratioPoint = ratioPoint
        self.radius = radius
    }
}

public struct CanvasRadialGradientOverride: Hashable, Sendable {
    public var nodeID: NodeID
    public var fillIndex: Int
    public var gradient: GradientFill

    public init(nodeID: NodeID, fillIndex: Int, gradient: GradientFill) {
        self.nodeID = nodeID
        self.fillIndex = fillIndex
        self.gradient = gradient
    }
}

public struct CanvasMetalInteractionOverlay: Hashable, Sendable {
    public var selectedNodeIDs: Set<NodeID>
    public var primaryNodeID: NodeID?
    public var hoveredNodeID: NodeID?
    public var editingNodeID: NodeID?
    public var editingPath: PathData?
    public var selectedPathPointIDs: Set<UUID>
    public var pendingBoundsByNodeID: [NodeID: Rect2D]
    public var pendingPathByNodeID: [NodeID: PathData]
    public var activeAlignmentGuides: [AlignmentGuide]
    public var stackDropGuide: StackDropGuide?
    public var marqueeRect: Rect2D?
    public var isInteractionActive: Bool
    public var radialGradientEditor: CanvasRadialGradientEditor?
    public var radialGradientOverride: CanvasRadialGradientOverride?

    public init(
        selectedNodeIDs: Set<NodeID> = [],
        primaryNodeID: NodeID? = nil,
        hoveredNodeID: NodeID? = nil,
        editingNodeID: NodeID? = nil,
        editingPath: PathData? = nil,
        selectedPathPointIDs: Set<UUID> = [],
        pendingBoundsByNodeID: [NodeID: Rect2D] = [:],
        pendingPathByNodeID: [NodeID: PathData] = [:],
        activeAlignmentGuides: [AlignmentGuide] = [],
        stackDropGuide: StackDropGuide? = nil,
        marqueeRect: Rect2D? = nil,
        isInteractionActive: Bool = false,
        radialGradientEditor: CanvasRadialGradientEditor? = nil
        ,radialGradientOverride: CanvasRadialGradientOverride? = nil
    ) {
        self.selectedNodeIDs = selectedNodeIDs
        self.primaryNodeID = primaryNodeID
        self.hoveredNodeID = hoveredNodeID
        self.editingNodeID = editingNodeID
        self.editingPath = editingPath
        self.selectedPathPointIDs = selectedPathPointIDs
        self.pendingBoundsByNodeID = pendingBoundsByNodeID
        self.pendingPathByNodeID = pendingPathByNodeID
        self.activeAlignmentGuides = activeAlignmentGuides
        self.stackDropGuide = stackDropGuide
        self.marqueeRect = marqueeRect
        self.isInteractionActive = isInteractionActive
        self.radialGradientEditor = radialGradientEditor
        self.radialGradientOverride = radialGradientOverride
    }

    public static let empty = CanvasMetalInteractionOverlay()

    /// A geometry preview means the scene content itself must be rendered
    /// through `previewNode`. The cached ICB contains the pre-drag geometry
    /// and cannot represent a pending node translation.
    public var hasGeometryPreview: Bool {
        !pendingBoundsByNodeID.isEmpty || !pendingPathByNodeID.isEmpty
    }
}
