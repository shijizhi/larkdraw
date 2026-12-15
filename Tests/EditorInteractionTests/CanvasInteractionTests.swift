import EditorCommands
import EditorCore
import EditorInteraction
import Testing

@MainActor
@Test func layerTreeSelectionImmediatelyResolvesTheNewInspectorNode() throws {
    let pageID = NodeID()
    let firstID = NodeID()
    let secondID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(pages: [
            DesignPage(id: pageID, rootLayers: [
                DesignNode(id: firstID, name: "First", nodePayload: .path(.init())),
                DesignNode(id: secondID, name: "Second", nodePayload: .path(.init()))
            ])
        ])
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.selectNodeInDocument(firstID)
    let firstRevision = session.selectionRevision
    #expect(session.selectedPrimaryNode()?.id == firstID)

    session.selectNodeInDocument(secondID)
    #expect(session.selection.primaryNodeID == secondID)
    #expect(session.selectedPrimaryNode()?.id == secondID)
    #expect(session.selectionRevision > firstRevision)
}

@MainActor
@Test func additiveLayerSelectionEnablesGroupAndBooleanOperations() throws {
    let pageID = NodeID()
    let firstID = NodeID()
    let secondID = NodeID()
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [
        DesignPage(id: pageID, rootLayers: [
            DesignNode(id: firstID, name: "First", bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 20, height: 20)), nodePayload: .rectangle(.init())),
            DesignNode(id: secondID, name: "Second", bounds: .init(origin: .init(x: 10, y: 0), size: .init(width: 20, height: 20)), nodePayload: .rectangle(.init()))
        ])
    ]))
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.selectNodeInDocument(firstID)
    session.selectNodeInDocument(secondID, additive: true)

    #expect(session.selection.selectedNodeIDs == [firstID, secondID])
    #expect(session.canGroupSelection())
    #expect(session.canApplyBooleanOperation())
}

@MainActor
@Test func resizeHandleDragKeepsSelectionAndResizesNode() throws {
    let pageID = NodeID()
    let nodeID = NodeID()
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [
        DesignPage(id: pageID, rootLayers: [
            DesignNode(
                id: nodeID,
                bounds: .init(origin: .init(x: 10, y: 10), size: .init(width: 100, height: 50)),
                nodePayload: .rectangle(.init())
            )
        ])
    ]))
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.selectNodeInDocument(nodeID)

    #expect(session.beginResizeSelection(at: .init(x: 10, y: 10), hitRadius: 2))
    #expect(session.isResizingSelection)
    #expect(session.selection.primaryNodeID == nodeID)

    session.mouseDragged(at: .init(x: 0, y: 0))
    #expect(session.pendingBoundsByNodeID[nodeID]?.origin == Point2D(x: 0, y: 0))
    #expect(session.pendingBoundsByNodeID[nodeID]?.size == Size2D(width: 110, height: 60))
    session.mouseUp(at: .init(x: 0, y: 0))

    let resized = try #require(session.document.node(with: nodeID))
    #expect(resized.bounds.origin == Point2D(x: 0, y: 0))
    #expect(resized.bounds.size == Size2D(width: 110, height: 60))
}

@MainActor
@Test func interiorDragDoesNotHitResizeHandleCorner() throws {
    let pageID = NodeID()
    let nodeID = NodeID()
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [
        DesignPage(id: pageID, rootLayers: [
            DesignNode(
                id: nodeID,
                bounds: .init(origin: .init(x: 10, y: 10), size: .init(width: 100, height: 50)),
                nodePayload: .rectangle(.init())
            )
        ])
    ]))
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.selectNodeInDocument(nodeID)

    // This point is inside the shape, near—but not on—the visible top-left
    // handle. The old square 10-point hit area treated it as a resize start,
    // so dragging the component from here stretched it instead of moving it.
    #expect(!session.beginResizeSelection(at: .init(x: 17, y: 17), hitRadius: 7))
    #expect(!session.isResizingSelection)
}

@MainActor
@Test func resizeHandleDragLeavesSiblingGeometryUntouched() throws {
    let pageID = NodeID()
    let selectedID = NodeID()
    let siblingID = NodeID()
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [
        DesignPage(id: pageID, rootLayers: [
            DesignNode(id: selectedID, bounds: .init(origin: .init(x: 10, y: 10), size: .init(width: 100, height: 50)), nodePayload: .rectangle(.init())),
            DesignNode(id: siblingID, bounds: .init(origin: .init(x: 200, y: 80), size: .init(width: 240, height: 135)), nodePayload: .rectangle(.init()))
        ])
    ]))
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.selectNodeInDocument(selectedID)
    let siblingBefore = try #require(session.document.node(with: siblingID))

    #expect(session.beginResizeSelection(at: .init(x: 110, y: 60), hitRadius: 2))
    session.mouseDragged(at: .init(x: 130, y: 80))
    session.mouseUp(at: .init(x: 130, y: 80))

    let siblingAfter = try #require(session.document.node(with: siblingID))
    #expect(siblingAfter.bounds == siblingBefore.bounds)
}

@MainActor
@Test func shapePathCornerInspectorEditsPointCornerSemantics() throws {
    let pageID = NodeID()
    let pathID = NodeID()
    let path = PathData(
        points: [
            PathPoint(position: .init(x: 0, y: 0), cornerRadius: 0, cornerStyle: 0),
            PathPoint(position: .init(x: 100, y: 0), cornerRadius: 0, cornerStyle: 0),
            PathPoint(position: .init(x: 0, y: 100), cornerRadius: 0, cornerStyle: 0)
        ],
        isClosed: true,
        corners: .init(radii: [0, 0, 0], style: 0, smoothing: 0)
    )
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [
        DesignPage(id: pageID, rootLayers: [
            DesignNode(id: pathID, name: "Path", nodePayload: .path(path))
        ])
    ]))
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.selectNodeInDocument(pathID)

    session.setSelectedPathCornerStyle(1)
    session.setSelectedPathCornerSmoothing(0.6)
    session.setSelectedPathCornerRadius(18)

    var edited = try #require(session.selectedPath())
    #expect(edited.corners?.style == 0)
    #expect(edited.corners?.radii == [18])
    #expect(edited.points.allSatisfy { $0.cornerRadius == 18 && $0.cornerStyle == 0 })

    session.setSelectedPathUsesMaximumCornerRadius(true)
    edited = try #require(session.selectedPath())
    #expect(edited.corners?.usesMaximumRadius == true)
    #expect(edited.corners?.radii.count == edited.points.count)
    #expect(edited.points.allSatisfy { ($0.cornerRadius ?? 0) > 0 })

    session.setSelectedPathUsesMaximumCornerRadius(false)
    edited = try #require(session.selectedPath())
    #expect(edited.corners?.usesMaximumRadius == false)
    #expect(edited.points.allSatisfy { $0.cornerRadius == 0 })
}

