import AppKit
import CoreText
import Foundation

/// Immutable vector preparation for SVG export only. No CGContext, text bitmap,
/// drawable sampling, or canvas rendering is involved.
enum SVGTextOutliner {
    struct Glyph {
        var path: CGPath
        var color: ColorValue
        var opacity: Double
    }
    struct Layout {
        var clipRect: Rect2D
        var glyphs: [Glyph]
    }

    static func descriptors(_ resources: [EmbeddedFontResource]) -> [String: CTFontDescriptor] {
        var result: [String: CTFontDescriptor] = [:]
        for resource in resources {
            guard let descriptors = CTFontManagerCreateFontDescriptorsFromData(resource.data as CFData) as? [CTFontDescriptor] else { continue }
            for descriptor in descriptors {
                if let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String { result[name] = descriptor }
            }
        }
        return result
    }

    static func layout(text: TextData, bounds: Rect2D, fill: FillStyle?, fonts: [String: CTFontDescriptor]) throws -> Layout {
        let bounds = bounds.normalized
        guard [bounds.minX, bounds.minY, bounds.size.width, bounds.size.height, text.fontSize,
               text.lineSpacing, text.kerning, text.lineHeight ?? 0].allSatisfy(\.isFinite) else {
            throw SVGExportError.unsupported("非有限文字参数")
        }
        let content: String
        switch text.textTransform {
        case 1: content = text.content.uppercased()
        case 2: content = text.content.lowercased()
        default: content = text.content
        }
        let fontSize = CGFloat(max(text.fontSize, 1))
        let font: NSFont
        if let descriptor = fonts[text.fontName] {
            font = NSFont(descriptor: descriptor, size: fontSize) ?? NSFont.systemFont(ofSize: fontSize)
        } else {
            font = NSFont(name: text.fontName, size: fontSize) ?? NSFont.systemFont(ofSize: fontSize)
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = text.horizontalAlignment.nsTextAlignment
        paragraph.baseWritingDirection = .leftToRight
        paragraph.lineSpacing = text.lineSpacing
        if let height = text.lineHeight {
            paragraph.minimumLineHeight = height
            paragraph.maximumLineHeight = height
        }
        paragraph.lineBreakMode = text.isFixedWidth ? .byWordWrapping : .byClipping
        let baseColor = nsColor(fill?.color ?? .rgba(0, 0, 0, 1), opacity: fill?.opacity ?? 1)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: baseColor, .paragraphStyle: paragraph, .kern: text.kerning
        ]
        if !text.fontFeatures.isEmpty {
            attributes[.init(rawValue: kCTFontFeatureSettingsAttribute as String)] = text.fontFeatures.map {
                [kCTFontFeatureTypeIdentifierKey as String: $0.typeIdentifier,
                 kCTFontFeatureSelectorIdentifierKey as String: $0.selectorIdentifier]
            }
        }
        let attributed = NSMutableAttributedString(string: content.isEmpty ? " " : content, attributes: attributes)
        for run in text.colorRuns {
            let start = min(max(run.location, 0), attributed.length)
            let length = min(max(run.length, 0), attributed.length - start)
            if length > 0 {
                attributed.addAttribute(.foregroundColor, value: nsColor(run.color, opacity: run.opacity), range: NSRange(location: start, length: length))
            }
        }
        let usesFrame = text.isFixedWidth || content.contains("\n")
        let line = CTLineCreateWithAttributedString(attributed)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let width: CGFloat
        if text.isFixedWidth {
            width = max(1, ceil(bounds.size.width))
        } else if content.contains("\n") {
            let widths = content.split(separator: "\n", omittingEmptySubsequences: false).map {
                CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: String($0), attributes: attributes)), nil, nil, nil)
            }
            width = max(1, ceil(max(bounds.size.width, widths.max() ?? 0)))
        } else {
            let advance = CTLineGetTypographicBounds(line, nil, nil, nil)
            let visible = max(ink.maxX, advance) - min(ink.minX, 0)
            let serializedRight = text.glyphBounds.map { $0.maxX } ?? 0
            width = max(1, ceil(max(bounds.size.width, visible, serializedRight)))
        }
        let height = max(1, ceil(bounds.size.height))
        let destinationWidth = text.isFixedWidth ? bounds.size.width : max(bounds.size.width, width)
        let destinationX: Double
        switch text.horizontalAlignment {
        case .center: destinationX = bounds.minX + (bounds.size.width - destinationWidth) / 2
        case .right: destinationX = bounds.maxX - destinationWidth
        default: destinationX = bounds.minX
        }
        let destination = Rect2D(origin: .init(x: destinationX, y: bounds.minY), size: .init(width: destinationWidth, height: bounds.size.height))
        var lines: [(CTLine, CGPoint)] = []
        let frameTop: CGFloat
        if usesFrame {
            let setter = CTFramesetterCreateWithAttributedString(attributed)
            let suggested = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: attributed.length), nil,
                                                                        CGSize(width: width, height: .greatestFiniteMagnitude), nil)
            let minimumHeight = max(fontSize + text.lineSpacing, text.lineHeight ?? 0)
            let explicitHeight = minimumHeight * CGFloat(max(content.split(separator: "\n", omittingEmptySubsequences: false).count, 1))
            let frameHeight = min(max(max(ceil(suggested.height), ceil(explicitHeight)), 1), height)
            let originY: CGFloat
            switch text.verticalAlignment {
            case .top: originY = 0
            case .middle: originY = (height - frameHeight) / 2
            case .bottom: originY = height - frameHeight
            }
            let inset = max(text.glyphBounds?.minY ?? 0, 0)
            let path = CGPath(rect: CGRect(x: 0, y: -inset, width: width, height: frameHeight + inset), transform: nil)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: attributed.length), path, nil)
            let frameLines = CTFrameGetLines(frame) as! [CTLine]
            var origins = [CGPoint](repeating: .zero, count: frameLines.count)
            if !origins.isEmpty { CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins) }
            lines = zip(frameLines, origins).map { ($0.0, CGPoint(x: $0.1.x + path.boundingBoxOfPath.minX, y: $0.1.y + path.boundingBoxOfPath.minY)) }
            frameTop = originY + frameHeight
        } else {
            let advance = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let x: CGFloat
            switch text.horizontalAlignment {
            case .left:
                if let glyphBounds = text.glyphBounds {
                    x = min(max(glyphBounds.minX - ink.minX, 0), max(width - ink.maxX, 0))
                } else { x = 0 }
            case .center: x = max((width - advance) / 2, 0)
            case .right: x = max(width - advance, 0)
            case .justified: x = 0
            }
            // Same baseline anchoring as the existing 1× text layout. This
            // padding is a layout input; no raster target is created here.
            let minimumBaseline = 1 - ink.minY
            let maximumBaseline = max(minimumBaseline, height - 1 - ink.maxY)
            var baseline: CGFloat
            switch text.verticalAlignment {
            case .top: baseline = maximumBaseline
            case .middle: baseline = min(max((height - ink.minY - ink.maxY) / 2, minimumBaseline), maximumBaseline)
            case .bottom: baseline = minimumBaseline
            }
            if let glyphBounds = text.glyphBounds {
                baseline = min(max(height - (glyphBounds.minY + glyphBounds.size.height / 2) - (ink.minY + ink.maxY) / 2, minimumBaseline), maximumBaseline)
            }
            lines = [(line, CGPoint(x: x, y: baseline))]
            frameTop = height
        }
        var glyphs: [Glyph] = []
        for (line, origin) in lines {
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let attrs = CTRunGetAttributes(run) as NSDictionary
                guard let rawFont = attrs[kCTFontAttributeName] else { throw SVGExportError.unsupported("缺失字形字体") }
                let runFont = rawFont as! CTFont
                guard !CTFontGetSymbolicTraits(runFont).contains(.traitColorGlyphs) else { throw SVGExportError.unsupported("彩色字形轮廓") }
                let paint = (attrs[NSAttributedString.Key.foregroundColor.rawValue] as? NSColor ?? baseColor).usingColorSpace(.sRGB) ?? baseColor
                let count = CTRunGetGlyphCount(run)
                var runGlyphs = [CGGlyph](repeating: 0, count: count)
                var positions = [CGPoint](repeating: .zero, count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &runGlyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
                let matrix = CTRunGetTextMatrix(run)
                for index in 0..<count {
                    guard let path = CTFontCreatePathForGlyph(runFont, runGlyphs[index], nil) else {
                        var glyph = runGlyphs[index]
                        let ink = CTFontGetBoundingRectsForGlyphs(runFont, .default, &glyph, nil, 1)
                        if ink.isEmpty { continue }
                        throw SVGExportError.unsupported("无法提取字形轮廓")
                    }
                    if path.isEmpty { continue }
                    let sx = destinationWidth / width, sy = bounds.size.height / height
                    var transform = CGAffineTransform(a: matrix.a * sx, b: -matrix.b * sy,
                                                      c: matrix.c * sx, d: -matrix.d * sy,
                                                      tx: destinationX + (origin.x + positions[index].x + matrix.tx) * sx,
                                                      ty: bounds.minY + (frameTop - origin.y - positions[index].y - matrix.ty) * sy)
                    guard let outline = path.copy(using: &transform) else { throw SVGExportError.unsupported("无效字形变换") }
                    glyphs.append(Glyph(path: outline, color: .rgba(paint.redComponent, paint.greenComponent, paint.blueComponent, 1), opacity: paint.alphaComponent))
                }
            }
        }
        return Layout(clipRect: destination, glyphs: glyphs)
    }

    private static func nsColor(_ value: ColorValue, opacity: Double) -> NSColor {
        switch value {
        case .rgba(let r, let g, let b, let a): return NSColor(srgbRed: r, green: g, blue: b, alpha: a * opacity)
        case .hex(let raw):
            var hex = raw.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
            if hex.count == 3 { hex = hex.map { String(repeating: String($0), count: 2) }.joined() }
            let rgb = UInt64(hex.prefix(6), radix: 16) ?? 0
            return NSColor(srgbRed: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255, alpha: opacity)
        }
    }
}
