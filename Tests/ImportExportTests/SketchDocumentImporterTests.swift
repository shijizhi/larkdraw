import EditorCore
import DocumentIO
import Foundation
import ImportExport
import Testing
import ZIPFoundation

@Test func sketchArchiveExtractionAcceptsRegularEntriesAndRejectsPathTraversal() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("larkdraw-zip-test-\(UUID().uuidString)", isDirectory: true)
    let source = root.appendingPathComponent("source", isDirectory: true)
    let destination = root.appendingPathComponent("destination", isDirectory: true)
    let validArchiveURL = root.appendingPathComponent("valid.zip")
    let maliciousArchiveURL = root.appendingPathComponent("malicious.zip")
    let escapedURL = root.appendingPathComponent("escaped.txt")
    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let payload = Data("Sketch archive payload".utf8)
    try payload.write(to: source.appendingPathComponent("document.json"))
    try FileManager.default.zipItem(at: source, to: validArchiveURL, shouldKeepParent: false)
    try FileManager.default.unzipItem(at: validArchiveURL, to: destination)
    #expect(try Data(contentsOf: destination.appendingPathComponent("document.json")) == payload)

    let maliciousArchive = try Archive(url: maliciousArchiveURL, accessMode: .create)
    try maliciousArchive.addEntry(
        with: "../escaped.txt",
        type: .file,
        uncompressedSize: Int64(payload.count),
        provider: { position, size in
            let start = Int(position)
            let end = min(start + size, payload.count)
            return start < end ? payload.subdata(in: start..<end) : Data()
        }
    )
    do {
        try FileManager.default.unzipItem(at: maliciousArchiveURL, to: destination)
        Issue.record("ZIP path traversal entry unexpectedly extracted")
    } catch {
        #expect(!FileManager.default.fileExists(atPath: escapedURL.path))
    }
}

@Test func sketchArchiveImportsEndToEndAndCleansTemporaryExtraction() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory
        .appendingPathComponent("larkdraw-sketch-e2e-\(UUID().uuidString)", isDirectory: true)
    let packageRoot = root.appendingPathComponent("Fixture", isDirectory: true)
    let zipURL = root.appendingPathComponent("Fixture.sketch")
    try fileManager.createDirectory(at: packageRoot.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: root) }

    try writeJSON([
        "name": "ZIP Fixture",
        "pagesAndArtboards": ["11111111-1111-1111-1111-111111111111": ["name": "Page 1"]]
    ], to: packageRoot.appendingPathComponent("meta.json"))
    try writeJSON(["_class": "document"], to: packageRoot.appendingPathComponent("document.json"))
    try writeJSON([
        "_class": "page",
        "do_objectID": "11111111-1111-1111-1111-111111111111",
        "name": "Page 1",
        "layers": [[
            "_class": "rectangle",
            "do_objectID": "22222222-2222-2222-2222-222222222222",
            "name": "Imported Rectangle",
            "frame": ["x": 4, "y": 5, "width": 40, "height": 30]
        ]]
    ], to: packageRoot.appendingPathComponent("pages/page.json"))
    try fileManager.zipItem(at: packageRoot, to: zipURL, shouldKeepParent: true)

    let temporaryRootsBefore = Set((try fileManager.contentsOfDirectory(at: fileManager.temporaryDirectory, includingPropertiesForKeys: nil))
        .filter { $0.lastPathComponent.hasPrefix("larkdraw-sketch-import-") })
    let imported = try SketchDocumentImporter.importDocument(from: zipURL)
    let temporaryRootsAfter = Set((try fileManager.contentsOfDirectory(at: fileManager.temporaryDirectory, includingPropertiesForKeys: nil))
        .filter { $0.lastPathComponent.hasPrefix("larkdraw-sketch-import-") })

    #expect(imported.document.metadata.name == "ZIP Fixture")
    #expect(imported.document.pages.first?.rootLayers.first?.name == "Imported Rectangle")
    #expect(temporaryRootsAfter == temporaryRootsBefore)
}


@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func corporateScenesFloorPathsKeepTheirSerializedAbsoluteGeometry() throws {
    let url = try ExternalSketchFixtures.url("corporate-scenes-illustration-octet-design-studio/corporate-scenes-illustration-octet-design-studio.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: url)
    let floors = imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .filter { $0.name == "Floor" }
        .sorted { $0.id.rawValue.uuidString < $1.id.rawValue.uuidString }
    #expect(floors.count == 2)

    for floor in floors {
        guard case .path(let path) = floor.nodePayload else {
            Issue.record("Floor must remain a path")
            continue
        }
        #expect(path.isClosed == false)
        #expect(path.points.count == 2)
        #expect(floor.strokes.count == 1)
        #expect(floor.strokes[0].width == 1)
        let points = path.points.map(\.position)
        #expect(points.count == 2)
        if points.count == 2 {
            #expect(abs(points[0].y - points[1].y) < 0.000001)
            #expect(abs(points[0].x - floor.bounds.minX) < 0.000001 || abs(points[1].x - floor.bounds.minX) < 0.000001)
            #expect(abs(max(points[0].x, points[1].x) - floor.bounds.maxX) < 0.000001)
        }
    }

    let openBezierPaths = imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .compactMap { node -> PathData? in
            guard case .path(let path) = node.nodePayload,
                  path.points.count == 2,
                  path.points.filter({ $0.inHandle != nil || $0.outHandle != nil }).count == 2,
                  path.points.contains(where: { $0.outHandle != nil }),
                  path.points.contains(where: { $0.inHandle != nil }) else { return nil }
            return path
        }
    #expect(!openBezierPaths.isEmpty)
    #expect(openBezierPaths.contains { $0.isClosed == false })

    let broadOpenCurve = imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .first { abs($0.bounds.size.width - 381.4916376406326) < 0.000001 }
    #expect(broadOpenCurve.map { if case .path(let path) = $0.nodePayload { return path.isClosed == false }; return false } == true)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func smartConnectedDeviceModernPinsMapSketchMinAndMaxBits() throws {
    let url = try ExternalSketchFixtures.url("smart-connected-devices-mobile-app-erdiand.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: url)
    let description = try #require(imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .first { $0.name == "Best smarthome app for any device and configuration is more easy to used." })

    // The source JSON stores horizontalPins=1 and verticalPins=1. Sketch
    // defines Min as the left/top edge, so the A-frame must show exactly
    // those two directions as active.
    #expect(description.pinning?.left == true)
    #expect(description.pinning?.top == true)
    #expect(description.pinning?.right == false)
    #expect(description.pinning?.bottom == false)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func smartConnectedDeviceLoginArrowKeepsAllSerializedContours() throws {
    let url = try ExternalSketchFixtures.url("smart-connected-devices-mobile-app-erdiand.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: url)
    let nodes = imported.document.pages.flatMap { allNodes($0.rootLayers) }
    let vectorBorders = nodes.filter { $0.name == "Vector-border" }
    let vectorBorder = try #require(vectorBorders.first { abs($0.bounds.size.width - 7) < 0.001 })

    func renderNode(_ node: DesignNode) -> RenderNode {
        RenderNode(
            id: node.id, name: node.name, bounds: node.bounds, transform: node.transform,
            visibility: node.visibility, locked: node.locked, opacity: node.opacity,
            blendMode: node.blendMode, fills: node.fills, strokes: node.strokes,
            effects: node.effects, nodePayload: node.nodePayload, isMask: node.isMask,
            children: node.children.map(renderNode)
        )
    }
    let mesh = GeometryBuilder.buildMesh(for: renderNode(vectorBorder))
    #expect(vectorBorder.children.count == 5)
    #expect(mesh.contours.count > 0)
    #expect(mesh.triangles.count > 0)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func smartConnectedDeviceVectorKeepsCompoundFillAfterMirroringCircleOperand() throws {
    let url = try ExternalSketchFixtures.url("smart-connected-devices-mobile-app-erdiand.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: url)
    let nodes = imported.document.pages.flatMap { allNodes($0.rootLayers) }
    let vector = try #require(nodes.first {
        $0.name == "Vector" && $0.children.count == 2
            && abs($0.bounds.size.width - 26.67) < 0.001
            && abs($0.bounds.size.height - 18.67) < 0.001
    })
    let outerPath = try #require(vector.children.compactMap { child -> PathData? in
        guard case .path(let path) = child.nodePayload else { return nil }
        return path
    }.first { $0.points.count == 11 })
    #expect(outerPath.points.first?.position == outerPath.points.last?.position)

    func renderNode(_ node: DesignNode) -> RenderNode {
        RenderNode(
            id: node.id, name: node.name, bounds: node.bounds, transform: node.transform,
            booleanOperation: node.booleanOperation, visibility: node.visibility,
            locked: node.locked, opacity: node.opacity, blendMode: node.blendMode,
            fills: node.fills, strokes: node.strokes, effects: node.effects,
            nodePayload: node.nodePayload, isMask: node.isMask,
            children: node.children.map(renderNode)
        )
    }

    func area(of mesh: GeometryMesh) -> Double {
        mesh.triangles.reduce(0) { partial, triangle in
            let ab = Point2D(x: triangle.b.x - triangle.a.x, y: triangle.b.y - triangle.a.y)
            let ac = Point2D(x: triangle.c.x - triangle.a.x, y: triangle.c.y - triangle.a.y)
            return partial + abs(ab.x * ac.y - ab.y * ac.x) * 0.5
        }
    }

    let original = renderNode(vector)
    var mirrored = original
    mirrored.children[0].transform.scale.width *= -1
    let originalArea = area(of: GeometryBuilder.buildMesh(for: original))
    let mirroredArea = area(of: GeometryBuilder.buildMesh(for: mirrored))
    #expect(originalArea > 0)
    #expect(abs(originalArea - mirroredArea) < 0.0001)
}




