import Foundation
import CoreGraphics

public struct GeometryTriangle: Hashable, Sendable {
    public var a: Point2D
    public var b: Point2D
    public var c: Point2D

    public init(a: Point2D, b: Point2D, c: Point2D) {
        self.a = a
        self.b = b
        self.c = c
    }
}

public struct GeometryMesh: Hashable, Sendable {
    public var contours: [[Point2D]]
    public var triangles: [GeometryTriangle]
    public var isClosed: Bool

    public init(
        contours: [[Point2D]] = [],
        triangles: [GeometryTriangle] = [],
        isClosed: Bool = true
    ) {
        self.contours = contours
        self.triangles = triangles
        self.isClosed = isClosed
    }

    public var isEmpty: Bool {
        contours.isEmpty
    }
}

public struct GeometrySignature: Hashable, Sendable {
    public var nodeID: NodeID
    public var bounds: Rect2D
    public var transform: Transform2D
    public var payload: NodePayload
    public var childCount: Int
    public var childIDs: [NodeID]
    public var childPayloads: [NodePayload]
    public var childBounds: [Rect2D]
    public var childTransforms: [Transform2D]
    public var childBooleanOperations: [Int?]
    public var childVisibilities: [Bool]
    public var fillClosure: Bool

    public init(
        nodeID: NodeID,
        bounds: Rect2D,
        transform: Transform2D = .init(),
        payload: NodePayload,
        childCount: Int,
        childIDs: [NodeID] = [],
        childPayloads: [NodePayload] = [],
        childBounds: [Rect2D] = [],
        childTransforms: [Transform2D] = [],
        childBooleanOperations: [Int?] = [],
        childVisibilities: [Bool] = [],
        fillClosure: Bool = false
    ) {
        self.nodeID = nodeID
        self.bounds = bounds
        self.transform = transform
        self.payload = payload
        self.childCount = childCount
        self.childIDs = childIDs
        self.childPayloads = childPayloads
        self.childBounds = childBounds
        self.childTransforms = childTransforms
        self.childBooleanOperations = childBooleanOperations
        self.childVisibilities = childVisibilities
        self.fillClosure = fillClosure
    }
}

public final class GeometryCache {
    private var meshes: [GeometrySignature: GeometryMesh] = [:]
    private var evenOddOperandMeshes: [GeometrySignature: GeometryMesh] = [:]

    public private(set) var cacheHits: Int = 0
    public private(set) var cacheMisses: Int = 0

    public init() {}

    public func mesh(for node: RenderNode, fill: Bool = false) -> GeometryMesh {
        let signature = GeometrySignature(
            nodeID: node.id,
            bounds: node.bounds,
            transform: node.transform,
            payload: node.nodePayload,
            childCount: node.children.count,
            childIDs: node.children.map(\.id),
            childPayloads: node.children.map(\.nodePayload),
            childBounds: node.children.map(\.bounds),
            childTransforms: node.children.map(\.transform),
            childBooleanOperations: node.children.map(\.booleanOperation),
            childVisibilities: node.children.map(\.visibility),
            fillClosure: fill
        )
        if let cached = meshes[signature] {
            cacheHits += 1
            return cached
        }
        let built = fill
            ? GeometryBuilder.buildFillMesh(for: node)
            : GeometryBuilder.buildMesh(for: node)
        meshes[signature] = built
        cacheMisses += 1
        return built
    }

    public func invalidate(nodeID: NodeID) {
        meshes = meshes.filter { $0.key.nodeID != nodeID }
        evenOddOperandMeshes = evenOddOperandMeshes.filter { $0.key.nodeID != nodeID }
    }

    public func removeAll() {
        meshes.removeAll()
        evenOddOperandMeshes.removeAll()
    }

    public func evenOddOperands(for node: RenderNode) -> GeometryMesh {
        let signature = GeometrySignature(
            nodeID: node.id, bounds: node.bounds, transform: node.transform,
            payload: node.nodePayload,
            childCount: node.children.count, childIDs: node.children.map(\.id),
            childPayloads: node.children.map(\.nodePayload),
            childBounds: node.children.map(\.bounds),
            childTransforms: node.children.map(\.transform),
            childBooleanOperations: node.children.map(\.booleanOperation),
            childVisibilities: node.children.map(\.visibility)
        )
        if let cached = evenOddOperandMeshes[signature] { return cached }
        let mesh = GeometryBuilder.evenOddOperandMesh(for: node)
        evenOddOperandMeshes[signature] = mesh
        return mesh
    }
}

public enum GeometryBuilder {
    /// An open Sketch path may carry a fill. Fill geometry closes its contour
    /// implicitly, while stroke geometry keeps the source path open.
    public static func buildFillMesh(for node: RenderNode) -> GeometryMesh {
        guard case .path(var path) = node.nodePayload, !path.isClosed else {
            return buildMesh(for: node)
        }
        path.isClosed = true
        var filledNode = node
        filledNode.nodePayload = .path(path)
        return buildMesh(for: filledNode)
    }

    public static func buildMesh(for node: RenderNode) -> GeometryMesh {
        switch node.nodePayload {
        case .rectangle(let rectangle):
            if let customPath = rectangle.customPath {
                return pathMesh(
                    for: node.bounds,
                    path: resolvedCustomRectanglePath(customPath, in: node.bounds)
                )
            }
            return rectangleMesh(for: node.bounds, rectangle: rectangle)
        case .ellipse:
            return ellipseMesh(for: node.bounds)
        case .path(let path):
            return pathMesh(for: node.bounds, path: path)
        case .text, .image, .artboard, .section, .slice:
            return rectangleMesh(for: node.bounds)
        case .group(let group):
            guard group.isSketchShapeGroup else { return GeometryMesh() }
            return compoundShapeGroupMesh(for: node, group: group)
        case .symbolInstance:
            return GeometryMesh()
        }
    }

    /// Returns the independently tessellated operands of a Sketch ShapeGroup
    /// whose source fill rule is even-odd. The Metal renderer toggles these
    /// triangles in stencil; it does not infer counters from contour order or
    /// winding direction.
    public static func evenOddOperandMesh(for node: RenderNode) -> GeometryMesh {
        guard case let .group(group) = node.nodePayload,
              group.isSketchShapeGroup,
              group.sketchWindingRule == 1 else {
            return GeometryMesh()
        }
        let paths = compoundShapePaths(in: node)
        let meshes = paths.map { pathMesh(for: node.bounds, path: $0) }
        return GeometryMesh(
            contours: meshes.flatMap(\.contours),
            triangles: meshes.flatMap(\.triangles),
            isClosed: paths.allSatisfy(\.isClosed)
        )
    }

    private static func compoundShapeGroupMesh(for node: RenderNode, group: GroupData) -> GeometryMesh {
        // A Sketch shapeGroup may contain a single path (common for icon
        // glyphs). The parent still owns the effective fill, so it must be
        // tessellated just like a multi-contour compound group.
        guard !node.children.isEmpty else { return GeometryMesh() }
        let paths = compoundShapePaths(in: node)
        guard !paths.isEmpty else { return GeometryMesh() }

        let hasExplicitChildBoolean = paths.contains { path in
            path.contourBooleanOperations.contains { operation in
                guard let operation else { return false }
                return (0...3).contains(operation)
            } || path.booleanOperation.map { (0...3).contains($0) } == true
        }

        let allChildrenAreUnion = paths.allSatisfy { path in
            if let operation = path.booleanOperation {
                return operation == SketchBooleanOperation.union.rawValue
            }
            return !path.contourBooleanOperations.isEmpty
                && path.contourBooleanOperations.allSatisfy {
                    $0 == SketchBooleanOperation.union.rawValue
                }
        }
        if hasExplicitChildBoolean, allChildrenAreUnion {
            let meshes = paths.map { pathMesh(for: node.bounds, path: $0) }
            return GeometryMesh(
                contours: meshes.flatMap(\.contours),
                triangles: meshes.flatMap(\.triangles),
                isClosed: paths.allSatisfy(\.isClosed)
            )
        }

        if !hasExplicitChildBoolean {
            // `booleanOperation: -1` means that Sketch has not requested a
            // Boolean *operation* between these child layers. It does not
            // make them independent paint operations: the ShapeGroup still
            // supplies one serialized fill rule for the entire contour
            // collection. In particular, a glyph's outer contour and its
            // counter can be separate shapePath children. Splitting them
            // into independent meshes paints the counter and destroys P/O/R
            // holes. Preserve their source order and evaluate exactly the
            // group winding rule in one compound fill.
            let windingRule = group.sketchWindingRule ?? paths.first?.windingRule

            return pathMesh(
                for: node.bounds,
                path: PathData(
                    contours: paths.flatMap(\.contours),
                    isClosed: paths.allSatisfy(\.isClosed),
                    windingRule: windingRule
                )
            )
        }
        // Boolean operations are ordered between serialized *layers*, not
        // between every contour produced by those layers. In particular, a
        // nested ShapeGroup can contain an outer contour and one or more
        // holes; applying the parent's operation to each contour separately
        // changes the result. Resolve each layer to one multi-contour CGPath,
        // then apply its operation to the accumulated region.
        var accumulated: PathData?
        for path in paths {
            let mesh = pathMesh(for: node.bounds, path: path)
            guard !mesh.contours.isEmpty else { continue }
            let operand = PathData(
                contours: mesh.contours.map { contour in
                    PathContour(points: contour.map { PathPoint(position: $0) })
                },
                isClosed: true,
                windingRule: group.sketchWindingRule ?? path.windingRule
            )
            guard let existing = accumulated else {
                accumulated = operand
                continue
            }
            let rawOperation = path.booleanOperation
                ?? path.contourBooleanOperations.first(where: { $0 != nil }) ?? -1
            guard let operation = rawOperation.flatMap(SketchBooleanOperation.init(rawValue:)),
                  operation != .add else {
                // `-1` is Sketch's None/Add mode: retain both contours in
                // the same fill collection without inventing a Boolean op.
                accumulated = PathData(
                    contours: existing.contours + operand.contours,
                    isClosed: true,
                    windingRule: group.sketchWindingRule ?? path.windingRule
                )
                continue
            }
            accumulated = existing.applying(operation, with: operand) ?? existing
        }
        guard let accumulated else { return GeometryMesh() }
        return pathMesh(for: node.bounds, path: accumulated)
    }

