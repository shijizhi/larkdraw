import EditorCore
import EditorCommands
import ComponentLibrary
import Combine
import Foundation

public enum CanvasTool: Hashable, Sendable {
    case select
    case rectangle
    case line
    case arrow
    case ellipse
    case triangle
    case polygon
    case star
    case artboard
    case section
    case slice
    case pen
    case pencil
    case text
}

public enum CanvasMoveToolMode: Hashable, Sendable {
    case move
    case hand
    case scale
}

public enum CanvasFrameToolMode: Hashable, Sendable {
    case artboard
    case section
    case slice
}

public enum CanvasShapeToolMode: Hashable, Sendable {
    case rectangle
    case line
    case arrow
    case ellipse
    case triangle
    case polygon
    case star
}

public extension CanvasShapeToolMode {
    var canvasTool: CanvasTool {
        switch self {
        case .rectangle:
            return .rectangle
        case .line:
            return .line
        case .arrow:
            return .arrow
        case .ellipse:
            return .ellipse
        case .triangle:
            return .triangle
        case .polygon:
            return .polygon
        case .star:
            return .star
        }
    }
}

public extension CanvasTool {
    var shapeToolMode: CanvasShapeToolMode? {
        switch self {
        case .rectangle:
            return .rectangle
        case .line:
            return .line
        case .arrow:
            return .arrow
        case .ellipse:
            return .ellipse
        case .triangle:
            return .triangle
        case .polygon:
            return .polygon
        case .star:
            return .star
        default:
            return nil
        }
    }

    var isShapeTool: Bool {
        shapeToolMode != nil
    }
}

public func makeShapePathData(for tool: CanvasTool, startPoint: Point2D, currentPoint: Point2D) -> PathData? {
    switch tool {
    case .line:
        return PathData(points: [
            PathPoint(position: startPoint),
            PathPoint(position: currentPoint)
        ], isClosed: false, intent: .line)
    case .arrow:
        return arrowPathData(from: startPoint, to: currentPoint)
    case .polygon:
        // 默认使用 6 边，避免 polygon 工具退化成三角形。
        return polygonPathData(in: Rect2D.from(points: startPoint, end: currentPoint), sides: 6)
    case .triangle:
        return polygonPathData(in: Rect2D.from(points: startPoint, end: currentPoint), sides: 3)
    case .star:
        return starPathData(in: Rect2D.from(points: startPoint, end: currentPoint), points: 5, ratio: 0.5)
    default:
        return nil
    }
}

public func shapeToolDisplayName(for tool: CanvasTool) -> String {
    switch tool {
    case .rectangle:
        return "Rectangle"
    case .line:
        return "Line"
    case .arrow:
        return "Arrow"
    case .ellipse:
        return "Ellipse"
    case .triangle:
        return "Triangle"
    case .polygon:
        return "Polygon"
    case .star:
        return "Star"
    default:
        return "Shape"
    }
}

private func arrowPathData(from startPoint: Point2D, to currentPoint: Point2D) -> PathData {
    return PathData(points: [
        PathPoint(position: startPoint),
        PathPoint(position: currentPoint)
    ], isClosed: false, intent: .arrow)
}

private func polygonPathData(in rect: Rect2D, sides: Int) -> PathData {
    let bounds = rect.normalized
    guard bounds.size.width > 0, bounds.size.height > 0 else {
        return PathData(points: [], isClosed: true, intent: .polygon, polygonSides: max(sides, 3))
    }

    let count = max(sides, 3)
    let center = bounds.center
    let rx = bounds.size.width * 0.5
    let ry = bounds.size.height * 0.5
    let points = (0..<count).map { index -> PathPoint in
        let angle = (-Double.pi / 2) + (Double(index) / Double(count)) * Double.pi * 2
        return PathPoint(
            position: Point2D(
                x: center.x + cos(angle) * rx,
                y: center.y + sin(angle) * ry
            )
        )
    }
    return PathData(points: points, isClosed: true, intent: .polygon, polygonSides: count)
}

private func starPathData(in rect: Rect2D, points: Int, ratio: Double) -> PathData {
    let bounds = rect.normalized
    guard bounds.size.width > 0, bounds.size.height > 0 else {
        return PathData(points: [], isClosed: true, intent: .star)
    }

    let pointCount = max(points, 3)
    let center = bounds.center
    let outerRx = bounds.size.width * 0.5
    let outerRy = bounds.size.height * 0.5
    let innerRatio = min(max(ratio, 0.05), 0.95)
    let innerRx = outerRx * innerRatio
    let innerRy = outerRy * innerRatio
    let totalVertices = pointCount * 2
    let vertices = (0..<totalVertices).map { index -> PathPoint in
        let angle = (-Double.pi / 2) + (Double(index) / Double(totalVertices)) * Double.pi * 2
        let useOuter = index.isMultiple(of: 2)
        let rx = useOuter ? outerRx : innerRx
        let ry = useOuter ? outerRy : innerRy
        return PathPoint(
            position: Point2D(
                x: center.x + cos(angle) * rx,
                y: center.y + sin(angle) * ry
            )
        )
    }
    return PathData(points: vertices, isClosed: true, intent: .star)
}

public struct ArtboardPreset: Hashable, Sendable {
    public var section: String
    public var name: String
    public var size: Size2D

    public init(section: String, name: String, size: Size2D) {
        self.section = section
        self.name = name
        self.size = size
    }

    public var sizeLabel: String {
        "\(Int(size.width))×\(Int(size.height))"
    }
}

public enum LayoutAlignment: Hashable, Sendable {
    case left
    case horizontalCenter
    case right
    case top
    case verticalCenter
    case bottom
}

public struct CanvasPenDraft: Hashable, Sendable {
    public var points: [PathPoint]
    public var previewPoint: Point2D?

    public init(points: [PathPoint] = [], previewPoint: Point2D? = nil) {
        self.points = points
        self.previewPoint = previewPoint
    }

    public var isEmpty: Bool {
        points.isEmpty
    }
}

public struct CanvasPencilDraft: Hashable, Sendable {
    public var points: [Point2D]

    public init(points: [Point2D] = []) {
        self.points = points
    }

    public var isEmpty: Bool {
        points.isEmpty
    }
}

public struct CanvasInputModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let shift = CanvasInputModifiers(rawValue: 1 << 0)
    public static let command = CanvasInputModifiers(rawValue: 1 << 1)
    public static let option = CanvasInputModifiers(rawValue: 1 << 2)
}

public struct CanvasHitTestResult: Hashable, Sendable {
    public var nodeID: NodeID
    public var bounds: Rect2D
    public var isExactHit: Bool

    public init(nodeID: NodeID, bounds: Rect2D, isExactHit: Bool) {
        self.nodeID = nodeID
        self.bounds = bounds
        self.isExactHit = isExactHit
    }
}

public struct CanvasDraftShape: Hashable, Sendable {
    public var kind: CanvasTool
    public var startPoint: Point2D
    public var currentPoint: Point2D

    public init(kind: CanvasTool, startPoint: Point2D, currentPoint: Point2D) {
        self.kind = kind
        self.startPoint = startPoint
        self.currentPoint = currentPoint
    }

    public var bounds: Rect2D {
        Rect2D.from(points: startPoint, end: currentPoint)
    }
}

@MainActor
public final class CanvasEditorSession: ObservableObject {
    public private(set) var dispatcher: CommandDispatcher
    @Published public var selection = SelectionState()
    /// A monotonic selection token for views whose content is built from
    /// type-erased inspector sections. It makes a tree click an explicit
    /// inspector-content invalidation, not merely a highlight update.
    @Published public private(set) var selectionRevision: UInt = 0
    @Published public var tool: CanvasTool = .select
    @Published public var moveToolMode: CanvasMoveToolMode = .move
    @Published public var frameToolMode: CanvasFrameToolMode = .artboard
    @Published public var shapeToolMode: CanvasShapeToolMode = .rectangle
    @Published public var selectedArtboardPreset: ArtboardPreset?
    @Published public var draftShape: CanvasDraftShape?
    @Published public var penDraft: CanvasPenDraft?
    @Published public var pencilDraft: CanvasPencilDraft?
    public var dragAnchor: Point2D?
    public var dragStartBoundsByNodeID: [NodeID: Rect2D] = [:]
    public var pendingBoundsByNodeID: [NodeID: Rect2D] = [:]
    public var dragStartPathByNodeID: [NodeID: PathData] = [:]
    public var pendingPathByNodeID: [NodeID: PathData] = [:]
    public var activeAlignmentGuides: [AlignmentGuide] = []
    public var stackDropGuide: StackDropGuide?
    public var activeAlignmentLockBounds: Rect2D?
    public var marqueeRect: Rect2D?
    public var isInteractionActive = false
    private var marqueeStartPoint: Point2D?
    private var marqueeBaseSelection: Set<NodeID> = []
    private var marqueeAdditive = false
    private var marqueeCommandSelection = false
    private var marqueeOptionSelection = false
    public var alignmentSnapThreshold: Double = AlignmentGuideEngine.defaultSnapThreshold
    public var exportSelectedNodeHandler: ((ExportSetting) -> Void)?
    /// Optional host-provided recovery for archives that predate symbol
    /// master metadata. The host may reimport the retained Sketch source.
    public var symbolMasterReloadHandler: ((String, String?) -> Bool)?
    public var isResizingSelection: Bool = false
    private var resizeHandle: LayoutResizeHandle?
    @Published public var editingTextNodeID: NodeID?
    @Published public var radialGradientEditingNodeID: NodeID?
    @Published public private(set) var selectedPageID: NodeID {
        didSet {
            if oldValue != selectedPageID {
                invalidateHitTestCache()
            }
        }
    }
    private var hitTestCache: [HitCandidate]?
    private var hitTestCachePageID: NodeID?
    private var documentChangeSubscription: AnyCancellable?

    public init(dispatcher: CommandDispatcher, selectedPageID: NodeID) {
        self.dispatcher = dispatcher
        self.selectedPageID = selectedPageID
        documentChangeSubscription = dispatcher.documentDidChange.sink { [weak self] in
            self?.invalidateHitTestCache()
        }
    }

    public var document: DesignDocument {
        dispatcher.document
    }

    public func replaceDocument(_ document: DesignDocument, selectedPageID: NodeID? = nil) {
        dispatcher.replaceDocument(document)
        if let selectedPageID, document.page(with: selectedPageID) != nil {
            self.selectedPageID = selectedPageID
        } else {
            self.selectedPageID = document.pages.first?.id ?? self.selectedPageID
        }
        selection = SelectionState()
        tool = .select
        moveToolMode = .move
        frameToolMode = .artboard
        shapeToolMode = .rectangle
        selectedArtboardPreset = nil
        draftShape = nil
        penDraft = nil
        pencilDraft = nil
        radialGradientEditingNodeID = nil
        dragAnchor = nil
        dragStartBoundsByNodeID = [:]
        pendingBoundsByNodeID = [:]
        dragStartPathByNodeID = [:]
        pendingPathByNodeID = [:]
        activeAlignmentGuides = []
        activeAlignmentLockBounds = nil
        marqueeRect = nil
        isInteractionActive = false
        marqueeStartPoint = nil
        marqueeBaseSelection = []
        marqueeAdditive = false
        isResizingSelection = false
        resizeHandle = nil
        editingTextNodeID = nil
        dispatcher.documentDidChange.send()
        objectWillChange.send()
    }

    public func setTool(_ tool: CanvasTool) {
        self.tool = tool
        if let shapeToolMode = tool.shapeToolMode {
            self.shapeToolMode = shapeToolMode
        }
        resetTransientInteractionState()
    }

    private func resetTransientInteractionState() {
        draftShape = nil
        penDraft = nil
        pencilDraft = nil
        editingTextNodeID = nil
        selection.editingNodeID = nil
        selection.selectedPathPointIDs = []
        dragAnchor = nil
        dragStartBoundsByNodeID = [:]
        pendingBoundsByNodeID = [:]
        dragStartPathByNodeID = [:]
        pendingPathByNodeID = [:]
        activeAlignmentGuides = []
        activeAlignmentLockBounds = nil
        marqueeRect = nil
        isInteractionActive = false
        marqueeStartPoint = nil
        marqueeBaseSelection = []
        marqueeAdditive = false
        isResizingSelection = false
        resizeHandle = nil
    }

    public func setSelectedArtboardPreset(_ preset: ArtboardPreset?) {
        selectedArtboardPreset = preset
        objectWillChange.send()
    }

    public func setMoveToolMode(_ mode: CanvasMoveToolMode) {
        moveToolMode = mode
        setTool(.select)
        objectWillChange.send()
    }

    public func setFrameToolMode(_ mode: CanvasFrameToolMode) {
        frameToolMode = mode
        objectWillChange.send()
    }

    public func setSelection(_ nodeIDs: [NodeID], primaryNodeID: NodeID? = nil) {
        var nextSelection = selection
        nextSelection.selectedNodeIDs = nodeIDs
        nextSelection.primaryNodeID = primaryNodeID ?? nodeIDs.last
        nextSelection.editingNodeID = nil
        nextSelection.selectedPathPointIDs = []
        selection = nextSelection
        selectionRevision &+= 1

        if draftShape != nil {
            draftShape = nil
        }
        if penDraft != nil {
            penDraft = nil
        }
        if pencilDraft != nil {
            pencilDraft = nil
        }
        if editingTextNodeID != nil {
            editingTextNodeID = nil
        }
    }

    public func replaceSelection(with nodeID: NodeID?) {
        if let nodeID {
            setSelection([nodeID], primaryNodeID: nodeID)
        } else {
            setSelection([])
        }
    }

    public func toggleSelection(for nodeID: NodeID) {
        var current = selection.selectedNodeIDs
        if let index = current.firstIndex(of: nodeID) {
            current.remove(at: index)
        } else {
            current.append(nodeID)
        }
        setSelection(current, primaryNodeID: current.last)
    }

    public func mouseDown(
        at point: Point2D,
        modifiers: CanvasInputModifiers = [],
        clickCount: Int = 1
    ) {
        isInteractionActive = true
        switch tool {
        case .select:
            // Once vector editing is active, do not resolve the pointer
            // against the ordinary layer stack. The visible node overlay is
            // editor-owned and its point may sit on top of another layer or
            // on a stale primitive payload in the cached scene.
            if let editingNodeID = selection.editingNodeID,
               let editingCandidate = currentNodesInZOrder().first(where: { $0.node.id == editingNodeID }),
               let pathPoint = hitPathPoint(
                   at: point,
                   nodeID: editingNodeID,
                   ancestry: editingCandidate.ancestry
               ) {
                resetMarqueeState()
                selectPathPoint(pathPoint, in: editingNodeID, additive: modifiers.contains(.shift))
                dragAnchor = point
                captureDragStartBounds()
                pendingBoundsByNodeID = [:]
                captureDragStartPaths()
                pendingPathByNodeID = [:]
                activeAlignmentGuides = []
                stackDropGuide = nil
                activeAlignmentLockBounds = nil
                objectWillChange.send()
                return
            }
            if let hit = selectionHitCandidate(at: point, clickCount: clickCount) {
                resetMarqueeState()
                // Match Sketch's drill-down workflow. A double-click first
                // enters the next layer in the hit hierarchy (or selects the
                // next overlapping layer). Only a second double-click on the
                // already selected path enters vector editing.
                if clickCount >= 2,
                   (selection.primaryNodeID == hit.node.id || hitCandidates(at: point).count == 1),
                   canBeginVectorEditing(hit.node) {
                    beginVectorEditing(nodeID: hit.node.id)
                    if let pathPoint = hitPathPoint(at: point, nodeID: hit.node.id, ancestry: hit.ancestry) {
                        selectPathPoint(pathPoint, in: hit.node.id, additive: modifiers.contains(.shift))
                    }
                    // Keep the pointer as the drag origin so a double-click
                    // followed by a drag can move the selected vector point,
                    // matching Sketch's immediate node-edit gesture.
                    dragAnchor = point
                    captureDragStartBounds()
                    pendingBoundsByNodeID = [:]
                    captureDragStartPaths()
                    pendingPathByNodeID = [:]
                    objectWillChange.send()
                    return
                }
                if selection.editingNodeID == hit.node.id,
                   let pathPoint = hitPathPoint(at: point, nodeID: hit.node.id, ancestry: hit.ancestry) {
                    selectPathPoint(pathPoint, in: hit.node.id, additive: modifiers.contains(.shift))
                } else {
                    selection.editingNodeID = nil
                    if modifiers.contains(.shift) || modifiers.contains(.command) {
                        toggleSelection(for: hit.node.id)
                    } else if selection.selectedNodeIDs.contains(hit.node.id) {
                        setSelection(selection.selectedNodeIDs, primaryNodeID: hit.node.id)
                    } else {
                        replaceSelection(with: hit.node.id)
                    }
                    selection.selectedPathPointIDs = []
                }
                dragAnchor = point
                captureDragStartBounds()
                pendingBoundsByNodeID = dragStartBoundsByNodeID
                captureDragStartPaths()
                pendingPathByNodeID = dragStartPathByNodeID
                activeAlignmentGuides = []
                stackDropGuide = nil
                activeAlignmentLockBounds = nil
            } else {
                marqueeStartPoint = point
                marqueeRect = Rect2D(origin: point, size: .init())
                marqueeAdditive = modifiers.contains(.shift)
                marqueeBaseSelection = modifiers.contains(.shift) ? Set(selection.selectedNodeIDs) : []
                marqueeCommandSelection = modifiers.contains(.command)
                marqueeOptionSelection = modifiers.contains(.option)
                if !modifiers.contains(.shift) {
                    replaceSelection(with: nil)
                }
                dragAnchor = nil
                dragStartBoundsByNodeID = [:]
                pendingBoundsByNodeID = [:]
                dragStartPathByNodeID = [:]
                pendingPathByNodeID = [:]
                activeAlignmentGuides = []
                stackDropGuide = nil
                activeAlignmentLockBounds = nil
                objectWillChange.send()
            }
        case .rectangle, .line, .arrow, .ellipse, .triangle, .polygon, .star, .section, .slice:
            draftShape = CanvasDraftShape(kind: tool, startPoint: point, currentPoint: point)
        case .artboard:
            if let preset = selectedArtboardPreset {
                let node = DesignNode(
                    name: preset.name,
                    bounds: Rect2D(
                        origin: point,
                        size: preset.size
                    ),
                    strokes: [.defaultArtboardBorder],
                    nodePayload: .artboard(.init())
                )
                try? dispatcher.execute(
                    CreateNodeCommand(pageID: selectedPageID, node: node)
                )
                replaceSelection(with: node.id)
                setTool(.select)
                objectWillChange.send()
                return
            }
            draftShape = CanvasDraftShape(kind: tool, startPoint: point, currentPoint: point)
        case .pen:
            handlePenMouseDown(at: point, modifiers: modifiers)
        case .pencil:
            handlePencilMouseDown(at: point)
        case .text:
            handleTextMouseDown(at: point)
        }
    }