@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func wyzeClippingPathUsesSerializedHasClippingMask() throws {
    let url = try ExternalSketchFixtures.url("wyze-security-camera-icons.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: url)
    let nodes = imported.document.pages.flatMap { allNodes($0.rootLayers) }
    let clippingPaths = nodes.filter { ["path-1_2_", "c", "path-1"].contains($0.name) }
    #expect(clippingPaths.filter { $0.isMask }.count == 3)
    #expect(nodes.first(where: { $0.name == "Mask_3_" })?.isMask == false)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func wyzePanLensKeepsSketchCurveHandleDirectionAndMaskOrder() throws {
    let url = try ExternalSketchFixtures.url("wyze-security-camera-icons.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: url)
    let pan = try #require(imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .first { $0.name == "Wyze Cam Pan" })
    let mask = try #require(allNodes(in: pan).first { $0.name == "c" && $0.isMask })
    #expect(mask.isMask)
    let shade = try #require(allNodes(in: pan).first {
        guard case .path(let path) = $0.nodePayload else { return false }
        return path.points.count == 3
    })
    guard case .path(let path) = shade.nodePayload else {
        Issue.record("Wyze Pan lens shade must remain a serialized Bézier path")
        return
    }
    let first = try #require(path.points.first)
    let last = try #require(path.points.last)
    // Sketch curveFrom is the outgoing handle and curveTo is the incoming
    // handle. These inequalities are orientation checks, not visual tuning:
    // reversing the pair produces the characteristic loop/reversed shadow.
    #expect(first.outHandle?.x ?? 0 < first.position.x)
    #expect(first.inHandle?.x ?? 0 > first.position.x)
    #expect(last.outHandle?.x ?? 0 < last.position.x)
    #expect(last.inHandle?.x ?? 0 > last.position.x)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func wyzePanKeepsDistinctSameNamedBodyAndShadePaths() throws {
    let url = try ExternalSketchFixtures.url("wyze-security-camera-icons.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: url)
    let pan = try #require(imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .first { $0.name == "Wyze Cam Pan" })
    let directPaths = pan.children.filter { node in
        guard case .path = node.nodePayload else { return false }
        return abs(node.bounds.size.width - 77) < 0.000001
            || abs(node.bounds.size.width - 14.83059159314997) < 0.000001
    }
    #expect(directPaths.count == 2)
    guard directPaths.count == 2 else { return }
    // These are the serialized source frames: the complete body must remain
    // distinct from the narrow translucent side-shading path. Selection must
    // address them by ID, never by their duplicate display name.
    #expect(abs(directPaths[0].bounds.size.width - 77) < 0.000001)
    #expect(abs(directPaths[1].bounds.size.width - 14.83059159314997) < 0.000001)
    #expect(abs(directPaths[0].bounds.size.height - 153.9919198689306) < 0.000001)
    #expect(abs(directPaths[1].bounds.size.height - 152.992763876477) < 0.000001)
    #expect(abs((directPaths[0].fills.first?.opacity ?? -1) - 1) < 0.000001)
    #expect(abs((directPaths[1].fills.first?.opacity ?? -1) - 0.8) < 0.000001)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func debitCardsPreserveEverySerializedPatternPaintProperty() throws {
    let sampleURL = try ExternalSketchFixtures.url("debit-cards-mockups-sushrita8.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let cardGroups = imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .filter { node in
            node.name == "Group 7" || node.name == "Group 7 Copy"
        }
    #expect(cardGroups.count >= 2)

    for card in cardGroups {
        let layers = card.children.filter { [
            "Rectangle", "Rectangle Copy", "Rectangle Copy 2", "Rectangle Copy 3"
        ].contains($0.name) }
        #expect(layers.count == 4)

        for layer in layers {
            #expect(layer.opacity >= 0 && layer.opacity <= 1)
            #expect(layer.blendMode == "normal")
            #expect(layer.effects.isEmpty)
            #expect(layer.isMask == false)
            #expect(layer.fills.count == 1)
        }

        let topNoise = try #require(layers.first { $0.name == "Rectangle Copy" })
        let bottomBase = try #require(layers.first { $0.name == "Rectangle Copy 2" })
        let bottomNoise = try #require(layers.first { $0.name == "Rectangle Copy 3" })

        #expect(topNoise.fills[0].kind == .image)
        #expect(topNoise.fills[0].pattern.image?.data?.isEmpty == false)
        #expect(topNoise.fills[0].pattern.imagePatternFillType == 1)
        #expect(topNoise.fills[0].pattern.scale == 1)
        #expect(abs(topNoise.opacity - 0.07829929505813953) < 1e-12)
        #expect(topNoise.fills[0].color != .rgba(1, 1, 1, 1))

        #expect(bottomBase.fills[0].kind == .solid)
        #expect(bottomBase.fills[0].color == .rgba(0, 0, 0, 1))
        #expect(bottomBase.opacity == 1)

        #expect(bottomNoise.fills[0].kind == .image)
        #expect(bottomNoise.fills[0].pattern.image?.data?.isEmpty == false)
        #expect(bottomNoise.fills[0].pattern.imagePatternFillType == 1)
        #expect(bottomNoise.fills[0].pattern.scale == 1)
        #expect(abs(bottomNoise.opacity - 0.1988553779069767) < 1e-12)
        #expect(bottomNoise.fills[0].color != .rgba(1, 1, 1, 1))
    }
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func debitCardsKeepDistinctSerializedImageFillPresets() throws {
    let sampleURL = try ExternalSketchFixtures.url("debit-cards-mockups-sushrita8.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let imageFills = imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .flatMap(\.fills)
        .filter { $0.kind == .image && $0.pattern.image?.data?.isEmpty == false }

    // The package contains four distinct image-fill presets.  They reuse two
    // bitmap files, but their serialized tint/gradient metadata is different.
    #expect(Set(imageFills).count == 4)
    #expect(imageFills.allSatisfy { $0.gradient.stops.count >= 2 })
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func hanamiPreservesGradientGeometryAndStopAlpha() throws {
    let url = try ExternalSketchFixtures.url("hanami-viviane-valenta.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: url)
    let node = try #require(allNodes(imported.document.pages.flatMap(\.rootLayers)).first {
        $0.name == "Rectangle Copy 7" && abs($0.bounds.size.width - 159) < 0.001
    })
    let fill = try #require(node.fills.first)
    #expect(fill.kind == .radialGradient)
    #expect(abs(fill.gradient.fromX - 0.6543742580084229) < 0.000_001)
    #expect(abs(fill.gradient.fromY - 0.33326874153372366) < 0.000_001)
    #expect(abs(fill.gradient.toX - 1.7531405020329132) < 0.000_001)
    #expect(abs(fill.gradient.toY - 0.33326874153372366) < 0.000_001)
    #expect(abs(fill.gradient.ellipseLength - 1.120719321975138) < 0.000_001)
    let stops = fill.gradient.stops.sorted { $0.position < $1.position }
    #expect(stops.count == 3)
    #expect(abs(stops[0].opacity - 0.1818181818181818) < 0.000_001)
    guard case let .rgba(_, _, _, firstAlpha) = stops[0].color else {
        Issue.record("Hanami gradient stop must expose a normalized RGB paint color")
        return
    }
    #expect(abs(firstAlpha - 1) < 0.000_001)
    #expect(abs(stops[1].position - 0.5235958614864865) < 0.000_001)
    #expect(stops[2].opacity == 1)

    // Rectangle layers carry the corner algorithm at the layer level.  The
    // Hanami source uses Sketch's `PointsRadiusBehaviour.Rounded` (1) with
    // 100-point top radii; retaining that field is required for a faithful
    // import and prevents the importer from silently falling back to a
    // generic rectangle default.
    guard case let .rectangle(rectangle) = node.nodePayload else {
        Issue.record("Hanami Rectangle Copy 7 should remain a rectangle layer")
        return
    }
    #expect(rectangle.pointRadiusBehaviour == 1)
    #expect(rectangle.cornerMode == .individual)
    #expect(rectangle.cornerRadii.topLeft == 100)
    #expect(rectangle.cornerRadii.topRight == 100)
    #expect(rectangle.cornerRadii.bottomRight == 0)
    #expect(rectangle.cornerRadii.bottomLeft == 0)
    let mesh = GeometryBuilder.rectangleMesh(for: node.bounds, rectangle: rectangle)
    let contour = try #require(mesh.contours.first)
    #expect(mesh.isClosed)
    #expect(contour.count > 8)
    #expect(contour.contains { abs($0.y - node.bounds.minY) < 0.000_001 })
    #expect(contour.contains { abs($0.y - node.bounds.maxY) < 0.000_001 })

}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func hanamiGroup93KeepsNestedOvalPaintGeometry() throws {
    let url = try ExternalSketchFixtures.url("hanami-viviane-valenta.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: url)
    let nodes = allNodes(imported.document.pages.flatMap(\.rootLayers))
    #expect(nodes.contains { if case .group(let group) = $0.nodePayload { return group.isSketchShapeGroup }; return false })
    for name in ["Group 93", "Group 89", "Oval Copy 49", "Oval Copy 26"] {
        let node = try #require(nodes.first { $0.name == name })
        #expect(node.visibility)
        #expect(node.opacity == 1)
    }
    for name in ["Oval Copy 49", "Oval Copy 26"] {
        let node = try #require(nodes.first { $0.name == name })
        #expect(node.fills.contains(where: { $0.enabled }))
        let renderNode = RenderNode(
            id: node.id, name: node.name, bounds: node.bounds, transform: node.transform,
            visibility: node.visibility, locked: node.locked, opacity: node.opacity,
            blendMode: node.blendMode, fills: node.fills, strokes: node.strokes,
            effects: node.effects, nodePayload: node.nodePayload, isMask: node.isMask
        )
        let mesh = GeometryBuilder.buildMesh(for: renderNode)
        #expect(mesh.isClosed)
        #expect(!mesh.triangles.isEmpty)
    }
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func hanamiShapeGroupPreservesNestedBooleanOperand() throws {
    let url = try ExternalSketchFixtures.url("hanami-viviane-valenta.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: url)
    let nodes = allNodes(imported.document.pages.flatMap(\.rootLayers))
    let outer = try #require(nodes.first {
        $0.name == "Group 94 Copy 2" && $0.children.contains {
            $0.name == "Combined Shape" && $0.children.contains { $0.name == "Group 94 Copy" }
        }
    })
    #expect(outer.children.map(\.name) == [
        "Combined Shape", "Oval", "Rectangle Copy 25", "Group 92", "Group 93",
        "Oval Copy 39", "Oval Copy 42", "Group 90", "Path 225", "Combined Shape",
        "Group 90 Copy", "Oval Copy 62", "Oval Copy 67", "Rectangle Copy 51"
    ])
    let compound = try #require(outer.children.first {
        $0.name == "Combined Shape" && $0.children.contains { $0.name == "Group 94 Copy" }
    })
    let wrapper = try #require(compound.children.first { $0.name == "Group 94 Copy" })
    guard case let .group(wrapperData) = wrapper.nodePayload else {
        Issue.record("Nested Boolean wrapper must remain a group payload")
        return
    }
    #expect(wrapperData.sketchBooleanOperation == 2)
    let nestedShape = try #require(wrapper.children.first { $0.name == "Combined Shape" })
    guard case let .group(nestedShapeData) = nestedShape.nodePayload else {
        Issue.record("Nested Boolean wrapper must retain its ShapeGroup child")
        return
    }
    #expect(nestedShapeData.isSketchShapeGroup)
    #expect(nestedShape.fills.contains { $0.enabled })
    func renderNode(_ node: DesignNode) -> RenderNode {
        RenderNode(
            id: node.id, name: node.name, bounds: node.bounds,
            transform: node.transform, visibility: node.visibility,
            locked: node.locked, opacity: node.opacity,
            blendMode: node.blendMode, fills: node.fills, strokes: node.strokes,
            effects: node.effects, nodePayload: node.nodePayload,
            isMask: node.isMask, children: node.children.map(renderNode)
        )
    }
    let mesh = GeometryBuilder.buildMesh(for: renderNode(compound))
    #expect(!mesh.triangles.isEmpty)

    // The two cheek ovals are Union operands inside the nested ShapeGroup.
    // The nested group's `booleanOperation == Intersect` belongs to its
    // parent (Group 94 Copy), so it must not be applied to these two ovals
    // while resolving the nested group itself.
    let nestedMesh = GeometryBuilder.buildMesh(for: renderNode(nestedShape))
    #expect(nestedMesh.contours.count == 2)
    #expect(!nestedMesh.triangles.isEmpty)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func hanamiFaceShapePreservesSerializedLayerOpacity() throws {
    let url = try ExternalSketchFixtures.url("hanami-viviane-valenta.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: url)
    let nodes = allNodes(imported.document.pages.flatMap(\.rootLayers))
    let face = try #require(nodes.first {
        $0.name == "Combined Shape" && abs($0.opacity - 0.6939871651785714) < 0.000001
    })
    #expect(face.fills.contains(where: { $0.enabled }))
    #expect(face.opacity > 0.69 && face.opacity < 0.70)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func hanamiFaceDetailsDoNotBecomeClippingMasks() throws {
    let url = try ExternalSketchFixtures.url("hanami-viviane-valenta.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: url)
    let nodes = allNodes(imported.document.pages.flatMap(\.rootLayers))
    for name in ["Group 94 Copy 2", "Group 93", "Group 89", "Oval Copy 49", "Oval Copy 26"] {
        let node = try #require(nodes.first { $0.name == name })
        #expect(!node.isMask)
    }
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func uspsTrackingIconShapeGroupWithSingleContourRenders() throws {
    let sampleURL = try ExternalSketchFixtures.url("usps-mobile-app-concept.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let tracking = try #require(allNodes(imported.document.pages.flatMap(\.rootLayers)).first {
        $0.name == "tracking" && abs($0.bounds.size.width - 28) < 0.001
    })
    let shape = try #require(tracking.children.first { $0.name == "Shape" })
    guard case .group(let group) = shape.nodePayload, group.isSketchShapeGroup else {
        Issue.record("Expected the tracking icon contour to remain a Sketch shape group")
        return
    }
    let renderNode = RenderNode(
        id: shape.id, name: shape.name, bounds: shape.bounds, transform: shape.transform,
        visibility: shape.visibility, locked: shape.locked, opacity: shape.opacity,
        blendMode: shape.blendMode, fills: shape.fills, strokes: shape.strokes,
        effects: shape.effects, nodePayload: shape.nodePayload, isMask: shape.isMask,
        children: shape.children.map { child in
            RenderNode(
                id: child.id, name: child.name, bounds: child.bounds, transform: child.transform,
                visibility: child.visibility, locked: child.locked, opacity: child.opacity,
                blendMode: child.blendMode, fills: child.fills, strokes: child.strokes,
                effects: child.effects, nodePayload: child.nodePayload, isMask: child.isMask
            )
        }
    )
    #expect(shape.children.count > 0)
    #expect(shape.fills.first?.color == .rgba(1, 1, 1, 1))
    #expect(!GeometryBuilder.buildMesh(for: renderNode).triangles.isEmpty)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func lovePath35Copy2PreservesPointCornerAndCurveProperties() throws {
    let url = try ExternalSketchFixtures.url("love-is-in-the-air-viviane-valenta.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: url)
    let node = try #require(allNodes(imported.document.pages.flatMap(\.rootLayers)).first {
        $0.name == "Path 35 Copy 2"
    })
    guard case .path(let path) = node.nodePayload else {
        Issue.record("Path 35 Copy 2 must remain a Sketch path")
        return
    }

    // Source frame and transform from C46003B9-567B-41D8-91AB-065A1D3E2AEC.
    #expect(abs(node.bounds.origin.x - 518.854299367884) < 0.000_001)
    #expect(abs(node.bounds.origin.y - 399.099307965506) < 0.000_001)
    #expect(abs(node.bounds.size.width - 24.03079628837506) < 0.000_001)
    #expect(abs(node.bounds.size.height - 35.0451647905102) < 0.000_001)
    #expect(node.transform.rotation == 14)
    #expect(node.transform.scale.width == -1)
    #expect(node.transform.scale.height == 1)

    let points = path.points
    #expect(points.count == 3)
    #expect(points.allSatisfy { $0.cornerRadius == 0 && $0.cornerStyle == 0 })
    #expect(path.pointRadiusBehaviour == 1)
    #expect(path.isEdited == true)
    #expect(path.intent == .freeform)
    #expect(path.corners?.style == 0)
    #expect(path.corners?.radii == [0, 0, 0])
    #expect(points[0].curveMode == 1)
    #expect(points[0].inHandle == nil)
    #expect(points[0].outHandle == nil)
    #expect(points[1].curveMode == 2)
    #expect(points[1].inHandle != nil)
    #expect(points[1].outHandle != nil)
    // Normalize the serialized pair to EditorCore's renderer slots.
    #expect(abs((points[1].inHandle!.x - points[1].position.x) - (-4.592152874)) < 0.000_001)
    #expect(abs((points[1].inHandle!.y - points[1].position.y) - 4.940565213) < 0.000_001)
    #expect(abs((points[1].outHandle!.x - points[1].position.x) - 4.592152874) < 0.000_001)
    #expect(abs((points[1].outHandle!.y - points[1].position.y) - (-4.940565213)) < 0.000_001)
    #expect(points[2].curveMode == 2)
    #expect(points[2].inHandle != nil)
    #expect(points[2].outHandle != nil)
    #expect(node.strokes.isEmpty) // source border is explicitly disabled

    // Two segments have active Bézier handles; the Metal geometry input must
    // retain their sampled curve rather than collapsing back to three anchors.
    let mesh = GeometryBuilder.pathMesh(for: node.bounds, path: path)
    #expect(mesh.isClosed == false)
    #expect((mesh.contours.first?.count ?? 0) > points.count)
    // Open contours must retain the serialized anchors at both ends. Treating
    // an open path as cyclic can simplify an endpoint against a fabricated
    // last→first segment and change the Bézier's visible shape.
    let rendered = try #require(mesh.contours.first)
    #expect(abs(rendered.first!.x - points[0].position.x) < 0.000_001)
    #expect(abs(rendered.first!.y - points[0].position.y) < 0.000_001)
    #expect(abs(rendered.last!.x - points[2].position.x) < 0.000_001)
    #expect(abs(rendered.last!.y - points[2].position.y) < 0.000_001)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func loveOvalCopy44ImportsLayerContextOpacity() throws {
    let url = try ExternalSketchFixtures.url("love-is-in-the-air-viviane-valenta.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: url)
    let node = try #require(allNodes(imported.document.pages.flatMap(\.rootLayers)).first {
        $0.name == "Oval Copy 44"
    })
    #expect(abs(node.opacity - 0.406820388067336) < 0.000_001)
    #expect(node.fills.first?.opacity == 1)
    #expect(node.effects.contains { $0.kind == .layerBlur && $0.enabled })
    let renderNode = RenderNode(
        id: node.id, name: node.name, bounds: node.bounds, transform: node.transform,
        visibility: node.visibility, locked: node.locked, opacity: node.opacity,
        blendMode: node.blendMode, fills: node.fills, strokes: node.strokes,
        effects: node.effects, nodePayload: node.nodePayload, isMask: node.isMask
    )
    #expect(!GeometryBuilder.buildMesh(for: renderNode).triangles.isEmpty)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func lovePantsShadowPreservesSerializedPurpleAndOpacity() throws {
    let url = try ExternalSketchFixtures.url("love-is-in-the-air-viviane-valenta.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: url)
    let node = try #require(allNodes(imported.document.pages.flatMap(\.rootLayers)).first {
        $0.name == "Path 48"
    })
    let fill = try #require(node.fills.first)
    #expect(fill.opacity == 1)
    guard case let .rgba(red, green, blue, alpha) = fill.color else {
        Issue.record("Path 48 must retain its serialized RGBA fill")
        return
    }
    #expect(abs(red - 0.0823529411764707) < 0.000_001)
    #expect(abs(green - 0) < 0.000_001)
    #expect(abs(blue - 0.2823529411764706) < 0.000_001)
    #expect(abs(alpha - 1) < 0.000_001)
    // The purple shadow's reduced opacity is a layer context setting, not a
    // gray fill color. The renderer must consume this value exactly once.
    #expect(abs(node.opacity - 0.737878708612351) < 0.000_001)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func loveEditedRectangleRetainsRectangleTypeAndCustomNodes() throws {
    let url = try ExternalSketchFixtures.url("love-is-in-the-air-viviane-valenta.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: url)
    let node = try #require(allNodes(imported.document.pages.flatMap(\.rootLayers)).first {
        $0.name == "Rectangle" && abs($0.bounds.size.width - 62.0208333333333) < 0.001
    })
    guard case .rectangle(let rectangle) = node.nodePayload else {
        Issue.record("Edited Sketch Rectangle must retain its Rectangle payload")
        return
    }
    #expect(rectangle.customPath?.points.count == 5)
    #expect(rectangle.customPath?.points.contains { ($0.cornerRadius ?? 0) > 0 } == true)
    #expect(rectangle.customPath?.points.allSatisfy { $0.cornerStyle == 0 } == true)
    #expect(rectangle.customPath?.booleanOperation == 0)
    #expect(node.transform.scale.height == -1)
    let curvedAnchor = try #require(rectangle.customPath?.points.first { $0.curveMode == 2 })
    #expect(curvedAnchor.inHandle != nil)
    #expect(curvedAnchor.outHandle != nil)
    #expect(node.fills.isEmpty)
    let renderNode = RenderNode(
        id: node.id, name: node.name, bounds: node.bounds, transform: node.transform,
        visibility: node.visibility, locked: node.locked, opacity: node.opacity,
        blendMode: node.blendMode, fills: node.fills, strokes: node.strokes,
        effects: node.effects, nodePayload: node.nodePayload, isMask: node.isMask
    )
    let mesh = GeometryBuilder.buildMesh(for: renderNode)
    #expect(mesh.contours.first?.count ?? 0 > rectangle.customPath?.points.count ?? 0)

    let combinedShape = try #require(allNodes(imported.document.pages.flatMap(\.rootLayers)).first { candidate in
        candidate.name == "Combined Shape" && candidate.children.contains { $0.id == node.id }
    })
    let combinedRenderNode = RenderNode(
        id: combinedShape.id, name: combinedShape.name, bounds: combinedShape.bounds,
        transform: combinedShape.transform, visibility: combinedShape.visibility,
        locked: combinedShape.locked, opacity: combinedShape.opacity,
        blendMode: combinedShape.blendMode, fills: combinedShape.fills,
        strokes: combinedShape.strokes, effects: combinedShape.effects,
        nodePayload: combinedShape.nodePayload, isMask: combinedShape.isMask,
        children: combinedShape.children.map { child in
            RenderNode(
                id: child.id, name: child.name, bounds: child.bounds,
                transform: child.transform, visibility: child.visibility,
                locked: child.locked, opacity: child.opacity, blendMode: child.blendMode,
                fills: child.fills, strokes: child.strokes, effects: child.effects,
                nodePayload: child.nodePayload, isMask: child.isMask
            )
        }
    )
    let combinedMesh = GeometryBuilder.buildMesh(for: combinedRenderNode)
    #expect(combinedShape.fills.first?.color == .rgba(0.9592569470405579, 0.9558445811271667, 0.9558447003364563, 1))
    // The two closed Rectangle operands are both serialized as Union. Their
    // rendered mesh must contain the single resolved outer boundary so the
    // group stroke does not redraw their internal overlap.
    #expect(combinedMesh.contours.count == 1)
    #expect(!combinedMesh.triangles.isEmpty)
    let openCurveChildren = combinedShape.children.filter { child in
        guard case .path(let path) = child.nodePayload else { return false }
        return !path.isClosed
    }
    #expect(openCurveChildren.count == 2)
    // Sketch's native SVG export of this selected shapeGroup emits only the
    // resolved Combined Shape path. Open child paths are editor operands,
    // not independent visible strokes after the group owns its appearance.
    #expect(openCurveChildren.allSatisfy { $0.fills.isEmpty && $0.strokes.isEmpty })
}