@MainActor
@Test func symbolInstanceOpensSerializedMasterOnSymbolsPage() throws {
    let instancePageID = NodeID()
    let symbolsPageID = NodeID()
    let symbolID = "symbol-master-id"
    let master = DesignNode(
        name: "Selected-Controls/Radio/BothThemes/Checked",
        nodePayload: .group(.init(isSymbolMaster: true, symbolMasterID: symbolID))
    )
    let instance = DesignNode(
        name: "Checked",
        nodePayload: .symbolInstance(.init(
            symbolID: symbolID,
            masterAvailable: true,
            masterName: "Selected-Controls/Radio/BothThemes/Checked"
        ))
    )
    let dispatcher = CommandDispatcher(
        document: DesignDocument(pages: [
            DesignPage(id: instancePageID, name: "Mobile-Screens", rootLayers: [instance]),
            DesignPage(id: symbolsPageID, name: "Symbols", rootLayers: [master])
        ])
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: instancePageID)

    session.openSymbolMaster(symbolID: symbolID)

    #expect(session.selectedPageID == symbolsPageID)
    #expect(session.selection.primaryNodeID == master.id)
}

@MainActor
@Test func symbolInstanceResetRestoresMasterChildrenAndUnbindPreservesArtwork() throws {
    let pageID = NodeID()
    let symbolsPageID = NodeID()
    let symbolID = "radio-master"
    let masterChild = DesignNode(
        name: "Master Circle",
        bounds: Rect2D(origin: .init(x: 10, y: 10), size: .init(width: 20, height: 20)),
        nodePayload: .ellipse(.init())
    )
    let master = DesignNode(
        name: "Selected-Controls/Radio/Checked",
        children: [masterChild],
        bounds: Rect2D(origin: .init(x: 0, y: 0), size: .init(width: 40, height: 40)),
        nodePayload: .group(.init(isSymbolMaster: true, symbolMasterID: symbolID))
    )
    let overriddenChild = DesignNode(
        name: "Override",
        bounds: Rect2D(origin: .init(x: 8, y: 8), size: .init(width: 24, height: 24)),
        nodePayload: .rectangle(.init())
    )
    let instance = DesignNode(
        name: "Checked",
        children: [overriddenChild],
        bounds: Rect2D(origin: .init(x: 100, y: 100), size: .init(width: 40, height: 40)),
        nodePayload: .symbolInstance(.init(
            symbolID: symbolID,
            masterAvailable: true,
            masterName: "Selected-Controls/Radio/Checked"
        ))
    )
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [
        DesignPage(id: pageID, name: "Page", rootLayers: [instance]),
        DesignPage(id: symbolsPageID, name: "Symbols", rootLayers: [master])
    ]))
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.setSelection([instance.id], primaryNodeID: instance.id)

    #expect(session.resetSelectedSymbolOverrides())
    let reset = try #require(session.document.node(with: instance.id))
    #expect(reset.children.count == 1)
    #expect(reset.children[0].name == "Master Circle")
    if case .ellipse = reset.children[0].nodePayload {
        #expect(true)
    } else {
        Issue.record("Reset should restore the master's ellipse child")
    }

    #expect(session.unbindSelectedSymbol())
    let detached = try #require(session.document.node(with: instance.id))
    if case .group = detached.nodePayload {
        #expect(detached.children.count == 1)
    } else {
        Issue.record("Expected detached symbol to become a group")
    }

    try dispatcher.undo()
    let rebound = try #require(session.document.node(with: instance.id))
    if case .symbolInstance = rebound.nodePayload {
        #expect(true)
    } else {
        Issue.record("Undo should restore the symbol instance payload")
    }
}

@MainActor
@Test func rectangleCreationAndSelectionFlowWorks() throws {
    let pageID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(id: pageID, name: "Page 1")
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.setTool(.rectangle)
    session.mouseDown(at: .init(x: 100, y: 120))
    session.mouseDragged(at: .init(x: 240, y: 260))
    session.mouseUp(at: .init(x: 240, y: 260))

    let createdNode = try #require(session.currentNodes().first)
    #expect(createdNode.nodePayload == .rectangle(.init()))
    #expect(createdNode.bounds.origin.x == 100)
    #expect(createdNode.bounds.origin.y == 120)
    #expect(createdNode.bounds.size.width == 140)
    #expect(createdNode.bounds.size.height == 140)
    #expect(session.selection.primaryNodeID == createdNode.id)

    session.setTool(.select)
    session.mouseDown(at: .init(x: 110, y: 130))
    session.mouseDragged(at: .init(x: 130, y: 150))
    session.mouseUp(at: .init(x: 130, y: 150))

    let movedNode = try #require(session.currentNodes().first)
    #expect(movedNode.bounds.origin.x == 120)
    #expect(movedNode.bounds.origin.y == 140)
}

@MainActor
@Test func rectangleCreationNestsUnderSelectedArtboard() throws {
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
                            name: "A5",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 595, height: 842)),
                            nodePayload: .artboard(.init(backgroundColor: "#FFFFFF"))
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.selectNodeInDocument(artboardID)
    session.setTool(.rectangle)
    session.mouseDown(at: .init(x: 100, y: 120))
    session.mouseDragged(at: .init(x: 240, y: 260))
    session.mouseUp(at: .init(x: 240, y: 260))

    let nodes = session.currentNodes()
    #expect(nodes.count == 1)
    #expect(nodes[0].id == artboardID)
    #expect(nodes[0].children.count == 1)
    #expect(nodes[0].children[0].nodePayload == .rectangle(.init()))
    #expect(nodes[0].children[0].parentID == artboardID)
    #expect(session.tool == .select)
}

@MainActor
@Test func multiSelectionMovesBothNodes() throws {
    let pageID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(id: pageID, name: "Page 1")
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.setTool(.rectangle)
    session.mouseDown(at: .init(x: 100, y: 100))
    session.mouseDragged(at: .init(x: 180, y: 180))
    session.mouseUp(at: .init(x: 180, y: 180))

    session.setTool(.rectangle)
    session.mouseDown(at: .init(x: 260, y: 100))
    session.mouseDragged(at: .init(x: 340, y: 180))
    session.mouseUp(at: .init(x: 340, y: 180))

    let nodes = session.currentNodes().sorted { $0.bounds.origin.x < $1.bounds.origin.x }
    let firstNodeID = try #require(nodes.first?.id)
    let secondNodeID = try #require(nodes.last?.id)

    session.setTool(.select)
    session.mouseDown(at: .init(x: 120, y: 120))
    session.mouseUp(at: .init(x: 120, y: 120))
    session.mouseDown(at: .init(x: 280, y: 120), modifiers: [.shift])
    session.mouseUp(at: .init(x: 280, y: 120))

    #expect(session.selection.selectedNodeIDs.contains(firstNodeID))
    #expect(session.selection.selectedNodeIDs.contains(secondNodeID))

    session.mouseDown(at: .init(x: 120, y: 120))
    session.mouseDragged(at: .init(x: 140, y: 160))
    session.mouseUp(at: .init(x: 140, y: 160))

    let movedFirst = try #require(session.dispatcher.document.node(with: firstNodeID))
    let movedSecond = try #require(session.dispatcher.document.node(with: secondNodeID))
    #expect(movedFirst.bounds.origin.x == 120)
    #expect(movedFirst.bounds.origin.y == 140)
    #expect(movedSecond.bounds.origin.x == 280)
    #expect(movedSecond.bounds.origin.y == 140)
}

