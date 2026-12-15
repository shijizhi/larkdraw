import EditorCore
import Foundation
import Testing

@Test func geometryCacheReusesMeshesAndApproximatesEllipse() {
    let nodeID = NodeID()
    let renderNode = RenderNode(
        id: nodeID,
        name: "Ellipse",
        bounds: .init(origin: .init(x: 20, y: 20), size: .init(width: 80, height: 40)),
        transform: .init(),
        visibility: true,
        locked: false,
        opacity: 1,
        fills: [],
        strokes: [],
        effects: [],
        nodePayload: .ellipse(.init())
    )

    let cache = GeometryCache()
    let first = cache.mesh(for: renderNode)
    let second = cache.mesh(for: renderNode)

    #expect(first.contours.first?.count == 32)
    #expect(first.triangles.count == 30)
    #expect(cache.cacheMisses == 1)
    #expect(cache.cacheHits == 1)
    #expect(first == second)
}

@Test func svgExporterWritesVectorContoursAndRejectsAngularGradient() throws {
    let node = RenderNode(
        id: NodeID(), name: "Ellipse",
        bounds: .init(origin: .init(x: 12, y: 8), size: .init(width: 40, height: 20)),
        transform: .init(), visibility: true, locked: false, opacity: 1,
        fills: [.init(kind: .solid, color: .hex("#336699"))], strokes: [], effects: [],
        nodePayload: .ellipse(.init())
    )
    let svg = String(decoding: try SVGExporter.export(node), as: UTF8.self)
    #expect(svg.contains("<svg xmlns=\"http://www.w3.org/2000/svg\""))
    #expect(svg.contains("fill=\"#336699\""))
    #expect(svg.contains("<path d=\"M "))
    #expect(svg.contains("viewBox=\"12.00000 8.00000 40.00000 20.00000\""))

    var gradientNode = node
    gradientNode.fills[0].kind = .angularGradient
    #expect(throws: SVGExportError.unsupported("angularGradient填充")) {
        try SVGExporter.export(gradientNode)
    }
}

@Test func svgExporterAppliesLayerOpacityAfterOverlappingFills() throws {
    // Two opaque paints must first cover each other, then the complete layer
    // composites at 50%. Applying 50% to each paint yields 75% coverage instead.
    let node = RenderNode(
        id: NodeID(), name: "Overlapping paints",
        bounds: .init(origin: .init(), size: .init(width: 40, height: 20)),
        transform: .init(), visibility: true, locked: false, opacity: 0.5,
        fills: [.init(kind: .solid, color: .hex("#FF0000")),
                .init(kind: .solid, color: .hex("#0000FF"))],
        strokes: [], effects: [], nodePayload: .ellipse(.init())
    )
    let svg = String(decoding: try SVGExporter.export(node), as: UTF8.self)
    #expect(svg.contains("<g opacity=\"0.50000\">"))
    #expect(svg.components(separatedBy: "fill-opacity=\"1.00000\"").count == 3)
    #expect(!svg.contains("fill-opacity=\"0.50000\""))
}

@Test func inversePointTransformationReversesRotationAndScale() {
    let transform = Transform2D(
        rotation: 90,
        scale: .init(width: 2, height: 3)
    )
    let center = Point2D(x: 10, y: 20)
    let original = Point2D(x: 16, y: 35)

    let transformed = original.applying(transform, around: center)
    let restored = transformed.invertedApplying(transform, around: center)

    #expect(abs(restored.x - original.x) < 0.0001)
    #expect(abs(restored.y - original.y) < 0.0001)
}

