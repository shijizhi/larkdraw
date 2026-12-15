@testable import EditorCore
import CoreText
import Foundation
import Testing

private let textBounds = Rect2D(origin: .init(x: 10, y: 20), size: .init(width: 70, height: 100))

@Test func svgTextOutlinesPreserveWrappingAndVerticalAlignment() throws {
    var text = TextData(content: "AAA AAA AAA", fontName: "Helvetica", fontSize: 20)
    let top = try SVGTextOutliner.layout(text: text, bounds: textBounds, fill: nil, fonts: [:])
    #expect(top.glyphs.count == 9)
    let rows = Set(top.glyphs.map { Int($0.path.boundingBoxOfPath.minY.rounded()) })
    #expect(rows.count >= 3)
    text.verticalAlignment = .bottom
    let bottom = try SVGTextOutliner.layout(text: text, bounds: textBounds, fill: nil, fonts: [:])
    #expect(bottom.glyphs.count == top.glyphs.count)
    #expect(bottom.glyphs[0].path.boundingBoxOfPath.minY > top.glyphs[0].path.boundingBoxOfPath.minY)
    #expect(bottom.clipRect == textBounds)
}

@Test func svgTextOutlinesPreserveRunColorAlphaAndUppercaseTransform() throws {
    let fill = FillStyle(color: .rgba(1, 0, 0, 0.5), opacity: 0.8)
    var text = TextData(isFixedWidth: false, content: "ab", fontName: "Helvetica", fontSize: 20,
                        textTransform: 1, colorRuns: [.init(location: 1, length: 1, color: .rgba(0, 0, 1, 0.6), opacity: 0.5)])
    let transformed = try SVGTextOutliner.layout(text: text, bounds: textBounds, fill: fill, fonts: [:])
    text.textTransform = nil
    text.content = "AB"
    let explicit = try SVGTextOutliner.layout(text: text, bounds: textBounds, fill: fill, fonts: [:])
    #expect(transformed.glyphs.count == 2)
    #expect(transformed.glyphs.map(\.path) == explicit.glyphs.map(\.path))
    #expect(abs(transformed.glyphs[0].opacity - 0.4) < 0.00001)
    #expect(abs(transformed.glyphs[1].opacity - 0.3) < 0.00001)
    #expect(transformed.glyphs[0].color == .rgba(1, 0, 0, 1))
    #expect(transformed.glyphs[1].color == .rgba(0, 0, 1, 1))
}

@Test func svgTextExportContainsGlyphCurvesInsteadOfRasterOrFontReferences() throws {
    let node = RenderNode(id: .init(), name: "Text", bounds: textBounds,
                          transform: .init(), visibility: true, locked: false, opacity: 0.5,
                          fills: [.init(color: .hex("#123456"))], strokes: [], effects: [],
                          nodePayload: .text(.init(isFixedWidth: false, content: "OB", fontName: "Helvetica", fontSize: 20)))
    let svg = String(decoding: try SVGExporter.export(node), as: UTF8.self)
    #expect(svg.contains(" C ") || svg.contains(" Q "))
    #expect(svg.contains("fill-rule=\"nonzero\""))
    #expect(svg.contains("fill=\"#123456\""))
    #expect(svg.contains("clipPathUnits=\"userSpaceOnUse\""))
    #expect(!svg.contains("<image"))
    #expect(!svg.contains("font-family"))
    #expect(!svg.contains("<text"))
}

@Test func svgTextUsesProvidedEmbeddedFontDescriptors() throws {
    let font = CTFontCreateWithName("Times-Roman" as CFString, 20, nil)
    let name = CTFontCopyPostScriptName(font) as String
    let url = try #require(CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL)
    // Read a system font only for this local test. No font file is bundled or
    // copied into the repository or exported SVG.
    let resources = [EmbeddedFontResource(postscriptNames: [name], data: try Data(contentsOf: url))]
    let descriptors = SVGTextOutliner.descriptors(resources)
    #expect(descriptors[name] != nil)
    let text = TextData(isFixedWidth: false, content: "Typeface", fontName: name, fontSize: 20)
    let embedded = try SVGTextOutliner.layout(text: text, bounds: textBounds, fill: nil, fonts: descriptors)
    let installed = try SVGTextOutliner.layout(text: text, bounds: textBounds, fill: nil, fonts: [:])
    #expect(embedded.glyphs.map(\.path) == installed.glyphs.map(\.path))
}

@Test func svgTextRejectsColorGlyphsWithoutDroppingThem() throws {
    let text = TextData(content: "😀", fontName: "AppleColorEmoji", fontSize: 20)
    #expect(throws: SVGExportError.unsupported("彩色字形轮廓")) {
        try SVGTextOutliner.layout(text: text, bounds: textBounds, fill: nil, fonts: [:])
    }
}

@Test func svgTextOutlinesMixedChineseAndLatinUsingShapedFallbackRuns() throws {
    let text = TextData(isFixedWidth: false, content: "设计 AB", fontName: "Helvetica", fontSize: 20)
    let layout = try SVGTextOutliner.layout(text: text, bounds: .init(origin: .init(), size: .init(width: 160, height: 40)), fill: nil, fonts: [:])
    #expect(layout.glyphs.count == 4)
    #expect(layout.glyphs.allSatisfy { !$0.path.isEmpty })
    #expect(layout.glyphs[1].path.boundingBoxOfPath.minX > layout.glyphs[0].path.boundingBoxOfPath.minX)
    #expect(layout.glyphs[2].path.boundingBoxOfPath.minX > layout.glyphs[1].path.boundingBoxOfPath.minX)
}