@MainActor
@Test func doubleClickDrillsToTheNextOverlappingLayer() throws {
    let pageID = NodeID()
    let backID = NodeID()
    let frontID = NodeID()
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [
        DesignPage(id: pageID, rootLayers: [
            DesignNode(
                id: backID,
                name: "Back",
                bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 100, height: 100)),
                nodePayload: .rectangle(.init())
            ),
            DesignNode(
                id: frontID,
                name: "Front",
                bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 100, height: 100)),
                nodePayload: .rectangle(.init())
            )
        ])
    ]))
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.setTool(.select)

    session.mouseDown(at: .init(x: 50, y: 50))
    session.mouseUp(at: .init(x: 50, y: 50))
    #expect(session.selection.primaryNodeID == frontID)

    session.mouseDown(at: .init(x: 50, y: 50), clickCount: 2)
    session.mouseUp(at: .init(x: 50, y: 50))
    #expect(session.selection.primaryNodeID == backID)
    #expect(session.selection.editingNodeID == nil)
}

@MainActor
@Test func doubleClickEntersVectorEditingForConvertibleShape() throws {
    let pageID = NodeID()
    let rectangleID = NodeID()
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [
        DesignPage(id: pageID, rootLayers: [
            DesignNode(
                id: rectangleID,
                name: "Rectangle",
                bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 100, height: 80)),
                nodePayload: .rectangle(.init())
            )
        ])
    ]))
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.setTool(.select)

    session.mouseDown(at: .init(x: 50, y: 40), clickCount: 2)

    #expect(session.selection.primaryNodeID == rectangleID)
    #expect(session.selection.editingNodeID == rectangleID)
    #expect(!session.beginResizeSelection(at: .init(x: 0, y: 0)))
    if case .path(let path) = session.document.node(with: rectangleID)?.nodePayload {
        #expect(path.isClosed)
        #expect(path.points.count == 4)
    } else {
        Issue.record("A convertible shape should enter vector editing as a path")
    }
}

@MainActor
@Test func ellipseHitTestingUsesShapeGeometry() throws {
    let pageID = NodeID()
    let ellipseID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: ellipseID,
                            name: "Ellipse",
                            bounds: .init(origin: .init(x: 100, y: 100), size: .init(width: 100, height: 80)),
                            nodePayload: .ellipse(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    let inside = session.hitTest(.init(x: 150, y: 140))
    let corner = session.hitTest(.init(x: 100, y: 100))

    #expect(inside?.nodeID == ellipseID)
    #expect(inside?.isExactHit == true)
    #expect(corner == nil)
}

@MainActor
@Test func hitTestingUsesTransformedVisualGeometry() throws {
    let pageID = NodeID()
    let nodeID = NodeID()
    let bounds = Rect2D(origin: .init(x: 100, y: 100), size: .init(width: 120, height: 60))
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: nodeID,
                            name: "Rotated Rectangle",
                            transform: .init(rotation: 45),
                            bounds: bounds,
                            nodePayload: .rectangle(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    let corners = [
        Point2D(x: bounds.minX, y: bounds.minY),
        Point2D(x: bounds.maxX, y: bounds.minY),
        Point2D(x: bounds.maxX, y: bounds.maxY),
        Point2D(x: bounds.minX, y: bounds.maxY)
    ].map { $0.applying(.init(rotation: 45), around: bounds.center) }
    let minX = corners.map(\.x).min() ?? bounds.minX
    let minY = corners.map(\.y).min() ?? bounds.minY

    #expect(session.hitTest(bounds.center)?.nodeID == nodeID)
    #expect(session.hitTest(.init(x: minX + 1, y: minY + 1)) == nil)
}

@MainActor
@Test func flippingAContainerKeepsItsChildrenInSync() throws {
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
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    try session.dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            parentID: artboardID,
            node: DesignNode(
                id: childID,
                name: "Child",
                bounds: .init(origin: .init(x: 20, y: 30), size: .init(width: 20, height: 20)),
                nodePayload: .rectangle(.init())
            )
        )
    )

    session.selectNodeInDocument(artboardID)
    session.flipSelectedNodeHorizontally()

    let hit = session.hitTest(.init(x: 170, y: 40))
    #expect(hit?.nodeID == childID)
}

@MainActor
@Test func lockedProportionsPreserveAspectRatioWhenResizing() throws {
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
                            bounds: .init(origin: .init(x: 20, y: 30), size: .init(width: 120, height: 60)),
                            nodePayload: .rectangle(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.selectNodeInDocument(nodeID)

    session.toggleSelectedNodeLockedProportions()
    session.resizeSelectedNode(to: .init(width: 240, height: 60))

    let updated = try #require(session.dispatcher.document.node(with: nodeID))
    #expect(updated.lockedProportions == true)
    #expect(updated.bounds.size.width == 240)
    #expect(updated.bounds.size.height == 120)
}

@MainActor
@Test func fitSelectedNodeToContentIsIgnoredForArtboards() throws {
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
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 400, height: 400)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    try session.dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            parentID: artboardID,
            node: DesignNode(
                id: childID,
                name: "Child",
                bounds: .init(origin: .init(x: 40, y: 60), size: .init(width: 80, height: 50)),
                nodePayload: .rectangle(.init())
            )
        )
    )

    session.selectNodeInDocument(artboardID)
    session.fitSelectedNodeToContent()

    let updated = try #require(session.dispatcher.document.node(with: artboardID))
    #expect(updated.bounds.origin.x == 0)
    #expect(updated.bounds.origin.y == 0)
    #expect(updated.bounds.size.width == 400)
    #expect(updated.bounds.size.height == 400)
}

@MainActor
@Test func artboardStaysFixedEvenWhenCreatedWithFitSizing() throws {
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
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init()),
                            layoutWidthSizing: .fit,
                            layoutHeightSizing: .fit
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    try session.dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            parentID: artboardID,
            node: DesignNode(
                id: childID,
                name: "Child",
                bounds: .init(origin: .init(x: 40, y: 60), size: .init(width: 80, height: 50)),
                nodePayload: .rectangle(.init())
            )
        )
    )

    let artboard = try #require(session.dispatcher.document.node(with: artboardID))
    #expect(artboard.layoutWidthSizing == .fixed)
    #expect(artboard.layoutHeightSizing == .fixed)
    #expect(artboard.bounds.origin.x == 0)
    #expect(artboard.bounds.origin.y == 0)
    #expect(artboard.bounds.size.width == 200)
    #expect(artboard.bounds.size.height == 200)
}

@MainActor
@Test func relativeSizingTracksParentResize() throws {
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
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 100)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    try session.dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            parentID: artboardID,
            node: DesignNode(
                id: childID,
                name: "Child",
                bounds: .init(origin: .init(x: 20, y: 10), size: .init(width: 50, height: 20)),
                nodePayload: .rectangle(.init())
            )
        )
    )

    session.selectNodeInDocument(childID)
    session.setSelectedNodeWidthSizing(.relative)
    session.setSelectedNodeHeightSizing(.relative)

    session.selectNodeInDocument(artboardID)
    session.resizeSelectedNode(to: .init(width: 400, height: 200))

    let child = try #require(session.dispatcher.document.node(with: childID))
    #expect(child.bounds.size.width == 100)
    #expect(child.bounds.size.height == 40)
}

