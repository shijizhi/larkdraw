import AppKit
import Foundation

public struct NodeID: Hashable, Codable, Sendable {
    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }
}

public struct DocumentMetadata: Hashable, Codable, Sendable {
    public var name: String
    public var createdAt: Date
    public var modifiedAt: Date

    public init(
        name: String = "Untitled",
        createdAt: Date = .now,
        modifiedAt: Date = .now
    ) {
        self.name = name
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case createdAt
        case modifiedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Untitled"
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .now
        modifiedAt = try container.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? createdAt
    }
}

public struct EmbeddedFontResource: Hashable, Codable, Sendable {
    public var postscriptNames: [String]
    public var data: Data

    public init(postscriptNames: [String], data: Data) {
        self.postscriptNames = postscriptNames
        self.data = data
    }

    private enum CodingKeys: String, CodingKey {
        case postscriptNames
        case data
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        postscriptNames = try container.decodeIfPresent([String].self, forKey: .postscriptNames) ?? []
        data = try container.decodeIfPresent(Data.self, forKey: .data) ?? Data()
    }
}

public struct DocumentSettings: Hashable, Codable, Sendable {
    public var pageBackgroundColor: String
    public var colorVariables: [ColorVariable]

    public init(pageBackgroundColor: String = "#FFFFFF", colorVariables: [ColorVariable] = []) {
        self.pageBackgroundColor = pageBackgroundColor
        self.colorVariables = colorVariables
    }

    private enum CodingKeys: String, CodingKey {
        case pageBackgroundColor
        case colorVariables
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pageBackgroundColor = try container.decodeIfPresent(String.self, forKey: .pageBackgroundColor) ?? "#FFFFFF"
        colorVariables = try container.decodeIfPresent([ColorVariable].self, forKey: .colorVariables) ?? []
    }
}

public struct ColorVariableID: Hashable, Codable, Sendable, Identifiable {
    /// Sketch serializes a swatch reference as its `do_objectID` string. Keep
    /// that opaque value intact so imported references remain stable.
    public let rawValue: String

    public init(rawValue: String = UUID().uuidString) {
        self.rawValue = rawValue
    }

    public var id: String { rawValue }
}

public struct ColorVariable: Hashable, Codable, Sendable, Identifiable {
    public var id: ColorVariableID
    public var name: String
    public var color: ColorValue

    public init(id: ColorVariableID = .init(), name: String, color: ColorValue) {
        self.id = id
        self.name = name
        self.color = color
    }
}

public struct EdgeInsets2D: Hashable, Codable, Sendable {
    public var top: Double
    public var leading: Double
    public var bottom: Double
    public var trailing: Double

    public init(top: Double = 0, leading: Double = 0, bottom: Double = 0, trailing: Double = 0) {
        self.top = top
        self.leading = leading
        self.bottom = bottom
        self.trailing = trailing
    }

    public init(all: Double) {
        self.init(top: all, leading: all, bottom: all, trailing: all)
    }
}

public enum StackAxis: String, CaseIterable, Hashable, Codable, Sendable {
    case horizontal
    case vertical
}

public enum StackSizing: String, CaseIterable, Hashable, Codable, Sendable {
    case fixed
    case fit
    case fill
    case relative
}

public enum StackAlignment: String, CaseIterable, Hashable, Codable, Sendable {
    case start
    case center
    case end
    case stretch
}

public enum StackDistribution: String, CaseIterable, Hashable, Codable, Sendable {
    case start
    case center
    case end
    case spaceBetween
    case spaceEvenly
    case spaceAround
}

public enum StackLayering: String, CaseIterable, Hashable, Codable, Sendable {
    case firstOnTop
    case lastOnTop
}

public struct StackLayoutData: Hashable, Codable, Sendable {
    public var axis: StackAxis
    public var spacing: Double
    public var padding: EdgeInsets2D
    public var alignment: StackAlignment
    public var crossAlignment: StackAlignment
    public var distribution: StackDistribution
    public var wrap: Bool
    public var includeBorders: Bool
    public var layering: StackLayering
    public var widthSizing: StackSizing
    public var heightSizing: StackSizing

    public init(
        axis: StackAxis = .vertical,
        spacing: Double = 8,
        padding: EdgeInsets2D = .init(),
        alignment: StackAlignment = .start,
        crossAlignment: StackAlignment = .start,
        distribution: StackDistribution = .start,
        wrap: Bool = false,
        includeBorders: Bool = false,
        layering: StackLayering = .firstOnTop,
        widthSizing: StackSizing = .fit,
        heightSizing: StackSizing = .fit
    ) {
        self.axis = axis
        self.spacing = spacing
        self.padding = padding
        self.alignment = alignment
        self.crossAlignment = crossAlignment
        self.distribution = distribution
        self.wrap = wrap
        self.includeBorders = includeBorders
        self.layering = layering
        self.widthSizing = widthSizing
        self.heightSizing = heightSizing
    }

    private enum CodingKeys: String, CodingKey {
        case axis, spacing, padding, alignment, crossAlignment, distribution, wrap
        case includeBorders, layering
        case widthSizing, heightSizing
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        axis = try container.decodeIfPresent(StackAxis.self, forKey: .axis) ?? .vertical
        spacing = try container.decodeIfPresent(Double.self, forKey: .spacing) ?? 8
        padding = try container.decodeIfPresent(EdgeInsets2D.self, forKey: .padding) ?? .init()
        alignment = try container.decodeIfPresent(StackAlignment.self, forKey: .alignment) ?? .start
        crossAlignment = try container.decodeIfPresent(StackAlignment.self, forKey: .crossAlignment) ?? alignment
        distribution = try container.decodeIfPresent(StackDistribution.self, forKey: .distribution) ?? .start
        wrap = try container.decodeIfPresent(Bool.self, forKey: .wrap) ?? false
        includeBorders = try container.decodeIfPresent(Bool.self, forKey: .includeBorders) ?? false
        layering = try container.decodeIfPresent(StackLayering.self, forKey: .layering) ?? .firstOnTop
        widthSizing = try container.decodeIfPresent(StackSizing.self, forKey: .widthSizing) ?? .fit
        heightSizing = try container.decodeIfPresent(StackSizing.self, forKey: .heightSizing) ?? .fit
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(axis, forKey: .axis)
        try container.encode(spacing, forKey: .spacing)
        try container.encode(padding, forKey: .padding)
        try container.encode(alignment, forKey: .alignment)
        try container.encode(crossAlignment, forKey: .crossAlignment)
        try container.encode(distribution, forKey: .distribution)
        try container.encode(wrap, forKey: .wrap)
        try container.encode(includeBorders, forKey: .includeBorders)
        try container.encode(layering, forKey: .layering)
        try container.encode(widthSizing, forKey: .widthSizing)
        try container.encode(heightSizing, forKey: .heightSizing)
    }
}

public struct PinningData: Hashable, Codable, Sendable {
    public var left: Bool
    public var right: Bool
    public var top: Bool
    public var bottom: Bool
    public var leadingInset: Double?
    public var trailingInset: Double?
    public var topInset: Double?
    public var bottomInset: Double?
    public var horizontalRelative: Double?
    public var verticalRelative: Double?

    public init(
        left: Bool = true,
        right: Bool = false,
        top: Bool = true,
        bottom: Bool = false,
        leadingInset: Double? = nil,
        trailingInset: Double? = nil,
        topInset: Double? = nil,
        bottomInset: Double? = nil,
        horizontalRelative: Double? = nil,
        verticalRelative: Double? = nil
    ) {
        self.left = left
        self.right = right
        self.top = top
        self.bottom = bottom
        self.leadingInset = leadingInset
        self.trailingInset = trailingInset
        self.topInset = topInset
        self.bottomInset = bottomInset
        self.horizontalRelative = horizontalRelative
        self.verticalRelative = verticalRelative
    }

    public static let none = PinningData(left: false, right: false, top: false, bottom: false)
    public static let all = PinningData(left: true, right: true, top: true, bottom: true)
    public static let topLeft = PinningData(left: true, right: false, top: true, bottom: false)
}

public enum PinningPreset: String, CaseIterable, Hashable, Codable, Sendable {
    case topLeft
    case top
    case topRight
    case left
    case auto
    case right
    case bottomLeft
    case bottom
    case bottomRight
}

public extension PinningData {
    var sketchPreset: PinningPreset? {
        switch (left, right, top, bottom) {
        case (true, false, true, false):
            return .topLeft
        case (false, false, true, false):
            return .top
        case (false, true, true, false):
            return .topRight
        case (true, false, false, false):
            return .left
        case (false, false, false, false):
            return .auto
        case (false, true, false, false):
            return .right
        case (true, false, false, true):
            return .bottomLeft
        case (false, false, false, true):
            return .bottom
        case (false, true, false, true):
            return .bottomRight
        default:
            return nil
        }
    }

    static func pinning(for preset: PinningPreset, childBounds: Rect2D, within parentBounds: Rect2D) -> PinningData {
        let parent = parentBounds.normalized
        let child = childBounds.normalized
        let leadingInset = child.minX - parent.minX
        let trailingInset = parent.maxX - child.maxX
        let topInset = child.minY - parent.minY
        let bottomInset = parent.maxY - child.maxY
        let horizontalRelative = parent.size.width > 0 ? (child.center.x - parent.minX) / parent.size.width : nil
        let verticalRelative = parent.size.height > 0 ? (child.center.y - parent.minY) / parent.size.height : nil

        switch preset {
        case .topLeft:
            return PinningData(
                left: true,
                right: false,
                top: true,
                bottom: false,
                leadingInset: leadingInset,
                topInset: topInset
            )
        case .top:
            return PinningData(
                left: false,
                right: false,
                top: true,
                bottom: false,
                topInset: topInset,
                horizontalRelative: horizontalRelative
            )
        case .topRight:
            return PinningData(
                left: false,
                right: true,
                top: true,
                bottom: false,
                trailingInset: trailingInset,
                topInset: topInset
            )
        case .left:
            return PinningData(
                left: true,
                right: false,
                top: false,
                bottom: false,
                leadingInset: leadingInset,
                verticalRelative: verticalRelative
            )
        case .auto:
            return PinningData.autoPin(for: childBounds, within: parentBounds)
        case .right:
            return PinningData(
                left: false,
                right: true,
                top: false,
                bottom: false,
                trailingInset: trailingInset,
                verticalRelative: verticalRelative
            )
        case .bottomLeft:
            return PinningData(
                left: true,
                right: false,
                top: false,
                bottom: true,
                leadingInset: leadingInset,
                bottomInset: bottomInset
            )
        case .bottom:
            return PinningData(
                left: false,
                right: false,
                top: false,
                bottom: true,
                bottomInset: bottomInset,
                horizontalRelative: horizontalRelative
            )
        case .bottomRight:
            return PinningData(
                left: false,
                right: true,
                top: false,
                bottom: true,
                trailingInset: trailingInset,
                bottomInset: bottomInset
            )
        }
    }

