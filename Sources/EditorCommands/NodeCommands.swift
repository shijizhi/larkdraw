import EditorCore
import Darwin

/// Replaces one serialized node as a single undoable document operation.
/// This is used by semantic conversions such as detaching a symbol instance;
/// it deliberately replaces the complete node instead of patching guessed
/// style fields one by one.
public struct ReplaceNodeCommand: EditorCommand {
    public let name: String = "Replace Node"
    public var node: DesignNode

    public init(node: DesignNode) {
        self.node = node
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let previous = document.node(with: node.id) else {
            throw CommandError.nodeNotFound(node.id)
        }
        guard document.updateNode(with: node.id, { current in
            current = node
        }) else {
            throw CommandError.nodeNotFound(node.id)
        }
        return ReplaceNodeCommand(node: previous)
    }
}

public struct CreateNodeCommand: EditorCommand {
    public let name: String = "Create Node"
    public var pageID: NodeID
    public var parentID: NodeID?
    public var index: Int?
    public var node: DesignNode

    public init(pageID: NodeID, parentID: NodeID? = nil, index: Int? = nil, node: DesignNode) {
        self.pageID = pageID
        self.parentID = parentID
        self.index = index
        self.node = node
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        var node = node
        node.setParentIDRecursively(parentID)
        guard document.insertNode(node, intoPage: pageID, parentID: parentID, at: index) else {
            throw CommandError.pageNotFound(pageID)
        }
        return DeleteNodeCommand(nodeID: node.id)
    }
}

public struct CreatePageCommand: EditorCommand {
    public let name: String = "Create Page"
    public var page: DesignPage

    public init(page: DesignPage = .init()) {
        self.page = page
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard document.page(with: page.id) == nil else {
            throw CommandError.invalidPlacement
        }
        document.pages.append(page)
        return DeletePageCommand(page: page)
    }
}

public struct DeletePageCommand: EditorCommand {
    public let name: String = "Delete Page"
    public var page: DesignPage

    public init(page: DesignPage) {
        self.page = page
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let index = document.pages.firstIndex(where: { $0.id == page.id }) else {
            throw CommandError.pageNotFound(page.id)
        }
        let removed = document.pages.remove(at: index)
        return CreatePageCommand(page: removed)
    }
}

public struct RenamePageCommand: EditorCommand {
    public let name: String = "Rename Page"
    public var pageID: NodeID
    public var newName: String

    public init(pageID: NodeID, newName: String) {
        self.pageID = pageID
        self.newName = newName
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let index = document.pages.firstIndex(where: { $0.id == pageID }) else {
            throw CommandError.pageNotFound(pageID)
        }
        let oldName = document.pages[index].name
        document.pages[index].name = newName
        return RenamePageCommand(pageID: pageID, newName: oldName)
    }
}

public struct SetDocumentSettingsCommand: EditorCommand {
    public let name: String = "Set Document Settings"
    public var settings: DocumentSettings

    public init(settings: DocumentSettings) {
        self.settings = settings
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        let previous = document.documentSettings
        document.documentSettings = settings
        return SetDocumentSettingsCommand(settings: previous)
    }
}

/// Removing a variable converts every reference back into its current resolved
/// local color, matching Sketch's "Custom" behavior instead of leaving stale IDs.
public struct DeleteColorVariableCommand: EditorCommand {
    public let name: String = "Delete Color Variable"
    public var id: ColorVariableID

    public init(id: ColorVariableID) {
        self.id = id
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let variable = document.documentSettings.colorVariables.first(where: { $0.id == id }) else {
            return nil
        }
        let previous = document
        document.documentSettings.colorVariables.removeAll { $0.id == id }

        func detach(_ node: inout DesignNode) {
            node.fills = node.fills.map { fill in
                var fill = fill
                if fill.colorVariableID == id {
                    fill.color = variable.color
                    fill.colorVariableID = nil
                }
                fill.gradient.stops = fill.gradient.stops.map { stop in
                    var stop = stop
                    if stop.colorVariableID == id {
                        stop.color = variable.color
                        stop.colorVariableID = nil
                    }
                    return stop
                }
                return fill
            }
            node.strokes = node.strokes.map { stroke in
                var stroke = stroke
                if stroke.colorVariableID == id {
                    stroke.color = variable.color
                    stroke.colorVariableID = nil
                }
                return stroke
            }
            node.effects = node.effects.map { effect in
                var effect = effect
                if effect.colorVariableID == id {
                    effect.color = variable.color
                    effect.colorVariableID = nil
                }
                return effect
            }
            for index in node.children.indices { detach(&node.children[index]) }
        }
        for pageIndex in document.pages.indices {
            for nodeIndex in document.pages[pageIndex].rootLayers.indices {
                detach(&document.pages[pageIndex].rootLayers[nodeIndex])
            }
        }
        return RestoreDocumentCommand(document: previous)
    }
}

private struct RestoreDocumentCommand: EditorCommand {
    let name: String = "Restore Document"
    var document: DesignDocument

    func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        let previous = document
        document = self.document
        return RestoreDocumentCommand(document: previous)
    }
}

public struct SetArtboardCommand: EditorCommand {
    public let name: String = "Set Artboard"
    public var nodeID: NodeID
    public var artboard: ArtboardData

    public init(nodeID: NodeID, artboard: ArtboardData) {
        self.nodeID = nodeID
        self.artboard = artboard
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        guard case .artboard(let oldArtboard) = node.nodePayload else {
            throw CommandError.unsupportedPayloadChange
        }
        let updated = document.updateNode(with: nodeID) { target in
            target.nodePayload = .artboard(artboard)
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetArtboardCommand(nodeID: nodeID, artboard: oldArtboard)
    }
}

public struct SetRectangleCommand: EditorCommand {
    public let name: String = "Set Rectangle"
    public var nodeID: NodeID
    public var rectangle: RectangleData

    public init(nodeID: NodeID, rectangle: RectangleData) {
        self.nodeID = nodeID
        self.rectangle = rectangle
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        guard case .rectangle(let oldRectangle) = node.nodePayload else {
            throw CommandError.unsupportedPayloadChange
        }
        let updated = document.updateNode(with: nodeID) { target in
            target.nodePayload = .rectangle(rectangle)
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetRectangleCommand(nodeID: nodeID, rectangle: oldRectangle)
    }
}

public struct SetImageCommand: EditorCommand {
    public let name: String = "Set Image"
    public var nodeID: NodeID
    public var image: ImageData