    /// Starts a resize when the pointer is on one of the selection handles.
    /// This must run before normal hit testing; handles are overlay geometry,
    /// not document nodes, so treating the click as a canvas click would
    /// clear the selection before a resize can begin.
    @discardableResult
    public func beginResizeSelection(at point: Point2D, hitRadius: Double = 10) -> Bool {
        let selectedBounds = Dictionary(uniqueKeysWithValues: selection.selectedNodeIDs.compactMap { nodeID in
            // Handle hit testing happens in document coordinates. A selected
            // Boolean operand can live inside several groups, so its local
            // bounds cannot be compared directly with the canvas pointer.
            // Use the same transformed bounds as canvas hit testing and the
            // Metal selection overlay.
            currentNodesInZOrder()
                .first { $0.node.id == nodeID }
                .map { (nodeID, transformedBounds(for: $0.node, ancestry: $0.ancestry)) }
        })
        guard tool == .select,
              selection.editingNodeID == nil,
              selection.selectedPathPointIDs.isEmpty,
              let primaryNodeID = selection.primaryNodeID,
              selection.selectedNodeIDs.contains(primaryNodeID),
              let bounds = selectionBounds(from: selectedBounds) else {
            return false
        }
        guard let handle = resizeHandle(at: point, in: bounds, hitRadius: hitRadius) else {
            return false
        }
        isResizingSelection = true
        resizeHandle = handle
        dragAnchor = point
        captureDragStartBounds()
        pendingBoundsByNodeID = dragStartBoundsByNodeID
        captureDragStartPaths()
        pendingPathByNodeID = dragStartPathByNodeID
        activeAlignmentGuides = []
        activeAlignmentLockBounds = nil
        isInteractionActive = true
        objectWillChange.send()
        return true
    }

    public func mouseDragged(at point: Point2D, modifiers: CanvasInputModifiers = []) {
        switch tool {
        case .select:
            if let marqueeStartPoint {
                marqueeRect = Rect2D.from(points: marqueeStartPoint, end: point)
                marqueeCommandSelection = modifiers.contains(.command) || marqueeCommandSelection
                marqueeOptionSelection = modifiers.contains(.option)
                let matchingIDs = marqueeNodeIDs(in: marqueeRect ?? .init())
                let nextIDs = marqueeAdditive
                    ? marqueeBaseSelection.symmetricDifference(matchingIDs)
                    : matchingIDs
                if nextIDs != Set(selection.selectedNodeIDs) {
                    var nextSelection = selection
                    nextSelection.selectedNodeIDs = Array(nextIDs)
                    nextSelection.primaryNodeID = nextSelection.selectedNodeIDs.last
                    nextSelection.editingNodeID = nil
                    nextSelection.selectedPathPointIDs = []
                    selection = nextSelection
                } else {
                    objectWillChange.send()
                }
                return
            }
            if isResizingSelection,
               let resizeHandle,
               let dragAnchor,
               let rootNodeID = selection.primaryNodeID,
               let startBounds = dragStartBoundsByNodeID[rootNodeID] {
                let proposedBounds = resizedBounds(startBounds, by: point - dragAnchor, handle: resizeHandle)
                updateResizingPreview(rootNodeID: rootNodeID, nextBounds: proposedBounds, handle: resizeHandle)
                return
            }
            guard let dragAnchor, !selection.selectedNodeIDs.isEmpty else { return }
            guard !selectionContainsLockedNode() else {
                pendingBoundsByNodeID = dragStartBoundsByNodeID
                pendingPathByNodeID = dragStartPathByNodeID
                activeAlignmentGuides = []
                stackDropGuide = nil
                activeAlignmentLockBounds = nil
                objectWillChange.send()
                return
            }
            let delta = point - dragAnchor
            if let editingNodeID = selection.editingNodeID,
               selection.selectedPathPointIDs.isEmpty == false,
               let startPath = dragStartPathByNodeID[editingNodeID] {
                var updatedPath = startPath
                for index in updatedPath.points.indices {
                    if selection.selectedPathPointIDs.contains(updatedPath.points[index].id) {
                        updatedPath.points[index].position = Point2D(
                            x: updatedPath.points[index].position.x + delta.x,
                            y: updatedPath.points[index].position.y + delta.y
                        )
                        if let inHandle = updatedPath.points[index].inHandle {
                            updatedPath.points[index].inHandle = Point2D(x: inHandle.x + delta.x, y: inHandle.y + delta.y)
                        }
                        if let outHandle = updatedPath.points[index].outHandle {
                            updatedPath.points[index].outHandle = Point2D(x: outHandle.x + delta.x, y: outHandle.y + delta.y)
                        }
                    }
                }
                pendingPathByNodeID[editingNodeID] = updatedPath
                pendingBoundsByNodeID = [:]
                activeAlignmentGuides = []
                stackDropGuide = nil
                activeAlignmentLockBounds = nil
            } else {
                let movingBounds = dragStartBoundsByNodeID
                guard let selectionBounds = selectionBounds(from: movingBounds) else { return }
                let referenceBounds = alignmentReferenceBounds(excluding: Set(movingBounds.keys))
                let resolution = AlignmentGuideEngine.resolveMove(
                    selectionBounds: selectionBounds,
                    delta: delta,
                    referenceBounds: referenceBounds,
                    snapThreshold: alignmentSnapThreshold
                )
                pendingBoundsByNodeID = movingBounds.mapValues { startBounds in
                    Rect2D(
                        origin: Point2D(x: startBounds.origin.x + resolution.delta.x, y: startBounds.origin.y + resolution.delta.y),
                        size: startBounds.size
                    )
                }
                pendingPathByNodeID = dragStartPathByNodeID.mapValues { translatedPathData($0, by: resolution.delta) }
                activeAlignmentGuides = resolution.guides
                stackDropGuide = computeStackDropGuide(at: point, movingNodeID: selection.primaryNodeID)
                activeAlignmentLockBounds = nil
            }
            objectWillChange.send()
        case .rectangle, .line, .arrow, .ellipse, .triangle, .polygon, .star, .artboard, .section, .slice:
            draftShape = CanvasDraftShape(kind: tool, startPoint: draftShape?.startPoint ?? point, currentPoint: point)
        case .pen:
            updatePenPreview(at: point, modifiers: modifiers)
        case .pencil:
            updatePencilDraft(at: point)
        case .text:
            break
        }
    }

    public func mouseUp(at point: Point2D) {
        switch tool {
        case .select:
            if marqueeStartPoint != nil {
                resetMarqueeState()
                isInteractionActive = false
                objectWillChange.send()
                return
            }
            let wasEditingPathPoints = selection.editingNodeID != nil && selection.selectedPathPointIDs.isEmpty == false
            if isResizingSelection {
                guard let rootNodeID = selection.primaryNodeID ?? pendingBoundsByNodeID.keys.first,
                      let startBounds = dragStartBoundsByNodeID[rootNodeID],
                      let nextBounds = pendingBoundsByNodeID[rootNodeID] else {
                    break
                }

                if let root = dispatcher.document.node(with: rootNodeID), root.nodePayload.isSectionContainer || root.nodePayload.isSliceContainer {
                    try? dispatcher.execute(
                        [SetNodeBoundsCommand(nodeID: rootNodeID, bounds: nextBounds)],
                        transactionName: "Resize Layer",
                        applyLayout: false
                    )
                    objectWillChange.send()
                } else {
                    let commands = resizedSubtreeCommands(
                        rootNodeID: rootNodeID,
                        startBounds: startBounds,
                        nextBounds: nextBounds
                    )
                    if !commands.isEmpty {
                        try? dispatcher.execute(
                            commands,
                            transactionName: "Resize Layer",
                            applyLayout: false
                        )
                        objectWillChange.send()
                    }
                }
            } else if !pendingBoundsByNodeID.isEmpty {
                if moveSelectedNodeIntoStackIfNeeded(at: point)
                    || moveSelectedNodeOutOfStackIfNeeded(at: point)
                    || reorderStackItemIfNeeded(at: point) {
                    pendingBoundsByNodeID = [:]
                    pendingPathByNodeID = [:]
                    objectWillChange.send()
                }
                let movedNodeIDs = selection.selectedNodeIDs.compactMap { nodeID -> NodeID? in
                    guard let bounds = pendingBoundsByNodeID[nodeID],
                          let startBounds = dragStartBoundsByNodeID[nodeID],
                          startBounds != bounds else {
                        return nil
                    }
                    return nodeID
                }

                if !movedNodeIDs.isEmpty {
                    let commands: [any EditorCommand] = movedNodeIDs.compactMap { nodeID -> (any EditorCommand)? in
                        guard let bounds = pendingBoundsByNodeID[nodeID],
                              let startBounds = dragStartBoundsByNodeID[nodeID] else { return nil }
                        let delta = Point2D(
                            x: bounds.origin.x - startBounds.origin.x,
                            y: bounds.origin.y - startBounds.origin.y
                        )
                        return TranslateNodeSubtreeCommand(nodeID: nodeID, delta: delta)
                    }
                    let deltaSummary = movedNodeIDs.compactMap { nodeID -> String? in
                        guard let bounds = pendingBoundsByNodeID[nodeID],
                              let startBounds = dragStartBoundsByNodeID[nodeID] else { return nil }
                        let dx = bounds.origin.x - startBounds.origin.x
                        let dy = bounds.origin.y - startBounds.origin.y
                        return "\(nodeID): (\(dx),\(dy))"
                    }.joined(separator: ", ")
                    print("[Drag] move commit nodes=\(movedNodeIDs.count) deltas=[\(deltaSummary)]")
                    do {
                        try dispatcher.execute(
                            commands,
                            transactionName: "Move Layers",
                            applyLayout: false
                        )
                        print("[Drag] move commit succeeded")
                    } catch {
                        print("[Drag] move commit failed selected=\(selection.selectedNodeIDs) commands=\(commands.count) error=\(error)")
                    }
                    objectWillChange.send()
                }
            }
            if wasEditingPathPoints, !pendingPathByNodeID.isEmpty {
                let commands: [any EditorCommand] = pendingPathByNodeID.compactMap { nodeID, path in
                    return SetPathCommand(nodeID: nodeID, path: path) as any EditorCommand
                }
                try? dispatcher.execute(commands, transactionName: "Edit Path")
                objectWillChange.send()
            }
            dragAnchor = nil
            dragStartBoundsByNodeID = [:]
            pendingBoundsByNodeID = [:]
            dragStartPathByNodeID = [:]
            pendingPathByNodeID = [:]
            activeAlignmentGuides = []
            stackDropGuide = nil
            activeAlignmentLockBounds = nil
            isResizingSelection = false
            resizeHandle = nil
            isInteractionActive = false
        case .rectangle, .line, .arrow, .ellipse, .triangle, .polygon, .star, .artboard, .section, .slice:
            guard let draftShape else { return }
            guard let node = makeShapeNode(from: draftShape) else {
                self.draftShape = nil
                return
            }
            let parentID = (draftShape.kind == .artboard || draftShape.kind == .section || draftShape.kind == .slice) ? nil : currentInsertionContainerID()
            try? dispatcher.execute(
                CreateNodeCommand(pageID: selectedPageID, parentID: parentID, node: node)
            )
            replaceSelection(with: node.id)
            setTool(.select)
            self.draftShape = nil
            objectWillChange.send()
        case .pen:
            break
        case .pencil:
            commitPencilPath(at: point)
        case .text:
            break
        }
    }

    private func makeShapeNode(from draftShape: CanvasDraftShape) -> DesignNode? {
        let tool = draftShape.kind
        let pathData = makeShapePathData(for: tool, startPoint: draftShape.startPoint, currentPoint: draftShape.currentPoint)
        let bounds: Rect2D = {
            switch tool {
            case .line, .arrow, .triangle, .polygon, .star:
                return pathData?.bounds ?? draftShape.bounds
            default:
                return draftShape.bounds
            }
        }()
        guard bounds.size.width >= 1, bounds.size.height >= 1 else {
            return nil
        }
        let fillStyles: [FillStyle]
        let strokeStyles: [StrokeStyle]
        let payload: NodePayload
        let name: String

        switch tool {
        case .rectangle:
            name = "Rectangle"
            fillStyles = [FillStyle(enabled: true, kind: .solid, color: .hex("#FFFFFF"), opacity: 1)]
            strokeStyles = [StrokeStyle(enabled: true, color: .hex("#111111"), opacity: 1, width: 1, position: .center, lineCap: .round, lineJoin: .round, startArrowhead: .none, endArrowhead: .none, dashLength: 0, gapLength: 0, gapMatchesDash: true, centerDashOnCorners: false)]
            payload = .rectangle(.init())
        case .line:
            name = "Line"
            fillStyles = [FillStyle(enabled: false, kind: .solid, color: .hex("#000000"), opacity: 0)]
            strokeStyles = [StrokeStyle(enabled: true, color: .hex("#111111"), opacity: 1, width: 2, position: .center, lineCap: .round, lineJoin: .round, startArrowhead: .none, endArrowhead: .none, dashLength: 0, gapLength: 0, gapMatchesDash: true, centerDashOnCorners: false)]
            payload = .path(pathData ?? .init(points: [], isClosed: false, intent: .line))
        case .arrow:
            name = "Arrow"
            fillStyles = [FillStyle(enabled: false, kind: .solid, color: .hex("#000000"), opacity: 0)]
            strokeStyles = [StrokeStyle(enabled: true, color: .hex("#111111"), opacity: 1, width: 2, position: .center, lineCap: .round, lineJoin: .round, startArrowhead: .none, endArrowhead: .filledArrow, dashLength: 0, gapLength: 0, gapMatchesDash: true, centerDashOnCorners: false)]
            payload = .path(pathData ?? .init(points: [], isClosed: false, intent: .arrow))
        case .ellipse:
            name = "Ellipse"
            fillStyles = [FillStyle(enabled: true, kind: .solid, color: .hex("#FFFFFF"), opacity: 1)]
            strokeStyles = [StrokeStyle(enabled: true, color: .hex("#111111"), opacity: 1, width: 1, position: .center, lineCap: .round, lineJoin: .round, startArrowhead: .none, endArrowhead: .none, dashLength: 0, gapLength: 0, gapMatchesDash: true, centerDashOnCorners: false)]
            payload = .ellipse(.init())
        case .triangle:
            name = "Triangle"
            fillStyles = []
            strokeStyles = [StrokeStyle(enabled: true, color: .hex("#111111"), opacity: 1, width: 1.5, position: .center, lineCap: .round, lineJoin: .round, startArrowhead: .none, endArrowhead: .none, dashLength: 0, gapLength: 0, gapMatchesDash: true, centerDashOnCorners: false)]
            payload = .path(makeShapePathData(for: tool, startPoint: draftShape.startPoint, currentPoint: draftShape.currentPoint) ?? .init(points: [], isClosed: true, intent: .polygon, polygonSides: 3))
        case .polygon:
            name = "Polygon"
            fillStyles = []
            strokeStyles = [StrokeStyle(enabled: true, color: .hex("#111111"), opacity: 1, width: 1.5, position: .center, lineCap: .round, lineJoin: .round, startArrowhead: .none, endArrowhead: .none, dashLength: 0, gapLength: 0, gapMatchesDash: true, centerDashOnCorners: false)]
            payload = .path(makeShapePathData(for: tool, startPoint: draftShape.startPoint, currentPoint: draftShape.currentPoint) ?? .init(points: [], isClosed: true, intent: .polygon))
        case .star:
            name = "Star"
            fillStyles = []
            strokeStyles = [StrokeStyle(enabled: true, color: .hex("#111111"), opacity: 1, width: 1.5, position: .center, lineCap: .round, lineJoin: .round, startArrowhead: .none, endArrowhead: .none, dashLength: 0, gapLength: 0, gapMatchesDash: true, centerDashOnCorners: false)]
            payload = .path(makeShapePathData(for: tool, startPoint: draftShape.startPoint, currentPoint: draftShape.currentPoint) ?? .init(points: [], isClosed: true, intent: .star))
        case .artboard:
            name = "Artboard"
            fillStyles = []
            strokeStyles = [.defaultArtboardBorder]
            payload = .artboard(.init())
        case .section:
            name = "Section"
            fillStyles = [FillStyle(enabled: true, kind: .solid, color: .hex("#E5E7EB"), opacity: 0.18)]
            strokeStyles = [StrokeStyle(enabled: true, color: .hex("#94A3B8"), opacity: 1, width: 1, position: .center, lineCap: .butt, lineJoin: .miter, startArrowhead: .none, endArrowhead: .none, dashLength: 6, gapLength: 4, gapMatchesDash: true, centerDashOnCorners: false)]
            payload = .section(.init())
        case .slice:
            name = "Slice"
            fillStyles = []
            strokeStyles = []
            payload = .slice(.init())
        case .select, .pen, .pencil, .text:
            name = "Shape"
            fillStyles = []
            strokeStyles = []
            payload = .rectangle(.init())
        }
        return DesignNode(
            name: name,
            bounds: bounds,
            fills: fillStyles,
            strokes: strokeStyles,
            nodePayload: payload
        )
    }

    public func finishPenPath() {
        guard tool == .pen else { return }
        guard let penDraft, penDraft.points.count >= 2 else {
            self.penDraft = nil
            return
        }
        commitPenPath(closed: false)
    }

    public func cancelPenPath() {
        guard tool == .pen else { return }
        penDraft = nil
        objectWillChange.send()
    }

    public func isEditingTextNode(_ nodeID: NodeID) -> Bool {
        editingTextNodeID == nodeID
    }

    public func currentNodes() -> [DesignNode] {
        dispatcher.document.page(with: selectedPageID)?.rootLayers ?? []
    }

    public func hitTest(_ point: Point2D) -> CanvasHitTestResult? {
        guard let hit = hitCandidate(at: point) else { return nil }
        return CanvasHitTestResult(
            nodeID: hit.node.id,
            bounds: hit.node.bounds,
            // hitCandidate already performs the exact geometry test. Do not
            // repeat it here: path hit testing can walk every control point.
            isExactHit: true
        )
    }

    private func hitCandidate(at point: Point2D) -> HitCandidate? {
        // Hover and ordinary selection only need the front-most candidate.
        // Avoid filtering and allocating an array for every mouse-moved
        // event; the multi-candidate path remains available for drill-down
        // selection and overlap handling.
        for candidate in currentNodesInZOrder().reversed() {
            guard candidate.node.visibility, !candidate.node.locked else { continue }
            let bounds = transformedBounds(for: candidate.node, ancestry: candidate.ancestry)
            guard bounds.contains(point) else { continue }
            guard isExactHit(point, node: candidate.node, ancestry: candidate.ancestry) else { continue }
            return candidate
        }
        return nil
    }

    private func hitCandidates(at point: Point2D) -> [HitCandidate] {
        currentNodesInZOrder().reversed().filter { candidate in
            guard candidate.node.visibility, !candidate.node.locked else { return false }
            let bounds = transformedBounds(for: candidate.node, ancestry: candidate.ancestry)
            guard bounds.contains(point) else { return false }
            return isExactHit(point, node: candidate.node, ancestry: candidate.ancestry)
        }
    }

    private func selectionHitCandidate(at point: Point2D, clickCount: Int) -> HitCandidate? {
        let candidates = hitCandidates(at: point)
        guard let first = candidates.first else { return nil }

        // Preserve the existing normal-click hit target. The drill-down is
        // only applied when the user explicitly double-clicks an already
        // selected/overlapping target.
        guard clickCount >= 2,
              let primaryID = selection.primaryNodeID,
              let selectedIndex = candidates.firstIndex(where: { $0.node.id == primaryID }) else {
            return first
        }

        let selectedRootID = rootID(of: candidates[selectedIndex])

        // When a container is selected, enter the direct child under the
        // pointer. Do not jump over an intermediate nested container.
        if let child = candidates[..<selectedIndex].first(where: {
            $0.ancestry.last?.id == primaryID
        }) {
            return child
        }

        // For overlapping peer layers, double-click moves one layer down.
        // Ignore ancestors of the selected node; they are hierarchy entries,
        // not a layer behind it.
        let selectedCandidate = candidates[selectedIndex]
        if selectedIndex + 1 < candidates.count,
           let underneath = candidates[(selectedIndex + 1)...].first(where: { candidate in
               rootID(of: candidate) != selectedRootID
                   && !selectedCandidate.ancestry.contains(where: { ancestor in ancestor.id == candidate.node.id })
           }) {
            return topLevelCandidate(for: underneath, in: candidates)
        }

        // There is no deeper/underlying layer, so a selected path may enter
        // vector editing. The caller checks the path payload before doing so.
        return candidates[selectedIndex]
    }