@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func recreateVividDashboardPreservesSymbolMasksAndResizing() throws {
    let sampleURL = try ExternalSketchFixtures.url("recreate-vivid-dashboard.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let nodes = imported.document.pages.flatMap { allNodes($0.rootLayers) }
    let card = try #require(nodes.first {
        $0.name == "Fond/Accent" && abs($0.bounds.size.width - 260) < 0.001
    })
    let mask = try #require(card.children.first { $0.name == "Mask" })
    #expect(mask.isMask)
    let maskShape = try #require(mask.children.first)
    guard case .rectangle(let rectangle) = maskShape.nodePayload else {
        Issue.record("Dashboard card mask must resolve to a rectangle geometry.")
        return
    }
    // The source page uses Base / Medium-Radius (fixedRadius 10) with
    // resizingConstraint 63. The mask must follow the 260x125 instance,
    // otherwise the card paints as an unclipped square.
    #expect(abs(maskShape.bounds.size.width - card.bounds.size.width) < 0.001)
    #expect(abs(maskShape.bounds.size.height - card.bounds.size.height) < 0.001)
    #expect(rectangle.cornerRadius > 0)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func recreateVividDashboardCogUsesOuterSerializedPaintForNestedContours() throws {
    let sampleURL = try ExternalSketchFixtures.url("recreate-vivid-dashboard.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let cogs = imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .filter { $0.name == "Cog" }
    let cog = try #require(cogs.first {
        abs($0.bounds.size.width - 24) < 0.001
            && abs($0.bounds.size.height - 24) < 0.001
            && $0.bounds.origin.x > 1000
    })
    #expect(cog.fills.contains { fill in
        guard fill.enabled, case .rgba(let red, let green, let blue, let alpha) = fill.color else {
            return false
        }
        return abs(red - 0.788235294117647) < 0.000001
            && abs(green - 0.7843137254901961) < 0.000001
            && abs(blue - 0.87843137254902) < 0.000001
            && abs(alpha - 1) < 0.000001
    })
    #expect(cog.children.allSatisfy { descendant in
        allNodes(in: descendant).allSatisfy { $0.fills.isEmpty && $0.strokes.isEmpty && $0.effects.isEmpty }
    })

    func renderNode(_ node: DesignNode) -> RenderNode {
        RenderNode(
            id: node.id,
            name: node.name,
            bounds: node.bounds,
            transform: node.transform,
            visibility: node.visibility,
            locked: node.locked,
            opacity: node.opacity,
            blendMode: node.blendMode,
            fills: node.fills,
            strokes: node.strokes,
            effects: node.effects,
            nodePayload: node.nodePayload,
            isMask: node.isMask,
            children: node.children.map(renderNode)
        )
    }
    #expect(!GeometryBuilder.buildMesh(for: renderNode(cog)).triangles.isEmpty)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func recreateVividDashboardPreviewKeepsGroupFillOutOfArtboardBackground() throws {
    let sampleURL = try ExternalSketchFixtures.url("recreate-vivid-dashboard.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let preview = try #require(imported.document.pages
        .flatMap(\.rootLayers)
        .first { $0.name == "SAS Preview" })

    guard case .artboard(let artboard) = preview.nodePayload else {
        Issue.record("SAS Preview must remain the page artboard container.")
        return
    }
    #expect(!artboard.backgroundEnabled)
    #expect(preview.fills.contains { $0.enabled })

    let mask = try #require(allNodes(in: preview).first { $0.name == "Mask" })
    #expect(mask.isMask)
    guard case .path = mask.nodePayload else {
        Issue.record("SAS Preview Mask must preserve its edited four-point path.")
        return
    }
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func glassTutorialPreservesImagePatternModeAndTileScale() throws {
    let sampleURL = try ExternalSketchFixtures.url("glassmorphism-tutorial-tiago.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let noiseFill = try #require(imported.document.pages
        .flatMap({ allNodes($0.rootLayers) })
        .flatMap(\.fills)
        .first {
            $0.kind == .image
                && $0.pattern.image?.data != nil
                && $0.pattern.imagePatternFillType == 0
        })

    // The tutorial's front glass layer serializes a tile image fill, not a
    // stretched image. These source values must reach the Metal fill pass.
    #expect(noiseFill.pattern.imagePatternFillType == 0)
    #expect(abs(noiseFill.pattern.scale - 0.2038020833333333) < 1e-12)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func glassTutorialClassifiesSingularBackgroundBlur() throws {
    let sampleURL = try ExternalSketchFixtures.url("glassmorphism-tutorial-tiago.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let allImportedNodes = imported.document.pages.flatMap { allNodes($0.rootLayers) }
    var glassLayer: DesignNode?
    for node in allImportedNodes {
        let hasSourcePattern = node.fills.contains { fill in
            fill.kind == .image && fill.pattern.image?.data != nil
                && fill.pattern.imagePatternFillType == 0
        }
        if abs(node.bounds.size.width - 395) < 1e-9
            && abs(node.bounds.size.height - 395) < 1e-9
            && hasSourcePattern {
            glassLayer = node
            break
        }
    }
    let selectedGlassLayer = try #require(glassLayer)
    let blur = try #require(selectedGlassLayer.effects.first {
        $0.kind == EditorCore.EffectStyle.Kind.backgroundBlur
    })

    guard case .rectangle(let rectangle) = selectedGlassLayer.nodePayload else {
        Issue.record("The tutorial glass layer must remain a rectangle payload.")
        return
    }

    // Source: style.blur = { isEnabled: true, type: 3, radius: 16 }.
    // Preserve the serialized effect kind and enabled state.
    #expect(blur.enabled)
    #expect(blur.blur > 0)
    // Source: Rectangle.fixedRadius = 94. This geometry is also the backdrop
    // stencil; losing it changes both the visible shape and blur boundary.
    #expect(abs(rectangle.cornerRadius - 94) < 1e-9)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func glassTutorialKeepsLayerBlurSeparateFromBackgroundBlur() throws {
    let sampleURL = try ExternalSketchFixtures.url("glassmorphism-tutorial-tiago.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let nodes = imported.document.pages.flatMap { allNodes($0.rootLayers) }
    let glassmorphism = try #require(nodes.first { $0.name == "Glassmorphism" })
    let dept = try #require(nodes.first { $0.name == "Dept" })

    // Source JSON: Glassmorphism.style.blurs[0].type == 3,
    // Dept.style.blurs[0].type == 0. The latter also carries distortion and
    // depth fields, which must not promote a layer blur to a backdrop effect.
    #expect(glassmorphism.effects.contains { $0.kind == .backgroundBlur })
    #expect(dept.effects.contains { $0.kind == .layerBlur })
    #expect(!dept.effects.contains { $0.kind.isBackdropEffect })

    let deptBlur = try #require(dept.effects.first { $0.kind == .layerBlur })
    #expect(abs(deptBlur.blur - 1.509433962264151) < 1e-12)
    #expect(dept.strokes.count == 1)
    #expect(dept.strokes[0].enabled)
    #expect(dept.strokes[0].position == .center)
    #expect(abs(dept.strokes[0].width - 2.981132075471698) < 1e-12)
    #expect(dept.fills.allSatisfy { !$0.enabled })
    #expect(dept.effects.allSatisfy { $0.kind != .shadow && $0.kind != .innerShadow })
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func glassTutorialPreservesGlassAppearanceAttributes() throws {
    let sampleURL = try ExternalSketchFixtures.url("glassmorphism-tutorial-tiago.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let nodes = imported.document.pages.flatMap { allNodes($0.rootLayers) }
    let glass = try #require(nodes.first { $0.name == "Glassmorphism" })
    let border = try #require(glass.strokes.first)
    let outer = try #require(glass.effects.first { $0.kind == .shadow })
    let inner = glass.effects.filter { $0.kind == .innerShadow }

    #expect(border.position == .inside)
    #expect(abs(border.width - 1.509433962264151) < 1e-12)
    #expect(border.gradient?.stops.count == 4)
    #expect(glass.fills.map(\.kind) == [.linearGradient, .image])
    #expect(abs(glass.fills[1].opacity - 0.1) < 1e-12)

    #expect(abs(outer.opacity - 0.1190996503496504) < 1e-12)
    #expect(outer.color == .rgba(0, 0, 0, 1))
    #expect(inner.count == 2)
    #expect(abs(inner[0].opacity - 0.6458424388111889) < 1e-12)
    #expect(abs(inner[0].offsetY - 2) < 1e-12)
    #expect(abs(inner[1].opacity - 1) < 1e-12)
    #expect(abs(inner[1].offsetY + 2) < 1e-12)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func fheoryWelcomePreservesSourceHierarchyAndExplicitClipping() throws {
    let sampleURL = try ExternalSketchFixtures.url("fheory-financial-ios-ui-kit-anil-ozsoy.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let welcome = try #require(imported.document.pages
        .flatMap({ allNodes($0.rootLayers) })
        .first { $0.name == "Welcome" })
    guard case .artboard(let artboard) = welcome.nodePayload else {
        Issue.record("Welcome must remain the serialized artboard container.")
        return
    }
    #expect(artboard.clipsContent)
    let welcomeChildNames = Set(welcome.children.map(\.name))
    #expect(welcomeChildNames.isSuperset(of: [
        "Bitmap", "Onboarding 1", "Transactions", "Home Copy", "Accounts", "Spendings",
        "FHEORY", "Sketch", "Figma", "Combined Shape"
    ]))
    let combined = try #require(welcome.children.first { $0.name == "Combined Shape" })
    #expect(combined.children.map(\.name) == ["Polygon", "Path 7", "Path 7 Copy"])
    #expect(combined.children.contains { !$0.children.isEmpty })

    let fheory = try #require(welcome.children.first { $0.name == "FHEORY" })
    #expect(fheory.children.count == 8)
    #expect(fheory.fills.count == 1)
    #expect(fheory.fills[0].enabled)
    #expect(fheory.children.allSatisfy { $0.fills.isEmpty && $0.strokes.isEmpty })

    func renderNode(_ node: DesignNode) -> RenderNode {
        RenderNode(
            id: node.id, name: node.name, bounds: node.bounds,
            transform: node.transform, visibility: node.visibility,
            locked: node.locked, opacity: node.opacity, blendMode: node.blendMode,
            fills: node.fills, strokes: node.strokes, effects: node.effects,
            nodePayload: node.nodePayload, isMask: node.isMask,
            children: node.children.map(renderNode)
        )
    }

    let mesh = GeometryBuilder.buildMesh(for: renderNode(fheory))
    #expect(!mesh.triangles.isEmpty)
    // These bands correspond to the source frames of E and O. They must both
    // produce geometry; neither contour may disappear during fill evaluation.
    let centroidXs = mesh.triangles.map { triangle in
        (triangle.a.x + triangle.b.x + triangle.c.x) / 3
    }
    #expect(centroidXs.contains { $0 > 531 && $0 < 605 })
    #expect(centroidXs.contains { $0 > 624 && $0 < 732 })
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func welcomeSketchLogoPreservesSerializedPaintLayers() throws {
    let sampleURL = try ExternalSketchFixtures.url("fheory-financial-ios-ui-kit-anil-ozsoy.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let welcome = try #require(imported.document.pages
        .flatMap({ allNodes($0.rootLayers) })
        .first { $0.name == "Welcome" })
    let sketch = try #require(welcome.children.first { $0.name == "Sketch" })
    #expect(sketch.children.map(\.name) == ["Oval", "sketch-symbol"])

    let symbol = try #require(sketch.children.first { $0.name == "sketch-symbol" })
    #expect(symbol.children.map(\.name) == ["Path", "Group", "Group"])
    let gem = try #require(symbol.children.first { $0.name == "Path" })
    #expect(gem.fills.contains { $0.enabled && $0.color == .rgba(0.9921568627450981, 0.7019607843137254, 0, 1) })
    guard case .path(let gemPath) = gem.nodePayload else {
        Issue.record("The Sketch logo base must remain a path.")
        return
    }
    #expect(gemPath.isClosed)
    #expect(gemPath.contours.first?.points.count == 6)
    let gemMesh = GeometryBuilder.buildMesh(for: RenderNode(
        id: gem.id,
        name: gem.name,
        bounds: gem.bounds,
        transform: gem.transform,
        visibility: gem.visibility,
        locked: gem.locked,
        opacity: gem.opacity,
        blendMode: gem.blendMode,
        fills: gem.fills,
        strokes: gem.strokes,
        effects: gem.effects,
        nodePayload: gem.nodePayload,
        isMask: gem.isMask,
        children: []
    ))
    #expect(!gemMesh.triangles.isEmpty)
    let gemYValues = gemMesh.triangles.flatMap { [$0.a.y, $0.b.y, $0.c.y] }
    #expect(gemYValues.min() ?? 0 < gem.bounds.minY + 1)
    #expect(gemYValues.max() ?? 0 > gem.bounds.maxY - 1)

    for group in symbol.children.dropFirst().dropLast() {
        #expect(group.children.allSatisfy { child in
            child.fills.contains(where: \.enabled)
        })
    }
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func importedMacOSTemplateMenuItemsPreserveNestedSymbolContent() throws {
    let sampleURL = try ExternalSketchFixtures.url("macOS Design Template.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    #expect(imported.document.embeddedFonts.contains { $0.postscriptNames.contains("SFPro-Medium") })
    let menuItems = imported.document.pages.flatMap(\.rootLayers).flatMap(allNodes).filter { $0.name == "Menu Item" }
    #expect(menuItems.count >= 20)

    let importedMenuText = Set(menuItems.flatMap(allNodes(in:)).compactMap { node -> String? in
        guard node.visibility, case .text(let text) = node.nodePayload else { return nil }
        return text.content
    })
    #expect(importedMenuText.isSuperset(of: [
        "New Folder", "Get Info", "Change Wallpaper...", "Copy", "Paste",
        "Select All", "Use Stacks", "Clean Up By", "Kind", "Date Modified",
        "Date Created", "Size", "Tags"
    ]))
    let submenus = imported.document.pages.flatMap(\.rootLayers).flatMap(allNodes).filter { $0.name == "Submenu" }
    let submenu = try #require(submenus.first { $0.bounds.size == Size2D(width: 119, height: 154) })
    let submenuItems = submenu.children.filter { $0.name == "Menu Item" }
    #expect(!submenuItems.isEmpty)
    let selectedText = submenuItems
        .flatMap(allNodes(in:))
        .compactMap { node -> String? in
            guard node.visibility, case .text(let text) = node.nodePayload else { return nil }
            return text.content
        }
    #expect(selectedText.contains("Name"))
    #expect(submenuItems.allSatisfy { item in
        item.children.filter { $0.name == "Shortcut" || $0.name == "Symbol" }.allSatisfy { !$0.visibility }
    })
    #expect(submenuItems.allSatisfy { item in
        item.children.contains { child in
            guard child.visibility, case .text(let text) = child.nodePayload else { return false }
            return !text.content.isEmpty
        }
    })
    let submenuText = submenuItems
        .flatMap(allNodes(in:))
        .compactMap { node -> TextData? in
            guard node.visibility, case .text(let text) = node.nodePayload else { return nil }
            return text
        }
    #expect(submenuText.contains { $0.content == "Name" && $0.fontName == "SFPro-Medium" && $0.fontSize == 13 })
    #expect(submenuText.contains { $0.content == "Date Modified" && !$0.isFixedWidth })

    let mainMenuText = menuItems
        .flatMap(allNodes(in:))
        .compactMap { node -> TextData? in
            guard node.visibility, case .text(let text) = node.nodePayload else { return nil }
            return text
        }
    #expect(mainMenuText.contains { $0.content == "Change Wallpaper..." && !$0.isFixedWidth })

    let separators = imported.document.pages
        .flatMap(\.rootLayers)
        .flatMap(allNodes)
        .filter { $0.name == "Separator" }
    #expect(!separators.isEmpty)
    let separatorRules = separators
        .flatMap(allNodes(in:))
        .filter { node in
            node.visibility && node.bounds.size.height <= 2 && !node.fills.isEmpty
        }
    #expect(separatorRules.contains { node in
        node.fills.contains { fill in
            fill.color == .rgba(0.9, 0.9, 0.9, 1) && fill.blendMode == "plusDarker"
        }
    })

    let copy = try #require(menuItems.first(where: { node in
        allNodes(in: node).contains { child in
            if case .text(let text) = child.nodePayload {
                return text.content == "Copy"
            }
            return false
        }
    }))
    let copyTexts = allNodes(in: copy).compactMap { node -> String? in
        guard case .text(let text) = node.nodePayload else { return nil }
        return node.visibility ? text.content : nil
    }
    #expect(copyTexts.contains("Copy"))
    #expect(copyTexts.contains("C"))
    #expect(!copyTexts.contains("New Folder"))
    let copyText = try #require(allNodes(in: copy).first { node in
        guard case .text(let text) = node.nodePayload else { return false }
        return text.content == "Copy"
    })
    guard case .text(let copyTextData) = copyText.nodePayload else {
        Issue.record("Expected Copy text payload")
        return
    }
    #expect(copyTextData.fontName == "SFPro-Medium")
    let copyGlyphText = try #require(allNodes(in: copy).first { node in
        guard case .text(let text) = node.nodePayload else { return false }
        return text.content.unicodeScalars.contains { $0.value >= 0xF0000 }
    })
    guard case .text(let copyGlyphTextData) = copyGlyphText.nodePayload else {
        Issue.record("Expected a private-use glyph text payload")
        return
    }
    #expect(copyGlyphTextData.fontFeatures.contains {
        $0.typeIdentifier == 35 && $0.selectorIdentifier == 30
    })
    #expect(copyGlyphTextData.kerning == -0.2)
    #expect(copy.fills.isEmpty)
    let nestedMenuSymbols = allNodes(in: copy).filter { node in
        if case .symbolInstance = node.nodePayload {
            return node.name == "Shortcut" || node.name == "Symbol"
        }
        return false
    }
    #expect(nestedMenuSymbols.allSatisfy { $0.fills.isEmpty })
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func importedMacOSTemplatePreservesMenuGlassStyle() throws {
    let sampleURL = try ExternalSketchFixtures.url("macOS Design Template.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let menus = imported.document.pages.flatMap(\.rootLayers).flatMap(allNodes).filter { $0.name == "Menu" }
    #expect(menus.count >= 2)
    let menuCandidate = menus.first { node in
        node.bounds.size.width == 200 && node.bounds.size.height == 208
    }
    let menu = try #require(menuCandidate)

    #expect(menu.fills.count == 2)
    #expect(menu.fills.map(\.blendMode) == ["overlay", "normal"])
    #expect(menu.fills[0].color == .rgba(0.6, 0.6, 0.6, 1))
    #expect(menu.fills[1].color == .rgba(1, 1, 1, 0.35))
    #expect(menu.effects.filter { $0.kind == .glass }.count == 1)
    #expect(menu.effects.filter { $0.kind == .shadow }.count == 2)
    #expect(menu.effects.filter { $0.kind == .innerShadow }.count == 1)
    guard case .group(let group) = menu.nodePayload else {
        Issue.record("Expected imported menu group")
        return
    }
    #expect(group.cornerRadius == 12)
    #expect(group.cornerStyle == .smooth)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func importedMacOSTemplateRetainsFontsAcrossPackageRoundTrip() throws {
    let sampleURL = try ExternalSketchFixtures.url("macOS Design Template.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let packageURL = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
        .appendingPathComponent("Imported.vdesign", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: packageURL.deletingLastPathComponent()) }

    _ = try DocumentPackageStore.save(document: imported.document, to: packageURL, documentID: UUID())
    let loaded = try DocumentPackageStore.load(from: packageURL)

    #expect(loaded.archive.document.embeddedFonts.contains { $0.postscriptNames.contains("SFPro-Medium") })
    let textContents = Set(loaded.archive.document.pages.flatMap(\.rootLayers).flatMap(allNodes).compactMap { node -> String? in
        guard node.visibility, case .text(let text) = node.nodePayload else { return nil }
        return text.content
    })
    #expect(textContents.isSuperset(of: ["Copy", "Paste", "Kind", "Date Modified", "Tags"]))
}

private func allNodes(in node: DesignNode) -> [DesignNode] {
    [node] + node.children.flatMap(allNodes)
}

private func allNodes(_ roots: [DesignNode]) -> [DesignNode] {
    roots.flatMap(allNodes)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchSharedSwatchesImportAsColorVariablesAndBindText() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let titles = try #require(imported.document.documentSettings.colorVariables.first { $0.name == "Titles" })
    #expect(titles.id.rawValue == "FAFA4CC5-64CD-4355-9490-B8BCA967E45C")
    let boundText = imported.document.pages.flatMap(\.rootLayers).flatMap(allNodes).first { node in
        guard case .text = node.nodePayload else { return false }
        return node.fills.contains { $0.colorVariableID == titles.id }
    }
    #expect(boundText != nil)
}


@Test func sketchPagesFollowDocumentReferenceOrder() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let pagesDirectory = root.appendingPathComponent("pages", isDirectory: true)
    try FileManager.default.createDirectory(at: pagesDirectory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let firstPageID = "11111111-1111-1111-1111-111111111111"
    let secondPageID = "22222222-2222-2222-2222-222222222222"
    let thirdPageID = "33333333-3333-3333-3333-333333333333"
    try writeJSON([
        "pagesAndArtboards": [
            firstPageID: ["name": "First"],
            secondPageID: ["name": "Second"],
            thirdPageID: ["name": "Third"]
        ]
    ], to: root.appendingPathComponent("meta.json"))
    try writeJSON([
        "pages": [
            ["_ref": "pages/\(thirdPageID)"],
            ["_ref": "pages/\(firstPageID)"],
            ["_ref": "pages/\(secondPageID)"]
        ]
    ], to: root.appendingPathComponent("document.json"))

    for (id, name) in [(firstPageID, "First"), (secondPageID, "Second"), (thirdPageID, "Third")] {
        try writeJSON([
            "_class": "page",
            "do_objectID": id,
            "name": name,
            "layers": []
        ], to: pagesDirectory.appendingPathComponent("\(id).json"))
    }

    let imported = try SketchDocumentImporter.importDocument(from: root)
    #expect(imported.document.pages.map(\.name) == ["Third", "First", "Second"])
}

@Test func sketchRectangleImageFillsPreserveImageReferences() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)

    let pageID = "11111111-1111-1111-1111-111111111111"
    let rectID = "22222222-2222-2222-2222-222222222222"

    try writeJSON([
        "name": "Pattern Image",
        "pagesAndArtboards": [pageID: ["name": "Page 1"]]
    ], to: root.appendingPathComponent("meta.json"))
    try writeJSON(["_class": "document"], to: root.appendingPathComponent("document.json"))
    try writeJSON([
        "_class": "page",
        "do_objectID": pageID,
        "name": "Page 1",
        "layers": [[
            "_class": "rectangle",
            "do_objectID": rectID,
            "name": "Rectangle",
            "frame": ["x": 0, "y": 0, "width": 120, "height": 80],
            "style": [
                "fills": [[
                    "isEnabled": true,
                    "fillType": 4,
                    "image": [
                        "_class": "MSJSONFileReference",
                        "_ref": "images/missing-image.png"
                    ]
                ]]
            ]
        ]]
    ], to: root.appendingPathComponent("pages/page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let rectangle = try #require(imported.document.pages.first?.rootLayers.first)
    #expect(rectangle.nodePayload == .rectangle(.init(cornerRadius: 0, cornerSmoothing: 0.6)))
    #expect(rectangle.fills.contains { $0.kind == .image && $0.pattern.image?.fileName == "missing-image.png" })
    #expect(rectangle.fills.first?.pattern.image?.data == nil)
    #expect(!rectangle.isImageComponent)
    #expect(rectangle.containsImageContent)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func boutiqueDuPainPreservesImageAssetsAndTextBoxWrapping() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let nodes = imported.document.pages.flatMap(\.rootLayers).flatMap(allNodes)

    let image = try #require(nodes.first { $0.name == "louise-lyshoj-WHJTaLqonkU-unsplash" })
    #expect(image.visibility)
    guard case .image(let imageData) = image.nodePayload else {
        Issue.record("Expected the Sketch bitmap to remain an image node")
        return
    }

    #expect(imageData.data?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true)
    #expect(imageData.data?.isEmpty == false)

    let imageFillNode = try #require(nodes.first { node in
        node.fills.contains { $0.kind == .image && $0.pattern.image?.data?.isEmpty == false }
    })
    #expect(imageFillNode.fills.contains { fill in
        fill.kind == .image && fill.pattern.image?.data?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true
    })

    let imageInstance = try #require(nodes.first { node in
        guard node.name == "Fond/Image" else { return false }
        if case .symbolInstance = node.nodePayload { return true }
        return false
    })
    let overriddenRectangle = try #require(allNodes(in: imageInstance).first { $0.name == "Rectangle" })
    #expect(overriddenRectangle.fills.contains { fill in
        fill.kind == .image
            && fill.pattern.image?.fileName == "e4c7f3a380e46b87322fb8064f7f392d27a759a9.png"
            && fill.pattern.image?.data?.isEmpty == false
    })

    let description = try #require(nodes.first { $0.name == "This BIO flour is gr" })
    guard case .text(let text) = description.nodePayload else {
        Issue.record("Expected the description to remain a text node")
        return
    }
    #expect(text.isFixedWidth)
    #expect(description.bounds.size == Size2D(width: 327, height: 56))
}