    public init(nodeID: NodeID, image: ImageData) {
        self.nodeID = nodeID
        self.image = image
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        guard case .image(let oldImage) = node.nodePayload else {
            throw CommandError.unsupportedPayloadChange
        }
        let updated = document.updateNode(with: nodeID) { target in
            target.nodePayload = .image(image)
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetImageCommand(nodeID: nodeID, image: oldImage)
    }
}

public struct SetNodeMaskCommand: EditorCommand {
    public let name: String = "Set Node Mask"
    public var nodeID: NodeID
    public var isMask: Bool

    public init(nodeID: NodeID, isMask: Bool) {
        self.nodeID = nodeID
        self.isMask = isMask
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let oldIsMask = node.isMask
        let updated = document.updateNode(with: nodeID) { target in
            target.isMask = isMask
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetNodeMaskCommand(nodeID: nodeID, isMask: oldIsMask)
    }
}

public struct SetBlendModeCommand: EditorCommand {
    public let name: String = "Set Blend Mode"
    public var nodeID: NodeID
    public var blendMode: String

    public init(nodeID: NodeID, blendMode: String) {
        self.nodeID = nodeID
        self.blendMode = blendMode
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let oldBlendMode = node.blendMode
        let updated = document.updateNode(with: nodeID) { target in
            target.blendMode = blendMode
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetBlendModeCommand(nodeID: nodeID, blendMode: oldBlendMode)
    }
}

public struct SetNodeOpacityCommand: EditorCommand {
    public let name: String = "Set Node Opacity"
    public var nodeID: NodeID
    public var opacity: Double

    public init(nodeID: NodeID, opacity: Double) {
        self.nodeID = nodeID
        self.opacity = min(max(opacity, 0), 1)
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else { throw CommandError.nodeNotFound(nodeID) }
        let oldOpacity = node.opacity
        guard document.updateNode(with: nodeID, { $0.opacity = opacity }) else { throw CommandError.nodeNotFound(nodeID) }
        return SetNodeOpacityCommand(nodeID: nodeID, opacity: oldOpacity)
    }
}

public struct SetNodeLayoutPreferencesCommand: EditorCommand {
    public let name: String = "Set Layout Preferences"
    public var nodeID: NodeID
    public var lockedProportions: Bool?
    public var widthSizing: StackSizing?
    public var heightSizing: StackSizing?
    public var widthRelative: Double?
    public var heightRelative: Double?
    public var minWidth: Double?
    public var maxWidth: Double?
    public var minHeight: Double?
    public var maxHeight: Double?

    public init(
        nodeID: NodeID,
        lockedProportions: Bool? = nil,
        widthSizing: StackSizing? = nil,
        heightSizing: StackSizing? = nil,
        widthRelative: Double? = nil,
        heightRelative: Double? = nil,
        minWidth: Double? = nil,
        maxWidth: Double? = nil,
        minHeight: Double? = nil,
        maxHeight: Double? = nil
    ) {
        self.nodeID = nodeID
        self.lockedProportions = lockedProportions
        self.widthSizing = widthSizing
        self.heightSizing = heightSizing
        self.widthRelative = widthRelative
        self.heightRelative = heightRelative
        self.minWidth = minWidth
        self.maxWidth = maxWidth
        self.minHeight = minHeight
        self.maxHeight = maxHeight
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let parent = document.parentNode(of: nodeID)

        let oldLockedProportions = node.lockedProportions
        let oldWidthSizing = node.layoutWidthSizing
        let oldHeightSizing = node.layoutHeightSizing
        let oldWidthRelative = node.layoutWidthRelative
        let oldHeightRelative = node.layoutHeightRelative
        let oldMinWidth = node.layoutMinWidth
        let oldMaxWidth = node.layoutMaxWidth
        let oldMinHeight = node.layoutMinHeight
        let oldMaxHeight = node.layoutMaxHeight

        let updated = document.updateNode(with: nodeID) { target in
            if let lockedProportions {
                target.lockedProportions = lockedProportions
            }
            if let widthSizing {
                target.layoutWidthSizing = widthSizing
                target.layoutWidthRelative = Self.relativeValue(
                    requestedSizing: widthSizing,
                    currentRelative: widthRelative,
                    node: target,
                    parent: parent,
                    axis: .width
                )
            }
            if let heightSizing {
                target.layoutHeightSizing = heightSizing
                target.layoutHeightRelative = Self.relativeValue(
                    requestedSizing: heightSizing,
                    currentRelative: heightRelative,
                    node: target,
                    parent: parent,
                    axis: .height
                )
            }
            if minWidth != nil { target.layoutMinWidth = minWidth }
            if maxWidth != nil { target.layoutMaxWidth = maxWidth }
            if minHeight != nil { target.layoutMinHeight = minHeight }
            if maxHeight != nil { target.layoutMaxHeight = maxHeight }
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }

        return SetNodeLayoutPreferencesCommand(
            nodeID: nodeID,
            lockedProportions: oldLockedProportions,
            widthSizing: oldWidthSizing,
            heightSizing: oldHeightSizing,
            widthRelative: oldWidthRelative,
            heightRelative: oldHeightRelative,
            minWidth: oldMinWidth,
            maxWidth: oldMaxWidth,
            minHeight: oldMinHeight,
            maxHeight: oldMaxHeight
        )
    }

    private static func relativeValue(
        requestedSizing: StackSizing,
        currentRelative: Double?,
        node: DesignNode,
        parent: DesignNode?,
        axis: LayoutAxis
    ) -> Double? {
        switch requestedSizing {
        case .relative:
            if let currentRelative {
                return currentRelative
            }
            guard let parent else { return nil }
            let parentSize = axis == .width ? parent.bounds.size.width : parent.bounds.size.height
            let nodeSize = axis == .width ? node.bounds.size.width : node.bounds.size.height
            guard parentSize > 0 else { return nil }
            return nodeSize / parentSize
        default:
            return nil
        }
    }

    private enum LayoutAxis {
        case width
        case height
    }
}

public struct ScaleNodeCommand: EditorCommand {
    public let name: String = "Scale Node"
    public var nodeID: NodeID
    public var factor: Double
    public var anchor: ScaleAnchor

    public init(nodeID: NodeID, factor: Double, anchor: ScaleAnchor) {
        self.nodeID = nodeID
        self.factor = factor
        self.anchor = anchor
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard factor > 0 else {
            throw CommandError.invalidPlacement
        }
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }

        let anchorPoint = node.bounds.anchorPoint(for: anchor)
        let updated = document.updateNode(with: nodeID) { target in
            target = Self.scaledNode(target, factor: factor, anchorPoint: anchorPoint)
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }

        return ScaleNodeCommand(nodeID: nodeID, factor: 1 / factor, anchor: anchor)
    }

