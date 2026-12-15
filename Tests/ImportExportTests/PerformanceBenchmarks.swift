import DocumentIO
import EditorCommands
import EditorCore
import EditorInteraction
import ImportExport
@testable import MetalCanvas
import Metal
import QuartzCore
import Foundation
import Testing

@Suite(.serialized)
struct MetalRendererIntegrationTests {

    @MainActor
    @Test func metalRendererCompilesAllGPUPipelines() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            print("[Benchmark] Metal device unavailable, skipping renderer pipeline validation")
            return
        }
        #expect(CanvasMetalRenderer(device: device) != nil)
    }

    @MainActor
    @Test func metalRendererExportsSelectedNodeToOffscreenTexture() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            print("[Benchmark] Metal device unavailable, skipping offscreen export validation")
            return
        }
        guard let renderer = CanvasMetalRenderer(device: device) else {
            #expect(Bool(false), "Metal renderer initialization failed")
            return
        }

        let pageID = NodeID()
        let nodeID = NodeID()
        let document = DesignDocument(pages: [
            DesignPage(id: pageID, rootLayers: [
                DesignNode(
                    id: nodeID,
                    name: "Export Rectangle",
                    bounds: Rect2D(origin: Point2D(x: 12, y: 8), size: Size2D(width: 64, height: 32)),
                    fills: [FillStyle(color: .hex("#4F8CFF"))],
                    nodePayload: .rectangle(.init())
                )
            ])
        ])
        let scene = SceneBuilder().build(from: document, pageID: pageID)

        let image = try #require(renderer.exportNodeImage(for: nodeID, in: scene, scale: 1))
        #expect(image.width == 64)
        #expect(image.height == 32)

        let doubleScaleImage = try #require(renderer.exportNodeImage(for: nodeID, in: scene, scale: 2))
        #expect(doubleScaleImage.width == 128)
        #expect(doubleScaleImage.height == 64)
    }

    @MainActor
    @Test func metalRendererSubmitsCachedViewportFrames() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            print("[Benchmark] Metal device unavailable, skipping cached viewport submission")
            return
        }
        guard let renderer = CanvasMetalRenderer(device: device) else {
            #expect(Bool(false), "Metal renderer initialization failed")
            return
        }

        let fixture = makeSyntheticBenchmarkDocument(totalLeafNodes: 1200)
        var scene = SceneBuilder().build(from: fixture.document, pageID: fixture.pageID)
        // Exercise the non-flat renderer topology that Sketch imports use: an
        // Artboard clip containing a ShapeGroup. Pan frames must still execute
        // the compiled Metal command stream rather than re-walking these nodes.
        scene.rootNodes[0].children[0].nodePayload = .group(.init(isSketchShapeGroup: true))
        // Ordinary document-space shadows are also cacheable. This guards the
        // optimization used by large UI kits with many drop shadows.
        scene.rootNodes[0].children[0].effects = [.init(offsetY: 2, blur: 2)]
        let drawableSize = CGSize(width: 640, height: 480)
        let targetTexture = try makeOffscreenRenderTarget(device: device, size: drawableSize)

        let frameCount = 30
        var submittedFrames = 0
        for frame in 0..<frameCount {
            let viewport = CanvasViewport(
                origin: Point2D(x: Double(frame * 24), y: Double(frame * 12)),
                zoomScale: 0.75,
                viewportSize: Size2D(width: 640, height: 480)
            )
            guard let commandBuffer = renderer.draw(
                targetTexture: targetTexture,
                drawableSize: drawableSize,
                backingScale: 1,
                viewport: viewport,
                renderScene: scene
            ) else {
                #expect(Bool(false), "Metal renderer did not create a command buffer")
                return
            }
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            if let error = commandBuffer.error {
                print("[Benchmark] cached viewport GPU frame error: \(error)")
            }
            #expect(commandBuffer.status == .completed)
            #expect(renderer.didUseStaticGPUScene)
            submittedFrames += 1
        }
        print("[Benchmark] cached viewport GPU frames submitted: \(submittedFrames)")
        #expect(submittedFrames == frameCount)
    }

    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LARKDRAW_BENCH_SKETCH_URL"] != nil, "Requires LARKDRAW_BENCH_SKETCH_URL")) func metalRendererSubmitsImportedSketchTextureScene() throws {
        let sketchURL = try #require(benchmarkSketchURL())
        guard let device = MTLCreateSystemDefaultDevice(),
              let renderer = CanvasMetalRenderer(device: device) else {
            print("[Benchmark] Metal device or renderer unavailable, skipping texture scene submission")
            return
        }

        let imported = try SketchDocumentImporter.importDocument(from: sketchURL)
        guard let page = imported.document.pages.first else {
            #expect(Bool(false), "Imported Sketch document has no pages")
            return
        }
        let scene = SceneBuilder().build(from: imported.document, pageID: page.id)
        let drawableSize = CGSize(width: 900, height: 700)
        let targetTexture = try makeOffscreenRenderTarget(device: device, size: drawableSize)

        // The document can be attached after the Metal view is created. Verify
        // that a scene captured before embedded fonts arrive is rebuilt afterward.
        if let commandBuffer = renderer.draw(
               targetTexture: targetTexture,
               drawableSize: drawableSize,
               backingScale: 1,
               viewport: CanvasViewport(
                   origin: Point2D(),
                   zoomScale: 0.5,
                   viewportSize: Size2D(width: 900, height: 700)
               ),
               renderScene: scene
           ) {
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
        }
        renderer.setEmbeddedFonts(imported.document.embeddedFonts)

        for frame in 0..<30 {
            let viewport = CanvasViewport(
                origin: Point2D(x: Double(frame * 4), y: Double(frame * 2)),
                zoomScale: 0.5,
                viewportSize: Size2D(width: 900, height: 700)
            )
            guard let commandBuffer = renderer.draw(
                targetTexture: targetTexture,
                drawableSize: drawableSize,
                backingScale: 1,
                viewport: viewport,
                renderScene: scene
            ) else {
                #expect(Bool(false), "Metal renderer did not create an imported Sketch command buffer")
                return
            }
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            if let error = commandBuffer.error {
                print("[Benchmark] imported Sketch GPU frame error: \(error)")
            }
            #expect(commandBuffer.status == .completed)
        }
    }
}


