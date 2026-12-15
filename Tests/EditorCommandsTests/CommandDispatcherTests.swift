import EditorCommands
import EditorCore
import Testing

@Test func fitSizingResizesPointTextLeafBeforeLayoutCompletes() throws {
    let pageID = NodeID()
    let textID = NodeID()
    let originalBounds = Rect2D(
        origin: Point2D(x: 200, y: 120),
        size: Size2D(width: 40, height: 20)
    )
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: textID,
                            name: "Point text",
                            bounds: originalBounds,
                            nodePayload: .text(
                                TextData(
                                    horizontalAlignment: .center,
                                    verticalAlignment: .middle,
                                    isFixedWidth: false,
                                    content: "This is wider than the source frame\nsecond line\nthird line",
                                    fontName: "Helvetica",
                                    fontSize: 14,
                                    lineHeight: 23
                                )
                            ),
                            layoutWidthSizing: .fit,
                            layoutHeightSizing: .fit
                        )
                    ]
                )
            ]
        )
    )

    try dispatcher.execute(
        SetNodeLayoutPreferencesCommand(
            nodeID: textID,
            widthSizing: .fit,
            heightSizing: .fit
        )
    )

    let resized = try #require(dispatcher.document.node(with: textID))
    #expect(resized.bounds.size.width > originalBounds.size.width)
    #expect(resized.bounds.size.height >= 69)
    #expect(resized.bounds.center.x == originalBounds.center.x)
    #expect(resized.bounds.center.y == originalBounds.center.y)
}

@Test func createDeleteUndoRedoCycleWorks() throws {
    let pageID = NodeID()
    let initialDocument = DesignDocument(
        pages: [
            DesignPage(
                id: pageID,
                rootLayers: []
            )
        ]
    )
    let dispatcher = CommandDispatcher(document: initialDocument)
    let nodeID = NodeID()

    try dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            node: DesignNode(
                id: nodeID,
                name: "Rectangle",
                nodePayload: .rectangle(.init(cornerRadius: 8))
            )
        )
    )

    #expect(dispatcher.document.node(with: nodeID)?.name == "Rectangle")
    #expect(dispatcher.canUndo)

    try dispatcher.undo()
    #expect(dispatcher.document.node(with: nodeID) == nil)
    #expect(dispatcher.canRedo)

    try dispatcher.redo()
    #expect(dispatcher.document.node(with: nodeID)?.name == "Rectangle")
}

@Test func visibilityToggleIsScopedToTheSelectedPage() throws {
    let sharedNodeID = NodeID()
    let firstPageID = NodeID()
    let secondPageID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: firstPageID,
                    name: "First",
                    rootLayers: [DesignNode(id: sharedNodeID, name: "Shared", nodePayload: .rectangle(.init()))]
                ),
                DesignPage(
                    id: secondPageID,
                    name: "Second",
                    rootLayers: [DesignNode(id: sharedNodeID, name: "Shared", nodePayload: .rectangle(.init()))]
                )
            ]
        )
    )

    try dispatcher.toggleVisibility(of: sharedNodeID, inPage: secondPageID)

    #expect(dispatcher.document.pages[0].node(with: sharedNodeID)?.visibility == true)
    #expect(dispatcher.document.pages[1].node(with: sharedNodeID)?.visibility == false)

    try dispatcher.undo()
    #expect(dispatcher.document.pages[1].node(with: sharedNodeID)?.visibility == true)
}

@Test func moveAndResizeAreUndoable() throws {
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
                            name: "Rectangle",
                            bounds: .init(origin: .init(x: 10, y: 10), size: .init(width: 100, height: 80)),
                            nodePayload: .rectangle(.init())
                        )
                    ]
                )
            ]
        )
    )

    try dispatcher.execute(
        MoveNodeCommand(
            nodeID: nodeID,
            destination: NodePlacement(pageID: pageID, parentID: nil, index: 0)
        )
    )

    try dispatcher.execute(
        ResizeNodeCommand(
            nodeID: nodeID,
            newBounds: .init(origin: .init(x: 20, y: 20), size: .init(width: 160, height: 120))
        )
    )

    #expect(dispatcher.document.node(with: nodeID)?.bounds.size.width == 160)

    try dispatcher.undo()
    #expect(dispatcher.document.node(with: nodeID)?.bounds.size.width == 100)
}

