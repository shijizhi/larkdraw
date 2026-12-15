import Foundation

public struct DocumentChangeSet: Hashable, Sendable {
    public var insertedNodeIDs: Set<NodeID>
    public var removedNodeIDs: Set<NodeID>
    public var geometryChanged: Set<NodeID>
    public var styleChanged: Set<NodeID>
    public var transformChanged: Set<NodeID>
    public var hierarchyChanged: Set<NodeID>
    public var textChanged: Set<NodeID>

    public init(
        insertedNodeIDs: Set<NodeID> = [],
        removedNodeIDs: Set<NodeID> = [],
        geometryChanged: Set<NodeID> = [],
        styleChanged: Set<NodeID> = [],
        transformChanged: Set<NodeID> = [],
        hierarchyChanged: Set<NodeID> = [],
        textChanged: Set<NodeID> = []
    ) {
        self.insertedNodeIDs = insertedNodeIDs
        self.removedNodeIDs = removedNodeIDs
        self.geometryChanged = geometryChanged
        self.styleChanged = styleChanged
        self.transformChanged = transformChanged
        self.hierarchyChanged = hierarchyChanged
        self.textChanged = textChanged
    }

    public var dirtyNodeIDs: Set<NodeID> {
        insertedNodeIDs
            .union(removedNodeIDs)
            .union(geometryChanged)
            .union(styleChanged)
            .union(transformChanged)
            .union(hierarchyChanged)
            .union(textChanged)
    }

    public var isEmpty: Bool {
        dirtyNodeIDs.isEmpty
    }
}

public struct RenderNode: Hashable, Sendable {
    public var id: NodeID
    public var name: String
    public var bounds: Rect2D
    public var transform: Transform2D
    public var booleanOperation: Int?
    public var visibility: Bool
    public var locked: Bool
    public var opacity: Double
    public var blendMode: String
    public var fills: [FillStyle]
    public var strokes: [StrokeStyle]
    public var effects: [EffectStyle]
    public var nodePayload: NodePayload
    public var isMask: Bool
    public var stackLayering: StackLayering?
    public var children: [RenderNode]

    public init(
        id: NodeID,
        name: String,
        bounds: Rect2D,
        transform: Transform2D,
        booleanOperation: Int? = nil,
        visibility: Bool,
        locked: Bool,
        opacity: Double,
        blendMode: String = "normal",
        fills: [FillStyle],
        strokes: [StrokeStyle],
        effects: [EffectStyle],
        nodePayload: NodePayload,
        isMask: Bool = false,
        stackLayering: StackLayering? = nil,
        children: [RenderNode] = []
    ) {
        self.id = id
        self.name = name
        self.bounds = bounds
        self.transform = transform
        self.booleanOperation = booleanOperation
        self.visibility = visibility
        self.locked = locked
        self.opacity = opacity
        self.blendMode = blendMode
        self.fills = fills
        self.strokes = strokes
        self.effects = effects
        self.nodePayload = nodePayload
        self.isMask = isMask
        self.stackLayering = stackLayering
        self.children = children
    }
}

public struct RenderScene: Hashable, Sendable {
    public var pageID: NodeID
    public var pageName: String
    public var pageBounds: Rect2D
    public var rootNodes: [RenderNode]
    public var changeSet: DocumentChangeSet
    public var revision: Int

    public init(
        pageID: NodeID,
        pageName: String,
        pageBounds: Rect2D,
        rootNodes: [RenderNode],
        changeSet: DocumentChangeSet,
        revision: Int
    ) {
        self.pageID = pageID
        self.pageName = pageName
        self.pageBounds = pageBounds
        self.rootNodes = rootNodes
        self.changeSet = changeSet
        self.revision = revision
    }

    public var allNodeIDs: Set<NodeID> {
        var ids: Set<NodeID> = []
        func visit(_ node: RenderNode) {
            ids.insert(node.id)
            node.children.forEach(visit)
        }
        rootNodes.forEach(visit)
        return ids
    }

