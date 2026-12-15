import Foundation
import ImageIO
import CoreText

public enum SVGExportError: LocalizedError, Equatable {
    case unsupported(String)
    case emptyGeometry

    public var errorDescription: String? {
        switch self {
        case .unsupported(let feature): return "SVG 导出暂不支持：\(feature)。"
        case .emptyGeometry: return "所选图层没有可导出的几何内容。"
        }
    }
}

/// Serializes the editor's vector geometry without rasterizing canvas pixels.
/// Geometry uses the same flattened contours as the Metal renderer.
public enum SVGExporter {
    public static func export(_ node: RenderNode, ancestors: [RenderNode] = [], embeddedFonts: [EmbeddedFontResource] = []) throws -> Data {
        let fonts = SVGTextOutliner.descriptors(embeddedFonts)
        var geometry = GeometryCache()
        var elements: [String] = []
        var bounds: Rect2D?
        var parent = Matrix.identity
        var opacity = 1.0
        for ancestor in ancestors {
            guard ancestor.visibility else { throw SVGExportError.emptyGeometry }
            guard !ancestor.isMask, !ancestor.effects.contains(where: \.enabled), ancestor.blendMode.lowercased() == "normal" else {
                throw SVGExportError.unsupported("父级蒙版、效果或混合模式")
            }
            parent = parent.followed(by: .local(ancestor))
            opacity *= ancestor.opacity
        }
        try append(node, parent: parent, fonts: fonts, cache: &geometry, elements: &elements, bounds: &bounds)
        guard let bounds, bounds.size.width > 0, bounds.size.height > 0 else { throw SVGExportError.emptyGeometry }
        let viewBox = "\(number(bounds.minX)) \(number(bounds.minY)) \(number(bounds.size.width)) \(number(bounds.size.height))"
        let xml = """
        <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="\(number(bounds.size.width))" height="\(number(bounds.size.height))" viewBox="\(viewBox)">
        <g opacity="\(number(opacity))">
        \(elements.joined(separator: "\n"))
        </g>
        </svg>
        """
        return Data(xml.utf8)
    }

    private struct Matrix {
        var a = 1.0, b = 0.0, c = 0.0, d = 1.0, tx = 0.0, ty = 0.0
        static let identity = Matrix()
        func point(_ p: Point2D) -> Point2D { .init(x: a * p.x + c * p.y + tx, y: b * p.x + d * p.y + ty) }
        func followed(by n: Matrix) -> Matrix {
            Matrix(a: a*n.a+c*n.b, b: b*n.a+d*n.b, c: a*n.c+c*n.d, d: b*n.c+d*n.d,
                   tx: a*n.tx+c*n.ty+tx, ty: b*n.tx+d*n.ty+ty)
        }
        static func local(_ node: RenderNode) -> Matrix {
            let angle = -node.transform.rotation * .pi / 180
            let co = cos(angle), si = sin(angle), sx = node.transform.scale.width, sy = node.transform.scale.height
            let a = co*sx, b = si*sy, c = -si*sx, d = co*sy, center = node.bounds
            let x = center.origin.x + center.size.width / 2, y = center.origin.y + center.size.height / 2
            return Matrix(a: a, b: b, c: c, d: d, tx: x-a*x-c*y, ty: y-b*x-d*y)
        }
    }