@MainActor
@Test func relativeSizingResolvesImportedCustomRectanglePathIntoNewFrame() throws {
    let pageID = NodeID()
    let parentID = NodeID()
    let childID = NodeID()
    let originalBounds = Rect2D(origin: .init(x: 20, y: 10), size: .init(width: 132, height: 54))
    let customPath = PathData(
        contours: [PathContour(points: [
            PathPoint(position: .init(x: 20, y: 10), cornerRadius: 27),
            PathPoint(position: .init(x: 152, y: 10), cornerRadius: 27),
            PathPoint(position: .init(x: 152, y: 64), cornerRadius: 27),
            PathPoint(position: .init(x: 20, y: 64), cornerRadius: 27)
        ])],
        isClosed: true
    )
    let child = DesignNode(
        id: childID,
        name: "Relative Sketch Rectangle",
        bounds: originalBounds,
        nodePayload: .rectangle(.init(cornerRadius: 27, customPath: customPath)),
        layoutWidthSizing: .relative,
        layoutHeightSizing: .relative
    )
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [
        DesignPage(id: pageID, rootLayers: [
            DesignNode(
                id: parentID,
                name: "Parent",
                children: [child],
                bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 100)),
                nodePayload: .artboard(.init())
            )
        ])
    ]))
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.selectNodeInDocument(parentID)
    session.resizeSelectedNode(to: Size2D(width: 400, height: 200))

    let resized = try #require(session.document.node(with: childID))
    #expect(resized.bounds == Rect2D(origin: .init(x: 40, y: 20), size: .init(width: 264, height: 108)))
    let renderNode = RenderNode(
        id: resized.id, name: resized.name, bounds: resized.bounds,
        transform: resized.transform, visibility: resized.visibility,
        locked: resized.locked, opacity: resized.opacity,
        blendMode: resized.blendMode, fills: resized.fills,
        strokes: resized.strokes, effects: resized.effects,
        nodePayload: resized.nodePayload, isMask: resized.isMask
    )
    let mesh = GeometryBuilder.buildMesh(for: renderNode)
    let points = mesh.contours.flatMap { $0 }
    let minX = try #require(points.map(\.x).min())
    let minY = try #require(points.map(\.y).min())
    let maxX = try #require(points.map(\.x).max())
    let maxY = try #require(points.map(\.y).max())
    #expect(minX == resized.bounds.minX)
    #expect(minY == resized.bounds.minY)
    #expect(maxX == resized.bounds.maxX)
    #expect(maxY == resized.bounds.maxY)
}

@MainActor
@Test func centeredRelativeSizingKeepsSizeButNotPositionAfterResize() throws {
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
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 100)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    try session.dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            parentID: artboardID,
            node: DesignNode(
                id: childID,
                name: "Child",
                bounds: .init(origin: .init(x: 80, y: 40), size: .init(width: 40, height: 20)),
                nodePayload: .rectangle(.init())
            )
        )
    )

    session.selectNodeInDocument(childID)
    session.setSelectedNodePinning(.auto)
    session.setSelectedNodeWidthSizing(.relative)
    session.setSelectedNodeHeightSizing(.relative)

    session.selectNodeInDocument(artboardID)
    session.resizeSelectedNode(to: .init(width: 400, height: 200))

    let child = try #require(session.dispatcher.document.node(with: childID))
    #expect(child.bounds.size.width == 80)
    #expect(child.bounds.size.height == 40)
    #expect(child.bounds.origin.x == 160)
    #expect(child.bounds.origin.y == 80)
}

@MainActor
@Test func directMoveLeavesNodeUnpinned() throws {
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
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    try session.dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            parentID: artboardID,
            node: DesignNode(
                id: childID,
                name: "Child",
                bounds: .init(origin: .init(x: 20, y: 30), size: .init(width: 40, height: 40)),
                nodePayload: .rectangle(.init())
            )
        )
    )

    session.selectNodeInDocument(childID)
    session.setSelectedNodeOrigin(.init(x: 90, y: 100))

    let child = try #require(session.dispatcher.document.node(with: childID))
    #expect(child.pinning == nil)
    #expect(child.bounds.origin.x == 90)
    #expect(child.bounds.origin.y == 100)
}

@MainActor
@Test func resizeCommitWritesPendingBoundsToDocument() throws {
    let pageID = NodeID()
    let artboardID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: artboardID,
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.selectNodeInDocument(artboardID)
    session.isResizingSelection = true
    session.dragAnchor = .init(x: 200, y: 200)
    session.dragStartBoundsByNodeID = [artboardID: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200))]
    session.pendingBoundsByNodeID = [artboardID: .init(origin: .init(x: 0, y: 0), size: .init(width: 320, height: 260))]

    session.mouseUp(at: .init(x: 320, y: 260))

    let artboard = try #require(session.dispatcher.document.node(with: artboardID))
    #expect(artboard.bounds.size.width == 320)
    #expect(artboard.bounds.size.height == 260)
}

@MainActor
@Test func resizingArtboardMovesChildBoundsWithIt() throws {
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
                            name: "Artboard",
                            children: [
                                DesignNode(
                                    id: childID,
                                    name: "Child",
                                    parentID: artboardID,
                                    bounds: .init(origin: .init(x: 80, y: 80), size: .init(width: 40, height: 40)),
                                    nodePayload: .rectangle(.init())
                                )
                            ],
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.selectNodeInDocument(artboardID)
    session.resizeSelectedNode(to: .init(width: 400, height: 400))

    let artboard = try #require(session.dispatcher.document.node(with: artboardID))
    let child = try #require(session.dispatcher.document.node(with: childID))
    #expect(artboard.bounds.size.width == 400)
    #expect(artboard.bounds.size.height == 400)
    #expect(child.bounds.origin.x == 160)
    #expect(child.bounds.origin.y == 160)
    #expect(child.bounds.size.width == 40)
    #expect(child.bounds.size.height == 40)
}

@MainActor
@Test func artboardResizePreviewMovesChildBounds() throws {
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
                            name: "Artboard",
                            children: [
                                DesignNode(
                                    id: childID,
                                    name: "Child",
                                    parentID: artboardID,
                                    bounds: .init(origin: .init(x: 80, y: 80), size: .init(width: 40, height: 40)),
                                    nodePayload: .rectangle(.init())
                                )
                            ],
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.selectNodeInDocument(artboardID)
    session.isResizingSelection = true
    session.dragStartBoundsByNodeID = [artboardID: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200))]
    session.updateResizingPreview(
        rootNodeID: artboardID,
        nextBounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 300, height: 300)),
        handle: .bottomRight
    )

    #expect(session.pendingBoundsByNodeID[artboardID]?.size.width == 300)
    #expect(session.pendingBoundsByNodeID[artboardID]?.size.height == 300)
    #expect(session.pendingBoundsByNodeID[childID]?.origin.x == 120)
    #expect(session.pendingBoundsByNodeID[childID]?.origin.y == 120)
    #expect(session.pendingBoundsByNodeID[childID]?.size.width == 40)
    #expect(session.pendingBoundsByNodeID[childID]?.size.height == 40)
}