    private func rootID(of candidate: HitCandidate) -> NodeID {
        candidate.ancestry.first?.id ?? candidate.node.id
    }

    private func topLevelCandidate(for candidate: HitCandidate, in candidates: [HitCandidate]) -> HitCandidate {
        let root = rootID(of: candidate)
        return candidates.first(where: { $0.node.id == root }) ?? candidate
    }

    public func selectedBounds() -> Rect2D? {
        guard let selectedNodeID = selection.primaryNodeID else { return nil }
        return dispatcher.document.node(with: selectedNodeID)?.bounds
    }

    public func selectedBoundsList() -> [Rect2D] {
        selection.selectedNodeIDs.compactMap { dispatcher.document.node(with: $0)?.bounds }
    }

    public func selectedNodeIDs() -> [NodeID] {
        selection.selectedNodeIDs
    }

    public func selectNodeInDocument(_ nodeID: NodeID, additive: Bool = false) {
        if additive {
            toggleSelection(for: nodeID)
        } else {
            replaceSelection(with: nodeID)
        }
    }

    @discardableResult
    public func moveNodeInLayerTree(_ nodeID: NodeID, to destination: NodePlacement) -> Bool {
        guard dispatcher.document.node(with: nodeID) != nil else { return false }
        do {
            try dispatcher.execute(
                [MoveNodeCommand(nodeID: nodeID, destination: destination)],
                transactionName: "Move Layer"
            )
        } catch {
            print("Layer tree move failed: \(error)")
            return false
        }
        replaceSelection(with: nodeID)
        objectWillChange.send()
        return true
    }