    private static func compoundShapePaths(in node: RenderNode) -> [PathData] {
        let result = node.children.flatMap { child -> [PathData] in
            // A Sketch ShapeGroup owns its effective paint, but its operand
            // layers retain their own serialized styles for editing. Whether
            // a child has a fill or border must not decide whether its path
            // participates in the parent's Boolean geometry.
            guard child.visibility else { return [] }
            switch child.nodePayload {
            case .path(let path) where path.isClosed:
                var operand = path
                operand.booleanOperation = serializedBooleanOperation(of: child) ?? path.booleanOperation
                return [operand.transformedForBooleanOperand(of: child)]
            case .path:
                // Boolean clipping operates on closed regions only. Every
                // open Sketch path remains an open stroke operand; its layer
                // operation must not make us synthesize a closing edge.
                return []
            case .rectangle(let rectangle):
                // An edited Sketch Rectangle keeps its rectangle layer class
                // even when its serialized points form a custom contour. In
                // a shapeGroup it is still a Boolean operand, so collect the
                // exact imported contour rather than dropping it or replacing
                // it with a generated four-corner rectangle.
                if let customPath = rectangle.customPath {
                    let resolved = resolvedCustomRectanglePath(customPath, in: child.bounds)
                    return [resolved.transformedForBooleanOperand(of: child)]
                }
                // Rectangles with serialized corner-radius metadata do not
                // have a custom PathData payload. Reuse the same canonical
                // rectangle tessellation used by the standalone rectangle
                // renderer so the operand remains part of the group's
                // compound mesh (and therefore receives the group border).
                let rectangleMesh = rectangleMesh(for: child.bounds, rectangle: rectangle)
                let contours = rectangleMesh.contours.map { contour in
                    PathContour(points: contour.map { PathPoint(position: $0) })
                }
                let operand = contours.isEmpty ? nil : PathData(
                    contours: contours,
                    isClosed: true,
                    booleanOperation: serializedBooleanOperation(of: child) ?? rectangle.booleanOperation
                )
                return operand.map { [$0.transformedForBooleanOperand(of: child)] } ?? []
            case .ellipse(let ellipse):
                // Native Sketch Ovals are represented by an ellipse payload
                // when their serialized four-point contour has no editable
                // handles.  They remain real Boolean operands inside a
                // ShapeGroup; dropping this payload made an otherwise valid
                // outer logo circle produce an empty parent mesh.
                let mesh = ellipseMesh(for: child.bounds)
                let contours = mesh.contours.map { contour in
                    PathContour(points: contour.map { PathPoint(position: $0) })
                }
                guard !contours.isEmpty else { return [] }
                return [PathData(contours: contours, isClosed: true, booleanOperation: serializedBooleanOperation(of: child) ?? ellipse.booleanOperation)
                    .transformedForBooleanOperand(of: child)]
            case .group(let group):
                // ShapeGroup operands may be wrapped in ordinary groups. A
                // group in this position is still one serialized Boolean
                // operand; dropping it makes the parent operate on the wrong
                // contour (and can paint its fallback rectangle over later
                // siblings). Flatten the nested contours, apply the wrapper
                // transform once, and carry the wrapper's operation onto the
                // first contour so the ordered resolver sees the same
                // operation that Sketch stores on the group.
                guard !child.children.isEmpty else { return [] }
                let preservesMaskOperand = isSerializedIntersectionMaskOperand(child, in: node)
                let nested = (preservesMaskOperand
                    ? rawCompoundShapePaths(in: child)
                    : compoundShapePaths(in: child)).map {
                    $0.transformedForBooleanOperand(of: child)
                }
                guard !nested.isEmpty else { return [] }

                // A nested Sketch shapeGroup is one Boolean operand at the
                // parent level. Do not flatten its contours into the
                // parent's ordered operation stream: resolve the nested group
                // first, exactly in its serialized child order.
                if group.isSketchShapeGroup || group.sketchBooleanOperation != nil {
                    let nestedContours = nested.flatMap(\.contours)
                    guard !nestedContours.isEmpty else { return [] }
                    // This is the serialized form Sketch uses for the face
                    // mask: exactly one nested ShapeGroup and one Rectangle,
                    // both carrying Intersect. Preserve the nested group's
                    // multi-contour region only for that mask structure. All
                    // other nested groups retain the pre-fix contour behavior
                    // so this compatibility rule cannot reshape unrelated
                    // artwork.
                    let nestedPath = PathData(
                        contours: nestedContours,
                        isClosed: nested.allSatisfy(\.isClosed),
                        windingRule: group.sketchWindingRule ?? nested.first?.windingRule,
                        // `booleanOperation` on a Sketch layer describes how
                        // this layer combines with its preceding sibling in
                        // the *parent* ShapeGroup. It is not an operation to
                        // apply to this group's own serialized children. The
                        // child operations have already been resolved into
                        // `nestedContours`; applying the group's value here
                        // would repeat the parent operation one level early
                        // (for example, turning two Union circles into an
                        // empty Intersect before the outer group sees them).
                        booleanOperation: nil,
                        contourBooleanOperations: preservesMaskOperand
                            ? []
                            : nested.flatMap { path in
                                path.contourBooleanOperations.count == path.contours.count
                                    ? path.contourBooleanOperations
                                    : path.contours.map { _ in path.booleanOperation }
                            },
                        contourWindingRules: nested.flatMap { path in
                            path.contourWindingRules.count == path.contours.count
                                ? path.contourWindingRules
                                : path.contours.map { _ in path.windingRule }
                        }
                    )
                    let resolved = pathMesh(for: child.bounds, path: nestedPath)
                    guard !resolved.contours.isEmpty else { return [] }
                    let operation = serializedBooleanOperation(of: child)
                    return [PathData(
                        contours: resolved.contours.map { contour in
                            PathContour(points: contour.map { PathPoint(position: $0) })
                        },
                        isClosed: true,
                        booleanOperation: operation,
                        contourBooleanOperations: []
                    )]
                }
                return nested
            case .artboard:
                let contour = rectangleMesh(for: child.bounds).contours.map { points in
                    PathContour(points: points.map { PathPoint(position: $0) })
                }
                return [PathData(
                    contours: contour,
                    isClosed: true,
                    booleanOperation: serializedBooleanOperation(of: child)
                ).transformedForBooleanOperand(of: child)]
            case .symbolInstance:
                // Symbol instances are expanded into editable children by the
                // importer. Treat the instance as one operand at the parent
                // level, while resolving its internal geometry first.
                let nested = compoundShapePaths(in: child)
                let contours = nested.flatMap(\.contours)
                guard !contours.isEmpty else { return [] }
                return [PathData(
                    contours: contours,
                    isClosed: nested.allSatisfy(\.isClosed),
                    booleanOperation: serializedBooleanOperation(of: child)
                ).transformedForBooleanOperand(of: child)]
            default:
                return []
            }
        }
        return result
    }