    static func autoPin(for childBounds: Rect2D, within parentBounds: Rect2D) -> PinningData {
        let parent = parentBounds.normalized
        let child = childBounds.normalized
        let horizontal = autoAxisPin(
            childMin: child.minX,
            childMax: child.maxX,
            parentMin: parent.minX,
            parentMax: parent.maxX
        )
        let vertical = autoAxisPin(
            childMin: child.minY,
            childMax: child.maxY,
            parentMin: parent.minY,
            parentMax: parent.maxY
        )
        let leadingInset = child.minX - parent.minX
        let trailingInset = parent.maxX - child.maxX
        let topInset = child.minY - parent.minY
        let bottomInset = parent.maxY - child.maxY
        return PinningData(
            left: horizontal.leading,
            right: horizontal.trailing,
            top: vertical.leading,
            bottom: vertical.trailing,
            leadingInset: horizontal.leading ? leadingInset : nil,
            trailingInset: horizontal.trailing ? trailingInset : nil,
            topInset: vertical.leading ? topInset : nil,
            bottomInset: vertical.trailing ? bottomInset : nil,
            horizontalRelative: horizontal.relative,
            verticalRelative: vertical.relative
        )
    }

    private static func autoAxisPin(
        childMin: Double,
        childMax: Double,
        parentMin: Double,
        parentMax: Double
    ) -> (leading: Bool, trailing: Bool, relative: Double?) {
        let parentSize = max(parentMax - parentMin, 0)
        let childSize = max(childMax - childMin, 0)
        let leadingGap = childMin - parentMin
        let trailingGap = parentMax - childMax
        let fillThreshold = max(8, parentSize * 0.08)
        let centeredThreshold = max(8, parentSize * 0.12)

        if childSize >= max(parentSize - fillThreshold, 0) {
            return (true, true, nil)
        }

        if abs(leadingGap - trailingGap) <= centeredThreshold {
            let center = (childMin + childMax) * 0.5
            let relative = parentSize > 0 ? (center - parentMin) / parentSize : nil
            return (false, false, relative)
        }

        if leadingGap < trailingGap {
            let center = (childMin + childMax) * 0.5
            let relative = parentSize > 0 ? (center - parentMin) / parentSize : nil
            return (true, false, relative)
        } else {
            let center = (childMin + childMax) * 0.5
            let relative = parentSize > 0 ? (center - parentMin) / parentSize : nil
            return (false, true, relative)
        }
    }
}

public struct DesignDocument: Hashable, Codable, Sendable {
    public var metadata: DocumentMetadata
    public var pages: [DesignPage]
    public var documentSettings: DocumentSettings
    public var embeddedFonts: [EmbeddedFontResource]

    public init(
        metadata: DocumentMetadata = .init(),
        pages: [DesignPage] = [],
        documentSettings: DocumentSettings = .init(),
        embeddedFonts: [EmbeddedFontResource] = []
    ) {
        self.metadata = metadata
        self.pages = pages
        self.documentSettings = documentSettings
        self.embeddedFonts = embeddedFonts
    }

    // Older .vdesign packages predate embedded font resources.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        metadata = try container.decode(DocumentMetadata.self, forKey: .metadata)
        pages = try container.decode([DesignPage].self, forKey: .pages)
        documentSettings = try container.decodeIfPresent(DocumentSettings.self, forKey: .documentSettings) ?? .init()
        embeddedFonts = try container.decodeIfPresent([EmbeddedFontResource].self, forKey: .embeddedFonts) ?? []
    }

    public func page(with id: NodeID) -> DesignPage? {
        pages.first { $0.id == id }
    }

    public func node(with id: NodeID) -> DesignNode? {
        for page in pages {
            if let node = page.node(with: id) {
                return node
            }
        }
        return nil
    }

    public func parentNode(of nodeID: NodeID) -> DesignNode? {
        for page in pages {
            guard let location = page.nodeLocation(for: nodeID),
                  let parentID = location.parentID else {
                continue
            }
            return node(with: parentID)
        }
        return nil
    }

    public mutating func updatePage(_ updatedPage: DesignPage) {
        guard let index = pages.firstIndex(where: { $0.id == updatedPage.id }) else {
            pages.append(updatedPage)
            return
        }
        pages[index] = updatedPage
    }

    public func index() -> DocumentIndex {
        DocumentIndex.build(from: self)
    }

    public mutating func insertNode(_ node: DesignNode, intoPage pageID: NodeID, parentID: NodeID?, at index: Int?) -> Bool {
        guard let pageIndex = pages.firstIndex(where: { $0.id == pageID }) else {
            return false
        }
        return pages[pageIndex].insertNode(node, parentID: parentID, at: index)
    }

    public mutating func removeNode(at location: DocumentIndex.NodeLocation) -> DesignNode? {
        guard let pageIndex = pages.firstIndex(where: { $0.id == location.pageID }) else {
            return nil
        }
        return pages[pageIndex].removeNode(at: location.path)
    }

    public mutating func updateNode(with id: NodeID, _ body: (inout DesignNode) -> Void) -> Bool {
        for pageIndex in pages.indices {
            if pages[pageIndex].updateNode(with: id, body) {
                return true
            }
        }
        return false
    }
}

public struct DesignPage: Hashable, Codable, Sendable {
    public var id: NodeID
    public var name: String
    public var rootLayers: [DesignNode]
    public var pageSettings: PageSettings

    public init(
        id: NodeID = .init(),
        name: String = "Page 1",
        rootLayers: [DesignNode] = [],
        pageSettings: PageSettings = .init()
    ) {
        self.id = id
        self.name = name
        self.rootLayers = rootLayers
        self.pageSettings = pageSettings
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case rootLayers
        case pageSettings
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(NodeID.self, forKey: .id) ?? .init()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Page 1"
        rootLayers = try container.decodeIfPresent([DesignNode].self, forKey: .rootLayers) ?? []
        pageSettings = try container.decodeIfPresent(PageSettings.self, forKey: .pageSettings) ?? .init()
    }

    public var artboards: [DesignNode] {
        get { rootLayers }
        set { rootLayers = newValue }
    }

    public var artboardBounds: Rect2D? {
        var rect: Rect2D?
        for artboard in rootLayers where artboard.nodePayload.isArtboardContainer {
            rect = rect.map { $0.union(artboard.bounds) } ?? artboard.bounds
        }
        return rect
    }

    public func node(with id: NodeID) -> DesignNode? {
        for layer in rootLayers {
            if let node = layer.node(with: id) {
                return node
            }
        }
        return nil
    }

    public func nodeLocation(for id: NodeID) -> DocumentIndex.NodeLocation? {
        nodeLocation(for: id, path: [])
    }

    public mutating func insertNode(_ node: DesignNode, parentID: NodeID?, at index: Int?) -> Bool {
        var node = node
        node.setParentIDRecursively(parentID)

        if let parentID {
            var layers = rootLayers
            let inserted = Self.insertNode(in: &layers, node: node, parentID: parentID, at: index)
            if inserted {
                rootLayers = layers
            }
            return inserted
        }

        let insertIndex = index.map { min(max($0, 0), rootLayers.count) } ?? rootLayers.count
        rootLayers.insert(node, at: insertIndex)
        return true
    }

    public mutating func removeNode(at path: [Int]) -> DesignNode? {
        var layers = rootLayers
        let removed = Self.removeNode(from: &layers, path: ArraySlice(path))
        if removed != nil {
            rootLayers = layers
        }
        return removed
    }

    public mutating func updateNode(with id: NodeID, _ body: (inout DesignNode) -> Void) -> Bool {
        var layers = rootLayers
        let updated = Self.updateNode(in: &layers, id: id, body)
        if updated {
            rootLayers = layers
        }
        return updated
    }

    private func nodeLocation(for id: NodeID, path: [Int]) -> DocumentIndex.NodeLocation? {
        for index in rootLayers.indices {
            let node = rootLayers[index]
            let nodePath = path + [index]
            if node.id == id {
                return DocumentIndex.NodeLocation(pageID: self.id, path: nodePath, nodeID: node.id, parentID: node.parentID)
            }
            if let found = node.nodeLocation(for: id, pageID: self.id, path: nodePath) {
                return found
            }
        }
        return nil
    }

    private static func insertNode(
        in layers: inout [DesignNode],
        node: DesignNode,
        parentID: NodeID,
        at index: Int?
    ) -> Bool {
        for childIndex in layers.indices {
            if layers[childIndex].id == parentID {
                let insertIndex = index.map { min(max($0, 0), layers[childIndex].children.count) } ?? layers[childIndex].children.count
                layers[childIndex].children.insert(node, at: insertIndex)
                return true
            }
            if insertNode(in: &layers[childIndex].children, node: node, parentID: parentID, at: index) {
                return true
            }
        }
        return false
    }

    private static func removeNode(from layers: inout [DesignNode], path: ArraySlice<Int>) -> DesignNode? {
        guard let index = path.first, layers.indices.contains(index) else {
            return nil
        }

        if path.count == 1 {
            return layers.remove(at: index)
        }

        return removeNode(from: &layers[index].children, path: path.dropFirst())
    }

    private static func updateNode(
        in layers: inout [DesignNode],
        id: NodeID,
        _ body: (inout DesignNode) -> Void
    ) -> Bool {
        for index in layers.indices {
            if layers[index].id == id {
                body(&layers[index])
                return true
            }
            if updateNode(in: &layers[index].children, id: id, body) {
                return true
            }
        }
        return false
    }
}

public struct PageSettings: Hashable, Codable, Sendable {
    public var size: Size2D

    public init(size: Size2D = .init(width: 1440, height: 1024)) {
        self.size = size
    }

    private enum CodingKeys: String, CodingKey {
        case size
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        size = try container.decodeIfPresent(Size2D.self, forKey: .size) ?? .init(width: 1440, height: 1024)
    }
}

public enum ExportFormat: String, CaseIterable, Hashable, Codable, Sendable {
    case png
    case jpg
    case svg
    case pdf

    public var displayName: String {
        rawValue.uppercased()
    }

    public var fileExtension: String {
        rawValue
    }

    public var isBitmap: Bool {
        switch self {
        case .png, .jpg:
            return true
        case .svg, .pdf:
            return false
        }
    }
}

public struct ExportSetting: Hashable, Codable, Sendable {
    public var scale: Double
    public var format: ExportFormat
    public var suffix: String
    public var enabled: Bool