@MainActor
@Test func metalRendererKeepsShapeGroupOwnedOpenPathStrokes() {
    // Sketch ShapeGroups may place the border on the group while each child
    // ShapePath is an open Bézier with no local border (for example bridge
    // cables). Such a group deliberately has no fill mesh.
    let cable = RenderNode(
        id: .init(),
        name: "Cable",
        bounds: .init(origin: .init(x: 0, y: 0), size: .init(width: 100, height: 80)),
        transform: .init(),
        visibility: true,
        locked: false,
        opacity: 1,
        fills: [],
        strokes: [],
        effects: [],
        nodePayload: .path(.init(
            points: [
                .init(position: .init(x: 0, y: 80), outHandle: .init(x: 20, y: 20)),
                .init(position: .init(x: 100, y: 0), inHandle: .init(x: 80, y: 60))
            ],
            isClosed: false
        ))
    )
    let cables = RenderNode(
        id: .init(),
        name: "Cables",
        bounds: cable.bounds,
        transform: .init(),
        visibility: true,
        locked: false,
        opacity: 1,
        fills: [],
        strokes: [.init(color: .hex("#00DC82"), width: 2)],
        effects: [],
        nodePayload: .group(.init(isSketchShapeGroup: true)),
        children: [cable]
    )

    #expect(GeometryBuilder.buildMesh(for: cables).isEmpty)
    #expect(CanvasMetalRenderer.shouldDrawOpenShapePathDescendants(of: cables))
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func clutchReviewsLargeCompoundShapeTriangulatesWithoutQuadraticRescan() throws {
    let url = try ExternalSketchFixtures.url("clutch-reviews-design-for-linkedin-adil.sketch")

    let imported = try SketchDocumentImporter.importDocument(from: url)
    let page = try #require(imported.document.pages.first)
    let scene = SceneBuilder().build(from: imported.document, pageID: page.id)
    let fill = try #require(findRenderNode(named: "Fill 25", in: scene.rootNodes))
    let start = Date()
    // `Fill 25` uses Sketch's even-odd ShapeGroup rule. The renderer keeps
    // its serialized child contours as Metal stencil operands, avoiding a
    // CPU-resolved 8M-triangle fill while retaining the exact hole semantics.
    let mesh = GeometryBuilder.evenOddOperandMesh(for: fill)
    let elapsed = Date().timeIntervalSince(start)

    // This source ShapeGroup owns one even-odd fill over 2,860 closed
    // ShapePaths. Its immutable operand geometry must stay fast to prepare;
    // the Metal stencil pass applies the group fill rule at raster time.
    #expect(!mesh.triangles.isEmpty)
    print(String(format: "[Benchmark] clutch Fill 25 mesh: %.2f ms, triangles=%d", elapsed * 1_000, mesh.triangles.count))
    #expect(elapsed < 1)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func clutchReviewsSelectedOPreservesCounterInImportedMesh() throws {
    let url = try ExternalSketchFixtures.url("clutch-reviews-design-for-linkedin-adil.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: url)
    let page = try #require(imported.document.pages.first)
    let scene = SceneBuilder().build(from: imported.document, pageID: page.id)
    let id = NodeID(rawValue: try #require(UUID(uuidString: "4373F31F-47E7-4F70-A028-B3C4890638BC")))
    let glyph = try #require(findRenderNode(id: id, in: scene.rootNodes))
    // `drawVisualNode` paints ShapeGroup fills through the fill-specific
    // cache entry. Exercise that exact renderer input rather than a nearby
    // general geometry API.
    let mesh = GeometryCache().mesh(for: glyph, fill: true)
    #expect(mesh.contours.count == 2)
    let inner = try #require(mesh.contours.last)
    let innerCenter = Point2D(
        x: (inner.map(\.x).min()! + inner.map(\.x).max()!) * 0.5,
        y: (inner.map(\.y).min()! + inner.map(\.y).max()!) * 0.5
    )
    #expect(!mesh.triangles.contains { triangleContains(innerCenter, $0) })

    func signedArea(_ contour: [Point2D]) -> Double {
        zip(contour, contour.dropFirst() + [contour[0]]).reduce(0) { area, edge in
            area + edge.0.x * edge.1.y - edge.1.x * edge.0.y
        } * 0.5
    }
    func triangleArea(_ triangle: GeometryTriangle) -> Double {
        abs((triangle.b.x - triangle.a.x) * (triangle.c.y - triangle.a.y)
            - (triangle.b.y - triangle.a.y) * (triangle.c.x - triangle.a.x)) * 0.5
    }
    // This catches a partial glyph even when its geometric centre happens to
    // remain a hole: the Metal fill input must cover the complete non-zero
    // region represented by the two serialized contours.
    let expectedArea = abs(mesh.contours.map(signedArea).reduce(0, +))
    let triangleArea = mesh.triangles.map(triangleArea).reduce(0, +)
    #expect(abs(triangleArea - expectedArea) < 0.001)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func healthDashboardImportReportsLargePageCost() throws {
    let url = try ExternalSketchFixtures.url("Health Dashboard UI Kit Cr8tiv Yemmy/Health Dashboard UI Kit.sketch")

    let start = DispatchTime.now().uptimeNanoseconds
    let imported = try SketchDocumentImporter.importDocument(from: url)
    let importMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    let page = try #require(imported.document.pages.first)
    let sceneStart = DispatchTime.now().uptimeNanoseconds
    let scene = SceneBuilder().build(from: imported.document, pageID: page.id)
    let sceneMs = Double(DispatchTime.now().uptimeNanoseconds - sceneStart) / 1_000_000
    print(String(format: "[Benchmark] health dashboard import: %.2f ms, scene: %.2f ms, nodes=%d", importMs, sceneMs, scene.rootNodes.count))
    #expect(!scene.rootNodes.isEmpty)
}

@Test(.enabled(if: ExternalSketchFixtures.enabled, "Requires LARKDRAW_SKETCH_FIXTURES directory")) func healthDashboardPieChartBooleanInputsAreSerializedAsCompoundWinding() throws {
    let url = try ExternalSketchFixtures.url("Health Dashboard UI Kit Cr8tiv Yemmy/Health Dashboard UI Kit.sketch")
    let imported = try SketchDocumentImporter.importDocument(from: url)
    let page = try #require(imported.document.pages.first)
    let scene = SceneBuilder().build(from: imported.document, pageID: page.id)
    var nodes: [RenderNode] = []
    func collect(_ node: RenderNode) {
        nodes.append(node)
        node.children.forEach(collect)
    }
    scene.rootNodes.forEach(collect)

    let masks = nodes.filter {
        $0.isMask && abs($0.bounds.size.width - 99.82199) < 0.01
    }
    #expect(!masks.isEmpty)
    for mask in masks.prefix(2) {
        let mesh = GeometryCache().mesh(for: mask)
        let operations: [Int?] = mask.children.compactMap { child in
            guard case .path(let path) = child.nodePayload else { return nil }
            return path.booleanOperation
        }
        print("[PieTrace] mask=\(mask.id) payload=\(mask.nodePayload) winding=\(mask.children.compactMap { child -> Int? in if case .path(let path) = child.nodePayload { return path.windingRule }; return nil }) operations=\(operations) contours=\(mesh.contours.count) triangles=\(mesh.triangles.count)")
        #expect(operations.allSatisfy { $0 == -1 })
        #expect(mesh.contours.count == 2)
        #expect(!mesh.triangles.isEmpty)
        let inner = try #require(mesh.contours.min { lhs, rhs in
            let lhsWidth = (lhs.map(\.x).max() ?? 0) - (lhs.map(\.x).min() ?? 0)
            let rhsWidth = (rhs.map(\.x).max() ?? 0) - (rhs.map(\.x).min() ?? 0)
            return lhsWidth < rhsWidth
        })
        let innerBounds = inner.reduce(
            (minX: Double.infinity, minY: Double.infinity, maxX: -Double.infinity, maxY: -Double.infinity)
        ) { result, point in
            (
                minX: min(result.minX, point.x), minY: min(result.minY, point.y),
                maxX: max(result.maxX, point.x), maxY: max(result.maxY, point.y)
            )
        }
        print("[PieTrace] innerContour points=\(inner.count) bounds=\(innerBounds)")
        let center = Point2D(
            x: (innerBounds.minX + innerBounds.maxX) * 0.5,
            y: (innerBounds.minY + innerBounds.maxY) * 0.5
        )
        let radii = inner.map { hypot($0.x - center.x, $0.y - center.y) }
        let radialError = (radii.max() ?? 0) - (radii.min() ?? 0)
        print("[PieTrace] innerRadialError=\(radialError)")
        #expect(radialError < 0.5)

        var unionMask = mask
        if unionMask.children.count > 1,
           case .path(var innerPath) = unionMask.children[1].nodePayload {
            innerPath.booleanOperation = 0 // Sketch Union
            unionMask.children[1].nodePayload = .path(innerPath)
            let unionMesh = GeometryCache().mesh(for: unionMask)
            let center = mask.bounds.center
            let centerIsHoleWithAdd = !mesh.triangles.contains { triangleContains(center, $0) }
            let centerIsFilledWithUnion = unionMesh.triangles.contains { triangleContains(center, $0) }
            print("[PieTrace] addCenterHole=\(centerIsHoleWithAdd) unionCenterFilled=\(centerIsFilledWithUnion) unionContours=\(unionMesh.contours.count)")
            #expect(centerIsHoleWithAdd)
            #expect(centerIsFilledWithUnion)
        }
    }
}

private func makeOffscreenRenderTarget(device: MTLDevice, size: CGSize) throws -> MTLTexture {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm_srgb,
        width: Int(size.width),
        height: Int(size.height),
        mipmapped: false
    )
    descriptor.storageMode = .private
    descriptor.usage = [.renderTarget]
    return try #require(device.makeTexture(descriptor: descriptor))
}

