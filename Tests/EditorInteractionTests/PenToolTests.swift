import EditorCommands
import EditorCore
import EditorInteraction
import Foundation
import Testing

@MainActor
@Test func penToolCreatesAnOpenPath() throws {
    let pageID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(id: pageID, name: "Page 1")
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.setTool(.pen)
    session.mouseDown(at: .init(x: 40, y: 40))
    session.mouseDragged(at: .init(x: 80, y: 60))
    session.mouseDown(at: .init(x: 120, y: 100))
    session.mouseDragged(at: .init(x: 150, y: 130))
    session.finishPenPath()

    let node = try #require(session.currentNodes().first)
    guard case .path(let path) = node.nodePayload else {
        Issue.record("Expected path payload")
        return
    }

    #expect(path.points.count == 2)
    #expect(path.isClosed == false)
    #expect(node.bounds.origin.x == 40)
    #expect(node.bounds.origin.y == 40)
}

@MainActor
@Test func pencilToolCreatesFreehandPathAndReturnsToSelect() throws {
    let pageID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(id: pageID, name: "Page 1")
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.setTool(.pencil)
    session.mouseDown(at: .init(x: 20, y: 20))
    session.mouseDragged(at: .init(x: 40, y: 35))
    session.mouseDragged(at: .init(x: 70, y: 42))
    session.mouseUp(at: .init(x: 90, y: 60))

    let node = try #require(session.currentNodes().first)
    guard case .path(let path) = node.nodePayload else {
        Issue.record("Expected path payload")
        return
    }

    #expect(node.name == "Pencil")
    #expect(path.isClosed == false)
    #expect(path.points.count >= 2)
    #expect(node.fills.isEmpty)
    #expect(node.strokes.first?.enabled == true)
    #expect(node.strokes.first?.color == .hex("#2F3437"))
    #expect(node.strokes.first?.width == 1)
    #expect(node.strokes.first?.lineCap == .round)
    #expect(session.tool == .select)
    #expect(session.selection.primaryNodeID == node.id)
}

@MainActor
@Test func switchingToolsExitsVectorEditingState() throws {
    let pageID = NodeID()
    let pathID = NodeID()
    let pointID = UUID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: pathID,
                            name: "Path",
                            bounds: .init(origin: .init(x: 10, y: 10), size: .init(width: 100, height: 60)),
                            nodePayload: .path(PathData(points: [
                                PathPoint(id: pointID, position: .init(x: 20, y: 20)),
                                PathPoint(position: .init(x: 100, y: 60))
                            ], isClosed: false))
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.beginVectorEditing(nodeID: pathID)
    session.mouseDown(at: .init(x: 20, y: 20))

    #expect(session.selection.editingNodeID == pathID)
    #expect(session.selection.selectedPathPointIDs.contains(pointID))

    session.setTool(.rectangle)

    #expect(session.selection.editingNodeID == nil)
    #expect(session.selection.selectedPathPointIDs.isEmpty)
}

@MainActor
@Test func moveToolModeExitsVectorEditingState() throws {
    let pageID = NodeID()
    let pathID = NodeID()
    let pointID = UUID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: pathID,
                            name: "Path",
                            bounds: .init(origin: .init(x: 10, y: 10), size: .init(width: 100, height: 60)),
                            nodePayload: .path(PathData(points: [
                                PathPoint(id: pointID, position: .init(x: 20, y: 20)),
                                PathPoint(position: .init(x: 100, y: 60))
                            ], isClosed: false))
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.beginVectorEditing(nodeID: pathID)
    session.mouseDown(at: .init(x: 20, y: 20))

    #expect(session.selection.editingNodeID == pathID)
    #expect(session.selection.selectedPathPointIDs.contains(pointID))

    session.setMoveToolMode(.scale)

    #expect(session.tool == .select)
    #expect(session.moveToolMode == .scale)
    #expect(session.selection.editingNodeID == nil)
    #expect(session.selection.selectedPathPointIDs.isEmpty)
}

@MainActor
@Test func pathPointDraggingUpdatesPointGeometry() throws {
    let pageID = NodeID()
    let pathID = NodeID()
    let pointID = UUID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: pathID,
                            name: "Path",
                            bounds: .init(origin: .init(x: 10, y: 10), size: .init(width: 100, height: 60)),
                            nodePayload: .path(PathData(points: [
                                PathPoint(id: pointID, position: .init(x: 20, y: 20)),
                                PathPoint(position: .init(x: 80, y: 30)),
                                PathPoint(position: .init(x: 100, y: 60))
                            ]))
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.setTool(.select)
    session.mouseDown(at: Point2D(x: 20, y: 20), clickCount: 2)
    session.mouseDragged(at: Point2D(x: 30, y: 35))
    session.mouseUp(at: Point2D(x: 30, y: 35))

    let updated = try #require(session.dispatcher.document.node(with: pathID))
    guard case .path(let path) = updated.nodePayload else {
        Issue.record("Expected path payload")
        return
    }

    #expect(session.selection.editingNodeID == pathID)
    #expect(session.selection.selectedPathPointIDs.contains(pointID))
    #expect(path.points[0].position.x == 30)
    #expect(path.points[0].position.y == 35)
    #expect(updated.bounds.origin.x == 30)
    #expect(updated.bounds.origin.y == 30)
}

@MainActor
@Test func vectorEditingCanStartFromSelectedPath() throws {
    let pageID = NodeID()
    let pathID = NodeID()
    let pointID = UUID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: pathID,
                            name: "Path",
                            bounds: .init(origin: .init(x: 10, y: 10), size: .init(width: 100, height: 60)),
                            nodePayload: .path(PathData(points: [
                                PathPoint(id: pointID, position: .init(x: 20, y: 20)),
                                PathPoint(position: .init(x: 80, y: 30)),
                                PathPoint(position: .init(x: 100, y: 60))
                            ]))
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.replaceSelection(with: pathID)
    session.beginVectorEditingSelectedNode()

    #expect(session.selection.editingNodeID == pathID)
    #expect(session.selection.selectedPathPointIDs.isEmpty)

    session.mouseDown(at: Point2D(x: 20, y: 20))
    #expect(session.selection.selectedPathPointIDs.contains(pointID))

    session.endVectorEditing()
    #expect(session.selection.editingNodeID == nil)
    #expect(session.selection.selectedPathPointIDs.isEmpty)
}