    public init(
        scale: Double = 1,
        format: ExportFormat = .png,
        suffix: String = "",
        enabled: Bool = true
    ) {
        self.scale = max(scale, 0.01)
        self.format = format
        self.suffix = suffix
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case scale
        case format
        case suffix
        case enabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        scale = max(try container.decodeIfPresent(Double.self, forKey: .scale) ?? 1, 0.01)
        format = try container.decodeIfPresent(ExportFormat.self, forKey: .format) ?? .png
        suffix = try container.decodeIfPresent(String.self, forKey: .suffix) ?? ""
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

public struct SketchLayoutSemantics: Hashable, Codable, Sendable {
    public var horizontalSizing: Int?
    public var verticalSizing: Int?
    public var horizontalPins: Int?
    public var verticalPins: Int?
    public var resizingConstraint: Int?

    public init(
        horizontalSizing: Int? = nil,
        verticalSizing: Int? = nil,
        horizontalPins: Int? = nil,
        verticalPins: Int? = nil,
        resizingConstraint: Int? = nil
    ) {
        self.horizontalSizing = horizontalSizing
        self.verticalSizing = verticalSizing
        self.horizontalPins = horizontalPins
        self.verticalPins = verticalPins
        self.resizingConstraint = resizingConstraint
    }
}

public struct DesignNode: Hashable, Codable, Sendable {
    public var id: NodeID
    public var name: String
    public var parentID: NodeID?
    /// Sketch stores the Boolean operand operation on Abstract Layer. Keep
    /// this at the layer level; payload-specific copies are only compatibility
    /// mirrors for older internal documents.
    public var booleanOperation: Int?
    public var children: [DesignNode]
    public var transform: Transform2D
    public var bounds: Rect2D
    public var visibility: Bool
    public var locked: Bool
    public var opacity: Double
    public var blendMode: String
    public var fills: [FillStyle]
    public var strokes: [StrokeStyle]
    public var effects: [EffectStyle]
    public var nodePayload: NodePayload
    public var stackLayout: StackLayoutData?
    public var pinning: PinningData?
    public var lockedProportions: Bool
    public var layoutWidthSizing: StackSizing
    public var layoutHeightSizing: StackSizing
    public var layoutWidthRelative: Double?
    public var layoutHeightRelative: Double?
    public var layoutMinWidth: Double?
    public var layoutMaxWidth: Double?
    public var layoutMinHeight: Double?
    public var layoutMaxHeight: Double?
    public var sketchLayout: SketchLayoutSemantics?
    /// Allows an item to be positioned freely inside a Stack parent.
    public var ignoresStackLayout: Bool
    /// Keeps an item's occupied slot when it is hidden in a Stack parent.
    public var preservesSpaceWhenHidden: Bool
    /// Optional per-item override for the parent Stack's cross-axis alignment.
    public var stackAlignmentOverride: StackAlignment?
    public var isMask: Bool
    public var exportSettings: [ExportSetting]

    public init(
        id: NodeID = .init(),
        name: String = "Layer",
        parentID: NodeID? = nil,
        booleanOperation: Int? = nil,
        children: [DesignNode] = [],
        transform: Transform2D = .init(),
        bounds: Rect2D = .init(),
        visibility: Bool = true,
        locked: Bool = false,
        opacity: Double = 1,
        blendMode: String = "normal",
        fills: [FillStyle] = [],
        strokes: [StrokeStyle] = [],
        effects: [EffectStyle] = [],
        nodePayload: NodePayload = .group(.init()),
        stackLayout: StackLayoutData? = nil,
        pinning: PinningData? = nil,
        lockedProportions: Bool = false,
        layoutWidthSizing: StackSizing = .fixed,
        layoutHeightSizing: StackSizing = .fixed,
        layoutWidthRelative: Double? = nil,
        layoutHeightRelative: Double? = nil,
        layoutMinWidth: Double? = nil,
        layoutMaxWidth: Double? = nil,
        layoutMinHeight: Double? = nil,
        layoutMaxHeight: Double? = nil,
        sketchLayout: SketchLayoutSemantics? = nil,
        ignoresStackLayout: Bool = false,
        preservesSpaceWhenHidden: Bool = false,
        stackAlignmentOverride: StackAlignment? = nil,
        isMask: Bool = false,
        exportSettings: [ExportSetting] = []
    ) {
        self.id = id
        self.name = name
        self.parentID = parentID
        self.booleanOperation = booleanOperation
        self.children = children
        self.transform = transform
        self.bounds = bounds
        self.visibility = visibility
        self.locked = locked
        self.opacity = opacity
        self.blendMode = blendMode
        self.fills = fills
        self.strokes = strokes
        self.effects = effects
        self.nodePayload = nodePayload
        self.stackLayout = stackLayout
        self.pinning = pinning
        self.lockedProportions = lockedProportions
        self.layoutWidthSizing = layoutWidthSizing
        self.layoutHeightSizing = layoutHeightSizing
        self.layoutWidthRelative = layoutWidthRelative
        self.layoutHeightRelative = layoutHeightRelative
        self.layoutMinWidth = layoutMinWidth
        self.layoutMaxWidth = layoutMaxWidth
        self.layoutMinHeight = layoutMinHeight
        self.layoutMaxHeight = layoutMaxHeight
        self.sketchLayout = sketchLayout
        self.ignoresStackLayout = ignoresStackLayout
        self.preservesSpaceWhenHidden = preservesSpaceWhenHidden
        self.stackAlignmentOverride = stackAlignmentOverride
        self.isMask = isMask
        self.exportSettings = exportSettings
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case parentID
        case booleanOperation
        case children
        case transform
        case bounds
        case visibility
        case locked
        case opacity
        case blendMode
        case fills
        case strokes
        case effects
        case nodePayload
        case stackLayout
        case pinning
        case lockedProportions
        case layoutWidthSizing
        case layoutHeightSizing
        case layoutWidthRelative
        case layoutHeightRelative
        case layoutMinWidth
        case layoutMaxWidth
        case layoutMinHeight
        case layoutMaxHeight
        case sketchLayout
        case ignoresStackLayout
        case preservesSpaceWhenHidden
        case stackAlignmentOverride
        case isMask
        case exportSettings
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(NodeID.self, forKey: .id) ?? .init()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Layer"
        parentID = try container.decodeIfPresent(NodeID.self, forKey: .parentID)
        booleanOperation = try container.decodeIfPresent(Int.self, forKey: .booleanOperation)
        children = try container.decodeIfPresent([DesignNode].self, forKey: .children) ?? []
        transform = try container.decodeIfPresent(Transform2D.self, forKey: .transform) ?? .init()
        bounds = try container.decodeIfPresent(Rect2D.self, forKey: .bounds) ?? .init()
        visibility = try container.decodeIfPresent(Bool.self, forKey: .visibility) ?? true
        locked = try container.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        blendMode = try container.decodeIfPresent(String.self, forKey: .blendMode) ?? "normal"
        fills = try container.decodeIfPresent([FillStyle].self, forKey: .fills) ?? []
        strokes = try container.decodeIfPresent([StrokeStyle].self, forKey: .strokes) ?? []
        effects = try container.decodeIfPresent([EffectStyle].self, forKey: .effects) ?? []
        nodePayload = try container.decodeIfPresent(NodePayload.self, forKey: .nodePayload) ?? .group(.init())
        stackLayout = try container.decodeIfPresent(StackLayoutData.self, forKey: .stackLayout)
        pinning = try container.decodeIfPresent(PinningData.self, forKey: .pinning)
        lockedProportions = try container.decodeIfPresent(Bool.self, forKey: .lockedProportions) ?? false
        layoutWidthSizing = try container.decodeIfPresent(StackSizing.self, forKey: .layoutWidthSizing) ?? .fixed
        layoutHeightSizing = try container.decodeIfPresent(StackSizing.self, forKey: .layoutHeightSizing) ?? .fixed
        layoutWidthRelative = try container.decodeIfPresent(Double.self, forKey: .layoutWidthRelative)
        layoutHeightRelative = try container.decodeIfPresent(Double.self, forKey: .layoutHeightRelative)
        layoutMinWidth = try container.decodeIfPresent(Double.self, forKey: .layoutMinWidth)
        layoutMaxWidth = try container.decodeIfPresent(Double.self, forKey: .layoutMaxWidth)
        layoutMinHeight = try container.decodeIfPresent(Double.self, forKey: .layoutMinHeight)
        layoutMaxHeight = try container.decodeIfPresent(Double.self, forKey: .layoutMaxHeight)
        sketchLayout = try container.decodeIfPresent(SketchLayoutSemantics.self, forKey: .sketchLayout)
        ignoresStackLayout = try container.decodeIfPresent(Bool.self, forKey: .ignoresStackLayout) ?? false
        preservesSpaceWhenHidden = try container.decodeIfPresent(Bool.self, forKey: .preservesSpaceWhenHidden) ?? false
        stackAlignmentOverride = try container.decodeIfPresent(StackAlignment.self, forKey: .stackAlignmentOverride)
        isMask = try container.decodeIfPresent(Bool.self, forKey: .isMask) ?? false
        exportSettings = try container.decodeIfPresent([ExportSetting].self, forKey: .exportSettings) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(parentID, forKey: .parentID)
        try container.encodeIfPresent(booleanOperation, forKey: .booleanOperation)
        try container.encode(children, forKey: .children)
        try container.encode(transform, forKey: .transform)
        try container.encode(bounds, forKey: .bounds)
        try container.encode(visibility, forKey: .visibility)
        try container.encode(locked, forKey: .locked)
        try container.encode(opacity, forKey: .opacity)
        try container.encode(blendMode, forKey: .blendMode)
        try container.encode(fills, forKey: .fills)
        try container.encode(strokes, forKey: .strokes)
        try container.encode(effects, forKey: .effects)
        try container.encode(nodePayload, forKey: .nodePayload)
        try container.encodeIfPresent(stackLayout, forKey: .stackLayout)
        try container.encodeIfPresent(pinning, forKey: .pinning)
        try container.encode(lockedProportions, forKey: .lockedProportions)
        try container.encode(layoutWidthSizing, forKey: .layoutWidthSizing)
        try container.encode(layoutHeightSizing, forKey: .layoutHeightSizing)
        try container.encodeIfPresent(layoutWidthRelative, forKey: .layoutWidthRelative)
        try container.encodeIfPresent(layoutHeightRelative, forKey: .layoutHeightRelative)
        try container.encodeIfPresent(layoutMinWidth, forKey: .layoutMinWidth)
        try container.encodeIfPresent(layoutMaxWidth, forKey: .layoutMaxWidth)
        try container.encodeIfPresent(layoutMinHeight, forKey: .layoutMinHeight)
        try container.encodeIfPresent(layoutMaxHeight, forKey: .layoutMaxHeight)
        try container.encodeIfPresent(sketchLayout, forKey: .sketchLayout)
        try container.encode(ignoresStackLayout, forKey: .ignoresStackLayout)
        try container.encode(preservesSpaceWhenHidden, forKey: .preservesSpaceWhenHidden)
        try container.encodeIfPresent(stackAlignmentOverride, forKey: .stackAlignmentOverride)
        try container.encode(isMask, forKey: .isMask)
        try container.encode(exportSettings, forKey: .exportSettings)
    }

    public var rectangleData: RectangleData? {
        if case .rectangle(let rectangle) = nodePayload {
            return rectangle
        }
        return nil
    }

    public var isImageComponent: Bool {
        // An image fill belongs to the shape's style; it does not turn a
        // rectangle or group into a bitmap node.
        if case .image = nodePayload {
            return true
        }
        return false
    }

    public var containsImageContent: Bool {
        if case .image = nodePayload {
            return true
        }

        if fills.contains(where: { fill in
            fill.enabled
                && (fill.kind == .image || fill.kind == .pattern)
                && fill.pattern.image != nil
        }) {
            return true
        }

        return children.contains { $0.containsImageContent }
    }

    public func node(with id: NodeID) -> DesignNode? {
        if self.id == id {
            return self
        }
        for child in children {
            if let found = child.node(with: id) {
                return found
            }
        }
        return nil
    }

    fileprivate func nodeLocation(for id: NodeID, pageID: NodeID, path: [Int]) -> DocumentIndex.NodeLocation? {
        for index in children.indices {
            let child = children[index]
            let childPath = path + [index]
            if child.id == id {
                return DocumentIndex.NodeLocation(
                    pageID: pageID,
                    path: childPath,
                    nodeID: child.id,
                    parentID: child.parentID
                )
            }
            if let found = child.nodeLocation(for: id, pageID: pageID, path: childPath) {
                return found
            }
        }
        return nil
    }

    public mutating func setParentIDRecursively(_ parentID: NodeID?) {
        self.parentID = parentID
        for index in children.indices {
            children[index].setParentIDRecursively(self.id)
        }
    }
}

public enum NodePayload: Hashable, Codable, Sendable {
    case rectangle(RectangleData)
    case ellipse(EllipseData)
    case path(PathData)
    case text(TextData)
    case image(ImageData)
    case group(GroupData)
    case symbolInstance(SymbolInstanceData)
    case artboard(ArtboardData)
    case section(SectionData)
    case slice(SliceData)

    public var prefersVisualGeometry: Bool {
        switch self {
        case .group, .symbolInstance:
            return false
        default:
            return true
        }
    }

    public var isText: Bool {
        if case .text = self {
            return true
        }
        return false
    }

    public var isArtboardContainer: Bool {
        if case .artboard = self {
            return true
        }
        return false
    }

    public var isLayoutContainer: Bool {
        switch self {
        case .group, .artboard:
            return true
        default:
            return false
        }
    }

    public var isSectionContainer: Bool {
        if case .section = self {
            return true
        }
        return false
    }

    public var isSliceContainer: Bool {
        if case .slice = self {
            return true
        }
        return false
    }

    public var supportsLineCap: Bool {
        if case .path(let path) = self {
            return path.isClosed == false
        }
        return false
    }

    public var supportsArrowheadInspector: Bool {
        if case .path(let path) = self {
            return path.isClosed == false
        }
        return false
    }

    public var supportsPolygonInspector: Bool {
        if case .path(let path) = self {
            return path.intent == .polygon
        }
        return false
    }

    public var supportsLineJoin: Bool {
        switch self {
        case .rectangle, .image, .text, .artboard, .section, .slice:
            return true
        case .path(let path):
            return path.contours.contains { contour in
                contour.points.count >= 3
            }
        case .ellipse, .group, .symbolInstance:
            return false
        }
    }

    public var supportsFillInspector: Bool {
        switch self {
        case .rectangle, .ellipse, .artboard:
            return true
        case .path(let path):
            switch path.intent {
            case .line, .arrow:
                return false
            case .freeform:
                return path.isClosed
            case .polygon, .star:
                return true
            }
        case .group(let group):
            // A Sketch shapeGroup owns the effective fill for its contour
            // collection. Ordinary groups are layout containers and have no
            // appearance property of their own.
            return group.isSketchShapeGroup
        case .text, .image, .symbolInstance, .section, .slice:
            return false
        }
    }

    public var supportsStrokeInspector: Bool {
        switch self {
        case .rectangle, .ellipse, .path, .artboard:
            return true
        case .group, .symbolInstance, .text, .image, .section, .slice:
            return false
        }
    }

    public var supportsCornerInspector: Bool {
        if case .path(let path) = self, path.corners != nil {
            return true
        }
        if case .rectangle = self {
            return true
        }
        return false
    }

    public var supportsEffectsInspector: Bool {
        switch self {
        case .group, .symbolInstance, .section, .slice:
            return false
        default:
            return true
        }
    }

    public var supportsMaskInspector: Bool {
        switch self {
        case .rectangle, .ellipse:
            return true
        case .path(let path):
            return path.isClosed
        case .text, .image, .artboard, .group, .symbolInstance, .section, .slice:
            return false
        }
    }

    public var supportsInnerShadowInspector: Bool {
        switch self {
        case .rectangle, .ellipse, .artboard:
            return true
        case .path(let path):
            return path.isClosed
        case .text, .image, .group, .symbolInstance:
            return false
        case .section, .slice:
            return false
        }
    }

    public var artboardData: ArtboardData? {
        if case .artboard(let artboard) = self {
            return artboard
        }
        return nil
    }
}

/// Inspector capability rules for each payload type:
/// - Rectangle: fill, stroke, corner, effects, mask, inner shadow.
/// - Ellipse: fill, stroke, effects, mask, inner shadow.
/// - Artboard: fill, stroke, effects, inner shadow; no mask.
/// - Open paths (line / arrow / open pen / pencil): stroke, effects, line cap, arrowheads; no fill, no corner, no mask, no inner shadow.
/// - Closed paths (polygon / star / closed pen): fill, stroke, effects, mask, inner shadow.
/// - Text: dedicated text color + effects; no stroke, no corner, no mask, no inner shadow.
/// - Image: image-specific controls + effects; no generic fill/stroke/corner/mask/inner shadow.
/// - Section / Slice / Group: container-like; keep appearance controls hidden.
public struct RectangleData: Hashable, Codable, Sendable {
    public enum CornerStyle: String, CaseIterable, Hashable, Codable, Sendable {
        case auto
        case rounded
        case smooth
        case angled
        case insideSquare
        case insideArc
    }

    public enum CornerMode: String, CaseIterable, Hashable, Codable, Sendable {
        case uniform
        case individual
    }

    public struct CornerRadii: Hashable, Codable, Sendable {
        public var topLeft: Double
        public var topRight: Double
        public var bottomRight: Double
        public var bottomLeft: Double

        public init(topLeft: Double = 0, topRight: Double = 0, bottomRight: Double = 0, bottomLeft: Double = 0) {
            self.topLeft = topLeft
            self.topRight = topRight
            self.bottomRight = bottomRight
            self.bottomLeft = bottomLeft
        }

        public init(all value: Double) {
            self.init(topLeft: value, topRight: value, bottomRight: value, bottomLeft: value)
        }
    }

    public var cornerStyle: CornerStyle
    public var cornerMode: CornerMode
    public var cornerRadius: Double
    public var cornerRadii: CornerRadii
    public var cornerSmoothing: Double
    public var usesMaxCornerRadius: Bool
    /// Sketch serializes the point-corner algorithm separately from the
    /// numeric radii (`PointsRadiusBehaviour`: -1 disabled, 0 legacy,
    /// 1 rounded, 2 smooth). Keep the raw value on rectangles as well as
    /// paths; dropping it makes a rectangle impossible to round-trip.
    public var pointRadiusBehaviour: Int?
    /// Sketch stores the Boolean operand operation on Rectangle layers even
    /// when the layer has no custom PathData contour.
    public var booleanOperation: Int?
    /// Edited Sketch rectangles retain their Rectangle class while storing a
    /// custom node contour. Keep that contour alongside the rectangle
    /// attributes instead of downgrading the layer to a generic Path.
    public var customPath: PathData?

    public init(
        cornerStyle: CornerStyle = .rounded,
        cornerMode: CornerMode = .uniform,
        cornerRadius: Double = 0,
        cornerRadii: CornerRadii = .init(),
        cornerSmoothing: Double = 0.6,
        usesMaxCornerRadius: Bool = false,
        pointRadiusBehaviour: Int? = nil,
        booleanOperation: Int? = nil,
        customPath: PathData? = nil
    ) {
        self.cornerStyle = cornerStyle
        self.cornerMode = cornerMode
        self.cornerRadius = cornerRadius
        self.cornerRadii = cornerRadii
        self.cornerSmoothing = cornerSmoothing
        self.usesMaxCornerRadius = usesMaxCornerRadius
        self.pointRadiusBehaviour = pointRadiusBehaviour
        self.booleanOperation = booleanOperation
        self.customPath = customPath
    }

    private enum CodingKeys: String, CodingKey {
        case cornerStyle
        case cornerMode
        case cornerRadius
        case cornerRadii
        case cornerSmoothing
        case usesMaxCornerRadius
        case pointRadiusBehaviour
        case booleanOperation
        case customPath
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cornerStyle = try container.decodeIfPresent(CornerStyle.self, forKey: .cornerStyle) ?? .rounded
        cornerMode = try container.decodeIfPresent(CornerMode.self, forKey: .cornerMode) ?? .uniform
        cornerRadius = try container.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 0
        cornerRadii = try container.decodeIfPresent(CornerRadii.self, forKey: .cornerRadii) ?? .init()
        cornerSmoothing = try container.decodeIfPresent(Double.self, forKey: .cornerSmoothing) ?? 0.6
        usesMaxCornerRadius = try container.decodeIfPresent(Bool.self, forKey: .usesMaxCornerRadius) ?? false
        pointRadiusBehaviour = try container.decodeIfPresent(Int.self, forKey: .pointRadiusBehaviour)
        booleanOperation = try container.decodeIfPresent(Int.self, forKey: .booleanOperation)
        customPath = try container.decodeIfPresent(PathData.self, forKey: .customPath)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cornerStyle, forKey: .cornerStyle)
        try container.encode(cornerMode, forKey: .cornerMode)
        try container.encode(cornerRadius, forKey: .cornerRadius)
        try container.encode(cornerRadii, forKey: .cornerRadii)
        try container.encode(cornerSmoothing, forKey: .cornerSmoothing)
        try container.encode(usesMaxCornerRadius, forKey: .usesMaxCornerRadius)
        try container.encodeIfPresent(pointRadiusBehaviour, forKey: .pointRadiusBehaviour)
        try container.encodeIfPresent(booleanOperation, forKey: .booleanOperation)
        try container.encodeIfPresent(customPath, forKey: .customPath)
    }
}

public struct EllipseData: Hashable, Codable, Sendable {
    /// Sketch stores the Boolean operand operation on the Oval layer itself.
    /// Keep it on native ellipses so changing an operation in the layer tree
    /// follows the same path as rectangles and ShapePaths.
    public var booleanOperation: Int?