@Test func concaveStarTriangulationStaysInsideContour() {
    let points = (0..<10).map { index -> Point2D in
        let angle = -Double.pi * 0.5 + Double(index) * Double.pi / 5
        let radius = index.isMultiple(of: 2) ? 50.0 : 20.0
        return Point2D(x: cos(angle) * radius, y: sin(angle) * radius)
    }

    let triangles = GeometryBuilder.triangulate(contour: points)

    #expect(triangles.count == 8)
    #expect(triangles.allSatisfy { triangle in
        let centerX = (triangle.a.x + triangle.b.x + triangle.c.x) / 3
        let centerY = (triangle.a.y + triangle.b.y + triangle.c.y) / 3
        let center = Point2D(
            x: centerX,
            y: centerY
        )
        let crossings = points.indices.reduce(into: 0) { count, index in
            let a = points[index]
            let b = points[(index + 1) % points.count]
            if (a.y > center.y) != (b.y > center.y),
               center.x < (b.x - a.x) * (center.y - a.y) / (b.y - a.y) + a.x {
                count += 1
            }
        }
        return !crossings.isMultiple(of: 2)
    })
}

@Test func sketchShapeGroupEvenOddRulePreservesGlyphCounterAcrossChildPaths() {
    // Sketch serializes this as one ShapeGroup with two `shapePath` children
    // using `booleanOperation: -1` and `style.windingRule: 1` (even-odd).
    // The inner contour is not a subtract Boolean layer; it is a counter in
    // the group's shared fill collection, just like the bowl of a “P”.
    func closedPath(_ points: [Point2D]) -> RenderNode {
        RenderNode(
            id: .init(), name: "Path",
            bounds: .init(origin: .init(), size: .init(width: 100, height: 100)),
            transform: .init(), visibility: true, locked: false, opacity: 1,
            fills: [], strokes: [], effects: [],
            nodePayload: .path(.init(
                contours: [.init(points: points.map { .init(position: $0) })],
                isClosed: true,
                booleanOperation: SketchBooleanOperation.add.rawValue
            ))
        )
    }
    let outer = closedPath([
        .init(x: 0, y: 0), .init(x: 100, y: 0),
        .init(x: 100, y: 100), .init(x: 0, y: 100)
    ])
    // Deliberately use the same winding direction. The source winding rule,
    // not an orientation/nesting heuristic, is what makes this a hole.
    let counter = closedPath([
        .init(x: 25, y: 25), .init(x: 75, y: 25),
        .init(x: 75, y: 75), .init(x: 25, y: 75)
    ])
    let glyph = RenderNode(
        id: .init(), name: "P counter",
        bounds: .init(origin: .init(), size: .init(width: 100, height: 100)),
        transform: .init(), visibility: true, locked: false, opacity: 1,
        fills: [.init()], strokes: [], effects: [],
        nodePayload: .group(.init(isSketchShapeGroup: true, sketchWindingRule: 1)),
        children: [outer, counter]
    )

    let mesh = GeometryBuilder.buildMesh(for: glyph)
    func contains(_ point: Point2D, in triangle: GeometryTriangle) -> Bool {
        let area = (triangle.b.x - triangle.a.x) * (triangle.c.y - triangle.a.y)
            - (triangle.b.y - triangle.a.y) * (triangle.c.x - triangle.a.x)
        guard abs(area) > 0.000_001 else { return false }
        func signedArea(_ a: Point2D, _ b: Point2D, _ c: Point2D) -> Double {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        let first = signedArea(triangle.a, triangle.b, point) / area
        let second = signedArea(triangle.b, triangle.c, point) / area
        let third = signedArea(triangle.c, triangle.a, point) / area
        return first >= -0.000_001 && second >= -0.000_001 && third >= -0.000_001
    }

    #expect(mesh.triangles.contains { contains(.init(x: 10, y: 10), in: $0) })
    #expect(!mesh.triangles.contains { contains(.init(x: 50, y: 50), in: $0) })
}

@Test func hiddenShapeGroupOperandIsExcludedFromBooleanMesh() {
    func contour(_ x: Double, _ visible: Bool) -> RenderNode {
        let points = [
            Point2D(x: x, y: 0), Point2D(x: x + 40, y: 0),
            Point2D(x: x + 40, y: 40), Point2D(x: x, y: 40)
        ]
        return RenderNode(
            id: .init(), name: "Path",
            bounds: .init(origin: .init(x: x, y: 0), size: .init(width: 40, height: 40)),
            transform: .init(), visibility: visible, locked: false, opacity: 1,
            fills: [], strokes: [], effects: [],
            nodePayload: .path(.init(
                contours: [.init(points: points.map { .init(position: $0) })],
                isClosed: true
            ))
        )
    }
    let first = contour(0, true)
    let second = contour(50, true)
    let group = RenderNode(
        id: .init(), name: "Boolean",
        bounds: .init(origin: .init(), size: .init(width: 90, height: 40)),
        transform: .init(), visibility: true, locked: false, opacity: 1,
        fills: [.init()], strokes: [], effects: [],
        nodePayload: .group(.init(isSketchShapeGroup: true, sketchWindingRule: 0)),
        children: [first, second]
    )
    let visibleMesh = GeometryBuilder.buildMesh(for: group)
    var hiddenGroup = group
    hiddenGroup.children[1].visibility = false
    let hiddenMesh = GeometryBuilder.buildMesh(for: hiddenGroup)

    #expect(visibleMesh.contours.count == 2)
    #expect(hiddenMesh.contours.count == 1)
}

@Test func sketchShapeGroupNonZeroRulePreservesOppositeWindingGlyphCounter() {
    func path(_ points: [Point2D]) -> RenderNode {
        RenderNode(
            id: .init(), name: "Path",
            bounds: .init(origin: .init(), size: .init(width: 100, height: 100)),
            transform: .init(), visibility: true, locked: false, opacity: 1,
            fills: [], strokes: [], effects: [],
            nodePayload: .path(.init(
                contours: [.init(points: points.map { .init(position: $0) })],
                isClosed: true,
                windingRule: 1,
                booleanOperation: -1
            ))
        )
    }
    // This is the same serialized structure as the selected Sketch O: its
    // parent ShapeGroup owns a non-zero fill and its two child paths are the
    // outer contour plus a counter in the opposite direction.
    let outer = path([
        .init(x: 0, y: 0), .init(x: 100, y: 0),
        .init(x: 100, y: 100), .init(x: 0, y: 100)
    ])
    let counter = path([
        .init(x: 25, y: 25), .init(x: 25, y: 75),
        .init(x: 75, y: 75), .init(x: 75, y: 25)
    ])
    let glyph = RenderNode(
        id: .init(), name: "O",
        bounds: .init(origin: .init(), size: .init(width: 100, height: 100)),
        transform: .init(), visibility: true, locked: false, opacity: 1,
        fills: [.init()], strokes: [], effects: [],
        nodePayload: .group(.init(isSketchShapeGroup: true, sketchWindingRule: 0)),
        children: [outer, counter]
    )

    let mesh = GeometryBuilder.buildMesh(for: glyph)
    func covers(_ point: Point2D, _ triangle: GeometryTriangle) -> Bool {
        let cross = { (a: Point2D, b: Point2D, c: Point2D) in
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        let area = cross(triangle.a, triangle.b, triangle.c)
        guard abs(area) > 0.000_001 else { return false }
        let a = cross(triangle.a, triangle.b, point) / area
        let b = cross(triangle.b, triangle.c, point) / area
        let c = cross(triangle.c, triangle.a, point) / area
        return a >= -0.000_001 && b >= -0.000_001 && c >= -0.000_001
    }
    #expect(mesh.triangles.contains { covers(.init(x: 10, y: 10), $0) })
    #expect(!mesh.triangles.contains { covers(.init(x: 50, y: 50), $0) })
}

@Test func rectanglePointRadiusUsesSerializedCornerOrder() {
    // This is the source geometry used by Hanami's Rectangle Copy 7:
    // top-left/top-right are max-radius points, the bottom corners are sharp.
    // The contour must therefore have a continuous top cap and untouched
    // straight bottom/side edges; a synthetic uniform rounded rectangle
    // would incorrectly round the bottom corners as well.
    let rectangle = RectangleData(
        cornerStyle: .rounded,
        cornerMode: .individual,
        cornerRadii: .init(topLeft: 100, topRight: 100, bottomRight: 0, bottomLeft: 0),
        pointRadiusBehaviour: 1
    )
    let mesh = GeometryBuilder.rectangleMesh(
        for: .init(origin: .init(x: 0, y: 0), size: .init(width: 159, height: 92)),
        rectangle: rectangle
    )
    let contour = mesh.contours[0]
    let hasBottomRight = contour.contains { point in
        abs(point.x - 159) < 0.0001 && abs(point.y - 92) < 0.0001
    }
    let hasBottomLeft = contour.contains { point in
        abs(point.x) < 0.0001 && abs(point.y - 92) < 0.0001
    }
    let hasTopInterior = contour.contains { point in
        abs(point.y) < 0.0001 && point.x > 0 && point.x < 159
    }
    let hasSketchScaledTopApex = contour.contains { point in
        abs(point.x - 79.5) < 0.0001 && abs(point.y) < 0.0001
    }
    #expect(mesh.isClosed)
    #expect(contour.count > 8)
    #expect(hasBottomRight)
    #expect(hasBottomLeft)
    #expect(hasTopInterior)
    #expect(hasSketchScaledTopApex)
}

@Test func cubicOvalPathDoesNotCollapseToAnchors() {
    let width = 10.60591304347828
    let height = 11.08799999999998
    let k = 0.2238576251
    let points = [
        PathPoint(position: .init(x: width * 0.5, y: height), inHandle: .init(x: width * k, y: height), outHandle: .init(x: width * (1 - k), y: height), curveMode: 2),
        PathPoint(position: .init(x: width, y: height * 0.5), inHandle: .init(x: width, y: height * k), outHandle: .init(x: width, y: height * (1 - k)), curveMode: 2),
        PathPoint(position: .init(x: width * 0.5, y: 0), inHandle: .init(x: width * (1 - k), y: 0), outHandle: .init(x: width * k, y: 0), curveMode: 2),
        PathPoint(position: .init(x: 0, y: height * 0.5), inHandle: .init(x: 0, y: height * (1 - k)), outHandle: .init(x: 0, y: height * k), curveMode: 2)
    ]
    let mesh = GeometryBuilder.pathMesh(
        for: .init(origin: .init(x: 0, y: 0), size: .init(width: width, height: height)),
        path: .init(contours: [.init(points: points)], isClosed: true)
    )
    #expect(mesh.contours[0].count > 16)
    #expect(mesh.triangles.count > 8)
}

@Test func openPathSimplificationPreservesSerializedEndpoints() {
    // The first anchor is collinear with the fabricated last→first chord
    // that a cyclic simplifier would create. An open path must not use that
    // chord: the endpoint is part of the serialized Bézier geometry.
    let points = [
        PathPoint(position: .init(x: 0, y: 0)),
        PathPoint(position: .init(x: 1, y: 0)),
        PathPoint(position: .init(x: 1, y: 1)),
        PathPoint(position: .init(x: -1, y: 0))
    ]
    let path = PathData(points: points, isClosed: false)
    let mesh = GeometryBuilder.pathMesh(
        for: .init(origin: .init(x: -1, y: 0), size: .init(width: 2, height: 1)),
        path: path
    )
    let contour = mesh.contours[0]
    #expect(contour.first == points[0].position)
    #expect(contour.last == points[3].position)
}

@Test func openPathPointRadiusRoundsInteriorCorner() {
    let points = [
        PathPoint(position: .init(x: 0, y: 0)),
        PathPoint(position: .init(x: 0.5, y: 1), cornerRadius: 100),
        PathPoint(position: .init(x: 1, y: 0))
    ]
    let mesh = GeometryBuilder.pathMesh(
        for: .init(origin: .init(x: 0, y: 0), size: .init(width: 1, height: 1)),
        path: .init(contours: [.init(points: points)], isClosed: false, pointRadiusBehaviour: 1)
    )
    let contour = mesh.contours[0]
    let first = contour[0]
    let last = contour[contour.count - 1]
    #expect(abs(first.x - points[0].position.x) < 0.000001)
    #expect(abs(first.y - points[0].position.y) < 0.000001)
    #expect(abs(last.x - points[2].position.x) < 0.000001)
    #expect(abs(last.y - points[2].position.y) < 0.000001)
    #expect(mesh.contours[0].count > 3)
}