    private static func scaledNode(_ node: DesignNode, factor: Double, anchorPoint: Point2D) -> DesignNode {
        var updated = node
        updated.bounds = node.bounds.scaled(by: factor, around: anchorPoint)
        updated.children = node.children.map { scaledNode($0, factor: factor, anchorPoint: anchorPoint) }
        updated.stackLayout = node.stackLayout.map { layout in
            StackLayoutData(
                axis: layout.axis,
                spacing: layout.spacing * factor,
                padding: EdgeInsets2D(
                    top: layout.padding.top * factor,
                    leading: layout.padding.leading * factor,
                    bottom: layout.padding.bottom * factor,
                    trailing: layout.padding.trailing * factor
                ),
                alignment: layout.alignment,
                crossAlignment: layout.crossAlignment,
                distribution: layout.distribution,
                wrap: layout.wrap,
                includeBorders: layout.includeBorders,
                layering: layout.layering,
                widthSizing: layout.widthSizing,
                heightSizing: layout.heightSizing
            )
        }
        updated.nodePayload = scaledPayload(node.nodePayload, factor: factor, anchorPoint: anchorPoint)
        updated.strokes = node.strokes.map { stroke in
            StrokeStyle(
                enabled: stroke.enabled,
                color: stroke.color,
                opacity: stroke.opacity,
                width: stroke.width * factor,
                position: stroke.position,
                lineCap: stroke.lineCap,
                lineJoin: stroke.lineJoin,
                startArrowhead: stroke.startArrowhead,
                endArrowhead: stroke.endArrowhead,
                dashLength: stroke.dashLength * factor,
                gapLength: stroke.gapLength * factor,
                gapMatchesDash: stroke.gapMatchesDash,
                centerDashOnCorners: stroke.centerDashOnCorners
            )
        }
        updated.effects = node.effects.map { effect in
            EffectStyle(
                kind: effect.kind,
                enabled: effect.enabled,
                color: effect.color,
                opacity: effect.opacity,
                offsetX: effect.offsetX * factor,
                offsetY: effect.offsetY * factor,
                blur: effect.blur * factor,
                spread: effect.spread * factor
            )
        }
        return updated
    }

    private static func scaledPayload(_ payload: NodePayload, factor: Double, anchorPoint: Point2D) -> NodePayload {
        switch payload {
        case .rectangle(let data):
            return .rectangle(
                RectangleData(
                    cornerStyle: data.cornerStyle,
                    cornerMode: data.cornerMode,
                    cornerRadius: data.usesMaxCornerRadius ? data.cornerRadius : data.cornerRadius * factor,
                    cornerRadii: RectangleData.CornerRadii(
                        topLeft: data.usesMaxCornerRadius ? data.cornerRadii.topLeft : data.cornerRadii.topLeft * factor,
                        topRight: data.usesMaxCornerRadius ? data.cornerRadii.topRight : data.cornerRadii.topRight * factor,
                        bottomRight: data.usesMaxCornerRadius ? data.cornerRadii.bottomRight : data.cornerRadii.bottomRight * factor,
                        bottomLeft: data.usesMaxCornerRadius ? data.cornerRadii.bottomLeft : data.cornerRadii.bottomLeft * factor
                    ),
                    cornerSmoothing: data.cornerSmoothing,
                    usesMaxCornerRadius: data.usesMaxCornerRadius,
                    pointRadiusBehaviour: data.pointRadiusBehaviour,
                    booleanOperation: data.booleanOperation,
                    customPath: data.customPath
                )
            )
        case .ellipse(let data):
            return .ellipse(data)
        case .artboard(let data):
            return .artboard(data)
        case .section(let data):
            return .section(data)
        case .slice(let data):
            return .slice(data)
        case .path(let path):
            return .path(scaledPath(path, factor: factor, anchorPoint: anchorPoint))
        case .text(let text):
            return .text(
                TextData(
                    horizontalAlignment: text.horizontalAlignment,
                    verticalAlignment: text.verticalAlignment,
                    content: text.content,
                    fontName: text.fontName,
                    fontSize: text.fontSize * factor,
                    fontWeight: text.fontWeight,
                    lineSpacing: text.lineSpacing * factor
                )
            )
        case .image(let data):
            return .image(data)
        case .group(let data):
            return .group(data)
        case .symbolInstance(let data):
            return .symbolInstance(data)
        }
    }

    private static func scaledPath(_ path: PathData, factor: Double, anchorPoint: Point2D) -> PathData {
        var updated = path
        updated.contours = path.contours.map { contour in
            PathContour(points: contour.points.map { point in
                PathPoint(
                    id: point.id,
                    position: point.position.scaled(by: factor, around: anchorPoint),
                    inHandle: point.inHandle?.scaled(by: factor, around: anchorPoint),
                    outHandle: point.outHandle?.scaled(by: factor, around: anchorPoint),
                    cornerRadius: point.cornerRadius,
                    cornerStyle: point.cornerStyle,
                    curveMode: point.curveMode,
                    pointRadiusBehaviour: point.pointRadiusBehaviour
                )
            })
        }
        return updated
    }
}

public struct TranslateNodeSubtreeCommand: EditorCommand {
    public let name: String = "Translate Node Subtree"
    public var nodeID: NodeID
    public var delta: Point2D

    public init(nodeID: NodeID, delta: Point2D) {
        self.nodeID = nodeID
        self.delta = delta
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard document.node(with: nodeID) != nil else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let updated = document.updateNode(with: nodeID) { target in
            Self.translate(&target, by: delta)
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return TranslateNodeSubtreeCommand(nodeID: nodeID, delta: Point2D(x: -delta.x, y: -delta.y))
    }

    private static func translate(_ node: inout DesignNode, by delta: Point2D) {
        node.bounds.origin.x += delta.x
        node.bounds.origin.y += delta.y
        if case .path(var path) = node.nodePayload {
            for contourIndex in path.contours.indices {
                for pointIndex in path.contours[contourIndex].points.indices {
                    path.contours[contourIndex].points[pointIndex].position.x += delta.x
                    path.contours[contourIndex].points[pointIndex].position.y += delta.y
                    if let inHandle = path.contours[contourIndex].points[pointIndex].inHandle {
                        path.contours[contourIndex].points[pointIndex].inHandle = Point2D(
                            x: inHandle.x + delta.x,
                            y: inHandle.y + delta.y
                        )
                    }
                    if let outHandle = path.contours[contourIndex].points[pointIndex].outHandle {
                        path.contours[contourIndex].points[pointIndex].outHandle = Point2D(
                            x: outHandle.x + delta.x,
                            y: outHandle.y + delta.y
                        )
                    }
                }
            }
            node.nodePayload = .path(path)
        }
        for index in node.children.indices {
            translate(&node.children[index], by: delta)
        }
    }
}

public struct DeleteNodeCommand: EditorCommand {
    public let name: String = "Delete Node"
    public var nodeID: NodeID