    public init(booleanOperation: Int? = nil) {
        self.booleanOperation = booleanOperation
    }
}

public struct PathContour: Hashable, Codable, Sendable {
    public var points: [PathPoint]

    public init(points: [PathPoint] = []) {
        self.points = points
    }
}

/// Sketch `Style.corners` data for a ShapePath. Unlike a rectangle, radii are
/// assigned to path points in source order and repeat when needed.
public struct PathCornerData: Hashable, Codable, Sendable {
    public var radii: [Double]
    /// Raw `Style.CornerStyle` value. Keeping the integer preserves values
    /// introduced by newer Sketch versions that are not yet rendered here.
    public var style: Int?
    public var smoothing: Double?
    public var concentric: Bool?
    /// Editor state for Sketch's "Toggle maximum corner radius" control.
    /// Sketch exposes this as a dynamic editing mode rather than a fixed
    /// serialized radius; the concrete point radii are refreshed when the
    /// path geometry changes.
    public var usesMaximumRadius: Bool?

    public init(radii: [Double] = [], style: Int? = nil, smoothing: Double? = nil, concentric: Bool? = nil, usesMaximumRadius: Bool? = nil) {
        self.radii = radii
        self.style = style
        self.smoothing = smoothing
        self.concentric = concentric
        self.usesMaximumRadius = usesMaximumRadius
    }
}

public struct PathData: Hashable, Codable, Sendable {
    public enum PathIntent: String, CaseIterable, Hashable, Codable, Sendable {
        case freeform
        case line
        case arrow
        case polygon
        case star
    }

