import EditorCore
import Testing

@Test func sceneBuilderProducesChangeSets() {
    let pageID = NodeID()
    let nodeID = NodeID()
    let builder = SceneBuilder()

    let initialDocument = DesignDocument(
        pages: [
            DesignPage(
                id: pageID,
                rootLayers: [
                    DesignNode(
                        id: nodeID,
                        name: "Rectangle",
                        bounds: .init(origin: .init(x: 10, y: 20), size: .init(width: 120, height: 80)),
                        fills: [
                            FillStyle(color: .hex("#4F8CFF"), opacity: 1)
                        ],
                        nodePayload: .rectangle(.init())
                    )
                ]
            )
        ]
    )

    let initialScene = builder.build(from: initialDocument, pageID: pageID)
    #expect(initialScene.changeSet.insertedNodeIDs.contains(nodeID))
    #expect(initialScene.rootNodes.count == 1)
    #expect(initialScene.bounds(for: [nodeID])?.size.width == 120)

    let updatedDocument = DesignDocument(
        pages: [
            DesignPage(
                id: pageID,
                rootLayers: [
                    DesignNode(
                        id: nodeID,
                        name: "Rectangle",
                        transform: .init(translation: .init(x: 4, y: 6)),
                        bounds: .init(origin: .init(x: 20, y: 30), size: .init(width: 150, height: 100)),
                        fills: [
                            FillStyle(color: .hex("#F9B36D"), opacity: 1)
                        ],
                        nodePayload: .rectangle(.init())
                    )
                ]
            )
        ]
    )

    let updatedScene = builder.build(from: updatedDocument, pageID: pageID)
    #expect(updatedScene.changeSet.geometryChanged.contains(nodeID))
    #expect(updatedScene.changeSet.transformChanged.contains(nodeID))
    #expect(updatedScene.changeSet.styleChanged.contains(nodeID))
    #expect(updatedScene.bounds(for: [nodeID])?.origin.x == 20)
}

@Test func colorVariablesResolveAndInvalidateBoundMetalSceneStyles() {
    let pageID = NodeID()
    let nodeID = NodeID()
    let variable = ColorVariable(id: .init(rawValue: "titles"), name: "Titles", color: .hex("#202020"))
    let node = DesignNode(
        id: nodeID,
        bounds: .init(origin: .init(), size: .init(width: 100, height: 100)),
        fills: [.init(color: .hex("#000000"), colorVariableID: variable.id)],
        nodePayload: .rectangle(.init())
    )
    let builder = SceneBuilder()
    var document = DesignDocument(
        pages: [.init(id: pageID, rootLayers: [node])],
        documentSettings: .init(colorVariables: [variable])
    )

    let first = builder.build(from: document, pageID: pageID)
    #expect(first.rootNodes[0].fills[0].color == .hex("#202020"))

    document.documentSettings.colorVariables[0].color = .hex("#FF5500")
    let second = builder.build(from: document, pageID: pageID)
    #expect(second.rootNodes[0].fills[0].color == .hex("#FF5500"))
    #expect(second.changeSet.styleChanged.contains(nodeID))
}