    public init(nodeID: NodeID) {
        self.nodeID = nodeID
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        let index = document.index()
        guard let location = index.location(for: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        guard let removed = document.removeNode(at: location) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let placement = NodePlacement(
            pageID: location.pageID,
            parentID: location.parentID,
            index: location.path.last ?? 0
        )
        return RestoreNodeCommand(node: removed, placement: placement)
    }
}

public struct RestoreNodeCommand: EditorCommand {
    public let name: String = "Restore Node"
    public var node: DesignNode
    public var placement: NodePlacement

    public init(node: DesignNode, placement: NodePlacement) {
        self.node = node
        self.placement = placement
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        var node = node
        node.setParentIDRecursively(placement.parentID)
        guard document.insertNode(node, intoPage: placement.pageID, parentID: placement.parentID, at: placement.index) else {
            throw CommandError.pageNotFound(placement.pageID)
        }
        return DeleteNodeCommand(nodeID: node.id)
    }
}

public struct MoveNodeCommand: EditorCommand {
    public let name: String = "Move Node"
    public var nodeID: NodeID
    public var destination: NodePlacement

    public init(nodeID: NodeID, destination: NodePlacement) {
        self.nodeID = nodeID
        self.destination = destination
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        let index = document.index()
        guard let location = index.location(for: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        guard location.pageID == destination.pageID else {
            throw CommandError.invalidPlacement
        }
        guard destination.parentID != nodeID else {
            throw CommandError.invalidPlacement
        }
        if let destinationParentID = destination.parentID {
            guard let destinationParent = document.node(with: destinationParentID) else {
                throw CommandError.nodeNotFound(destinationParentID)
            }
            guard destinationParent.id != nodeID else {
                throw CommandError.invalidPlacement
            }
            var ancestorID = destinationParent.parentID
            while let currentID = ancestorID {
                if currentID == nodeID {
                    throw CommandError.invalidPlacement
                }
                ancestorID = document.node(with: currentID)?.parentID
            }
        }
        guard let node = document.removeNode(at: location) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let originalPlacement = NodePlacement(
            pageID: location.pageID,
            parentID: location.parentID,
            index: location.path.last ?? 0
        )
        var movedNode = node
        movedNode.setParentIDRecursively(destination.parentID)
        // Destination indices are expressed in the pre-move sibling list. If
        // the node moves forward within the same list, removing it shifts the
        // insertion point one slot to the left.
        let adjustedIndex: Int
        if location.parentID == destination.parentID,
           let sourceIndex = location.path.last,
           sourceIndex < destination.index {
            adjustedIndex = destination.index - 1
        } else {
            adjustedIndex = destination.index
        }
        guard document.insertNode(movedNode, intoPage: destination.pageID, parentID: destination.parentID, at: adjustedIndex) else {
            throw CommandError.pageNotFound(destination.pageID)
        }
        return MoveNodeCommand(nodeID: nodeID, destination: originalPlacement)
    }
}

public struct GroupNodesCommand: EditorCommand {
    public let name: String = "Group"
    public var nodeIDs: [NodeID]
    public var groupID: NodeID
    public var groupName: String

    public init(nodeIDs: [NodeID], groupID: NodeID = .init(), groupName: String = "Group") {
        self.nodeIDs = nodeIDs
        self.groupID = groupID
        self.groupName = groupName
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        let index = document.index()
        let locations = try nodeIDs.map { nodeID -> DocumentIndex.NodeLocation in
            guard let location = index.location(for: nodeID) else {
                throw CommandError.nodeNotFound(nodeID)
            }
            return location
        }

        guard locations.count >= 2,
              let firstLocation = locations.first,
              locations.allSatisfy({ $0.pageID == firstLocation.pageID && $0.parentID == firstLocation.parentID }) else {
            throw CommandError.invalidPlacement
        }

        let sortedLocations = locations.sorted { lhs, rhs in
            (lhs.path.last ?? 0) < (rhs.path.last ?? 0)
        }

        let nodes = try sortedLocations.map { location -> DesignNode in
            guard let node = document.node(with: location.nodeID) else {
                throw CommandError.nodeNotFound(location.nodeID)
            }
            return node
        }

        guard let firstBounds = nodes.first?.bounds else {
            throw CommandError.invalidPlacement
        }
        let groupBounds = nodes.dropFirst().reduce(firstBounds) { partial, node in
            partial.union(node.bounds)
        }
        let insertionIndex = sortedLocations.map { $0.path.last ?? 0 }.min() ?? 0

        for location in sortedLocations.reversed() {
            _ = document.removeNode(at: location)
        }

        let group = DesignNode(
            id: groupID,
            name: groupName,
            children: nodes,
            bounds: groupBounds,
            nodePayload: .group(.init())
        )

        guard document.insertNode(group, intoPage: firstLocation.pageID, parentID: firstLocation.parentID, at: insertionIndex) else {
            throw CommandError.pageNotFound(firstLocation.pageID)
        }
        return UngroupNodeCommand(groupID: groupID)
    }
}

public struct UngroupNodeCommand: EditorCommand {
    public let name: String = "Ungroup"
    public var groupID: NodeID

    public init(groupID: NodeID) {
        self.groupID = groupID
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        let index = document.index()
        guard let location = index.location(for: groupID),
              let group = document.node(with: groupID) else {
            throw CommandError.nodeNotFound(groupID)
        }
        guard case .group = group.nodePayload,
              group.children.isEmpty == false else {
            throw CommandError.unsupportedPayloadChange
        }

        let placement = NodePlacement(
            pageID: location.pageID,
            parentID: location.parentID,
            index: location.path.last ?? 0
        )
        guard document.removeNode(at: location) != nil else {
            throw CommandError.nodeNotFound(groupID)
        }

        for (offset, child) in group.children.enumerated() {
            guard document.insertNode(child, intoPage: placement.pageID, parentID: placement.parentID, at: placement.index + offset) else {
                throw CommandError.pageNotFound(placement.pageID)
            }
        }

        return RestoreUngroupedGroupCommand(
            group: group,
            placement: placement,
            childIDs: group.children.map(\.id)
        )
    }
}

public enum LayerOrderOperation: Hashable, Sendable {
    case bringToFront
    case bringForward
    case sendBackward
    case sendToBack
    case moveBefore(NodeID)
}

public struct ReorderSiblingNodesCommand: EditorCommand {
    public let name: String = "Reorder Layers"
    public var nodeIDs: [NodeID]
    public var operation: LayerOrderOperation