    /// Collects the serialized contours without applying any child Boolean
    /// operation. This is used only after the exact two-sibling intersection
    /// mask structure has been identified; it prevents an inner ShapeGroup's
    /// operation from consuming the mask operand before the outer rectangle
    /// intersection is evaluated.
    private static func rawCompoundShapePaths(in node: RenderNode) -> [PathData] {
        node.children.flatMap { child -> [PathData] in
            guard child.visibility else { return [] }
            switch child.nodePayload {
            case .path(let path):
                return [path.transformedForBooleanOperand(of: child)]
            case .rectangle(let rectangle):
                if let customPath = rectangle.customPath {
                    return [resolvedCustomRectanglePath(customPath, in: child.bounds)
                        .transformedForBooleanOperand(of: child)]
                }
                let mesh = rectangleMesh(for: child.bounds, rectangle: rectangle)
                let contours = mesh.contours.map { contour in
                    PathContour(points: contour.map { PathPoint(position: $0) })
                }
                guard !contours.isEmpty else { return [] }
                return [PathData(contours: contours, isClosed: true)
                    .transformedForBooleanOperand(of: child)]
            case .ellipse:
                let mesh = ellipseMesh(for: child.bounds)
                let contours = mesh.contours.map { contour in
                    PathContour(points: contour.map { PathPoint(position: $0) })
                }
                guard !contours.isEmpty else { return [] }
                return [PathData(contours: contours, isClosed: true)
                    .transformedForBooleanOperand(of: child)]
            case .group:
                return rawCompoundShapePaths(in: child)
            case .artboard:
                let contours = rectangleMesh(for: child.bounds).contours.map { contour in
                    PathContour(points: contour.map { PathPoint(position: $0) })
                }
                return [PathData(contours: contours, isClosed: true)
                    .transformedForBooleanOperand(of: child)]
            case .symbolInstance:
                return rawCompoundShapePaths(in: child)
            default:
                return []
            }
        }
    }

    private static func isSerializedIntersectionMaskOperand(_ child: RenderNode, in parent: RenderNode) -> Bool {
        // In the source file the wrapper group and its rectangle are siblings
        // of the outer ShapeGroup. The wrapper itself contains one nested
        // ShapeGroup; the rectangle is not inside that wrapper.
        guard parent.children.count == 2 else { return false }
        guard serializedBooleanOperation(of: child) == SketchBooleanOperation.intersect.rawValue else {
            return false
        }
        guard child.children.count == 1,
              case .group(let nestedGroup) = child.children[0].nodePayload,
              nestedGroup.isSketchShapeGroup else {
            return false
        }
        let hasSiblingRectangle = parent.children.contains { sibling in
            if sibling.id == child.id { return false }
            if case .rectangle = sibling.nodePayload {
                return serializedBooleanOperation(of: sibling) == SketchBooleanOperation.intersect.rawValue
            }
            return false
        }
        return hasSiblingRectangle
    }

    private static func serializedBooleanOperation(of node: RenderNode) -> Int? {
        if let operation = node.booleanOperation {
            return operation
        }
        switch node.nodePayload {
        case .path(let path): return path.booleanOperation
        case .rectangle(let rectangle): return rectangle.booleanOperation
        case .group(let group): return group.sketchBooleanOperation
        case .ellipse, .text, .image, .artboard, .section, .slice, .symbolInstance:
            return nil
        }
    }


    public static func rectangleMesh(for bounds: Rect2D) -> GeometryMesh {
        let rect = bounds.normalized
        let contour = [
            Point2D(x: rect.minX, y: rect.minY),
            Point2D(x: rect.maxX, y: rect.minY),
            Point2D(x: rect.maxX, y: rect.maxY),
            Point2D(x: rect.minX, y: rect.maxY)
        ]
        return GeometryMesh(
            contours: [contour],
            triangles: triangulate(contour: contour),
            isClosed: true
        )
    }

    /// Sketch serializes a point corner radius of `100` as the maximum-radius
    /// toggle, not as a literal 100-point radius. Resolve that source semantic
    /// only in the immutable geometry copy; the imported PathData retains the
    /// original value for editing and export.
    public static func resolvedCustomRectanglePath(_ path: PathData, in bounds: Rect2D) -> PathData {
        // A Sketch Rectangle can retain an explicit contour while its frame
        // participates in relative resizing. The serialized points are in
        // the original document frame, so rendering them verbatim after the
        // frame changes leaves the visual rectangle at its old size. Resolve
        // the contour into the current frame without changing the stored
        // path: corner radii remain source values and therefore keep the
        // expected pill/end-cap appearance when only the width grows.
        let source = path.bounds.normalized
        let destination = bounds.normalized
        let scaleX = source.size.width > 0 ? destination.size.width / source.size.width : 1
        let scaleY = source.size.height > 0 ? destination.size.height / source.size.height : 1
        func mapped(_ point: Point2D) -> Point2D {
            Point2D(
                x: destination.minX + (point.x - source.minX) * scaleX,
                y: destination.minY + (point.y - source.minY) * scaleY
            )
        }
        let contours = path.contours.map { contour in
            PathContour(points: contour.points.map { point in
                // Keep the serialized radius. Sketch resolves an oversized
                // point radius against the adjoining edge lengths later; it
                // is not equivalent to replacing 100 with half the bounds.
                // In particular, two 100-point top corners on a 159×92
                // rectangle resolve to 79.5 each, not 46 each.
                var resolved = point
                resolved.position = mapped(point.position)
                resolved.inHandle = point.inHandle.map(mapped)
                resolved.outHandle = point.outHandle.map(mapped)
                return resolved
            })
        }
        return PathData(
            contours: contours,
            isClosed: path.isClosed,
            intent: path.intent,
            polygonSides: path.polygonSides,
            windingRule: path.windingRule,
            booleanOperation: path.booleanOperation,
            contourBooleanOperations: path.contourBooleanOperations,
            contourGroupIDs: path.contourGroupIDs,
            contourWindingRules: path.contourWindingRules,
            pointRadiusBehaviour: path.pointRadiusBehaviour,
            isEdited: path.isEdited,
            corners: path.corners
        )
    }

    public static func rectangleMesh(for bounds: Rect2D, rectangle: RectangleData) -> GeometryMesh {
        let rect = bounds.normalized
        guard rect.size.width > 0, rect.size.height > 0 else {
            return GeometryMesh()
        }

        let radii = cornerRadii(for: rectangle, in: rect)
        guard radii.topLeft > 0 || radii.topRight > 0 || radii.bottomRight > 0 || radii.bottomLeft > 0 else {
            return rectangleMesh(for: bounds)
        }

        let contour: [Point2D]
        switch rectangle.cornerStyle {
        case .angled, .insideSquare:
            contour = angledRectangleContour(in: rect, radii: radii)
        case .smooth:
            contour = continuousRectangleContour(
                in: rect,
                radii: radii,
                smoothing: rectangle.cornerSmoothing,
                segmentsPerCorner: 14
            )
        case .auto, .rounded:
            // A native Sketch rectangle is serialized as four curve points
            // with an individual `cornerRadius` on each point. Feed that
            // representation through the same point-radius resolver used by
            // imported paths. This preserves Sketch's edge-local clamping,
            // corner order and canonical curve flattening; a separately
            // sampled rectangle arc would lose those source semantics.
            let points = [
                PathPoint(
                    position: Point2D(x: rect.minX, y: rect.minY),
                    cornerRadius: radii.topLeft,
                    cornerStyle: 0,
                    curveMode: 1
                ),
                PathPoint(
                    position: Point2D(x: rect.maxX, y: rect.minY),
                    cornerRadius: radii.topRight,
                    cornerStyle: 0,
                    curveMode: 1
                ),
                PathPoint(
                    position: Point2D(x: rect.maxX, y: rect.maxY),
                    cornerRadius: radii.bottomRight,
                    cornerStyle: 0,
                    curveMode: 1
                ),
                PathPoint(
                    position: Point2D(x: rect.minX, y: rect.maxY),
                    cornerRadius: radii.bottomLeft,
                    cornerStyle: 0,
                    curveMode: 1
                )
            ]
            contour = flattenedContourWithRoundedCorners(points)
        case .insideArc:
            let segments = 10
            contour = roundedRectangleContour(in: rect, radii: radii, segmentsPerCorner: segments)
        }

        return GeometryMesh(
            contours: [contour],
            triangles: triangulate(contour: contour),
            isClosed: true
        )
    }

    public static func ellipseMesh(for bounds: Rect2D, segments: Int = 32) -> GeometryMesh {
        let rect = bounds.normalized
        guard rect.size.width > 0, rect.size.height > 0 else {
            return GeometryMesh()
        }

        let center = rect.center
        let rx = rect.size.width * 0.5
        let ry = rect.size.height * 0.5
        let contour = (0..<max(segments, 8)).map { index -> Point2D in
            // Preserve the canonical contour origin used by the serialized
            // oval's rotation + dash phase. The contour is cyclic geometry,
            // but its origin is significant for a dashed stroke.
            let angle = Double(index) / Double(max(segments, 8)) * Double.pi * 2
            return Point2D(
                x: center.x + cos(angle) * rx,
                y: center.y + sin(angle) * ry
            )
        }
        return GeometryMesh(
            contours: [contour],
            triangles: triangulate(contour: contour),
            isClosed: true
        )
    }