private struct BenchmarkDocumentFixture {
    var document: DesignDocument
    var pageID: NodeID
    var packageURL: URL
    var nodeCount: Int
}

@MainActor
@Test func syntheticLargeDocumentCanBeSavedLoadedAndRendered() throws {
    let fixture = makeSyntheticBenchmarkDocument(totalLeafNodes: 1200)
    let rootURL = benchmarkRootURL()
    try prepareEmptyDirectory(at: rootURL)

    let packageURL = rootURL.appendingPathComponent("synthetic-1200.vdesign", isDirectory: true)
    try prepareEmptyDirectory(at: packageURL)

    print("[Benchmark] synthetic nodes: \(fixture.nodeCount)")
    _ = try measure("save synthetic package") {
        try DocumentPackageStore.save(
            document: fixture.document,
            to: packageURL,
            documentID: UUID(),
            generator: .init(app: "larkdraw-benchmark", version: "1.0")
        )
    }

    let loaded = try measure("load synthetic package") {
        try DocumentPackageStore.load(from: packageURL)
    }

    let loadedNodeCount = countNodes(in: loaded.archive.document)
    #expect(loadedNodeCount == fixture.nodeCount)
    #expect(loaded.archive.document.page(with: fixture.pageID) != nil)

    let builder = SceneBuilder()
    let scene = measure("build synthetic scene") {
        builder.build(from: loaded.archive.document, pageID: fixture.pageID)
    }

    #expect(scene.rootNodes.count == 1)
    #expect(scene.allNodeIDs.count == fixture.nodeCount)
    print("[Benchmark] synthetic package path: \(packageURL.path)")
}