    public var contours: [PathContour]
    public var isClosed: Bool
    public var intent: PathIntent
    public var polygonSides: Int
    /// Sketch style windingRule: 0 = non-zero, 1 = even-odd.
    /// Nil means the path was not imported from a compound Sketch shape.
    public var windingRule: Int?
    /// Sketch booleanOperation for the containing shape. The child values
    /// are stored in `contourBooleanOperations` in source order.
    public var booleanOperation: Int?
    public var contourBooleanOperations: [Int?]
    public var contourGroupIDs: [Int]
    public var contourWindingRules: [Int?]
    /// Sketch `shapePath.pointRadiusBehaviour`, stored on the layer rather
    /// than its individual curvePoint records.
    public var pointRadiusBehaviour: Int?
    /// Sketch's edited-vector marker. This preserves source identity even
    /// though it does not by itself change the rendered geometry.
    public var isEdited: Bool?
    /// Source corner semantics for ShapePath. Point-local values remain on
    /// `PathPoint` because older Sketch files serialize them there.
    public var corners: PathCornerData?

    public init(points: [PathPoint] = [], isClosed: Bool = false, intent: PathIntent = .freeform, polygonSides: Int = 6, windingRule: Int? = nil, booleanOperation: Int? = nil, contourBooleanOperations: [Int?] = [], contourGroupIDs: [Int] = [], contourWindingRules: [Int?] = [], pointRadiusBehaviour: Int? = nil, isEdited: Bool? = nil, corners: PathCornerData? = nil) {
        self.contours = [PathContour(points: points)]
        self.isClosed = isClosed
        self.intent = intent
        self.polygonSides = polygonSides
        self.windingRule = windingRule
        self.booleanOperation = booleanOperation
        self.contourBooleanOperations = contourBooleanOperations
        self.contourGroupIDs = contourGroupIDs
        self.contourWindingRules = contourWindingRules
        self.pointRadiusBehaviour = pointRadiusBehaviour
        self.isEdited = isEdited
        self.corners = corners
    }

    public init(contours: [PathContour], isClosed: Bool = false, intent: PathIntent = .freeform, polygonSides: Int = 6, windingRule: Int? = nil, booleanOperation: Int? = nil, contourBooleanOperations: [Int?] = [], contourGroupIDs: [Int] = [], contourWindingRules: [Int?] = [], pointRadiusBehaviour: Int? = nil, isEdited: Bool? = nil, corners: PathCornerData? = nil) {
        self.contours = contours
        self.isClosed = isClosed
        self.intent = intent
        self.polygonSides = polygonSides
        self.windingRule = windingRule
        self.booleanOperation = booleanOperation
        self.contourBooleanOperations = contourBooleanOperations
        self.contourGroupIDs = contourGroupIDs
        self.contourWindingRules = contourWindingRules
        self.pointRadiusBehaviour = pointRadiusBehaviour
        self.isEdited = isEdited
        self.corners = corners
    }

    public var points: [PathPoint] {
        get { contours.flatMap(\.points) }
        set {
            if contours.isEmpty {
                contours = [PathContour(points: newValue)]
            } else {
                contours[0] = PathContour(points: newValue)
            }
        }
    }

    public var bounds: Rect2D {
        let allPoints = contours.flatMap(\.points)
        guard let first = allPoints.first else { return .init() }
        var minX = first.position.x
        var minY = first.position.y
        var maxX = first.position.x
        var maxY = first.position.y
        for point in allPoints {
            minX = Swift.min(minX, point.position.x)
            minY = Swift.min(minY, point.position.y)
            maxX = Swift.max(maxX, point.position.x)
            maxY = Swift.max(maxY, point.position.y)
        }
        var width = maxX - minX
        var height = maxY - minY
        if isClosed == false {
            if width < 1 {
                width = 1
            }
            if height < 1 {
                height = 1
            }
        }
        return Rect2D(origin: .init(x: minX, y: minY), size: .init(width: width, height: height))
    }

    public var isEmpty: Bool {
        contours.allSatisfy { $0.points.isEmpty }
    }

    private enum CodingKeys: String, CodingKey {
        case contours
        case isClosed
        case intent
        case polygonSides
        case windingRule
        case booleanOperation
        case contourBooleanOperations
        case contourGroupIDs
        case contourWindingRules
        case pointRadiusBehaviour
        case isEdited
        case corners
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        contours = try container.decodeIfPresent([PathContour].self, forKey: .contours) ?? []
        isClosed = try container.decodeIfPresent(Bool.self, forKey: .isClosed) ?? false
        intent = try container.decodeIfPresent(PathIntent.self, forKey: .intent) ?? .freeform
        polygonSides = try container.decodeIfPresent(Int.self, forKey: .polygonSides) ?? 6
        windingRule = try container.decodeIfPresent(Int.self, forKey: .windingRule)
        booleanOperation = try container.decodeIfPresent(Int.self, forKey: .booleanOperation)
        contourBooleanOperations = try container.decodeIfPresent([Int?].self, forKey: .contourBooleanOperations) ?? []
        contourGroupIDs = try container.decodeIfPresent([Int].self, forKey: .contourGroupIDs) ?? []
        contourWindingRules = try container.decodeIfPresent([Int?].self, forKey: .contourWindingRules) ?? []
        pointRadiusBehaviour = try container.decodeIfPresent(Int.self, forKey: .pointRadiusBehaviour)
        isEdited = try container.decodeIfPresent(Bool.self, forKey: .isEdited)
        corners = try container.decodeIfPresent(PathCornerData.self, forKey: .corners)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(contours, forKey: .contours)
        try container.encode(isClosed, forKey: .isClosed)
        try container.encode(intent, forKey: .intent)
        try container.encode(polygonSides, forKey: .polygonSides)
        try container.encodeIfPresent(windingRule, forKey: .windingRule)
        try container.encodeIfPresent(booleanOperation, forKey: .booleanOperation)
        try container.encode(contourBooleanOperations, forKey: .contourBooleanOperations)
        try container.encode(contourGroupIDs, forKey: .contourGroupIDs)
        try container.encode(contourWindingRules, forKey: .contourWindingRules)
        try container.encodeIfPresent(pointRadiusBehaviour, forKey: .pointRadiusBehaviour)
        try container.encodeIfPresent(isEdited, forKey: .isEdited)
        try container.encodeIfPresent(corners, forKey: .corners)
    }
}

/// Sketch's non-destructive Boolean operation stored on a ShapePath.
/// -1 is the default additive path and is shown as "Add" in Sketch.
public enum SketchBooleanOperation: Int, CaseIterable, Codable, Hashable, Sendable {
    case add = -1
    case union = 0
    case subtract = 1
    case intersect = 2
    case exclude = 3

    public var displayName: String {
        switch self {
        case .add: return "Add"
        case .union: return "Union"
        case .subtract: return "Subtract Top"
        case .intersect: return "Intersect"
        case .exclude: return "Difference"
        }
    }
}

public struct TextFontFeature: Hashable, Codable, Sendable {
    /// Core Text feature type/selector pair persisted by Sketch font runs.
    public var typeIdentifier: Int
    public var selectorIdentifier: Int

    public init(typeIdentifier: Int, selectorIdentifier: Int) {
        self.typeIdentifier = typeIdentifier
        self.selectorIdentifier = selectorIdentifier
    }
}

public struct TextData: Hashable, Codable, Sendable {
    public struct ColorRun: Hashable, Codable, Sendable {
        public var location: Int
        public var length: Int
        public var color: ColorValue
        public var opacity: Double

        public init(location: Int, length: Int, color: ColorValue, opacity: Double = 1) {
            self.location = location
            self.length = length
            self.color = color
            self.opacity = opacity
        }
    }

    public var horizontalAlignment: TextHorizontalAlignment
    public var verticalAlignment: TextVerticalAlignment
    /// Sketch point text expands with its content unless the layer is a fixed
    /// text box. Preserve that distinction so renderers do not clip symbol
    /// overrides to the master layer's original frame.
    public var isFixedWidth: Bool
    public var content: String
    public var fontName: String
    public var fontSize: Double
    public var fontWeight: Double
    public var lineSpacing: Double
    /// Sketch paragraphStyle minimum/maximum line height.
    public var lineHeight: Double?
    /// Sketch's serialized visible glyph bounds inside the text frame.
    public var glyphBounds: Rect2D?
    /// Sketch lineSpacingBehaviour value, preserved for layout compatibility.
    public var lineSpacingBehaviour: Int?
    /// Additional character spacing stored by formats such as Sketch.
    public var kerning: Double
    /// OpenType/Core Text feature selectors retained from imported text runs.
    public var fontFeatures: [TextFontFeature]
    /// Raw Sketch text-transform attribute, preserved from the source file.
    public var textTransform: Int?
    /// Per-range colors from Sketch's attributedString runs.
    public var colorRuns: [ColorRun]

    public init(
        horizontalAlignment: TextHorizontalAlignment = .left,
        verticalAlignment: TextVerticalAlignment = .top,
        isFixedWidth: Bool = true,
        content: String = "",
        fontName: String = "SF Pro",
        fontSize: Double = 14,
        fontWeight: Double = 0,
        lineSpacing: Double = 0,
        lineHeight: Double? = nil,
        glyphBounds: Rect2D? = nil,
        lineSpacingBehaviour: Int? = nil,
        kerning: Double = 0,
        fontFeatures: [TextFontFeature] = [],
        textTransform: Int? = nil,
        colorRuns: [ColorRun] = []
    ) {
        self.horizontalAlignment = horizontalAlignment
        self.verticalAlignment = verticalAlignment
        self.isFixedWidth = isFixedWidth
        self.content = content
        self.fontName = fontName
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.lineSpacing = lineSpacing
        self.lineHeight = lineHeight
        self.glyphBounds = glyphBounds
        self.lineSpacingBehaviour = lineSpacingBehaviour
        self.kerning = kerning
        self.fontFeatures = fontFeatures
        self.textTransform = textTransform
        self.colorRuns = colorRuns
    }