    public static func pathMesh(for bounds: Rect2D, path: PathData) -> GeometryMesh {
        // Sketch path points are stored in document coordinates, while the
        // tessellator only needs relative geometry. Keeping large absolute
        // coordinates in the scanline arithmetic makes coincident crossings
        // sensitive to the layer's canvas position (the upper and lower
        // Smart Device cards expose this). Compute in a local frame and put
        // the resulting mesh back in document coordinates without changing
        // the imported PathData.
        let offset = bounds.origin
        guard offset.x != 0 || offset.y != 0 else {
            return pathMeshInDocumentCoordinates(for: bounds, path: path)
        }
        let localPath = translated(path, by: Point2D(x: -offset.x, y: -offset.y))
        let localMesh = pathMeshInDocumentCoordinates(for: bounds, path: localPath)
        return GeometryMesh(
            contours: localMesh.contours.map { contour in
                contour.map { point in
                    Point2D(x: point.x + offset.x, y: point.y + offset.y)
                }
            },
            triangles: localMesh.triangles.map { triangle in
                GeometryTriangle(
                    a: Point2D(x: triangle.a.x + offset.x, y: triangle.a.y + offset.y),
                    b: Point2D(x: triangle.b.x + offset.x, y: triangle.b.y + offset.y),
                    c: Point2D(x: triangle.c.x + offset.x, y: triangle.c.y + offset.y)
                )
            },
            isClosed: localMesh.isClosed
        )
    }

    private static func pathMeshInDocumentCoordinates(for bounds: Rect2D, path: PathData) -> GeometryMesh {
        let contours = path.contours
            .map {
                simplifiedContour(
                    flattenedContour(
                        $0.points,
                        isClosed: path.isClosed,
                        pointRadiusBehaviour: path.pointRadiusBehaviour
                    ),
                    closed: path.isClosed
                )
            }
            .filter { $0.count >= 2 }
        guard !contours.isEmpty else {
            return GeometryMesh()
        }
        let renderedContours: [[Point2D]]
        let triangles: [GeometryTriangle]
        if path.contourGroupIDs.count == contours.count,
           path.contourWindingRules.count == contours.count {
            var groups: [[Int]] = []
            for index in contours.indices {
                let groupID = path.contourGroupIDs[index]
                if let groupIndex = groups.firstIndex(where: { path.contourGroupIDs[$0[0]] == groupID }) {
                    groups[groupIndex].append(index)
                } else {
                    groups.append([index])
                }
            }
            let resolvedGroups = groups.map { indices -> (contours: [[Point2D]], triangles: [GeometryTriangle]) in
                let windingRule = path.contourWindingRules[indices[0]] ?? path.windingRule ?? 0
                let sourceContours = indices.map { contours[$0] }
                let operations = indices.map { path.contourBooleanOperations[$0] }
                let resolvedContours = resolvedGeometryContours(
                    sourceContours,
                    booleanOperations: operations,
                    collectionOperation: path.booleanOperation
                )
                return (
                    resolvedContours,
                    triangulateResolvedContours(resolvedContours, windingRule: windingRule)
                )
            }
            renderedContours = resolvedGroups.flatMap(\.contours)
            triangles = resolvedGroups.flatMap(\.triangles)
        } else {
            renderedContours = resolvedGeometryContours(
                contours,
                booleanOperations: path.contourBooleanOperations,
                collectionOperation: path.booleanOperation
            )
            triangles = triangulateResolvedContours(
                renderedContours,
                windingRule: path.windingRule ?? 0
            )
        }
        return GeometryMesh(
            contours: renderedContours,
            triangles: path.isClosed ? triangles : [],
            isClosed: path.isClosed
        )
    }

    private static func translated(_ path: PathData, by delta: Point2D) -> PathData {
        var result = path
        result.contours = path.contours.map { contour in
            PathContour(points: contour.points.map { point in
                var translated = point
                translated.position = translated.position + delta
                translated.inHandle = translated.inHandle.map { $0 + delta }
                translated.outHandle = translated.outHandle.map { $0 + delta }
                return translated
            })
        }
        return result
    }

    private static func resolvedGeometryContours(
        _ contours: [[Point2D]],
        booleanOperations: [Int?],
        collectionOperation: Int?
    ) -> [[Point2D]] {
        let hasExplicitBoolean = booleanOperations.contains { operation in
            guard let operation else { return false }
            return (0...3).contains(operation)
        }
        // The collection operation belongs to the parent ShapeGroup. It is
        // not an operation between contours within this operand.
        guard hasExplicitBoolean else { return contours }
        return resolveBooleanContours(
            contours,
            operations: booleanOperations,
            collectionOperation: collectionOperation
        ) ?? contours
    }

    /// Most Sketch ShapeGroup operands are small independent, simple closed
    /// contours. Ear clipping is equivalent to scanline filling for that
    /// subset and avoids repeatedly allocating/sorting scan bands. Complex
    /// or self-intersecting contours remain on the scanline path so their
    /// serialized winding rule is preserved.
    private static func triangulateResolvedContours(
        _ contours: [[Point2D]],
        windingRule: Int
    ) -> [GeometryTriangle] {
        guard contours.count == 1,
              let contour = contours.first,
              contour.count <= 64,
              isSimpleClosedContour(contour) else {
            return scanlineTriangulate(contours: contours, windingRule: windingRule)
        }
        let triangles = triangulate(contour: contour)
        guard triangles.count == contour.count - 2 else {
            return scanlineTriangulate(contours: contours, windingRule: windingRule)
        }
        return triangles
    }

    private static func isSimpleClosedContour(_ contour: [Point2D]) -> Bool {
        guard contour.count >= 3 else { return false }

        func orientation(_ a: Point2D, _ b: Point2D, _ c: Point2D) -> Double {
            crossProduct(a, b, c)
        }
        func liesOnSegment(_ point: Point2D, from start: Point2D, to end: Point2D) -> Bool {
            min(start.x, end.x) - 0.0000001 <= point.x
                && point.x <= max(start.x, end.x) + 0.0000001
                && min(start.y, end.y) - 0.0000001 <= point.y
                && point.y <= max(start.y, end.y) + 0.0000001
        }
        func segmentsIntersect(_ a: Point2D, _ b: Point2D, _ c: Point2D, _ d: Point2D) -> Bool {
            let abC = orientation(a, b, c)
            let abD = orientation(a, b, d)
            let cdA = orientation(c, d, a)
            let cdB = orientation(c, d, b)
            let epsilon = 0.0000001
            if ((abC > epsilon && abD < -epsilon) || (abC < -epsilon && abD > epsilon))
                && ((cdA > epsilon && cdB < -epsilon) || (cdA < -epsilon && cdB > epsilon)) {
                return true
            }
            return (abs(abC) <= epsilon && liesOnSegment(c, from: a, to: b))
                || (abs(abD) <= epsilon && liesOnSegment(d, from: a, to: b))
                || (abs(cdA) <= epsilon && liesOnSegment(a, from: c, to: d))
                || (abs(cdB) <= epsilon && liesOnSegment(b, from: c, to: d))
        }

        for first in contour.indices {
            let firstNext = (first + 1) % contour.count
            for second in (first + 1)..<contour.count {
                let secondNext = (second + 1) % contour.count
                // Adjacent edges meet at a serialized contour vertex and do
                // not make the contour self-intersecting.
                if first == second || firstNext == second || secondNext == first {
                    continue
                }
                if segmentsIntersect(
                    contour[first], contour[firstNext],
                    contour[second], contour[secondNext]
                ) {
                    return false
                }
            }
        }
        return true
    }

    private static func flattenedContour(
        _ points: [PathPoint],
        isClosed: Bool,
        pointRadiusBehaviour: Int? = nil
    ) -> [Point2D] {
        guard points.count >= 2 else { return points.map(\.position) }

        if !isClosed,
           pointRadiusBehaviour != -1,
           points.dropFirst().dropLast().contains(where: usesSerializedCornerRadius) {
            return flattenedOpenContourWithRoundedCorners(points)
        }

        if isClosed,
           pointRadiusBehaviour != -1,
           points.contains(where: usesSerializedCornerRadius) {
            return flattenedContourWithRoundedCorners(points)
        }

        let segmentCount = isClosed ? points.count : points.count - 1
        var result: [Point2D] = []
        result.reserveCapacity(points.count * 8)

        for index in 0..<segmentCount {
            let nextIndex = (index + 1) % points.count
            let start = points[index]
            let end = points[nextIndex]
            if result.isEmpty {
                result.append(start.position)
            }

            let control1 = start.outHandle
            let control2 = end.inHandle
            if let control1, let control2 {
                result.append(contentsOf: standardFlattenedCubic(
                    from: start.position,
                    control1: control1,
                    control2: control2,
                    to: end.position
                ).dropFirst())
            } else if control1 != nil || control2 != nil {
                // Sketch permits one-sided handles. Core Graphics represents
                // the missing handle as the anchor itself.
                result.append(contentsOf: standardFlattenedCubic(
                    from: start.position,
                    control1: control1 ?? start.position,
                    control2: control2 ?? end.position,
                    to: end.position
                ).dropFirst())
            } else {
                result.append(end.position)
            }
        }

        if isClosed, result.count > 1, result.first == result.last {
            result.removeLast()
        }
        return result
    }

