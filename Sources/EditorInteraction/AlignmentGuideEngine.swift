import EditorCore
import Foundation

public struct AlignmentGuide: Hashable, Sendable {
    public enum Orientation: Hashable, Sendable {
        case horizontal
        case vertical
    }

    public enum MatchPoint: Hashable, Sendable {
        case leading
        case center
        case trailing
    }

    public enum Kind: Hashable, Sendable {
        case snap
        case measurement
    }

    public var kind: Kind
    public var orientation: Orientation
    public var start: Point2D
    public var end: Point2D
    public var label: String?
    public var labelPosition: Point2D
    public var matchPoint: MatchPoint?

    public init(
        kind: Kind = .snap,
        orientation: Orientation,
        start: Point2D,
        end: Point2D,
        label: String? = nil,
        labelPosition: Point2D,
        matchPoint: MatchPoint? = nil
    ) {
        self.kind = kind
        self.orientation = orientation
        self.start = start
        self.end = end
        self.label = label
        self.labelPosition = labelPosition
        self.matchPoint = matchPoint
    }
}

public struct StackDropGuide: Hashable, Sendable {
    public var start: Point2D
    public var end: Point2D

    public init(start: Point2D, end: Point2D) {
        self.start = start
        self.end = end
    }
}

public enum LayoutResizeHandle: Hashable, Sendable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left
}

public struct AlignmentGuideResolution: Hashable, Sendable {
    public var delta: Point2D
    public var bounds: Rect2D
    public var guides: [AlignmentGuide]

    public init(delta: Point2D, bounds: Rect2D, guides: [AlignmentGuide]) {
        self.delta = delta
        self.bounds = bounds
        self.guides = guides
    }
}

enum AlignmentGuideEngine {
    static let defaultSnapThreshold: Double = 6

    private enum Axis {
        case x
        case y
    }

    private enum Edge {
        case leading
        case center
        case trailing
    }

    static func resolveMove(
        selectionBounds: Rect2D,
        delta: Point2D,
        referenceBounds: [Rect2D],
        snapThreshold: Double = defaultSnapThreshold
    ) -> AlignmentGuideResolution {
        guard !referenceBounds.isEmpty else {
            return AlignmentGuideResolution(delta: delta, bounds: selectionBounds.offset(by: delta), guides: [])
        }

        let proposed = selectionBounds.offset(by: delta)
        let xResult = bestAxisResult(
            moving: proposed,
            references: referenceBounds,
            axis: .x,
            activeEdge: nil,
            snapThreshold: snapThreshold
        )
        let yResult = bestAxisResult(
            moving: proposed,
            references: referenceBounds,
            axis: .y,
            activeEdge: nil,
            snapThreshold: snapThreshold
        )

        let snappedDelta = Point2D(
            x: delta.x + xResult.offset,
            y: delta.y + yResult.offset
        )
        let snappedBounds = selectionBounds.offset(by: snappedDelta)
        return AlignmentGuideResolution(
            delta: snappedDelta,
            bounds: snappedBounds,
            guides: xResult.guides + yResult.guides
        )
    }

    static func resolveResize(
        startBounds: Rect2D,
        proposedBounds: Rect2D,
        handle: LayoutResizeHandle,
        referenceBounds: [Rect2D],
        snapThreshold: Double = defaultSnapThreshold
    ) -> AlignmentGuideResolution {
        guard !referenceBounds.isEmpty else {
            return AlignmentGuideResolution(delta: .init(), bounds: proposedBounds, guides: [])
        }

        let xEdge: Edge? = switch handle {
        case .left, .topLeft, .bottomLeft:
            .leading
        case .right, .topRight, .bottomRight:
            .trailing
        case .top, .bottom:
            nil
        }
        let yEdge: Edge? = switch handle {
        case .top, .topLeft, .topRight:
            .leading
        case .bottom, .bottomLeft, .bottomRight:
            .trailing
        case .left, .right:
            nil
        }

        let xResult = bestAxisResult(
            moving: proposedBounds,
            references: referenceBounds,
            axis: .x,
            activeEdge: xEdge,
            snapThreshold: snapThreshold
        )
        let yResult = bestAxisResult(
            moving: proposedBounds,
            references: referenceBounds,
            axis: .y,
            activeEdge: yEdge,
            snapThreshold: snapThreshold
        )

        let bounds = applyResize(
            startBounds: startBounds,
            proposedBounds: proposedBounds,
            xOffset: xResult.offset,
            yOffset: yResult.offset,
            xEdge: xEdge,
            yEdge: yEdge
        )

        return AlignmentGuideResolution(
            delta: Point2D(x: bounds.origin.x - proposedBounds.origin.x, y: bounds.origin.y - proposedBounds.origin.y),
            bounds: bounds,
            guides: xResult.guides + yResult.guides
        )
    }

    static func resizeMeasurementGuides(bounds: Rect2D, handle: LayoutResizeHandle) -> [AlignmentGuide] {
        let rect = bounds.normalized
        let widthLabel = "W \(formatDimension(rect.size.width))"
        let heightLabel = "H \(formatDimension(rect.size.height))"

        let widthGuide = AlignmentGuide(
            kind: .measurement,
            orientation: .horizontal,
            start: .init(x: rect.minX, y: rect.minY - 16),
            end: .init(x: rect.maxX, y: rect.minY - 16),
            label: widthLabel,
            labelPosition: .init(x: rect.center.x, y: rect.minY - 16)
        )

        let heightGuide = AlignmentGuide(
            kind: .measurement,
            orientation: .vertical,
            start: .init(x: rect.maxX + 16, y: rect.minY),
            end: .init(x: rect.maxX + 16, y: rect.maxY),
            label: heightLabel,
            labelPosition: .init(x: rect.maxX + 16, y: rect.center.y)
        )

        switch handle {
        case .left, .right:
            return [widthGuide]
        case .top, .bottom:
            return [heightGuide]
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            return [widthGuide, heightGuide]
        }
    }