@Test func sketchSymbolInstanceExcludesMasterPreviewBackgroundWhenDisabled() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)
    let pageID = "11111111-1111-1111-1111-111111111111"
    let masterID = "22222222-2222-2222-2222-222222222222"
    let instanceID = "33333333-3333-3333-3333-333333333333"
    let textID = "44444444-4444-4444-4444-444444444444"
    let previewBackground: [String: Any] = ["red": 0.8, "green": 0.9, "blue": 1.0, "alpha": 1.0]

    try writeJSON([
        "name": "Symbol Background",
        "pagesAndArtboards": [pageID: ["name": "Page 1"]]
    ], to: root.appendingPathComponent("meta.json"))
    try writeJSON(["_class": "document"], to: root.appendingPathComponent("document.json"))
    try writeJSON([
        "_class": "page",
        "do_objectID": pageID,
        "name": "Page 1",
        "layers": [
            [
                "_class": "symbolMaster",
                "do_objectID": masterID,
                "symbolID": masterID,
                "name": "Menu Item Master",
                "frame": ["x": 0, "y": 0, "width": 160, "height": 24],
                "hasBackgroundColor": true,
                "includeBackgroundColorInInstance": false,
                "backgroundColor": previewBackground,
                "style": [
                    "fills": [["enabled": true, "fillType": 0, "color": previewBackground]],
                    "corners": ["radii": [12], "style": 1, "smoothing": 0.72]
                ],
                "layers": [[
                    "_class": "text",
                    "do_objectID": textID,
                    "name": "Item",
                    "frame": ["x": 18, "y": 4, "width": 70, "height": 16],
                    "attributedString": ["string": "Copy"],
                    "style": [:]
                ]]
            ],
            [
                "_class": "symbolInstance",
                "do_objectID": instanceID,
                "symbolID": masterID,
                "name": "Menu Item",
                "frame": ["x": 100, "y": 100, "width": 160, "height": 24]
            ]
        ]
    ], to: root.appendingPathComponent("pages/page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let instance = try #require(allNodes(imported.document.pages[0].rootLayers).first { $0.id.rawValue.uuidString.uppercased() == instanceID })
    #expect(instance.fills.isEmpty)
    guard case .symbolInstance(let symbol) = instance.nodePayload else {
        Issue.record("Expected imported symbol instance")
        return
    }
    #expect(symbol.cornerRadius == 12)
    #expect(symbol.cornerStyle == .smooth)
    #expect(symbol.cornerSmoothing == 0.72)
    #expect(allNodes(in: instance).contains { node in
        guard case .text(let text) = node.nodePayload else { return false }
        return text.content == "Copy"
    })
}