    private static func flattenedOpenContourWithRoundedCorners(_ points: [PathPoint]) -> [Point2D] {
        let scales = resolvedCornerScales(for: points)
        let corners = points.indices.map { index -> ResolvedPathCorner in
            guard index > points.startIndex, index < points.index(before: points.endIndex) else {
                let position = points[index].position
                return .init(incoming: position, outgoing: position, arc: [])
            }
            return resolvedCorner(at: index, in: points, scale: scales[index])
        }

        var result = [points[0].position]
        for index in 0..<(points.count - 1) {
            let start = corners[index].outgoing
            let end = corners[index + 1].incoming
            let sourceStart = points[index]
            let sourceEnd = points[index + 1]
            let control1 = sourceStart.outHandle ?? start
            let control2 = sourceEnd.inHandle ?? end
            result.append(contentsOf: standardFlattenedCubic(
                from: start,
                control1: control1,
                control2: control2,
                to: end
            ).dropFirst())
            result.append(contentsOf: corners[index + 1].arc)
        }
        return result
    }

    private struct ResolvedPathCorner {
        var incoming: Point2D
        var outgoing: Point2D
        var arc: [Point2D]
    }

    private static func usesSerializedCornerRadius(_ point: PathPoint) -> Bool {
        guard (point.cornerRadius ?? 0) > 0 else { return false }
        // A Bezier anchor already has explicit source geometry for both
        // adjoining segments. Sketch's point radius applies to straight
        // corners; do not add a second, fabricated corner to a curved anchor.
        return point.inHandle == nil && point.outHandle == nil
    }

    private static func flattenedContourWithRoundedCorners(_ points: [PathPoint]) -> [Point2D] {
        // Corner-radius clamping is local to each edge. A short edge may
        // constrain its two adjacent corners, but it must not globally shrink
        // unrelated maximum-radius points elsewhere on the contour.
        let scales = resolvedCornerScales(for: points)
        let corners = points.indices.map {
            resolvedCorner(at: $0, in: points, scale: scales[$0])
        }
        var result = [corners[0].outgoing]
        result.reserveCapacity(points.count * 12)

        for index in points.indices {
            let nextIndex = (index + 1) % points.count
            let start = points[index]
            let end = points[nextIndex]
            let startPoint = corners[index].outgoing
            let endPoint = corners[nextIndex].incoming
            let control1 = start.outHandle ?? startPoint
            let control2 = end.inHandle ?? endPoint
            result.append(contentsOf: standardFlattenedCubic(
                from: startPoint,
                control1: control1,
                control2: control2,
                to: endPoint
            ).dropFirst())
            result.append(contentsOf: corners[nextIndex].arc)
        }

        if result.count > 1, result.first == result.last { result.removeLast() }
        return result
    }

    private static func resolvedCornerScales(for points: [PathPoint]) -> [Double] {
        let tangentDistances = points.indices.map { tangentDistance(at: $0, in: points, scale: 1) }
        var scales = Array(repeating: 1.0, count: points.count)
        for index in points.indices {
            let nextIndex = (index + 1) % points.count
            let edge = distance(points[index].position, points[nextIndex].position)
            let demand = tangentDistances[index] + tangentDistances[nextIndex]
            if demand > edge, demand > 0 {
                let factor = edge / demand
                scales[index] = min(scales[index], factor)
                scales[nextIndex] = min(scales[nextIndex], factor)
            }
        }
        return scales.map { min(max($0, 0), 1) }
    }

    private static func tangentDistance(at index: Int, in points: [PathPoint], scale: Double) -> Double {
        let point = points[index]
        guard usesSerializedCornerRadius(point) else { return 0 }
        let previous = points[(index + points.count - 1) % points.count].position
        let current = point.position
        let next = points[(index + 1) % points.count].position
        let incomingLength = distance(previous, current)
        let outgoingLength = distance(current, next)
        guard incomingLength > 0.0001, outgoingLength > 0.0001 else { return 0 }
        let incoming = Point2D(x: (previous.x - current.x) / incomingLength, y: (previous.y - current.y) / incomingLength)
        let outgoing = Point2D(x: (next.x - current.x) / outgoingLength, y: (next.y - current.y) / outgoingLength)
        let angle = acos(min(max(incoming.x * outgoing.x + incoming.y * outgoing.y, -1), 1))
        let tangent = tan(angle * 0.5)
        guard tangent > 0.0001 else { return 0 }
        return max(0, (point.cornerRadius ?? 0) * scale / tangent)
    }

    private static func resolvedCorner(at index: Int, in points: [PathPoint], scale: Double) -> ResolvedPathCorner {
        let current = points[index].position
        let tangent = tangentDistance(at: index, in: points, scale: scale)
        guard tangent > 0.0001 else {
            return .init(incoming: current, outgoing: current, arc: [])
        }
        let previous = points[(index + points.count - 1) % points.count].position
        let next = points[(index + 1) % points.count].position
        let previousLength = distance(previous, current)
        let nextLength = distance(current, next)
        let incomingDirection = Point2D(x: (previous.x - current.x) / previousLength, y: (previous.y - current.y) / previousLength)
        let outgoingDirection = Point2D(x: (next.x - current.x) / nextLength, y: (next.y - current.y) / nextLength)
        let angle = acos(min(max(incomingDirection.x * outgoingDirection.x + incomingDirection.y * outgoingDirection.y, -1), 1))
        let radius = tangent * tan(angle * 0.5)
        let incoming = Point2D(x: current.x + incomingDirection.x * tangent, y: current.y + incomingDirection.y * tangent)
        let outgoing = Point2D(x: current.x + outgoingDirection.x * tangent, y: current.y + outgoingDirection.y * tangent)
        let bisector = Point2D(x: incomingDirection.x + outgoingDirection.x, y: incomingDirection.y + outgoingDirection.y)
        let bisectorLength = hypot(bisector.x, bisector.y)
        guard radius > 0.0001, bisectorLength > 0.0001 else {
            return .init(incoming: incoming, outgoing: outgoing, arc: [])
        }
        let centerDistance = radius / sin(angle * 0.5)
        let center = Point2D(
            x: current.x + bisector.x / bisectorLength * centerDistance,
            y: current.y + bisector.y / bisectorLength * centerDistance
        )
        let startAngle = atan2(incoming.y - center.y, incoming.x - center.x)
        let endAngle = atan2(outgoing.y - center.y, outgoing.x - center.x)
        let turn = incomingDirection.x * outgoingDirection.y - incomingDirection.y * outgoingDirection.x
        var delta = endAngle - startAngle
        if turn < 0, delta < 0 { delta += .pi * 2 }
        if turn > 0, delta > 0 { delta -= .pi * 2 }
        let steps = max(2, Int(ceil(abs(delta) / (.pi / 12))))
        let arc = (1...steps).map { step in
            let theta = startAngle + delta * Double(step) / Double(steps)
            return Point2D(x: center.x + cos(theta) * radius, y: center.y + sin(theta) * radius)
        }
        return .init(incoming: incoming, outgoing: outgoing, arc: arc)
    }

    private static func simplifiedContour(_ contour: [Point2D], closed: Bool) -> [Point2D] {
        guard contour.count > 3 else { return contour }
        var result = contour
        let epsilon = 0.000001
        var changed = true
        while changed, result.count > 3 {
            changed = false
            let candidateIndices: Range<Int>
            if closed {
                // A closed contour has a real segment from the last sample
                // back to the first, so endpoint neighbours are cyclic.
                candidateIndices = 0..<result.count
            } else {
                // An open Bézier has no implicit last→first segment. Never
                // simplify its endpoints using a fabricated closing chord;
                // that can remove the samples which carry the incoming and
                // outgoing handle directions.
                candidateIndices = 1..<(result.count - 1)
            }
            for index in candidateIndices {
                let previous = closed
                    ? result[(index + result.count - 1) % result.count]
                    : result[index - 1]
                let current = result[index]
                let next = closed
                    ? result[(index + 1) % result.count]
                    : result[index + 1]
                if abs(crossProduct(previous, current, next)) <= epsilon {
                    result.remove(at: index)
                    changed = true
                    break
                }
            }
        }
        return result
    }

