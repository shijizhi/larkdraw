import EditorCommands
import EditorCore
import Testing

@Test func createAndRenamePagesAreUndoable() throws {
    let firstPageID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(id: firstPageID, name: "Page 1")
            ]
        )
    )

    let secondPage = DesignPage(name: "Page 2")
    try dispatcher.createPage(secondPage)
    #expect(dispatcher.document.pages.count == 2)

    try dispatcher.renamePage(secondPage.id, to: "Landing")
    #expect(dispatcher.document.page(with: secondPage.id)?.name == "Landing")

    try dispatcher.undo()
    #expect(dispatcher.document.page(with: secondPage.id)?.name == "Page 2")

    try dispatcher.undo()
    #expect(dispatcher.document.pages.count == 1)
}

@Test func deletePageIsUndoable() throws {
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

    try dispatcher.deletePage(secondPageID)
    #expect(dispatcher.document.pages.count == 1)
    #expect(dispatcher.document.page(with: secondPageID) == nil)

    try dispatcher.undo()
    #expect(dispatcher.document.pages.count == 2)
    #expect(dispatcher.document.page(with: secondPageID)?.name == "Page 2")
}

@Test func artboardBackgroundChangeIsUndoable() throws {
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
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 320, height: 240)),
                            nodePayload: .artboard(.init(backgroundColor: "#FFFFFF"))
                        )
                    ]
                )
            ]
        )
    )

    try dispatcher.setArtboard(.init(backgroundColor: "#F5F7FA"), for: artboardID)
    guard case .artboard(let artboard) = try #require(dispatcher.document.node(with: artboardID)?.nodePayload) else {
        Issue.record("Expected artboard payload")
        return
    }
    #expect(artboard.backgroundColor == "#F5F7FA")

    try dispatcher.undo()
    guard case .artboard(let reverted) = try #require(dispatcher.document.node(with: artboardID)?.nodePayload) else {
        Issue.record("Expected artboard payload")
        return
    }
    #expect(reverted.backgroundColor == "#FFFFFF")
}