@Test func sketchSymbolInstanceIncludesMasterBackgroundOnlyWhenExplicitlyEnabled() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)
    let pageID = "55555555-5555-5555-5555-555555555555"
    let masterID = "66666666-6666-6666-6666-666666666666"
    let instanceID = "77777777-7777-7777-7777-777777777777"
    let background: [String: Any] = ["red": 0.1, "green": 0.2, "blue": 0.3, "alpha": 0.8]

    try writeJSON([
        "name": "Symbol Background Inclusion",
        "pagesAndArtboards": [pageID: ["name": "Page 1"]]
    ], to: root.appendingPathComponent("meta.json"))
    try writeJSON(["_class": "document"], to: root.appendingPathComponent("document.json"))
    try writeJSON([
        "_class": "page",
        "do_objectID": pageID,
        "name": "Page 1",
        "layers": [
            [
                "_class": "symbolMaster",
                "do_objectID": masterID,
                "symbolID": masterID,
                "name": "Dock Source",
                "frame": ["x": 0, "y": 0, "width": 100, "height": 40],
                "includeBackgroundColorInInstance": true,
                "style": ["fills": [["isEnabled": true, "fillType": 0, "color": background]], "corners": ["radii": [10]]],
                "layers": []
            ],
            [
                "_class": "symbolInstance",
                "do_objectID": instanceID,
                "symbolID": masterID,
                "name": "Dock",
                "frame": ["x": 0, "y": 0, "width": 100, "height": 40]
            ]
        ]
    ], to: root.appendingPathComponent("pages/page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let instance = try #require(allNodes(imported.document.pages[0].rootLayers).first { $0.id.rawValue.uuidString.uppercased() == instanceID })
    #expect(instance.fills.count == 1)
    #expect(instance.fills[0].enabled)
    #expect(instance.fills[0].kind == .solid)
}

@Test func sketchForeignTextStyleUsesLocalSharedStyleAndSharedObjectID() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)
    let pageID = "AAAAAAAA-1111-1111-1111-111111111111"
    let styleID = "BBBBBBBB-2222-2222-2222-222222222222"

    try writeJSON([
        "name": "Foreign Text Style",
        "pagesAndArtboards": [pageID: ["name": "Page 1"]]
    ], to: root.appendingPathComponent("meta.json"))
    try writeJSON([
        "_class": "document",
        "foreignTextStyles": [[
            "_class": "MSImmutableForeignTextStyle",
            "remoteStyleID": styleID,
            "localSharedStyle": [
                "do_objectID": styleID,
                "value": [
                    "textStyle": [
                        "encodedAttributes": [
                            "MSAttributedStringFontAttribute": ["name": "SFPro-Medium", "size": 13],
                            "kerning": -0.2
                        ]
                    ]
                ]
            ]
        ]]
    ], to: root.appendingPathComponent("document.json"))
    try writeJSON([
        "_class": "page",
        "do_objectID": pageID,
        "name": "Page 1",
        "layers": [[
            "_class": "text",
            "do_objectID": "CCCCCCCC-3333-3333-3333-333333333333",
            "name": "Menu Label",
            "frame": ["x": 0, "y": 0, "width": 80, "height": 20],
            "attributedString": ["string": "Copy"],
            "style": ["sharedObjectID": styleID]
        ]]
    ], to: root.appendingPathComponent("pages/page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let text = try #require(imported.document.pages[0].rootLayers.first)
    guard case .text(let payload) = text.nodePayload else {
        Issue.record("Expected imported text node")
        return
    }
    #expect(payload.fontName == "SFPro-Medium")
    #expect(payload.fontSize == 13)
    #expect(payload.kerning == -0.2)
}

@Test func sketchEffectsHonorIsEnabledAndInnerShadowFlags() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)
    let pageID = "DDDDDDDD-4444-4444-4444-444444444444"

    try writeJSON(["name": "Effects", "pagesAndArtboards": [pageID: ["name": "Page 1"]]], to: root.appendingPathComponent("meta.json"))
    try writeJSON(["_class": "document"], to: root.appendingPathComponent("document.json"))
    try writeJSON([
        "_class": "page", "do_objectID": pageID, "name": "Page 1", "layers": [[
            "_class": "group", "do_objectID": "EEEEEEEE-5555-5555-5555-555555555555", "name": "Menu",
            "frame": ["x": 0, "y": 0, "width": 100, "height": 80],
            "style": [
                "fills": [
                    ["isEnabled": false, "fillType": 0, "color": ["red": 1, "green": 0, "blue": 0, "alpha": 1]],
                    ["isEnabled": true, "fillType": 0, "color": ["red": 1, "green": 1, "blue": 1, "alpha": 0.35]]
                ],
                "shadows": [
                    ["isEnabled": true, "isInnerShadow": false, "blurRadius": 8, "spread": -3, "offsetX": 0, "offsetY": 4, "color": ["red": 0, "green": 0, "blue": 0, "alpha": 0.2], "contextSettings": ["blendMode": 7]],
                    ["isEnabled": true, "isInnerShadow": true, "blurRadius": 2, "offsetX": 0, "offsetY": 1, "color": ["red": 1, "green": 1, "blue": 1, "alpha": 0.6]],
                    ["isEnabled": false, "isInnerShadow": true, "blurRadius": 9, "color": ["red": 1, "green": 0, "blue": 0, "alpha": 1]]
                ]
            ]
        ]]
    ], to: root.appendingPathComponent("pages/page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let menu = try #require(imported.document.pages[0].rootLayers.first)
    #expect(menu.fills.count == 1)
    #expect(menu.effects.filter { $0.kind == .shadow }.count == 1)
    #expect(menu.effects.filter { $0.kind == .innerShadow }.count == 1)
    let outerShadow = try #require(menu.effects.first { $0.kind == .shadow })
    #expect(outerShadow.spread == -3)
    #expect(outerShadow.blendMode == "overlay")
}

@Test func sketchGradientsPreserveGeometryAndSubtype() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)
    let pageID = "AAAABBBB-1111-2222-3333-444444444444"

    try writeJSON(["name": "Gradient Geometry", "pagesAndArtboards": [pageID: ["name": "Page 1"]]], to: root.appendingPathComponent("meta.json"))
    try writeJSON(["_class": "document"], to: root.appendingPathComponent("document.json"))
    try writeJSON([
        "_class": "page", "do_objectID": pageID, "name": "Page 1", "layers": [
            gradientLayer(id: "LINEAR", name: "Linear", gradientType: 0, from: "{0.2, 0.3}", to: "{0.8, 0.7}", ellipseLength: 1),
            gradientLayer(id: "RADIAL", name: "Radial", gradientType: 1, from: "{0.3, 0.4}", to: "{0.8, 0.4}", ellipseLength: 0.6),
            gradientLayer(id: "ANGULAR", name: "Angular", gradientType: 2, from: "{0.5, 0.5}", to: "{1, 0.5}", ellipseLength: 1),
            gradientLayer(id: "RADIAL_DEFAULT_CIRCLE", name: "Radial default circle", gradientType: 1, from: "{0.5, 0.5}", to: "{1, 0.5}", ellipseLength: 0)
        ]
    ], to: root.appendingPathComponent("pages/page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let fills = try imported.document.pages[0].rootLayers.map { try #require($0.fills.first) }
    #expect(fills.map(\.kind) == [.linearGradient, .radialGradient, .angularGradient, .radialGradient])
    #expect(fills[0].gradient.fromX == 0.2)
    #expect(fills[0].gradient.fromY == 0.3)
    #expect(fills[0].gradient.toX == 0.8)
    #expect(fills[0].gradient.toY == 0.7)
    #expect(fills[1].gradient.ellipseLength == 0.6)
    #expect(fills[3].gradient.ellipseLength == 1)
}

private func gradientLayer(
    id: String,
    name: String,
    gradientType: Int,
    from: String,
    to: String,
    ellipseLength: Double
) -> [String: Any] {
    [
        "_class": "rectangle", "do_objectID": id, "name": name,
        "frame": ["x": 0, "y": 0, "width": 100, "height": 100],
        "style": ["fills": [[
            "isEnabled": true, "fillType": 1,
            "gradient": [
                "gradientType": gradientType,
                "from": from,
                "to": to,
                "elipseLength": ellipseLength,
                "stops": [
                    ["position": 0, "color": ["red": 1, "green": 1, "blue": 1, "alpha": 1]],
                    ["position": 1, "color": ["red": 0, "green": 0, "blue": 0, "alpha": 1]]
                ]
            ]
        ]]]
    ]
}

@Test func sketchDirectoryImportBuildsDocumentHierarchy() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)

    let pageID = "11111111-1111-1111-1111-111111111111"
    let artboardID = "22222222-2222-2222-2222-222222222222"
    let rectangleID = "33333333-3333-3333-3333-333333333333"

    let meta: [String: Any] = [
        "name": "Imported Sketch",
        "pagesAndArtboards": [
            pageID: [
                "name": "Page 1"
            ]
        ]
    ]
    let document: [String: Any] = [
        "_class": "document"
    ]
    let page: [String: Any] = [
        "_class": "page",
        "do_objectID": pageID,
        "name": "Page 1",
        "layers": [
            [
                "_class": "artboard",
                "do_objectID": artboardID,
                "name": "Artboard",
                "frame": ["x": 24, "y": 32, "width": 160, "height": 120],
                "hasBackgroundColor": true,
                "hasClippingMask": true,
                "layers": [
                    [
                        "_class": "rectangle",
                        "do_objectID": rectangleID,
                        "name": "Rectangle",
                        "frame": ["x": 40, "y": 48, "width": 48, "height": 32],
                        "style": [
                            "fills": [
                                [
                                    "enabled": true,
                                    "fillType": 0,
                                    "color": ["red": 1, "green": 0, "blue": 0, "alpha": 1]
                                ]
                            ],
                            "borders": []
                        ]
                    ]
                ]
            ]
        ]
    ]

    try writeJSON(meta, to: root.appendingPathComponent("meta.json"))
    try writeJSON(document, to: root.appendingPathComponent("document.json"))
    try writeJSON(page, to: root.appendingPathComponent("pages").appendingPathComponent("page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)

    #expect(imported.format == .sketch)
    #expect(imported.sourceURL == root.standardizedFileURL)
    #expect(imported.document.metadata.name == "Imported Sketch")
    #expect(imported.document.pages.count == 1)

    let pageLayer = imported.document.pages[0].rootLayers.first
    #expect(pageLayer?.name == "Artboard")
    #expect(pageLayer?.nodePayload.isArtboardContainer == true)
    #expect(pageLayer?.children.count == 1)
    #expect(pageLayer?.children.first?.name == "Rectangle")
    #expect(pageLayer?.children.first?.nodePayload == .rectangle(.init(cornerRadius: 0, cornerSmoothing: 0.6)))
}

@Test func sketchBitmapSymbolDoesNotCreateOpaqueMasterBackground() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)

    let pageID = "12121212-1212-1212-1212-121212121212"
    let instanceID = "34343434-3434-3434-3434-343434343434"
    let symbolID = "56565656-5656-5656-5656-565656565656"
    let masterID = "78787878-7878-7878-7878-787878787878"
    let bitmapID = "90909090-9090-9090-9090-909090909090"

    let meta: [String: Any] = [
        "name": "Bitmap Symbol",
        "pagesAndArtboards": [pageID: ["name": "Page 1"]]
    ]
    let document: [String: Any] = [
        "_class": "document",
        "symbolMasters": [[
            "_class": "symbolMaster",
            "do_objectID": masterID,
            "symbolID": symbolID,
            "name": "Icon",
            "frame": ["x": 0, "y": 0, "width": 72, "height": 72],
            "includeBackgroundColorInInstance": true,
            "style": [
                "fills": [[
                    "isEnabled": true,
                    "fillType": 0,
                    "color": ["red": 1, "green": 1, "blue": 1, "alpha": 1]
                ]]
            ],
            "layers": [[
                "_class": "bitmap",
                "do_objectID": bitmapID,
                "name": "Rounded Icon",
                "frame": ["x": 0, "y": 0, "width": 72, "height": 72]
            ]]
        ]]
    ]
    let page: [String: Any] = [
        "_class": "page",
        "do_objectID": pageID,
        "name": "Page 1",
        "layers": [[
            "_class": "symbolInstance",
            "do_objectID": instanceID,
            "symbolID": symbolID,
            "name": "Icon Instance",
            "frame": ["x": 10, "y": 20, "width": 72, "height": 72]
        ]]
    ]

    try writeJSON(meta, to: root.appendingPathComponent("meta.json"))
    try writeJSON(document, to: root.appendingPathComponent("document.json"))
    try writeJSON(page, to: root.appendingPathComponent("pages").appendingPathComponent("page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let instance = try #require(imported.document.pages.first?.rootLayers.first)

    let isSymbolInstance: Bool
    if case .symbolInstance = instance.nodePayload {
        isSymbolInstance = true
    } else {
        isSymbolInstance = false
    }
    #expect(isSymbolInstance)
    #expect(instance.fills.isEmpty)
}

@Test func sketchMetaCanPromoteGroupRootToArtboard() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)

    let pageID = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
    let artboardID = "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"
    let childID = "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC"

    let meta: [String: Any] = [
        "name": "Imported Sketch",
        "pagesAndArtboards": [
            pageID: [
                "name": "Page 1",
                "artboards": [
                    artboardID: [
                        "name": "Layer Stack"
                    ]
                ]
            ]
        ]
    ]
    let document: [String: Any] = [
        "_class": "document"
    ]
    let page: [String: Any] = [
        "_class": "page",
        "do_objectID": pageID,
        "name": "Page 1",
        "layers": [
            [
                "_class": "group",
                "do_objectID": artboardID,
                "name": "Layer Stack",
                "frame": ["x": 10, "y": 20, "width": 200, "height": 100],
                "hasBackgroundColor": true,
                "hasClippingMask": true,
                "layers": [
                    [
                        "_class": "rectangle",
                        "do_objectID": childID,
                        "name": "Child",
                        "frame": ["x": 20, "y": 30, "width": 40, "height": 20],
                        "style": [
                            "fills": [
                                [
                                    "enabled": true,
                                    "fillType": 0,
                                    "color": ["red": 0, "green": 0, "blue": 1, "alpha": 1]
                                ]
                            ],
                            "borders": []
                        ]
                    ]
                ]
            ]
        ]
    ]

    try writeJSON(meta, to: root.appendingPathComponent("meta.json"))
    try writeJSON(document, to: root.appendingPathComponent("document.json"))
    try writeJSON(page, to: root.appendingPathComponent("pages").appendingPathComponent("page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let layer = try #require(imported.document.pages.first?.rootLayers.first)

    #expect(layer.name == "Layer Stack")
    #expect(layer.nodePayload.isArtboardContainer == true)
    #expect(layer.children.count == 1)
    #expect(layer.children.first?.name == "Child")
    #expect(layer.children.first?.bounds == Rect2D(origin: .init(x: 30, y: 50), size: .init(width: 40, height: 20)))
}

@Test func sketchImportPreservesArrowAndRoundedRectangleSemantics() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)

    let pageID = "44444444-4444-4444-4444-444444444444"
    let artboardID = "55555555-5555-5555-5555-555555555555"
    let arrowID = "66666666-6666-6666-6666-666666666666"
    let roundedRectID = "77777777-7777-7777-7777-777777777777"
    let borderOptionsArrowID = "88888888-8888-8888-8888-888888888888"

    let meta: [String: Any] = [
        "name": "Imported Sketch",
        "pagesAndArtboards": [
            pageID: [
                "name": "Page 1"
            ]
        ]
    ]
    let document: [String: Any] = [
        "_class": "document"
    ]
    let page: [String: Any] = [
        "_class": "page",
        "do_objectID": pageID,
        "name": "Page 1",
        "layers": [
            [
                "_class": "artboard",
                "do_objectID": artboardID,
                "name": "Artboard",
                "frame": ["x": 0, "y": 0, "width": 320, "height": 240],
                "hasBackgroundColor": true,
                "hasClippingMask": true,
                "layers": [
                    [
                        "_class": "line",
                        "do_objectID": arrowID,
                        "name": "Arrow",
                        "frame": ["x": 20, "y": 30, "width": 120, "height": 2],
                        "points": [
                            [
                                "point": ["x": 0, "y": 0.5],
                                "curveFrom": ["x": 0, "y": 0.25],
                                "curveTo": ["x": 0.12, "y": 0.5],
                                "hasCurveFrom": false,
                                "hasCurveTo": false
                            ],
                            [
                                "point": ["x": 1, "y": 0.5],
                                "curveFrom": ["x": 0.88, "y": 0.5],
                                "curveTo": ["x": 1, "y": 0.75],
                                "hasCurveFrom": false,
                                "hasCurveTo": false
                            ]
                        ],
                        "style": [
                            "borders": [
                                [
                                    "enabled": true,
                                    "fillType": 0,
                                    "color": ["red": 0, "green": 0, "blue": 0, "alpha": 1],
                                    "thickness": 2,
                                    "startArrowheadArrowhead": "none",
                                    "endArrowheadArrowhead": "filledArrow"
                                ]
                            ]
                        ]
                    ],
                    [
                        "_class": "shapePath",
                        "shapeType": "rectangle",
                        "do_objectID": roundedRectID,
                        "name": "Rounded Rectangle",
                        "frame": ["x": 20, "y": 60, "width": 160, "height": 64],
                        "points": [
                            [
                                "point": ["x": 0, "y": 0],
                                "curveFrom": ["x": 0, "y": 0],
                                "curveTo": ["x": 0, "y": 0],
                                "hasCurveFrom": false,
                                "hasCurveTo": false,
                                "cornerRadius": 12
                            ],
                            [
                                "point": ["x": 1, "y": 0],
                                "curveFrom": ["x": 1, "y": 0],
                                "curveTo": ["x": 1, "y": 0],
                                "hasCurveFrom": false,
                                "hasCurveTo": false,
                                "cornerRadius": 12
                            ],
                            [
                                "point": ["x": 1, "y": 1],
                                "curveFrom": ["x": 1, "y": 1],
                                "curveTo": ["x": 1, "y": 1],
                                "hasCurveFrom": false,
                                "hasCurveTo": false,
                                "cornerRadius": 12
                            ],
                            [
                                "point": ["x": 0, "y": 1],
                                "curveFrom": ["x": 0, "y": 1],
                                "curveTo": ["x": 0, "y": 1],
                                "hasCurveFrom": false,
                                "hasCurveTo": false,
                                "cornerRadius": 12
                            ]
                        ],
                        "style": [
                            "fills": [
                                [
                                    "enabled": true,
                                    "fillType": 0,
                                    "color": ["red": 0, "green": 0, "blue": 1, "alpha": 1]
                                ]
                            ],
                            "borders": []
                        ]
                    ],
                    [
                        "_class": "shapePath",
                        "shapeType": "line",
                        "do_objectID": borderOptionsArrowID,
                        "name": "Open Arrow Path",
                        "frame": ["x": 200, "y": 24, "width": 120, "height": 2],
                        "points": [
                            [
                                "point": ["x": 0, "y": 0.5],
                                "curveFrom": ["x": 0, "y": 0.2],
                                "curveTo": ["x": 0.1, "y": 0.5],
                                "hasCurveFrom": false,
                                "hasCurveTo": false
                            ],
                            [
                                "point": ["x": 1, "y": 0.5],
                                "curveFrom": ["x": 0.9, "y": 0.5],
                                "curveTo": ["x": 1, "y": 0.8],
                                "hasCurveFrom": false,
                                "hasCurveTo": false
                            ]
                        ],
                        "style": [
                            "borders": [
                                [
                                    "enabled": true,
                                    "fillType": 0,
                                    "color": ["red": 0, "green": 0, "blue": 0, "alpha": 1],
                                    "thickness": 2,
                                    "startArrowhead": "none",
                                    "endArrowhead": "none"
                                ]
                            ],
                            "borderOptions": [
                                "startArrowheadArrowhead": "none",
                                "endArrowheadArrowhead": "filledArrow",
                                "lineEndLineEnd": "round",
                                "lineJoinLineJoin": "round",
                                "dashPattern": [6, 4]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    try writeJSON(meta, to: root.appendingPathComponent("meta.json"))
    try writeJSON(document, to: root.appendingPathComponent("document.json"))
    try writeJSON(page, to: root.appendingPathComponent("pages").appendingPathComponent("page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let artboard = try #require(imported.document.pages[0].rootLayers.first)
    let arrow = try #require(artboard.children.first)
    let roundedRect = try #require(artboard.children.dropFirst().first)
    let openArrow = try #require(artboard.children.dropFirst(2).first)

    switch arrow.nodePayload {
    case .path(let path):
        #expect(path.intent == .arrow)
        #expect(path.isClosed == false)
        #expect(path.contours.first?.points.allSatisfy { $0.inHandle == nil && $0.outHandle == nil } == true)
    default:
        Issue.record("Expected arrow to import as a path with arrow intent.")
    }
    switch roundedRect.nodePayload {
    case .rectangle(let rectangle):
        #expect(rectangle.cornerRadius == 12)
    default:
        Issue.record("Expected rounded rectangle to import as a rectangle payload.")
    }
    switch openArrow.nodePayload {
    case .path(let path):
        #expect(path.intent == .arrow)
        #expect(path.isClosed == false)
        #expect(path.contours.first?.points.allSatisfy { $0.inHandle == nil && $0.outHandle == nil } == true)
    default:
        Issue.record("Expected open arrow path to import as an arrow path without curve handles.")
    }
    if case .path(let path) = openArrow.nodePayload, let stroke = openArrow.strokes.first {
        #expect(stroke.endArrowhead == .filledArrow)
        #expect(stroke.lineCap == .round)
        #expect(stroke.lineJoin == .round)
        #expect(path.intent == .arrow)
    }
}

@Test func sketchImportReadsLegacyDecorationAndLineStyleFields() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)

    let pageID = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
    let artboardID = "ffffffff-1111-2222-3333-444444444444"
    let lineID = "55555555-6666-7777-8888-999999999999"

    let meta: [String: Any] = [
        "name": "Imported Sketch",
        "pagesAndArtboards": [
            pageID: [
                "name": "Page 1"
            ]
        ]
    ]
    let document: [String: Any] = ["_class": "document"]
    let page: [String: Any] = [
        "_class": "page",
        "do_objectID": pageID,
        "name": "Page 1",
        "layers": [
            [
                "_class": "artboard",
                "do_objectID": artboardID,
                "name": "Artboard",
                "frame": ["x": 0, "y": 0, "width": 240, "height": 180],
                "hasBackgroundColor": true,
                "hasClippingMask": true,
                "layers": [
                    [
                        "_class": "shapePath",
                        "shapeType": "line",
                        "do_objectID": lineID,
                        "name": "Legacy Arrow",
                        "frame": ["x": 20, "y": 40, "width": 120, "height": 2],
                        "points": [
                            [
                                "point": ["x": 0, "y": 0.5],
                                "curveFrom": ["x": 0, "y": 0.5],
                                "curveTo": ["x": 0.1, "y": 0.5],
                                "hasCurveFrom": false,
                                "hasCurveTo": false
                            ],
                            [
                                "point": ["x": 1, "y": 0.5],
                                "curveFrom": ["x": 0.9, "y": 0.5],
                                "curveTo": ["x": 1, "y": 0.5],
                                "hasCurveFrom": false,
                                "hasCurveTo": false
                            ]
                        ],
                        "style": [
                            "startDecorationType": 0,
                            "endDecorationType": 2,
                            "borders": [
                                [
                                    "enabled": true,
                                    "fillType": 0,
                                    "color": ["red": 0.2, "green": 0.2, "blue": 0.2, "alpha": 1],
                                    "thickness": 1,
                                    "position": 0
                                ]
                            ],
                            "borderOptions": [
                                "lineCapStyle": 2,
                                "lineJoinStyle": 0,
                                "centerDashes": true,
                                "dashPattern": []
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    try writeJSON(meta, to: root.appendingPathComponent("meta.json"))
    try writeJSON(document, to: root.appendingPathComponent("document.json"))
    try writeJSON(page, to: root.appendingPathComponent("pages").appendingPathComponent("page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let artboard = try #require(imported.document.pages[0].rootLayers.first)
    let legacyArrow = try #require(artboard.children.first)

    switch legacyArrow.nodePayload {
    case .path(let path):
        #expect(path.intent == .arrow)
        #expect(path.isClosed == false)
    default:
        Issue.record("Expected legacy decorated line to import as an arrow path.")
    }

    let stroke = try #require(legacyArrow.strokes.first)
    #expect(stroke.startArrowhead == .none)
    #expect(stroke.endArrowhead == .filledArrow)
    #expect(stroke.lineCap == .square)
    #expect(stroke.lineJoin == .miter)
}

@Test func sketchImportNormalizesGeometricPolygonsToStraightEdges() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)

    let pageID = "99999999-9999-9999-9999-999999999999"
    let artboardID = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    let triangleID = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"

    let meta: [String: Any] = [
        "name": "Imported Sketch",
        "pagesAndArtboards": [
            pageID: [
                "name": "Page 1"
            ]
        ]
    ]
    let document: [String: Any] = ["_class": "document"]
    let page: [String: Any] = [
        "_class": "page",
        "do_objectID": pageID,
        "name": "Page 1",
        "layers": [
            [
                "_class": "artboard",
                "do_objectID": artboardID,
                "name": "Artboard",
                "frame": ["x": 0, "y": 0, "width": 240, "height": 180],
                "hasBackgroundColor": true,
                "hasClippingMask": true,
                "layers": [
                    [
                        "_class": "shapePath",
                        "shapeType": "triangle",
                        "do_objectID": triangleID,
                        "name": "Triangle",
                        "frame": ["x": 20, "y": 20, "width": 80, "height": 60],
                        "points": [
                            [
                                "point": ["x": 0.5, "y": 0],
                                "curveFrom": ["x": 0.45, "y": 0.1],
                                "curveTo": ["x": 0.55, "y": 0.1],
                                "hasCurveFrom": false,
                                "hasCurveTo": false
                            ],
                            [
                                "point": ["x": 1, "y": 1],
                                "curveFrom": ["x": 0.9, "y": 0.9],
                                "curveTo": ["x": 1, "y": 1],
                                "hasCurveFrom": false,
                                "hasCurveTo": false
                            ],
                            [
                                "point": ["x": 0, "y": 1],
                                "curveFrom": ["x": 0, "y": 1],
                                "curveTo": ["x": 0.1, "y": 0.9],
                                "hasCurveFrom": false,
                                "hasCurveTo": false
                            ]
                        ],
                        "style": [
                            "fills": [
                                [
                                    "enabled": true,
                                    "fillType": 0,
                                    "color": ["red": 0, "green": 0, "blue": 1, "alpha": 1]
                                ]
                            ],
                            "borders": []
                        ]
                    ]
                ]
            ]
        ]
    ]

    try writeJSON(meta, to: root.appendingPathComponent("meta.json"))
    try writeJSON(document, to: root.appendingPathComponent("document.json"))
    try writeJSON(page, to: root.appendingPathComponent("pages").appendingPathComponent("page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let artboard = try #require(imported.document.pages[0].rootLayers.first)
    let triangle = try #require(artboard.children.first)

    switch triangle.nodePayload {
    case .path(let path):
        #expect(path.intent == .polygon)
        #expect(path.isClosed == true)
        #expect(path.contours.first?.points.allSatisfy { $0.inHandle == nil && $0.outHandle == nil } == true)
    default:
        Issue.record("Expected triangle to import as a straight-edged polygon path.")
    }
}

@Test func sketchImportReadsNestedTextStyleEncodedAttributes() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)

    let pageID = "cccccccc-cccc-cccc-cccc-cccccccccccc"
    let artboardID = "dddddddd-dddd-dddd-dddd-dddddddddddd"
    let textID = "eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee"

    let meta: [String: Any] = [
        "name": "Imported Sketch",
        "pagesAndArtboards": [
            pageID: [
                "name": "Page 1"
            ]
        ]
    ]
    let document: [String: Any] = ["_class": "document"]
    let page: [String: Any] = [
        "_class": "page",
        "do_objectID": pageID,
        "name": "Page 1",
        "layers": [
            [
                "_class": "artboard",
                "do_objectID": artboardID,
                "name": "Artboard",
                "frame": ["x": 0, "y": 0, "width": 240, "height": 180],
                "hasBackgroundColor": true,
                "hasClippingMask": true,
                "layers": [
                    [
                        "_class": "text",
                        "do_objectID": textID,
                        "name": "输入文本",
                        "frame": ["x": 12, "y": 20, "width": 48, "height": 17],
                        "attributedString": [
                            "string": "输入文本"
                        ],
                        "style": [
                            "textStyle": [
                                "encodedAttributes": [
                                    "MSAttributedStringFontAttribute": [
                                        "attributes": [
                                            "name": "PingFangSC-Regular",
                                            "size": 12
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]

    try writeJSON(meta, to: root.appendingPathComponent("meta.json"))
    try writeJSON(document, to: root.appendingPathComponent("document.json"))
    try writeJSON(page, to: root.appendingPathComponent("pages").appendingPathComponent("page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let artboard = try #require(imported.document.pages[0].rootLayers.first)
    let text = try #require(artboard.children.first)

    switch text.nodePayload {
    case .text(let importedText):
        #expect(importedText.content == "输入文本")
        #expect(importedText.fontName == "PingFangSC-Regular")
        #expect(importedText.fontSize == 12)
    default:
        Issue.record("Expected imported Sketch text to preserve nested text style attributes.")
    }
}

@Test func sketchImportAppliesDocumentLocalLayerStyles() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages", isDirectory: true), withIntermediateDirectories: true)

    let pageID = "11111111-2222-3333-4444-555555555555"
    let rectangleID = "66666666-7777-8888-9999-AAAAAAAAAAAA"
    let styleID = "BBBBBBBB-CCCC-DDDD-EEEE-FFFFFFFFFFFF"
    let meta: [String: Any] = [
        "name": "Local Styles",
        "pagesAndArtboards": [pageID: ["name": "Page 1"]]
    ]
    let document: [String: Any] = [
        "_class": "document",
        "layerStyles": [styleID: [
            "name": "Red",
            "value": [
                "fills": [[
                    "enabled": true,
                    "fillType": 0,
                    "color": ["red": 1, "green": 0, "blue": 0, "alpha": 1]
                ]]
            ]
        ]]
    ]
    let page: [String: Any] = [
        "_class": "page",
        "do_objectID": pageID,
        "layers": [[
            "_class": "rectangle",
            "do_objectID": rectangleID,
            "name": "Styled Rectangle",
            "sharedStyleID": styleID,
            "frame": ["x": 0, "y": 0, "width": 20, "height": 20]
        ]]
    ]

    try writeJSON(meta, to: root.appendingPathComponent("meta.json"))
    try writeJSON(document, to: root.appendingPathComponent("document.json"))
    try writeJSON(page, to: root.appendingPathComponent("pages").appendingPathComponent("page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let rectangle = try #require(imported.document.pages.first?.rootLayers.first)
    #expect(rectangle.fills.first?.color == .rgba(1, 0, 0, 1))
}

@Test func sketchClosedPathPreservesRepeatedSourceEndpointAndTriangulatesSanitizedGeometry() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("larkdraw-repeated-endpoint-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages"), withIntermediateDirectories: true)

    let pageID = UUID().uuidString
    let artboardID = UUID().uuidString
    let pathID = UUID().uuidString
    try writeJSON(
        ["pagesAndArtboards": [pageID: ["name": "Page 1", "artboards": [artboardID: ["name": "Test"]]]]],
        to: root.appendingPathComponent("meta.json")
    )
    try writeJSON(["_class": "document"], to: root.appendingPathComponent("document.json"))
    try writeJSON([
        "_class": "page",
        "do_objectID": pageID,
        "layers": [[
            "_class": "artboard",
            "do_objectID": artboardID,
            "frame": ["x": 0, "y": 0, "width": 100, "height": 100],
            "backgroundColor": ["red": 0.9228732344, "green": 0.9228732344, "blue": 0.9228732344, "alpha": 1],
            "layers": [[
                "_class": "shapePath",
                "do_objectID": pathID,
                "frame": ["x": 10, "y": 10, "width": 40, "height": 40],
                "points": [
                    ["point": "{0, 0}"],
                    ["point": "{1, 0}"],
                    ["point": "{1, 1}"],
                    ["point": "{0, 1}"],
                    ["point": "{0, 0}"]
                ],
                "style": ["fills": [[
                    "isEnabled": true,
                    "fillType": 0,
                    "color": ["red": 1, "green": 0, "blue": 0, "alpha": 1]
                ]]]
            ]]
        ]]
    ], to: root.appendingPathComponent("pages/page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let artboard = try #require(imported.document.pages.first?.rootLayers.first)
    if case .artboard(let data) = artboard.nodePayload {
        #expect(data.backgroundColor == "#EBEBEB")
    } else {
        Issue.record("Expected the imported root layer to be an artboard")
    }
    let pathNode = try #require(imported.document.pages.first?.rootLayers.first?.children.first)
    let path = try #require({
        if case .path(let value) = pathNode.nodePayload { return value }
        return nil
    }())
    #expect(pathNode.fills.count == 1)
    #expect(pathNode.fills.first?.enabled == true)
    #expect(path.points.count == 5)
    #expect(path.points.first?.position == path.points.last?.position)
    let mesh = GeometryBuilder.pathMesh(for: pathNode.bounds, path: path)
    #expect(mesh.triangles.count == 2)
}

@Test func sketchCurveHandleSemanticsMatchSketch() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("larkdraw-curve-semantics-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages"), withIntermediateDirectories: true)

    let pageID = UUID().uuidString
    let artboardID = UUID().uuidString
    let pathID = UUID().uuidString
    try writeJSON(
        ["pagesAndArtboards": [pageID: ["name": "Page 1", "artboards": [artboardID: ["name": "Test"]]]]],
        to: root.appendingPathComponent("meta.json")
    )
    try writeJSON(["_class": "document"], to: root.appendingPathComponent("document.json"))
    try writeJSON([
        "_class": "page",
        "do_objectID": pageID,
        "layers": [[
            "_class": "artboard",
            "do_objectID": artboardID,
            "frame": ["x": 0, "y": 0, "width": 100, "height": 100],
            "layers": [[
                "_class": "shapePath",
                "do_objectID": pathID,
                "frame": ["x": 0, "y": 0, "width": 100, "height": 100],
                "isClosed": true,
                "points": [
                    ["point": "{0, 0}", "curveFrom": "{0, 0}", "curveTo": "{0, 0}", "hasCurveFrom": false, "hasCurveTo": false],
                    ["point": "{1, 0}", "curveFrom": "{0.75, 0}", "curveTo": "{1, 0}", "hasCurveFrom": true, "hasCurveTo": false],
                    ["point": "{1, 1}", "curveFrom": "{1, 1}", "curveTo": "{1, 0.75}", "hasCurveFrom": false, "hasCurveTo": true],
                    ["point": "{0, 1}", "curveFrom": "{0, 1}", "curveTo": "{0, 1}", "hasCurveFrom": false, "hasCurveTo": false]
                ],
                "style": ["fills": [["isEnabled": true, "fillType": 0, "color": ["red": 1, "green": 0, "blue": 0, "alpha": 1]]]]
            ]]
        ]]
    ], to: root.appendingPathComponent("pages/page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let node = try #require(imported.document.pages.first?.rootLayers.first?.children.first)
    let path = try #require({
        if case .path(let value) = node.nodePayload { return value }
        return nil
    }())
    #expect(path.points[0].inHandle == nil && path.points[0].outHandle == nil)
    #expect(path.points[1].outHandle?.x == 75 && path.points[1].inHandle == nil)
    #expect(path.points[2].inHandle?.y == 75 && path.points[2].outHandle == nil)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func designThinkingDashedBezierKeepsContinuousCurveGeometry() throws {
    let url = try ExternalSketchFixtures.url("5 stages in the design thinking process.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: url)
    let line = try #require(allNodes(imported.document.pages.flatMap(\.rootLayers)).first {
        $0.name == "Line" && $0.strokes.first?.dashLength == 4
    })
    let path = try #require({
        if case let .path(value) = line.nodePayload { return value }
        return nil
    }())
    #expect(path.isClosed == false)
    #expect(path.contours.count == 1)
    let points = try #require(path.contours.first?.points)
    #expect(points.count == 3)
    #expect(points[1].inHandle != nil)
    #expect(points[1].outHandle != nil)

    // The source has one cubic arch between the three anchors.  The generic
    // mesh builder must retain a non-collinear interior sample; reducing the
    // path to anchor-to-anchor chords is the regression this fixture catches.
    let mesh = GeometryBuilder.pathMesh(for: line.bounds, path: path)
    let contour = try #require(mesh.contours.first)
    #expect(contour.count > points.count)
    let a = points[0].position
    let b = points[1].position
    let c = points[2].position
    #expect(contour.contains { sample in
        abs((b.x - a.x) * (sample.y - a.y) - (b.y - a.y) * (sample.x - a.x)) > 0.001
            || abs((c.x - b.x) * (sample.y - b.y) - (c.y - b.y) * (sample.x - b.x)) > 0.001
    })
}

@Test func sketchCurveHandlesBecomeSmoothFillGeometry() throws {
    let path = PathData(
        points: [
            PathPoint(position: Point2D(x: 0, y: 0), outHandle: Point2D(x: 0, y: 40)),
            PathPoint(position: Point2D(x: 80, y: 80), inHandle: Point2D(x: 80, y: 40))
        ],
        isClosed: false
    )
    let mesh = GeometryBuilder.pathMesh(
        for: Rect2D(origin: .init(), size: .init(width: 80, height: 80)),
        path: path
    )
    #expect(mesh.contours.first?.count ?? 0 > 2)
    #expect(mesh.isClosed == false)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchSymbolMastersRemainNonArtboardLayers() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let symbolsPage = try #require(imported.document.pages.first { $0.name == "Symbols" })
    let darkStatus = try #require(symbolsPage.rootLayers.first { $0.name == "Bars/Status/Dark" })
    let greyStatus = try #require(darkStatus.children.first)
    let checkedMaster = try #require(allNodes(symbolsPage.rootLayers).first {
        $0.name == "Selected-Controls/Radio/BothThemes/Checked"
    })

    guard case .group(let masterData) = darkStatus.nodePayload else {
        Issue.record("Expected the Symbols page layer to remain a group master")
        return
    }
    #expect(masterData.isSymbolMaster)
    #expect(masterData.symbolMasterID != nil)
    guard case .group(let checkedData) = checkedMaster.nodePayload else {
        Issue.record("Expected Checked to remain a symbol master group")
        return
    }
    #expect(checkedData.isSymbolMaster)
    #expect(checkedData.symbolMasterID == "7BD3F53D-49D0-4CC4-9D97-2F8D7893059F")

    #expect(darkStatus.nodePayload.isArtboardContainer == false)
    #expect(greyStatus.name == "Bars/Status/Grey")
    #expect(greyStatus.children.map(\.name) == ["Battery", "Wifi", "Mobile Signal", "Time"])
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchRadioSymbolKeepsMasterBorderThicknessWhenInstanced() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let radio = try #require(allNodes(imported.document.pages.flatMap(\.rootLayers)).first {
        $0.name == "Selected-Controls/Radio/BothThemes/Checked"
    })
    guard case .symbolInstance(let symbol) = radio.nodePayload else {
        Issue.record("Expected the preset radio to remain a symbol instance")
        return
    }
    #expect(symbol.masterAvailable)
    #expect(symbol.masterName == "Selected-Controls/Radio/BothThemes/Checked")
    let border = try #require(allNodes(in: radio).first { node in
        node.name == "Oval" && node.strokes.contains { $0.enabled }
    })
    let stroke = try #require(border.strokes.first)
    #expect(stroke.width == 1)
    #expect(stroke.color == .rgba(0.829310541567595, 0.819377756495519, 0.779646616207215, 1))
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchStatusSymbolInstancesPreserveVectorChildren() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let mobileScreens = try #require(imported.document.pages.first { $0.name == "Mobile-Screens" })
    let statuses = allNodes(mobileScreens.rootLayers).filter { $0.name == "Bars/Status/Light" }
    #expect(statuses.count == 3)
    let status = try #require(statuses.first)
    #expect(statuses.allSatisfy {
        if case .symbolInstance(let value) = $0.nodePayload { return value.masterAvailable }
        return false
    })
    let wifi = try #require(allNodes(in: status).first { $0.name == "Wifi" })
    let signal = try #require(allNodes(in: status).first { $0.name == "Mobile Signal" })
    let battery = try #require(allNodes(in: status).first { $0.name == "Battery" })
    #expect(wifi.fills.first?.color == .rgba(0.109803921568627, 0.109803921568627, 0.109803921568627, 1))
    #expect(wifi.strokes.isEmpty)
    #expect(signal.fills.isEmpty)
    #expect(signal.strokes.isEmpty)
    if case .path = wifi.nodePayload {
        // The serialized Wifi shapeGroup is normalized to one compound path.
    } else {
        Issue.record("Expected Wifi shapeGroup to normalize to a compound path")
    }
    if case .group = signal.nodePayload {
        // Mobile Signal's parent fill is an aggregate style; its bars render.
    } else {
        Issue.record("Expected Mobile Signal shapeGroup to remain a non-rendering group")
    }
    #expect(wifi.children.count == 3)
    #expect(wifi.children.allSatisfy { if case .path = $0.nodePayload { return true }; return false })
    // The Light master stores the effective dark appearance on the compound
    // Wifi group. Child paths retain geometry but not the placeholder paint.
    #expect(wifi.children.allSatisfy { $0.fills.isEmpty && $0.strokes.isEmpty })
    #expect(wifi.children.allSatisfy {
        let renderNode = RenderNode(
            id: $0.id, name: $0.name, bounds: $0.bounds, transform: $0.transform,
            visibility: $0.visibility, locked: $0.locked, opacity: $0.opacity,
            blendMode: $0.blendMode, fills: $0.fills, strokes: $0.strokes,
            effects: $0.effects, nodePayload: $0.nodePayload, isMask: $0.isMask
        )
        return !GeometryBuilder.buildMesh(for: renderNode).triangles.isEmpty
    })
    let wifiRenderNode = RenderNode(
        id: wifi.id, name: wifi.name, bounds: wifi.bounds, transform: wifi.transform,
        visibility: wifi.visibility, locked: wifi.locked, opacity: wifi.opacity,
        blendMode: wifi.blendMode, fills: wifi.fills, strokes: wifi.strokes,
        effects: wifi.effects, nodePayload: wifi.nodePayload, isMask: wifi.isMask
    )
    #expect(!GeometryBuilder.buildMesh(for: wifiRenderNode).triangles.isEmpty)
    #expect(signal.children.count == 4)
    #expect(signal.children.allSatisfy { if case .rectangle = $0.nodePayload { return true }; return false })
    #expect(signal.children.allSatisfy { $0.fills.first?.color == .rgba(0.109803921568627, 0.109803921568627, 0.109803921568627, 1) && $0.strokes.isEmpty })
    let signalCornerRadius: Double = try #require(signal.children.first.flatMap { child in
        guard case .rectangle(let rectangle) = child.nodePayload else { return nil }
        return rectangle.cornerRadius
    })
    #expect(signal.children.allSatisfy {
        guard case .rectangle(let rectangle) = $0.nodePayload else { return false }
        return abs(rectangle.cornerRadius - signalCornerRadius) < 0.0001
    })
    #expect(battery.children.first?.strokes.count == 1)
    #expect(battery.children.first?.fills.isEmpty == true)
    #expect(battery.children.map(\.name) == ["Border", "Nub", "Charge"])
    let nub = try #require(battery.children.first { $0.name == "Nub" })
    #expect(nub.children.map(\.name) == ["Oval 2", "Rectangle 4"])
    if case .ellipse = nub.children[0].nodePayload {
        // The nub is a compound Sketch shapeGroup; its source children carry
        // the actual primitive geometry.
    } else {
        Issue.record("Expected Battery/Nub/Oval 2 to remain ellipse geometry")
    }
    if case .rectangle = nub.children[1].nodePayload {
        // The nub's rectangular child is intentionally preserved separately.
    } else {
        Issue.record("Expected Battery/Nub/Rectangle 4 to remain rectangle geometry")
    }

    // Each instance must preserve the paint of the master it references. The
    // two light artboards use the light master; Intro intentionally references
    // the dark master and therefore uses white icon paint.
    for (index, instance) in statuses.enumerated() {
        let instanceWifi = try #require(allNodes(in: instance).first { $0.name == "Wifi" })
        let instanceSignal = try #require(allNodes(in: instance).first { $0.name == "Mobile Signal" })
        let expectedColor = index < 2
            ? ColorValue.rgba(0.109803921568627, 0.109803921568627, 0.109803921568627, 1)
            : ColorValue.rgba(1, 1, 1, 1)
        #expect(instanceWifi.fills.first?.color == expectedColor)
        #expect(instanceWifi.strokes.isEmpty)
        #expect(instanceSignal.children.count == 4)
        #expect(instanceSignal.children.allSatisfy {
            $0.fills.first?.color == expectedColor &&
            $0.strokes.isEmpty
        })
    }

}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchButtonSymbolOverridePreservesTextAndColor() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let textNodes = imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .filter { node in
            guard case .text = node.nodePayload else { return false }
            return true
        }
    let buttonText = try #require(textNodes.first { node in
        guard case .text(let text) = node.nodePayload else { return false }
        return text.content == "Continue with Email"
    })
    #expect(buttonText.visibility)
    #expect(buttonText.fills.count == 1)
    #expect(buttonText.fills[0].enabled)
    #expect(buttonText.fills[0].color == .rgba(1, 1, 1, 1))
    guard case .text(let text) = buttonText.nodePayload else {
        Issue.record("Expected the button override to remain text.")
        return
    }
    #expect(text.glyphBounds == nil)
    // The master layer "Dark" is point text (horizontalSizing=1). A string
    // override changes its glyph content, not its Sketch layout mode; keeping
    // this assertion prevents the Metal text pass from clipping the override
    // to the master's 32pt frame.
    #expect(!text.isFixedWidth)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func clutchReviewsTextUsesSerializedStyleFillWhenAttributedRunOmitsColor() throws {
    let sampleURL = try ExternalSketchFixtures.url("clutch-reviews-design-for-linkedin-adil.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let text = try #require(
        imported.document.pages
            .flatMap { allNodes($0.rootLayers) }
            .first { $0.id.rawValue.uuidString == "6EFC0C45-24B9-4E6F-BFE8-D9816FE28942" }
    )
    guard case .text(let data) = text.nodePayload else {
        Issue.record("Expected the Year in Review source layer to remain text.")
        return
    }

    // The source attributes intentionally contain font and transform only;
    // its white paint is serialized in style.fills.
    #expect(data.colorRuns.isEmpty)
    #expect(text.fills.count == 1)
    #expect(text.fills[0].enabled)
    #expect(text.fills[0].kind == .solid)
    #expect(text.fills[0].color == .rgba(1, 1, 1, 1))
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchCreditButtonsPreserveRelativeSizingWhenSketchOmitsSizingFields() throws {
    let sampleURL = try ExternalSketchFixtures.url("credit-card-checkout-in_kam.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let buttons = imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .filter { $0.name == "btn/normal" || $0.name == "btn/first-style/normal" }
    #expect(buttons.count == 3)
    #expect(buttons.filter { $0.name == "btn/normal" }.allSatisfy { node in
        node.bounds.size == Size2D(width: 315, height: 54)
            && node.layoutWidthSizing == .relative
            && node.layoutHeightSizing == .relative
    })
    #expect(buttons.contains { node in
        node.name == "btn/first-style/normal"
            && node.bounds.size == Size2D(width: 132, height: 54)
            && node.layoutWidthSizing == .relative
            && node.layoutHeightSizing == .relative
    })
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func creditSecureConnectionKeepsPointTextGlyphFrame() throws {
    let sampleURL = try ExternalSketchFixtures.url("credit-card-checkout-in_kam.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let textNode = try #require(allNodes(imported.document.pages.flatMap(\.rootLayers)).first { node in
        guard case let .text(text) = node.nodePayload else { return false }
        return text.content.localizedCaseInsensitiveContains("secure connection")
    })
    guard case let .text(text) = textNode.nodePayload else {
        Issue.record("Expected the serialized secure-connection label to remain text.")
        return
    }
    #expect(!text.isFixedWidth)
    #expect(text.glyphBounds == Rect2D(origin: .init(x: 1, y: 3), size: .init(width: 188, height: 12)))
    #expect(textNode.bounds.size.width == 190)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func creditCardArtworkKeepsBlurredOvalsInsideSerializedMask() throws {
    let sampleURL = try ExternalSketchFixtures.url("credit-card-checkout-in_kam.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let cards = imported.document.pages
        .flatMap(\.rootLayers)
        .flatMap(allNodes(in:))
        .filter { $0.name == "card 1" || $0.name == "card 2" }
    #expect(cards.count >= 4) // two page instances and their two masters

    for card in cards {
        let artwork = try #require(card.children.first { $0.name == "img" })
        let mask = try #require(artwork.children.first { $0.name == "bg" })
        #expect(mask.isMask)
        let hasVisibleMaskFill = mask.fills.contains { $0.enabled }
        #expect(hasVisibleMaskFill)

        let blurredOvals = artwork.children.filter { child in
            child.effects.contains { $0.enabled && $0.kind == .layerBlur }
        }
        #expect(blurredOvals.count >= 2)
        #expect(blurredOvals.allSatisfy { !$0.isMask })
    }
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchButtonInstancesPreserveNestedForeignSymbolHierarchy() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let buttons = imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .filter { $0.name == "Buttons/Filled/Full-Width/IconType/Left_Left" }
    #expect(!buttons.isEmpty)

    for button in buttons {
        let descendants = allNodes(in: button)
        #expect(descendants.contains { $0.name == "Dark" || $0.name == "Group" })
        let brand = try #require(descendants.first { $0.name == "Fond/Brand" })
        let brandDescendants = allNodes(in: brand)
        #expect(brandDescendants.contains { $0.name == "Rectangle" })
        let mask = try #require(brandDescendants.first { $0.name == "Mask" })
        #expect(allNodes(in: mask).contains { $0.name.hasPrefix("Base /") })
        #expect(descendants.allSatisfy { node in
            guard case .symbolInstance(let symbol) = node.nodePayload else { return true }
            // Embedded foreign masters remain expanded for rendering, but
            // their library source is not a local document master.
            return symbol.sourceLibraryName != nil ? !symbol.masterAvailable : symbol.masterAvailable
        })
    }

    // Every instance either resolves to a local master or retains an embedded
    // foreign-library snapshot with its source library explicitly preserved.
    #expect(allNodes(imported.document.pages.flatMap(\.rootLayers)).allSatisfy { node in
        guard case .symbolInstance(let symbol) = node.nodePayload else { return true }
        return symbol.sourceLibraryName != nil ? !symbol.masterAvailable : symbol.masterAvailable
    })
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchRelativeSizingDoesNotResizeFixedNestedSymbol() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let button = try #require(imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .first { $0.name == "Buttons/Filled/Full-Width/IconType/Left_Left" })

    // The source button instance is 248 wide, while its nested Add symbol is
    // explicitly 16 wide with horizontalSizing=0 (Fixed). The outer symbol's
    // 248/320 resize must not turn that child into 12.4 points.
    #expect(button.bounds.size.width == 248)
    let addInstances = allNodes(in: button).filter { node in
        guard case .symbolInstance = node.nodePayload else { return false }
        return node.name == "Icons/DarkTheme/Add"
    }
    #expect(!addInstances.isEmpty)
    #expect(addInstances.allSatisfy { $0.bounds.size.width == 16 && $0.bounds.size.height == 16 })

    let groups = allNodes(in: button).filter { $0.name == "Group" }
    #expect(!groups.isEmpty)
    for group in groups {
        #expect(abs(group.bounds.center.x - button.bounds.center.x) < 0.0001)
        let descendants = allNodes(in: group)
        let label = try #require(descendants.first { $0.name == "Add to Cart" })
        let icon = try #require(descendants.first { $0.name == "Icons/DarkTheme/Add" })
        #expect(label.bounds.origin.x - icon.bounds.origin.x == 24)
        #expect(abs(icon.bounds.origin.x - group.bounds.origin.x) < 0.0001)
    }
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchForeignBagKeepsLibrarySourceSeparateFromLocalMaster() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let bag = try #require(allNodes(imported.document.pages.flatMap(\.rootLayers)).first { node in
        guard case .symbolInstance(let symbol) = node.nodePayload else { return false }
        return symbol.masterName == "Icons/DarkTheme/Bag"
    })
    guard case .symbolInstance(let symbol) = bag.nodePayload else {
        Issue.record("Expected Bag to remain a symbol instance")
        return
    }
    #expect(symbol.sourceLibraryName == "Octopus-DesignSystem")
    #expect(symbol.masterAvailable == false)
    #expect(bag.children.count == 2)
    #expect(bag.children[0].bounds.size == Size2D(width: 14, height: 12))
    #expect(abs(bag.children[1].bounds.size.width - 65.0 / 9.0) < 0.0001)
    #expect(abs(bag.children[1].bounds.size.height - 7.4) < 0.0001)
    #expect(bag.children[0].children.count == 2)
    #expect(bag.children[0].children[0].bounds.size == Size2D(width: 14, height: 12))
    #expect(bag.children[0].children[1].bounds.size == Size2D(width: 12, height: 10))
    #expect(bag.children[1].children.count == 1)
    #expect(abs(bag.children[1].children[0].bounds.size.width - 65.0 / 9.0) < 0.0001)
    #expect(abs(bag.children[1].children[0].bounds.size.height - 7.4) < 0.0001)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchCompoundLogoChildrenKeepTheirSerializedAppearance() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let logo = try #require(imported.document.pages.lazy
        .flatMap { allNodes($0.rootLayers) }
        .first { $0.name == "Boutique Du Pain" })
    let compoundShapes = allNodes(in: logo).filter { shape in
        guard case .group(let group) = shape.nodePayload else { return false }
        return group.isSketchShapeGroup &&
            shape.fills.contains(where: { $0.enabled }) &&
            shape.children.count > 1 &&
            shape.children.allSatisfy { if case .path = $0.nodePayload { return true }; return false }
    }
    #expect(compoundShapes.count >= 2)

    func renderNode(_ node: DesignNode) -> RenderNode {
        RenderNode(
            id: node.id, name: node.name, bounds: node.bounds,
            transform: node.transform, visibility: node.visibility,
            locked: node.locked, opacity: node.opacity, blendMode: node.blendMode,
            fills: node.fills, strokes: node.strokes, effects: node.effects,
            nodePayload: node.nodePayload, isMask: node.isMask,
            children: node.children.map(renderNode)
        )
    }

    for shape in compoundShapes {
        guard case .group(let group) = shape.nodePayload else { continue }
        #expect(group.isSketchShapeGroup)
        #expect(shape.fills.contains(where: { $0.enabled }))
        #expect(shape.strokes.isEmpty)
        #expect(shape.children.allSatisfy {
            if case .path = $0.nodePayload {
                return $0.fills.isEmpty && $0.strokes.isEmpty
            }
            return false
        })

        let original = renderNode(shape)
        let originalMesh = GeometryBuilder.buildMesh(for: original)
        #expect(originalMesh.triangles.isEmpty == false)
    }
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchLayoutGroupDoesNotBecomeACompoundBooleanGroup() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let layoutGroup = try #require(imported.document.pages.lazy
        .flatMap { allNodes($0.rootLayers) }
        .first { $0.name == "Rectangle + Rectangle Copy + Rectangle Copy 3 Mask" })
    guard case .group(let group) = layoutGroup.nodePayload else {
        Issue.record("Expected the outer rectangle layout to remain a group.")
        return
    }

    #expect(group.isSketchShapeGroup == false)
    #expect(layoutGroup.children.map(\.name) == ["Mask", "Rectangle", "Rectangle Copy", "Rectangle Copy 3"])
    #expect(layoutGroup.children.allSatisfy {
        if case .group = $0.nodePayload { return true }
        return false
    })
    func renderNode(_ node: DesignNode) -> RenderNode {
        RenderNode(
            id: node.id, name: node.name, bounds: node.bounds,
            transform: node.transform, visibility: node.visibility,
            locked: node.locked, opacity: node.opacity, blendMode: node.blendMode,
            fills: node.fills, strokes: node.strokes, effects: node.effects,
            nodePayload: node.nodePayload, isMask: node.isMask,
            children: node.children.map(renderNode)
        )
    }

    for child in layoutGroup.children {
        guard case .group(let childGroup) = child.nodePayload else {
            Issue.record("Expected \(child.name) to remain a group.")
            continue
        }
        #expect(childGroup.isSketchShapeGroup)
        let mesh = GeometryBuilder.buildMesh(for: renderNode(child))
        #expect(child.fills.contains { fill in fill.enabled })
        #expect(!mesh.triangles.isEmpty, "Expected \(child.name) to produce independent geometry.")
    }
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchBadgePreservesClosedOutlineAndTextTransform() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let badge = try #require(imported.document.pages.lazy
        .flatMap { allNodes($0.rootLayers) }
        .first { $0.name == "Group 3" })
    let outlineNode = try #require(badge.children.first { $0.name == "Fill 3081" })
    guard case .path(let outline) = outlineNode.nodePayload else {
        Issue.record("Expected the Sketch badge outline to remain a path.")
        return
    }
    #expect(outline.isClosed)

    let label = try #require(badge.children.first { $0.name == "Since 1992" })
    guard case .text(let text) = label.nodePayload else {
        Issue.record("Expected the Sketch badge label to remain text.")
        return
    }
    #expect(text.textTransform == 1)
    #expect(text.horizontalAlignment == .center)
    #expect(text.lineHeight == 21.2176009644364)
    #expect(text.glyphBounds?.origin.y == 5)
    #expect(text.glyphBounds?.size.height == 11)
    #expect(text.lineSpacingBehaviour == 3)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchFixedTextBoxPreservesWrappingSemantics() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let textNode = try #require(imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .first { node in
            guard case .text(let text) = node.nodePayload else { return false }
            return text.content.contains("We use MAIA made by us")
        })

    guard case .text(let text) = textNode.nodePayload else {
        Issue.record("Expected the Sketch paragraph to remain text.")
        return
    }

    // The source layer has no newline, but its fixed 299x40 text box and
    // centered paragraph alignment require CoreText to wrap its content.
    #expect(text.isFixedWidth)
    #expect(text.horizontalAlignment == .center)
    #expect(textNode.bounds.size == Size2D(width: 299, height: 40))
    #expect(text.content.hasSuffix("improvers. "))
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchBottomBarsPreserveSymbolOverrideFillAndRoundedGeometry() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let bars = imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .filter { $0.name == "Fond/Bar" }
    #expect(bars.count >= 2)
    #expect(bars.allSatisfy { $0.bounds.size == Size2D(width: 120, height: 4) })
    #expect(bars.contains { abs($0.opacity - 1) < 0.0001 })
    #expect(bars.contains { abs($0.opacity - 0.5) < 0.0001 })
    #expect(bars.allSatisfy { bar in
        allNodes(in: bar).contains { node in
            guard case .rectangle(let rectangle) = node.nodePayload else { return false }
            return rectangle.cornerRadius >= 20
                && node.fills.contains { $0.color == .rgba(0.96078431372549, 0.96078431372549, 0.96078431372549, 1) }
        }
    })
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func sketchBottomBarPreservesSymbolLayerHierarchy() throws {
    let sampleURL = try ExternalSketchFixtures.url("boutique-du-pain.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let bar = try #require(imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .first { $0.name == "Fond/Bar" })
    // Preserve the source JSON order. Sketch's Fond/Dark1 master serializes
    // Mask before Rectangle; the layer panel may present a different visual
    // stacking order, but import must not rewrite the source hierarchy.
    #expect(bar.children.map(\.name) == ["Mask", "Rectangle"])
    #expect(bar.fills.isEmpty)
    let rectangle = try #require(bar.children.first { $0.name == "Rectangle" })
    #expect(rectangle.children.isEmpty)
    #expect(rectangle.fills.count == 1)
    #expect(rectangle.fills.contains {
        $0.color == .rgba(0.110269961149796, 0.110269961149796, 0.110269961149796, 1)
    })
    let mask = try #require(bar.children.first { $0.name == "Mask" })
    #expect(mask.isMask)
    #expect(mask.children.map(\.name) == ["Base / Huge-Radius"])
    guard case .symbolInstance = mask.nodePayload else {
        Issue.record("Expected Fond/Bar's Mask layer to remain a symbol instance in the imported tree.")
        return
    }
    let base = try #require(allNodes(in: mask).first { $0.name == "Base / Huge-Radius" })
    guard case .rectangle(let data) = base.nodePayload else {
        Issue.record("Expected Fond/Bar's Base / Huge-Radius child to remain rectangle geometry.")
        return
    }
    #expect(data.cornerRadius >= 20)
    #expect(base.fills.contains { $0.color == .rgba(0.96078431372549, 0.96078431372549, 0.96078431372549, 1) })
}

