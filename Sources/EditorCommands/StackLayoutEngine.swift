import EditorCore

enum StackLayoutEngine {
    static func reflow(document: inout DesignDocument) -> [any EditorCommand] {
        var inverses: [any EditorCommand] = []
        for pageIndex in document.pages.indices {
            inverses.append(contentsOf: reflow(nodes: &document.pages[pageIndex].rootLayers))
        }
        return inverses
    }

    private static func reflow(nodes: inout [DesignNode]) -> [any EditorCommand] {
        var inverses: [any EditorCommand] = []
        for index in nodes.indices {
            inverses.append(contentsOf: reflow(node: &nodes[index]))
        }
        return inverses
    }

    private static func reflow(node: inout DesignNode) -> [any EditorCommand] {
        guard let layout = node.stackLayout, node.children.isEmpty == false else {
            return reflow(nodes: &node.children)
        }

        let originalBounds = node.bounds
        let originalChildBounds = node.children.map(\.bounds)
        apply(layout: layout, to: &node)

        var inverses: [any EditorCommand] = []
        for (child, oldBounds) in zip(node.children, originalChildBounds) where child.bounds != oldBounds {
            inverses.append(SetNodeBoundsCommand(nodeID: child.id, bounds: oldBounds))
        }
        if node.bounds != originalBounds {
            inverses.append(SetNodeBoundsCommand(nodeID: node.id, bounds: originalBounds))
        }
        for index in node.children.indices {
            inverses.append(contentsOf: reflow(node: &node.children[index]))
        }
        return inverses
    }

    private static func apply(layout: StackLayoutData, to node: inout DesignNode) {
        // A stack measures its children before distributing space. Text Fit
        // must therefore be resolved first, otherwise the stack lays out the
        // serialized (possibly stale) text frame and only fixes the child
        // after the parent has already positioned it.
        for index in node.children.indices {
            PinningLayoutEngine.applyFitSizing(to: &node.children[index])
        }
        let origin = node.bounds.origin
        let width = max(node.bounds.size.width, 0)
        let height = max(node.bounds.size.height, 0)
        let innerWidth = max(width - layout.padding.leading - layout.padding.trailing, 0)
        let innerHeight = max(height - layout.padding.top - layout.padding.bottom, 0)
        let availableMain = layout.axis == .vertical ? innerHeight : innerWidth
        let availableCross = layout.axis == .vertical ? innerWidth : innerHeight

        struct Item {
            let index: Int
            let main: Double
            let cross: Double
        }

        let items: [Item] = node.children.indices.compactMap { index in
            let child = node.children[index]
            guard child.visibility || child.preservesSpaceWhenHidden,
                  child.ignoresStackLayout == false else { return nil }
            let size = layoutFootprint(of: child, includeBorders: layout.includeBorders)
            return Item(
                index: index,
                main: layout.axis == .vertical ? size.height : size.width,
                cross: layout.axis == .vertical ? size.width : size.height
            )
        }

        // Build lines/columns before distributing space. Wrap is only meaningful
        // when the cross-axis boundary is known (the current container size).
        var lines: [[Item]] = []
        for item in items {
            let shouldWrap = layout.wrap && !lines.isEmpty &&
                ((layout.axis == .horizontal && layout.widthSizing != .fit) ||
                 (layout.axis == .vertical && layout.heightSizing != .fit)) &&
                (lines[lines.count - 1].reduce(0) { $0 + $1.main } +
                    layout.spacing * Double(lines[lines.count - 1].count) + item.main > availableMain)
            if shouldWrap {
                lines.append([item])
            } else if lines.isEmpty {
                lines = [[item]]
            } else {
                lines[lines.count - 1].append(item)
            }
        }

        var lineCrossCursor = layout.axis == .vertical ? origin.x + layout.padding.leading : origin.y + layout.padding.top
        var maxCrossUsed = 0.0
        var totalMainUsed = 0.0
        for (lineIndex, line) in lines.enumerated() {
            let flexibleItems = line.filter { item in
                let child = node.children[item.index]
                let sizing = layout.axis == .vertical ? child.layoutHeightSizing : child.layoutWidthSizing
                return sizing == .fill || sizing == .relative
            }
            let fixedMain = line.reduce(0) { total, item in
                let child = node.children[item.index]
                let sizing = layout.axis == .vertical ? child.layoutHeightSizing : child.layoutWidthSizing
                return total + (sizing == .fill || sizing == .relative ? 0 : item.main)
            }
            let baseSpacing = layout.spacing * Double(max(line.count - 1, 0))
            let fillCount = line.reduce(0) { count, item in
                let child = node.children[item.index]
                let sizing = layout.axis == .vertical ? child.layoutHeightSizing : child.layoutWidthSizing
                return count + (sizing == .fill ? 1 : 0)
            }
            let relativeWeight = flexibleItems.reduce(0) { total, item in
                let child = node.children[item.index]
                let sizing = layout.axis == .vertical ? child.layoutHeightSizing : child.layoutWidthSizing
                let relative = layout.axis == .vertical ? child.layoutHeightRelative : child.layoutWidthRelative
                return total + (sizing == .relative ? max(relative ?? 0, 0) : 0)
            }
            let flexibleWeight = Double(fillCount) + relativeWeight
            let remaining = max(availableMain - fixedMain - baseSpacing, 0)
            let fillSize = fillCount > 0 ? remaining / max(flexibleWeight, 1) : 0
            let lineMain = flexibleItems.isEmpty ? fixedMain + baseSpacing : availableMain
            let freeAfterFill = max(availableMain - lineMain, 0)
            let gap: Double
            switch layout.distribution {
            case .spaceBetween where line.count > 1 && flexibleItems.isEmpty:
                gap = layout.spacing + freeAfterFill / Double(line.count - 1)
            case .spaceEvenly where flexibleItems.isEmpty:
                gap = layout.spacing + freeAfterFill / Double(line.count + 1)
            case .spaceAround where flexibleItems.isEmpty:
                gap = layout.spacing + freeAfterFill / Double(max(line.count, 1))
            default:
                gap = layout.spacing
            }
            let start: Double
            switch layout.distribution {
            case .center where flexibleItems.isEmpty: start = freeAfterFill * 0.5
            case .end where flexibleItems.isEmpty: start = freeAfterFill
            case .spaceEvenly where flexibleItems.isEmpty: start = gap - layout.spacing
            case .spaceAround where flexibleItems.isEmpty: start = (gap - layout.spacing) * 0.5
            default: start = 0
            }

            var cursor = (layout.axis == .vertical ? origin.y + layout.padding.top : origin.x + layout.padding.leading) + start
            var consumed = 0.0
            var lineCross = 0.0
            for item in line {
                var child = node.children[item.index]
                let sizing = layout.axis == .vertical ? child.layoutHeightSizing : child.layoutWidthSizing
                let relativeValue = layout.axis == .vertical ? child.layoutHeightRelative : child.layoutWidthRelative
                let relative = max(relativeValue ?? 0, 0)
                let rawMain: Double
                switch sizing {
                case .fill:
                    rawMain = fillSize
                case .relative where relativeWeight > 0:
                    rawMain = remaining * relative / max(flexibleWeight, 1)
                default:
                    rawMain = item.main
                }
                let main = constrainedMainSize(
                    rawMain,
                    for: child,
                    axis: layout.axis
                )
                let crossSizing = layout.axis == .vertical ? child.layoutWidthSizing : child.layoutHeightSizing
                let alignment = child.stackAlignmentOverride ?? layout.crossAlignment
                let cross = alignment == .stretch || crossSizing == .fill ? availableCross : item.cross
                let crossOffset = crossAxisOffset(
                    available: availableCross,
                    size: cross,
                    alignment: alignment
                )
                if layout.axis == .vertical {
                    child.bounds = Rect2D(
                        origin: .init(x: lineCrossCursor + crossOffset, y: cursor),
                        size: .init(width: cross, height: main)
                    )
                } else {
                    child.bounds = Rect2D(
                        origin: .init(x: cursor, y: lineCrossCursor + crossOffset),
                        size: .init(width: main, height: cross)
                    )
                }
                node.children[item.index] = child
                cursor += main + gap
                consumed += main
                lineCross = max(lineCross, cross)
            }
            consumed += gap * Double(max(line.count - 1, 0))
            totalMainUsed = max(totalMainUsed, consumed)
            if lineIndex > 0 { maxCrossUsed += layout.spacing }
            maxCrossUsed += lineCross
            if layout.wrap {
                lineCrossCursor += lineCross + layout.spacing
            }
        }

        if layout.axis == .vertical {
            if layout.widthSizing == .fit { node.bounds.size.width = layout.padding.leading + maxCrossUsed + layout.padding.trailing }
            if layout.heightSizing == .fit { node.bounds.size.height = layout.padding.top + totalMainUsed + layout.padding.bottom }
        } else {
            if layout.widthSizing == .fit { node.bounds.size.width = layout.padding.leading + totalMainUsed + layout.padding.trailing }
            if layout.heightSizing == .fit { node.bounds.size.height = layout.padding.top + maxCrossUsed + layout.padding.bottom }
        }
    }

