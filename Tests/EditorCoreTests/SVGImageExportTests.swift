import EditorCore
import Foundation
import Testing

// Original 4×2 source bitmap: red left half, blue right half, no metadata.
private let imageBytes = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAQAAAACAQMAAABFZu8gAAAABlBMVEX/AAAAAP9sof2OAAAADElEQVQI12MwYDAAAADEAGGqrnjTAAAAAElFTkSuQmCC")!

private func bitmapNode(_ image: ImageData) -> RenderNode {
    RenderNode(id: .init(), name: "Bitmap",
               bounds: .init(origin: .init(x: 10, y: 20), size: .init(width: 16, height: 16)),
               transform: .init(), visibility: true, locked: false, opacity: 0.7,
               fills: [], strokes: [], effects: [], nodePayload: .image(image))
}

@Test func svgBitmapEmbedsOriginalBytesWithAspectCropAndFlipGeometry() throws {
    var image = ImageData(data: imageBytes, contentMode: .fit, flippedHorizontally: true)
    let svg = String(decoding: try SVGExporter.export(bitmapNode(image)), as: UTF8.self)
    #expect(svg.contains("data:image/png;base64," + imageBytes.base64EncodedString()))
    #expect(svg.contains("preserveAspectRatio=\"xMidYMid meet\""))
    #expect(svg.contains("transform=\"matrix(-1.00000 0.00000 0.00000 1.00000 36.00000 0.00000)\""))
    #expect(svg.contains("clipPathUnits=\"userSpaceOnUse\""))
    #expect(svg.contains("<g opacity=\"0.70000\">"))
    image.contentMode = .crop
    let cropped = String(decoding: try SVGExporter.export(bitmapNode(image)), as: UTF8.self)
    #expect(cropped.contains("preserveAspectRatio=\"xMidYMid slice\""))
}

@Test func svgImageFillUsesSourcePixelTileSizeAndPreservedCoverage() throws {
    var node = bitmapNode(.init())
    node.nodePayload = .rectangle(.init())
    node.fills = [.init(kind: .image, opacity: 0.8,
                       gradient: .init(stops: [.init(color: .hex("#FFFFFF"), opacity: 0.5, position: 0)]),
                       pattern: .init(scale: 3, image: .init(data: imageBytes), imagePatternFillType: 0))]
    let svg = String(decoding: try SVGExporter.export(node), as: UTF8.self)
    #expect(svg.contains("<pattern"))
    #expect(svg.contains("width=\"12.00000\" height=\"6.00000\""))
    #expect(svg.contains("x=\"10.00000\" y=\"20.00000\""))
    // Tile placement uses the layer origin; the image uses the tile's own
    // viewport so a nonzero layer origin cannot push it outside the tile.
    #expect(svg.contains("viewBox=\"0 0 12.00000 6.00000\""))
    #expect(svg.contains("<image x=\"0\" y=\"0\""))
    #expect(svg.contains("fill-opacity=\"0.40000\""))
    node.fills[0].pattern.imagePatternFillType = 1
    #expect(String(decoding: try SVGExporter.export(node), as: UTF8.self).contains("preserveAspectRatio=\"xMidYMid slice\""))
    node.fills[0].pattern.imagePatternFillType = 2
    #expect(String(decoding: try SVGExporter.export(node), as: UTF8.self).contains("preserveAspectRatio=\"none\""))
}

@Test func svgImageExportRejectsMissingAdjustedOrUnknownContent() throws {
    #expect(throws: SVGExportError.unsupported("缺失图片数据")) {
        try SVGExporter.export(bitmapNode(.init(fileName: "/nonexistent/source.png")))
    }
    var image = ImageData(data: imageBytes)
    image.adjustments.brightness = 0.1
    #expect(throws: SVGExportError.unsupported("图片颜色调整")) { try SVGExporter.export(bitmapNode(image)) }
    var node = bitmapNode(.init())
    node.nodePayload = .rectangle(.init())
    node.fills = [.init(kind: .image, pattern: .init(image: .init(data: imageBytes), imagePatternFillType: 99))]
    #expect(throws: SVGExportError.unsupported("图片填充模式 99")) { try SVGExporter.export(node) }
}

@Test func svgBitmapTintUsesSourceAlphaAndFillOpacity() throws {
    var node = bitmapNode(.init(data: imageBytes))
    node.fills = [.init(color: .rgba(1, 1, 1, 0.5), opacity: 0.6)]
    let svg = String(decoding: try SVGExporter.export(node), as: UTF8.self)
    #expect(svg.contains("<feColorMatrix"))
    #expect(svg.contains("0 0 0 0.30000 0"))
    #expect(svg.contains("filter=\"url(#bitmap"))
}