@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["LARKDRAW_BENCH_SKETCH_URL"] != nil, "Requires LARKDRAW_BENCH_SKETCH_URL")) func sketchTemplateCanBeBenchmarkedWhenAvailable() throws {
    let sketchURL = try #require(benchmarkSketchURL())

    print("[Benchmark] sketch source: \(sketchURL.path)")
    let imported = try measure("import sketch document") {
        try SketchDocumentImporter.importDocument(from: sketchURL)
    }

    let importedNodeCount = countNodes(in: imported.document)
    print("[Benchmark] imported sketch nodes: \(importedNodeCount)")
    var menuItemDiagnostics: [(String, Int, [String])] = []
    func collectMenuItems(from nodes: [DesignNode]) {
        for node in nodes {
            if node.name == "Menu Item" {
                menuItemDiagnostics.append((node.id.rawValue.uuidString, node.children.count, node.children.map(\.name)))
            }
            collectMenuItems(from: node.children)
        }
    }
    for page in imported.document.pages {
        collectMenuItems(from: page.rootLayers)
    }
    print("[Benchmark] menu items: \(menuItemDiagnostics.count) \(menuItemDiagnostics.prefix(6).map { ($0.1, $0.2) })")
    let normalizedDocument = CommandDispatcher(document: imported.document).document
    var normalizedMenuItemDiagnostics: [(Int, [String])] = []
    func collectNormalizedMenuItems(from nodes: [DesignNode]) {
        for node in nodes {
            if node.name == "Menu Item" {
                normalizedMenuItemDiagnostics.append((node.children.count, node.children.map(\.name)))
            }
            collectNormalizedMenuItems(from: node.children)
        }
    }
    for page in normalizedDocument.pages {
        collectNormalizedMenuItems(from: page.rootLayers)
    }
    print("[Benchmark] normalized menu items: \(normalizedMenuItemDiagnostics.count) \(normalizedMenuItemDiagnostics.prefix(6))")
    #expect(normalizedMenuItemDiagnostics.count == menuItemDiagnostics.count)
    #expect(normalizedMenuItemDiagnostics.allSatisfy { $0.0 > 0 })
    func printFirstMenuItem(from nodes: [DesignNode]) {
        for node in nodes {
            if node.name == "Menu Item" {
                let texts = node.children.compactMap { child -> String? in
                    guard child.visibility, case .text(let text) = child.nodePayload else { return nil }
                    return text.content
                }
                print("[Benchmark] menu item bounds=\(node.bounds) texts=\(texts)")
                for child in node.children {
                    print("[Benchmark] menu child name=\(child.name) bounds=\(child.bounds) visible=\(child.visibility) opacity=\(child.opacity) payload=\(child.nodePayload)")
                }
            }
            printFirstMenuItem(from: node.children)
        }
    }
    for page in imported.document.pages {
        printFirstMenuItem(from: page.rootLayers)
    }

    let rootURL = benchmarkRootURL()
    try prepareEmptyDirectory(at: rootURL)
    let packageURL = rootURL.appendingPathComponent("sketch-imported.vdesign", isDirectory: true)
    try prepareEmptyDirectory(at: packageURL)

    _ = try measure("save imported sketch package") {
        try DocumentPackageStore.save(
            document: imported.document,
            to: packageURL,
            documentID: UUID(),
            generator: .init(app: "larkdraw-benchmark", version: "1.0")
        )
    }

    let loaded = try measure("load imported sketch package") {
        try DocumentPackageStore.load(from: packageURL)
    }

    var loadedMenuItemDiagnostics: [(String, Int, [String])] = []
    func collectLoadedMenuItems(from nodes: [DesignNode]) {
        for node in nodes {
            if node.name == "Menu Item" {
                loadedMenuItemDiagnostics.append((node.id.rawValue.uuidString, node.children.count, node.children.map(\.name)))
            }
            collectLoadedMenuItems(from: node.children)
        }
    }
    for page in loaded.archive.document.pages {
        collectLoadedMenuItems(from: page.rootLayers)
    }
    print("[Benchmark] loaded menu items: \(loadedMenuItemDiagnostics.count) \(loadedMenuItemDiagnostics.prefix(6).map { ($0.1, $0.2) })")
    #expect(loadedMenuItemDiagnostics.count == menuItemDiagnostics.count)
    #expect(loadedMenuItemDiagnostics.allSatisfy { $0.1 > 0 })

    guard let pageID = loaded.archive.document.pages.first?.id else {
        print("[Benchmark] imported sketch document has no pages")
        return
    }

    let builder = SceneBuilder()
    _ = measure("build imported sketch scene") {
        builder.build(from: loaded.archive.document, pageID: pageID)
    }

    print("[Benchmark] imported sketch package path: \(packageURL.path)")
}