    private enum CodingKeys: String, CodingKey {
        case horizontalAlignment
        case verticalAlignment
        case isFixedWidth
        case content
        case fontName
        case fontSize
        case fontWeight
        case lineSpacing
        case lineHeight
        case glyphBounds
        case lineSpacingBehaviour
        case kerning
        case fontFeatures
        case textTransform
        case colorRuns
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        horizontalAlignment = try container.decodeIfPresent(TextHorizontalAlignment.self, forKey: .horizontalAlignment) ?? .left
        verticalAlignment = try container.decodeIfPresent(TextVerticalAlignment.self, forKey: .verticalAlignment) ?? .top
        isFixedWidth = try container.decodeIfPresent(Bool.self, forKey: .isFixedWidth) ?? true
        content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        fontName = try container.decodeIfPresent(String.self, forKey: .fontName) ?? "SF Pro"
        fontSize = try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? 14
        fontWeight = try container.decodeIfPresent(Double.self, forKey: .fontWeight) ?? 0
        lineSpacing = try container.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? 0
        lineHeight = try container.decodeIfPresent(Double.self, forKey: .lineHeight)
        glyphBounds = try container.decodeIfPresent(Rect2D.self, forKey: .glyphBounds)
        lineSpacingBehaviour = try container.decodeIfPresent(Int.self, forKey: .lineSpacingBehaviour)
        kerning = try container.decodeIfPresent(Double.self, forKey: .kerning) ?? 0
        fontFeatures = try container.decodeIfPresent([TextFontFeature].self, forKey: .fontFeatures) ?? []
        textTransform = try container.decodeIfPresent(Int.self, forKey: .textTransform)
        colorRuns = try container.decodeIfPresent([ColorRun].self, forKey: .colorRuns) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(horizontalAlignment, forKey: .horizontalAlignment)
        try container.encode(verticalAlignment, forKey: .verticalAlignment)
        try container.encode(isFixedWidth, forKey: .isFixedWidth)
        try container.encode(content, forKey: .content)
        try container.encode(fontName, forKey: .fontName)
        try container.encode(fontSize, forKey: .fontSize)
        try container.encode(fontWeight, forKey: .fontWeight)
        try container.encode(lineSpacing, forKey: .lineSpacing)
        try container.encodeIfPresent(lineHeight, forKey: .lineHeight)
        try container.encodeIfPresent(glyphBounds, forKey: .glyphBounds)
        try container.encodeIfPresent(lineSpacingBehaviour, forKey: .lineSpacingBehaviour)
        try container.encode(kerning, forKey: .kerning)
        try container.encode(fontFeatures, forKey: .fontFeatures)
        try container.encodeIfPresent(textTransform, forKey: .textTransform)
        try container.encode(colorRuns, forKey: .colorRuns)
    }
}

public enum TextHorizontalAlignment: String, CaseIterable, Hashable, Codable, Sendable {
    case left
    case center
    case right
    case justified
}

public enum TextVerticalAlignment: String, CaseIterable, Hashable, Codable, Sendable {
    case top
    case middle
    case bottom
}

public extension TextHorizontalAlignment {
    var nsTextAlignment: NSTextAlignment {
        switch self {
        case .left:
            return .left
        case .center:
            return .center
        case .right:
            return .right
        case .justified:
            return .justified
        }
    }
}

public struct ImageData: Hashable, Codable, Sendable {
    public var assetID: AssetID?
    public var fileName: String?
    public var data: Data?
    public var contentMode: ImageContentMode
    public var flippedHorizontally: Bool
    public var flippedVertically: Bool
    public var adjustments: ImageAdjustments

    public init(
        assetID: AssetID? = nil,
        fileName: String? = nil,
        data: Data? = nil,
        contentMode: ImageContentMode = .fit,
        flippedHorizontally: Bool = false,
        flippedVertically: Bool = false,
        adjustments: ImageAdjustments = .init()
    ) {
        self.assetID = assetID
        self.fileName = fileName
        self.data = data
        self.contentMode = contentMode
        self.flippedHorizontally = flippedHorizontally
        self.flippedVertically = flippedVertically
        self.adjustments = adjustments
    }

    private enum CodingKeys: String, CodingKey {
        case assetID
        case fileName
        case data
        case contentMode
        case flippedHorizontally
        case flippedVertically
        case adjustments
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        assetID = try container.decodeIfPresent(AssetID.self, forKey: .assetID)
        fileName = try container.decodeIfPresent(String.self, forKey: .fileName)
        data = try container.decodeIfPresent(Data.self, forKey: .data)
        contentMode = try container.decodeIfPresent(ImageContentMode.self, forKey: .contentMode) ?? .fit
        flippedHorizontally = try container.decodeIfPresent(Bool.self, forKey: .flippedHorizontally) ?? false
        flippedVertically = try container.decodeIfPresent(Bool.self, forKey: .flippedVertically) ?? false
        adjustments = try container.decodeIfPresent(ImageAdjustments.self, forKey: .adjustments) ?? .init()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(assetID, forKey: .assetID)
        try container.encodeIfPresent(fileName, forKey: .fileName)
        try container.encodeIfPresent(data, forKey: .data)
        try container.encode(contentMode, forKey: .contentMode)
        try container.encode(flippedHorizontally, forKey: .flippedHorizontally)
        try container.encode(flippedVertically, forKey: .flippedVertically)
        try container.encode(adjustments, forKey: .adjustments)
    }
}

public struct GroupData: Hashable, Codable, Sendable {
    /// Sketch groups can carry appearance and clipping corners.
    public var cornerRadius: Double
    public var cornerStyle: RectangleData.CornerStyle
    public var cornerSmoothing: Double
    /// Preserved only for Sketch shape groups. The importer resolves the
    /// group's child semantics after the complete layer tree exists.
    public var isSketchShapeGroup: Bool
    /// Explicit source marker for Sketch symbol masters. This is separate
    /// from ordinary groups so navigation never relies on a name heuristic.
    public var isSymbolMaster: Bool
    public var symbolMasterID: String?
    public var sketchWindingRule: Int?
    public var sketchBooleanOperation: Int?

    public init(
        cornerRadius: Double = 0,
        cornerStyle: RectangleData.CornerStyle = .rounded,
        cornerSmoothing: Double = 0.6,
        isSketchShapeGroup: Bool = false,
        isSymbolMaster: Bool = false,
        symbolMasterID: String? = nil,
        sketchWindingRule: Int? = nil,
        sketchBooleanOperation: Int? = nil
    ) {
        self.cornerRadius = cornerRadius
        self.cornerStyle = cornerStyle
        self.cornerSmoothing = cornerSmoothing
        self.isSketchShapeGroup = isSketchShapeGroup
        self.isSymbolMaster = isSymbolMaster
        self.symbolMasterID = symbolMasterID
        self.sketchWindingRule = sketchWindingRule
        self.sketchBooleanOperation = sketchBooleanOperation
    }

    private enum CodingKeys: String, CodingKey {
        case cornerRadius
        case cornerStyle
        case cornerSmoothing
        case isSketchShapeGroup
        case isSymbolMaster
        case symbolMasterID
        case sketchWindingRule
        case sketchBooleanOperation
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cornerRadius = try container.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 0
        cornerStyle = try container.decodeIfPresent(RectangleData.CornerStyle.self, forKey: .cornerStyle) ?? .rounded
        cornerSmoothing = try container.decodeIfPresent(Double.self, forKey: .cornerSmoothing) ?? 0.6
        isSketchShapeGroup = try container.decodeIfPresent(Bool.self, forKey: .isSketchShapeGroup) ?? false
        isSymbolMaster = try container.decodeIfPresent(Bool.self, forKey: .isSymbolMaster) ?? false
        symbolMasterID = try container.decodeIfPresent(String.self, forKey: .symbolMasterID)
        sketchWindingRule = try container.decodeIfPresent(Int.self, forKey: .sketchWindingRule)
        sketchBooleanOperation = try container.decodeIfPresent(Int.self, forKey: .sketchBooleanOperation)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cornerRadius, forKey: .cornerRadius)
        try container.encode(cornerStyle, forKey: .cornerStyle)
        try container.encode(cornerSmoothing, forKey: .cornerSmoothing)
        try container.encode(isSketchShapeGroup, forKey: .isSketchShapeGroup)
        try container.encode(isSymbolMaster, forKey: .isSymbolMaster)
        try container.encodeIfPresent(symbolMasterID, forKey: .symbolMasterID)
        try container.encodeIfPresent(sketchWindingRule, forKey: .sketchWindingRule)
        try container.encodeIfPresent(sketchBooleanOperation, forKey: .sketchBooleanOperation)
    }
}

public struct SymbolOverrideData: Hashable, Codable, Sendable {
    public var overrideName: String
    public var valueDescription: String

    public init(overrideName: String, valueDescription: String) {
        self.overrideName = overrideName
        self.valueDescription = valueDescription
    }
}

public struct SymbolInstanceData: Hashable, Codable, Sendable {
    public var symbolID: String
    public var masterAvailable: Bool
    /// Non-nil when Sketch serialized the reference through foreignSymbols.
    /// The embedded master can still provide the instance preview, but it is
    /// not a local document master and must not be treated as one.
    public var sourceLibraryName: String?
    /// The serialized name of the referenced Sketch symbol master. Sketch
    /// displays this as the symbol instance title and derives its source path
    /// from the parent components of this name.
    public var masterName: String?
    public var cornerRadius: Double
    /// Symbol masters can carry the same continuous-corner settings as groups.
    /// Keep them on the instance rather than degrading the master to a plain rect.
    public var cornerStyle: RectangleData.CornerStyle
    public var cornerSmoothing: Double
    public var overrides: [SymbolOverrideData]
    /// Maps source component layer IDs to the freshly cloned instance layers.
    /// Keeping this mapping avoids applying an override by display name or
    /// geometry, both of which are ambiguous in real libraries.
    public var sourceNodeIDMap: [NodeID: NodeID]

    public init(
        symbolID: String,
        masterAvailable: Bool,
        sourceLibraryName: String? = nil,
        masterName: String? = nil,
        cornerRadius: Double = 0,
        cornerStyle: RectangleData.CornerStyle = .rounded,
        cornerSmoothing: Double = 0.6,
        overrides: [SymbolOverrideData] = [],
        sourceNodeIDMap: [NodeID: NodeID] = [:]
    ) {
        self.symbolID = symbolID
        self.masterAvailable = masterAvailable
        self.sourceLibraryName = sourceLibraryName
        self.masterName = masterName
        self.cornerRadius = cornerRadius
        self.cornerStyle = cornerStyle
        self.cornerSmoothing = cornerSmoothing
        self.overrides = overrides
        self.sourceNodeIDMap = sourceNodeIDMap
    }

    private enum CodingKeys: String, CodingKey {
        case symbolID
        case masterAvailable
        case sourceLibraryName
        case masterName
        case cornerRadius
        case cornerStyle
        case cornerSmoothing
        case overrides
        case sourceNodeIDMap
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        symbolID = try container.decodeIfPresent(String.self, forKey: .symbolID) ?? ""
        masterAvailable = try container.decodeIfPresent(Bool.self, forKey: .masterAvailable) ?? false
        sourceLibraryName = try container.decodeIfPresent(String.self, forKey: .sourceLibraryName)
        masterName = try container.decodeIfPresent(String.self, forKey: .masterName)
        cornerRadius = try container.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 0
        cornerStyle = try container.decodeIfPresent(RectangleData.CornerStyle.self, forKey: .cornerStyle) ?? .rounded
        cornerSmoothing = try container.decodeIfPresent(Double.self, forKey: .cornerSmoothing) ?? 0.6
        overrides = try container.decodeIfPresent([SymbolOverrideData].self, forKey: .overrides) ?? []
        sourceNodeIDMap = try container.decodeIfPresent([NodeID: NodeID].self, forKey: .sourceNodeIDMap) ?? [:]
    }
}

public struct SectionData: Hashable, Codable, Sendable {
    public init() {}
}

public struct SliceData: Hashable, Codable, Sendable {
    public init() {}
}

public enum ImageContentMode: String, CaseIterable, Hashable, Codable, Sendable {
    case fit
    case fill
    case crop
    case tile
}

public struct ImageAdjustments: Hashable, Codable, Sendable {
    public var brightness: Double
    public var contrast: Double
    public var saturation: Double
    public var exposure: Double
    public var temperature: Double
    public var tint: Double

    public init(
        brightness: Double = 0,
        contrast: Double = 1,
        saturation: Double = 1,
        exposure: Double = 0,
        temperature: Double = 6500,
        tint: Double = 0
    ) {
        self.brightness = brightness
        self.contrast = contrast
        self.saturation = saturation
        self.exposure = exposure
        self.temperature = temperature
        self.tint = tint
    }

