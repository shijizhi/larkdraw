import Foundation

public struct Point2D: Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double = 0, y: Double = 0) {
        self.x = x
        self.y = y
    }
}

public struct Size2D: Hashable, Codable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double = 0, height: Double = 0) {
        self.width = width
        self.height = height
    }
}

public struct Rect2D: Hashable, Codable, Sendable {
    public var origin: Point2D
    public var size: Size2D

    public init(origin: Point2D = .init(), size: Size2D = .init()) {
        self.origin = origin
        self.size = size
    }

    public var minX: Double { min(origin.x, origin.x + size.width) }
    public var minY: Double { min(origin.y, origin.y + size.height) }
    public var maxX: Double { max(origin.x, origin.x + size.width) }
    public var maxY: Double { max(origin.y, origin.y + size.height) }

    public var normalized: Rect2D {
        Rect2D(
            origin: Point2D(x: minX, y: minY),
            size: Size2D(width: maxX - minX, height: maxY - minY)
        )
    }

    public var isEmpty: Bool {
        size.width <= 0 || size.height <= 0
    }

    public func contains(_ point: Point2D) -> Bool {
        let rect = normalized
        return point.x >= rect.minX && point.x <= rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
    }

    public func union(_ other: Rect2D) -> Rect2D {
        let lhs = normalized
        let rhs = other.normalized
        guard !lhs.isEmpty else { return rhs }
        guard !rhs.isEmpty else { return lhs }
        let minX = Swift.min(lhs.minX, rhs.minX)
        let minY = Swift.min(lhs.minY, rhs.minY)
        let maxX = Swift.max(lhs.maxX, rhs.maxX)
        let maxY = Swift.max(lhs.maxY, rhs.maxY)
        return Rect2D(
            origin: Point2D(x: minX, y: minY),
            size: Size2D(width: maxX - minX, height: maxY - minY)
        )
    }

    public static func from(points start: Point2D, end: Point2D) -> Rect2D {
        Rect2D(
            origin: Point2D(x: start.x, y: start.y),
            size: Size2D(width: end.x - start.x, height: end.y - start.y)
        ).normalized
    }

    public func anchorPoint(for anchor: ScaleAnchor) -> Point2D {
        switch anchor {
        case .topLeft:
            return .init(x: minX, y: minY)
        case .top:
            return .init(x: (minX + maxX) * 0.5, y: minY)
        case .topRight:
            return .init(x: maxX, y: minY)
        case .left:
            return .init(x: minX, y: (minY + maxY) * 0.5)
        case .center:
            return center
        case .right:
            return .init(x: maxX, y: (minY + maxY) * 0.5)
        case .bottomLeft:
            return .init(x: minX, y: maxY)
        case .bottom:
            return .init(x: (minX + maxX) * 0.5, y: maxY)
        case .bottomRight:
            return .init(x: maxX, y: maxY)
        }
    }

    public func scaled(by factor: Double, around anchor: Point2D) -> Rect2D {
        let normalized = normalized
        let origin = normalized.origin
        let size = normalized.size
        let topLeft = Point2D(x: origin.x, y: origin.y).scaled(by: factor, around: anchor)
        let topRight = Point2D(x: origin.x + size.width, y: origin.y).scaled(by: factor, around: anchor)
        let bottomRight = Point2D(x: origin.x + size.width, y: origin.y + size.height).scaled(by: factor, around: anchor)
        let bottomLeft = Point2D(x: origin.x, y: origin.y + size.height).scaled(by: factor, around: anchor)
        let points = [topLeft, topRight, bottomRight, bottomLeft]
        guard let first = points.first else { return self }
        var minX = first.x
        var minY = first.y
        var maxX = first.x
        var maxY = first.y
        for point in points {
            minX = Swift.min(minX, point.x)
            minY = Swift.min(minY, point.y)
            maxX = Swift.max(maxX, point.x)
            maxY = Swift.max(maxY, point.y)
        }
        return Rect2D(origin: .init(x: minX, y: minY), size: .init(width: maxX - minX, height: maxY - minY))
    }
}

public enum ScaleAnchor: String, CaseIterable, Hashable, Codable, Sendable {
    case topLeft
    case top
    case topRight
    case left
    case center
    case right
    case bottomLeft
    case bottom
    case bottomRight
}

public extension Point2D {
    func scaled(by factor: Double, around anchor: Point2D) -> Point2D {
        Point2D(
            x: anchor.x + (x - anchor.x) * factor,
            y: anchor.y + (y - anchor.y) * factor
        )
    }

    func invertedApplying(_ transform: Transform2D, around center: Point2D) -> Point2D {
        let radians = transform.rotation * Double.pi / 180
        let scaleX = transform.scale.width == 0 ? 1 : transform.scale.width
        let scaleY = transform.scale.height == 0 ? 1 : transform.scale.height
        let unscaled = Point2D(
            x: center.x + (x - center.x) / scaleX,
            y: center.y + (y - center.y) / scaleY
        )
        guard transform.rotation != 0 else { return unscaled }
        let dx = unscaled.x - center.x
        let dy = unscaled.y - center.y
        return Point2D(
            x: center.x + dx * cos(-radians) - dy * sin(-radians),
            y: center.y + dx * sin(-radians) + dy * cos(-radians)
        )
    }
}

public struct Transform2D: Hashable, Codable, Sendable {
    public var translation: Point2D
    public var rotation: Double
    public var scale: Size2D
    public var skew: Point2D

    public init(
        translation: Point2D = .init(),
        rotation: Double = 0,
        scale: Size2D = .init(width: 1, height: 1),
        skew: Point2D = .init()
    ) {
        self.translation = translation
        self.rotation = rotation
        self.scale = scale
        self.skew = skew
    }
}