    /// Flatten a cubic Bézier with the standard adaptive De Casteljau
    /// subdivision. Sketch's curveFrom/curveTo values are cubic control-point
    /// positions; no polygon is inferred from the anchors and no fixed number
    /// of samples is imposed on every curve.
    private static func standardFlattenedCubic(
        from start: Point2D,
        control1: Point2D,
        control2: Point2D,
        to end: Point2D
    ) -> [Point2D] {
        var result: [Point2D] = []
        result.reserveCapacity(32)
        result.append(start)

        // The tolerance is in document coordinates. Keep it below a visible
        // fraction of a point: thick strokes magnify the faceting of a
        // 0.25pt approximation, especially on small open ovals. The adaptive
        // subdivision still stops early on straight or nearly-straight spans.
        // A depth cap protects malformed source data while normal curves
        // terminate by the geometric flatness test.
        let tolerance = 0.02
        let maxDepth = 14

        func distanceToLine(_ point: Point2D, _ lineStart: Point2D, _ lineEnd: Point2D) -> Double {
            let dx = lineEnd.x - lineStart.x
            let dy = lineEnd.y - lineStart.y
            let length = hypot(dx, dy)
            guard length > 0.0000001 else { return distance(point, lineStart) }
            return abs(dy * point.x - dx * point.y + lineEnd.x * lineStart.y - lineEnd.y * lineStart.x) / length
        }

        func subdivide(_ p0: Point2D, _ p1: Point2D, _ p2: Point2D, _ p3: Point2D, depth: Int) {
            let flatness = max(distanceToLine(p1, p0, p3), distanceToLine(p2, p0, p3))
            if depth >= maxDepth || flatness <= tolerance {
                if result.last != p3 { result.append(p3) }
                return
            }

            let p01 = midpoint(p0, p1)
            let p12 = midpoint(p1, p2)
            let p23 = midpoint(p2, p3)
            let p012 = midpoint(p01, p12)
            let p123 = midpoint(p12, p23)
            let split = midpoint(p012, p123)
            subdivide(p0, p01, p012, split, depth: depth + 1)
            subdivide(split, p123, p23, p3, depth: depth + 1)
        }
        subdivide(start, control1, control2, end, depth: 0)
        return result
    }

    private static func midpoint(_ lhs: Point2D, _ rhs: Point2D) -> Point2D {
        Point2D(x: (lhs.x + rhs.x) * 0.5, y: (lhs.y + rhs.y) * 0.5)
    }

    private static func distance(_ lhs: Point2D, _ rhs: Point2D) -> Double {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }

    public static func triangulate(
        contour: [Point2D]
    ) -> [GeometryTriangle] {
        guard contour.count >= 3 else { return [] }

        let signedArea = contour.enumerated().reduce(0.0) { result, item in
            let next = contour[(item.offset + 1) % contour.count]
            return result + item.element.x * next.y - next.x * item.element.y
        } * 0.5
        guard abs(signedArea) > 0.0000001 else { return [] }

        // A triangle fan only works for convex contours. Stars and freeform
        // closed paths are concave, so clip ears to keep every fill triangle
        // inside the original contour.
        let winding = signedArea > 0 ? 1.0 : -1.0
        var remaining = Array(contour.indices)
        var triangles: [GeometryTriangle] = []
        triangles.reserveCapacity(contour.count - 2)

        while remaining.count > 3 {
            var clippedEar = false
            for index in remaining.indices {
                let previousIndex = remaining[(index + remaining.count - 1) % remaining.count]
                let currentIndex = remaining[index]
                let nextIndex = remaining[(index + 1) % remaining.count]
                let previous = contour[previousIndex]
                let current = contour[currentIndex]
                let next = contour[nextIndex]

                let cross = crossProduct(previous, current, next)
                guard cross * winding > 0.0000001 else { continue }
                guard !remaining.contains(where: { candidateIndex in
                    guard candidateIndex != previousIndex,
                          candidateIndex != currentIndex,
                          candidateIndex != nextIndex else { return false }
                    return point(
                        contour[candidateIndex],
                        isInsideTriangle: (previous, current, next),
                        winding: winding
                    )
                }) else { continue }

                triangles.append(GeometryTriangle(a: previous, b: current, c: next))
                remaining.remove(at: index)
                clippedEar = true
                break
            }

            // A self-intersecting or numerically invalid contour cannot be
            // triangulated safely; avoid emitting geometry outside its bounds.
            guard clippedEar else { return [] }
        }

        let a = contour[remaining[0]]
        let b = contour[remaining[1]]
        let c = contour[remaining[2]]
        triangles.append(GeometryTriangle(a: a, b: b, c: c))
        return triangles
    }

    // Sketch stores compound paths as multiple closed contours. Their visible
    // region is defined by the serialized fill rule and contour winding, not
    // by a renderer-side nesting classification.
    public static func triangulate(
        contours: [[Point2D]],
        windingRule: Int = 0,
        booleanOperations: [Int?] = [],
        collectionOperation: Int? = nil
    ) -> [GeometryTriangle] {
        // Sketch shape collections can encode an explicit boolean operation
        // on each child path. Resolve those source operations before applying
        // the collection's winding rule. A parent operation of 0 means the
        // collection is a compound fill; it is not a request to union pixels.
        // A collection operation is consumed by the parent layer; only
        // per-contour operations resolve geometry inside this layer.
        let hasExplicitBoolean = booleanOperations.contains { operation in
            guard let operation else { return false }
            // Sketch uses -1 for the default Add state. Zero is an explicit
            // Union operation and must not be mistaken for plain contours.
            return (0...3).contains(operation)
        }
        if hasExplicitBoolean {
            guard let resolved = resolveBooleanContours(
                contours,
                operations: booleanOperations,
                collectionOperation: collectionOperation
            ) else {
                return []
            }
            return scanlineTriangulate(contours: resolved, windingRule: windingRule)
        } else {
            // Sketch compound paths may contain self-touching contours (the
            // E in the FHEORY wordmark is one example). Ear clipping assumes
            // a simple polygon and drops such source contours. Scanline
            // tessellation evaluates the serialized contour crossings and
            // applies the source fill rule directly, including coincident
            // edges with opposite winding.
            return scanlineTriangulate(contours: contours, windingRule: windingRule)
        }
    }