@Test func sketchImportPreservesUnknownChildrenAndSameNamedSiblings() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("larkdraw-hierarchy-preservation-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root.appendingPathComponent("pages"), withIntermediateDirectories: true)

    let pageID = UUID().uuidString
    let artboardID = UUID().uuidString
    let firstID = UUID().uuidString
    let secondID = UUID().uuidString
    let unknownID = UUID().uuidString
    let unknownChildID = UUID().uuidString
    let rectangle: (String, String) -> [String: Any] = { id, name in
        [
            "_class": "rectangle",
            "do_objectID": id,
            "name": name,
            "frame": ["x": 0, "y": 0, "width": 10, "height": 10],
            "style": ["fills": [[
                "isEnabled": true,
                "fillType": 0,
                "color": ["red": 1, "green": 0, "blue": 0, "alpha": 1]
            ]]]
        ]
    }

    try writeJSON(
        ["pagesAndArtboards": [pageID: ["name": "Page 1", "artboards": [artboardID: ["name": "Canvas"]]]]],
        to: root.appendingPathComponent("meta.json")
    )
    try writeJSON(["_class": "document"], to: root.appendingPathComponent("document.json"))
    try writeJSON([
        "_class": "page",
        "do_objectID": pageID,
        "layers": [[
            "_class": "artboard",
            "do_objectID": artboardID,
            "name": "Canvas",
            "frame": ["x": 0, "y": 0, "width": 100, "height": 100],
            "layers": [
                rectangle(firstID, "Rectangle"),
                rectangle(secondID, "Rectangle"),
                [
                    "_class": "futureSketchContainer",
                    "do_objectID": unknownID,
                    "name": "Future Container",
                    "layers": [rectangle(unknownChildID, "Future Child")]
                ]
            ]
        ]]
    ], to: root.appendingPathComponent("pages/page.json"))

    let imported = try SketchDocumentImporter.importDocument(from: root)
    let canvas = try #require(imported.document.pages.first?.rootLayers.first)
    #expect(canvas.children.map(\.name) == ["Rectangle", "Rectangle", "Future Container"])
    #expect(canvas.children[0].id != canvas.children[1].id)
    let future = try #require(canvas.children.last)
    #expect(future.children.map(\.name) == ["Future Child"])
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func designThinkingAutoWidthTextPreservesSketchAlignmentSemantics() throws {
    let sampleURL = try ExternalSketchFixtures.url("5 stages in the design thinking process.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: sampleURL)
    let textNodes = imported.document.pages
        .flatMap { allNodes($0.rootLayers) }
        .compactMap { node -> (String, TextData, Size2D)? in
            guard case .text(let text) = node.nodePayload else { return nil }
            return (node.name, text, node.bounds.size)
        }
    let names = [
        "Interviews Shadowing",
        "Personas Role object",
        "Share ideas All idea",
        "Mockups Storyboards",
        "Understand impedimen"
    ]
    for name in names {
        let match = try #require(textNodes.first { $0.0 == name })
        #expect(match.1.horizontalAlignment == .center)
        #expect(match.1.isFixedWidth == false)
        #expect(match.1.lineHeight == 24)
        #expect(match.1.lineSpacingBehaviour == 2)
        #expect(match.1.glyphBounds != nil)
    }
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func dribbbleStyleGuideDecodesArchivedTextAndLogoHierarchy() throws {
    let url = try ExternalSketchFixtures.url("dribbble-logo-style-guide.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: url)
    let nodes = imported.document.pages.flatMap { allNodes($0.rootLayers) }
    let textValues = nodes.compactMap { node -> String? in
        guard case .text(let text) = node.nodePayload else { return nil }
        return text.content
    }
    #expect(textValues.contains("Pink"))
    #expect(textValues.contains("#EA4C89"))
    #expect(textValues.contains(where: { $0.hasPrefix("You’re encouraged to use the official Dribbble colors") }))
    let description = try #require(nodes.first { $0.name == "You’re encouraged to" })
    guard case .text(let descriptionText) = description.nodePayload else {
        Issue.record("Expected the Dribbble usage note to remain a text node")
        return
    }
    // The source layer serializes textBehaviour as numeric value 1 and has
    // an 843x81 frame. It must be treated as a fixed-width box so CoreText
    // wraps the archived string inside that frame.
    #expect(descriptionText.isFixedWidth)
    #expect(description.bounds.size == Size2D(width: 843, height: 81))

    let pink = try #require(nodes.first { $0.name == "Pink" })
    #expect(pink.fills.first?.color == .rgba(0.9176470588, 0.2980392157, 0.537254902, 1))
    guard case .text(let pinkText) = pink.nodePayload else {
        Issue.record("Pink was not imported as a text node")
        return
    }
    #expect(pinkText.glyphBounds?.origin == Point2D(x: 1, y: 5))
    #expect(pinkText.glyphBounds?.size == Size2D(width: 42, height: 16))

    let ball = try #require(nodes.first { $0.name == "dribbble-ball" })
    guard case .image(let ballImage) = ball.nodePayload else {
        Issue.record("dribbble-ball was not imported as an image node")
        return
    }
    #expect(ballImage.data?.count ?? 0 > 30)
    #expect(ballImage.data?.prefix(4).elementsEqual([0xC5, 0xD0, 0xD3, 0xC6]) == true)

    let logoGroups = nodes.filter { $0.name == "LOGO" || $0.name == "LOGO Copy" }
    #expect(logoGroups.count == 2)
    #expect(logoGroups.allSatisfy { group in
        group.children.count == 2
            && group.children.contains(where: { $0.name == "Oval" && !$0.children.isEmpty })
            && group.children.contains(where: { $0.name == "Combined Shape" && $0.children.count == 4 })
    })
    let stripePaths = logoGroups.flatMap { group in
        group.children
            .filter { $0.name == "Combined Shape" }
            .flatMap(\.children)
            .filter { $0.name.hasPrefix("Path 2") }
            .compactMap { node -> PathData? in
                guard case .path(let path) = node.nodePayload else { return nil }
                return path
            }
    }
    #expect(stripePaths.count == 6)
    #expect(stripePaths.allSatisfy { $0.contours.first?.points.isEmpty == false })

    func renderNode(_ node: DesignNode) -> RenderNode {
        RenderNode(
            id: node.id,
            name: node.name,
            bounds: node.bounds,
            transform: node.transform,
            visibility: node.visibility,
            locked: node.locked,
            opacity: node.opacity,
            blendMode: node.blendMode,
            fills: node.fills,
            strokes: node.strokes,
            effects: node.effects,
            nodePayload: node.nodePayload,
            isMask: node.isMask,
            children: node.children.map(renderNode)
        )
    }
    for group in logoGroups {
        let combined = try #require(group.children.first { $0.name == "Combined Shape" })
        let mesh = GeometryBuilder.buildMesh(for: renderNode(combined))
        #expect(!mesh.triangles.isEmpty)
        #expect(mesh.contours.count > 1)
    }
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func calendarBoxesPreserveSerializedVerticalGradientPanels() throws {
    let url = try ExternalSketchFixtures.url("2022-calendar-agensip/2022-calendar-agensip.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: url)
    let box = try #require(allNodes(imported.document.pages.flatMap(\.rootLayers)).first {
        $0.id.rawValue.uuidString == "2B919877-81E7-BEA3-1FF2-8E14FFE50139"
    })
    let fill = try #require(box.fills.first)

    #expect(box.name == "Box")
    // The importer normalizes the page around the artboard origin, while
    // preserving the Box's serialized dimensions.
    #expect(box.bounds.size == Size2D(width: 120, height: 948))
    #expect(fill.enabled)
    #expect(fill.kind == .linearGradient)
    // `fill.color.alpha` is 0 in the Sketch source, but it is a gradient
    // fallback color. Overall opacity is controlled by contextSettings;
    // the visible coverage belongs to the individual gradient stops.
    #expect(abs(fill.opacity - 1) < 0.000_001)
    let renderBox = RenderNode(
        id: box.id,
        name: box.name,
        bounds: box.bounds,
        transform: box.transform,
        visibility: box.visibility,
        locked: box.locked,
        opacity: box.opacity,
        blendMode: box.blendMode,
        fills: box.fills,
        strokes: box.strokes,
        effects: box.effects,
        nodePayload: box.nodePayload,
        isMask: box.isMask,
        children: []
    )
    #expect(!GeometryCache().mesh(for: renderBox).triangles.isEmpty)
    #expect(abs(fill.gradient.fromX - 0.5) < 0.000_001)
    #expect(abs(fill.gradient.fromY) < 0.000_001)
    #expect(abs(fill.gradient.toX - 0.5) < 0.000_001)
    #expect(abs(fill.gradient.toY - 1) < 0.000_001)
    let stops = fill.gradient.stops.sorted { $0.position < $1.position }
    #expect(stops.count == 4)
    #expect(abs(stops[0].opacity) < 0.000_001)
    #expect(abs(stops[1].opacity - 1) < 0.000_001)
    #expect(abs(stops[2].opacity - 0.8071808219) < 0.000_001)
    #expect(abs(stops[3].opacity) < 0.000_001)
    for stop in stops {
        guard case let .rgba(red, green, blue, alpha) = stop.color else {
            Issue.record("Calendar gradient stop must remain an RGBA source color")
            continue
        }
        #expect(abs(red - 0.9628124833) < 0.000_001)
        #expect(abs(green - 0.9741687179) < 0.000_001)
        #expect(abs(blue - 0.9875000119) < 0.000_001)
        #expect(abs(alpha - 1) < 0.000_001)
    }
}

private func pointInside(_ point: Point2D, contour: [Point2D]) -> Bool {
    var crossings = 0
    for index in contour.indices {
        let a = contour[index]
        let b = contour[(index + 1) % contour.count]
        guard (a.y > point.y) != (b.y > point.y) else { continue }
        let x = (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x
        if point.x < x { crossings += 1 }
    }
    return !crossings.isMultiple(of: 2)
}

private func writeJSON(_ object: Any, to url: URL) throws {
    let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted])
    try data.write(to: url, options: [.atomic])
}