    public init(nodeIDs: [NodeID], operation: LayerOrderOperation) {
        self.nodeIDs = nodeIDs
        self.operation = operation
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        let index = document.index()
        let locations = try nodeIDs.map { nodeID -> DocumentIndex.NodeLocation in
            guard let location = index.location(for: nodeID) else {
                throw CommandError.nodeNotFound(nodeID)
            }
            return location
        }

        guard let firstLocation = locations.first,
              locations.allSatisfy({ $0.pageID == firstLocation.pageID && $0.parentID == firstLocation.parentID }) else {
            throw CommandError.invalidPlacement
        }

        let currentOrder = try siblingOrder(in: document, pageID: firstLocation.pageID, parentID: firstLocation.parentID)
        let selectedSet = Set(nodeIDs)
        let selectedInOrder = currentOrder.filter { selectedSet.contains($0) }
        guard selectedInOrder.isEmpty == false else {
            throw CommandError.invalidPlacement
        }

        let newOrder: [NodeID]
        switch operation {
        case .bringToFront:
            newOrder = currentOrder.filter { !selectedSet.contains($0) } + selectedInOrder
        case .sendToBack:
            newOrder = selectedInOrder + currentOrder.filter { !selectedSet.contains($0) }
        case .moveBefore(let targetID):
            guard currentOrder.contains(targetID), !selectedSet.contains(targetID) else {
                throw CommandError.invalidPlacement
            }
            let remaining = currentOrder.filter { !selectedSet.contains($0) }
            let insertionIndex = remaining.firstIndex(of: targetID) ?? remaining.count
            newOrder = Array(remaining[..<insertionIndex]) + selectedInOrder + Array(remaining[insertionIndex...])
        case .bringForward:
            newOrder = moveSelectionOneStepTowardFront(currentOrder, selectedSet: selectedSet)
        case .sendBackward:
            newOrder = moveSelectionOneStepTowardBack(currentOrder, selectedSet: selectedSet)
        }

        guard newOrder != currentOrder else { return nil }
        try setSiblingOrder(newOrder, in: &document, pageID: firstLocation.pageID, parentID: firstLocation.parentID)
        return RestoreSiblingOrderCommand(pageID: firstLocation.pageID, parentID: firstLocation.parentID, order: currentOrder)
    }
}

private struct RestoreUngroupedGroupCommand: EditorCommand {
    let name: String = "Restore Group"
    var group: DesignNode
    var placement: NodePlacement
    var childIDs: [NodeID]

    func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        let index = document.index()
        let childLocations = try childIDs.map { childID -> DocumentIndex.NodeLocation in
            guard let location = index.location(for: childID) else {
                throw CommandError.nodeNotFound(childID)
            }
            return location
        }

        guard childLocations.allSatisfy({ $0.pageID == placement.pageID && $0.parentID == placement.parentID }) else {
            throw CommandError.invalidPlacement
        }

        for location in childLocations.sorted(by: { $0.path.lexicographicallyPrecedes($1.path) }).reversed() {
            _ = document.removeNode(at: location)
        }

        guard document.insertNode(group, intoPage: placement.pageID, parentID: placement.parentID, at: placement.index) else {
            throw CommandError.pageNotFound(placement.pageID)
        }
        return UngroupNodeCommand(groupID: group.id)
    }
}

private struct RestoreSiblingOrderCommand: EditorCommand {
    let name: String = "Restore Layer Order"
    var pageID: NodeID
    var parentID: NodeID?
    var order: [NodeID]

    func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        let currentOrder = try siblingOrder(in: document, pageID: pageID, parentID: parentID)
        try setSiblingOrder(order, in: &document, pageID: pageID, parentID: parentID)
        return RestoreSiblingOrderCommand(pageID: pageID, parentID: parentID, order: currentOrder)
    }
}

private func siblingOrder(in document: DesignDocument, pageID: NodeID, parentID: NodeID?) throws -> [NodeID] {
    if let parentID {
        guard let parent = document.node(with: parentID) else {
            throw CommandError.nodeNotFound(parentID)
        }
        return parent.children.map(\.id)
    }

    guard let page = document.page(with: pageID) else {
        throw CommandError.pageNotFound(pageID)
    }
    return page.rootLayers.map(\.id)
}

private func setSiblingOrder(_ order: [NodeID], in document: inout DesignDocument, pageID: NodeID, parentID: NodeID?) throws {
    let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })

    if let parentID {
        let updated = document.updateNode(with: parentID) { parent in
            parent.children.sort {
                (rank[$0.id] ?? Int.max) < (rank[$1.id] ?? Int.max)
            }
        }
        guard updated else {
            throw CommandError.nodeNotFound(parentID)
        }
        return
    }

    guard let pageIndex = document.pages.firstIndex(where: { $0.id == pageID }) else {
        throw CommandError.pageNotFound(pageID)
    }
    document.pages[pageIndex].rootLayers.sort {
        (rank[$0.id] ?? Int.max) < (rank[$1.id] ?? Int.max)
    }
}

private func moveSelectionOneStepTowardFront(_ order: [NodeID], selectedSet: Set<NodeID>) -> [NodeID] {
    var result = order
    guard result.count > 1 else { return result }
    for index in stride(from: result.count - 2, through: 0, by: -1) {
        if selectedSet.contains(result[index]), !selectedSet.contains(result[index + 1]) {
            result.swapAt(index, index + 1)
        }
    }
    return result
}

private func moveSelectionOneStepTowardBack(_ order: [NodeID], selectedSet: Set<NodeID>) -> [NodeID] {
    var result = order
    guard result.count > 1 else { return result }
    for index in 1..<result.count {
        if selectedSet.contains(result[index]), !selectedSet.contains(result[index - 1]) {
            result.swapAt(index, index - 1)
        }
    }
    return result
}

public struct ResizeNodeCommand: EditorCommand {
    public let name: String = "Resize Node"
    public var nodeID: NodeID
    public var newBounds: Rect2D

    public init(nodeID: NodeID, newBounds: Rect2D) {
        self.nodeID = nodeID
        self.newBounds = newBounds
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let oldBounds = node.bounds
        let updated = document.updateNode(with: nodeID) { target in
            target.bounds = newBounds
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return ResizeNodeCommand(nodeID: nodeID, newBounds: oldBounds)
    }
}

public struct SetNodeBoundsCommand: EditorCommand {
    public let name: String = "Set Node Bounds"
    public var nodeID: NodeID
    public var bounds: Rect2D

    public init(nodeID: NodeID, bounds: Rect2D) {
        self.nodeID = nodeID
        self.bounds = bounds
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let oldBounds = node.bounds
        let updated = document.updateNode(with: nodeID) { target in
            target.bounds = bounds
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetNodeBoundsCommand(nodeID: nodeID, bounds: oldBounds)
    }
}

public struct SetTransformCommand: EditorCommand {
    public let name: String = "Set Transform"
    public var nodeID: NodeID
    public var transform: Transform2D