@MainActor
@Test func moveDragShowsAlignmentGuideAndSnapsToSibling() throws {
    let pageID = NodeID()
    let movingID = NodeID()
    let referenceID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: movingID,
                            name: "MoveMe",
                            bounds: .init(origin: .init(x: 20, y: 20), size: .init(width: 40, height: 40)),
                            nodePayload: .rectangle(.init())
                        ),
                        DesignNode(
                            id: referenceID,
                            name: "Target",
                            bounds: .init(origin: .init(x: 180, y: 18), size: .init(width: 50, height: 50)),
                            nodePayload: .rectangle(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.selectNodeInDocument(movingID)
    session.mouseDown(at: .init(x: 30, y: 30))
    session.mouseDragged(at: .init(x: 177, y: 30))

    #expect(session.activeAlignmentGuides.isEmpty == false)
    #expect(session.pendingBoundsByNodeID[movingID]?.origin.x == 165)
}

@MainActor
@Test func moveDragUsesConfiguredAlignmentThreshold() throws {
    let pageID = NodeID()
    let movingID = NodeID()
    let referenceID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: movingID,
                            name: "MoveMe",
                            bounds: .init(origin: .init(x: 20, y: 20), size: .init(width: 40, height: 40)),
                            nodePayload: .rectangle(.init())
                        ),
                        DesignNode(
                            id: referenceID,
                            name: "Target",
                            bounds: .init(origin: .init(x: 180, y: 18), size: .init(width: 50, height: 50)),
                            nodePayload: .rectangle(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.alignmentSnapThreshold = 1
    session.selectNodeInDocument(movingID)
    session.mouseDown(at: .init(x: 30, y: 30))
    session.mouseDragged(at: .init(x: 177, y: 30))

    #expect(session.activeAlignmentGuides.isEmpty)
    #expect(session.pendingBoundsByNodeID[movingID]?.origin.x == 167)
}

@MainActor
@Test func resizePreviewShowsAlignmentGuideAndSnapsToSibling() throws {
    let pageID = NodeID()
    let artboardID = NodeID()
    let siblingID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: artboardID,
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        ),
                        DesignNode(
                            id: siblingID,
                            name: "Sibling",
                            bounds: .init(origin: .init(x: 210, y: 0), size: .init(width: 60, height: 60)),
                            nodePayload: .rectangle(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.selectNodeInDocument(artboardID)
    session.isResizingSelection = true
    session.dragStartBoundsByNodeID = [artboardID: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200))]
    session.updateResizingPreview(
        rootNodeID: artboardID,
        nextBounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 205, height: 200)),
        handle: .right
    )

    #expect(session.activeAlignmentGuides.isEmpty == false)
    #expect(session.pendingBoundsByNodeID[artboardID]?.size.width == 210)
}

@MainActor
@Test func scaleSelectedNodeScalesChildrenFromAnchor() throws {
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
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    try session.dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            parentID: artboardID,
            node: DesignNode(
                id: childID,
                name: "Child",
                bounds: .init(origin: .init(x: 20, y: 30), size: .init(width: 40, height: 20)),
                nodePayload: .rectangle(.init())
            )
        )
    )

    session.selectNodeInDocument(artboardID)
    session.scaleSelectedNode(by: 2, anchoredAt: .topLeft)

    let artboard = try #require(session.dispatcher.document.node(with: artboardID))
    let child = try #require(session.dispatcher.document.node(with: childID))
    #expect(artboard.bounds.origin.x == 0)
    #expect(artboard.bounds.origin.y == 0)
    #expect(artboard.bounds.size.width == 400)
    #expect(artboard.bounds.size.height == 400)
    #expect(child.bounds.origin.x == 40)
    #expect(child.bounds.origin.y == 60)
    #expect(child.bounds.size.width == 80)
    #expect(child.bounds.size.height == 40)
}

@MainActor
@Test func movingArtboardMovesItsChildrenTogether() throws {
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
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    try session.dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            parentID: artboardID,
            node: DesignNode(
                id: childID,
                name: "Child",
                bounds: .init(origin: .init(x: 20, y: 30), size: .init(width: 40, height: 20)),
                nodePayload: .rectangle(.init())
            )
        )
    )

    session.selectNodeInDocument(artboardID)
    session.moveSelectedNode(to: .init(x: 100, y: 120))

    let artboard = try #require(session.dispatcher.document.node(with: artboardID))
    let child = try #require(session.dispatcher.document.node(with: childID))
    #expect(artboard.bounds.origin.x == 100)
    #expect(artboard.bounds.origin.y == 120)
    #expect(child.bounds.origin.x == 120)
    #expect(child.bounds.origin.y == 150)
}

@MainActor
@Test func resizingArtboardDoesNotReflowChildLayersWithoutPinning() throws {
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
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    try session.dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            parentID: artboardID,
            node: DesignNode(
                id: childID,
                name: "Child",
                bounds: .init(origin: .init(x: 80, y: 80), size: .init(width: 40, height: 40)),
                nodePayload: .rectangle(.init())
            )
        )
    )

    session.selectNodeInDocument(artboardID)
    session.resizeSelectedNode(to: .init(width: 400, height: 400))

    let artboard = try #require(session.dispatcher.document.node(with: artboardID))
    let child = try #require(session.dispatcher.document.node(with: childID))
    #expect(artboard.bounds.size.width == 400)
    #expect(artboard.bounds.size.height == 400)
    #expect(child.bounds.origin.x == 160)
    #expect(child.bounds.origin.y == 160)
}

@MainActor
@Test func resizingArtboardDoesNotReflowNestedSubtreesWithoutPinning() throws {
    let pageID = NodeID()
    let artboardID = NodeID()
    let groupID = NodeID()
    let childID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: artboardID,
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    try session.dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            parentID: artboardID,
            node: DesignNode(
                id: groupID,
                name: "Group",
                bounds: .init(origin: .init(x: 40, y: 40), size: .init(width: 100, height: 100)),
                nodePayload: .group(.init())
            )
        )
    )

    try session.dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            parentID: groupID,
            node: DesignNode(
                id: childID,
                name: "Child",
                bounds: .init(origin: .init(x: 60, y: 60), size: .init(width: 20, height: 20)),
                nodePayload: .rectangle(.init())
            )
        )
    )

    session.selectNodeInDocument(artboardID)
    session.resizeSelectedNode(to: .init(width: 400, height: 400))

    let group = try #require(session.dispatcher.document.node(with: groupID))
    let child = try #require(session.dispatcher.document.node(with: childID))
    #expect(group.bounds.origin.x == 80)
    #expect(group.bounds.origin.y == 80)
    #expect(child.bounds.origin.x == 100)
    #expect(child.bounds.origin.y == 100)
}

@MainActor
@Test func legacyPinningIsIgnoredDuringReflow() throws {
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
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        ),
                        DesignNode(
                            id: childID,
                            name: "Child",
                            parentID: artboardID,
                            bounds: .init(origin: .init(x: 120, y: 80), size: .init(width: 40, height: 40)),
                            nodePayload: .rectangle(.init()),
                            pinning: PinningData(left: false, right: true, top: true, bottom: false)
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    try session.dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            parentID: artboardID,
            node: DesignNode(
                id: childID,
                name: "Child",
                parentID: artboardID,
                bounds: .init(origin: .init(x: 120, y: 80), size: .init(width: 40, height: 40)),
                nodePayload: .rectangle(.init()),
                pinning: PinningData(left: false, right: true, top: true, bottom: false)
            )
        )
    )

    session.selectNodeInDocument(artboardID)
    session.resizeSelectedNode(to: Size2D(width: 400, height: 400))

    let child = try #require(session.dispatcher.document.node(with: childID))
    #expect(child.bounds.origin.x == 240)
    #expect(child.bounds.origin.y == 160)
}