    public func renameSelectedNode(to name: String) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.renameNode(selectedNodeID, to: name)
        objectWillChange.send()
    }

    public func resizeSelectedNode(to size: Size2D) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }
        let changedWidth = abs(size.width - node.bounds.size.width) > 0.0001
        let changedHeight = abs(size.height - node.bounds.size.height) > 0.0001
        if changedWidth || changedHeight {
            let widthSizing: StackSizing? = node.layoutWidthSizing == .fit && changedWidth ? .fixed : nil
            let heightSizing: StackSizing? = node.layoutHeightSizing == .fit && changedHeight ? .fixed : nil
            if widthSizing != nil || heightSizing != nil {
                try? dispatcher.setLayoutPreferences(
                    widthSizing: widthSizing,
                    heightSizing: heightSizing,
                    for: selectedNodeID
                )
            }
        }
        let updatedBounds = Rect2D(origin: node.bounds.origin, size: adjustedSize(size, from: node))
        if node.nodePayload.isSectionContainer {
            applySelectedNodePlacement(updatedBounds, transactionName: "Resize Layer")
        } else if node.nodePayload.isArtboardContainer || !node.children.isEmpty {
            try? dispatcher.execute(
                resizedSubtreeCommands(
                    rootNodeID: selectedNodeID,
                    startBounds: node.bounds,
                    nextBounds: updatedBounds
                ),
                transactionName: "Resize Layer",
                applyLayout: false
            )
        } else {
            applySelectedNodePlacement(updatedBounds, transactionName: "Resize Layer")
        }
        objectWillChange.send()
    }

    public func setSelectedNodeOrigin(_ origin: Point2D) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }
        let delta = Point2D(x: origin.x - node.bounds.origin.x, y: origin.y - node.bounds.origin.y)
        try? dispatcher.execute(
            [TranslateNodeSubtreeCommand(nodeID: selectedNodeID, delta: delta)],
            transactionName: "Move Layer",
            applyLayout: false
        )
        objectWillChange.send()
    }

    public func moveSelectedNode(to origin: Point2D) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }
        let delta = Point2D(x: origin.x - node.bounds.origin.x, y: origin.y - node.bounds.origin.y)
        try? dispatcher.execute(
            [TranslateNodeSubtreeCommand(nodeID: selectedNodeID, delta: delta)],
            transactionName: "Move Layer",
            applyLayout: false
        )
        objectWillChange.send()
    }

    public func setSelectedNodeBounds(_ bounds: Rect2D) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }
        let changedWidth = abs(bounds.size.width - node.bounds.size.width) > 0.0001
        let changedHeight = abs(bounds.size.height - node.bounds.size.height) > 0.0001
        if changedWidth || changedHeight {
            let widthSizing: StackSizing? = node.layoutWidthSizing == .fit && changedWidth ? .fixed : nil
            let heightSizing: StackSizing? = node.layoutHeightSizing == .fit && changedHeight ? .fixed : nil
            if widthSizing != nil || heightSizing != nil {
                try? dispatcher.setLayoutPreferences(
                    widthSizing: widthSizing,
                    heightSizing: heightSizing,
                    for: selectedNodeID
                )
            }
        }
        let updatedBounds = Rect2D(origin: bounds.origin, size: adjustedSize(bounds.size, from: node))
        if node.nodePayload.isSectionContainer {
            applySelectedNodePlacement(updatedBounds, transactionName: "Resize Layer")
        } else if node.nodePayload.isArtboardContainer || !node.children.isEmpty {
            try? dispatcher.execute(
                resizedSubtreeCommands(
                    rootNodeID: selectedNodeID,
                    startBounds: node.bounds,
                    nextBounds: updatedBounds
                ),
                transactionName: "Resize Layer",
                applyLayout: false
            )
        } else {
            applySelectedNodePlacement(updatedBounds, transactionName: "Resize Layer")
        }
        objectWillChange.send()
    }

    public func setSelectedNodeRotation(_ rotation: Double) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }
        var transform = node.transform
        transform.rotation = rotation
        try? dispatcher.setTransform(transform, for: selectedNodeID)
        objectWillChange.send()
    }

    public func scaleSelectedNode(by factor: Double, anchoredAt anchor: ScaleAnchor) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.scaleNode(by: factor, anchoredAt: anchor, for: selectedNodeID)
        objectWillChange.send()
    }

    public func toggleSelectedNodeLockedProportions() {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }
        try? dispatcher.setLayoutPreferences(
            lockedProportions: !node.lockedProportions,
            for: selectedNodeID
        )
        objectWillChange.send()
    }

    public func setSelectedNodeWidthSizing(_ sizing: StackSizing) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.setLayoutPreferences(widthSizing: sizing, for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedNodeHeightSizing(_ sizing: StackSizing) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.setLayoutPreferences(heightSizing: sizing, for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedNodeLayoutLimits(minWidth: Double?, maxWidth: Double?, minHeight: Double?, maxHeight: Double?) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.setLayoutPreferences(
            minWidth: minWidth, maxWidth: maxWidth,
            minHeight: minHeight, maxHeight: maxHeight,
            for: selectedNodeID
        )
        objectWillChange.send()
    }

    public func fitSelectedNodeToContent() {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              node.nodePayload.isArtboardContainer == false,
              let contentBounds = contentBounds(for: node) else { return }
        try? dispatcher.setLayoutPreferences(widthSizing: .fit, heightSizing: .fit, for: selectedNodeID)
        try? dispatcher.setNodeBounds(contentBounds, for: selectedNodeID)
        objectWillChange.send()
    }

    public func flipSelectedNodeHorizontally() {
        flipSelectedNodes(horizontal: true)
    }

    public func flipSelectedNodeVertically() {
        flipSelectedNodes(horizontal: false)
    }

    public func alignSelectedNode(_ alignment: LayoutAlignment) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              let parentID = node.parentID,
              let parentNode = dispatcher.document.node(with: parentID),
              parentNode.stackLayout == nil else { return }

        let nodeBounds = node.bounds.normalized
        let parentBounds = parentNode.bounds.normalized
        let origin: Point2D
        switch alignment {
        case .left:
            origin = .init(x: parentBounds.minX, y: nodeBounds.origin.y)
        case .horizontalCenter:
            origin = .init(x: parentBounds.minX + (parentBounds.size.width - nodeBounds.size.width) * 0.5, y: nodeBounds.origin.y)
        case .right:
            origin = .init(x: parentBounds.maxX - nodeBounds.size.width, y: nodeBounds.origin.y)
        case .top:
            origin = .init(x: nodeBounds.origin.x, y: parentBounds.minY)
        case .verticalCenter:
            origin = .init(x: nodeBounds.origin.x, y: parentBounds.minY + (parentBounds.size.height - nodeBounds.size.height) * 0.5)
        case .bottom:
            origin = .init(x: nodeBounds.origin.x, y: parentBounds.maxY - nodeBounds.size.height)
        }

        let delta = Point2D(x: origin.x - nodeBounds.origin.x, y: origin.y - nodeBounds.origin.y)
        moveSelectedNodeSubtree(by: delta, transactionName: "Align Layer")
    }

    public func canAlignSelectedNode() -> Bool {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              let parentID = node.parentID,
              let parentNode = dispatcher.document.node(with: parentID) else { return false }
        return parentNode.stackLayout == nil
    }

    public func setSelectedNodePinning(_ preset: PinningPreset) {
        guard preset != .auto else {
            autoPinSelectedNode()
            return
        }

        let pinCommands: [any EditorCommand] = selection.selectedNodeIDs.compactMap { nodeID in
            guard let node = dispatcher.document.node(with: nodeID),
                  let parentID = node.parentID,
                  let parentNode = dispatcher.document.node(with: parentID),
                  parentNode.stackLayout == nil else { return nil }

            let pinning = PinningData.pinning(for: preset, childBounds: node.bounds, within: parentNode.bounds)
            guard node.pinning != pinning else { return nil }
            return SetPinningCommand(nodeID: nodeID, pinning: pinning)
        }

        guard !pinCommands.isEmpty else { return }
        try? dispatcher.execute(pinCommands, transactionName: "Set Pinning")
        objectWillChange.send()
    }

    public func setSelectedNodePinning(left: Bool, right: Bool, top: Bool, bottom: Bool) {
        setSelectedNodePinning(left: left, right: right, top: top, bottom: bottom, togglesWhenActive: false)
    }

    public func toggleSelectedNodePinning(left: Bool, right: Bool, top: Bool, bottom: Bool) {
        setSelectedNodePinning(left: left, right: right, top: top, bottom: bottom, togglesWhenActive: true)
    }

    private func setSelectedNodePinning(left: Bool, right: Bool, top: Bool, bottom: Bool, togglesWhenActive: Bool) {
        let pinCommands: [any EditorCommand] = selection.selectedNodeIDs.compactMap { nodeID in
            guard let node = dispatcher.document.node(with: nodeID),
                  let parentID = node.parentID,
                  let parentNode = dispatcher.document.node(with: parentID),
                  parentNode.stackLayout == nil else { return nil }

            let current = node.pinning ?? .none
            let targetIsActive = (!left || current.left)
                && (!right || current.right)
                && (!top || current.top)
                && (!bottom || current.bottom)
            let shouldRemoveTarget = togglesWhenActive && targetIsActive
            let nextLeft = shouldRemoveTarget && left ? false : (left || current.left)
            let nextRight = shouldRemoveTarget && right ? false : (right || current.right)
            let nextTop = shouldRemoveTarget && top ? false : (top || current.top)
            let nextBottom = shouldRemoveTarget && bottom ? false : (bottom || current.bottom)

            let parent = parentNode.bounds.normalized
            let child = node.bounds.normalized
            let pinning = PinningData(
                left: nextLeft,
                right: nextRight,
                top: nextTop,
                bottom: nextBottom,
                leadingInset: nextLeft ? child.minX - parent.minX : nil,
                trailingInset: nextRight ? parent.maxX - child.maxX : nil,
                topInset: nextTop ? child.minY - parent.minY : nil,
                bottomInset: nextBottom ? parent.maxY - child.maxY : nil,
                horizontalRelative: (!nextLeft && !nextRight && parent.size.width > 0) ? (child.center.x - parent.minX) / parent.size.width : nil,
                verticalRelative: (!nextTop && !nextBottom && parent.size.height > 0) ? (child.center.y - parent.minY) / parent.size.height : nil
            )
            guard node.pinning != pinning else { return nil }
            return SetPinningCommand(nodeID: nodeID, pinning: pinning)
        }

        guard !pinCommands.isEmpty else { return }
        try? dispatcher.execute(pinCommands, transactionName: "Set Pinning")
        objectWillChange.send()
    }

    public func canDistributeSelectedNodesHorizontally() -> Bool {
        canDistributeSelectedNodes()
    }

    public func canDistributeSelectedNodesVertically() -> Bool {
        canDistributeSelectedNodes()
    }

    public func distributeSelectedNodesHorizontally() {
        distributeSelectedNodes(along: .horizontal)
    }

    public func distributeSelectedNodesVertically() {
        distributeSelectedNodes(along: .vertical)
    }

    public func snapSelectedNodeToParent(_ preset: PinningPreset) {
        guard preset != .auto else {
            autoPinSelectedNode()
            return
        }

        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              let parentID = node.parentID,
              let parentNode = dispatcher.document.node(with: parentID),
              parentNode.stackLayout == nil else { return }

        let parentBounds = parentNode.bounds.normalized
        let nodeBounds = node.bounds.normalized
        var origin = nodeBounds.origin

        switch preset {
        case .topLeft:
            origin = .init(x: parentBounds.minX, y: parentBounds.minY)
        case .top:
            origin.y = parentBounds.minY
        case .topRight:
            origin = .init(x: parentBounds.maxX - nodeBounds.size.width, y: parentBounds.minY)
        case .left:
            origin.x = parentBounds.minX
        case .auto:
            break
        case .right:
            origin.x = parentBounds.maxX - nodeBounds.size.width
        case .bottomLeft:
            origin = .init(x: parentBounds.minX, y: parentBounds.maxY - nodeBounds.size.height)
        case .bottom:
            origin.y = parentBounds.maxY - nodeBounds.size.height
        case .bottomRight:
            origin = .init(x: parentBounds.maxX - nodeBounds.size.width, y: parentBounds.maxY - nodeBounds.size.height)
        }

        let targetBounds = Rect2D(origin: origin, size: nodeBounds.size)
        let delta = Point2D(x: targetBounds.origin.x - nodeBounds.origin.x, y: targetBounds.origin.y - nodeBounds.origin.y)
        moveSelectedNodeSubtree(by: delta, transactionName: "Snap Layer")
    }

    public func canAutoPinSelectedNode() -> Bool {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              let parentID = node.parentID,
              let parentNode = dispatcher.document.node(with: parentID) else { return false }
        return parentNode.stackLayout == nil
    }

    public func autoPinPreviewForSelectedNode() -> PinningData? {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              let parentID = node.parentID,
              let parentNode = dispatcher.document.node(with: parentID),
              parentNode.stackLayout == nil else { return nil }
        return PinningData.autoPin(for: node.bounds, within: parentNode.bounds)
    }

    public func autoPinSelectedNode() {
        guard canAutoPinSelectedNode() else { return }

        let pinCommands: [any EditorCommand] = selection.selectedNodeIDs.compactMap { nodeID in
            guard let node = dispatcher.document.node(with: nodeID),
                  let parentID = node.parentID,
                  let parentNode = dispatcher.document.node(with: parentID),
                  parentNode.stackLayout == nil else { return nil }
            let pinning = PinningData.autoPin(for: node.bounds, within: parentNode.bounds)
            guard node.pinning != pinning else { return nil }
            return SetPinningCommand(nodeID: nodeID, pinning: pinning)
        }

        guard !pinCommands.isEmpty else { return }
        try? dispatcher.execute(pinCommands, transactionName: "Auto Pin")
        objectWillChange.send()
    }

    public func setSelectedArtboardBackground(_ backgroundColor: String) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              case .artboard = node.nodePayload else { return }
        let current = node.nodePayload.artboardData
        let trimmed = backgroundColor.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return }
        let normalized = trimmed.hasPrefix("#") ? trimmed : "#\(trimmed)"
        let artboard = ArtboardData(
            backgroundColor: normalized,
            backgroundEnabled: current?.backgroundEnabled ?? true,
            clipsContent: current?.clipsContent ?? true
        )
        try? dispatcher.setArtboard(artboard, for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedArtboardBackgroundEnabled(_ isEnabled: Bool) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              case .artboard(let artboard) = node.nodePayload else { return }
        let updated = ArtboardData(
            backgroundColor: artboard.backgroundColor,
            backgroundEnabled: isEnabled,
            clipsContent: artboard.clipsContent
        )
        try? dispatcher.setArtboard(updated, for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedArtboardClipsContent(_ clipsContent: Bool) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              case .artboard(let artboard) = node.nodePayload else { return }
        let updated = ArtboardData(
            backgroundColor: artboard.backgroundColor,
            backgroundEnabled: artboard.backgroundEnabled,
            clipsContent: clipsContent
        )
        try? dispatcher.setArtboard(updated, for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedNodeMask(_ isMask: Bool) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.setNodeMask(isMask, for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedNodeBlendMode(_ blendMode: String) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.setBlendMode(blendMode, for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedNodeOpacity(_ opacity: Double) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.setNodeOpacity(opacity, for: selectedNodeID)
        objectWillChange.send()
    }

    public func selectedImage() -> ImageData? {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              case .image(let image) = node.nodePayload else { return nil }
        return image
    }

    public func setSelectedImage(_ image: ImageData) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.setImage(image, for: selectedNodeID)
        objectWillChange.send()
    }

    public func updateSelectedImage(_ body: (inout ImageData) -> Void) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              case .image(var image) = node.nodePayload else { return }
        body(&image)
        try? dispatcher.setImage(image, for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedImageContentMode(_ contentMode: ImageContentMode) {
        updateSelectedImage { $0.contentMode = contentMode }
    }

    public func setSelectedImageFlippedHorizontally(_ flipped: Bool) {
        updateSelectedImage { $0.flippedHorizontally = flipped }
    }

    public func setSelectedImageFlippedVertically(_ flipped: Bool) {
        updateSelectedImage { $0.flippedVertically = flipped }
    }

    public func setSelectedImageBrightness(_ brightness: Double) {
        updateSelectedImage { $0.adjustments.brightness = brightness }
    }

    public func setSelectedImageContrast(_ contrast: Double) {
        updateSelectedImage { $0.adjustments.contrast = contrast }
    }

    public func setSelectedImageSaturation(_ saturation: Double) {
        updateSelectedImage { $0.adjustments.saturation = saturation }
    }

    public func setSelectedImageExposure(_ exposure: Double) {
        updateSelectedImage { $0.adjustments.exposure = exposure }
    }

    public func setSelectedImageTemperature(_ temperature: Double) {
        updateSelectedImage { $0.adjustments.temperature = temperature }
    }

    public func setSelectedImageTint(_ tint: Double) {
        updateSelectedImage { $0.adjustments.tint = tint }
    }

    public func setSelectedStackLayout(_ layout: StackLayoutData?) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.setStackLayout(layout, for: selectedNodeID)
        objectWillChange.send()
    }

    public func addOrNestStackLayout() {
        if selection.selectedNodeIDs.count > 1 {
            addStackAroundSelection()
            return
        }
        guard let selectedNodeID = selection.primaryNodeID,
              let selectedNode = dispatcher.document.node(with: selectedNodeID) else { return }

        if selectedNode.stackLayout == nil {
            guard selectedNode.nodePayload.isLayoutContainer || selectedNode.children.isEmpty else {
                return
            }
            if selectedNode.nodePayload.isLayoutContainer || !selectedNode.children.isEmpty {
                setSelectedStackLayout(StackLayoutData())
                return
            }

            guard let location = dispatcher.document.index().location(for: selectedNodeID) else { return }
            let wrapper = DesignNode(
                name: "Stack",
                parentID: location.parentID,
                bounds: selectedNode.bounds,
                nodePayload: .group(.init()),
                stackLayout: StackLayoutData()
            )
            let commands: [any EditorCommand] = [
                CreateNodeCommand(pageID: selectedPageID, parentID: location.parentID, index: location.path.last, node: wrapper),
                MoveNodeCommand(
                    nodeID: selectedNodeID,
                    destination: NodePlacement(pageID: selectedPageID, parentID: wrapper.id, index: 0)
                )
            ]
            try? dispatcher.execute(commands, transactionName: "Add Stack")
            replaceSelection(with: wrapper.id)
            objectWillChange.send()
            return
        }

        let wrapper = DesignNode(
            name: "Stack",
            bounds: selectedNode.bounds,
            nodePayload: .group(.init()),
            stackLayout: StackLayoutData(axis: selectedNode.stackLayout?.axis ?? .vertical)
        )

        let childIDs = selectedNode.children.map(\.id)
        let commands: [any EditorCommand] = [
            CreateNodeCommand(pageID: selectedPageID, parentID: selectedNodeID, index: 0, node: wrapper)
        ] + childIDs.enumerated().map { index, nodeID in
            MoveNodeCommand(
                nodeID: nodeID,
                destination: NodePlacement(pageID: selectedPageID, parentID: wrapper.id, index: index)
            )
        }

        try? dispatcher.execute(commands, transactionName: "Nest Stack")
        replaceSelection(with: wrapper.id)
        objectWillChange.send()
    }

    private func addStackAroundSelection() {
        let selectedIDs = selection.selectedNodeIDs
        guard selectedIDs.count > 1,
              let firstID = selectedIDs.first,
              let first = dispatcher.document.node(with: firstID),
              let parentID = first.parentID,
              selectedIDs.allSatisfy({ dispatcher.document.node(with: $0)?.parentID == parentID }) else { return }
        let pageID = selectedPageID

        let selectedNodes = selectedIDs.compactMap { dispatcher.document.node(with: $0) }
        guard selectedNodes.count == selectedIDs.count else { return }
        let union = selectedNodes.dropFirst().reduce(first.bounds) { $0.union($1.bounds) }
        let index = dispatcher.document.index()
        let indices = selectedIDs.compactMap { index.location(for: $0)?.path.last }
        guard let insertionIndex = indices.min() else { return }
        let wrapper = DesignNode(
            name: "Stack",
            parentID: parentID,
            bounds: union,
            nodePayload: .group(.init()),
            stackLayout: StackLayoutData()
        )
        let commands: [any EditorCommand] = [
            CreateNodeCommand(pageID: pageID, parentID: parentID, index: insertionIndex, node: wrapper)
        ] + selectedIDs.enumerated().map { index, nodeID in
            MoveNodeCommand(
                nodeID: nodeID,
                destination: NodePlacement(pageID: pageID, parentID: wrapper.id, index: index)
            )
        }
        try? dispatcher.execute(commands, transactionName: "Add Stack")
        replaceSelection(with: wrapper.id)
        objectWillChange.send()
    }

    public func updateSelectedStackLayout(_ body: (inout StackLayoutData) -> Void) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              var stackLayout = node.stackLayout else { return }
        body(&stackLayout)
        try? dispatcher.setStackLayout(stackLayout, for: selectedNodeID)
        objectWillChange.send()
    }

    public func reverseSelectedStackItems() {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.reverseStackItems(for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedStackItemIgnoresLayout(_ ignores: Bool) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.setStackItemPreferences(ignoresStackLayout: ignores, for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedStackItemPreservesSpaceWhenHidden(_ preserves: Bool) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.setStackItemPreferences(preservesSpaceWhenHidden: preserves, for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedStackItemAlignment(_ alignment: StackAlignment?) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.setStackItemPreferences(stackAlignmentOverride: alignment, for: selectedNodeID)
        objectWillChange.send()
    }

    public func clearSelectedStackLayout() {
        setSelectedStackLayout(nil)
    }

    public func setSelectedFill(_ fills: [FillStyle]) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.setFill(fills, for: selectedNodeID)
        objectWillChange.send()
    }

    public func selectedFill() -> FillStyle? {
        guard let selectedNodeID = selection.primaryNodeID else { return nil }
        return dispatcher.document.node(with: selectedNodeID)?.fills.first
    }

    public func setSelectedFillEnabled(_ isEnabled: Bool) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }

        if isEnabled {
            if node.fills.isEmpty {
                try? dispatcher.setFill([FillStyle()], for: selectedNodeID)
                objectWillChange.send()
            }
        } else if !node.fills.isEmpty {
            try? dispatcher.setFill([], for: selectedNodeID)
            objectWillChange.send()
        }
    }

    public func addSelectedFill() {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }
        let nextFill = node.fills.last ?? FillStyle()
        try? dispatcher.setFill(node.fills + [nextFill], for: selectedNodeID)
        objectWillChange.send()
    }

    public func removeSelectedFill(at index: Int) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              node.fills.indices.contains(index) else { return }
        var fills = node.fills
        fills.remove(at: index)
        try? dispatcher.setFill(fills, for: selectedNodeID)
        objectWillChange.send()
    }

    public func updateSelectedFill(_ body: (inout FillStyle) -> Void) {
        updateSelectedFill(at: 0, body)
    }

    public func updateSelectedFill(at index: Int, _ body: (inout FillStyle) -> Void) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }

        var fills = node.fills
        if fills.isEmpty {
            fills = [FillStyle()]
        }
        guard fills.indices.contains(index) else { return }
        body(&fills[index])
        try? dispatcher.setFill(fills, for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedFillColor(_ color: ColorValue) {
        updateSelectedFill {
            $0.color = color
            $0.colorVariableID = nil
        }
    }

    public func setSelectedFillOpacity(_ opacity: Double) {
        updateSelectedFill { $0.opacity = min(max(opacity, 0), 1) }
    }

    public func setSelectedFillEnabled(at index: Int, enabled: Bool) {
        updateSelectedFill(at: index) { $0.enabled = enabled }
    }

    public func setSelectedFillColor(at index: Int, color: ColorValue) {
        updateSelectedFill(at: index) {
            $0.color = color
            $0.colorVariableID = nil
        }
    }

    public func setSelectedFillOpacity(at index: Int, opacity: Double) {
        updateSelectedFill(at: index) { $0.opacity = min(max(opacity, 0), 1) }
    }

    public func setSelectedFillKind(at index: Int, kind: FillKind) {
        updateSelectedFill(at: index) { fill in
            fill.kind = kind
            if kind != .image {
                fill.pattern.image = nil
            }
        }
    }

    public var colorVariables: [ColorVariable] {
        document.documentSettings.colorVariables
    }

    public func bindSelectedFillColor(at index: Int, to variable: ColorVariable) {
        updateSelectedFill(at: index) { fill in
            fill.colorVariableID = variable.id
            fill.color = variable.color
        }
    }

    public func unbindSelectedFillColor(at index: Int) {
        updateSelectedFill(at: index) { $0.colorVariableID = nil }
    }

    public func bindSelectedGradientStopColor(fillIndex: Int, stopIndex: Int, to variable: ColorVariable) {
        updateSelectedFill(at: fillIndex) { fill in
            guard fill.gradient.stops.indices.contains(stopIndex) else { return }
            fill.gradient.stops[stopIndex].color = variable.color
            fill.gradient.stops[stopIndex].colorVariableID = variable.id
        }
    }

    public func unbindSelectedGradientStopColor(fillIndex: Int, stopIndex: Int) {
        updateSelectedFill(at: fillIndex) { fill in
            guard fill.gradient.stops.indices.contains(stopIndex) else { return }
            fill.gradient.stops[stopIndex].colorVariableID = nil
        }
    }

    public func createColorVariable(name: String, color: ColorValue) -> ColorVariable? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }
        let variable = ColorVariable(name: trimmedName, color: color)
        var settings = document.documentSettings
        settings.colorVariables.append(variable)
        try? dispatcher.setDocumentSettings(settings)
        objectWillChange.send()
        return variable
    }

    public func updateColorVariable(_ variable: ColorVariable) {
        var settings = document.documentSettings
        guard let index = settings.colorVariables.firstIndex(where: { $0.id == variable.id }) else { return }
        settings.colorVariables[index] = variable
        try? dispatcher.setDocumentSettings(settings)
        objectWillChange.send()
    }

    public func deleteColorVariable(id: ColorVariableID) {
        try? dispatcher.deleteColorVariable(id: id)
        objectWillChange.send()
    }

    public func setSelectedGradientAngle(at index: Int, angle: Double) {
        updateSelectedFill(at: index) { $0.gradient.angle = angle }
    }

    public func setSelectedGradientCenterX(at index: Int, centerX: Double) {
        updateSelectedFill(at: index) { $0.gradient.centerX = min(max(centerX, 0), 1) }
    }

    public func setSelectedGradientCenterY(at index: Int, centerY: Double) {
        updateSelectedFill(at: index) { $0.gradient.centerY = min(max(centerY, 0), 1) }
    }

    public func setSelectedGradientRadius(at index: Int, radius: Double) {
        updateSelectedFill(at: index) { $0.gradient.radius = min(max(radius, 0.05), 2) }
    }

    public func toggleRadialGradientEditing() {
        guard let nodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: nodeID),
              node.fills.contains(where: { $0.enabled && $0.kind == .radialGradient }) else {
            radialGradientEditingNodeID = nil
            return
        }
        radialGradientEditingNodeID = radialGradientEditingNodeID == nodeID ? nil : nodeID
    }

    public func addSelectedGradientStop(at index: Int) {
        updateSelectedFill(at: index) { fill in
            let nextPosition = fill.gradient.stops.last.map { min($0.position + 0.2, 1) } ?? 1
            fill.gradient.stops.append(.init(color: fill.color, position: nextPosition))
            fill.gradient.stops.sort { $0.position < $1.position }
        }
    }

    public func removeSelectedGradientStop(fillIndex: Int, stopIndex: Int) {
        updateSelectedFill(at: fillIndex) { fill in
            guard fill.gradient.stops.count > 2,
                  fill.gradient.stops.indices.contains(stopIndex) else { return }
            fill.gradient.stops.remove(at: stopIndex)
        }
    }

    public func setSelectedGradientStopColor(fillIndex: Int, stopIndex: Int, color: ColorValue) {
        updateSelectedFill(at: fillIndex) { fill in
            guard fill.gradient.stops.indices.contains(stopIndex) else { return }
            fill.gradient.stops[stopIndex].color = color
            fill.gradient.stops[stopIndex].colorVariableID = nil
        }
    }

    public func setSelectedGradientStopOpacity(fillIndex: Int, stopIndex: Int, opacity: Double) {
        updateSelectedFill(at: fillIndex) { fill in
            guard fill.gradient.stops.indices.contains(stopIndex) else { return }
            fill.gradient.stops[stopIndex].opacity = min(max(opacity, 0), 1)
        }
    }

    public func setSelectedGradientStopPosition(fillIndex: Int, stopIndex: Int, position: Double) {
        updateSelectedFill(at: fillIndex) { fill in
            guard fill.gradient.stops.indices.contains(stopIndex) else { return }
            fill.gradient.stops[stopIndex].position = min(max(position, 0), 1)
            fill.gradient.stops.sort { $0.position < $1.position }
        }
    }

    public func reverseSelectedGradientStops(at index: Int) {
        updateSelectedFill(at: index) { fill in
            fill.gradient.stops = fill.gradient.stops
                .map { .init(color: $0.color, colorVariableID: $0.colorVariableID, opacity: $0.opacity, position: 1 - $0.position) }
                .sorted { $0.position < $1.position }
        }
    }

    public func setSelectedPatternKind(at index: Int, kind: PatternFillKind) {
        updateSelectedFill(at: index) { $0.pattern.kind = kind }
    }

    public func setSelectedPatternForegroundColor(at index: Int, color: ColorValue) {
        updateSelectedFill(at: index) { $0.pattern.foregroundColor = color }
    }

    public func setSelectedPatternBackgroundColor(at index: Int, color: ColorValue) {
        updateSelectedFill(at: index) { $0.pattern.backgroundColor = color }
    }

    public func setSelectedPatternScale(at index: Int, scale: Double) {
        updateSelectedFill(at: index) { $0.pattern.scale = min(max(scale, 2), 240) }
    }

    public func setSelectedPatternAngle(at index: Int, angle: Double) {
        updateSelectedFill(at: index) { $0.pattern.angle = angle }
    }

    public func selectedRectangle() -> RectangleData? {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              case .rectangle(let rectangle) = node.nodePayload else { return nil }
        return rectangle
    }

    private func updateSelectedRectangle(_ body: (inout RectangleData) -> Void) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              case .rectangle(var rectangle) = node.nodePayload else { return }
        body(&rectangle)
        synchronizeRectangleCornerPoints(&rectangle)
        try? dispatcher.setRectangle(rectangle, for: selectedNodeID)
        objectWillChange.send()
    }

    /// Sketch keeps corner values on the source curve points even when the
    /// layer class is Rectangle. Keep that point data and the inspector model
    /// in lockstep; otherwise editing appears to succeed but the renderer
    /// continues using the stale imported radii.
    private func synchronizeRectangleCornerPoints(_ rectangle: inout RectangleData) {
        guard var customPath = rectangle.customPath,
              customPath.contours.count == 1,
              customPath.contours[0].points.count == 4 else { return }
        var points = customPath.contours[0].points
        let radii: [Double]
        if rectangle.cornerMode == .uniform {
            radii = Array(repeating: rectangle.cornerRadius, count: 4)
        } else {
            radii = [
                rectangle.cornerRadii.topLeft,
                rectangle.cornerRadii.topRight,
                rectangle.cornerRadii.bottomRight,
                rectangle.cornerRadii.bottomLeft
            ]
        }
        for index in points.indices {
            points[index].cornerRadius = radii[index]
        }
        customPath.contours[0].points = points
        customPath.pointRadiusBehaviour = rectangle.pointRadiusBehaviour
        rectangle.customPath = customPath
    }

    public func setSelectedRectangleCornerStyle(_ style: RectangleData.CornerStyle) {
        updateSelectedRectangle { $0.cornerStyle = style }
    }

    public func setSelectedRectangleCornerMode(_ mode: RectangleData.CornerMode) {
        updateSelectedRectangle { rectangle in
            if rectangle.cornerMode != mode, mode == .individual {
                let current = max(rectangle.cornerRadius, 0)
                rectangle.cornerRadii = .init(all: current)
            } else if rectangle.cornerMode != mode, mode == .uniform {
                rectangle.cornerRadius = [
                    rectangle.cornerRadius,
                    rectangle.cornerRadii.topLeft,
                    rectangle.cornerRadii.topRight,
                    rectangle.cornerRadii.bottomRight,
                    rectangle.cornerRadii.bottomLeft
                ].max() ?? rectangle.cornerRadius
            }
            rectangle.cornerMode = mode
        }
    }

    public func setSelectedRectangleCornerRadius(_ radius: Double) {
        updateSelectedRectangle {
            $0.cornerMode = .uniform
            $0.usesMaxCornerRadius = false
            $0.cornerRadius = max(radius, 0)
        }
    }

    public func selectedPath() -> PathData? {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              case .path(let path) = node.nodePayload else { return nil }
        return path
    }

    private func updateSelectedPathCorners(_ body: (inout PathData, inout PathCornerData) -> Void) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              case .path(var path) = node.nodePayload else { return }
        var corners = path.corners ?? PathCornerData()
        body(&path, &corners)
        path.corners = corners
        try? dispatcher.setPath(path, for: selectedNodeID)
        objectWillChange.send()
    }

    /// Sketch's Style.CornerStyle raw values: Auto -1, Rounded 0, Smooth 1,
    /// Angled 2, Inside Square 3, Inside Arc 4. Unknown values are preserved
    /// by the importer and are intentionally not offered as editable choices.
    public func setSelectedPathCornerStyle(_ style: Int) {
        updateSelectedPathCorners { path, corners in
            corners.style = style
            corners.concentric = style == -1
            path.contours = path.contours.map { contour in
                PathContour(points: contour.points.map { point in
                    var point = point
                    point.cornerStyle = style
                    return point
                })
            }
        }
    }

    public func setSelectedPathCornerRadius(_ radius: Double) {
        let radius = max(radius, 0)
        updateSelectedPathCorners { path, corners in
            // Sketch documents that assigning radii exits Auto and resets the
            // corner style to Rounded.
            corners.radii = [radius]
            corners.style = 0
            corners.concentric = false
            corners.usesMaximumRadius = false
            path.contours = path.contours.map { contour in
                PathContour(points: contour.points.map { point in
                    var point = point
                    point.cornerRadius = radius
                    point.cornerStyle = 0
                    return point
                })
            }
        }
    }

    public func setSelectedPathCornerSmoothing(_ smoothing: Double) {
        updateSelectedPathCorners { _, corners in
            corners.smoothing = min(max(smoothing, 0), 1)
        }
    }

    public func setSelectedPathUsesMaximumCornerRadius(_ usesMaximumRadius: Bool) {
        updateSelectedPathCorners { path, corners in
            corners.usesMaximumRadius = usesMaximumRadius
            let radii = usesMaximumRadius ? maximumCornerRadii(for: path) : []
            corners.radii = usesMaximumRadius ? radii : [0]
            corners.style = usesMaximumRadius ? 0 : corners.style
            corners.concentric = usesMaximumRadius ? false : corners.concentric
            var offset = 0
            path.contours = path.contours.map { contour in
                PathContour(points: contour.points.map { point in
                    defer { offset += 1 }
                    var point = point
                    point.cornerRadius = usesMaximumRadius && offset < radii.count ? radii[offset] : 0
                    if usesMaximumRadius { point.cornerStyle = 0 }
                    return point
                })
            }
        }
    }

    /// A Path's maximum corner is geometric, not based on its bounding box.
    /// At a vertex, the radius that reaches the nearer adjoining edge is
    /// `min(edge lengths) * tan(interior angle / 2)`. The renderer's existing
    /// corner-resolution pass proportionally reduces adjacent maxima when an
    /// edge is shared, matching Sketch's "maximum possible" constraint.
    private func maximumCornerRadii(for path: PathData) -> [Double] {
        path.contours.flatMap { contour in
            let points = contour.points
            guard points.count >= 3 else { return Array(repeating: 0.0, count: points.count) }
            return points.indices.map { index in
                let point = points[index]
                guard point.inHandle == nil, point.outHandle == nil else { return 0 }
                let previous = points[(index + points.count - 1) % points.count].position
                let current = point.position
                let next = points[(index + 1) % points.count].position
                let incomingLength = hypot(previous.x - current.x, previous.y - current.y)
                let outgoingLength = hypot(next.x - current.x, next.y - current.y)
                guard incomingLength > 0.0001, outgoingLength > 0.0001 else { return 0 }
                let incomingX = (previous.x - current.x) / incomingLength
                let incomingY = (previous.y - current.y) / incomingLength
                let outgoingX = (next.x - current.x) / outgoingLength
                let outgoingY = (next.y - current.y) / outgoingLength
                let angle = acos(min(max(incomingX * outgoingX + incomingY * outgoingY, -1), 1))
                return max(0, min(incomingLength, outgoingLength) * tan(angle * 0.5))
            }
        }
    }

    public func setSelectedRectangleCornerSmoothing(_ smoothing: Double) {
        updateSelectedRectangle { $0.cornerSmoothing = min(max(smoothing, 0), 1) }
    }

    public func setSelectedRectangleUsesMaxCornerRadius(_ usesMax: Bool) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              case .rectangle(var rectangle) = node.nodePayload else { return }

        // Sketch's point-radius representation uses 100 as the source
        // sentinel for “maximum corner”, even though the resolved geometric
        // radius is constrained by the current bounds. Do not replace that
        // serialized value with the current half-dimension: doing so makes a
        // resize/edit lose the Sketch value shown in the inspector.
        let maxRadius = rectangle.customPath != nil && rectangle.pointRadiusBehaviour != nil
            ? 100.0
            : max(0, min(node.bounds.size.width, node.bounds.size.height) * 0.5)
        rectangle.usesMaxCornerRadius = usesMax
        if rectangle.cornerMode == .uniform {
            rectangle.cornerRadius = usesMax ? maxRadius : 0
        } else {
            let value = usesMax ? maxRadius : 0
            rectangle.cornerRadii = RectangleData.CornerRadii(
                topLeft: value,
                topRight: value,
                bottomRight: value,
                bottomLeft: value
            )
        }
        synchronizeRectangleCornerPoints(&rectangle)
        try? dispatcher.setRectangle(rectangle, for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedRectangleCornerRadii(_ radii: RectangleData.CornerRadii) {
        updateSelectedRectangle {
            $0.cornerMode = .individual
            $0.usesMaxCornerRadius = false
            $0.cornerRadii = RectangleData.CornerRadii(
                topLeft: max(radii.topLeft, 0),
                topRight: max(radii.topRight, 0),
                bottomRight: max(radii.bottomRight, 0),
                bottomLeft: max(radii.bottomLeft, 0)
            )
        }
    }

    public func setSelectedRectangleCornerRadius(
        topLeft: Double? = nil,
        topRight: Double? = nil,
        bottomRight: Double? = nil,
        bottomLeft: Double? = nil
    ) {
        updateSelectedRectangle { rectangle in
            rectangle.cornerMode = .individual
            rectangle.usesMaxCornerRadius = false
            if let topLeft { rectangle.cornerRadii.topLeft = max(topLeft, 0) }
            if let topRight { rectangle.cornerRadii.topRight = max(topRight, 0) }
            if let bottomRight { rectangle.cornerRadii.bottomRight = max(bottomRight, 0) }
            if let bottomLeft { rectangle.cornerRadii.bottomLeft = max(bottomLeft, 0) }
        }
    }

    public func setSelectedStroke(_ strokes: [StrokeStyle]) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.setStroke(strokes, for: selectedNodeID)
        objectWillChange.send()
    }

    public func selectedStroke() -> StrokeStyle? {
        guard let selectedNodeID = selection.primaryNodeID else { return nil }
        return dispatcher.document.node(with: selectedNodeID)?.strokes.first
    }

    public func setSelectedStrokeEnabled(_ isEnabled: Bool) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }

        if isEnabled {
            if node.strokes.isEmpty {
                try? dispatcher.setStroke([StrokeStyle()], for: selectedNodeID)
                objectWillChange.send()
            }
        } else if !node.strokes.isEmpty {
            try? dispatcher.setStroke([], for: selectedNodeID)
            objectWillChange.send()
        }
    }

    public func addSelectedStroke() {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }
        let nextStroke = node.strokes.last ?? StrokeStyle()
        try? dispatcher.setStroke(node.strokes + [nextStroke], for: selectedNodeID)
        objectWillChange.send()
    }

    public func removeSelectedStroke(at index: Int) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              node.strokes.indices.contains(index) else { return }
        var strokes = node.strokes
        strokes.remove(at: index)
        try? dispatcher.setStroke(strokes, for: selectedNodeID)
        objectWillChange.send()
    }

    public func updateSelectedStroke(_ body: (inout StrokeStyle) -> Void) {
        updateSelectedStroke(at: 0, body)
    }

    public func updateSelectedStroke(at index: Int, _ body: (inout StrokeStyle) -> Void) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }

        var strokes = node.strokes
        if strokes.isEmpty {
            strokes = [StrokeStyle()]
        }
        guard strokes.indices.contains(index) else { return }
        body(&strokes[index])
        try? dispatcher.setStroke(strokes, for: selectedNodeID)
        objectWillChange.send()
    }

    private func updateSelectedStrokeEnsuringVisibleDefault(_ body: (inout StrokeStyle) -> Void) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }

        var strokes = node.strokes
        if strokes.isEmpty {
            strokes = [StrokeStyle(width: 2)]
        }
        guard strokes.indices.contains(0) else { return }
        strokes[0].enabled = true
        if strokes[0].width <= 0 {
            strokes[0].width = 2
        }
        body(&strokes[0])
        try? dispatcher.setStroke(strokes, for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedStrokeColor(_ color: ColorValue) {
        updateSelectedStroke {
            $0.color = color
            $0.colorVariableID = nil
        }
    }

    public func setSelectedStrokeColor(at index: Int, color: ColorValue) {
        updateSelectedStroke(at: index) {
            $0.color = color
            $0.colorVariableID = nil
        }
    }

    public func bindSelectedStrokeColor(at index: Int, to variable: ColorVariable) {
        updateSelectedStroke(at: index) {
            $0.color = variable.color
            $0.colorVariableID = variable.id
        }
    }

    public func unbindSelectedStrokeColor(at index: Int) {
        updateSelectedStroke(at: index) { $0.colorVariableID = nil }
    }

    public func setSelectedStrokeOpacity(at index: Int, opacity: Double) {
        updateSelectedStroke(at: index) { $0.opacity = min(max(opacity, 0), 1) }
    }

    public func setSelectedStrokeBlendMode(at index: Int, blendMode: String) {
        updateSelectedStroke(at: index) { $0.blendMode = blendMode }
    }

    public func setSelectedStrokeEnabled(at index: Int, enabled: Bool) {
        updateSelectedStroke(at: index) { $0.enabled = enabled }
    }

    public func setSelectedStrokeWidth(_ width: Double) {
        updateSelectedStroke { $0.width = max(width, 0) }
    }

    public func setSelectedStrokeWidth(at index: Int, width: Double) {
        updateSelectedStroke(at: index) { $0.width = max(width, 0) }
    }

    public func setSelectedStrokePosition(_ position: StrokeStyle.StrokePosition) {
        updateSelectedStroke { $0.position = position }
    }

    public func setSelectedStrokePosition(at index: Int, position: StrokeStyle.StrokePosition) {
        updateSelectedStroke(at: index) { $0.position = position }
    }

    public func setSelectedStrokeLineCap(_ lineCap: StrokeStyle.StrokeLineCap) {
        updateSelectedStrokeEnsuringVisibleDefault { $0.lineCap = lineCap }
    }

    public func setSelectedStrokeLineJoin(_ lineJoin: StrokeStyle.StrokeLineJoin) {
        updateSelectedStrokeEnsuringVisibleDefault { $0.lineJoin = lineJoin }
    }

    public func setSelectedStrokeDashLength(_ dashLength: Double) {
        updateSelectedStroke { stroke in
            let sanitized = max(dashLength, 0)
            stroke.dashLength = sanitized
            if stroke.gapMatchesDash {
                stroke.gapLength = sanitized
            }
        }
    }

    public func setSelectedStrokeGapLength(_ gapLength: Double) {
        updateSelectedStroke { stroke in
            stroke.gapMatchesDash = false
            stroke.gapLength = max(gapLength, 0)
        }
    }

    public func setSelectedStrokeGapLinked(_ linked: Bool) {
        updateSelectedStroke { stroke in
            stroke.gapMatchesDash = linked
            if linked {
                stroke.gapLength = stroke.dashLength
            }
        }
    }

    public func setSelectedStrokeDashCentered(_ centered: Bool) {
        updateSelectedStroke { $0.centerDashOnCorners = centered }
    }

    public func setSelectedStrokeStartArrowhead(_ arrowhead: StrokeStyle.StrokeArrowheadStyle) {
        updateSelectedStrokeEnsuringVisibleDefault { $0.startArrowhead = arrowhead }
    }

    public func setSelectedStrokeEndArrowhead(_ arrowhead: StrokeStyle.StrokeArrowheadStyle) {
        updateSelectedStrokeEnsuringVisibleDefault { $0.endArrowhead = arrowhead }
    }

    public func setSelectedPolygonSides(_ sides: Double) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }
        guard case .path(let path) = node.nodePayload, path.intent == .polygon else { return }

        let nextSides = max(Int(sides.rounded()), 3)
        let nextPath = polygonPathData(in: node.bounds.normalized, sides: nextSides)
        var updatedPath = nextPath
        updatedPath.polygonSides = nextSides
        try? dispatcher.setPath(updatedPath, for: selectedNodeID)
        objectWillChange.send()
    }

    public func selectedEffects(of kind: EffectStyle.Kind) -> [EffectStyle] {
        guard let selectedNodeID = selection.primaryNodeID else { return [] }
        return dispatcher.document.node(with: selectedNodeID)?.effects.filter { $0.kind == kind } ?? []
    }

    public func addSelectedEffect(_ kind: EffectStyle.Kind) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        guard let node = dispatcher.document.node(with: selectedNodeID) else { return }
        var effects = node.effects
        effects.append(EffectStyle(kind: kind))
        try? dispatcher.setEffects(effects, for: selectedNodeID)
        objectWillChange.send()
    }

    public func removeSelectedEffect(of kind: EffectStyle.Kind, at index: Int = 0) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }

        var effects = node.effects
        let matchingIndexes = effects.indices.filter { effects[$0].kind == kind }
        guard matchingIndexes.indices.contains(index) else { return }
        effects.remove(at: matchingIndexes[index])
        try? dispatcher.setEffects(effects, for: selectedNodeID)
        objectWillChange.send()
    }

    public func selectedEffect(of kind: EffectStyle.Kind, at index: Int = 0) -> EffectStyle? {
        let effects = selectedEffects(of: kind)
        return effects.indices.contains(index) ? effects[index] : nil
    }

    public func replaceSelectedEffect(_ effect: EffectStyle, of kind: EffectStyle.Kind, at index: Int = 0) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }

        var effects = node.effects
        let matchingIndexes = effects.indices.filter { effects[$0].kind == kind }
        if matchingIndexes.indices.contains(index) {
            effects[matchingIndexes[index]] = effect
        } else {
            effects.append(effect)
        }
        try? dispatcher.setEffects(effects, for: selectedNodeID)
        objectWillChange.send()
    }

    public func updateSelectedEffect(of kind: EffectStyle.Kind, at index: Int = 0, _ body: (inout EffectStyle) -> Void) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }

        var effects = node.effects
        let matchingIndexes = effects.indices.filter { effects[$0].kind == kind }
        if matchingIndexes.indices.contains(index) {
            body(&effects[matchingIndexes[index]])
        } else {
            var effect = EffectStyle(kind: kind)
            body(&effect)
            effects.append(effect)
        }
        try? dispatcher.setEffects(effects, for: selectedNodeID)
        objectWillChange.send()
    }

    public func setSelectedEffectEnabled(of kind: EffectStyle.Kind, at index: Int = 0, enabled: Bool) {
        updateSelectedEffect(of: kind, at: index) { $0.enabled = enabled }
    }

    public func setSelectedEffectColor(of kind: EffectStyle.Kind, at index: Int, color: ColorValue) {
        updateSelectedEffect(of: kind, at: index) {
            $0.color = color
            $0.colorVariableID = nil
        }
    }

    public func bindSelectedEffectColor(of kind: EffectStyle.Kind, at index: Int, to variable: ColorVariable) {
        updateSelectedEffect(of: kind, at: index) {
            $0.color = variable.color
            $0.colorVariableID = variable.id
        }
    }

    public func unbindSelectedEffectColor(of kind: EffectStyle.Kind, at index: Int) {
        updateSelectedEffect(of: kind, at: index) { $0.colorVariableID = nil }
    }

    public func addSelectedExportSetting() {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }

        var exportSettings = node.exportSettings
        exportSettings.append(.init())
        try? dispatcher.setExportSettings(exportSettings, for: selectedNodeID)
        objectWillChange.send()
    }

    public func removeSelectedExportSetting(at index: Int) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              node.exportSettings.indices.contains(index) else { return }

        var exportSettings = node.exportSettings
        exportSettings.remove(at: index)
        try? dispatcher.setExportSettings(exportSettings, for: selectedNodeID)
        objectWillChange.send()
    }

    public func updateSelectedExportSetting(at index: Int, _ body: (inout ExportSetting) -> Void) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID) else { return }

        var exportSettings = node.exportSettings
        if exportSettings.indices.contains(index) {
            body(&exportSettings[index])
        } else {
            var setting = ExportSetting()
            body(&setting)
            exportSettings.append(setting)
        }
        try? dispatcher.setExportSettings(exportSettings, for: selectedNodeID)
        objectWillChange.send()
    }

    public func exportSelectedExportSetting(at index: Int) {
        guard let selectedNodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: selectedNodeID),
              node.exportSettings.indices.contains(index) else { return }
        let setting = node.exportSettings[index]
        guard setting.enabled else { return }
        exportSelectedNodeHandler?(setting)
    }

    public func convertSelectedNodeToPath() {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.convertToPath(selectedNodeID)
        objectWillChange.send()
    }

    public func setPathBooleanOperation(_ operation: SketchBooleanOperation, for nodeID: NodeID) {
        guard let node = dispatcher.document.node(with: nodeID) else { return }
        let supportsBooleanOperation: Bool
        switch node.nodePayload {
        case .path:
            supportsBooleanOperation = true
        case .rectangle(let rectangle):
            supportsBooleanOperation = rectangle.customPath != nil
        case .ellipse:
            supportsBooleanOperation = true
        default:
            supportsBooleanOperation = false
        }
        guard supportsBooleanOperation else { return }
        try? dispatcher.setPathBooleanOperation(operation, for: nodeID)
        objectWillChange.send()
    }

    public func applyBooleanOperation(_ operation: SketchBooleanOperation) {
        guard canApplyBooleanOperation(operation) else { return }
        let resultID = NodeID()
        try? dispatcher.applyBooleanOperation(operation, to: selection.selectedNodeIDs, resultID: resultID)
        selectNodeInDocument(resultID)
        objectWillChange.send()
    }

    public func canApplyBooleanOperation(_ operation: SketchBooleanOperation = .union) -> Bool {
        let selectedIDs = selection.selectedNodeIDs
        guard selectedIDs.count >= 2 else { return false }
        let index = dispatcher.document.index()
        let locations = selectedIDs.compactMap { index.location(for: $0) }
        guard locations.count == selectedIDs.count,
              let first = locations.first,
              locations.allSatisfy({ $0.pageID == first.pageID && $0.parentID == first.parentID }) else {
            return false
        }
        return selectedIDs.allSatisfy { nodeID in
            guard let node = dispatcher.document.node(with: nodeID) else { return false }
            return Self.supportsBooleanOperation(node, for: operation)
        }
    }

    public func flattenSelectionToPaths() {
        let commands: [any EditorCommand] = selection.selectedNodeIDs.compactMap { nodeID in
            guard let node = dispatcher.document.node(with: nodeID),
                  Self.supportsPathFlattening(node) else {
                return nil
            }
            return ConvertToPathCommand(nodeID: nodeID) as any EditorCommand
        }
        guard commands.isEmpty == false else { return }
        try? dispatcher.execute(commands, transactionName: "Flatten")
        objectWillChange.send()
    }

    public func canFlattenSelectionToPaths() -> Bool {
        selection.selectedNodeIDs.contains { nodeID in
            guard let node = dispatcher.document.node(with: nodeID) else { return false }
            return Self.supportsPathFlattening(node)
        }
    }

    public func setSelectedText(_ text: TextData) {
        guard let selectedNodeID = selection.primaryNodeID else { return }
        try? dispatcher.setText(text, for: selectedNodeID)
        objectWillChange.send()
    }

    public func beginTextEditing(nodeID: NodeID) {
        editingTextNodeID = nodeID
        selection.editingNodeID = nodeID
        if !selection.selectedNodeIDs.contains(nodeID) {
            setSelection([nodeID], primaryNodeID: nodeID)
        } else {
            objectWillChange.send()
        }
    }

    public func beginVectorEditing(nodeID: NodeID) {
        guard let node = dispatcher.document.node(with: nodeID) else { return }
        switch node.nodePayload {
        case .path(let path) where !path.points.isEmpty:
            break
        case .rectangle, .ellipse, .artboard, .section, .slice, .text, .image:
            // Any node supported by the existing conversion command can enter
            // vector editing through its serialized contour. Keep the
            // conversion in the command system so it remains undoable and
            // uses the same geometry as Flatten to Path.
            do {
                try dispatcher.convertToPath(nodeID)
            } catch {
                return
            }
        default:
            return
        }
        guard let converted = dispatcher.document.node(with: nodeID),
              case .path(let path) = converted.nodePayload,
              !path.points.isEmpty else { return }
        editingTextNodeID = nil
        isResizingSelection = false
        resizeHandle = nil
        selection.editingNodeID = nodeID
        selection.selectedPathPointIDs = []
        if !selection.selectedNodeIDs.contains(nodeID) {
            setSelection([nodeID], primaryNodeID: nodeID)
            selection.editingNodeID = nodeID
            selection.selectedPathPointIDs = []
        } else {
            objectWillChange.send()
        }
    }

    public func beginVectorEditingSelectedNode() {
        guard let nodeID = selection.primaryNodeID else { return }
        beginVectorEditing(nodeID: nodeID)
    }

    public func endVectorEditing() {
        if selection.editingNodeID != nil || !selection.selectedPathPointIDs.isEmpty {
            selection.editingNodeID = nil
            selection.selectedPathPointIDs = []
            objectWillChange.send()
        }
    }

    public func canBeginVectorEditingSelectedNode() -> Bool {
        guard let nodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: nodeID) else { return false }
        return canBeginVectorEditing(node)
    }

    private func canBeginVectorEditing(_ node: DesignNode) -> Bool {
        switch node.nodePayload {
        case .path(let path):
            return !path.points.isEmpty
        case .rectangle, .ellipse, .artboard, .section, .slice, .text, .image:
            return true
        default:
            return false
        }
    }

    public func isVectorEditingActive() -> Bool {
        guard let nodeID = selection.editingNodeID,
              editingTextNodeID == nil,
              let node = dispatcher.document.node(with: nodeID),
              case .path = node.nodePayload else { return false }
        return true
    }

    public func endTextEditing() {
        editingTextNodeID = nil
        if selection.editingNodeID != nil {
            selection.editingNodeID = nil
            objectWillChange.send()
        }
    }

    public func selectPage(_ pageID: NodeID) {
        guard document.page(with: pageID) != nil else { return }
        let selectionStart = DispatchTime.now().uptimeNanoseconds
        print("[PagePerf] selectPage begin page=\(pageID)")
        selectedPageID = pageID
        replaceSelection(with: nil)
        objectWillChange.send()
        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - selectionStart) / 1_000_000
        print("[PagePerf] selectPage end page=\(pageID) ms=\(String(format: "%.2f", elapsedMs))")
    }

    /// Navigate from a symbol instance to the explicitly serialized master.
    /// The target is identified by the Sketch symbolID, never by its display
    /// name or by the order of layers on the Symbols page.
    @discardableResult
    public func openSymbolMaster(symbolID: String, masterName: String? = nil) -> Bool {
        func findMaster(in nodes: [DesignNode]) -> DesignNode? {
            for node in nodes {
                if case .group(let group) = node.nodePayload {
                    // symbolMasterID is the authoritative source relation.
                    // Do not require the secondary presentation flag: older
                    // document archives may contain the ID but not that flag.
                    if group.symbolMasterID == symbolID
                        || (group.isSymbolMaster && group.symbolMasterID == nil && node.name == masterName) {
                        return node
                    }
                }
                if let match = findMaster(in: node.children) {
                    return match
                }
            }
            return nil
        }

        for page in dispatcher.document.pages {
            if let master = findMaster(in: page.rootLayers) {
                // Apply both values in one transition so the layer tree does
                // not render an empty selection between page and node changes.
                selectedPageID = page.id
                setSelection([master.id], primaryNodeID: master.id)
                objectWillChange.send()
                return true
            }
        }
        if let symbolMasterReloadHandler {
            return symbolMasterReloadHandler(symbolID, masterName)
        }
        return false
    }

    /// Restores an instance's expanded children from its serialized master.
    /// The relation is the symbolID stored in both nodes; no layer ordering or
    /// geometry heuristic participates in this operation.
    @discardableResult
    public func resetSelectedSymbolOverrides() -> Bool {
        guard let selected = selectedPrimaryNode(),
              case .symbolInstance = selected.nodePayload,
              let master = symbolMaster(for: selected) else {
            return false
        }

        var replacement = selected
        replacement.children = clonedSymbolChildren(
            master.children,
            from: master.bounds,
            to: selected.bounds,
            parentID: selected.id
        )
        do {
            try dispatcher.replaceNode(replacement)
            objectWillChange.send()
            return true
        } catch {
            return false
        }
    }

    /// Updates one serialized component property without replacing the
    /// instance's geometry or any unrelated override. Empty values remove the
    /// explicit override and return the property to its master default.
    @discardableResult
    public func setSelectedSymbolOverride(name: String, valueDescription: String) -> Bool {
        guard let selected = selectedPrimaryNode(),
              case .symbolInstance(var symbol) = selected.nodePayload else {
            return false
        }

        let trimmed = valueDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = symbol.overrides.firstIndex(where: { $0.overrideName == name }) {
            if trimmed.isEmpty {
                symbol.overrides.remove(at: index)
            } else {
                symbol.overrides[index].valueDescription = trimmed
            }
        } else if trimmed.isEmpty == false {
            symbol.overrides.append(.init(overrideName: name, valueDescription: trimmed))
        }

        var replacement = selected
        if let libraryName = symbol.sourceLibraryName,
           let definition = ComponentLibraryResolver.definition(
                libraryName: libraryName,
                sourceKey: symbol.symbolID
           ),
           let property = definition.properties.first(where: { $0.name == name }) {
            let targetNodeID = property.targetNodeID.flatMap { symbol.sourceNodeIDMap[$0] }
            replacement.children = applyingComponentProperty(
                property,
                value: trimmed.isEmpty ? property.defaultValue : trimmed,
                to: replacement.children,
                targetNodeID: targetNodeID,
                sourceNodeIDMap: symbol.sourceNodeIDMap,
                libraryName: libraryName
            )
        }
        replacement.nodePayload = .symbolInstance(symbol)
        do {
            try dispatcher.replaceNode(replacement)
            objectWillChange.send()
            return true
        } catch {
            return false
        }
    }

    /// Detaches the instance while preserving its current expanded artwork.
    /// Only the explicit symbol-instance payload is removed; visual properties
    /// and children remain unchanged and the operation is undoable.
    @discardableResult
    public func unbindSelectedSymbol() -> Bool {
        guard let selected = selectedPrimaryNode(),
              case .symbolInstance(let symbol) = selected.nodePayload else {
            return false
        }

        var replacement = selected
        replacement.nodePayload = .group(.init(
            cornerRadius: symbol.cornerRadius,
            cornerStyle: symbol.cornerStyle,
            cornerSmoothing: symbol.cornerSmoothing
        ))
        do {
            try dispatcher.replaceNode(replacement)
            objectWillChange.send()
            return true
        } catch {
            return false
        }
    }

    private func symbolMaster(for instance: DesignNode) -> DesignNode? {
        guard case .symbolInstance(let symbol) = instance.nodePayload else { return nil }
        func find(in nodes: [DesignNode]) -> DesignNode? {
            for node in nodes {
                if case .group(let group) = node.nodePayload,
                   group.symbolMasterID == symbol.symbolID {
                    return node
                }
                if let found = find(in: node.children) { return found }
            }
            return nil
        }
        for page in document.pages {
            if let master = find(in: page.rootLayers) { return master }
        }
        return nil
    }

    private func clonedSymbolChildren(
        _ children: [DesignNode],
        from sourceBounds: Rect2D,
        to destinationBounds: Rect2D,
        parentID: NodeID?
    ) -> [DesignNode] {
        let scaleX = sourceBounds.size.width > 0
            ? destinationBounds.size.width / sourceBounds.size.width
            : 1
        let scaleY = sourceBounds.size.height > 0
            ? destinationBounds.size.height / sourceBounds.size.height
            : 1

        func clone(_ node: DesignNode, parentID: NodeID?) -> DesignNode {
            var copy = node
            copy.id = NodeID()
            copy.parentID = parentID
            copy.bounds = Rect2D(
                origin: Point2D(
                    x: destinationBounds.origin.x + (node.bounds.origin.x - sourceBounds.origin.x) * scaleX,
                    y: destinationBounds.origin.y + (node.bounds.origin.y - sourceBounds.origin.y) * scaleY
                ),
                size: Size2D(
                    width: node.bounds.size.width * scaleX,
                    height: node.bounds.size.height * scaleY
                )
            )
            copy.children = node.children.map { clone($0, parentID: copy.id) }
            return copy
        }

        return children.map { clone($0, parentID: parentID) }
    }

    public func renamePage(_ pageID: NodeID, to newName: String) {
        try? dispatcher.renamePage(pageID, to: newName)
        objectWillChange.send()
    }

    public func deletePage(_ pageID: NodeID) {
        guard document.pages.count > 1 else { return }
        guard document.page(with: pageID) != nil else { return }

        let pages = document.pages
        guard let pageIndex = pages.firstIndex(where: { $0.id == pageID }) else { return }
        let fallbackPageID: NodeID = {
            if pageIndex > 0 {
                return pages[pageIndex - 1].id
            }
            return pages[1].id
        }()

        try? dispatcher.deletePage(pageID)
        if document.page(with: selectedPageID) == nil {
            selectedPageID = fallbackPageID
        }
        replaceSelection(with: nil)
        objectWillChange.send()
    }

    public func appendText(_ string: String) {
        guard let nodeID = editingTextNodeID,
              let node = dispatcher.document.node(with: nodeID),
              case .text(var text) = node.nodePayload else { return }
        text.content.append(string)
        try? dispatcher.setText(text, for: nodeID)
        objectWillChange.send()
    }

    public func insertNewlineInText() {
        appendText("\n")
    }

    public func deleteBackwardInText() {
        guard let nodeID = editingTextNodeID,
              let node = dispatcher.document.node(with: nodeID),
              case .text(var text) = node.nodePayload,
              !text.content.isEmpty else { return }
        text.content.removeLast()
        try? dispatcher.setText(text, for: nodeID)
        objectWillChange.send()
    }

    public func toggleVisibility(for nodeID: NodeID) {
        try? dispatcher.toggleVisibility(of: nodeID, inPage: selectedPageID)
        objectWillChange.send()
    }

    public func toggleLocked(for nodeID: NodeID) {
        try? dispatcher.toggleLocked(of: nodeID)
        objectWillChange.send()
    }

    public func deleteNode(_ nodeID: NodeID) {
        guard document.node(with: nodeID) != nil else { return }
        let wasSelected = selection.selectedNodeIDs.contains(nodeID) || selection.primaryNodeID == nodeID
        try? dispatcher.execute(DeleteNodeCommand(nodeID: nodeID))
        if wasSelected || selection.selectedNodeIDs.contains(where: { document.node(with: $0) == nil }) {
            replaceSelection(with: nil)
        }
        objectWillChange.send()
    }

    public func canGroupSelection() -> Bool {
        let nodes = selectedNodes()
        guard nodes.count >= 2 else { return false }
        let parentID = nodes.first?.parentID
        return nodes.allSatisfy { $0.parentID == parentID }
    }

    public func groupSelection() {
        guard canGroupSelection() else { return }
        let groupID = NodeID()
        try? dispatcher.execute(
            [GroupNodesCommand(nodeIDs: selection.selectedNodeIDs, groupID: groupID)],
            transactionName: "Group"
        )
        replaceSelection(with: groupID)
        objectWillChange.send()
    }

    public func canUngroupSelection() -> Bool {
        guard let node = selectedPrimaryNode(),
              case .group = node.nodePayload else {
            return false
        }
        return node.children.isEmpty == false
    }

    public func ungroupSelection() {
        guard let node = selectedPrimaryNode(),
              canUngroupSelection() else { return }
        let childIDs = node.children.map(\.id)
        try? dispatcher.execute([UngroupNodeCommand(groupID: node.id)], transactionName: "Ungroup")
        setSelection(childIDs, primaryNodeID: childIDs.last)
        objectWillChange.send()
    }

    public func canReorderSelection() -> Bool {
        let nodes = selectedNodes()
        guard nodes.isEmpty == false else { return false }
        let parentID = nodes.first?.parentID
        return nodes.allSatisfy { $0.parentID == parentID }
    }

    public func reorderSelection(_ operation: LayerOrderOperation) {
        guard canReorderSelection() else { return }
        let selectedIDs = selection.selectedNodeIDs
        try? dispatcher.execute(
            [ReorderSiblingNodesCommand(nodeIDs: selectedIDs, operation: operation)],
            transactionName: "Reorder Layers"
        )
        setSelection(selectedIDs, primaryNodeID: selection.primaryNodeID)
        objectWillChange.send()
    }

    private func reorderStackItemIfNeeded(at point: Point2D) -> Bool {
        guard selection.selectedNodeIDs.count == 1,
              let nodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: nodeID),
              let parentID = node.parentID,
              let parent = dispatcher.document.node(with: parentID),
              parent.stackLayout != nil,
              parent.children.count > 1 else { return false }
        let siblings = parent.children.filter { $0.id != nodeID && $0.ignoresStackLayout == false }
        let isVertical = parent.stackLayout?.axis == .vertical
        let target = siblings.first { sibling in
            let center = isVertical
                ? sibling.bounds.origin.y + sibling.bounds.size.height * 0.5
                : sibling.bounds.origin.x + sibling.bounds.size.width * 0.5
            return (isVertical ? point.y : point.x) < center
        } ?? siblings.last
        guard let target else { return false }
        try? dispatcher.execute(
            [ReorderSiblingNodesCommand(nodeIDs: [nodeID], operation: .moveBefore(target.id))],
            transactionName: "Reorder Stack Item"
        )
        return true
    }

    private func moveSelectedNodeIntoStackIfNeeded(at point: Point2D) -> Bool {
        guard selection.selectedNodeIDs.count == 1,
              let nodeID = selection.primaryNodeID,
              dispatcher.document.node(with: nodeID) != nil,
              let hit = hitCandidate(at: point) else { return false }

        let destinationStack: DesignNode?
        if hit.node.id != nodeID, hit.node.stackLayout != nil {
            destinationStack = hit.node
        } else if let parentID = hit.node.parentID,
                  let parent = dispatcher.document.node(with: parentID),
                  parent.stackLayout != nil,
                  parent.id != nodeID {
            destinationStack = parent
        } else {
            destinationStack = nil
        }
        guard let destinationStack,
              destinationStack.id != nodeID,
              isDescendant(destinationStack.id, of: nodeID) == false else { return false }

        let placement = NodePlacement(
            pageID: selectedPageID,
            parentID: destinationStack.id,
            index: destinationStack.children.count
        )
        do {
            try dispatcher.execute(
                [MoveNodeCommand(nodeID: nodeID, destination: placement)],
                transactionName: "Move Into Stack"
            )
            setSelection([nodeID], primaryNodeID: nodeID)
            return true
        } catch {
            return false
        }
    }

    private func computeStackDropGuide(at point: Point2D, movingNodeID: NodeID?) -> StackDropGuide? {
        guard let movingNodeID,
              selection.selectedNodeIDs.count == 1,
              let hit = hitCandidate(at: point) else { return nil }
        let stack: DesignNode?
        if hit.node.stackLayout != nil, hit.node.id != movingNodeID {
            stack = hit.node
        } else if let parentID = hit.node.parentID,
                  let parent = dispatcher.document.node(with: parentID),
                  parent.stackLayout != nil,
                  parent.id != movingNodeID {
            stack = parent
        } else {
            stack = nil
        }
        guard let stack, let layout = stack.stackLayout else { return nil }
        let items = stack.children.filter { $0.id != movingNodeID && $0.ignoresStackLayout == false && ($0.visibility || $0.preservesSpaceWhenHidden) }
        let mainPoint = layout.axis == .vertical ? point.y : point.x
        let target = items.first { item in
            let center = layout.axis == .vertical
                ? item.bounds.origin.y + item.bounds.size.height * 0.5
                : item.bounds.origin.x + item.bounds.size.width * 0.5
            return mainPoint < center
        }
        let line = target.map { layout.axis == .vertical ? $0.bounds.origin.y : $0.bounds.origin.x }
            ?? (layout.axis == .vertical ? stack.bounds.maxY : stack.bounds.maxX)
        if layout.axis == .vertical {
            return StackDropGuide(
                start: .init(x: stack.bounds.minX, y: line),
                end: .init(x: stack.bounds.maxX, y: line)
            )
        }
        return StackDropGuide(
            start: .init(x: line, y: stack.bounds.minY),
            end: .init(x: line, y: stack.bounds.maxY)
        )
    }

    private func moveSelectedNodeOutOfStackIfNeeded(at point: Point2D) -> Bool {
        guard selection.selectedNodeIDs.count == 1,
              let nodeID = selection.primaryNodeID,
              let node = dispatcher.document.node(with: nodeID),
              let stackID = node.parentID,
              let stack = dispatcher.document.node(with: stackID),
              stack.stackLayout != nil,
              stack.bounds.contains(point) == false else { return false }

        let destinationParentID = stack.parentID
        let destinationIndex: Int
        if let destinationParentID,
           let parent = dispatcher.document.node(with: destinationParentID),
           let stackIndex = parent.children.firstIndex(where: { $0.id == stackID }) {
            destinationIndex = stackIndex + 1
        } else if destinationParentID == nil,
                  let page = dispatcher.document.page(with: selectedPageID),
                  let stackIndex = page.rootLayers.firstIndex(where: { $0.id == stackID }) {
            destinationIndex = stackIndex + 1
        } else {
            return false
        }

        do {
            try dispatcher.execute(
                [MoveNodeCommand(
                    nodeID: nodeID,
                    destination: NodePlacement(
                        pageID: selectedPageID,
                        parentID: destinationParentID,
                        index: destinationIndex
                    )
                )],
                transactionName: "Move Out of Stack"
            )
            setSelection([nodeID], primaryNodeID: nodeID)
            return true
        } catch {
            return false
        }
    }

    private func isDescendant(_ candidateID: NodeID, of ancestorID: NodeID) -> Bool {
        var currentID: NodeID? = candidateID
        while let id = currentID {
            if id == ancestorID { return true }
            currentID = dispatcher.document.node(with: id)?.parentID
        }
        return false
    }

    public func selectedNodes() -> [DesignNode] {
        selection.selectedNodeIDs.compactMap { dispatcher.document.node(with: $0) }
    }

    public func selectedPrimaryNode() -> DesignNode? {
        if let primaryNodeID = selection.primaryNodeID,
           let node = dispatcher.document.node(with: primaryNodeID) {
            return node
        }
        let node = selectedNodes().first
        return node
    }

    private struct HitCandidate {
        var node: DesignNode
        var ancestry: [DesignNode]
    }

    private func invalidateHitTestCache() {
        hitTestCache = nil
        hitTestCachePageID = nil
    }

    private func currentNodesInZOrder() -> [HitCandidate] {
        if let hitTestCache,
           hitTestCachePageID == selectedPageID {
            return hitTestCache
        }
        let candidates = dispatcher.document.page(with: selectedPageID)?.rootLayers
            .flatMap { flattenNodes($0, ancestry: []) } ?? []
        hitTestCache = candidates
        hitTestCachePageID = selectedPageID
        return candidates
    }

    private func resetMarqueeState() {
        marqueeRect = nil
        marqueeStartPoint = nil
        marqueeBaseSelection = []
        marqueeAdditive = false
        marqueeCommandSelection = false
        marqueeOptionSelection = false
    }

    private func marqueeNodeIDs(in rect: Rect2D) -> Set<NodeID> {
        let normalizedRect = rect.normalized
        guard !normalizedRect.isEmpty else { return [] }
        let candidates = currentNodesInZOrder().filter { candidate in
            candidate.node.visibility && !candidate.node.locked
        }
        let containersAtStart: Set<NodeID> = {
            guard let start = marqueeStartPoint else { return [] }
            return Set(candidates.compactMap { candidate in
                let isContainer = candidate.node.nodePayload.isArtboardContainer
                    || candidate.node.nodePayload.isSectionContainer
                    || candidate.node.nodePayload.isSliceContainer
                    || !candidate.node.children.isEmpty
                guard isContainer,
                      transformedBounds(for: candidate.node, ancestry: candidate.ancestry).contains(start) else {
                    return nil
                }
                return candidate.node.id
            })
        }()

        let matching = candidates.filter { candidate in
            if !marqueeCommandSelection && containersAtStart.contains(candidate.node.id) {
                return false
            }
            let bounds = transformedBounds(for: candidate.node, ancestry: candidate.ancestry).normalized
            if marqueeOptionSelection {
                return normalizedRect.minX <= bounds.minX
                    && normalizedRect.minY <= bounds.minY
                    && normalizedRect.maxX >= bounds.maxX
                    && normalizedRect.maxY >= bounds.maxY
            }
            return bounds.maxX >= normalizedRect.minX
                && bounds.minX <= normalizedRect.maxX
                && bounds.maxY >= normalizedRect.minY
                && bounds.minY <= normalizedRect.maxY
        }
        let matchingIDs = Set(matching.map { $0.node.id })
        guard !marqueeCommandSelection else { return matchingIDs }

        return Set(matching.compactMap { candidate in
            candidate.ancestry.last(where: { matchingIDs.contains($0.id) }) == nil
                ? candidate.node.id
                : nil
        })
    }

    private func selectionBounds(from boundsByNodeID: [NodeID: Rect2D]) -> Rect2D? {
        boundsByNodeID.values.reduce(into: Optional<Rect2D>.none) { result, bounds in
            result = result.map { $0.union(bounds) } ?? bounds
        }
    }

    private func resizeHandle(at point: Point2D, in bounds: Rect2D, hitRadius: Double) -> LayoutResizeHandle? {
        let rect = bounds.normalized
        let handles: [(LayoutResizeHandle, Point2D)] = [
            (.topLeft, Point2D(x: rect.minX, y: rect.minY)),
            (.top, Point2D(x: rect.center.x, y: rect.minY)),
            (.topRight, Point2D(x: rect.maxX, y: rect.minY)),
            (.right, Point2D(x: rect.maxX, y: rect.center.y)),
            (.bottomRight, Point2D(x: rect.maxX, y: rect.maxY)),
            (.bottom, Point2D(x: rect.center.x, y: rect.maxY)),
            (.bottomLeft, Point2D(x: rect.minX, y: rect.maxY)),
            (.left, Point2D(x: rect.minX, y: rect.center.y))
        ]
        let hitRadiusSquared = hitRadius * hitRadius
        return handles.first { _, handlePoint in
            let dx = point.x - handlePoint.x
            let dy = point.y - handlePoint.y
            return dx * dx + dy * dy <= hitRadiusSquared
        }?.0
    }

    private func resizedBounds(_ bounds: Rect2D, by delta: Point2D, handle: LayoutResizeHandle) -> Rect2D {
        var rect = bounds.normalized
        switch handle {
        case .topLeft:
            rect.origin.x += delta.x
            rect.origin.y += delta.y
            rect.size.width -= delta.x
            rect.size.height -= delta.y
        case .top:
            rect.origin.y += delta.y
            rect.size.height -= delta.y
        case .topRight:
            rect.origin.y += delta.y
            rect.size.width += delta.x
            rect.size.height -= delta.y
        case .right:
            rect.size.width += delta.x
        case .bottomRight:
            rect.size.width += delta.x
            rect.size.height += delta.y
        case .bottom:
            rect.size.height += delta.y
        case .bottomLeft:
            rect.origin.x += delta.x
            rect.size.width -= delta.x
            rect.size.height += delta.y
        case .left:
            rect.origin.x += delta.x
            rect.size.width -= delta.x
        }
        rect.size.width = max(rect.size.width, 1)
        rect.size.height = max(rect.size.height, 1)
        return rect
    }

    private func alignmentReferenceBounds(excluding movingNodeIDs: Set<NodeID>) -> [Rect2D] {
        guard let primaryNodeID = selection.primaryNodeID,
              let primaryNode = dispatcher.document.node(with: primaryNodeID) else { return [] }

        let parentID = primaryNode.parentID
        let allSelectedHaveSameParent = selection.selectedNodeIDs.allSatisfy { nodeID in
            dispatcher.document.node(with: nodeID)?.parentID == parentID
        }
        guard allSelectedHaveSameParent else { return [] }

        if let parentID, let parentNode = dispatcher.document.node(with: parentID) {
            guard parentNode.stackLayout == nil else { return [] }
            return parentNode.children
                .filter { !movingNodeIDs.contains($0.id) }
                .map(\.bounds.normalized) + [parentNode.bounds.normalized]
        }

        return dispatcher.document.page(with: selectedPageID)?.rootLayers
            .filter { !movingNodeIDs.contains($0.id) }
            .map(\.bounds.normalized) ?? []
    }

    private func currentInsertionContainerID() -> NodeID? {
        if let selectedNodeID = selection.primaryNodeID,
           let node = dispatcher.document.node(with: selectedNodeID),
           (node.nodePayload.isArtboardContainer || node.nodePayload.isSectionContainer || node.stackLayout != nil) {
            return selectedNodeID
        }
        return nil
    }

    public func insertionContainerID() -> NodeID? {
        currentInsertionContainerID()
    }

    /// Inserts a reusable library component as an instance while retaining
    /// the source component key. The definition's children are cloned only
    /// for the editable instance subtree; the instance payload remains the
    /// authoritative library relationship.
    public func insertComponent(_ definition: ComponentDefinition, libraryName: String, at point: Point2D? = nil) {
        let root = definition.root
        let size = root.bounds.size
        let origin = componentInsertionOrigin(size: size, preferred: point)
        var sourceNodeIDMap: [NodeID: NodeID] = [:]
        let children = translatedFreshNodes(
            root.children,
            by: origin - root.bounds.origin,
            sourceNodeIDMap: &sourceNodeIDMap
        )
        let instance = DesignNode(
            name: definition.name,
            children: children,
            bounds: Rect2D(origin: origin, size: size),
            nodePayload: .symbolInstance(.init(
                symbolID: definition.sourceKey,
                masterAvailable: true,
                sourceLibraryName: libraryName,
                masterName: definition.name,
                sourceNodeIDMap: sourceNodeIDMap
            ))
        )
        try? dispatcher.execute(
            CreateNodeCommand(
                pageID: selectedPageID,
                parentID: currentInsertionContainerID(),
                node: instance
            )
        )
        replaceSelection(with: instance.id)
        objectWillChange.send()
    }

    private func componentInsertionOrigin(size: Size2D, preferred: Point2D?) -> Point2D {
        if let preferred {
            return Point2D(x: preferred.x - size.width / 2, y: preferred.y - size.height / 2)
        }
        if let selectedNodeID = selection.primaryNodeID,
           let selected = dispatcher.document.node(with: selectedNodeID),
           selected.nodePayload.isArtboardContainer {
            return Point2D(x: selected.bounds.center.x - size.width / 2, y: selected.bounds.center.y - size.height / 2)
        }
        if let artboard = dispatcher.document.page(with: selectedPageID)?.rootLayers.first(where: { $0.nodePayload.isArtboardContainer }) {
            return Point2D(x: artboard.bounds.center.x - size.width / 2, y: artboard.bounds.center.y - size.height / 2)
        }
        return .init(x: 0, y: 0)
    }

    private func translatedFreshNodes(_ nodes: [DesignNode], by delta: Point2D) -> [DesignNode] {
        nodes.map { node in
            var copy = node
            copy.id = NodeID()
            copy.parentID = nil
            copy.bounds.origin = copy.bounds.origin + delta
            if case .path(let path) = copy.nodePayload {
                copy.nodePayload = .path(translatedPathData(path, by: delta))
            }
            copy.children = translatedFreshNodes(copy.children, by: delta)
            return copy
        }
    }

    private func translatedFreshNodes(
        _ nodes: [DesignNode],
        by delta: Point2D,
        sourceNodeIDMap: inout [NodeID: NodeID]
    ) -> [DesignNode] {
        nodes.map { node in
            var copy = node
            let sourceID = node.id
            copy.id = NodeID()
            sourceNodeIDMap[sourceID] = copy.id
            copy.parentID = nil
            copy.bounds.origin = copy.bounds.origin + delta
            if case .path(let path) = copy.nodePayload {
                copy.nodePayload = .path(translatedPathData(path, by: delta))
            }
            copy.children = translatedFreshNodes(copy.children, by: delta, sourceNodeIDMap: &sourceNodeIDMap)
            return copy
        }
    }

    private func applyingComponentProperty(
        _ property: ComponentPropertyDefinition,
        value: String?,
        to nodes: [DesignNode],
        targetNodeID: NodeID?,
        sourceNodeIDMap: [NodeID: NodeID],
        libraryName: String
    ) -> [DesignNode] {
        nodes.map { node in
            var copy = node
            if targetNodeID == node.id {
                switch property.type {
                case .boolean:
                    if let value {
                        copy.visibility = value.lowercased() == "true"
                    }
                case .text:
                    if case .text(var text) = copy.nodePayload, let value {
                        text.content = value
                        copy.nodePayload = .text(text)
                    }
                case .instanceSwap, .variant, .slot:
                    if property.type == .instanceSwap,
                       let value,
                       let sourceKey = property.valueComponentSourceKeys[value],
                       let definition = ComponentLibraryResolver.definition(
                            libraryName: libraryName,
                            sourceKey: sourceKey
                       ) {
                        var nestedMap: [NodeID: NodeID] = [:]
                        copy.children = translatedFreshNodes(
                            definition.root.children,
                            by: copy.bounds.origin - definition.root.bounds.origin,
                            sourceNodeIDMap: &nestedMap
                        )
                        copy.nodePayload = .symbolInstance(.init(
                            symbolID: sourceKey,
                            masterAvailable: true,
                            sourceLibraryName: libraryName,
                            masterName: definition.name,
                            sourceNodeIDMap: nestedMap
                        ))
                    } else if property.type == .variant {
                        let selectedTargets = Set(
                            property.valueTargetNodeIDs[value ?? ""] ?? []
                        ).compactMap { sourceNodeIDMap[$0] }
                        let allTargets = Set(property.valueTargetNodeIDs.values.flatMap { $0 })
                            .compactMap { sourceNodeIDMap[$0] }
                        if allTargets.contains(node.id) {
                            copy.visibility = selectedTargets.contains(node.id)
                        }
                    }
                }
            }
            copy.children = applyingComponentProperty(
                property,
                value: value,
                to: copy.children,
                targetNodeID: targetNodeID,
                sourceNodeIDMap: sourceNodeIDMap,
                libraryName: libraryName
            )
            return copy
        }
    }

    private func applySelectedNodePlacement(_ bounds: Rect2D, transactionName: String) {
        guard let selectedNodeID = selection.primaryNodeID,
              dispatcher.document.node(with: selectedNodeID) != nil else { return }

        try? dispatcher.execute(
            [SetNodeBoundsCommand(nodeID: selectedNodeID, bounds: bounds)],
            transactionName: transactionName
        )
        objectWillChange.send()
    }

    private func moveSelectedNodeSubtree(by delta: Point2D, transactionName: String) {
        guard let selectedNodeID = selection.primaryNodeID,
              dispatcher.document.node(with: selectedNodeID) != nil else { return }

        try? dispatcher.execute(
            [TranslateNodeSubtreeCommand(nodeID: selectedNodeID, delta: delta)],
            transactionName: transactionName,
            applyLayout: false
        )
        objectWillChange.send()
    }

    public func updateResizingPreview(rootNodeID: NodeID, nextBounds: Rect2D, handle: LayoutResizeHandle) {
        guard isResizingSelection,
              let startBounds = dragStartBoundsByNodeID[rootNodeID],
              let root = dispatcher.document.node(with: rootNodeID) else { return }

        let referenceBounds = alignmentReferenceBounds(excluding: [rootNodeID])
        let resolution = AlignmentGuideEngine.resolveResize(
            startBounds: startBounds,
            proposedBounds: nextBounds,
            handle: handle,
            referenceBounds: referenceBounds,
            snapThreshold: alignmentSnapThreshold
        )
        activeAlignmentGuides = resolution.guides + AlignmentGuideEngine.resizeMeasurementGuides(bounds: resolution.bounds, handle: handle)
        activeAlignmentLockBounds = nil
        if root.nodePayload.isSectionContainer || root.nodePayload.isSliceContainer {
            pendingBoundsByNodeID = [rootNodeID: resolution.bounds]
        } else {
            var pending: [NodeID: Rect2D] = [:]
            var pendingPaths: [NodeID: PathData] = [:]
            captureResizedSubtree(
                node: root,
                startBounds: startBounds,
                nextBounds: resolution.bounds,
                into: &pending,
                pendingPaths: &pendingPaths
            )
            pendingBoundsByNodeID = pending
            pendingPathByNodeID = pendingPaths
        }
        objectWillChange.send()
    }

    private func resizedSubtreeCommands(
        rootNodeID: NodeID,
        startBounds: Rect2D,
        nextBounds: Rect2D
    ) -> [any EditorCommand] {
        guard let root = dispatcher.document.node(with: rootNodeID) else { return [] }
        var commands: [any EditorCommand] = []
        collectResizedSubtreeCommands(
            node: root,
            startBounds: startBounds,
            nextBounds: nextBounds,
            into: &commands
        )
        return commands
    }

    private func collectResizedSubtreeCommands(
        node: DesignNode,
        startBounds: Rect2D,
        nextBounds: Rect2D,
        into commands: inout [any EditorCommand]
    ) {
        if case .path(let path) = node.nodePayload {
            commands.append(SetPathCommand(nodeID: node.id, path: resizedPathData(path, startBounds: startBounds, nextBounds: nextBounds)))
        } else {
            commands.append(SetNodeBoundsCommand(nodeID: node.id, bounds: nextBounds))
        }

        let start = startBounds.normalized
        let next = nextBounds.normalized
        let scaleX = start.size.width > 0 ? next.size.width / start.size.width : 1
        let scaleY = start.size.height > 0 ? next.size.height / start.size.height : 1

        for child in node.children {
            let childStart = child.bounds.normalized
            let childWidth = child.layoutWidthSizing == .relative
                ? childStart.size.width * scaleX
                : childStart.size.width
            let childHeight = child.layoutHeightSizing == .relative
                ? childStart.size.height * scaleY
                : childStart.size.height
            let childOrigin = Point2D(
                x: next.minX + (childStart.minX - start.minX) * scaleX,
                y: next.minY + (childStart.minY - start.minY) * scaleY
            )
            let childNext = Rect2D(origin: childOrigin, size: .init(width: childWidth, height: childHeight))
            collectResizedSubtreeCommands(
                node: child,
                startBounds: childStart,
                nextBounds: childNext,
                into: &commands
            )
        }
    }

    private func captureResizedSubtree(
        node: DesignNode,
        startBounds: Rect2D,
        nextBounds: Rect2D,
        into pending: inout [NodeID: Rect2D],
        pendingPaths: inout [NodeID: PathData]
    ) {
        pending[node.id] = nextBounds
        if case .path(let path) = node.nodePayload {
            pendingPaths[node.id] = resizedPathData(path, startBounds: startBounds, nextBounds: nextBounds)
        }

        let start = startBounds.normalized
        let next = nextBounds.normalized
        let scaleX = start.size.width > 0 ? next.size.width / start.size.width : 1
        let scaleY = start.size.height > 0 ? next.size.height / start.size.height : 1

        for child in node.children {
            let childStart = child.bounds.normalized
            let childWidth = child.layoutWidthSizing == .relative
                ? childStart.size.width * scaleX
                : childStart.size.width
            let childHeight = child.layoutHeightSizing == .relative
                ? childStart.size.height * scaleY
                : childStart.size.height
            let childOrigin = Point2D(
                x: next.minX + (childStart.minX - start.minX) * scaleX,
                y: next.minY + (childStart.minY - start.minY) * scaleY
            )
            captureResizedSubtree(
                node: child,
                startBounds: childStart,
                nextBounds: Rect2D(origin: childOrigin, size: .init(width: childWidth, height: childHeight)),
                into: &pending,
                pendingPaths: &pendingPaths
            )
        }
    }

    private func resizedPathData(_ path: PathData, startBounds: Rect2D, nextBounds: Rect2D) -> PathData {
        let start = startBounds.normalized
        let next = nextBounds.normalized
        let scaleX = start.size.width > 0 ? next.size.width / start.size.width : 1
        let scaleY = start.size.height > 0 ? next.size.height / start.size.height : 1

        var updated = path
        updated.contours = path.contours.map { contour in
            PathContour(points: contour.points.map { point in
                PathPoint(
                    id: point.id,
                    position: Point2D(
                        x: next.minX + (point.position.x - start.minX) * scaleX,
                        y: next.minY + (point.position.y - start.minY) * scaleY
                    ),
                    inHandle: point.inHandle.map {
                        Point2D(
                            x: next.minX + ($0.x - start.minX) * scaleX,
                            y: next.minY + ($0.y - start.minY) * scaleY
                        )
                    },
                    outHandle: point.outHandle.map {
                        Point2D(
                            x: next.minX + ($0.x - start.minX) * scaleX,
                            y: next.minY + ($0.y - start.minY) * scaleY
                        )
                    },
                    cornerRadius: point.cornerRadius,
                    cornerStyle: point.cornerStyle,
                    curveMode: point.curveMode,
                    pointRadiusBehaviour: point.pointRadiusBehaviour
                )
            })
        }
        if var corners = updated.corners, corners.usesMaximumRadius == true {
            let radii = maximumCornerRadii(for: updated)
            corners.radii = radii
            updated.corners = corners
            var offset = 0
            updated.contours = updated.contours.map { contour in
                PathContour(points: contour.points.map { point in
                    defer { offset += 1 }
                    var point = point
                    point.cornerRadius = offset < radii.count ? radii[offset] : 0
                    return point
                })
            }
        }
        return updated
    }

    private func flattenNodes(_ node: DesignNode, ancestry: [DesignNode]) -> [HitCandidate] {
        guard node.visibility else { return [] }
        let current = HitCandidate(node: node, ancestry: ancestry)
        let nextAncestry = ancestry + [node]
        return [current] + node.children.flatMap { flattenNodes($0, ancestry: nextAncestry) }
    }

    private func selectionContainsLockedNode() -> Bool {
        selection.selectedNodeIDs.contains { nodeID in
            dispatcher.document.node(with: nodeID)?.locked == true
        }
    }

    private func captureDragStartBounds() {
        var boundsByNodeID: [NodeID: Rect2D] = [:]
        for nodeID in selection.selectedNodeIDs {
            guard let node = dispatcher.document.node(with: nodeID) else { continue }
            captureBoundsRecursively(from: node, into: &boundsByNodeID)
        }
        dragStartBoundsByNodeID = boundsByNodeID
    }

    private func captureDragStartPaths() {
        var pathsByNodeID: [NodeID: PathData] = [:]
        for nodeID in selection.selectedNodeIDs {
            guard let node = dispatcher.document.node(with: nodeID) else { continue }
            capturePathsRecursively(from: node, into: &pathsByNodeID)
        }
        dragStartPathByNodeID = pathsByNodeID
    }

    private func captureBoundsRecursively(from node: DesignNode, into boundsByNodeID: inout [NodeID: Rect2D]) {
        boundsByNodeID[node.id] = node.bounds
        for child in node.children {
            captureBoundsRecursively(from: child, into: &boundsByNodeID)
        }
    }

    private func capturePathsRecursively(from node: DesignNode, into pathsByNodeID: inout [NodeID: PathData]) {
        if case .path(let path) = node.nodePayload {
            pathsByNodeID[node.id] = path
        }
        for child in node.children {
            capturePathsRecursively(from: child, into: &pathsByNodeID)
        }
    }

    private func translatedPathData(_ path: PathData, by delta: Point2D) -> PathData {
        var updated = path
        updated.contours = path.contours.map { contour in
            PathContour(points: contour.points.map { point in
                PathPoint(
                    id: point.id,
                    position: Point2D(x: point.position.x + delta.x, y: point.position.y + delta.y),
                    inHandle: point.inHandle.map { Point2D(x: $0.x + delta.x, y: $0.y + delta.y) },
                    outHandle: point.outHandle.map { Point2D(x: $0.x + delta.x, y: $0.y + delta.y) },
                    cornerRadius: point.cornerRadius,
                    cornerStyle: point.cornerStyle,
                    curveMode: point.curveMode,
                    pointRadiusBehaviour: point.pointRadiusBehaviour
                )
            })
        }
        return updated
    }

    private func selectPathPoint(_ pointID: UUID, in nodeID: NodeID, additive: Bool) {
        selection.editingNodeID = nodeID
        if additive {
            selection.selectedPathPointIDs.insert(pointID)
        } else {
            selection.selectedPathPointIDs = [pointID]
        }
        if !selection.selectedNodeIDs.contains(nodeID) {
            setSelection([nodeID], primaryNodeID: nodeID)
            selection.editingNodeID = nodeID
            selection.selectedPathPointIDs = [pointID]
        } else {
            objectWillChange.send()
        }
    }

    private func hitPathPoint(at point: Point2D, nodeID: NodeID, ancestry: [DesignNode]) -> UUID? {
        guard let node = dispatcher.document.node(with: nodeID), case .path(let path) = node.nodePayload else { return nil }
        let threshold = 8.0
        let transformedPoints = transformedPathPoints(path, ancestry: ancestry)
        for pathPoint in path.points {
            guard let transformed = transformedPoints[pathPoint.id] else { continue }
            let dx = transformed.x - point.x
            let dy = transformed.y - point.y
            if (dx * dx + dy * dy).squareRoot() <= threshold {
                return pathPoint.id
            }
        }
        return nil
    }

    private func updatePenPreview(at point: Point2D, modifiers: CanvasInputModifiers = []) {
        guard var draft = penDraft else { return }
        let previewPoint = constrainedPenPoint(point, from: draft.points.last?.position, modifiers: modifiers)
        if let lastIndex = draft.points.indices.last {
            var currentPoint = draft.points[lastIndex]
            let handleDelta = previewPoint - currentPoint.position
            if vectorLength(handleDelta) >= 1 {
                currentPoint.outHandle = previewPoint
                currentPoint.inHandle = Point2D(
                    x: currentPoint.position.x - handleDelta.x,
                    y: currentPoint.position.y - handleDelta.y
                )
                draft.points[lastIndex] = currentPoint
            }
        }
        draft.previewPoint = previewPoint
        penDraft = draft
        objectWillChange.send()
    }

    private func handlePenMouseDown(at point: Point2D, modifiers: CanvasInputModifiers = []) {
        guard var draft = penDraft else {
            penDraft = CanvasPenDraft(points: [PathPoint(position: point)], previewPoint: point)
            objectWillChange.send()
            return
        }

        if draft.points.count >= 3, let first = draft.points.first {
            let dx = first.position.x - point.x
            let dy = first.position.y - point.y
            if (dx * dx + dy * dy).squareRoot() <= 8 {
                commitPenPath(closed: true)
                return
            }
        }

        let nextPoint = constrainedPenPoint(point, from: draft.points.last?.position, modifiers: modifiers)
        draft.points.append(PathPoint(position: nextPoint))
        draft.previewPoint = nextPoint
        penDraft = draft
        objectWillChange.send()
    }

    private func constrainedPenPoint(_ point: Point2D, from anchor: Point2D?, modifiers: CanvasInputModifiers) -> Point2D {
        guard modifiers.contains(.shift), let anchor else {
            return point
        }
        let delta = point - anchor
        let distance = vectorLength(delta)
        guard distance > 0 else {
            return point
        }
        let angle = atan2(delta.y, delta.x)
        let step = Double.pi / 4
        let constrainedAngle = (angle / step).rounded() * step
        return Point2D(
            x: anchor.x + cos(constrainedAngle) * distance,
            y: anchor.y + sin(constrainedAngle) * distance
        )
    }

    private func vectorLength(_ point: Point2D) -> Double {
        (point.x * point.x + point.y * point.y).squareRoot()
    }

    private func handlePencilMouseDown(at point: Point2D) {
        pencilDraft = CanvasPencilDraft(points: [point])
        objectWillChange.send()
    }

    private func updatePencilDraft(at point: Point2D) {
        guard var draft = pencilDraft else { return }
        if let last = draft.points.last {
            let delta = point - last
            guard vectorLength(delta) >= 2 else { return }
        }
        draft.points.append(point)
        pencilDraft = draft
        objectWillChange.send()
    }

    private func commitPencilPath(at point: Point2D) {
        guard var draft = pencilDraft else { return }
        if let last = draft.points.last, vectorLength(point - last) >= 1 {
            draft.points.append(point)
        }
        let simplifiedPoints = simplifyPencilPoints(draft.points, tolerance: 1.8)
        guard simplifiedPoints.count >= 2 else {
            pencilDraft = nil
            setTool(.select)
            objectWillChange.send()
            return
        }
        let path = PathData(
            points: simplifiedPoints.map { PathPoint(position: $0) },
            isClosed: false,
            intent: .freeform
        )
        let node = DesignNode(
            name: "Pencil",
            bounds: path.bounds,
            fills: [],
            strokes: [StrokeStyle(enabled: true, color: .hex("#2F3437"), opacity: 1, width: 1, position: .center, lineCap: .round, lineJoin: .round, startArrowhead: .none, endArrowhead: .none, dashLength: 0, gapLength: 0, gapMatchesDash: true, centerDashOnCorners: false)],
            nodePayload: .path(path)
        )
        try? dispatcher.execute(CreateNodeCommand(pageID: selectedPageID, parentID: currentInsertionContainerID(), node: node))
        replaceSelection(with: node.id)
        pencilDraft = nil
        setTool(.select)
        objectWillChange.send()
    }

    private func simplifyPencilPoints(_ points: [Point2D], tolerance: Double) -> [Point2D] {
        guard points.count > 2 else { return points }
        let maxIndex = points.count - 1
        var keep = Set([0, maxIndex])
        simplifyPencilPoints(points, firstIndex: 0, lastIndex: maxIndex, tolerance: tolerance, keep: &keep)
        return keep.sorted().map { points[$0] }
    }

    private func simplifyPencilPoints(
        _ points: [Point2D],
        firstIndex: Int,
        lastIndex: Int,
        tolerance: Double,
        keep: inout Set<Int>
    ) {
        guard lastIndex - firstIndex > 1 else { return }
        let start = points[firstIndex]
        let end = points[lastIndex]
        var farthestIndex = firstIndex
        var farthestDistance = 0.0
        for index in (firstIndex + 1)..<lastIndex {
            let distance = perpendicularDistance(points[index], lineStart: start, lineEnd: end)
            if distance > farthestDistance {
                farthestDistance = distance
                farthestIndex = index
            }
        }
        guard farthestDistance > tolerance else { return }
        keep.insert(farthestIndex)
        simplifyPencilPoints(points, firstIndex: firstIndex, lastIndex: farthestIndex, tolerance: tolerance, keep: &keep)
        simplifyPencilPoints(points, firstIndex: farthestIndex, lastIndex: lastIndex, tolerance: tolerance, keep: &keep)
    }

    private func perpendicularDistance(_ point: Point2D, lineStart: Point2D, lineEnd: Point2D) -> Double {
        let line = lineEnd - lineStart
        let length = vectorLength(line)
        guard length > 0 else {
            return vectorLength(point - lineStart)
        }
        let area = abs(line.x * (lineStart.y - point.y) - (lineStart.x - point.x) * line.y)
        return area / length
    }

    private func handleTextMouseDown(at point: Point2D) {
        if let hit = hitTest(point),
           let node = dispatcher.document.node(with: hit.nodeID),
           case .text = node.nodePayload {
            replaceSelection(with: hit.nodeID)
            beginTextEditing(nodeID: hit.nodeID)
            tool = .select
            return
        }

        let text = TextData(
            horizontalAlignment: .left,
            verticalAlignment: .top,
            content: "",
            fontName: "SF Pro",
            fontSize: 18,
            fontWeight: 0,
            lineSpacing: 0
        )
        let node = DesignNode(
            name: "Text",
            bounds: Rect2D(origin: point, size: .init(width: 220, height: 60)),
            fills: [FillStyle(enabled: true, kind: .solid, color: .hex("#000000"), opacity: 1)],
            nodePayload: .text(text)
        )
        try? dispatcher.execute(CreateNodeCommand(pageID: selectedPageID, parentID: currentInsertionContainerID(), node: node))
        replaceSelection(with: node.id)
        beginTextEditing(nodeID: node.id)
        tool = .select
        objectWillChange.send()
    }

    private func commitPenPath(closed: Bool) {
        guard let penDraft, penDraft.points.count >= 2 else {
            self.penDraft = nil
            return
        }
        let path = PathData(points: penDraft.points, isClosed: closed)
        let bounds = path.bounds
        let node = DesignNode(
            name: "Path",
            bounds: bounds,
            nodePayload: .path(path)
        )
        try? dispatcher.execute(CreateNodeCommand(pageID: selectedPageID, parentID: currentInsertionContainerID(), node: node))
        replaceSelection(with: node.id)
        self.penDraft = nil
        objectWillChange.send()
    }

    private func isExactHit(_ point: Point2D, node: DesignNode, ancestry: [DesignNode]) -> Bool {
        let localPoint = localPoint(point, for: node, ancestry: ancestry)
        switch node.nodePayload {
        case .ellipse:
            let bounds = node.bounds.normalized
            guard bounds.size.width > 0, bounds.size.height > 0 else { return false }
            let rx = bounds.size.width * 0.5
            let ry = bounds.size.height * 0.5
            let cx = bounds.origin.x + rx
            let cy = bounds.origin.y + ry
            let nx = (localPoint.x - cx) / rx
            let ny = (localPoint.y - cy) / ry
            return nx * nx + ny * ny <= 1
        case .path(let path):
            return isPointInOrNearPath(localPoint, path: path)
        case .rectangle, .group, .symbolInstance, .artboard, .section, .slice, .text, .image:
            return node.bounds.contains(localPoint)
        }
    }

    private func localPoint(_ point: Point2D, for node: DesignNode, ancestry: [DesignNode]) -> Point2D {
        (ancestry + [node]).reversed().reduce(point) { current, node in
            current.invertedApplying(node.transform, around: node.bounds.center)
        }
    }

    private func isPointInOrNearPath(_ point: Point2D, path: PathData) -> Bool {
        if path.isClosed, isPointInsideClosedPath(point, path: path) {
            return true
        }
        return isPointNearLocalPath(point, path: path)
    }

    private func isPointInsideClosedPath(_ point: Point2D, path: PathData) -> Bool {
        let points = path.points.map(\.position)
        guard points.count >= 3 else { return false }

        var isInside = false
        var previous = points[points.count - 1]
        for current in points {
            let crossesY = (current.y > point.y) != (previous.y > point.y)
            if crossesY {
                let denominator = previous.y - current.y
                if denominator != 0 {
                    let xIntersection = (previous.x - current.x) * (point.y - current.y) / denominator + current.x
                    if point.x < xIntersection {
                        isInside.toggle()
                    }
                }
            }
            previous = current
        }
        return isInside
    }

    private func isPointNearLocalPath(_ point: Point2D, path: PathData) -> Bool {
        isPointNearPath(point, points: path.points.map(\.position), isClosed: path.isClosed)
    }

    private func isPointNearPath(_ point: Point2D, path: PathData, ancestry: [DesignNode]) -> Bool {
        let points = path.points.map { transformedPoint($0.position, ancestry: ancestry) }
        return isPointNearPath(point, points: points, isClosed: path.isClosed)
    }

    private func isPointNearPath(_ point: Point2D, points: [Point2D], isClosed: Bool) -> Bool {
        guard points.count >= 2 else { return false }
        let threshold = 6.0

        func near(_ a: Point2D, _ b: Point2D) -> Bool {
            let ax = point.x - a.x
            let ay = point.y - a.y
            let bx = b.x - a.x
            let by = b.y - a.y
            let lengthSquared = bx * bx + by * by
            guard lengthSquared > 0 else { return (ax * ax + ay * ay).squareRoot() <= threshold }
            var t = (ax * bx + ay * by) / lengthSquared
            t = min(1, max(0, t))
            let px = a.x + bx * t
            let py = a.y + by * t
            let dx = point.x - px
            let dy = point.y - py
            return (dx * dx + dy * dy).squareRoot() <= threshold
        }

        for index in 0..<(points.count - 1) {
            if near(points[index], points[index + 1]) {
                return true
            }
        }
        if isClosed, let first = points.first, let last = points.last, near(last, first) {
            return true
        }
        return false
    }

    private func transformedPathPoints(_ path: PathData, ancestry: [DesignNode]) -> [UUID: Point2D] {
        var result: [UUID: Point2D] = [:]
        for point in path.points {
            result[point.id] = transformedPoint(point.position, ancestry: ancestry)
        }
        return result
    }

    private func transformedPoint(_ point: Point2D, ancestry: [DesignNode]) -> Point2D {
        ancestry.reduce(point) { current, node in
            current.applying(node.transform, around: node.bounds.center)
        }
    }

    private func transformedBounds(for node: DesignNode, ancestry: [DesignNode]) -> Rect2D {
        let points = [
            Point2D(x: node.bounds.minX, y: node.bounds.minY),
            Point2D(x: node.bounds.maxX, y: node.bounds.minY),
            Point2D(x: node.bounds.maxX, y: node.bounds.maxY),
            Point2D(x: node.bounds.minX, y: node.bounds.maxY)
        ]
        let transformed = points.map { transformedPoint($0, ancestry: ancestry + [node]) }
        guard let first = transformed.first else { return node.bounds }
        var minX = first.x
        var minY = first.y
        var maxX = first.x
        var maxY = first.y
        for point in transformed {
            minX = min(minX, point.x)
            minY = min(minY, point.y)
            maxX = max(maxX, point.x)
            maxY = max(maxY, point.y)
        }
        return Rect2D(origin: .init(x: minX, y: minY), size: .init(width: maxX - minX, height: maxY - minY))
    }

    private func flipSelectedNodes(horizontal: Bool) {
        let nodeIDs = selection.selectedNodeIDs.isEmpty ? selection.primaryNodeID.map { [$0] } ?? [] : selection.selectedNodeIDs
        guard !nodeIDs.isEmpty else { return }

        let commands: [any EditorCommand] = nodeIDs.compactMap { nodeID in
            guard let node = dispatcher.document.node(with: nodeID) else { return nil }
            var transform = node.transform
            if horizontal {
                transform.scale.width *= -1
            } else {
                transform.scale.height *= -1
            }
            return SetTransformCommand(nodeID: nodeID, transform: transform) as any EditorCommand
        }

        guard !commands.isEmpty else { return }
        try? dispatcher.execute(commands, transactionName: horizontal ? "Flip Horizontal" : "Flip Vertical")
        objectWillChange.send()
    }

    private enum DistributionAxis {
        case horizontal
        case vertical
    }

    private func canDistributeSelectedNodes() -> Bool {
        selection.selectedNodeIDs.count >= 2
    }

    private func distributeSelectedNodes(along axis: DistributionAxis) {
        let nodeIDs = selection.selectedNodeIDs
        guard nodeIDs.count >= 2 else { return }

        let nodes = nodeIDs.compactMap { dispatcher.document.node(with: $0) }
        guard nodes.count == nodeIDs.count else { return }

        let parentIDs = Set(nodes.compactMap { $0.parentID })
        guard parentIDs.count <= 1 else { return }

        let sortedNodes = nodes.sorted { lhs, rhs in
            switch axis {
            case .horizontal:
                return lhs.bounds.minX < rhs.bounds.minX
            case .vertical:
                return lhs.bounds.minY < rhs.bounds.minY
            }
        }

        guard let first = sortedNodes.first, let last = sortedNodes.last else { return }

        let startEdge: Double
        let endEdge: Double
        let totalSize: Double
        switch axis {
        case .horizontal:
            startEdge = first.bounds.minX
            endEdge = last.bounds.maxX
            totalSize = sortedNodes.reduce(0) { $0 + $1.bounds.size.width }
        case .vertical:
            startEdge = first.bounds.minY
            endEdge = last.bounds.maxY
            totalSize = sortedNodes.reduce(0) { $0 + $1.bounds.size.height }
        }

        let gap = (endEdge - startEdge - totalSize) / Double(sortedNodes.count - 1)
        var cursor = startEdge
        var commands: [any EditorCommand] = []

        for node in sortedNodes {
            let bounds = node.bounds.normalized
            let targetOrigin: Point2D
            switch axis {
            case .horizontal:
                targetOrigin = .init(x: cursor, y: bounds.origin.y)
                cursor += bounds.size.width + gap
            case .vertical:
                targetOrigin = .init(x: bounds.origin.x, y: cursor)
                cursor += bounds.size.height + gap
            }

            commands.append(
                TranslateNodeSubtreeCommand(
                    nodeID: node.id,
                    delta: Point2D(
                        x: targetOrigin.x - bounds.origin.x,
                        y: targetOrigin.y - bounds.origin.y
                    )
                )
            )
        }

        guard !commands.isEmpty else { return }
        try? dispatcher.execute(
            commands,
            transactionName: axis == .horizontal ? "Distribute Horizontally" : "Distribute Vertically",
            applyLayout: false
        )
        objectWillChange.send()
    }

    private func adjustedSize(_ requestedSize: Size2D, from node: DesignNode) -> Size2D {
        guard node.lockedProportions else { return requestedSize }

        let currentSize = node.bounds.size
        let widthChanged = abs(requestedSize.width - currentSize.width) > 0.0001
        let heightChanged = abs(requestedSize.height - currentSize.height) > 0.0001
        let currentWidth = max(currentSize.width, 0)
        let currentHeight = max(currentSize.height, 0)

        if widthChanged, !heightChanged, currentWidth > 0 {
            let ratio = currentHeight / currentWidth
            return .init(width: requestedSize.width, height: max(requestedSize.width * ratio, 0))
        }

        if heightChanged, !widthChanged, currentHeight > 0 {
            let ratio = currentWidth / currentHeight
            return .init(width: max(requestedSize.height * ratio, 0), height: requestedSize.height)
        }

        return requestedSize
    }

    private func hasSnapGuide(in guides: [AlignmentGuide]) -> Bool {
        guides.contains { $0.kind == .snap }
    }

    private func shouldMaintainMoveAlignmentLock(proposed: Rect2D, guides: [AlignmentGuide]) -> Bool {
        let snapGuides = guides.filter { $0.kind == .snap }
        guard !snapGuides.isEmpty else { return false }

        let proposed = proposed.normalized
        return snapGuides.allSatisfy { guide in
            guard let matchPoint = guide.matchPoint else { return false }
            let currentValue: Double = switch (guide.orientation, matchPoint) {
            case (.vertical, .leading):
                proposed.minX
            case (.vertical, .center):
                proposed.center.x
            case (.vertical, .trailing):
                proposed.maxX
            case (.horizontal, .leading):
                proposed.minY
            case (.horizontal, .center):
                proposed.center.y
            case (.horizontal, .trailing):
                proposed.maxY
            }
            let targetValue = guide.orientation == .vertical ? guide.start.x : guide.start.y
            return abs(currentValue - targetValue) <= 6
        }
    }

    private func shouldMaintainResizeAlignmentLock(proposed: Rect2D, guides: [AlignmentGuide], handle: LayoutResizeHandle) -> Bool {
        let snapGuides = guides.filter { $0.kind == .snap }
        guard !snapGuides.isEmpty else { return false }

        let proposed = proposed.normalized
        let relevantOrientations: Set<AlignmentGuide.Orientation> = switch handle {
        case .left, .right:
            [.vertical]
        case .top, .bottom:
            [.horizontal]
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            [.vertical, .horizontal]
        }

        let relevantGuides = snapGuides.filter { relevantOrientations.contains($0.orientation) }
        guard !relevantGuides.isEmpty else { return false }

        return relevantGuides.allSatisfy { guide in
            guard let matchPoint = guide.matchPoint else { return false }
            let currentValue: Double = switch (guide.orientation, matchPoint) {
            case (.vertical, .leading):
                proposed.minX
            case (.vertical, .center):
                proposed.center.x
            case (.vertical, .trailing):
                proposed.maxX
            case (.horizontal, .leading):
                proposed.minY
            case (.horizontal, .center):
                proposed.center.y
            case (.horizontal, .trailing):
                proposed.maxY
            }
            let targetValue = guide.orientation == .vertical ? guide.start.x : guide.start.y
            return abs(currentValue - targetValue) <= 6
        }
    }

    private func contentBounds(for node: DesignNode) -> Rect2D? {
        let childBounds = node.children.compactMap { child -> Rect2D? in
            contentBounds(for: child) ?? (child.children.isEmpty ? child.bounds : nil)
        }
        guard let first = childBounds.first else { return node.children.isEmpty ? nil : node.bounds }

        var combined = first
        for bounds in childBounds.dropFirst() {
            combined = combined.union(bounds)
        }
        return combined
    }

    private static func supportsBooleanOperation(_ node: DesignNode, for operation: SketchBooleanOperation = .union) -> Bool {
        switch node.nodePayload {
        case .rectangle, .ellipse:
            return true
        case .path(let path):
            return path.isClosed || operation == .add
        case .group(let group):
            return group.isSketchShapeGroup && !node.children.isEmpty
        case .artboard:
            return true
        case .symbolInstance:
            return !node.children.isEmpty
        case .section, .slice, .text, .image:
            return false
        }
    }

    private static func supportsPathFlattening(_ node: DesignNode) -> Bool {
        switch node.nodePayload {
        case .rectangle, .ellipse, .path:
            return true
        case .artboard, .section, .slice, .text, .image, .group, .symbolInstance:
            return false
        }
    }
}