private func makeSyntheticBenchmarkDocument(totalLeafNodes: Int) -> BenchmarkDocumentFixture {
    precondition(totalLeafNodes >= 1000, "Benchmark should contain at least 1000 leaf nodes")

    let pageID = NodeID()
    let artboardID = NodeID()

    let artboardOrigin = Point2D(x: 120, y: 120)
    let artboardSize = Size2D(width: 2440, height: 1880)
    let pageSettings = PageSettings(size: artboardSize)
    let artboardBounds = Rect2D(origin: artboardOrigin, size: artboardSize)

    let groupCount = 12
    let leavesPerGroup = totalLeafNodes / groupCount
    precondition(leavesPerGroup * groupCount == totalLeafNodes, "Leaf nodes should divide evenly across groups")

    let groupColumns = 4
    let groupStrideX = 560.0
    let groupStrideY = 500.0
    let groupSize = Size2D(width: 460, height: 400)
    let leafSpacingX = 42.0
    let leafSpacingY = 36.0

    var groups: [DesignNode] = []
    var generatedLeafCount = 0

    for groupIndex in 0..<groupCount {
        let row = groupIndex / groupColumns
        let column = groupIndex % groupColumns
        let groupOrigin = Point2D(
            x: artboardOrigin.x + 56 + Double(column) * groupStrideX,
            y: artboardOrigin.y + 64 + Double(row) * groupStrideY
        )
        var children: [DesignNode] = []
        var groupBounds: Rect2D?

        for leafIndex in 0..<leavesPerGroup {
            let globalIndex = generatedLeafCount + leafIndex
            let leafRow = leafIndex / 10
            let leafColumn = leafIndex % 10
            let childOrigin = Point2D(
                x: groupOrigin.x + 12 + Double(leafColumn) * leafSpacingX,
                y: groupOrigin.y + 12 + Double(leafRow) * leafSpacingY
            )

            let variant = globalIndex % 7
            let child = syntheticLeafNode(
                index: globalIndex,
                variant: variant,
                parentID: artboardID,
                origin: childOrigin
            )

            children.append(child)
            groupBounds = groupBounds.map { $0.union(child.bounds) } ?? child.bounds
        }

        generatedLeafCount += leavesPerGroup

        let bounds = groupBounds?.union(Rect2D(origin: groupOrigin, size: groupSize)) ?? Rect2D(origin: groupOrigin, size: groupSize)
        groups.append(
            DesignNode(
                name: "Group \(groupIndex + 1)",
                parentID: artboardID,
                children: children,
                bounds: bounds,
                nodePayload: .group(.init())
            )
        )
    }

    let artboard = DesignNode(
        id: artboardID,
        name: "Stress Artboard",
        children: groups,
        bounds: artboardBounds,
        fills: [
            FillStyle(enabled: true, kind: .solid, color: .hex("#FFFFFF"), opacity: 1)
        ],
        strokes: [
            StrokeStyle(enabled: true, color: .hex("#CBD5E1"), opacity: 1, width: 1, position: .inside)
        ],
        nodePayload: .artboard(.init(backgroundColor: "#FFFFFF", backgroundEnabled: true, clipsContent: true))
    )

    let page = DesignPage(
        id: pageID,
        name: "Benchmark",
        rootLayers: [artboard],
        pageSettings: pageSettings
    )

    let document = DesignDocument(
        metadata: .init(name: "Synthetic 1200 Benchmark"),
        pages: [page]
    )

    return BenchmarkDocumentFixture(
        document: document,
        pageID: pageID,
        packageURL: benchmarkRootURL().appendingPathComponent("synthetic-1200.vdesign", isDirectory: true),
        nodeCount: countNodes(in: document)
    )
}

