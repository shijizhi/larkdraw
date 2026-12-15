import EditorCommands
import EditorCore
import EditorInteraction
import Testing

@MainActor
@Test func artboardToolCreatesArtboardNodes() throws {
    let pageID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(id: pageID, name: "Page 1")
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.setTool(.artboard)
    session.mouseDown(at: Point2D(x: 80, y: 90))
    session.mouseDragged(at: Point2D(x: 420, y: 300))
    session.mouseUp(at: Point2D(x: 420, y: 300))

    let node = try #require(session.currentNodes().first)
    guard case .artboard = node.nodePayload else {
        Issue.record("Expected artboard payload")
        return
    }

    #expect(node.bounds.origin.x == 80)
    #expect(node.bounds.origin.y == 90)
    #expect(node.bounds.size.width == 340)
    #expect(node.bounds.size.height == 210)
}

@MainActor
@Test func pageSelectionSwitchesCurrentPage() throws {
    let firstPageID = NodeID()
    let secondPageID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(id: firstPageID, name: "Page 1"),
                DesignPage(id: secondPageID, name: "Page 2")
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: firstPageID)

    try dispatcher.execute(
        CreateNodeCommand(
            pageID: secondPageID,
            node: DesignNode(
                name: "Rectangle",
                bounds: .init(origin: .init(x: 10, y: 10), size: .init(width: 40, height: 30)),
                nodePayload: .rectangle(.init())
            )
        )
    )

    session.selectPage(secondPageID)
    #expect(session.selectedPageID == secondPageID)
    #expect(session.currentNodes().count == 1)
}

@MainActor
@Test func deletingSelectedPageFallsBackToNeighbor() throws {
    let firstPageID = NodeID()
    let secondPageID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(id: firstPageID, name: "Page 1"),
                DesignPage(id: secondPageID, name: "Page 2")
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: secondPageID)

    session.deletePage(secondPageID)

    #expect(session.selectedPageID == firstPageID)
    #expect(session.document.pages.count == 1)
    #expect(session.document.page(with: secondPageID) == nil)
}

@MainActor
@Test func artboardPropertiesUpdateThroughSession() throws {
    let pageID = NodeID()
    let artboardID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    name: "Page 1",
                    rootLayers: [
                        DesignNode(
                            id: artboardID,
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 20, y: 30), size: .init(width: 360, height: 240)),
                            nodePayload: .artboard(.init(backgroundColor: "#FFFFFF"))
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.selectNodeInDocument(artboardID)

    session.resizeSelectedNode(to: .init(width: 640, height: 480))
    session.setSelectedArtboardBackground("#EEF2FF")

    let updatedNode = try #require(session.document.node(with: artboardID))
    #expect(updatedNode.bounds.size.width == 640)
    #expect(updatedNode.bounds.size.height == 480)
    guard case .artboard(let artboard) = updatedNode.nodePayload else {
        Issue.record("Expected artboard payload")
        return
    }
    #expect(artboard.backgroundColor == "#EEF2FF")
}