    private enum CodingKeys: String, CodingKey {
        case brightness
        case contrast
        case saturation
        case exposure
        case temperature
        case tint
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        brightness = try container.decodeIfPresent(Double.self, forKey: .brightness) ?? 0
        contrast = try container.decodeIfPresent(Double.self, forKey: .contrast) ?? 1
        saturation = try container.decodeIfPresent(Double.self, forKey: .saturation) ?? 1
        exposure = try container.decodeIfPresent(Double.self, forKey: .exposure) ?? 0
        temperature = try container.decodeIfPresent(Double.self, forKey: .temperature) ?? 6500
        tint = try container.decodeIfPresent(Double.self, forKey: .tint) ?? 0
    }
}

public struct ArtboardData: Hashable, Codable, Sendable {
    public var backgroundColor: String
    public var backgroundEnabled: Bool
    public var clipsContent: Bool

    public init(
        backgroundColor: String = "#FFFFFF",
        backgroundEnabled: Bool = true,
        clipsContent: Bool = true
    ) {
        self.backgroundColor = backgroundColor
        self.backgroundEnabled = backgroundEnabled
        self.clipsContent = clipsContent
    }

    private enum CodingKeys: String, CodingKey {
        case backgroundColor
        case backgroundEnabled
        case clipsContent
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        backgroundColor = try container.decodeIfPresent(String.self, forKey: .backgroundColor) ?? "#FFFFFF"
        backgroundEnabled = try container.decodeIfPresent(Bool.self, forKey: .backgroundEnabled) ?? true
        clipsContent = try container.decodeIfPresent(Bool.self, forKey: .clipsContent) ?? true
    }
}

public struct PathPoint: Hashable, Codable, Sendable {
    public var id: UUID
    public var position: Point2D
    public var inHandle: Point2D?
    public var outHandle: Point2D?
    public var cornerRadius: Double?
    /// Raw Sketch curvePoint.cornerStyle. This remains point-local, unlike a
    /// Rectangle layer's style.corners selector.
    public var cornerStyle: Int?
    public var curveMode: Int?
    public var pointRadiusBehaviour: Int?

    public init(
        id: UUID = UUID(),
        position: Point2D = .init(),
        inHandle: Point2D? = nil,
        outHandle: Point2D? = nil,
        cornerRadius: Double? = nil,
        cornerStyle: Int? = nil,
        curveMode: Int? = nil,
        pointRadiusBehaviour: Int? = nil
    ) {
        self.id = id
        self.position = position
        self.inHandle = inHandle
        self.outHandle = outHandle
        self.cornerRadius = cornerRadius
        self.cornerStyle = cornerStyle
        self.curveMode = curveMode
        self.pointRadiusBehaviour = pointRadiusBehaviour
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case position
        case inHandle
        case outHandle
        case cornerRadius
        case cornerStyle
        case curveMode
        case pointRadiusBehaviour
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        position = try container.decodeIfPresent(Point2D.self, forKey: .position) ?? .init()
        inHandle = try container.decodeIfPresent(Point2D.self, forKey: .inHandle)
        outHandle = try container.decodeIfPresent(Point2D.self, forKey: .outHandle)
        cornerRadius = try container.decodeIfPresent(Double.self, forKey: .cornerRadius)
        cornerStyle = try container.decodeIfPresent(Int.self, forKey: .cornerStyle)
        curveMode = try container.decodeIfPresent(Int.self, forKey: .curveMode)
        pointRadiusBehaviour = try container.decodeIfPresent(Int.self, forKey: .pointRadiusBehaviour)
    }
}

public struct AssetID: Hashable, Codable, Sendable {
    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }
}

public struct NodePlacement: Hashable, Codable, Sendable {
    public var pageID: NodeID
    public var parentID: NodeID?
    public var index: Int

    public init(pageID: NodeID, parentID: NodeID?, index: Int) {
        self.pageID = pageID
        self.parentID = parentID
        self.index = index
    }
}

public struct StyleID: Hashable, Codable, Sendable {
    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }
}

public enum FillKind: String, CaseIterable, Hashable, Codable, Sendable {
    case solid
    case linearGradient
    case radialGradient
    case angularGradient
    case pattern
    case image
}

public enum PatternFillKind: String, CaseIterable, Hashable, Codable, Sendable {
    case checkerboard
    case stripes
    case dots
    case noise
}

public struct GradientStop: Hashable, Codable, Sendable {
    public var color: ColorValue
    public var colorVariableID: ColorVariableID?
    public var opacity: Double
    public var position: Double

    public init(
        color: ColorValue,
        colorVariableID: ColorVariableID? = nil,
        opacity: Double = 1,
        position: Double
    ) {
        self.color = color
        self.colorVariableID = colorVariableID
        self.opacity = opacity
        self.position = position
    }
}

public struct GradientFill: Hashable, Codable, Sendable {
    public var stops: [GradientStop]
    /// Sketch stores gradient geometry as normalized `from` and `to` points.
    /// Keep those coordinates rather than reducing them to an editor angle.
    public var fromX: Double
    public var fromY: Double
    public var toX: Double
    public var toY: Double
    /// Sketch's file-format spelling is `elipseLength`; its current API calls
    /// the equivalent radial-gradient value `aspectRatio`.
    public var ellipseLength: Double
    /// Sketch's current API name for `ellipseLength`. For radial gradients
    /// this is the length of the orthogonal ellipse axis divided by the
    /// `from`-to-`to` axis length.
    public var aspectRatio: Double {
        get { ellipseLength }
        set { ellipseLength = newValue }
    }
    // Legacy editor controls retained for documents created before the Sketch
    // geometry fields were introduced.
    public var angle: Double
    public var centerX: Double
    public var centerY: Double
    public var radius: Double

    public init(
        stops: [GradientStop] = [
            .init(color: .hex("#FFFFFF"), position: 0),
            .init(color: .hex("#0A84FF"), position: 1)
        ],
        fromX: Double = 0.5,
        fromY: Double = 0,
        toX: Double = 0.5,
        toY: Double = 1,
        ellipseLength: Double = 1,
        angle: Double = 0,
        centerX: Double = 0.5,
        centerY: Double = 0.5,
        radius: Double = 0.7
    ) {
        self.stops = stops
        self.fromX = fromX
        self.fromY = fromY
        self.toX = toX
        self.toY = toY
        self.ellipseLength = ellipseLength
        self.angle = angle
        self.centerX = centerX
        self.centerY = centerY
        self.radius = radius
    }

    private enum CodingKeys: String, CodingKey {
        case stops
        case fromX
        case fromY
        case toX
        case toY
        case ellipseLength
        case angle
        case centerX
        case centerY
        case radius
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stops = try container.decodeIfPresent([GradientStop].self, forKey: .stops) ?? []
        fromX = try container.decodeIfPresent(Double.self, forKey: .fromX) ?? 0.5
        fromY = try container.decodeIfPresent(Double.self, forKey: .fromY) ?? 0
        toX = try container.decodeIfPresent(Double.self, forKey: .toX) ?? 0.5
        toY = try container.decodeIfPresent(Double.self, forKey: .toY) ?? 1
        ellipseLength = try container.decodeIfPresent(Double.self, forKey: .ellipseLength) ?? 1
        angle = try container.decodeIfPresent(Double.self, forKey: .angle) ?? 0
        centerX = try container.decodeIfPresent(Double.self, forKey: .centerX) ?? 0.5
        centerY = try container.decodeIfPresent(Double.self, forKey: .centerY) ?? 0.5
        radius = try container.decodeIfPresent(Double.self, forKey: .radius) ?? 0.7
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(stops, forKey: .stops)
        try container.encode(fromX, forKey: .fromX)
        try container.encode(fromY, forKey: .fromY)
        try container.encode(toX, forKey: .toX)
        try container.encode(toY, forKey: .toY)
        try container.encode(ellipseLength, forKey: .ellipseLength)
        try container.encode(angle, forKey: .angle)
        try container.encode(centerX, forKey: .centerX)
        try container.encode(centerY, forKey: .centerY)
        try container.encode(radius, forKey: .radius)
    }
}

public struct PatternFill: Hashable, Codable, Sendable {
    public var kind: PatternFillKind
    public var foregroundColor: ColorValue
    public var backgroundColor: ColorValue
    public var foregroundOpacity: Double
    public var backgroundOpacity: Double
    public var scale: Double
    public var angle: Double
    /// Sketch pattern fills may carry an image reference instead of a
    /// procedural pattern. Keep the source payload on the fill so the Metal
    /// renderer can sample it without converting it into a color approximation.
    public var image: ImageData?
    /// Raw Sketch `patternFillType`. This remains optional because procedural
    /// editor patterns do not have a Sketch image-pattern mode.
    public var imagePatternFillType: Int?

    public init(
        kind: PatternFillKind = .checkerboard,
        foregroundColor: ColorValue = .hex("#111827"),
        backgroundColor: ColorValue = .hex("#FFFFFF"),
        foregroundOpacity: Double = 0.18,
        backgroundOpacity: Double = 1,
        scale: Double = 16,
        angle: Double = 0,
        image: ImageData? = nil,
        imagePatternFillType: Int? = nil
    ) {
        self.kind = kind
        self.foregroundColor = foregroundColor
        self.backgroundColor = backgroundColor
        self.foregroundOpacity = foregroundOpacity
        self.backgroundOpacity = backgroundOpacity
        self.scale = scale
        self.angle = angle
        self.image = image
        self.imagePatternFillType = imagePatternFillType
    }
}

public struct FillStyle: Hashable, Codable, Sendable {
    public var enabled: Bool
    public var kind: FillKind
    public var color: ColorValue
    /// A document-level color variable. `color` remains a local fallback so
    /// missing variables never make imported documents invisible.
    public var colorVariableID: ColorVariableID?
    public var opacity: Double
    public var blendMode: String
    public var gradient: GradientFill
    public var pattern: PatternFill

    public init(
        enabled: Bool = true,
        kind: FillKind = .solid,
        color: ColorValue = .rgba(1, 1, 1, 1),
        colorVariableID: ColorVariableID? = nil,
        opacity: Double = 1,
        blendMode: String = "normal",
        gradient: GradientFill = .init(),
        pattern: PatternFill = .init()
    ) {
        self.enabled = enabled
        self.kind = kind
        self.color = color
        self.colorVariableID = colorVariableID
        self.opacity = opacity
        self.blendMode = blendMode
        self.gradient = gradient
        self.pattern = pattern
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case kind
        case color
        case colorVariableID
        case opacity
        case blendMode
        case gradient
        case pattern
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        kind = try container.decodeIfPresent(FillKind.self, forKey: .kind) ?? .solid
        color = try container.decodeIfPresent(ColorValue.self, forKey: .color) ?? .rgba(1, 1, 1, 1)
        colorVariableID = try container.decodeIfPresent(ColorVariableID.self, forKey: .colorVariableID)
        opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        blendMode = try container.decodeIfPresent(String.self, forKey: .blendMode) ?? "normal"
        gradient = try container.decodeIfPresent(GradientFill.self, forKey: .gradient) ?? .init()
        pattern = try container.decodeIfPresent(PatternFill.self, forKey: .pattern) ?? .init()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(kind, forKey: .kind)
        try container.encode(color, forKey: .color)
        try container.encodeIfPresent(colorVariableID, forKey: .colorVariableID)
        try container.encode(opacity, forKey: .opacity)
        try container.encode(blendMode, forKey: .blendMode)
        try container.encode(gradient, forKey: .gradient)
        try container.encode(pattern, forKey: .pattern)
    }
}

