import Foundation

public struct DocumentIndex: Hashable, Sendable {
    public struct NodeLocation: Hashable, Sendable {
        public var pageID: NodeID
        public var path: [Int]
        public var nodeID: NodeID
        public var parentID: NodeID?

        public init(
            pageID: NodeID,
            path: [Int],
            nodeID: NodeID,
            parentID: NodeID?
        ) {
            self.pageID = pageID
            self.path = path
            self.nodeID = nodeID
            self.parentID = parentID
        }
    }

    public var pageIDs: [NodeID]
    public var nodeLocations: [NodeID: NodeLocation]
    public var styleIDs: [StyleID]
    public var assetIDs: [AssetID]
    public var diagnostics: [DocumentIndexDiagnostic]

    public init(
        pageIDs: [NodeID] = [],
        nodeLocations: [NodeID: NodeLocation] = [:],
        styleIDs: [StyleID] = [],
        assetIDs: [AssetID] = [],
        diagnostics: [DocumentIndexDiagnostic] = []
    ) {
        self.pageIDs = pageIDs
        self.nodeLocations = nodeLocations
        self.styleIDs = styleIDs
        self.assetIDs = assetIDs
        self.diagnostics = diagnostics
    }

    public func location(for nodeID: NodeID) -> NodeLocation? {
        nodeLocations[nodeID]
    }

    public static func build(from document: DesignDocument) -> DocumentIndex {
        var builder = Builder()
        builder.visit(document)
        return builder.makeIndex()
    }

    private struct Builder {
        var pageIDs: [NodeID] = []
        var nodeLocations: [NodeID: NodeLocation] = [:]
        var styleIDs: [StyleID] = []
        var assetIDs: [AssetID] = []
        var diagnostics: [DocumentIndexDiagnostic] = []
        var seenPageIDs: Set<NodeID> = []
        var seenNodeIDs: Set<NodeID> = []

        mutating func visit(_ document: DesignDocument) {
            for pageIndex in document.pages.indices {
                visitPage(document.pages[pageIndex], pageIndex: pageIndex)
            }
        }

        mutating func visitPage(_ page: DesignPage, pageIndex: Int) {
            if !seenPageIDs.insert(page.id).inserted {
                diagnostics.append(.duplicatePageID(page.id))
            }
            pageIDs.append(page.id)

            for rootIndex in page.rootLayers.indices {
                visitNode(
                    page.rootLayers[rootIndex],
                    pageID: page.id,
                    path: [rootIndex],
                    parentID: nil
                )
            }
        }

        mutating func visitNode(
            _ node: DesignNode,
            pageID: NodeID,
            path: [Int],
            parentID: NodeID?
        ) {
            if !seenNodeIDs.insert(node.id).inserted {
                diagnostics.append(.duplicateNodeID(node.id))
            }
            nodeLocations[node.id] = NodeLocation(
                pageID: pageID,
                path: path,
                nodeID: node.id,
                parentID: parentID
            )

            if node.parentID != parentID {
                diagnostics.append(.mismatchedParentID(nodeID: node.id, expected: parentID, actual: node.parentID))
            }

            for childIndex in node.children.indices {
                visitNode(
                    node.children[childIndex],
                    pageID: pageID,
                    path: path + [childIndex],
                    parentID: node.id
                )
            }
        }

        func makeIndex() -> DocumentIndex {
            DocumentIndex(
                pageIDs: pageIDs,
                nodeLocations: nodeLocations,
                styleIDs: styleIDs,
                assetIDs: assetIDs,
                diagnostics: diagnostics
            )
        }
    }
}

public enum DocumentIndexDiagnostic: Hashable, Sendable {
    case duplicatePageID(NodeID)
    case duplicateNodeID(NodeID)
    case mismatchedParentID(nodeID: NodeID, expected: NodeID?, actual: NodeID?)
}
