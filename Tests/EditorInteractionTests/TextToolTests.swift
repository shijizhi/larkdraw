import EditorCommands
import EditorCore
import EditorInteraction
import Foundation
import Testing

@MainActor
@Test func textToolCreatesEditableTextNodes() throws {
    let pageID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(id: pageID, name: "Page 1")
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.setTool(.text)
    session.mouseDown(at: Point2D(x: 120, y: 140))
    session.appendText("Hello")
    session.insertNewlineInText()
    session.appendText("World")
    session.endTextEditing()

    let node = try #require(session.currentNodes().first)
    guard case .text(let text) = node.nodePayload else {
        Issue.record("Expected text payload")
        return
    }

    #expect(text.content.contains("Hello"))
    #expect(text.content.contains("World"))
    #expect(node.bounds.origin.x == 120)
    #expect(node.bounds.origin.y == 140)
    #expect(session.editingTextNodeID == nil)
}

@Test func setTextCommandPersistsTypographyAttributes() throws {
    let pageID = NodeID()
    let nodeID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: nodeID,
                            name: "Text",
                            bounds: .init(origin: .init(x: 20, y: 30), size: .init(width: 240, height: 80)),
                            nodePayload: .text(.init(content: "Title"))
                        )
                    ]
                )
            ]
        )
    )

    try dispatcher.setText(
        TextData(
            content: "Hello, world",
            fontName: "Helvetica Neue",
            fontSize: 28,
            fontWeight: 0.4,
            lineSpacing: 6
        ),
        for: nodeID
    )

    let node = try #require(dispatcher.document.node(with: nodeID))
    guard case .text(let text) = node.nodePayload else {
        Issue.record("Expected text payload")
        return
    }

    #expect(text.content == "Hello, world")
    #expect(text.fontName == "Helvetica Neue")
    #expect(text.fontSize == 28)
    #expect(text.fontWeight == 0.4)
    #expect(text.lineSpacing == 6)
}