    public func bounds(for nodeIDs: Set<NodeID>) -> Rect2D? {
        var rect: Rect2D?
        func visit(_ node: RenderNode) {
            if nodeIDs.contains(node.id) {
                rect = rect.map { $0.union(node.bounds) } ?? node.bounds
            }
            node.children.forEach(visit)
        }
        rootNodes.forEach(visit)
        return rect
    }
}

public final class SceneBuilder {
    private struct NodeSnapshot: Hashable {
        var id: NodeID
        var name: String
        var parentID: NodeID?
        var path: [Int]
        var bounds: Rect2D
        var transform: Transform2D
        var visibility: Bool
        var locked: Bool
        var opacity: Double
        var blendMode: String
        var fills: [FillStyle]
        var strokes: [StrokeStyle]
        var effects: [EffectStyle]
        var payload: NodePayload
        var isMask: Bool
        var stackLayering: StackLayering?
    }

    private struct Snapshot: Hashable {
        var pageID: NodeID
        var pageName: String
        var pageBounds: Rect2D
        var nodes: [NodeID: NodeSnapshot]
        var colorVariables: [ColorVariable]
    }

    private var previousSnapshot: Snapshot?
    private var revision: Int = 0

    public init() {}

    public func build(from document: DesignDocument, pageID: NodeID) -> RenderScene {
        let buildStart = DispatchTime.now().uptimeNanoseconds
        let page = document.page(with: pageID)
        let pageLookupMs = Double(DispatchTime.now().uptimeNanoseconds - buildStart) / 1_000_000
        let colorsByID = Dictionary(uniqueKeysWithValues: document.documentSettings.colorVariables.map { ($0.id, $0.color) })
        let colorMapMs = Double(DispatchTime.now().uptimeNanoseconds - buildStart) / 1_000_000
        let currentSnapshot = snapshot(for: page, pageID: pageID, colorVariables: document.documentSettings.colorVariables)
        let snapshotMs = Double(DispatchTime.now().uptimeNanoseconds - buildStart) / 1_000_000
        let changeSet = diff(from: previousSnapshot, to: currentSnapshot)
        let diffMs = Double(DispatchTime.now().uptimeNanoseconds - buildStart) / 1_000_000
        previousSnapshot = currentSnapshot
        revision += 1

        let scene = RenderScene(
            pageID: pageID,
            pageName: currentSnapshot.pageName,
            pageBounds: currentSnapshot.pageBounds,
            rootNodes: page?.rootLayers.map { renderNode(from: $0, colorsByID: colorsByID) } ?? [],
            changeSet: changeSet,
            revision: revision
        )
        let renderNodeMs = Double(DispatchTime.now().uptimeNanoseconds - buildStart) / 1_000_000
        print("[ScenePerf] page=\(scene.pageName) lookupMs=\(String(format: "%.2f", pageLookupMs)) colorMapMs=\(String(format: "%.2f", colorMapMs)) snapshotMs=\(String(format: "%.2f", snapshotMs)) diffMs=\(String(format: "%.2f", diffMs)) renderNodeMs=\(String(format: "%.2f", renderNodeMs)) snapshotNodes=\(currentSnapshot.nodes.count)")
        return scene
    }

    private func snapshot(for page: DesignPage?, pageID: NodeID, colorVariables: [ColorVariable]) -> Snapshot {
        var nodes: [NodeID: NodeSnapshot] = [:]
        let pageName = page?.name ?? "Page"
        let pageBounds = Rect2D(origin: .init(), size: page?.pageSettings.size ?? .init())

        func visit(_ node: DesignNode, parentID: NodeID?, path: [Int]) {
            nodes[node.id] = NodeSnapshot(
                id: node.id,
                name: node.name,
                parentID: parentID,
                path: path,
                bounds: node.bounds,
                transform: node.transform,
                visibility: node.visibility,
                locked: node.locked,
                opacity: node.opacity,
                blendMode: node.blendMode,
                fills: node.fills,
                strokes: node.strokes,
                effects: node.effects,
                payload: node.nodePayload,
                isMask: node.isMask,
                stackLayering: node.stackLayout?.layering
            )
            for index in node.children.indices {
                visit(node.children[index], parentID: node.id, path: path + [index])
            }
        }

        guard let page else {
            return Snapshot(pageID: pageID, pageName: pageName, pageBounds: pageBounds, nodes: nodes, colorVariables: colorVariables)
        }

        for index in page.rootLayers.indices {
            visit(page.rootLayers[index], parentID: nil, path: [index])
        }

        return Snapshot(pageID: pageID, pageName: page.name, pageBounds: pageBounds, nodes: nodes, colorVariables: colorVariables)
    }