private func syntheticLeafNode(
    index: Int,
    variant: Int,
    parentID: NodeID,
    origin: Point2D
) -> DesignNode {
    switch variant {
    case 0:
        return DesignNode(
            name: "Rectangle \(index)",
            parentID: parentID,
            bounds: Rect2D(origin: origin, size: Size2D(width: 28, height: 24)),
            fills: [FillStyle(color: .hex("#4F8CFF"), opacity: 1)],
            strokes: [StrokeStyle(enabled: true, color: .hex("#1E40AF"), opacity: 0.7, width: 1)],
            nodePayload: .rectangle(.init(cornerRadius: Double(index % 12), cornerSmoothing: 0.6))
        )
    case 1:
        return DesignNode(
            name: "Ellipse \(index)",
            parentID: parentID,
            bounds: Rect2D(origin: origin, size: Size2D(width: 26, height: 26)),
            fills: [FillStyle(color: .hex("#A78BFA"), opacity: 1)],
            strokes: [StrokeStyle(enabled: true, color: .hex("#6D28D9"), opacity: 0.5, width: 1)],
            nodePayload: .ellipse(.init())
        )
    case 2:
        return DesignNode(
            name: "Text \(index)",
            parentID: parentID,
            bounds: Rect2D(origin: origin, size: Size2D(width: 92, height: 20)),
            fills: [FillStyle(color: .hex("#111827"), opacity: 1)],
            nodePayload: .text(.init(
                horizontalAlignment: .left,
                verticalAlignment: .top,
                content: "Hello \(index)",
                fontName: "SF Pro",
                fontSize: 12,
                lineSpacing: 0
            ))
        )
    case 3:
        return DesignNode(
            name: "Line \(index)",
            parentID: parentID,
            bounds: Rect2D(origin: origin, size: Size2D(width: 88, height: 12)),
            strokes: [
                StrokeStyle(
                    enabled: true,
                    color: .hex("#111827"),
                    opacity: 0.35,
                    width: 2,
                    position: .center,
                    lineCap: .round,
                    lineJoin: .round,
                    startArrowhead: .none,
                    endArrowhead: .none
                )
            ],
            nodePayload: .path(
                PathData(
                    points: [
                        .init(position: .init(x: 0, y: 6)),
                        .init(position: .init(x: 88, y: 6))
                    ],
                    isClosed: false,
                    intent: .line
                )
            )
        )
    case 4:
        return DesignNode(
            name: "Arrow \(index)",
            parentID: parentID,
            bounds: Rect2D(origin: origin, size: Size2D(width: 88, height: 12)),
            strokes: [
                StrokeStyle(
                    enabled: true,
                    color: .hex("#64748B"),
                    opacity: 0.75,
                    width: 2,
                    position: .center,
                    lineCap: .round,
                    lineJoin: .round,
                    startArrowhead: .none,
                    endArrowhead: .filledArrow
                )
            ],
            nodePayload: .path(
                PathData(
                    points: [
                        .init(position: .init(x: 0, y: 6)),
                        .init(position: .init(x: 88, y: 6))
                    ],
                    isClosed: false,
                    intent: .arrow
                )
            )
        )
    case 5:
        let size = Size2D(width: 34, height: 34)
        let path = polygonPath(pointCount: 5, size: size)
        return DesignNode(
            name: "Polygon \(index)",
            parentID: parentID,
            bounds: Rect2D(origin: origin, size: size),
            fills: [FillStyle(color: .hex("#F59E0B"), opacity: 1)],
            strokes: [StrokeStyle(enabled: true, color: .hex("#92400E"), opacity: 0.9, width: 1.25)],
            nodePayload: .path(path)
        )
    default:
        let size = Size2D(width: 36, height: 36)
        let path = starPath(pointCount: 5, size: size)
        return DesignNode(
            name: "Star \(index)",
            parentID: parentID,
            bounds: Rect2D(origin: origin, size: size),
            fills: [FillStyle(color: .hex("#FACC15"), opacity: 1)],
            strokes: [StrokeStyle(enabled: true, color: .hex("#1F2937"), opacity: 0.95, width: 1.5)],
            nodePayload: .path(path)
        )
    }
}

