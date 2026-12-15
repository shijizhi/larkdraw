import EditorCore

enum PinningLayoutEngine {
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
        if node.children.isEmpty {
            let originalBounds = node.bounds
            applyFitSizing(to: &node)
            return node.bounds == originalBounds
                ? []
                : [SetNodeBoundsCommand(nodeID: node.id, bounds: originalBounds)]
        }

        guard node.stackLayout == nil else {
            return reflow(nodes: &node.children)
        }

        let parentBounds = node.bounds.normalized
        let originalChildBounds = node.children.map(\.bounds)
        var inverses: [any EditorCommand] = []

        for index in node.children.indices {
            applyRelativeSizing(to: &node.children[index], within: parentBounds)
            applyPinning(to: &node.children[index], within: parentBounds)
        }

        for (child, oldBounds) in zip(node.children, originalChildBounds) where child.bounds != oldBounds {
            inverses.append(SetNodeBoundsCommand(nodeID: child.id, bounds: oldBounds))
        }

        for index in node.children.indices {
            inverses.append(contentsOf: reflow(node: &node.children[index]))
        }

        let originalBounds = node.bounds
        applyFitSizing(to: &node)
        if node.bounds != originalBounds {
            inverses.append(SetNodeBoundsCommand(nodeID: node.id, bounds: originalBounds))
        }

        return inverses
    }

    private static func applyRelativeSizing(to child: inout DesignNode, within parentBounds: Rect2D) {
        if child.layoutWidthSizing == .relative {
            let factor = child.layoutWidthRelative ?? relativeFactor(childSize: child.bounds.size.width, parentSize: parentBounds.size.width)
            if let factor {
                child.bounds.size.width = max(parentBounds.size.width * factor, 0)
            }
        }

        if child.layoutHeightSizing == .relative {
            let factor = child.layoutHeightRelative ?? relativeFactor(childSize: child.bounds.size.height, parentSize: parentBounds.size.height)
            if let factor {
                child.bounds.size.height = max(parentBounds.size.height * factor, 0)
            }
        }
    }

    private static func relativeFactor(childSize: Double, parentSize: Double) -> Double? {
        guard parentSize > 0 else { return nil }
        return childSize / parentSize
    }

    static func applyFitSizing(to node: inout DesignNode) {
        guard node.layoutWidthSizing == .fit || node.layoutHeightSizing == .fit else { return }

        if node.children.isEmpty,
           case .text(let text) = node.nodePayload {
            let widthConstraint = node.layoutWidthSizing == .fit ? nil : node.bounds.size.width
            guard let contentSize = TextLayoutSizing.contentSize(
                for: text,
                constrainedWidth: widthConstraint
            ) else { return }

            let oldSize = node.bounds.size
            let newWidth = node.layoutWidthSizing == .fit ? contentSize.width : oldSize.width
            let newHeight = node.layoutHeightSizing == .fit ? contentSize.height : oldSize.height
            let deltaWidth = newWidth - oldSize.width
            let deltaHeight = newHeight - oldSize.height
            let originX: Double
            switch text.horizontalAlignment {
            case .center:
                originX = node.bounds.origin.x - deltaWidth * 0.5
            case .right:
                originX = node.bounds.origin.x - deltaWidth
            case .left, .justified:
                originX = node.bounds.origin.x
            }
            let originY: Double
            switch text.verticalAlignment {
            case .middle:
                originY = node.bounds.origin.y - deltaHeight * 0.5
            case .bottom:
                originY = node.bounds.origin.y - deltaHeight
            case .top:
                originY = node.bounds.origin.y
            }
            node.bounds = Rect2D(
                origin: Point2D(x: originX, y: originY),
                size: Size2D(width: max(newWidth, 0), height: max(newHeight, 0))
            )
            return
        }

        guard let contentBounds = contentBounds(for: node) else { return }
        if node.layoutWidthSizing == .fit {
            node.bounds.size.width = contentBounds.size.width
        }
        if node.layoutHeightSizing == .fit {
            node.bounds.size.height = contentBounds.size.height
        }
    }

    private static func contentBounds(for node: DesignNode) -> Rect2D? {
        let childBounds = node.children.compactMap { child -> Rect2D? in
            contentBounds(for: child) ?? (child.children.isEmpty ? child.bounds : nil)
        }
        guard let first = childBounds.first else { return nil }
        return childBounds.dropFirst().reduce(first) { $0.union($1) }
    }

    private static func applyPinning(to child: inout DesignNode, within parentBounds: Rect2D) {
        guard let pinning = child.pinning else { return }

        let parent = parentBounds.normalized
        let current = child.bounds.normalized
        var origin = current.origin
        var size = current.size

        if pinning.left && pinning.right && child.layoutWidthSizing != .fit {
                let leading = pinning.leadingInset ?? (current.minX - parent.minX)
                let trailing = pinning.trailingInset ?? (parent.maxX - current.maxX)
                origin.x = parent.minX + leading
                size.width = max(parent.size.width - leading - trailing, 0)
        } else if pinning.left {
                origin.x = parent.minX + (pinning.leadingInset ?? (current.minX - parent.minX))
        } else if pinning.right {
                origin.x = parent.maxX - (pinning.trailingInset ?? (parent.maxX - current.maxX)) - size.width
        } else if let relative = pinning.horizontalRelative {
                origin.x = parent.minX + parent.size.width * relative - size.width * 0.5
        }

        if pinning.top && pinning.bottom && child.layoutHeightSizing != .fit {
                let top = pinning.topInset ?? (current.minY - parent.minY)
                let bottom = pinning.bottomInset ?? (parent.maxY - current.maxY)
                origin.y = parent.minY + top
                size.height = max(parent.size.height - top - bottom, 0)
        } else if pinning.top {
                origin.y = parent.minY + (pinning.topInset ?? (current.minY - parent.minY))
        } else if pinning.bottom {
                origin.y = parent.maxY - (pinning.bottomInset ?? (parent.maxY - current.maxY)) - size.height
        } else if let relative = pinning.verticalRelative {
                origin.y = parent.minY + parent.size.height * relative - size.height * 0.5
        }

        child.bounds = Rect2D(origin: origin, size: size)
    }
}
