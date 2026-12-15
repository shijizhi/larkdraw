import Foundation
import EditorCore
import Testing

@Test func documentRoundTripLooksStable() throws {
    let childNodeID = NodeID()
    let pageID = NodeID()
    let document = DesignDocument(
        metadata: .init(name: "Sample"),
        pages: [
            DesignPage(
                id: pageID,
                name: "Page 1",
                rootLayers: [
                    DesignNode(
                        name: "Group",
                        children: [
                            DesignNode(
                                id: childNodeID,
                                name: "Rectangle",
                                nodePayload: .rectangle(.init(cornerRadius: 12))
                            )
                        ],
                        nodePayload: .group(.init()),
                        exportSettings: [
                            ExportSetting(scale: 2, format: .png, suffix: "@2x"),
                            ExportSetting(scale: 1, format: .svg, suffix: "vector", enabled: false)
                        ]
                    )
                ]
            )
        ]
    )

    let archive = DocumentArchive(document: document)
    let data = try archive.encodedData()
    let decodedArchive = try DocumentArchive.decode(data)
    let decoded = decodedArchive.document

    #expect(decoded.metadata.name == "Sample")
    #expect(decoded.pages.count == 1)
    #expect(decoded.pages[0].rootLayers.count == 1)
    #expect(decoded.page(with: pageID)?.name == "Page 1")
    #expect(decoded.pages[0].rootLayers[0].exportSettings.count == 2)
    #expect(decoded.pages[0].rootLayers[0].exportSettings[0].scale == 2)
    #expect(decoded.pages[0].rootLayers[0].exportSettings[0].format == .png)
    #expect(decoded.pages[0].rootLayers[0].exportSettings[0].suffix == "@2x")
    #expect(decoded.pages[0].rootLayers[0].exportSettings[1].format == .svg)
    #expect(decoded.pages[0].rootLayers[0].exportSettings[1].enabled == false)
    #expect(decoded.node(with: childNodeID)?.name == "Rectangle")
    #expect(decoded.node(with: childNodeID)?.nodePayload == .rectangle(.init(cornerRadius: 12)))
}

@Test func viewportConversionIsStable() {
    let viewport = CanvasViewport(
        origin: .init(x: -100, y: -50),
        zoomScale: 2,
        viewportSize: .init(width: 800, height: 600)
    )

    let documentPoint = viewport.documentPoint(from: .init(x: 200, y: 100))
    #expect(documentPoint.x == 0)
    #expect(documentPoint.y == 0)

    let viewPoint = viewport.viewPoint(from: .init(x: 0, y: 0))
    #expect(viewPoint.x == 200)
    #expect(viewPoint.y == 100)

    let panned = viewport.panned(by: .init(x: 20, y: 10))
    #expect(panned.origin.x == -110)
    #expect(panned.origin.y == -55)
}

@Test func viewportZoomKeepsDocumentAnchorStable() {
    let viewport = CanvasViewport(
        origin: .init(x: 50, y: 75),
        zoomScale: 1,
        viewportSize: .init(width: 800, height: 600)
    )
    let anchor = Point2D(x: 320, y: 240)
    let documentAnchor = viewport.documentPoint(from: anchor)

    let zoomed = viewport.zoomed(to: 2, anchoredAt: anchor)

    #expect(zoomed.documentPoint(from: anchor).x == documentAnchor.x)
    #expect(zoomed.documentPoint(from: anchor).y == documentAnchor.y)
}

@Test func viewportZoomClampsToSupportedRange() {
    let viewport = CanvasViewport(viewportSize: .init(width: 800, height: 600))
    let anchor = Point2D(x: 400, y: 300)

    #expect(viewport.zoomed(to: 0, anchoredAt: anchor).zoomScale == CanvasViewport.minimumZoomScale)
    #expect(viewport.zoomed(to: 1000, anchoredAt: anchor).zoomScale == CanvasViewport.maximumZoomScale)
}

@Test func viewportVisibleDocumentRectUsesViewportSpace() {
    let viewport = CanvasViewport(
        origin: .init(x: -40, y: 20),
        zoomScale: 2,
        viewportSize: .init(width: 800, height: 600)
    )

    let visible = viewport.visibleDocumentRect

    #expect(visible.origin.x == -40)
    #expect(visible.origin.y == 20)
    #expect(visible.size.width == 400)
    #expect(visible.size.height == 300)
}

@Test func documentIndexBuildsNodeLocations() {
    let childNodeID = NodeID()
    let pageID = NodeID()
    let document = DesignDocument(
        pages: [
            DesignPage(
                id: pageID,
                rootLayers: [
                    DesignNode(
                        name: "Root",
                        children: [
                            DesignNode(
                                id: childNodeID,
                                name: "Child",
                                parentID: nil,
                                nodePayload: .rectangle(.init())
                            )
                        ],
                        nodePayload: .group(.init())
                    )
                ]
            )
        ]
    )

    let index = document.index()
    let location = index.location(for: childNodeID)

    #expect(index.pageIDs == [pageID])
    #expect(location?.pageID == pageID)
    #expect(location?.path == [0, 0])
    #expect(location?.parentID != nil)
    #expect(index.diagnostics.contains(where: { diagnostic in
        if case .mismatchedParentID(let nodeID, let expected, let actual) = diagnostic {
            return nodeID == childNodeID && expected != nil && actual == nil
        }
        return false
    }))
}