private func polygonPath(pointCount: Int, size: Size2D) -> PathData {
    let center = Point2D(x: size.width * 0.5, y: size.height * 0.5)
    let radius = min(size.width, size.height) * 0.5 - 2
    let points = polygonPoints(pointCount: pointCount, center: center, radius: radius)
    return PathData(points: points, isClosed: true, intent: .polygon, polygonSides: pointCount)
}

private func starPath(pointCount: Int, size: Size2D) -> PathData {
    let center = Point2D(x: size.width * 0.5, y: size.height * 0.5)
    let outerRadius = min(size.width, size.height) * 0.5 - 2
    let innerRadius = outerRadius * 0.45
    let points = starPoints(pointCount: pointCount, center: center, outerRadius: outerRadius, innerRadius: innerRadius)
    return PathData(points: points, isClosed: true, intent: .star, polygonSides: pointCount)
}

private func polygonPoints(pointCount: Int, center: Point2D, radius: Double) -> [PathPoint] {
    guard pointCount >= 3 else { return [] }
    let rotation = -Double.pi / 2
    return (0..<pointCount).map { index in
        let theta = rotation + (Double(index) / Double(pointCount)) * (2 * Double.pi)
        return PathPoint(
            position: .init(
                x: center.x + cos(theta) * radius,
                y: center.y + sin(theta) * radius
            )
        )
    }
}