@MainActor
@Test func autoPinSelectedNodeAppliesSketchStylePins() throws {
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
                            name: "Frame",
                            children: [
                                DesignNode(
                                    id: childID,
                                    name: "Child",
                                    parentID: artboardID,
                                    bounds: .init(origin: .init(x: 150, y: 150), size: .init(width: 40, height: 40)),
                                    nodePayload: .rectangle(.init())
                                )
                            ],
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.selectNodeInDocument(childID)

    #expect(session.canAutoPinSelectedNode())
    #expect(session.autoPinPreviewForSelectedNode()?.sketchPreset == .bottomRight)

    session.autoPinSelectedNode()

    let child = try #require(session.dispatcher.document.node(with: childID))
    #expect(child.pinning?.sketchPreset == .bottomRight)
    #expect(child.pinning?.right == true)
    #expect(child.pinning?.bottom == true)
}

@MainActor
@Test func layoutPresetButtonsOnlyMoveOnceAndDoNotPersist() throws {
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
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    try session.dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            parentID: artboardID,
            node: DesignNode(
                id: childID,
                name: "Child",
                parentID: artboardID,
                bounds: .init(origin: .init(x: 120, y: 80), size: .init(width: 40, height: 40)),
                nodePayload: .rectangle(.init())
            )
        )
    )

    session.selectNodeInDocument(childID)
    session.alignSelectedNode(.right)
    session.alignSelectedNode(.bottom)

    var child = try #require(session.dispatcher.document.node(with: childID))
    #expect(child.bounds.origin.x == 160)
    #expect(child.bounds.origin.y == 160)
    #expect(child.pinning == nil)

    session.selectNodeInDocument(artboardID)
    session.resizeSelectedNode(to: Size2D(width: 400, height: 400))

    child = try #require(session.dispatcher.document.node(with: childID))
    #expect(child.bounds.origin.x == 320)
    #expect(child.bounds.origin.y == 320)
    #expect(child.pinning == nil)
}

@MainActor
@Test func alignSelectedNodeMovesLayerToParentEdge() throws {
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
                            name: "Artboard",
                            children: [
                                DesignNode(
                                    id: childID,
                                    name: "Child",
                                    parentID: artboardID,
                                    bounds: .init(origin: .init(x: 60, y: 80), size: .init(width: 40, height: 40)),
                                    nodePayload: .rectangle(.init())
                                )
                            ],
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.selectNodeInDocument(childID)
    session.alignSelectedNode(.left)

    let child = try #require(session.dispatcher.document.node(with: childID))
    #expect(child.bounds.origin.x == 0)
    #expect(child.bounds.origin.y == 80)
}

@MainActor
@Test func movingSelectedChildPreservesNewPositionAfterLayoutReflow() throws {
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
                            name: "Artboard",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        ),
                        DesignNode(
                            id: childID,
                            name: "Child",
                            parentID: artboardID,
                            bounds: .init(origin: .init(x: 20, y: 30), size: .init(width: 40, height: 40)),
                            nodePayload: .rectangle(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.selectNodeInDocument(childID)
    session.setSelectedNodeOrigin(.init(x: 90, y: 100))

    let child = try #require(session.dispatcher.document.node(with: childID))
    #expect(child.bounds.origin.x == 90)
    #expect(child.bounds.origin.y == 100)
}

@MainActor
@Test func verticalCenterAlignmentStaysCenteredWhenParentHeightChanges() throws {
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
                            name: "Artboard",
                            children: [
                                DesignNode(
                                    id: childID,
                                    name: "Child",
                                    parentID: artboardID,
                                    bounds: .init(origin: .init(x: 80, y: 60), size: .init(width: 40, height: 40)),
                                    nodePayload: .rectangle(.init())
                                )
                            ],
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 200, height: 200)),
                            nodePayload: .artboard(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.selectNodeInDocument(childID)
    session.alignSelectedNode(.verticalCenter)
    session.selectNodeInDocument(artboardID)
    session.resizeSelectedNode(to: .init(width: 200, height: 300))

    let artboard = try #require(session.dispatcher.document.node(with: artboardID))
    let child = try #require(session.dispatcher.document.node(with: childID))
    #expect(artboard.bounds.size.height == 300)
    #expect(child.bounds.origin.x == 80)
    #expect(child.bounds.origin.y == 120)
}

@MainActor
@Test func addStackWrapsSingleShapeLayer() throws {
    let pageID = NodeID()
    let shapeID = NodeID()
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [DesignPage(id: pageID, rootLayers: [
        DesignNode(id: shapeID, bounds: .init(origin: .init(x: 20, y: 20), size: .init(width: 80, height: 40)), nodePayload: .rectangle(.init()))
    ])]))
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.selectNodeInDocument(shapeID)
    session.addOrNestStackLayout()

    let stackID = try #require(session.selection.primaryNodeID)
    let stack = try #require(session.dispatcher.document.node(with: stackID))
    #expect(stack.stackLayout != nil)
    #expect(stack.children.map(\.id) == [shapeID])
    #expect(stack.parentID == nil)
}

@MainActor
@Test func addStackUndoRestoresSingleShapeLayer() throws {
    let pageID = NodeID()
    let shapeID = NodeID()
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [DesignPage(id: pageID, rootLayers: [
        DesignNode(id: shapeID, bounds: .init(origin: .init(x: 20, y: 20), size: .init(width: 80, height: 40)), nodePayload: .rectangle(.init()))
    ])]))
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)
    session.selectNodeInDocument(shapeID)
    session.addOrNestStackLayout()
    try dispatcher.undo()

    #expect(dispatcher.document.node(with: shapeID) != nil)
    #expect(dispatcher.document.page(with: pageID)?.rootLayers.map(\.id) == [shapeID])
}

@MainActor
@Test func stackFillSizingExpandsChildAcrossMainAxis() throws {
    let pageID = NodeID()
    let stackID = NodeID()
    let childID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: stackID,
                            name: "Stack",
                            bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 300, height: 300)),
                            stackLayout: StackLayoutData(axis: .vertical, spacing: 0)
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    try session.dispatcher.execute(
        CreateNodeCommand(
            pageID: pageID,
            parentID: stackID,
            node: DesignNode(
                id: childID,
                name: "Child",
                bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 100, height: 40)),
                nodePayload: .rectangle(.init()),
                layoutWidthSizing: .fill
            )
        )
    )

    try session.dispatcher.setNodeBounds(.init(origin: .init(x: 0, y: 0), size: .init(width: 420, height: 300)), for: stackID)

    let updated = try #require(session.dispatcher.document.node(with: childID))
    #expect(updated.bounds.size.width == 420)
    #expect(updated.bounds.size.height == 40)
}

