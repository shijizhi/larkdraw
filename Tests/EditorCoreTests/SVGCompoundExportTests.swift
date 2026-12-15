import EditorCore
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import Testing

private final class SVGElements: NSObject, XMLParserDelegate {
    var root: [String: String] = [:]
    var paths: [[String: String]] = []
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if name == "svg" { root = attributes }
        if name == "path" { paths.append(attributes) }
    }
}

private func elements(_ node: RenderNode) throws -> SVGElements {
    let result = SVGElements()
    let parser = XMLParser(data: try SVGExporter.export(node))
    parser.delegate = result
    #expect(parser.parse())
    return result
}

private let outer = [Point2D(x: 0,y: 0), .init(x: 100,y: 0), .init(x: 100,y: 100), .init(x: 0,y: 100)]
private let inner = [Point2D(x: 25,y: 25), .init(x: 75,y: 25), .init(x: 75,y: 75), .init(x: 25,y: 75)]

private func pathNode(_ contours: [[Point2D]], winding: Int = 1) -> RenderNode {
    RenderNode(id: .init(), name: "Compound", bounds: .init(origin: .init(),size: .init(width: 100,height: 100)),
               transform: .init(),visibility: true,locked: false,opacity: 1,
               fills: [.init(color: .hex("#FF0000"))],strokes: [],effects: [],
               nodePayload: .path(.init(contours: contours.map { .init(points: $0.map { .init(position: $0) }) },isClosed: true,windingRule: winding)))
}

private func contains(_ point: Point2D, data: String) -> Bool {
    data.components(separatedBy: "Z").contains { subpath in
        let values = subpath.split(separator: " ").compactMap { Double($0) }
        guard values.count == 6 else { return false }
        let a = Point2D(x: values[0],y: values[1]), b = Point2D(x: values[2],y: values[3]), c = Point2D(x: values[4],y: values[5])
        func cross(_ a: Point2D,_ b: Point2D,_ p: Point2D) -> Double { (b.x-a.x)*(p.y-a.y)-(b.y-a.y)*(p.x-a.x) }
        let area = cross(a,b,c)
        guard area > 0 else { return false }
        return cross(a,b,point) >= -0.00001 && cross(b,c,point) >= -0.00001 && cross(c,a,point) >= -0.00001
    }
}

@Test func svgCompoundFillPreservesSourceWindingHoleAsOnePaint() throws {
    let evenOdd = try elements(pathNode([outer,inner]))
    let paint = try #require(evenOdd.paths.first { $0["fill"] == "#FF0000" })
    #expect(evenOdd.paths.count == 1)
    #expect(contains(.init(x:10,y:10), data: paint["d"]!))
    #expect(!contains(.init(x:50,y:50), data: paint["d"]!))
    let nonzero = try elements(pathNode([outer,inner],winding:0))
    #expect(contains(.init(x:50,y:50), data: nonzero.paths[0]["d"]!))
}

@Test func svgClosedShapeGroupUsesResolvedParentPaintAndSuppressesOperandPaints() throws {
    var a = pathNode([outer]), b = pathNode([inner])
    a.fills = [.init(color: .hex("#0000FF"))]
    b.fills = a.fills
    var group = RenderNode(id:.init(),name:"ShapeGroup",bounds:a.bounds,transform:.init(),visibility:true,locked:false,opacity:1,
                           fills:[.init(color:.hex("#00FF00"))],strokes:[],effects:[],
                           nodePayload:.group(.init(isSketchShapeGroup:true,sketchWindingRule:1)),children:[a,b])
    let svg = try elements(group)
    #expect(svg.paths.count == 1)
    #expect(svg.paths[0]["fill"] == "#00FF00")
    #expect(!contains(.init(x:50,y:50),data:svg.paths[0]["d"]!))
    // Source Boolean subtraction must keep the counter even with nonzero fill.
    group.nodePayload = .group(.init(isSketchShapeGroup:true,sketchWindingRule:0))
    group.children[1].booleanOperation = SketchBooleanOperation.subtract.rawValue
    let subtracted = try elements(group)
    #expect(contains(.init(x:10,y:10),data:subtracted.paths[0]["d"]!))
    #expect(!contains(.init(x:50,y:50),data:subtracted.paths[0]["d"]!))
}

@Test func svgWorldSpaceStrokeWidthSurvivesNonuniformScale() throws {
    var node = pathNode([[.init(x:0,y:0),.init(x:20,y:0)]])
    node.bounds.size = .init(width:20,height:0)
    node.nodePayload = .path(.init(points:[.init(position:.init(x:0,y:0)),.init(position:.init(x:20,y:0))],isClosed:false))
    node.fills=[];node.strokes=[.init(width:4)]
    node.transform.scale = .init(width:2,height:3)
    let svg = try elements(node)
    #expect(svg.paths[0]["stroke-width"] == "4.00000")
    #expect(svg.root["viewBox"] == "-10.00000 -2.00000 40.00000 4.00000")
}

@Test func svgStrokeViewBoxIncludesDiagonalSquareCapsAndAcuteMiter() throws {
    var node=pathNode([[.init(x:0,y:0),.init(x:10,y:10)]])
    node.nodePayload = .path(.init(points:[.init(position:.init(x:0,y:0)),.init(position:.init(x:10,y:10))],isClosed:false))
    node.fills=[];node.strokes=[.init(width:10,lineCap:.square)]
    let capped = try elements(node).root["viewBox"]!.split(separator:" ").compactMap { Double($0) }
    #expect(capped[0] < -7 && capped[1] < -7 && capped[2] > 24)
    node.nodePayload = .path(.init(points:[.init(position:.init(x:0,y:20)),.init(position:.init(x:10,y:0)),.init(position:.init(x:20,y:20))],isClosed:false))
    node.strokes=[.init(width:10,lineJoin:.miter,miterLimit:10)]
    let miter = try elements(node).root["viewBox"]!.split(separator:" ").compactMap { Double($0) }
    #expect(miter[1] < -10)
}

@Test func svgStackFirstOnTopPaintsChildrenInReverseOrder() throws {
    let a = pathNode([outer])
    var b = a;b.id = .init();b.fills=[.init(color:.hex("#0000FF"))]
    let group=RenderNode(id:.init(),name:"Stack",bounds:a.bounds,transform:.init(),visibility:true,locked:false,opacity:1,
                         fills:[],strokes:[],effects:[],nodePayload:.group(.init()),stackLayering:.firstOnTop,children:[a,b])
    #expect(try elements(group).paths.compactMap { $0["fill"] } == ["#0000FF","#FF0000"])
}