@Test func movingWithinSiblingListAdjustsDestinationIndex() throws {
    let pageID = NodeID()
    let firstID = NodeID()
    let secondID = NodeID()
    let thirdID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(id: firstID, name: "First", nodePayload: .rectangle(.init())),
                        DesignNode(id: secondID, name: "Second", nodePayload: .rectangle(.init())),
                        DesignNode(id: thirdID, name: "Third", nodePayload: .rectangle(.init()))
                    ]
                )
            ]
        )
    )

    try dispatcher.execute(
        MoveNodeCommand(
            nodeID: firstID,
            destination: NodePlacement(pageID: pageID, parentID: nil, index: 3)
        )
    )

    #expect(dispatcher.document.page(with: pageID)?.rootLayers.map(\.id) == [secondID, thirdID, firstID])

    try dispatcher.undo()
    #expect(dispatcher.document.page(with: pageID)?.rootLayers.map(\.id) == [firstID, secondID, thirdID])
}

@Test func movingNodeIntoContainerMaintainsSubtreeParentIDs() throws {
    let pageID = NodeID()
    let groupID = NodeID()
    let childID = NodeID()
    let siblingID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(id: groupID, name: "Group", nodePayload: .group(.init())),
                        DesignNode(
                            id: childID,
                            name: "Child",
                            children: [
                                DesignNode(id: siblingID, name: "Nested", nodePayload: .ellipse(.init()))
                            ],
                            nodePayload: .rectangle(.init())
                        )
                    ]
                )
            ]
        )
    )

    try dispatcher.execute(
        MoveNodeCommand(
            nodeID: childID,
            destination: NodePlacement(pageID: pageID, parentID: groupID, index: 0)
        )
    )

    #expect(dispatcher.document.node(with: groupID)?.children.map(\.id) == [childID])
    #expect(dispatcher.document.node(with: childID)?.parentID == groupID)
    #expect(dispatcher.document.node(with: siblingID)?.parentID == childID)

    try dispatcher.undo()
    #expect(dispatcher.document.node(with: childID)?.parentID == nil)
    #expect(dispatcher.document.node(with: siblingID)?.parentID == childID)
}

@Test func movingCompoundChildKeepsShapeGroupAndUpdatesSiblingOrder() throws {
    let pageID = NodeID()
    let parentID = NodeID()
    let firstID = NodeID()
    let secondID = NodeID()
    func path(at x: Double) -> PathData {
        PathData(
            contours: [PathContour(points: [
                PathPoint(position: .init(x: x, y: 0)),
                PathPoint(position: .init(x: x + 1, y: 0)),
                PathPoint(position: .init(x: x, y: 1))
            ])],
            isClosed: true,
            windingRule: 1
        )
    }
    let firstPath = path(at: 10)
    let secondPath = path(at: 20)
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: parentID,
                            name: "Shape",
                            children: [
                                DesignNode(id: firstID, name: "Path", fills: [], nodePayload: .path(firstPath)),
                                DesignNode(id: secondID, name: "Path", fills: [], nodePayload: .path(secondPath))
                            ],
                            fills: [FillStyle()],
                            nodePayload: .group(.init(
                                isSketchShapeGroup: true,
                                sketchWindingRule: 0,
                                sketchBooleanOperation: -1
                            ))
                        )
                    ]
                )
            ]
        )
    )

    try dispatcher.execute(
        MoveNodeCommand(
            nodeID: firstID,
            destination: NodePlacement(pageID: pageID, parentID: parentID, index: 2)
        )
    )

    let movedParent = try #require(dispatcher.document.node(with: parentID))
    guard case .group(let group) = movedParent.nodePayload else {
        Issue.record("Expected Sketch ShapeGroup parent")
        return
    }
    #expect(group.isSketchShapeGroup)
    #expect(movedParent.children.map { $0.id } == [secondID, firstID])

    try dispatcher.undo()
    let restoredParent = try #require(dispatcher.document.node(with: parentID))
    guard case .group(let restoredGroup) = restoredParent.nodePayload else {
        Issue.record("Expected Sketch ShapeGroup parent after undo")
        return
    }
    #expect(restoredGroup.isSketchShapeGroup)
    #expect(restoredParent.children.map { $0.id } == [firstID, secondID])
}

@Test func exportSettingsAreUndoable() throws {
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
                            name: "Artboard",
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )

    try dispatcher.setExportSettings([
        ExportSetting(scale: 2, format: .png, suffix: "@2x")
    ], for: nodeID)

    #expect(dispatcher.document.node(with: nodeID)?.exportSettings.count == 1)
    #expect(dispatcher.document.node(with: nodeID)?.exportSettings.first?.scale == 2)

    try dispatcher.undo()
    #expect(dispatcher.document.node(with: nodeID)?.exportSettings.isEmpty == true)

    try dispatcher.redo()
    #expect(dispatcher.document.node(with: nodeID)?.exportSettings.first?.suffix == "@2x")
}