@MainActor
@Test func stackRelativeSizingUsesRemainingMainAxisSpace() throws {
    let pageID = NodeID()
    let stackID = NodeID()
    let fixedID = NodeID()
    let firstRelativeID = NodeID()
    let secondRelativeID = NodeID()
    let stack = DesignNode(
        id: stackID,
        children: [
            DesignNode(id: fixedID, bounds: .init(origin: .init(), size: .init(width: 100, height: 40)), nodePayload: .rectangle(.init())),
            DesignNode(id: firstRelativeID, bounds: .init(origin: .init(), size: .init(width: 20, height: 40)), nodePayload: .rectangle(.init()), layoutWidthSizing: .relative, layoutWidthRelative: 0.5),
            DesignNode(id: secondRelativeID, bounds: .init(origin: .init(), size: .init(width: 20, height: 40)), nodePayload: .rectangle(.init()), layoutWidthSizing: .relative, layoutWidthRelative: 0.5)
        ],
        bounds: .init(origin: .init(), size: .init(width: 300, height: 40)),
        stackLayout: StackLayoutData(axis: .horizontal, spacing: 0, widthSizing: .fixed, heightSizing: .fixed)
    )
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [DesignPage(id: pageID, rootLayers: [stack])]))
    try dispatcher.setNodeBounds(.init(origin: .init(), size: .init(width: 300, height: 40)), for: stackID)

    let first = try #require(dispatcher.document.node(with: firstRelativeID))
    let second = try #require(dispatcher.document.node(with: secondRelativeID))
    #expect(first.bounds.size.width == 100)
    #expect(second.bounds.size.width == 100)
    #expect(second.bounds.origin.x == 200)
}

@MainActor
@Test func stackBorderInclusionOnlyCountsCenterAndOutsideBorders() throws {
    let pageID = NodeID()
    let stackID = NodeID()
    let childID = NodeID()
    let child = DesignNode(
        id: childID,
        bounds: .init(origin: .init(), size: .init(width: 100, height: 20)),
        strokes: [StrokeStyle(width: 10, position: .inside)],
        nodePayload: .rectangle(.init())
    )
    let stack = DesignNode(
        id: stackID,
        children: [child],
        bounds: .init(origin: .init(), size: .init(width: 100, height: 20)),
        stackLayout: StackLayoutData(axis: .horizontal, includeBorders: true)
    )
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [DesignPage(id: pageID, rootLayers: [stack])]))
    #expect(dispatcher.document.node(with: stackID)?.bounds.size.width == 100)
    #expect(dispatcher.document.node(with: childID)?.bounds.size.width == 100)
}

@MainActor
@Test func stackItemCanOverrideCrossAxisAlignment() throws {
    let pageID = NodeID()
    let stackID = NodeID()
    let childID = NodeID()
    let stack = DesignNode(
        id: stackID,
        children: [DesignNode(
            id: childID,
            bounds: .init(origin: .init(), size: .init(width: 40, height: 20)),
            nodePayload: .rectangle(.init()),
            stackAlignmentOverride: .end
        )],
        bounds: .init(origin: .init(), size: .init(width: 100, height: 100)),
        stackLayout: StackLayoutData(axis: .vertical, crossAlignment: .start, widthSizing: .fixed, heightSizing: .fixed)
    )
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [DesignPage(id: pageID, rootLayers: [stack])]))
    #expect(dispatcher.document.node(with: childID)?.bounds.origin.x == 60)
}

@MainActor
@Test func stackSupportsNegativeSpacingForOverlappingItems() throws {
    let pageID = NodeID()
    let stackID = NodeID()
    let firstID = NodeID()
    let secondID = NodeID()
    let stack = DesignNode(
        id: stackID,
        children: [
            DesignNode(id: firstID, bounds: .init(origin: .init(), size: .init(width: 50, height: 20)), nodePayload: .rectangle(.init())),
            DesignNode(id: secondID, bounds: .init(origin: .init(), size: .init(width: 50, height: 20)), nodePayload: .rectangle(.init()))
        ],
        bounds: .init(origin: .init(), size: .init(width: 90, height: 20)),
        stackLayout: StackLayoutData(axis: .horizontal, spacing: -10, widthSizing: .fixed, heightSizing: .fixed)
    )
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [DesignPage(id: pageID, rootLayers: [stack])]))
    #expect(dispatcher.document.node(with: firstID)?.bounds.origin.x == 0)
    #expect(dispatcher.document.node(with: secondID)?.bounds.origin.x == 40)
}

@MainActor
@Test func nestedStacksReflowIndependently() throws {
    let pageID = NodeID()
    let outerID = NodeID()
    let innerID = NodeID()
    let firstID = NodeID()
    let secondID = NodeID()
    let inner = DesignNode(
        id: innerID,
        children: [
            DesignNode(id: firstID, bounds: .init(origin: .init(), size: .init(width: 20, height: 20)), nodePayload: .rectangle(.init())),
            DesignNode(id: secondID, bounds: .init(origin: .init(), size: .init(width: 20, height: 20)), nodePayload: .rectangle(.init()))
        ],
        bounds: .init(origin: .init(), size: .init(width: 60, height: 20)),
        stackLayout: StackLayoutData(axis: .horizontal, spacing: 10, widthSizing: .fixed, heightSizing: .fixed)
    )
    let outer = DesignNode(
        id: outerID,
        children: [inner],
        bounds: .init(origin: .init(), size: .init(width: 100, height: 100)),
        stackLayout: StackLayoutData(axis: .vertical, widthSizing: .fixed, heightSizing: .fixed)
    )
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [DesignPage(id: pageID, rootLayers: [outer])]))
    #expect(dispatcher.document.node(with: innerID)?.bounds.origin.y == 0)
    #expect(dispatcher.document.node(with: secondID)?.bounds.origin.x == 30)
}

@MainActor
@Test func wrappedStackSupportsNegativeCrossAxisSpacing() throws {
    let pageID = NodeID()
    let stackID = NodeID()
    let firstID = NodeID()
    let secondID = NodeID()
    let stack = DesignNode(
        id: stackID,
        children: [
            DesignNode(id: firstID, bounds: .init(origin: .init(), size: .init(width: 60, height: 20)), nodePayload: .rectangle(.init())),
            DesignNode(id: secondID, bounds: .init(origin: .init(), size: .init(width: 60, height: 20)), nodePayload: .rectangle(.init()))
        ],
        bounds: .init(origin: .init(), size: .init(width: 100, height: 100)),
        stackLayout: StackLayoutData(axis: .horizontal, spacing: -10, wrap: true, widthSizing: .fixed, heightSizing: .fixed)
    )
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [DesignPage(id: pageID, rootLayers: [stack])]))
    #expect(dispatcher.document.node(with: secondID)?.bounds.origin.y == 10)
}

@MainActor
@Test func stackWrapsItemsAndFitsCrossAxis() throws {
    let pageID = NodeID()
    let stackID = NodeID()
    let firstID = NodeID()
    let secondID = NodeID()
    let stack = DesignNode(
        id: stackID,
        children: [
            DesignNode(id: firstID, bounds: .init(origin: .init(), size: .init(width: 60, height: 20)), nodePayload: .rectangle(.init())),
            DesignNode(id: secondID, bounds: .init(origin: .init(), size: .init(width: 60, height: 20)), nodePayload: .rectangle(.init()))
        ],
        bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 100, height: 20)),
        stackLayout: StackLayoutData(axis: .horizontal, spacing: 10, wrap: true, widthSizing: .fixed, heightSizing: .fit)
    )
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [DesignPage(id: pageID, rootLayers: [stack])]))
    let first = try #require(dispatcher.document.node(with: firstID))
    let second = try #require(dispatcher.document.node(with: secondID))
    #expect(first.bounds.origin == Point2D(x: 0, y: 0))
    #expect(second.bounds.origin == Point2D(x: 0, y: 30))
    #expect(dispatcher.document.node(with: stackID)?.bounds.size.height == 50)
}

