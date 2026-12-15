import DocumentIO
import EditorCore
import Foundation

// Original, editable sample artwork. Only font names are stored, never fonts.
var nextID = 1
func id() -> NodeID {
    defer { nextID += 1 }
    return NodeID(rawValue: UUID(uuidString: String(format: "D0000000-0000-4000-8000-%012d", nextID))!)
}
func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Rect2D {
    .init(origin: .init(x: x, y: y), size: .init(width: w, height: h))
}
func rectangle(_ name: String, _ bounds: Rect2D, _ color: String, radius: Double = 0) -> DesignNode {
    DesignNode(id: id(), name: name, bounds: bounds, fills: [.init(color: .hex(color))],
               nodePayload: .rectangle(.init(cornerRadius: radius)))
}
func text(_ name: String, _ value: String, _ bounds: Rect2D, size: Double, color: String, bold: Bool = false) -> DesignNode {
    DesignNode(id: id(), name: name, bounds: bounds, fills: [.init(color: .hex(color))],
               nodePayload: .text(.init(content: value, fontName: bold ? "HelveticaNeue-Bold" : "HelveticaNeue", fontSize: size)))
}
func artboard(_ name: String, x: Double, background: String, content: [DesignNode]) -> DesignNode {
    var node = DesignNode(id: id(), name: name,
        children: [rectangle("Background", box(x, 0, 640, 760), background)] + content,
        bounds: box(x, 0, 640, 760),
        nodePayload: .artboard(.init(backgroundColor: background, backgroundEnabled: false)),
        exportSettings: [.init(format: .png), .init(format: .svg), .init(format: .pdf)])
    node.setParentIDRecursively(nil)
    return node
}

let blue = "#155EEF", dark = "#152034", gray = "#58677F"
var first: [DesignNode] = [
    text("Edition", "larkdraw / 01", box(48, 44, 544, 28), size: 18, color: "#D8E5FF"),
    text("Headline", "Make space\nfor ideas.", box(48, 112, 544, 160), size: 66, color: "#FFFFFF", bold: true),
    text("Introduction", "A native workspace for vector ideas.", box(48, 294, 544, 32), size: 21, color: "#E5EDFF"),
    rectangle("Rounded tile", box(292, 390, 260, 228), "#D8E5FF", radius: 36),
    rectangle("Light stripe", box(328, 432, 180, 18), "#FFFFFF", radius: 9),
    rectangle("Blue stripe", box(328, 470, 134, 18), "#92B5FF", radius: 9),
    rectangle("Small accent", box(328, 546, 56, 36), blue, radius: 18),
]
first.append(DesignNode(id: id(), name: "Mint gradient circle", bounds: box(70, 370, 250, 250),
    fills: [.init(kind: .linearGradient, gradient: .init(stops: [
        .init(color: .hex("#B9F9E1"), position: 0), .init(color: .hex("#5BE0B2"), position: 1)
    ], fromX: 0, fromY: 0, toX: 1, toY: 1))], nodePayload: .ellipse(.init())))
first += [
    rectangle("Footer rule", box(48, 684, 544, 1), "#80A7FA"),
    text("Footer left", "VECTOR / EDITABLE", box(48, 704, 260, 26), size: 16, color: "#E5EDFF"),
    text("Footer right", "Local files. Your workflow.", box(326, 704, 270, 26), size: 16, color: "#E5EDFF"),
]
let x = 688.0
var second: [DesignNode] = [
    text("Edition", "larkdraw / 02", box(x + 48, 44, 544, 28), size: 18, color: gray),
    text("Headline", "Small details.\nClear decisions.", box(x + 48, 116, 552, 148), size: 56, color: dark, bold: true),
    text("Introduction", "A simple component study.", box(x + 48, 294, 544, 32), size: 21, color: gray),
    rectangle("Component card", box(x + 48, 360, 544, 274), "#FFFFFF", radius: 30),
    text("Palette label", "PROJECT PALETTE", box(x + 80, 392, 480, 26), size: 16, color: gray),
]
for (index, color) in [blue, "#92B5FF", "#B9F9E1", "#F3C984", dark, "#E5EAF2"].enumerated() {
    second.append(rectangle("Swatch \(index + 1)", box(x + 80 + Double(index) * 76, 438, 56, 56), color, radius: 16))
}
second += [
    rectangle("Primary button", box(x + 80, 538, 212, 56), blue, radius: 28),
    text("Button label", "Create something", box(x + 103, 554, 180, 28), size: 18, color: "#FFFFFF", bold: true),
    text("Component note", "Shape + type", box(x + 326, 554, 220, 28), size: 18, color: gray),
    rectangle("Footer rule", box(x + 48, 684, 544, 1), "#DDE3ED"),
    text("Footer", "FILL  /  SHAPE  /  TYPE", box(x + 48, 704, 544, 26), size: 16, color: gray),
]
let page = DesignPage(id: id(), name: "First Light", rootLayers: [
    artboard("01 — Make space", x: 0, background: blue, content: first),
    artboard("02 — Component study", x: x, background: "#F3F5F9", content: second),
])
let date = ISO8601DateFormatter().date(from: "2026-12-14T00:00:00Z")!
let document = DesignDocument(metadata: .init(name: "First Light", createdAt: date, modifiedAt: date), pages: [page])
do {
    let output = URL(fileURLWithPath: CommandLine.arguments[1])
    _ = try DocumentPackageStore.save(document: document, to: output,
        documentID: UUID(uuidString: "D0000000-0000-4000-8000-000000999999")!, generator: .init(version: "0.1.0"))
    let loaded = try DocumentPackageStore.load(from: output)
    precondition(loaded.archive.document == document, "Example must round-trip exactly")
    precondition(loaded.archive.index.diagnostics.isEmpty, "Example hierarchy must be valid")
    let previews = URL(fileURLWithPath: CommandLine.arguments[2])
    try FileManager.default.createDirectory(at: previews, withIntermediateDirectories: true)
    let scene = SceneBuilder().build(from: document, pageID: page.id)
    for (index, node) in scene.rootNodes.enumerated() {
        // Vector serialization for artifact checks, not a canvas screenshot.
        try SVGExporter.export(node).write(to: previews.appendingPathComponent("artboard-\(index + 1).svg"))
    }
    print("Generated original First Light document and two SVG artifact checks")
} catch {
    FileHandle.standardError.write(Data("Could not prepare review example: \(error.localizedDescription)\n".utf8))
    exit(1)
}
