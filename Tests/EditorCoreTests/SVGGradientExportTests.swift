import EditorCore
import Foundation
import Testing

private func gradientNode(kind: FillKind) -> RenderNode {
    RenderNode(
        id: .init(), name: "Gradient",
        bounds: .init(origin: .init(x: 10, y: 20), size: .init(width: 80, height: 40)),
        transform: .init(), visibility: true, locked: false, opacity: 0.5,
        fills: [.init(kind: kind, opacity: 0.6, gradient: .init(
            stops: [.init(color: .rgba(1, 0, 0, 0.5), opacity: 0.8, position: 0),
                    .init(color: .hex("#0000FF"), position: 1)],
            fromX: 0.25, fromY: 0.5, toX: 0.75, toY: 0.5, ellipseLength: 0.5))],
        strokes: [], effects: [], nodePayload: .ellipse(.init())
    )
}

@Test func svgLinearGradientPreservesLocalAxisStopAlphaAndLayerTransform() throws {
    var node = gradientNode(kind: .linearGradient)
    node.transform.scale = .init(width: 2, height: 3)
    let svg = String(decoding: try SVGExporter.export(node), as: UTF8.self)
    #expect(svg.contains("<linearGradient"))
    #expect(svg.contains("gradientUnits=\"userSpaceOnUse\" x1=\"30.00000\" y1=\"40.00000\" x2=\"70.00000\" y2=\"40.00000\""))
    #expect(svg.contains("gradientTransform=\"matrix(2.00000 0.00000 0.00000 3.00000 -50.00000 -80.00000)\""))
    #expect(svg.contains("stop-color=\"#FF0000\" stop-opacity=\"0.40000\""))
    #expect(svg.contains("fill-opacity=\"0.60000\""))
    #expect(svg.contains("<g opacity=\"0.50000\">"))
}

@Test func svgRadialGradientPreservesEllipseAxesInDocumentUnits() throws {
    let svg = String(decoding: try SVGExporter.export(gradientNode(kind: .radialGradient)), as: UTF8.self)
    // 40-unit major axis, orthogonal axis at serialized 0.5 ratio, center (30,40).
    #expect(svg.contains("<radialGradient"))
    #expect(svg.contains("gradientTransform=\"matrix(40.00000 0.00000 0.00000 20.00000 30.00000 40.00000)\""))
    #expect(svg.contains("cx=\"0\" cy=\"0\" r=\"1\""))
}

@Test func svgGradientRejectsDegenerateOrMissingDataWithoutSubstitution() throws {
    var node = gradientNode(kind: .linearGradient)
    node.fills[0].gradient.toX = node.fills[0].gradient.fromX
    #expect(throws: SVGExportError.unsupported("零长度渐变轴")) { try SVGExporter.export(node) }
    node = gradientNode(kind: .radialGradient)
    node.fills[0].gradient.aspectRatio = 0
    #expect(throws: SVGExportError.unsupported("非正径向渐变轴比")) { try SVGExporter.export(node) }
    node.fills[0].gradient.stops = []
    #expect(throws: SVGExportError.unsupported("空渐变色标")) { try SVGExporter.export(node) }
}