    private static func append(_ node: RenderNode, parent: Matrix, fonts: [String: CTFontDescriptor], cache: inout GeometryCache, elements: inout [String], bounds: inout Rect2D?) throws {
        guard node.visibility else { return }
        guard !node.isMask else { throw SVGExportError.unsupported("蒙版") }
        guard !node.effects.contains(where: \.enabled) else { throw SVGExportError.unsupported("图层效果") }
        guard node.blendMode.lowercased() == "normal" else { throw SVGExportError.unsupported("混合模式 \(node.blendMode)") }
        let world = parent.followed(by: .local(node))
        elements.append("<g opacity=\"\(number(node.opacity))\">")
        switch node.nodePayload {
        case .text(let text):
            try appendText(node, text: text, fonts: fonts, world: world, elements: &elements, bounds: &bounds)
            for child in node.children {
                try append(child, parent: world, fonts: fonts, cache: &cache, elements: &elements, bounds: &bounds)
            }
            elements.append("</g>")
            return
        case .image(let image):
            try appendImageNode(node, image: image, world: world, elements: &elements, bounds: &bounds)
            for child in node.children {
                try append(child, parent: world, fonts: fonts, cache: &cache, elements: &elements, bounds: &bounds)
            }
            elements.append("</g>")
            return
        case .symbolInstance: throw SVGExportError.unsupported("符号实例")
        default: break
        }
        let paintedShapeGroup: Bool
        if case .group(let group) = node.nodePayload, group.isSketchShapeGroup {
            paintedShapeGroup = node.fills.contains(where: \.enabled) || node.strokes.contains(where: \.enabled)
            if paintedShapeGroup {
                func containsOpenPath(_ child: RenderNode) -> Bool {
                    guard child.visibility else { return false }
                    if case .path(let path) = child.nodePayload, !path.isClosed { return true }
                    return child.children.contains(where: containsOpenPath)
                }
                guard !node.children.contains(where: containsOpenPath) else { throw SVGExportError.unsupported("包含开放路径的形状组合") }
            }
        } else { paintedShapeGroup = false }
        for fill in node.fills where fill.enabled {
            guard [.solid, .linearGradient, .radialGradient, .image].contains(fill.kind) || (fill.kind == .pattern && fill.pattern.image != nil) else { throw SVGExportError.unsupported("\(fill.kind.rawValue)填充") }
            guard fill.blendMode.lowercased() == "normal" else { throw SVGExportError.unsupported("填充混合模式") }
        }
        for stroke in node.strokes where stroke.enabled {
            guard stroke.width.isFinite, stroke.width >= 0, stroke.miterLimit.isFinite, stroke.miterLimit >= 0 else {
                throw SVGExportError.unsupported("无效描边参数")
            }
            guard stroke.gradient == nil else { throw SVGExportError.unsupported("渐变描边") }
            guard stroke.position == .center else { throw SVGExportError.unsupported("内部/外部描边") }
            guard stroke.startArrowhead == .none, stroke.endArrowhead == .none else { throw SVGExportError.unsupported("描边箭头") }
            guard stroke.blendMode.lowercased() == "normal" else { throw SVGExportError.unsupported("描边混合模式") }
            guard stroke.dashLength == 0, stroke.gapLength == 0 else { throw SVGExportError.unsupported("虚线描边") }
        }

        let isContainer: Bool
        if case .group = node.nodePayload { isContainer = true } else if case .artboard = node.nodePayload { isContainer = true } else if case .section = node.nodePayload { isContainer = true } else { isContainer = false }
        if !isContainer || paintedShapeGroup {
            let fillMeshes = node.fills.contains(where: \.enabled) ? cache.mesh(for: node, fill: true) : GeometryMesh()
            let strokeMesh = node.strokes.contains(where: \.enabled) ? cache.mesh(for: node) : GeometryMesh()
            // GeometryBuilder has already resolved Boolean operands and each
            // contour collection's winding rule. Paint its complete vector
            // region once, including holes, rather than filling contours alone.
            if !fillMeshes.triangles.isEmpty {
                let triangles = fillMeshes.triangles.map { triangle in
                    GeometryTriangle(a: world.point(triangle.a), b: world.point(triangle.b), c: world.point(triangle.c))
                }
                guard triangles.flatMap({ [$0.a, $0.b, $0.c] }).allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else {
                    throw SVGExportError.unsupported("非有限几何坐标")
                }
                let extent = boundsOf(triangles.flatMap { [$0.a, $0.b, $0.c] })
                bounds = bounds.map { $0.union(extent) } ?? extent
                let d = trianglePathData(triangles)
                for fill in node.fills where fill.enabled {
                    let paint = try fillPaint(fill, node: node, world: world, elements: &elements)
                    elements.append("<path d=\"\(d)\" fill=\"\(paint.color)\" fill-opacity=\"\(number(paint.opacity))\" fill-rule=\"nonzero\"/>")
                }
            }
            for contour in strokeMesh.contours {
                let points = contour.map(world.point)
                guard points.count >= 2 else { continue }
                guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { throw SVGExportError.unsupported("非有限几何坐标") }
                let d = pathData(points, closed: strokeMesh.isClosed)
                for stroke in node.strokes where stroke.enabled {
                    let scaleX = hypot(world.a, world.b), scaleY = hypot(world.c, world.d)
                    guard abs(scaleX - scaleY) < 0.00001 || (stroke.lineCap == .butt && stroke.lineJoin == .miter) else {
                        throw SVGExportError.unsupported("非等比缩放下的圆角/方形端点或连接描边")
                    }
                    // Metal's polyline strip transforms the centerline first,
                    // then computes its normal using the unscaled style width.
                    let width = max(stroke.width, 0)
                    guard width > 0 else { continue }
                    let expanded = strokeBounds(points, closed: strokeMesh.isClosed, stroke: stroke)
                    bounds = bounds.map { $0.union(expanded) } ?? expanded
                    elements.append("<path d=\"\(d)\" fill=\"none\" stroke=\"\(color(stroke.color))\" stroke-opacity=\"\(number(stroke.opacity * colorAlpha(stroke.color)))\" stroke-width=\"\(number(width))\" stroke-linecap=\"\(stroke.lineCap.rawValue)\" stroke-linejoin=\"\(stroke.lineJoin.rawValue)\" stroke-miterlimit=\"\(number(stroke.miterLimit))\"/>")
                }
            }
        }
        if !paintedShapeGroup {
            let children = node.stackLayering == .firstOnTop ? Array(node.children.reversed()) : node.children
            for child in children {
                try append(child, parent: world, fonts: fonts, cache: &cache, elements: &elements, bounds: &bounds)
            }
        }
        elements.append("</g>")
    }