@Test func inspectorCapabilitiesMatchPayloadSemantics() {
    let rectangle = NodePayload.rectangle(.init())
    #expect(rectangle.supportsFillInspector)
    #expect(rectangle.supportsStrokeInspector)
    #expect(rectangle.supportsCornerInspector)
    #expect(rectangle.supportsMaskInspector)
    #expect(rectangle.supportsInnerShadowInspector)

    let line = NodePayload.path(PathData(
        points: [
            PathPoint(position: .init(x: 0, y: 0)),
            PathPoint(position: .init(x: 100, y: 0))
        ],
        isClosed: false,
        intent: .line
    ))
    #expect(!line.supportsFillInspector)
    #expect(line.supportsStrokeInspector)
    #expect(!line.supportsMaskInspector)
    #expect(!line.supportsInnerShadowInspector)

    let arrow = NodePayload.path(PathData(
        points: [
            PathPoint(position: .init(x: 0, y: 0)),
            PathPoint(position: .init(x: 100, y: 0))
        ],
        isClosed: false,
        intent: .arrow
    ))
    #expect(!arrow.supportsFillInspector)
    #expect(arrow.supportsStrokeInspector)
    #expect(arrow.supportsArrowheadInspector)

    let polygon = NodePayload.path(PathData(
        points: [
            PathPoint(position: .init(x: 0, y: 0)),
            PathPoint(position: .init(x: 100, y: 0)),
            PathPoint(position: .init(x: 50, y: 100))
        ],
        isClosed: true,
        intent: .polygon
    ))
    #expect(polygon.supportsFillInspector)
    #expect(polygon.supportsStrokeInspector)
    #expect(polygon.supportsMaskInspector)
    #expect(polygon.supportsInnerShadowInspector)

    let text = NodePayload.text(.init())
    #expect(!text.supportsFillInspector)
    #expect(!text.supportsStrokeInspector)
    #expect(!text.supportsCornerInspector)
    #expect(!text.supportsMaskInspector)
    #expect(!text.supportsInnerShadowInspector)

    let image = NodePayload.image(.init())
    #expect(!image.supportsFillInspector)
    #expect(!image.supportsStrokeInspector)
    #expect(!image.supportsCornerInspector)
    #expect(!image.supportsMaskInspector)
    #expect(!image.supportsInnerShadowInspector)
    #expect(image.supportsEffectsInspector)

    let section = NodePayload.section(.init())
    #expect(!section.supportsFillInspector)
    #expect(!section.supportsStrokeInspector)
    #expect(!section.supportsEffectsInspector)

    let slice = NodePayload.slice(.init())
    #expect(!slice.supportsFillInspector)
    #expect(!slice.supportsStrokeInspector)
    #expect(!slice.supportsEffectsInspector)
}

@Test func originalFillTexturePresetsGenerateStableEmbeddedPNGData() {
    #expect(FillTexturePreset.all.count == 5)
    #expect(FillTexturePreset.all.map(\.id).count == Set(FillTexturePreset.all.map(\.id)).count)
    #expect(FillTexturePreset.all.map(\.fileName).allSatisfy { $0.hasPrefix("larkdraw-") })

    let data = FillTexturePreset.all.map(\.imageData.data)
    #expect(data.allSatisfy { $0?.prefix(8) == Data([137, 80, 78, 71, 13, 10, 26, 10]) })
    #expect(Set(data.compactMap { $0 }).count == FillTexturePreset.all.count)
    #expect(FillTexturePreset.all.allSatisfy { $0.imageData.contentMode == .tile })
    #expect(FillTexturePreset.all.allSatisfy { $0.imageData.data == FillTexturePreset.pngData(for: $0.id) })
}

@Test func imageComponentsMatchSerializedImagePayloads() {
    let bitmap = DesignNode(
        name: "Bitmap",
        nodePayload: .image(.init(fileName: "bitmap.png", data: Data([0x89, 0x50, 0x4E, 0x47])))
    )
    #expect(bitmap.isImageComponent)
    #expect(bitmap.containsImageContent)

    let imageFill = DesignNode(
        name: "Image Fill",
        fills: [
            FillStyle(
                enabled: true,
                kind: .pattern,
                pattern: PatternFill(
                    image: .init(fileName: "fill.png", data: Data([0x89, 0x50, 0x4E, 0x47]))
                )
            )
        ],
        nodePayload: .group(.init())
    )
    #expect(!imageFill.isImageComponent)
    #expect(imageFill.containsImageContent)

    let imageRectangle = DesignNode(
        name: "Rectangle",
        fills: [
            FillStyle(
                enabled: true,
                kind: .pattern,
                pattern: PatternFill(
                    image: .init(fileName: "rect-fill.png", data: Data([0x89, 0x50, 0x4E, 0x47]))
                )
            )
        ],
        nodePayload: .rectangle(.init())
    )
    #expect(!imageRectangle.isImageComponent)
    #expect(imageRectangle.containsImageContent)

    let nestedImage = DesignNode(
        name: "Image Group",
        children: [
            DesignNode(
                name: "Mask",
                children: [bitmap],
                nodePayload: .group(.init())
            )
        ],
        nodePayload: .symbolInstance(.init(symbolID: "symbol", masterAvailable: true))
    )
    #expect(!nestedImage.isImageComponent)
    #expect(nestedImage.containsImageContent)
}
