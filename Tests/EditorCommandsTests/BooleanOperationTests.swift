import EditorCommands
import EditorCore
import Testing

@Test func booleanUnionCreatesEditableSketchShapeGroup() throws {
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
                            fills: [FillStyle(color: .hex("#4F8CFF"), opacity: 1)],
                            nodePayload: .rectangle(.init())
                        ),
                        DesignNode(
                            id: secondID,
                            name: "Second",
                            bounds: .init(origin: .init(x: 60, y: 30), size: .init(width: 100, height: 80)),
                            fills: [FillStyle(color: .hex("#F9B36D"), opacity: 1)],
                            nodePayload: .rectangle(.init())
                        )
                    ]
                )
            ]
        )
    )

    try dispatcher.applyBooleanOperation(.union, to: [firstID, secondID])

    let remaining = dispatcher.document.pages[0].rootLayers
    #expect(remaining.count == 1)
    #expect(remaining.first?.bounds.origin.x == 10)
    #expect(remaining.first?.bounds.origin.y == 10)
    #expect((remaining.first?.bounds.size.width ?? 0) >= 150.0)
    #expect((remaining.first?.bounds.size.height ?? 0) >= 90.0)
    guard let result = remaining.first,
          case .group(let group) = result.nodePayload else {
        Issue.record("Expected Sketch ShapeGroup payload")
        return
    }
    #expect(group.isSketchShapeGroup)
    #expect(group.sketchWindingRule == 0)
    #expect(result.children.count == 2)
    #expect(result.children[0].id == firstID)
    #expect(result.children[1].id == secondID)
    if case .rectangle(let first) = result.children[0].nodePayload,
       case .rectangle(let second) = result.children[1].nodePayload {
        #expect(first.booleanOperation == SketchBooleanOperation.add.rawValue)
        #expect(second.booleanOperation == SketchBooleanOperation.union.rawValue)
    } else {
        Issue.record("Expected rectangle operands to remain editable children")
    }
}

@Test func convertToPathPreservesGeometryBounds() throws {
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
                            name: "Ellipse",
                            bounds: .init(origin: .init(x: 20, y: 30), size: .init(width: 120, height: 90)),
                            nodePayload: .ellipse(.init())
                        )
                    ]
                )
            ]
        )
    )

    try dispatcher.convertToPath(nodeID)

    let converted = try #require(dispatcher.document.node(with: nodeID))
    guard case .path(let path) = converted.nodePayload else {
        Issue.record("Expected path payload")
        return
    }
    #expect(path.isClosed)
    #expect(converted.bounds.origin.x == 20)
    #expect(converted.bounds.origin.y == 30)
    #expect(converted.bounds.size.width == 120)
    #expect(converted.bounds.size.height == 90)
}

@Test func booleanAddKeepsOpenPathAsAnEditableOperand() throws {
    let pageID = NodeID()
    let firstID = NodeID()
    let secondID = NodeID()
    let openPath = PathData(points: [
        PathPoint(position: .init(x: 0, y: 0)),
        PathPoint(position: .init(x: 20, y: 20))
    ], isClosed: false)
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [
        DesignPage(id: pageID, rootLayers: [
            DesignNode(id: firstID, name: "Line 1", bounds: .init(size: .init(width: 20, height: 20)), nodePayload: .path(openPath)),
            DesignNode(id: secondID, name: "Line 2", bounds: .init(origin: .init(x: 10, y: 10), size: .init(width: 20, height: 20)), nodePayload: .path(openPath))
        ])
    ]))

    try dispatcher.applyBooleanOperation(.add, to: [firstID, secondID])

    let result = try #require(dispatcher.document.pages[0].rootLayers.first)
    guard case .group(let group) = result.nodePayload else {
        Issue.record("Expected Add to create a ShapeGroup")
        return
    }
    #expect(group.isSketchShapeGroup)
    #expect(result.children.count == 2)
    #expect(result.children.allSatisfy {
        if case .path(let path) = $0.nodePayload { return path.booleanOperation == SketchBooleanOperation.add.rawValue }
        return false
    })
}

@Test func booleanOperationUsesSketchLayerFieldAsCanonicalState() throws {
    let pageID = NodeID()
    let nodeID = NodeID()
    let dispatcher = CommandDispatcher(document: DesignDocument(pages: [
        DesignPage(id: pageID, rootLayers: [
            DesignNode(
                id: nodeID,
                name: "Rectangle",
                booleanOperation: SketchBooleanOperation.intersect.rawValue,
                nodePayload: .rectangle(.init(booleanOperation: nil))
            )
        ])
    ]))

    try dispatcher.setPathBooleanOperation(.exclude, for: nodeID)

    let updated = try #require(dispatcher.document.node(with: nodeID))
    #expect(updated.booleanOperation == SketchBooleanOperation.exclude.rawValue)
    if case .rectangle(let rectangle) = updated.nodePayload {
        #expect(rectangle.booleanOperation == SketchBooleanOperation.exclude.rawValue)
    } else {
        Issue.record("Expected rectangle payload")
    }
}