    private static func scanlineTriangulate(
        contours: [[Point2D]],
        windingRule: Int
    ) -> [GeometryTriangle] {
        struct Crossing {
            var x: Double
            var direction: Int
            var start: Point2D
            var end: Point2D
            var order: Int
        }

        let normalized = contours
            .map(removeDuplicatePoints)
            .filter { $0.count >= 3 }
        guard !normalized.isEmpty else { return [] }

        // Scanline topology must not depend on the document's translation.
        // The imported paths are document-coordinate data, so two identical
        // contours in different cards can differ by a few ULPs after the
        // frame origin is added.  Those ULPs used to create separate scan
        // bands (and different active-edge membership), which is exactly the
        // position-dependent Boolean defect seen in the duplicated toggles.
        let scanlineOrigin = normalized
            .flatMap { $0 }
            .reduce(Point2D(x: .greatestFiniteMagnitude, y: .greatestFiniteMagnitude)) {
                Point2D(x: min($0.x, $1.x), y: min($0.y, $1.y))
            }
        let localContours = normalized.map { contour in
            contour.map { point in
                Point2D(x: point.x - scanlineOrigin.x, y: point.y - scanlineOrigin.y)
            }
        }
        let scanlinePrecision = 1e-9
        func scanlineKey(_ value: Double) -> Double {
            (value / scanlinePrecision).rounded() * scanlinePrecision
        }
        let yValues = Array(Set(localContours.flatMap { $0.map { scanlineKey($0.y) } })).sorted()
        guard yValues.count > 1 else { return [] }
        var triangles: [GeometryTriangle] = []

        // A compound Sketch fill can contain thousands of independent
        // contours. Re-scanning every edge for every vertex-height band is
        // quadratic for that common exported form. Keep a sweep-line active
        // edge table instead: each serialized edge enters and exits exactly
        // once, while every band still evaluates the identical crossings and
        // winding rule below.
        var edges: [Crossing] = []
        var startingEdges: [Double: [Int]] = [:]
        var endingEdges: [Double: [Int]] = [:]
        for contour in localContours {
            for index in contour.indices {
                let start = contour[index]
                let end = contour[(index + 1) % contour.count]
                guard abs(end.y - start.y) > 0.0000001 else { continue }
                let edgeIndex = edges.count
                edges.append(Crossing(
                    x: start.x,
                    direction: end.y > start.y ? 1 : -1,
                    start: start,
                    end: end,
                    order: edgeIndex
                ))
                startingEdges[scanlineKey(min(start.y, end.y)), default: []].append(edgeIndex)
                endingEdges[scanlineKey(max(start.y, end.y)), default: []].append(edgeIndex)
            }
        }
        guard !edges.isEmpty else { return [] }
        var activeEdgeIndices = Set<Int>()

        func x(at y: Double, on crossing: Crossing) -> Double {
            let dy = crossing.end.y - crossing.start.y
            guard abs(dy) > 0.0000001 else { return crossing.x }
            // The requested scanline can differ from an edge endpoint by a
            // few ulps when many nearly-horizontal cubic samples share a
            // y-value. Do not extrapolate beyond the serialized edge: that
            // turns a sub-pixel rounding error into a canvas-wide triangle.
            let t = min(max((y - crossing.start.y) / dy, 0), 1)
            return crossing.start.x + t * (crossing.end.x - crossing.start.x)
        }

        for band in 0..<(yValues.count - 1) {
            let lower = yValues[band]
            let upper = yValues[band + 1]
            guard upper - lower > 0.0000001 else { continue }
            let middle = (lower + upper) * 0.5
            var crossings: [Crossing] = []
            // Edges ending at `lower` do not span this band; edges starting
            // at `lower` do. This is the same half-open interval convention
            // as the previous midpoint crossing check.
            if let ending = endingEdges[lower] {
                for edgeIndex in ending {
                    activeEdgeIndices.remove(edgeIndex)
                }
            }
            if let starting = startingEdges[lower] {
                for edgeIndex in starting {
                    activeEdgeIndices.insert(edgeIndex)
                }
            }
            crossings.reserveCapacity(activeEdgeIndices.count)
            for edgeIndex in activeEdgeIndices {
                let edge = edges[edgeIndex]
                let minY = min(edge.start.y, edge.end.y)
                let maxY = max(edge.start.y, edge.end.y)
                guard middle > minY + 0.0000001, middle < maxY - 0.0000001 else { continue }
                crossings.append(Crossing(
                    x: edge.start.x + (middle - edge.start.y)
                        * (edge.end.x - edge.start.x) / (edge.end.y - edge.start.y),
                    direction: edge.direction,
                    start: edge.start,
                    end: edge.end,
                    order: edgeIndex
                ))
            }
            crossings.sort { lhs, rhs in
                if lhs.x != rhs.x { return lhs.x < rhs.x }
                if lhs.direction != rhs.direction { return lhs.direction < rhs.direction }
                return lhs.order < rhs.order
            }
            guard crossings.count >= 2 else { continue }

            var intervals: [(Crossing, Crossing)] = []
            if windingRule == 1 {
                var index = 0
                while index + 1 < crossings.count {
                    intervals.append((crossings[index], crossings[index + 1]))
                    index += 2
                }
            } else {
                var winding = 0
                var start: Crossing?
                for crossing in crossings {
                    let previous = winding
                    winding += crossing.direction
                    if previous == 0, winding != 0 {
                        start = crossing
                    } else if previous != 0, winding == 0, let left = start {
                        intervals.append((left, crossing))
                        start = nil
                    }
                }
            }

            for (left, right) in intervals {
                let leftLower = x(at: lower, on: left)
                let rightLower = x(at: lower, on: right)
                let leftUpper = x(at: upper, on: left)
                let rightUpper = x(at: upper, on: right)
                // A pointed scan band can have only one non-zero edge. Keep
                // that boundary as a single triangle instead of dropping it.
                if abs(rightLower - leftLower) > 0.0000001 {
                    let a = Point2D(x: leftLower, y: lower)
                    let b = Point2D(x: rightLower, y: lower)
                    let c = Point2D(x: rightUpper, y: upper)
                    triangles.append(GeometryTriangle(a: a, b: b, c: c))
                }
                if abs(rightUpper - leftUpper) > 0.0000001 {
                    let a = Point2D(x: leftLower, y: lower)
                    let c = Point2D(x: rightUpper, y: upper)
                    let d = Point2D(x: leftUpper, y: upper)
                    triangles.append(GeometryTriangle(a: a, b: c, c: d))
                }
            }
        }
        return triangles.map { triangle in
            GeometryTriangle(
                a: Point2D(x: triangle.a.x + scanlineOrigin.x, y: triangle.a.y + scanlineOrigin.y),
                b: Point2D(x: triangle.b.x + scanlineOrigin.x, y: triangle.b.y + scanlineOrigin.y),
                c: Point2D(x: triangle.c.x + scanlineOrigin.x, y: triangle.c.y + scanlineOrigin.y)
            )
        }
    }


    private static func resolveBooleanContours(
        _ contours: [[Point2D]],
        operations: [Int?],
        collectionOperation: Int?
    ) -> [[Point2D]]? {
        guard let first = contours.first, first.count >= 3 else { return nil }

        var current = PathData(
            contours: [PathContour(points: first.map { PathPoint(position: $0) })],
            isClosed: true
        )

        for index in contours.indices.dropFirst() {
            guard contours[index].count >= 3 else { continue }
            guard let rawOperation = operations.indices.contains(index) ? operations[index] : nil,
                  let operation = SketchBooleanOperation(rawValue: rawOperation),
                  operation != .add else {
                continue
            }
            let other = PathData(
                contours: [PathContour(points: contours[index].map { PathPoint(position: $0) })],
                isClosed: true
            )
            guard let result = current.applying(operation, with: other) else { return nil }
            current = result
        }

        // A parent operation of 0 is Sketch's `None` collection mode. It
        // must not be applied again to the last child: child operations are
        // the ordered operations that build the result.
        return current.contours.map { $0.points.map(\.position) }
    }

    private static func removeDuplicatePoints(_ contour: [Point2D]) -> [Point2D] {
        var result: [Point2D] = []
        result.reserveCapacity(contour.count)
        for point in contour where result.last != point {
            result.append(point)
        }
        if result.count > 1, result.first == result.last {
            result.removeLast()
        }
        return result
    }