public struct StrokeStyle: Hashable, Codable, Sendable {
    public var enabled: Bool
    public var color: ColorValue
    public var colorVariableID: ColorVariableID?
    /// Compositing mode from the border's own Sketch graphics context.
    public var blendMode: String
    public var gradient: GradientFill?
    public var opacity: Double
    public var width: Double
    public var position: StrokePosition
    public var lineCap: StrokeLineCap
    public var lineJoin: StrokeLineJoin
    /// Sketch `style.miterLimit`, in units of half the border width.
    public var miterLimit: Double
    public var startArrowhead: StrokeArrowheadStyle
    public var endArrowhead: StrokeArrowheadStyle
    public var dashLength: Double
    public var gapLength: Double
    public var gapMatchesDash: Bool
    public var centerDashOnCorners: Bool

    public enum StrokePosition: String, CaseIterable, Hashable, Codable, Sendable {
        case inside
        case center
        case outside
    }

    public enum StrokeLineCap: String, CaseIterable, Hashable, Codable, Sendable {
        case butt
        case round
        case square
    }

    public enum StrokeLineJoin: String, CaseIterable, Hashable, Codable, Sendable {
        case miter
        case round
        case bevel
    }

    public enum StrokeArrowheadStyle: String, CaseIterable, Hashable, Codable, Sendable {
        case none
        case openArrow
        case filledArrow
        case line
        case openCircle
        case filledCircle
        case openSquare
        case filledSquare
    }

    public init(
        enabled: Bool = true,
        color: ColorValue = .rgba(0, 0, 0, 1),
        colorVariableID: ColorVariableID? = nil,
        blendMode: String = "normal",
        gradient: GradientFill? = nil,
        opacity: Double = 1,
        width: Double = 1,
        position: StrokePosition = .center,
        lineCap: StrokeLineCap = .butt,
        lineJoin: StrokeLineJoin = .miter,
        miterLimit: Double = 10,
        startArrowhead: StrokeArrowheadStyle = .none,
        endArrowhead: StrokeArrowheadStyle = .none,
        dashLength: Double = 0,
        gapLength: Double = 0,
        gapMatchesDash: Bool = true,
        centerDashOnCorners: Bool = true
    ) {
        self.enabled = enabled
        self.color = color
        self.colorVariableID = colorVariableID
        self.blendMode = blendMode
        self.gradient = gradient
        self.opacity = opacity
        self.width = width
        self.position = position
        self.lineCap = lineCap
        self.lineJoin = lineJoin
        self.miterLimit = miterLimit
        self.startArrowhead = startArrowhead
        self.endArrowhead = endArrowhead
        self.dashLength = dashLength
        self.gapLength = gapLength
        self.gapMatchesDash = gapMatchesDash
        self.centerDashOnCorners = centerDashOnCorners
    }

    enum CodingKeys: String, CodingKey {
        case enabled
        case color
        case colorVariableID
        case blendMode
        case gradient
        case opacity
        case width
        case position
        case lineCap
        case lineJoin
        case miterLimit
        case startArrowhead
        case endArrowhead
        case dashLength
        case gapLength
        case gapMatchesDash
        case centerDashOnCorners
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        color = try container.decode(ColorValue.self, forKey: .color)
        colorVariableID = try container.decodeIfPresent(ColorVariableID.self, forKey: .colorVariableID)
        blendMode = try container.decodeIfPresent(String.self, forKey: .blendMode) ?? "normal"
        gradient = try container.decodeIfPresent(GradientFill.self, forKey: .gradient)
        opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        width = try container.decode(Double.self, forKey: .width)
        position = try container.decodeIfPresent(StrokePosition.self, forKey: .position) ?? .center
        lineCap = try container.decodeIfPresent(StrokeLineCap.self, forKey: .lineCap) ?? .butt
        lineJoin = try container.decodeIfPresent(StrokeLineJoin.self, forKey: .lineJoin) ?? .miter
        miterLimit = try container.decodeIfPresent(Double.self, forKey: .miterLimit) ?? 10
        startArrowhead = try container.decodeIfPresent(StrokeArrowheadStyle.self, forKey: .startArrowhead) ?? .none
        endArrowhead = try container.decodeIfPresent(StrokeArrowheadStyle.self, forKey: .endArrowhead) ?? .none
        dashLength = try container.decodeIfPresent(Double.self, forKey: .dashLength) ?? 0
        gapLength = try container.decodeIfPresent(Double.self, forKey: .gapLength) ?? 0
        gapMatchesDash = try container.decodeIfPresent(Bool.self, forKey: .gapMatchesDash) ?? true
        centerDashOnCorners = try container.decodeIfPresent(Bool.self, forKey: .centerDashOnCorners) ?? true
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(color, forKey: .color)
        try container.encodeIfPresent(colorVariableID, forKey: .colorVariableID)
        try container.encode(blendMode, forKey: .blendMode)
        try container.encodeIfPresent(gradient, forKey: .gradient)
        try container.encode(opacity, forKey: .opacity)
        try container.encode(width, forKey: .width)
        try container.encode(position, forKey: .position)
        try container.encode(lineCap, forKey: .lineCap)
        try container.encode(lineJoin, forKey: .lineJoin)
        try container.encode(miterLimit, forKey: .miterLimit)
        try container.encode(startArrowhead, forKey: .startArrowhead)
        try container.encode(endArrowhead, forKey: .endArrowhead)
        try container.encode(dashLength, forKey: .dashLength)
        try container.encode(gapLength, forKey: .gapLength)
        try container.encode(gapMatchesDash, forKey: .gapMatchesDash)
        try container.encode(centerDashOnCorners, forKey: .centerDashOnCorners)
    }
}

public extension StrokeStyle {
    static var defaultArtboardBorder: StrokeStyle {
        StrokeStyle(
            enabled: true,
            color: .hex("#D6D6D6"),
            opacity: 1,
            width: 1,
            position: .center
        )
    }
}

public struct EffectStyle: Hashable, Codable, Sendable {
    public enum Kind: String, CaseIterable, Hashable, Codable, Sendable {
        case shadow
        case innerShadow
        case glass
        case fade
        case layerBlur
        case backgroundBlur
        case motionBlur
        case zoomBlur
    }

    public var kind: Kind
    public var enabled: Bool
    public var color: ColorValue
    public var colorVariableID: ColorVariableID?
    public var opacity: Double
    public var offsetX: Double
    public var offsetY: Double
    public var blur: Double
    public var spread: Double
    /// Compositing mode from the effect's own graphics context.
    public var blendMode: String
    public var brightness: Double
    public var saturation: Double
    public var distortion: Double
    public var depth: Double
    public var chromaticAberration: Double
    public var hasSpecularHighlights: Bool

    public init(
        kind: Kind = .shadow,
        enabled: Bool = true,
        color: ColorValue = .hex("#000000"),
        colorVariableID: ColorVariableID? = nil,
        opacity: Double = 0.25,
        offsetX: Double = 0,
        offsetY: Double = 4,
        blur: Double = 8,
        spread: Double = 0,
        blendMode: String = "normal",
        brightness: Double = 1,
        saturation: Double = 1,
        distortion: Double = 0,
        depth: Double = 0,
        chromaticAberration: Double = 0,
        hasSpecularHighlights: Bool = false
    ) {
        self.kind = kind
        self.enabled = enabled
        self.color = color
        self.colorVariableID = colorVariableID
        self.opacity = opacity
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.blur = blur
        self.spread = spread
        self.blendMode = blendMode
        self.brightness = brightness
        self.saturation = saturation
        self.distortion = distortion
        self.depth = depth
        self.chromaticAberration = chromaticAberration
        self.hasSpecularHighlights = hasSpecularHighlights
    }

    enum CodingKeys: String, CodingKey {
        case kind
        case enabled
        case color
        case colorVariableID
        case opacity
        case offsetX
        case offsetY
        case blur
        case spread
        case blendMode
        case brightness
        case saturation
        case distortion
        case depth
        case chromaticAberration
        case hasSpecularHighlights
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decodeIfPresent(Kind.self, forKey: .kind) ?? .shadow
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        color = try container.decodeIfPresent(ColorValue.self, forKey: .color) ?? .hex("#000000")
        colorVariableID = try container.decodeIfPresent(ColorVariableID.self, forKey: .colorVariableID)
        opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.25
        offsetX = try container.decodeIfPresent(Double.self, forKey: .offsetX) ?? 0
        offsetY = try container.decodeIfPresent(Double.self, forKey: .offsetY) ?? 4
        blur = try container.decodeIfPresent(Double.self, forKey: .blur) ?? 8
        spread = try container.decodeIfPresent(Double.self, forKey: .spread) ?? 0
        blendMode = try container.decodeIfPresent(String.self, forKey: .blendMode) ?? "normal"
        brightness = try container.decodeIfPresent(Double.self, forKey: .brightness) ?? 1
        saturation = try container.decodeIfPresent(Double.self, forKey: .saturation) ?? 1
        distortion = try container.decodeIfPresent(Double.self, forKey: .distortion) ?? 0
        depth = try container.decodeIfPresent(Double.self, forKey: .depth) ?? 0
        chromaticAberration = try container.decodeIfPresent(Double.self, forKey: .chromaticAberration) ?? 0
        hasSpecularHighlights = try container.decodeIfPresent(Bool.self, forKey: .hasSpecularHighlights) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(color, forKey: .color)
        try container.encodeIfPresent(colorVariableID, forKey: .colorVariableID)
        try container.encode(opacity, forKey: .opacity)
        try container.encode(offsetX, forKey: .offsetX)
        try container.encode(offsetY, forKey: .offsetY)
        try container.encode(blur, forKey: .blur)
        try container.encode(spread, forKey: .spread)
        try container.encode(blendMode, forKey: .blendMode)
        try container.encode(brightness, forKey: .brightness)
        try container.encode(saturation, forKey: .saturation)
        try container.encode(distortion, forKey: .distortion)
        try container.encode(depth, forKey: .depth)
        try container.encode(chromaticAberration, forKey: .chromaticAberration)
        try container.encode(hasSpecularHighlights, forKey: .hasSpecularHighlights)
    }
}

public extension EffectStyle.Kind {
    var isBackdropEffect: Bool {
        switch self {
        case .glass, .backgroundBlur:
            return true
        case .shadow, .innerShadow, .fade, .layerBlur, .motionBlur, .zoomBlur:
            return false
        }
    }

    var isLayerImageEffect: Bool {
        switch self {
        case .fade, .layerBlur, .motionBlur, .zoomBlur:
            return true
        case .shadow, .innerShadow, .glass, .backgroundBlur:
            return false
        }
    }

    var isSketchEffect: Bool {
        switch self {
        case .glass, .fade, .layerBlur, .backgroundBlur, .motionBlur, .zoomBlur:
            return true
        case .shadow, .innerShadow:
            return false
        }
    }

    var isMetalRenderable: Bool {
        switch self {
        case .shadow, .innerShadow, .glass, .fade, .layerBlur, .backgroundBlur, .motionBlur, .zoomBlur:
            return true
        }
    }
}

public enum ColorValue: Hashable, Codable, Sendable {
    case rgba(Double, Double, Double, Double)
    case hex(String)
}