    public init(nodeID: NodeID, transform: Transform2D) {
        self.nodeID = nodeID
        self.transform = transform
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let oldTransform = node.transform
        let updated = document.updateNode(with: nodeID) { target in
            target.transform = transform
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetTransformCommand(nodeID: nodeID, transform: oldTransform)
    }
}

public struct SetStackLayoutCommand: EditorCommand {
    public let name: String = "Set Stack Layout"
    public var nodeID: NodeID
    public var stackLayout: StackLayoutData?

    public init(nodeID: NodeID, stackLayout: StackLayoutData?) {
        self.nodeID = nodeID
        self.stackLayout = stackLayout
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let oldLayout = node.stackLayout
        let updated = document.updateNode(with: nodeID) { target in
            target.stackLayout = stackLayout
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetStackLayoutCommand(nodeID: nodeID, stackLayout: oldLayout)
    }
}

public struct SetStackItemPreferencesCommand: EditorCommand {
    public let name: String = "Set Stack Item Preferences"
    public var nodeID: NodeID
    public var ignoresStackLayout: Bool?
    public var preservesSpaceWhenHidden: Bool?
    public var stackAlignmentOverride: StackAlignment??

    public init(
        nodeID: NodeID,
        ignoresStackLayout: Bool? = nil,
        preservesSpaceWhenHidden: Bool? = nil
        , stackAlignmentOverride: StackAlignment?? = nil
    ) {
        self.nodeID = nodeID
        self.ignoresStackLayout = ignoresStackLayout
        self.preservesSpaceWhenHidden = preservesSpaceWhenHidden
        self.stackAlignmentOverride = stackAlignmentOverride
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let oldIgnores = node.ignoresStackLayout
        let oldPreserves = node.preservesSpaceWhenHidden
        let oldAlignment = node.stackAlignmentOverride
        guard document.updateNode(with: nodeID, { target in
            if let ignoresStackLayout { target.ignoresStackLayout = ignoresStackLayout }
            if let preservesSpaceWhenHidden { target.preservesSpaceWhenHidden = preservesSpaceWhenHidden }
            if let stackAlignmentOverride { target.stackAlignmentOverride = stackAlignmentOverride }
        }) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetStackItemPreferencesCommand(
            nodeID: nodeID,
            ignoresStackLayout: oldIgnores,
            preservesSpaceWhenHidden: oldPreserves
            , stackAlignmentOverride: oldAlignment
        )
    }
}

public struct ReverseStackItemsCommand: EditorCommand {
    public let name: String = "Reverse Stack Items"
    public let nodeID: NodeID

    public init(nodeID: NodeID) {
        self.nodeID = nodeID
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        guard node.children.count > 1 else { return nil }
        guard document.updateNode(with: nodeID, { target in
            target.children.reverse()
        }) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return ReverseStackItemsCommand(nodeID: nodeID)
    }
}

public struct SetPinningCommand: EditorCommand {
    public let name: String = "Set Pinning"
    public var nodeID: NodeID
    public var pinning: PinningData?

    public init(nodeID: NodeID, pinning: PinningData?) {
        self.nodeID = nodeID
        self.pinning = pinning
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let oldPinning = node.pinning
        let updated = document.updateNode(with: nodeID) { target in
            target.pinning = pinning
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetPinningCommand(nodeID: nodeID, pinning: oldPinning)
    }
}

public struct SetFillCommand: EditorCommand {
    public let name: String = "Set Fill"
    public var nodeID: NodeID
    public var fills: [FillStyle]

    public init(nodeID: NodeID, fills: [FillStyle]) {
        self.nodeID = nodeID
        self.fills = fills
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let oldFills = node.fills
        let updated = document.updateNode(with: nodeID) { target in
            target.fills = fills
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetFillCommand(nodeID: nodeID, fills: oldFills)
    }
}

public struct SetStrokeCommand: EditorCommand {
    public let name: String = "Set Stroke"
    public var nodeID: NodeID
    public var strokes: [StrokeStyle]

    public init(nodeID: NodeID, strokes: [StrokeStyle]) {
        self.nodeID = nodeID
        self.strokes = strokes
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let oldStrokes = node.strokes
        let updated = document.updateNode(with: nodeID) { target in
            target.strokes = strokes
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetStrokeCommand(nodeID: nodeID, strokes: oldStrokes)
    }
}

public struct SetEffectsCommand: EditorCommand {
    public let name: String = "Set Effects"
    public var nodeID: NodeID
    public var effects: [EffectStyle]

    public init(nodeID: NodeID, effects: [EffectStyle]) {
        self.nodeID = nodeID
        self.effects = effects
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let oldEffects = node.effects
        let updated = document.updateNode(with: nodeID) { target in
            target.effects = effects
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetEffectsCommand(nodeID: nodeID, effects: oldEffects)
    }
}

public struct SetExportSettingsCommand: EditorCommand {
    public let name: String = "Set Export Settings"
    public var nodeID: NodeID
    public var exportSettings: [ExportSetting]

    public init(nodeID: NodeID, exportSettings: [ExportSetting]) {
        self.nodeID = nodeID
        self.exportSettings = exportSettings
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let oldExportSettings = node.exportSettings
        let updated = document.updateNode(with: nodeID) { target in
            target.exportSettings = exportSettings
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetExportSettingsCommand(nodeID: nodeID, exportSettings: oldExportSettings)
    }
}

public struct SetTextCommand: EditorCommand {
    public let name: String = "Set Text"
    public var nodeID: NodeID
    public var text: TextData

    public init(nodeID: NodeID, text: TextData) {
        self.nodeID = nodeID
        self.text = text
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        guard case .text(let oldText) = node.nodePayload else {
            throw CommandError.unsupportedPayloadChange
        }
        let updated = document.updateNode(with: nodeID) { target in
            target.nodePayload = .text(text)
            if target.fills.first(where: { $0.enabled }) == nil {
                target.fills = [FillStyle(enabled: true, kind: .solid, color: .hex("#000000"), opacity: 1)]
            }
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetTextCommand(nodeID: nodeID, text: oldText)
    }
}

public struct SetPathCommand: EditorCommand {
    public let name: String = "Set Path"
    public var nodeID: NodeID
    public var path: PathData

    public init(nodeID: NodeID, path: PathData) {
        self.nodeID = nodeID
        self.path = path
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        guard case .path(let oldPath) = node.nodePayload else {
            throw CommandError.unsupportedPayloadChange
        }
        let updated = document.updateNode(with: nodeID) { target in
            target.nodePayload = .path(path)
            target.bounds = path.bounds
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return SetPathCommand(nodeID: nodeID, path: oldPath)
    }
}

public struct ConvertToPathCommand: EditorCommand {
    public let name: String = "Convert to Path"
    public var nodeID: NodeID

