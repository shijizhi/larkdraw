import Foundation

public struct CanvasViewport: Hashable, Codable, Sendable {
    public static let minimumZoomScale = 0.01
    public static let maximumZoomScale = 256.0
    public var origin: Point2D
    public var zoomScale: Double
    public var viewportSize: Size2D

    public init(
        origin: Point2D = .init(),
        zoomScale: Double = 1,
        viewportSize: Size2D = .init()
    ) {
        self.origin = origin
        self.zoomScale = zoomScale
        self.viewportSize = viewportSize
    }

    public var centeredOrigin: Point2D {
        Point2D(
            x: origin.x + viewportSize.width * 0.5 / zoomScale,
            y: origin.y + viewportSize.height * 0.5 / zoomScale
        )
    }

    public func documentPoint(from viewPoint: Point2D) -> Point2D {
        Point2D(
            x: origin.x + viewPoint.x / zoomScale,
            y: origin.y + viewPoint.y / zoomScale
        )
    }

    public func viewPoint(from documentPoint: Point2D) -> Point2D {
        Point2D(
            x: (documentPoint.x - origin.x) * zoomScale,
            y: (documentPoint.y - origin.y) * zoomScale
        )
    }

    public func documentRect(from viewRect: Rect2D) -> Rect2D {
        Rect2D(
            origin: documentPoint(from: viewRect.origin),
            size: Size2D(
                width: viewRect.size.width / zoomScale,
                height: viewRect.size.height / zoomScale
            )
        )
    }

    public func viewRect(from documentRect: Rect2D) -> Rect2D {
        Rect2D(
            origin: viewPoint(from: documentRect.origin),
            size: Size2D(
                width: documentRect.size.width * zoomScale,
                height: documentRect.size.height * zoomScale
            )
        )
    }

    public var visibleDocumentRect: Rect2D {
        visibleDocumentRect(forViewportSize: viewportSize)
    }

    public func visibleDocumentRect(forViewportSize size: Size2D) -> Rect2D {
        documentRect(
            from: Rect2D(
                origin: .init(),
                size: size
            )
        ).normalized
    }

    public func zoomed(to newZoomScale: Double, anchoredAt anchorPoint: Point2D) -> CanvasViewport {
        let clampedZoomScale = min(max(newZoomScale, Self.minimumZoomScale), Self.maximumZoomScale)
        let documentAnchor = documentPoint(from: anchorPoint)
        let nextOrigin = Point2D(
            x: documentAnchor.x - anchorPoint.x / clampedZoomScale,
            y: documentAnchor.y - anchorPoint.y / clampedZoomScale
        )
        return CanvasViewport(origin: nextOrigin, zoomScale: clampedZoomScale, viewportSize: viewportSize)
    }

    public func panned(by deltaInViewSpace: Point2D) -> CanvasViewport {
        CanvasViewport(
            origin: Point2D(
                x: origin.x - deltaInViewSpace.x / zoomScale,
                y: origin.y - deltaInViewSpace.y / zoomScale
            ),
            zoomScale: zoomScale,
            viewportSize: viewportSize
        )
    }
}

public extension Rect2D {
    var center: Point2D {
        Point2D(
            x: origin.x + size.width * 0.5,
            y: origin.y + size.height * 0.5
        )
    }
}

public extension Point2D {
    static func + (lhs: Point2D, rhs: Point2D) -> Point2D {
        Point2D(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
    }

    static func - (lhs: Point2D, rhs: Point2D) -> Point2D {
        Point2D(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }

    func applying(_ transform: Transform2D, around center: Point2D) -> Point2D {
        // Sketch applies a layer's rotation in its local path space, then
        // applies the horizontal/vertical mirror to that rotated result.
        // Keeping this order explicit is important for a flipped path with
        // a non-zero angle; reversing it changes the curve's handedness.
        let radians = transform.rotation * Double.pi / 180
        let rotated = transform.rotation == 0
            ? Point2D(x: x, y: y)
            : Point2D(
                x: center.x + (x - center.x) * cos(radians) - (y - center.y) * sin(radians),
                y: center.y + (x - center.x) * sin(radians) + (y - center.y) * cos(radians)
            )
        return Point2D(
            x: center.x + (rotated.x - center.x) * transform.scale.width,
            y: center.y + (rotated.y - center.y) * transform.scale.height
        )
    }
}

public extension PathData {
    func transformed(by transform: Transform2D, around center: Point2D) -> PathData {
        let contours = self.contours.map { contour in
            PathContour(
                points: contour.points.map { point in
                    PathPoint(
                        id: point.id,
                        position: point.position.applying(transform, around: center),
                        inHandle: point.inHandle?.applying(transform, around: center),
                        outHandle: point.outHandle?.applying(transform, around: center),
                        cornerRadius: point.cornerRadius,
                        cornerStyle: point.cornerStyle,
                        curveMode: point.curveMode,
                        pointRadiusBehaviour: point.pointRadiusBehaviour
                    )
                }
            )
        }
        return PathData(
            contours: contours,
            isClosed: isClosed,
            intent: intent,
            polygonSides: polygonSides,
            windingRule: windingRule,
            booleanOperation: booleanOperation,
            contourBooleanOperations: contourBooleanOperations,
            contourGroupIDs: contourGroupIDs,
            contourWindingRules: contourWindingRules,
            pointRadiusBehaviour: pointRadiusBehaviour,
            isEdited: isEdited,
            corners: corners
        )
    }
}