private func starPoints(pointCount: Int, center: Point2D, outerRadius: Double, innerRadius: Double) -> [PathPoint] {
    guard pointCount >= 3 else { return [] }
    let totalPoints = pointCount * 2
    let rotation = -Double.pi / 2
    return (0..<totalPoints).map { index in
        let radius = index.isMultiple(of: 2) ? outerRadius : innerRadius
        let theta = rotation + (Double(index) / Double(totalPoints)) * (2 * Double.pi)
        return PathPoint(
            position: .init(
                x: center.x + cos(theta) * radius,
                y: center.y + sin(theta) * radius
            )
        )
    }
}

private func measure<T>(_ label: String, _ body: () throws -> T) rethrows -> T {
    let start = DispatchTime.now().uptimeNanoseconds
    let value = try body()
    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    print(String(format: "[Benchmark] %@: %.2f ms", label, elapsed))
    return value
}

private func findRenderNode(named name: String, in nodes: [RenderNode]) -> RenderNode? {
    for node in nodes {
        if node.name == name { return node }
        if let descendant = findRenderNode(named: name, in: node.children) {
            return descendant
        }
    }
    return nil
}

private func findRenderNode(id: NodeID, in nodes: [RenderNode]) -> RenderNode? {
    for node in nodes {
        if node.id == id { return node }
        if let descendant = findRenderNode(id: id, in: node.children) {
            return descendant
        }
    }
    return nil
}

private func triangleContains(_ point: Point2D, _ triangle: GeometryTriangle) -> Bool {
    func cross(_ a: Point2D, _ b: Point2D, _ c: Point2D) -> Double {
        (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
    }
    let area = cross(triangle.a, triangle.b, triangle.c)
    guard abs(area) > 0.000_001 else { return false }
    let a = cross(triangle.a, triangle.b, point) / area
    let b = cross(triangle.b, triangle.c, point) / area
    let c = cross(triangle.c, triangle.a, point) / area
    return a >= -0.000_001 && b >= -0.000_001 && c >= -0.000_001
}

private func countNodes(in document: DesignDocument) -> Int {
    func visit(_ node: DesignNode) -> Int {
        1 + node.children.reduce(0) { partial, child in
            partial + visit(child)
        }
    }

    return document.pages.reduce(0) { partial, page in
        partial + page.rootLayers.reduce(0) { $0 + visit($1) }
    }
}

private func benchmarkRootURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("larkdraw-benchmark", isDirectory: true)
}

private func prepareEmptyDirectory(at url: URL) throws {
    let fileManager = FileManager.default
    if fileManager.fileExists(atPath: url.path) {
        try fileManager.removeItem(at: url)
    }
    try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
}

private func benchmarkSketchURL() -> URL? {
    let environment = ProcessInfo.processInfo.environment
    if let override = environment["LARKDRAW_BENCH_SKETCH_URL"] {
        let url = URL(fileURLWithPath: override)
        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }
    }

    return nil
}