    public init(nodeID: NodeID) {
        self.nodeID = nodeID
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        guard let path = PathConversionHelper.path(for: node) else {
            throw CommandError.unsupportedPayloadChange
        }
        let oldPayload = node.nodePayload
        let oldBounds = node.bounds
        let updated = document.updateNode(with: nodeID) { target in
            target.nodePayload = .path(path)
            target.bounds = path.bounds
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return RestorePathConversionCommand(nodeID: nodeID, payload: oldPayload, bounds: oldBounds)
    }
}

public struct BooleanOperationCommand: EditorCommand {
    public let name: String = "Boolean Operation"
    public var nodeIDs: [NodeID]
    public var operation: SketchBooleanOperation
    public var resultID: NodeID

    public init(nodeIDs: [NodeID], operation: SketchBooleanOperation, resultID: NodeID = .init()) {
        self.nodeIDs = nodeIDs
        self.operation = operation
        self.resultID = resultID
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        let index = document.index()
        let unsortedLocations = try nodeIDs.map { nodeID -> DocumentIndex.NodeLocation in
            guard let location = index.location(for: nodeID) else {
                throw CommandError.nodeNotFound(nodeID)
            }
            return location
        }

        guard unsortedLocations.count >= 2,
              let firstLocation = unsortedLocations.first,
              unsortedLocations.allSatisfy({ $0.pageID == firstLocation.pageID && $0.parentID == firstLocation.parentID }) else {
            throw CommandError.invalidPlacement
        }

        let locations = unsortedLocations.sorted { lhs, rhs in
            lhs.path.lexicographicallyPrecedes(rhs.path)
        }

        let nodes = try locations.map { location -> DesignNode in
            guard let node = document.node(with: location.nodeID) else {
                throw CommandError.nodeNotFound(location.nodeID)
            }
            return node
        }

        guard nodes.allSatisfy({ node in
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
        }) else {
            throw CommandError.unsupportedPayloadChange
        }

        let insertionLocation = locations[0]
        let originalNodes = try locations.map { location -> (DesignNode, NodePlacement) in
            guard let page = document.page(with: location.pageID),
                  let removed = page.node(with: location.nodeID) else {
                throw CommandError.nodeNotFound(location.nodeID)
            }
            let nodePlacement = NodePlacement(pageID: location.pageID, parentID: location.parentID, index: location.path.last ?? 0)
            return (removed, nodePlacement)
        }

        for location in locations.sorted(by: { $0.path.lexicographicallyPrecedes($1.path) }).reversed() {
            _ = document.removeNode(at: location)
        }

        // Sketch's Boolean command creates a ShapeGroup. The selected layers
        // remain visible in the layer tree and each layer carries the same
        // operation icon that drives the group's non-destructive resolver:
        // the first operand is Add, subsequent operands use the chosen
        // operation. Do not collapse this into a new path; that loses the
        // editable source layers and makes the layer-tree state diverge from
        // Sketch.
        let operands = nodes.enumerated().map { index, node in
            node.withSketchBooleanOperation(index == 0 ? .add : operation)
        }
        let styleSource = operation == .subtract ? nodes.first : nodes.last
        let groupBounds = nodes.dropFirst().reduce(nodes[0].bounds) { $0.union($1.bounds) }
        let resultNode = DesignNode(
            id: resultID,
            name: operation.displayName,
            children: operands,
            bounds: groupBounds,
            fills: styleSource?.fills ?? [],
            strokes: styleSource?.strokes ?? [],
            effects: styleSource?.effects ?? [],
            nodePayload: .group(.init(
                isSketchShapeGroup: true,
                // Add combines paths without a Boolean operation. Use the
                // non-zero fill rule so overlapping additive paths remain
                // filled, matching Sketch instead of turning the overlap
                // into an even-odd hole.
                sketchWindingRule: 0
            ))
        )
        guard document.insertNode(resultNode, intoPage: insertionLocation.pageID, parentID: insertionLocation.parentID, at: insertionLocation.path.last ?? 0) else {
            throw CommandError.pageNotFound(insertionLocation.pageID)
        }

        return ReverseBooleanOperationCommand(
            insertedNodeID: resultNode.id,
            insertedLocation: insertionLocation,
            removedNodes: originalNodes,
            operation: operation,
            resultID: resultID
        )
    }
}

private extension DesignNode {
    func withSketchBooleanOperation(_ operation: SketchBooleanOperation) -> DesignNode {
        var copy = self
        copy.booleanOperation = operation.rawValue
        switch copy.nodePayload {
        case .path(var path):
            path.booleanOperation = operation.rawValue
            copy.nodePayload = .path(path)
        case .rectangle(var rectangle):
            rectangle.booleanOperation = operation.rawValue
            rectangle.customPath?.booleanOperation = operation.rawValue
            copy.nodePayload = .rectangle(rectangle)
        case .ellipse(var ellipse):
            ellipse.booleanOperation = operation.rawValue
            copy.nodePayload = .ellipse(ellipse)
        case .group(var group):
            group.sketchBooleanOperation = operation.rawValue
            copy.nodePayload = .group(group)
        case .text, .image, .artboard, .section, .slice, .symbolInstance:
            break
        }
        return copy
    }
}

public struct SetPathBooleanOperationCommand: EditorCommand {
    public let name: String = "Set Path Boolean Operation"
    public var nodeID: NodeID
    public var operation: SketchBooleanOperation