    private static func crossAxisOffset(available: Double, size: Double, alignment: StackAlignment) -> Double {
        switch alignment {
        case .start, .stretch: return 0
        case .center: return max((available - size) * 0.5, 0)
        case .end: return max(available - size, 0)
        }
    }

    private static func layoutFootprint(of node: DesignNode, includeBorders: Bool) -> Size2D {
        guard includeBorders else { return node.bounds.size }
        let border = node.strokes
            .filter { $0.enabled && $0.position != .inside }
            .reduce(0) { $0 + max($1.width, 0) }
        return .init(
            width: node.bounds.size.width + border,
            height: node.bounds.size.height + border
        )
    }

    private static func constrainedMainSize(_ size: Double, for node: DesignNode, axis: StackAxis) -> Double {
        let minimum = axis == .vertical ? node.layoutMinHeight : node.layoutMinWidth
        let maximum = axis == .vertical ? node.layoutMaxHeight : node.layoutMaxWidth
        let lowerBound = max(minimum ?? 0, 0)
        let upperBound = max(maximum ?? .greatestFiniteMagnitude, lowerBound)
        return min(max(size, lowerBound), upperBound)
    }

    private static func crossAxisOrigin(
        containerOrigin: Double,
        containerSize: Double,
        childSize: Double,
        innerSize: Double,
        leadingInset: Double,
        trailingInset: Double,
        alignment: StackAlignment
    ) -> Double {
        switch alignment {
        case .start:
            return containerOrigin + leadingInset
        case .center:
            return containerOrigin + leadingInset + max((innerSize - childSize) * 0.5, 0)
        case .end:
            return containerOrigin + max(containerSize - trailingInset - childSize, leadingInset)
        case .stretch:
            return containerOrigin + leadingInset
        }
    }
}