    /// SVG user-space paint servers retain local gradient geometry before the
    /// full node/ancestor affine transform, including nonuniform scaling.
    private static func fillPaint(_ fill: FillStyle, node: RenderNode, world: Matrix, elements: inout [String]) throws -> (color: String, opacity: Double) {
        if fill.kind == .solid { return (color(fill.color), fill.opacity * colorAlpha(fill.color)) }
        if fill.kind == .image || fill.kind == .pattern {
            return try imageFillPaint(fill, node: node, world: world, elements: &elements)
        }
        let gradient = fill.gradient
        guard !gradient.stops.isEmpty else { throw SVGExportError.unsupported("空渐变色标") }
        let values = [gradient.fromX, gradient.fromY, gradient.toX, gradient.toY, gradient.ellipseLength]
        guard values.allSatisfy(\.isFinite), gradient.stops.allSatisfy({ $0.position.isFinite && $0.opacity.isFinite }) else {
            throw SVGExportError.unsupported("非有限渐变参数")
        }
        let start = Point2D(x: node.bounds.minX + gradient.fromX * node.bounds.size.width,
                            y: node.bounds.minY + gradient.fromY * node.bounds.size.height)
        let end = Point2D(x: node.bounds.minX + gradient.toX * node.bounds.size.width,
                          y: node.bounds.minY + gradient.toY * node.bounds.size.height)
        let dx = end.x - start.x, dy = end.y - start.y
        guard hypot(dx, dy) > 0.0001 else { throw SVGExportError.unsupported("零长度渐变轴") }
        let id = "paint\(elements.count)"
        // Stable sorting retains the order of coincident stops (hard edges).
        let stops = gradient.stops.enumerated().sorted {
            $0.element.position == $1.element.position ? $0.offset < $1.offset : $0.element.position < $1.element.position
        }.map { item in
            let stop = item.element
            return "<stop offset=\"\(number(stop.position.clamped(to: 0...1)))\" stop-color=\"\(color(stop.color))\" stop-opacity=\"\(number(stop.opacity * colorAlpha(stop.color)))\"/>"
        }.joined()
        let definition: String
        if fill.kind == .linearGradient {
            definition = "<linearGradient id=\"\(id)\" gradientUnits=\"userSpaceOnUse\" x1=\"\(number(start.x))\" y1=\"\(number(start.y))\" x2=\"\(number(end.x))\" y2=\"\(number(end.y))\" gradientTransform=\"\(matrixString(world))\" color-interpolation=\"sRGB\">\(stops)</linearGradient>"
        } else {
            guard gradient.aspectRatio > 0 else { throw SVGExportError.unsupported("非正径向渐变轴比") }
            // A unit circle maps to the from→to major axis and its perpendicular
            // scaled by the serialized aspect ratio, then through the layer.
            let ellipse = Matrix(a: dx, b: dy, c: -dy * gradient.aspectRatio,
                                 d: dx * gradient.aspectRatio, tx: start.x, ty: start.y)
            definition = "<radialGradient id=\"\(id)\" gradientUnits=\"userSpaceOnUse\" cx=\"0\" cy=\"0\" r=\"1\" gradientTransform=\"\(matrixString(world.followed(by: ellipse)))\" color-interpolation=\"sRGB\">\(stops)</radialGradient>"
        }
        elements.append("<defs>\(definition)</defs>")
        return ("url(#\(id))", fill.opacity)
    }