    public init(nodeID: NodeID, operation: SketchBooleanOperation) {
        self.nodeID = nodeID
        self.operation = operation
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.unsupportedPayloadChange
        }
        let previous: SketchBooleanOperation
        let layerOperation = node.booleanOperation
        switch node.nodePayload {
        case .path(let path):
            previous = SketchBooleanOperation(rawValue: layerOperation ?? path.booleanOperation ?? -1) ?? .add
        case .rectangle(let rectangle) where rectangle.customPath != nil:
            previous = SketchBooleanOperation(rawValue: layerOperation ?? rectangle.customPath?.booleanOperation ?? -1) ?? .add
        case .rectangle(let rectangle):
            previous = SketchBooleanOperation(rawValue: layerOperation ?? rectangle.booleanOperation ?? -1) ?? .add
        case .ellipse(let ellipse):
            previous = SketchBooleanOperation(rawValue: layerOperation ?? ellipse.booleanOperation ?? -1) ?? .add
        case .group(let group) where group.isSketchShapeGroup:
            previous = SketchBooleanOperation(rawValue: layerOperation ?? group.sketchBooleanOperation ?? -1) ?? .add
        default:
            throw CommandError.unsupportedPayloadChange
        }
        let updated = document.updateNode(with: nodeID) { target in
            target.booleanOperation = operation.rawValue
            switch target.nodePayload {
            case .path(var nextPath):
                nextPath.booleanOperation = operation.rawValue
                target.nodePayload = .path(nextPath)
            case .rectangle(var rectangle) where rectangle.customPath != nil:
                rectangle.customPath?.booleanOperation = operation.rawValue
                rectangle.booleanOperation = operation.rawValue
                target.nodePayload = .rectangle(rectangle)
            case .rectangle(var rectangle):
                rectangle.booleanOperation = operation.rawValue
                target.nodePayload = .rectangle(rectangle)
            case .ellipse(var ellipse):
                ellipse.booleanOperation = operation.rawValue
                target.nodePayload = .ellipse(ellipse)
            case .group(var group) where group.isSketchShapeGroup:
                group.sketchBooleanOperation = operation.rawValue
                target.nodePayload = .group(group)
            default:
                break
            }
        }
        guard updated else { throw CommandError.nodeNotFound(nodeID) }
        return SetPathBooleanOperationCommand(nodeID: nodeID, operation: previous)
    }
}

private struct RestorePathConversionCommand: EditorCommand {
    let name: String = "Restore Path Conversion"
    var nodeID: NodeID
    var payload: NodePayload
    var bounds: Rect2D

    func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        let updated = document.updateNode(with: nodeID) { target in
            target.nodePayload = payload
            target.bounds = bounds
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return ConvertToPathCommand(nodeID: nodeID)
    }
}

private struct ReverseBooleanOperationCommand: EditorCommand {
    let name: String = "Reverse Boolean Operation"
    var insertedNodeID: NodeID
    var insertedLocation: DocumentIndex.NodeLocation
    var removedNodes: [(DesignNode, NodePlacement)]
    var operation: SketchBooleanOperation
    var resultID: NodeID

    func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard document.node(with: insertedNodeID) != nil,
              document.removeNode(at: insertedLocation) != nil else {
            throw CommandError.nodeNotFound(insertedNodeID)
        }
        for (node, placement) in removedNodes.sorted(by: { $0.1.index < $1.1.index }) {
            guard document.insertNode(node, intoPage: placement.pageID, parentID: placement.parentID, at: placement.index) else {
                throw CommandError.pageNotFound(placement.pageID)
            }
        }
        return BooleanOperationCommand(nodeIDs: removedNodes.map { $0.0.id }, operation: operation, resultID: resultID)
    }
}

private enum PathConversionHelper {
    static func booleanPath(for node: DesignNode) -> PathData? {
        switch node.nodePayload {
        case .rectangle, .ellipse:
            return path(for: node)
        case .path(let path):
            return path.isClosed ? path : nil
        case .artboard, .section, .slice, .text, .image, .group, .symbolInstance:
            return nil
        }
    }

    static func path(for node: DesignNode) -> PathData? {
        switch node.nodePayload {
        case .path(let path):
            return path
        case .rectangle:
            return PathData(contours: [PathContour(points: rectContour(node.bounds))], isClosed: true)
        case .ellipse:
            return PathData(contours: [PathContour(points: ellipseContour(node.bounds))], isClosed: true)
        case .artboard:
            return PathData(contours: [PathContour(points: rectContour(node.bounds))], isClosed: true)
        case .section:
            return PathData(contours: [PathContour(points: rectContour(node.bounds))], isClosed: true)
        case .slice:
            return PathData(contours: [PathContour(points: rectContour(node.bounds))], isClosed: true)
        case .text, .image:
            return PathData(contours: [PathContour(points: rectContour(node.bounds))], isClosed: true)
        case .group, .symbolInstance:
            return nil
        }
    }

    private static func rectContour(_ bounds: Rect2D) -> [PathPoint] {
        let rect = bounds.normalized
        return [
            PathPoint(position: .init(x: rect.minX, y: rect.minY)),
            PathPoint(position: .init(x: rect.maxX, y: rect.minY)),
            PathPoint(position: .init(x: rect.maxX, y: rect.maxY)),
            PathPoint(position: .init(x: rect.minX, y: rect.maxY))
        ]
    }

    private static func ellipseContour(_ bounds: Rect2D, segments: Int = 32) -> [PathPoint] {
        let rect = bounds.normalized
        let center = rect.center
        let rx = rect.size.width * 0.5
        let ry = rect.size.height * 0.5
        return (0..<max(segments, 8)).map { index in
            let angle = Double(index) / Double(max(segments, 8)) * Double.pi * 2
            return PathPoint(
                position: Point2D(
                    x: center.x + cos(angle) * rx,
                    y: center.y + sin(angle) * ry
                )
            )
        }
    }
}

public struct RenameNodeCommand: EditorCommand {
    public let name: String = "Rename Node"
    public var nodeID: NodeID
    public var newName: String

    public init(nodeID: NodeID, newName: String) {
        self.nodeID = nodeID
        self.newName = newName
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard let node = document.node(with: nodeID) else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let oldName = node.name
        let updated = document.updateNode(with: nodeID) { target in
            target.name = newName
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return RenameNodeCommand(nodeID: nodeID, newName: oldName)
    }
}

public struct ToggleVisibilityCommand: EditorCommand {
    public let name: String = "Toggle Visibility"
    public var nodeID: NodeID
    public var pageID: NodeID?

    public init(nodeID: NodeID, pageID: NodeID? = nil) {
        self.nodeID = nodeID
        self.pageID = pageID
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        let updated: Bool
        if let pageID {
            guard let pageIndex = document.pages.firstIndex(where: { $0.id == pageID }) else {
                throw CommandError.pageNotFound(pageID)
            }
            updated = document.pages[pageIndex].updateNode(with: nodeID) { target in
                target.visibility.toggle()
            }
        } else {
            updated = document.updateNode(with: nodeID) { target in
                target.visibility.toggle()
            }
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return ToggleVisibilityCommand(nodeID: nodeID, pageID: pageID)
    }
}

public struct ToggleLockedCommand: EditorCommand {
    public let name: String = "Toggle Locked"
    public var nodeID: NodeID

    public init(nodeID: NodeID) {
        self.nodeID = nodeID
    }

    public func apply(to document: inout DesignDocument) throws -> (any EditorCommand)? {
        guard document.node(with: nodeID) != nil else {
            throw CommandError.nodeNotFound(nodeID)
        }
        let updated = document.updateNode(with: nodeID) { target in
            target.locked.toggle()
        }
        guard updated else {
            throw CommandError.nodeNotFound(nodeID)
        }
        return ToggleLockedCommand(nodeID: nodeID)
    }
}