    private static func crossProduct(_ a: Point2D, _ b: Point2D, _ c: Point2D) -> Double {
        (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
    }

    private static func point(
        _ point: Point2D,
        isInsideTriangle triangle: (Point2D, Point2D, Point2D),
        winding: Double
    ) -> Bool {
        let (a, b, c) = triangle
        let ab = crossProduct(a, b, point) * winding
        let bc = crossProduct(b, c, point) * winding
        let ca = crossProduct(c, a, point) * winding
        // Points on an ear edge are valid contour samples, especially after
        // flattening a Bezier segment. Only a strictly interior point makes
        // the ear invalid; treating boundary points as interior rejects every
        // ear along a sampled straight or nearly-straight segment.
        let epsilon = 0.0000001
        return ab > epsilon && bc > epsilon && ca > epsilon
    }

    private static func cornerRadii(for rectangle: RectangleData, in rect: Rect2D) -> RectangleData.CornerRadii {
        // Sketch's PointsRadiusBehaviour.Disabled explicitly turns off the
        // point-corner algorithm, even when stale numeric radii remain in
        // the serialized points.
        if rectangle.pointRadiusBehaviour == -1 {
            return .init()
        }
        let raw: RectangleData.CornerRadii
        if rectangle.usesMaxCornerRadius {
            // Max is a dynamic Sketch mode. Use a value larger than every
            // edge and let the edge-local proportional fit below resolve it
            // for the current rectangle size.
            raw = .init(all: max(rect.size.width, rect.size.height) * 2)
        } else {
            switch rectangle.cornerMode {
            case .uniform:
                raw = .init(all: rectangle.cornerRadius)
            case .individual:
                raw = rectangle.cornerRadii
            }
        }

        // Do not clamp each radius to half the shorter dimension. Sketch
        // first keeps the source values, then proportionally scales adjacent
        // corners when their tangent distances cannot fit on an edge.
        var tl = max(raw.topLeft, 0)
        var tr = max(raw.topRight, 0)
        var br = max(raw.bottomRight, 0)
        var bl = max(raw.bottomLeft, 0)

        let topScale = scaleLimit(rect.size.width, tl + tr)
        let bottomScale = scaleLimit(rect.size.width, bl + br)
        let leftScale = scaleLimit(rect.size.height, tl + bl)
        let rightScale = scaleLimit(rect.size.height, tr + br)
        let scale = min(topScale, bottomScale, leftScale, rightScale)
        if scale < 1 {
            tl *= scale
            tr *= scale
            br *= scale
            bl *= scale
        }

        return .init(topLeft: tl, topRight: tr, bottomRight: br, bottomLeft: bl)
    }

    private static func roundedRectangleContour(
        in rect: Rect2D,
        radii: RectangleData.CornerRadii,
        segmentsPerCorner: Int
    ) -> [Point2D] {
        var points: [Point2D] = []
        points.reserveCapacity(max(segmentsPerCorner, 3) * 4 + 4)

        appendArc(
            to: &points,
            center: Point2D(x: rect.maxX - radii.topRight, y: rect.minY + radii.topRight),
            radius: radii.topRight,
            startAngle: -Double.pi * 0.5,
            endAngle: 0,
            segments: segmentsPerCorner
        )
        appendArc(
            to: &points,
            center: Point2D(x: rect.maxX - radii.bottomRight, y: rect.maxY - radii.bottomRight),
            radius: radii.bottomRight,
            startAngle: 0,
            endAngle: Double.pi * 0.5,
            segments: segmentsPerCorner
        )
        appendArc(
            to: &points,
            center: Point2D(x: rect.minX + radii.bottomLeft, y: rect.maxY - radii.bottomLeft),
            radius: radii.bottomLeft,
            startAngle: Double.pi * 0.5,
            endAngle: Double.pi,
            segments: segmentsPerCorner
        )
        appendArc(
            to: &points,
            center: Point2D(x: rect.minX + radii.topLeft, y: rect.minY + radii.topLeft),
            radius: radii.topLeft,
            startAngle: Double.pi,
            endAngle: Double.pi * 1.5,
            segments: segmentsPerCorner
        )

        return removeConsecutiveDuplicates(points)
    }

    /// Sketch's continuous corners are closer to a superellipse than circular
    /// arcs. Keeping this in the shared geometry builder makes the same corner
    /// metadata behave consistently for shapes, groups and symbol containers.
    private static func continuousRectangleContour(
        in rect: Rect2D,
        radii: RectangleData.CornerRadii,
        smoothing: Double,
        segmentsPerCorner: Int
    ) -> [Point2D] {
        var points: [Point2D] = []
        points.reserveCapacity(max(segmentsPerCorner, 4) * 4 + 4)
        // A circle has exponent 2. Increasing toward 4 produces the
        // continuous/squircle profile used by Sketch's corner style.
        let exponent = 2 + min(max(smoothing, 0), 1) * 2
        appendSuperellipseCorner(
            to: &points,
            center: Point2D(x: rect.maxX - radii.topRight, y: rect.minY + radii.topRight),
            radius: radii.topRight,
            startAngle: -Double.pi * 0.5,
            endAngle: 0,
            exponent: exponent,
            segments: segmentsPerCorner
        )
        appendSuperellipseCorner(
            to: &points,
            center: Point2D(x: rect.maxX - radii.bottomRight, y: rect.maxY - radii.bottomRight),
            radius: radii.bottomRight,
            startAngle: 0,
            endAngle: Double.pi * 0.5,
            exponent: exponent,
            segments: segmentsPerCorner
        )
        appendSuperellipseCorner(
            to: &points,
            center: Point2D(x: rect.minX + radii.bottomLeft, y: rect.maxY - radii.bottomLeft),
            radius: radii.bottomLeft,
            startAngle: Double.pi * 0.5,
            endAngle: Double.pi,
            exponent: exponent,
            segments: segmentsPerCorner
        )
        appendSuperellipseCorner(
            to: &points,
            center: Point2D(x: rect.minX + radii.topLeft, y: rect.minY + radii.topLeft),
            radius: radii.topLeft,
            startAngle: Double.pi,
            endAngle: Double.pi * 1.5,
            exponent: exponent,
            segments: segmentsPerCorner
        )
        return removeConsecutiveDuplicates(points)
    }

    private static func angledRectangleContour(in rect: Rect2D, radii: RectangleData.CornerRadii) -> [Point2D] {
        removeConsecutiveDuplicates([
            Point2D(x: rect.minX + radii.topLeft, y: rect.minY),
            Point2D(x: rect.maxX - radii.topRight, y: rect.minY),
            Point2D(x: rect.maxX, y: rect.minY + radii.topRight),
            Point2D(x: rect.maxX, y: rect.maxY - radii.bottomRight),
            Point2D(x: rect.maxX - radii.bottomRight, y: rect.maxY),
            Point2D(x: rect.minX + radii.bottomLeft, y: rect.maxY),
            Point2D(x: rect.minX, y: rect.maxY - radii.bottomLeft),
            Point2D(x: rect.minX, y: rect.minY + radii.topLeft)
        ])
    }

    private static func appendArc(
        to points: inout [Point2D],
        center: Point2D,
        radius: Double,
        startAngle: Double,
        endAngle: Double,
        segments: Int
    ) {
        guard radius > 0 else {
            points.append(center)
            return
        }
        let count = max(segments, 3)
        for index in 0...count {
            let t = Double(index) / Double(count)
            let angle = startAngle + (endAngle - startAngle) * t
            points.append(Point2D(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            ))
        }
    }

    private static func appendSuperellipseCorner(
        to points: inout [Point2D],
        center: Point2D,
        radius: Double,
        startAngle: Double,
        endAngle: Double,
        exponent: Double,
        segments: Int
    ) {
        guard radius > 0 else {
            points.append(center)
            return
        }
        let count = max(segments, 4)
        let reciprocalExponent = 2 / exponent
        for index in 0...count {
            let progress = Double(index) / Double(count)
            let angle = startAngle + (endAngle - startAngle) * progress
            let cosine = cos(angle)
            let sine = sin(angle)
            points.append(Point2D(
                x: center.x + radius * (cosine < 0 ? -1 : 1) * pow(abs(cosine), reciprocalExponent),
                y: center.y + radius * (sine < 0 ? -1 : 1) * pow(abs(sine), reciprocalExponent)
            ))
        }
    }

    private static func removeConsecutiveDuplicates(_ points: [Point2D]) -> [Point2D] {
        var result: [Point2D] = []
        result.reserveCapacity(points.count)
        for point in points {
            guard result.last != point else { continue }
            result.append(point)
        }
        if result.first == result.last {
            result.removeLast()
        }
        return result
    }

    private static func clamp(_ value: Double, lower: Double, upper: Double) -> Double {
        min(max(value, lower), upper)
    }

    private static func scaleLimit(_ limit: Double, _ value: Double) -> Double {
        value > limit && value > 0 ? limit / value : 1
    }
}

public extension PathData {
    func cgPath() -> CGPath {
        let path = CGMutablePath()
        for contour in contours {
            guard let first = contour.points.first else { continue }
            path.move(to: first.position.cgPoint)
            let segmentCount = isClosed ? contour.points.count : max(contour.points.count - 1, 0)
            for index in 0..<segmentCount {
                let nextIndex = (index + 1) % contour.points.count
                let start = contour.points[index]
                let end = contour.points[nextIndex]
                if start.outHandle != nil || end.inHandle != nil {
                    let control1 = start.outHandle ?? start.position
                    let control2 = end.inHandle ?? end.position
                    path.addCurve(
                        to: end.position.cgPoint,
                        control1: control1.cgPoint,
                        control2: control2.cgPoint
                    )
                } else {
                    path.addLine(to: end.position.cgPoint)
                }
            }
            if isClosed {
                path.closeSubpath()
            }
        }
        return path
    }

    static func from(cgPath path: CGPath, closed: Bool = true) -> PathData {
        var contours: [PathContour] = []
        var current: [PathPoint] = []

        path.applyWithBlock { elementPointer in
            let element = elementPointer.pointee
            switch element.type {
            case .moveToPoint:
                if !current.isEmpty {
                    contours.append(PathContour(points: current))
                    current = []
                }
                current.append(PathPoint(position: element.points[0].point2D))
            case .addLineToPoint:
                current.append(PathPoint(position: element.points[0].point2D))
            case .closeSubpath:
                if !current.isEmpty {
                    contours.append(PathContour(points: current))
                    current = []
                }
            case .addQuadCurveToPoint:
                if let last = current.indices.last {
                    let control = element.points[0].point2D
                    current[last].outHandle = control
                    current.append(PathPoint(
                        position: element.points[1].point2D,
                        inHandle: control
                    ))
                }
            case .addCurveToPoint:
                if let last = current.indices.last {
                    current[last].outHandle = element.points[0].point2D
                    current.append(PathPoint(
                        position: element.points[2].point2D,
                        inHandle: element.points[1].point2D
                    ))
                }
            @unknown default:
                break
            }
        }

        if !current.isEmpty {
            contours.append(PathContour(points: current))
        }
        return PathData(contours: contours, isClosed: closed)
    }

    func applying(_ operation: SketchBooleanOperation, with other: PathData) -> PathData? {
        let lhs = cgPath()
        let rhs = other.cgPath()
        let result: CGPath?
        switch operation {
        case .add:
            return nil
        case .union:
            result = lhs.__union(other: rhs, eoFill: true)
        case .intersect:
            result = lhs.__intersection(other: rhs, eoFill: true)
        case .subtract:
            result = lhs.__subtracting(other: rhs, eoFill: true)
        case .exclude:
            result = lhs.__symmetricDifference(other: rhs, eoFill: true)
        }
        guard let result else { return nil }
        // Core Graphics returns a new contour collection for a Boolean
        // operation, so none of the source metadata is carried over by
        // `from(cgPath:)`.  The fill rule is still owned by the containing
        // Sketch ShapeGroup, however.  Dropping it here makes an even-odd
        // group fall back to non-zero triangulation after the merge; that is
        // observable for the Login arrow because its Union operands touch
        // at their end caps.
        var resolved = PathData.from(cgPath: result, closed: true)
        resolved.windingRule = self.windingRule ?? other.windingRule
        return resolved
    }
}

public extension Point2D {
    var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

private extension CGPoint {
    var point2D: Point2D {
        Point2D(x: Double(x), y: Double(y))
    }
}

private extension PathData {
    /// Returns an immutable Boolean operand in the same coordinate space as
    /// the parent ShapeGroup. Path points are already stored in document
    /// coordinates by the importer; only the layer's serialized transform is
    /// missing from the operand contour at this stage.
    func transformedForBooleanOperand(of node: RenderNode) -> PathData {
        let transform = Transform2D(
            rotation: -node.transform.rotation,
            scale: node.transform.scale
        )
        return transformed(by: transform, around: node.bounds.center)
    }
}