    private struct AxisResult {
        var offset: Double
        var guides: [AlignmentGuide]
    }

    private static func bestAxisResult(
        moving: Rect2D,
        references: [Rect2D],
        axis: Axis,
        activeEdge: Edge?,
        snapThreshold: Double
    ) -> AxisResult {
        var best: (absDistance: Double, offset: Double, guide: AlignmentGuide)?
        let movingValues = edgeValues(for: moving, axis: axis, activeEdge: activeEdge)

        for reference in references {
            let referenceRect = reference.normalized
            let referenceValues = edgeValues(for: referenceRect, axis: axis, activeEdge: nil)
            for movingValue in movingValues {
                for referenceValue in referenceValues {
                    let offset = referenceValue.value - movingValue.value
                    let distance = abs(offset)
                    guard distance <= snapThreshold else { continue }
                    let guide = makeGuide(
                        moving: moving,
                        reference: referenceRect,
                        axis: axis,
                        referenceValue: referenceValue.value,
                        movingValue: movingValue.value,
                        movingEdge: movingValue.edge,
                        distance: distance
                    )
                    if best == nil || distance < best!.absDistance {
                        best = (distance, offset, guide)
                    }
                }
            }
        }

        guard let best else {
            return AxisResult(offset: 0, guides: [])
        }
        return AxisResult(offset: best.offset, guides: [best.guide])
    }

    private static func edgeValues(
        for rect: Rect2D,
        axis: Axis,
        activeEdge: Edge?
    ) -> [(edge: Edge, value: Double)] {
        switch (axis, activeEdge) {
        case (.x, .leading), (.x, .center), (.x, nil):
            return [
                (.leading, rect.minX),
                (.center, rect.center.x),
                (.trailing, rect.maxX)
            ]
        case (.x, .trailing):
            return [(.trailing, rect.maxX)]
        case (.y, .leading), (.y, .center), (.y, nil):
            return [
                (.leading, rect.minY),
                (.center, rect.center.y),
                (.trailing, rect.maxY)
            ]
        case (.y, .trailing):
            return [(.trailing, rect.maxY)]
        }
    }

    private static func makeGuide(
        moving: Rect2D,
        reference: Rect2D,
        axis: Axis,
        referenceValue: Double,
        movingValue: Double,
        movingEdge: Edge,
        distance: Double
    ) -> AlignmentGuide {
        let matchPoint: AlignmentGuide.MatchPoint = switch movingEdge {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
        switch axis {
        case .x:
            let startY = min(moving.minY, reference.minY)
            let endY = max(moving.maxY, reference.maxY)
            return AlignmentGuide(
                kind: .snap,
                orientation: .vertical,
                start: .init(x: referenceValue, y: startY),
                end: .init(x: referenceValue, y: endY),
                label: nil,
                labelPosition: .init(x: referenceValue - 26, y: (startY + endY) * 0.5),
                matchPoint: matchPoint
            )
        case .y:
            let startX = min(moving.minX, reference.minX)
            let endX = max(moving.maxX, reference.maxX)
            return AlignmentGuide(
                kind: .snap,
                orientation: .horizontal,
                start: .init(x: startX, y: referenceValue),
                end: .init(x: endX, y: referenceValue),
                label: nil,
                labelPosition: .init(x: (startX + endX) * 0.5, y: referenceValue - 18),
                matchPoint: matchPoint
            )
        }
    }

    private static func applyResize(
        startBounds: Rect2D,
        proposedBounds: Rect2D,
        xOffset: Double,
        yOffset: Double,
        xEdge: Edge?,
        yEdge: Edge?
    ) -> Rect2D {
        var bounds = proposedBounds
        let start = startBounds.normalized

        switch xEdge {
        case .leading:
            let trailing = start.maxX
            let snappedLeading = proposedBounds.minX + xOffset
            bounds.origin.x = snappedLeading
            bounds.size.width = max(trailing - snappedLeading, 1)
        case .trailing:
            let leading = start.minX
            let snappedTrailing = proposedBounds.maxX + xOffset
            bounds.origin.x = leading
            bounds.size.width = max(snappedTrailing - leading, 1)
        case .center:
            bounds.origin.x += xOffset
        case .none:
            break
        }

        switch yEdge {
        case .leading:
            let trailing = start.maxY
            let snappedLeading = proposedBounds.minY + yOffset
            bounds.origin.y = snappedLeading
            bounds.size.height = max(trailing - snappedLeading, 1)
        case .trailing:
            let leading = start.minY
            let snappedTrailing = proposedBounds.maxY + yOffset
            bounds.origin.y = leading
            bounds.size.height = max(snappedTrailing - leading, 1)
        case .center:
            bounds.origin.y += yOffset
        case .none:
            break
        }

        return bounds
    }

    private static func formatDimension(_ value: Double) -> String {
        let rounded = value.rounded()
        if abs(value - rounded) < 0.05 {
            return String(Int(rounded))
        }
        return String(format: "%.1f", value)
    }
}

private extension Rect2D {
    func offset(by delta: Point2D) -> Rect2D {
        Rect2D(
            origin: Point2D(x: origin.x + delta.x, y: origin.y + delta.y),
            size: size
        )
    }

    var center: Point2D {
        Point2D(x: (minX + maxX) * 0.5, y: (minY + maxY) * 0.5)
    }
}