@MainActor
@Test func stackSkipsHiddenItemsUnlessSpaceIsPreserved() throws {
    let pageID = NodeID()
    let stackID = NodeID()
    let firstID = NodeID()
    let hiddenID = NodeID()
    let preservedID = NodeID()
    let stack = DesignNode(
        id: stackID,
        children: [
            DesignNode(id: firstID, bounds: .init(origin: .init(), size: .init(width: 40, height: 20)), nodePayload: .rectangle(.init())),
            DesignNode(id: hiddenID, bounds: .init(origin: .init(), size: .init(width: 40, height: 20)), visibility: false, nodePayload: .rectangle(.init())),
            DesignNode(id: preservedID, bounds: .init(origin: .init(), size: .init(width: 40, height: 20)), visibility: false, nodePayload: .rectangle(.init()), preservesSpaceWhenHidden: true)
        ],
        bounds: .init(origin: .init(), size: .init(width: 100, height: 100)),
        stackLayout: StackLayoutData(axis: .vertical, spacing: 10, widthSizing: .fixed, heightSizing: .fixed)
    )
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [DesignPage(id: pageID, rootLayers: [stack])]))
    let first = try #require(dispatcher.document.node(with: firstID))
    let preserved = try #require(dispatcher.document.node(with: preservedID))
    #expect(first.bounds.origin.y == 0)
    #expect(preserved.bounds.origin.y == 30)
}

@MainActor
@Test func movingGroupPreviewsAndCommitsChildrenTogether() throws {
    let pageID = NodeID()
    let firstID = NodeID()
    let secondID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: firstID,
                            name: "First",
                            bounds: .init(origin: .init(x: 10, y: 20), size: .init(width: 40, height: 40)),
                            nodePayload: .rectangle(.init())
                        ),
                        DesignNode(
                            id: secondID,
                            name: "Second",
                            bounds: .init(origin: .init(x: 80, y: 100), size: .init(width: 50, height: 50)),
                            nodePayload: .rectangle(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.setSelection([firstID, secondID], primaryNodeID: secondID)
    session.groupSelection()
    let groupID = try #require(session.selection.primaryNodeID)

    session.mouseDown(at: .init(x: 65, y: 75))
    session.mouseDragged(at: .init(x: 95, y: 115))

    #expect(session.pendingBoundsByNodeID[groupID]?.origin.x == 40)
    #expect(session.pendingBoundsByNodeID[groupID]?.origin.y == 60)
    #expect(session.pendingBoundsByNodeID[firstID]?.origin.x == 40)
    #expect(session.pendingBoundsByNodeID[firstID]?.origin.y == 60)
    #expect(session.pendingBoundsByNodeID[secondID]?.origin.x == 110)
    #expect(session.pendingBoundsByNodeID[secondID]?.origin.y == 140)

    session.mouseUp(at: .init(x: 95, y: 115))

    let group = try #require(session.dispatcher.document.node(with: groupID))
    #expect(group.bounds.origin.x == 40)
    #expect(group.bounds.origin.y == 60)
    #expect(group.children.first(where: { $0.id == firstID })?.bounds.origin.x == 40)
    #expect(group.children.first(where: { $0.id == firstID })?.bounds.origin.y == 60)
    #expect(group.children.first(where: { $0.id == secondID })?.bounds.origin.x == 110)
    #expect(group.children.first(where: { $0.id == secondID })?.bounds.origin.y == 140)
}

@MainActor
@Test func booleanOperationSelectsCreatedEditableShapeGroup() throws {
    let pageID = NodeID()
    let firstID = NodeID()
    let secondID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: firstID,
                            name: "First",
                            bounds: .init(origin: .init(x: 10, y: 10), size: .init(width: 100, height: 80)),
                            nodePayload: .rectangle(.init())
                        ),
                        DesignNode(
                            id: secondID,
                            name: "Second",
                            bounds: .init(origin: .init(x: 60, y: 30), size: .init(width: 100, height: 80)),
                            nodePayload: .ellipse(.init())
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.setSelection([firstID, secondID], primaryNodeID: secondID)
    #expect(session.canApplyBooleanOperation())

    session.applyBooleanOperation(.union)

    let resultID = try #require(session.selection.primaryNodeID)
    let result = try #require(session.dispatcher.document.node(with: resultID))
    guard case .group(let group) = result.nodePayload else {
        Issue.record("Expected boolean result to be a Sketch ShapeGroup")
        return
    }
    #expect(group.isSketchShapeGroup)
    #expect(result.children.count == 2)
    #expect(result.children[0].id == firstID)
    #expect(result.children[1].id == secondID)
    if case .rectangle(let first) = result.children[0].nodePayload,
       case .ellipse = result.children[1].nodePayload {
        #expect(first.booleanOperation == SketchBooleanOperation.add.rawValue)
    } else {
        Issue.record("Expected original operands to remain editable children")
    }
    #expect(session.currentNodes().count == 1)

    // Changing the child operation in the layer tree must update the same
    // serialized operand consumed by the ShapeGroup resolver.
    session.setPathBooleanOperation(.subtract, for: secondID)
    let editedResult = try #require(session.dispatcher.document.node(with: resultID))
    let editedSecond = try #require(editedResult.children.first(where: { $0.id == secondID }))
    guard case .ellipse(let ellipse) = editedSecond.nodePayload else {
        Issue.record("Expected the original ellipse child to remain editable")
        return
    }
    #expect(ellipse.booleanOperation == SketchBooleanOperation.subtract.rawValue)
}

@MainActor
@Test func booleanOperationRequiresClosedShapeOperands() throws {
    let pageID = NodeID()
    let rectID = NodeID()
    let openPathID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(
                    id: pageID,
                    rootLayers: [
                        DesignNode(
                            id: rectID,
                            name: "Rectangle",
                            bounds: .init(origin: .init(x: 10, y: 10), size: .init(width: 100, height: 80)),
                            nodePayload: .rectangle(.init())
                        ),
                        DesignNode(
                            id: openPathID,
                            name: "Line",
                            bounds: .init(origin: .init(x: 20, y: 20), size: .init(width: 100, height: 20)),
                            nodePayload: .path(PathData(points: [
                                PathPoint(position: .init(x: 20, y: 20)),
                                PathPoint(position: .init(x: 120, y: 40))
                            ], isClosed: false))
                        )
                    ]
                )
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.setSelection([rectID, openPathID], primaryNodeID: openPathID)

    #expect(!session.canApplyBooleanOperation())
    session.applyBooleanOperation(.union)
    #expect(session.currentNodes().count == 2)
}

@MainActor
@Test func moveToolModeCancelsActiveDraftShape() throws {
    let pageID = NodeID()
    let dispatcher = CommandDispatcher(
        document: DesignDocument(
            pages: [
                DesignPage(id: pageID, name: "Page 1")
            ]
        )
    )
    let session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: pageID)

    session.setTool(.rectangle)
    session.mouseDown(at: .init(x: 20, y: 20))
    session.mouseDragged(at: .init(x: 100, y: 80))

    #expect(session.draftShape != nil)

    session.setMoveToolMode(.hand)

    #expect(session.tool == .select)
    #expect(session.moveToolMode == .hand)
    #expect(session.draftShape == nil)
}
