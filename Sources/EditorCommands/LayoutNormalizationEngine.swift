import EditorCore

enum LayoutNormalizationEngine {
    static func normalize(document: inout DesignDocument) {
        for pageIndex in document.pages.indices {
            var seenNodeIDs: Set<NodeID> = []
            document.pages[pageIndex].rootLayers = normalize(
                nodes: document.pages[pageIndex].rootLayers,
                parentID: nil,
                seenNodeIDs: &seenNodeIDs
            )
        }
    }

    private static func normalize(
        nodes: [DesignNode],
        parentID: NodeID?,
        seenNodeIDs: inout Set<NodeID>
    ) -> [DesignNode] {
        nodes.compactMap { originalNode in
            guard seenNodeIDs.insert(originalNode.id).inserted else { return nil }
            var node = originalNode
            normalize(node: &node, parentID: parentID, seenNodeIDs: &seenNodeIDs)
            return node
        }
    }

    private static func normalize(
        node: inout DesignNode,
        parentID: NodeID?,
        seenNodeIDs: inout Set<NodeID>
    ) {
        node.parentID = parentID

        if node.nodePayload.isArtboardContainer {
            node.layoutWidthSizing = .fixed
            node.layoutHeightSizing = .fixed
            node.layoutWidthRelative = nil
            node.layoutHeightRelative = nil
        }

        node.children = normalize(
            nodes: node.children,
            parentID: node.id,
            seenNodeIDs: &seenNodeIDs
        )
    }
}