    /// Reads source metadata only. The SVG embeds the original encoded bytes;
    /// no canvas pixels or source bitmap pixels are rasterized here.
    private static func embeddedImage(_ image: ImageData) throws -> (uri: String, width: Double, height: Double) {
        guard image.adjustments == ImageAdjustments() else { throw SVGExportError.unsupported("图片颜色调整") }
        guard let data = image.data, !data.isEmpty else { throw SVGExportError.unsupported("缺失图片数据") }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.doubleValue > 0, height.doubleValue > 0 else { throw SVGExportError.unsupported("无效图片数据") }
        guard CGImageSourceGetCount(source) == 1 else { throw SVGExportError.unsupported("多帧图片") }
        guard (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1 == 1 else {
            throw SVGExportError.unsupported("带 EXIF 方向的图片")
        }
        let mime: String
        switch type {
        case "public.png": mime = "image/png"
        case "public.jpeg": mime = "image/jpeg"
        default: throw SVGExportError.unsupported("图片编码 \(type)")
        }
        return ("data:\(mime);base64,\(data.base64EncodedString())", width.doubleValue, height.doubleValue)
    }

    private static func appendImageNode(_ node: RenderNode, image: ImageData, world: Matrix, elements: inout [String], bounds: inout Rect2D?) throws {
        guard image.contentMode != .tile else { throw SVGExportError.unsupported("图片图层平铺模式") }
        guard !node.strokes.contains(where: \.enabled) else { throw SVGExportError.unsupported("图片图层描边") }
        let fills = node.fills.filter(\.enabled)
        guard fills.count <= 1, fills.allSatisfy({ $0.kind == .solid && $0.blendMode.lowercased() == "normal" }) else {
            throw SVGExportError.unsupported("图片图层复合填充")
        }
        let source = try embeddedImage(image)
        let rect = node.bounds.normalized
        let id = "bitmap\(elements.count)"
        let clipping = pathData([.init(x: rect.minX, y: rect.minY), .init(x: rect.maxX, y: rect.minY),
                                 .init(x: rect.maxX, y: rect.maxY), .init(x: rect.minX, y: rect.maxY)], closed: true)
        var filter = ""
        if let tint = fills.first {
            let rgb = Int(color(tint.color).dropFirst(), radix: 16) ?? 0
            let r = Double((rgb >> 16) & 255) / 255, g = Double((rgb >> 8) & 255) / 255, b = Double(rgb & 255) / 255
            let alpha = tint.opacity * colorAlpha(tint.color)
            elements.append("<defs><filter id=\"\(id)Tint\" color-interpolation-filters=\"sRGB\"><feColorMatrix type=\"matrix\" values=\"0 0 0 0 \(number(r)) 0 0 0 0 \(number(g)) 0 0 0 0 \(number(b)) 0 0 0 \(number(alpha)) 0\"/></filter></defs>")
            filter = " filter=\"url(#\(id)Tint)\""
        }
        let flip = Matrix(a: image.flippedHorizontally ? -1 : 1, d: image.flippedVertically ? -1 : 1,
                          tx: image.flippedHorizontally ? rect.minX + rect.maxX : 0,
                          ty: image.flippedVertically ? rect.minY + rect.maxY : 0)
        let aspect = image.contentMode == .fit ? "xMidYMid meet" : "xMidYMid slice"
        elements.append("<g transform=\"\(matrixString(world))\"><defs><clipPath id=\"\(id)Clip\" clipPathUnits=\"userSpaceOnUse\"><path d=\"\(clipping)\"/></clipPath></defs><g clip-path=\"url(#\(id)Clip)\"><image x=\"\(number(rect.minX))\" y=\"\(number(rect.minY))\" width=\"\(number(rect.size.width))\" height=\"\(number(rect.size.height))\" preserveAspectRatio=\"\(aspect)\" transform=\"\(matrixString(flip))\" xlink:href=\"\(source.uri)\"\(filter)/></g></g>")
        let points = [Point2D(x: rect.minX,y: rect.minY), .init(x: rect.maxX,y: rect.minY),
                      .init(x: rect.maxX,y: rect.maxY), .init(x: rect.minX,y: rect.maxY)].map(world.point)
        let extent = boundsOf(points)
        bounds = bounds.map { $0.union(extent) } ?? extent
    }

    private static func imageFillPaint(_ fill: FillStyle, node: RenderNode, world: Matrix, elements: inout [String]) throws -> (color: String, opacity: Double) {
        guard let image = fill.pattern.image else { throw SVGExportError.unsupported("缺失图片填充数据") }
        guard !image.flippedHorizontally, !image.flippedVertically, fill.pattern.angle == 0 else {
            throw SVGExportError.unsupported("图片填充翻转或旋转")
        }
        let source = try embeddedImage(image)
        let rect = node.bounds.normalized
        let mode = fill.pattern.imagePatternFillType ?? 2
        guard [0, 1, 2].contains(mode) else { throw SVGExportError.unsupported("图片填充模式 \(mode)") }
        guard fill.pattern.scale.isFinite, fill.pattern.scale > 0 else { throw SVGExportError.unsupported("无效图片平铺比例") }
        let width = mode == 0 ? source.width * fill.pattern.scale : rect.size.width
        let height = mode == 0 ? source.height * fill.pattern.scale : rect.size.height
        let id = "imagePaint\(elements.count)"
        let aspect = mode == 1 ? "xMidYMid slice" : "none"
        elements.append("<defs><pattern id=\"\(id)\" patternUnits=\"userSpaceOnUse\" patternContentUnits=\"userSpaceOnUse\" x=\"\(number(rect.minX))\" y=\"\(number(rect.minY))\" width=\"\(number(width))\" height=\"\(number(height))\" patternTransform=\"\(matrixString(world))\" viewBox=\"0 0 \(number(width)) \(number(height))\" overflow=\"hidden\"><image x=\"0\" y=\"0\" width=\"\(number(width))\" height=\"\(number(height))\" preserveAspectRatio=\"\(aspect)\" xlink:href=\"\(source.uri)\"/></pattern></defs>")
        let coverage = fill.gradient.stops.isEmpty ? 1 : fill.gradient.stops.reduce(0) { $0 + $1.opacity.clamped(to: 0...1) } / Double(fill.gradient.stops.count)
        return ("url(#\(id))", fill.opacity * coverage)
    }

    private static func appendText(_ node: RenderNode, text: TextData, fonts: [String: CTFontDescriptor], world: Matrix, elements: inout [String], bounds: inout Rect2D?) throws {
        let fills = node.fills.filter(\.enabled)
        guard fills.count <= 1, fills.allSatisfy({ $0.kind == .solid && $0.blendMode.lowercased() == "normal" }), !node.strokes.contains(where: \.enabled) else {
            throw SVGExportError.unsupported("文字复合填充、渐变或描边")
        }
        let layout = try SVGTextOutliner.layout(text: text, bounds: node.bounds, fill: fills.first, fonts: fonts)
        let rect = layout.clipRect
        let corners = [Point2D(x: rect.minX, y: rect.minY), .init(x: rect.maxX, y: rect.minY),
                       .init(x: rect.maxX, y: rect.maxY), .init(x: rect.minX, y: rect.maxY)]
        let id = "text\(elements.count)"
        elements.append("<g transform=\"\(matrixString(world))\"><defs><clipPath id=\"\(id)Clip\" clipPathUnits=\"userSpaceOnUse\"><path d=\"\(pathData(corners, closed: true))\"/></clipPath></defs><g clip-path=\"url(#\(id)Clip)\">")
        for glyph in layout.glyphs {
            elements.append("<path d=\"\(pathData(glyph.path))\" fill=\"\(color(glyph.color))\" fill-opacity=\"\(number(glyph.opacity))\" fill-rule=\"nonzero\"/>")
        }
        elements.append("</g></g>")
        let extent = boundsOf(corners.map(world.point))
        bounds = bounds.map { $0.union(extent) } ?? extent
    }

    private static func pathData(_ path: CGPath) -> String {
        var commands: [String] = []
        func point(_ p: CGPoint) -> String { "\(number(p.x)) \(number(p.y))" }
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint: commands.append("M " + point(e.points[0]))
            case .addLineToPoint: commands.append("L " + point(e.points[0]))
            case .addQuadCurveToPoint: commands.append("Q " + point(e.points[0]) + " " + point(e.points[1]))
            case .addCurveToPoint: commands.append("C " + point(e.points[0]) + " " + point(e.points[1]) + " " + point(e.points[2]))
            case .closeSubpath: commands.append("Z")
            @unknown default: break
            }
        }
        return commands.joined(separator: " ")
    }

    private static func matrixString(_ m: Matrix) -> String {
        "matrix(\(number(m.a)) \(number(m.b)) \(number(m.c)) \(number(m.d)) \(number(m.tx)) \(number(m.ty)))"
    }

    private static func trianglePathData(_ triangles: [GeometryTriangle]) -> String {
        triangles.map { triangle in
            let cross = (triangle.b.x - triangle.a.x) * (triangle.c.y - triangle.a.y)
                - (triangle.b.y - triangle.a.y) * (triangle.c.x - triangle.a.x)
            // One consistent winding makes overlaps a union, never an
            // accidental cancellation. No geometry is inferred from a bitmap.
            let points = cross >= 0 ? [triangle.a, triangle.b, triangle.c] : [triangle.a, triangle.c, triangle.b]
            return pathData(points, closed: true)
        }.joined(separator: " ")
    }

    private static func strokeBounds(_ points: [Point2D], closed: Bool, stroke: StrokeStyle) -> Rect2D {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: points[0].x, y: points[0].y))
        for point in points.dropFirst() { path.addLine(to: CGPoint(x: point.x, y: point.y)) }
        if closed { path.closeSubpath() }
        let cap: CGLineCap = stroke.lineCap == .round ? .round : (stroke.lineCap == .square ? .square : .butt)
        let join: CGLineJoin = stroke.lineJoin == .round ? .round : (stroke.lineJoin == .bevel ? .bevel : .miter)
        // Bounds of vector stroke geometry include acute miters and diagonal
        // square caps. Expanding the centerline AABB by half-width can crop them.
        let box = path.copy(strokingWithWidth: stroke.width, lineCap: cap, lineJoin: join, miterLimit: stroke.miterLimit).boundingBoxOfPath
        return Rect2D(origin: .init(x: box.minX, y: box.minY), size: .init(width: box.width, height: box.height))
    }

    private static func boundsOf(_ points: [Point2D]) -> Rect2D {
        let xs = points.map(\.x), ys = points.map(\.y)
        return Rect2D(origin: .init(x: xs.min() ?? 0, y: ys.min() ?? 0), size: .init(width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0)))
    }

    private static func pathData(_ points: [Point2D], closed: Bool) -> String {
        guard let first = points.first else { return "" }
        return "M \(number(first.x)) \(number(first.y)) " + points.dropFirst().map { "L \(number($0.x)) \(number($0.y))" }.joined(separator: " ") + (closed ? " Z" : "")
    }

    private static func number(_ value: Double) -> String { String(format: "%.5f", value == 0 ? 0 : value) }
    private static func color(_ value: ColorValue) -> String {
        switch value {
        case .hex(let raw):
            let hex = raw.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
            if hex.count == 3 { return "#" + hex.map { String(repeating: String($0), count: 2) }.joined() }
            return "#" + String(hex.prefix(6))
        case .rgba(let r, let g, let b, _):
            return String(format: "#%02X%02X%02X", Int((r.clamped(to: 0...1) * 255).rounded()), Int((g.clamped(to: 0...1) * 255).rounded()), Int((b.clamped(to: 0...1) * 255).rounded()))
        }
    }

    private static func colorAlpha(_ value: ColorValue) -> Double {
        if case .rgba(_, _, _, let alpha) = value { return alpha.clamped(to: 0...1) }
        return 1
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double { min(max(self, range.lowerBound), range.upperBound) }
}