    private func diff(from previous: Snapshot?, to current: Snapshot) -> DocumentChangeSet {
        guard let previous else {
            return DocumentChangeSet(insertedNodeIDs: Set(current.nodes.keys))
        }

        let previousIDs = Set(previous.nodes.keys)
        let currentIDs = Set(current.nodes.keys)

        var changeSet = DocumentChangeSet(
            insertedNodeIDs: currentIDs.subtracting(previousIDs),
            removedNodeIDs: previousIDs.subtracting(currentIDs)
        )

        let commonIDs = previousIDs.intersection(currentIDs)
        if previous.colorVariables != current.colorVariables {
            changeSet.styleChanged.formUnion(commonIDs)
        }
        for nodeID in commonIDs {
            guard let oldNode = previous.nodes[nodeID], let newNode = current.nodes[nodeID] else {
                continue
            }
            if oldNode.bounds != newNode.bounds {
                changeSet.geometryChanged.insert(nodeID)
            }
            if oldNode.transform != newNode.transform {
                changeSet.transformChanged.insert(nodeID)
            }
            if oldNode.visibility != newNode.visibility ||
                oldNode.name != newNode.name ||
                oldNode.locked != newNode.locked ||
                oldNode.opacity != newNode.opacity ||
                oldNode.blendMode != newNode.blendMode ||
                oldNode.isMask != newNode.isMask ||
                oldNode.fills != newNode.fills ||
                oldNode.strokes != newNode.strokes ||
                oldNode.effects != newNode.effects {
                changeSet.styleChanged.insert(nodeID)
            }
            if oldNode.stackLayering != newNode.stackLayering {
                changeSet.styleChanged.insert(nodeID)
            }
            if oldNode.parentID != newNode.parentID || oldNode.path != newNode.path {
                changeSet.hierarchyChanged.insert(nodeID)
            }
            if oldNode.payload != newNode.payload {
                changeSet.textChanged.insert(nodeID)
            }
        }

        return changeSet
    }

    private func renderNode(from node: DesignNode, colorsByID: [ColorVariableID: ColorValue]) -> RenderNode {
        let fills = node.fills.map { fill -> FillStyle in
            var resolved = fill
            if let variableID = fill.colorVariableID, let color = colorsByID[variableID] {
                resolved.color = color
            }
            resolved.gradient.stops = resolved.gradient.stops.map { stop in
                guard let variableID = stop.colorVariableID, let color = colorsByID[variableID] else { return stop }
                var resolvedStop = stop
                resolvedStop.color = color
                return resolvedStop
            }
            return resolved
        }
        let strokes = node.strokes.map { stroke -> StrokeStyle in
            guard let variableID = stroke.colorVariableID, let color = colorsByID[variableID] else { return stroke }
            var resolved = stroke
            resolved.color = color
            return resolved
        }
        let effects = node.effects.map { effect -> EffectStyle in
            guard let variableID = effect.colorVariableID, let color = colorsByID[variableID] else { return effect }
            var resolved = effect
            resolved.color = color
            return resolved
        }
        return RenderNode(
            id: node.id,
            name: node.name,
            bounds: node.bounds,
            transform: node.transform,
            booleanOperation: node.booleanOperation,
            visibility: node.visibility,
            locked: node.locked,
            opacity: node.opacity,
            blendMode: node.blendMode,
            fills: fills,
            strokes: strokes,
            effects: effects,
            nodePayload: node.nodePayload,
            isMask: node.isMask,
            stackLayering: node.stackLayout?.layering,
            children: node.children.map { renderNode(from: $0, colorsByID: colorsByID) }
        )
    }
}