@Test func groupingNodesCreatesContainerWithoutMovingChildren() throws {
    let pageID = NodeID()
    let firstID = NodeID()
    let secondID = NodeID()
    let groupID = NodeID()
    let firstBounds = Rect2D(origin: .init(x: 10, y: 20), size: .init(width: 30, height: 40))
    let secondBounds = Rect2D(origin: .init(x: 80, y: 70), size: .init(width: 50, height: 20))
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(id: firstID, name: "First", bounds: firstBounds, nodePayload: .rectangle(.init())),
                        DesignNode(id: secondID, name: "Second", bounds: secondBounds, nodePayload: .rectangle(.init()))
                    ]
                )
            ]
        )
    )

    try dispatcher.execute(GroupNodesCommand(nodeIDs: [firstID, secondID], groupID: groupID))

    let rootLayers = try #require(dispatcher.document.page(with: pageID)?.rootLayers)
    #expect(rootLayers.count == 1)
    let group = try #require(rootLayers.first)
    #expect(group.id == groupID)
    #expect(group.nodePayload == .group(.init()))
    #expect(group.bounds == firstBounds.union(secondBounds))
    #expect(group.children.map(\.id) == [firstID, secondID])
    #expect(group.children[0].bounds == firstBounds)
    #expect(group.children[1].bounds == secondBounds)
    #expect(group.children.allSatisfy { $0.parentID == groupID })

    try dispatcher.undo()
    #expect(dispatcher.document.page(with: pageID)?.rootLayers.map(\.id) == [firstID, secondID])
}

@Test func ungroupingRestoresChildrenToOriginalParent() throws {
    let pageID = NodeID()
    let groupID = NodeID()
    let firstID = NodeID()
    let secondID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(id: firstID, name: "First", nodePayload: .rectangle(.init())),
                        DesignNode(id: secondID, name: "Second", nodePayload: .ellipse(.init()))
                    ]
                )
            ]
        )
    )

    try dispatcher.execute(GroupNodesCommand(nodeIDs: [firstID, secondID], groupID: groupID))
    try dispatcher.execute(UngroupNodeCommand(groupID: groupID))

    let rootLayers = try #require(dispatcher.document.page(with: pageID)?.rootLayers)
    #expect(rootLayers.map(\.id) == [firstID, secondID])
    #expect(rootLayers.allSatisfy { $0.parentID == nil })

    try dispatcher.undo()
    let restoredGroup = try #require(dispatcher.document.node(with: groupID))
    #expect(restoredGroup.children.map(\.id) == [firstID, secondID])
}

@Test func layerReorderCommandsOnlyChangeSiblingOrder() throws {
    let pageID = NodeID()
    let bottomID = NodeID()
    let middleID = NodeID()
    let topID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(id: bottomID, name: "Bottom", nodePayload: .rectangle(.init())),
                        DesignNode(id: middleID, name: "Middle", nodePayload: .rectangle(.init())),
                        DesignNode(id: topID, name: "Top", nodePayload: .rectangle(.init()))
                    ]
                )
            ]
        )
    )

    try dispatcher.execute(ReorderSiblingNodesCommand(nodeIDs: [middleID], operation: .bringForward))
    #expect(dispatcher.document.page(with: pageID)?.rootLayers.map(\.id) == [bottomID, topID, middleID])

    try dispatcher.execute(ReorderSiblingNodesCommand(nodeIDs: [middleID], operation: .sendToBack))
    #expect(dispatcher.document.page(with: pageID)?.rootLayers.map(\.id) == [middleID, bottomID, topID])

    try dispatcher.undo()
    #expect(dispatcher.document.page(with: pageID)?.rootLayers.map(\.id) == [bottomID, topID, middleID])
}

@Test func normalizationKeepsNestedChildWhenParentIDIsStale() throws {
    let pageID = NodeID()
    let artboardID = NodeID()
    let childID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: artboardID,
                            name: "A5",
                            children: [
                                DesignNode(
                                    id: childID,
                                    name: "Rectangle",
                                    parentID: nil,
                                    nodePayload: .rectangle(.init())
                                )
                            ],
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )

    let rootLayers = try #require(dispatcher.document.page(with: pageID)?.rootLayers)
    #expect(rootLayers.map(\.id) == [artboardID])
    #expect(rootLayers.first?.children.map(\.id) == [childID])
    #expect(dispatcher.document.node(with: childID)?.parentID == artboardID)
}

@Test func normalizationKeepsRootLayerWhenParentIDIsStale() throws {
    let pageID = NodeID()
    let artboardID = NodeID()
    let childID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: artboardID,
                            name: "A5",
                            nodePayload: .artboard(.init())
                        ),
                        DesignNode(
                            id: childID,
                            name: "Rectangle",
                            parentID: artboardID,
                            nodePayload: .rectangle(.init())
                        )
                    ]
                )
            ]
        )
    )

    let rootLayers = try #require(dispatcher.document.page(with: pageID)?.rootLayers)
    #expect(rootLayers.map(\.id) == [artboardID, childID])
    #expect(dispatcher.document.node(with: childID)?.parentID == nil)
}
