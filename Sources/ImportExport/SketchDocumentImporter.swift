import EditorCore
import CoreText
import Foundation
import ZIPFoundation

public enum ImportExportError: Error, LocalizedError, Sendable {
    case unsupportedFile(URL)
    case unableToReadArchive(URL)
    case missingSketchMetadata(URL)
    case missingSketchPages(URL)
    case invalidSketchJSON(URL)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFile(let url):
            return "Unsupported document format: \(url.lastPathComponent)"
        case .unableToReadArchive(let url):
            return "Unable to read Sketch archive: \(url.lastPathComponent)"
        case .missingSketchMetadata(let url):
            return "Missing meta.json in Sketch file: \(url.lastPathComponent)"
        case .missingSketchPages(let url):
            return "Missing pages folder in Sketch file: \(url.lastPathComponent)"
        case .invalidSketchJSON(let url):
            return "Invalid Sketch JSON in: \(url.lastPathComponent)"
        }
    }
}

public enum DocumentImporter {
    public static func importDocument(from url: URL) throws -> ImportedDocument {
        let normalizedURL = url.standardizedFileURL
        if normalizedURL.pathExtension.lowercased() == "sketch" {
            return try SketchDocumentImporter.importDocument(from: normalizedURL)
        }

        if normalizedURL.hasDirectoryPath {
            let metaURL = normalizedURL.appendingPathComponent("meta.json")
            let documentURL = normalizedURL.appendingPathComponent("document.json")
            if FileManager.default.fileExists(atPath: metaURL.path),
               FileManager.default.fileExists(atPath: documentURL.path) {
                return try SketchDocumentImporter.importDocument(from: normalizedURL)
            }
        }

        throw ImportExportError.unsupportedFile(normalizedURL)
    }
}

public enum SketchDocumentImporter {
    public static func importDocument(from url: URL) throws -> ImportedDocument {
        let fileManager = FileManager.default
        let packageRoot: URL
        let shouldRemoveTemporaryRoot: Bool

        if url.hasDirectoryPath {
            packageRoot = url.standardizedFileURL
            shouldRemoveTemporaryRoot = false
        } else {
            packageRoot = try unarchiveSketchDocument(at: url)
            shouldRemoveTemporaryRoot = true
        }
        defer {
            if shouldRemoveTemporaryRoot {
                try? fileManager.removeItem(at: packageRoot)
            }
        }

        guard let sketchRoot = locateSketchPackageRoot(in: packageRoot) else {
            throw ImportExportError.unableToReadArchive(url)
        }

        let metaURL = sketchRoot.appendingPathComponent("meta.json")
        let documentURL = sketchRoot.appendingPathComponent("document.json")
        let pagesDirectory = sketchRoot.appendingPathComponent("pages", isDirectory: true)
        guard fileManager.fileExists(atPath: metaURL.path) else {
            throw ImportExportError.missingSketchMetadata(url)
        }
        guard fileManager.fileExists(atPath: pagesDirectory.path) else {
            throw ImportExportError.missingSketchPages(url)
        }
        guard fileManager.fileExists(atPath: documentURL.path) else {
            throw ImportExportError.invalidSketchJSON(url)
        }

        let embeddedFonts = embeddedFontResources(in: sketchRoot)

        let meta = try readJSONObject(from: metaURL)
        let documentObject = try readJSONObject(from: documentURL)
        var symbolMasters: [String: [String: Any]] = [:]
        var foreignSymbolLibraries: [String: String] = [:]
        let sharedStyles = sharedStyles(from: documentObject)
        let colorVariables = sharedColorVariables(from: documentObject)
        let colorVariableIDs = Set(colorVariables.map { $0.id.rawValue })
        collectSymbolMasters(from: documentObject, into: &symbolMasters)
        // Library symbols are serialized under foreignSymbols, not in the
        // document's ordinary symbolMasters array. Register their embedded
        // masters before importing any page so nested instances have the same
        // source hierarchy as Sketch.
        collectForeignSymbolMasters(from: documentObject, into: &symbolMasters, libraries: &foreignSymbolLibraries)
        let pageDescriptors = pageDescriptors(from: meta)
        let pageFiles = try pageFiles(in: pagesDirectory, documentObject: documentObject)
        let pageObjects = try pageFiles.map { pageURL -> (URL, [String: Any]) in
            (pageURL, try readJSONObject(from: pageURL))
        }
        // Symbol masters are commonly stored alongside the page that uses
        // them, not only in document.json. Build one registry before any
        // page is imported so nested instances can expand completely.
        for (_, pageObject) in pageObjects {
            // A page's symbol masters are layer nodes. Walking every nested
            // style dictionary here makes large pages pay an extra full JSON
            // traversal through colors, gradient stops and text attributes.
            // Restrict this compatibility scan to the serialized layer tree;
            // document-level symbol containers were already collected above.
            collectSymbolMastersFromLayers(pageObject, into: &symbolMasters)
            collectForeignSymbolMasters(from: pageObject, into: &symbolMasters, libraries: &foreignSymbolLibraries)
        }
        let importedPages = try pageObjects.map { pageURL, pageObject -> DesignPage in
            try importPage(
                pageObject,
                pageURL: pageURL,
                pageDescriptors: pageDescriptors,
                packageRoot: sketchRoot,
                symbolMasters: symbolMasters,
                foreignSymbolLibraries: foreignSymbolLibraries,
                sharedStyles: sharedStyles,
                colorVariableIDs: colorVariableIDs
            )
        }
        // Keep Sketch ShapeGroups as containers. Their compound geometry is
        // resolved from the current child order by the render scene instead
        // of being flattened into a stale parent Path snapshot.
        var pages = importedPages
        for pageIndex in pages.indices {
            for rootIndex in pages[pageIndex].rootLayers.indices {
                pages[pageIndex].rootLayers[rootIndex].setParentIDRecursively(nil)
            }
        }

        let documentName = documentName(from: meta, fallback: sketchRoot.deletingPathExtension().lastPathComponent)
        let document = DesignDocument(
            metadata: .init(name: documentName),
            pages: pages.isEmpty ? [DesignPage(name: "Page 1")] : pages,
            documentSettings: .init(colorVariables: colorVariables),
            embeddedFonts: embeddedFonts
        )
        return ImportedDocument(
            format: .sketch,
            sourceURL: url.standardizedFileURL,
            document: document,
            missingFontNames: missingFontNames(in: document, embeddedFonts: embeddedFonts),
            unresolvedSymbolIDs: unresolvedSymbolIDs(in: document)
        )
    }

    private static func unresolvedSymbolIDs(in document: DesignDocument) -> [String] {
        var unresolved = Set<String>()

        func visit(_ nodes: [DesignNode]) {
            for node in nodes {
                if case .symbolInstance(let symbol) = node.nodePayload,
                   !symbol.masterAvailable {
                    unresolved.insert(symbol.symbolID)
                }
                visit(node.children)
            }
        }

        for page in document.pages {
            visit(page.rootLayers)
        }
        return unresolved.sorted()
    }

    private static func missingFontNames(
        in document: DesignDocument,
        embeddedFonts: [EmbeddedFontResource]
    ) -> [String] {
        let embeddedNames = Set(embeddedFonts.flatMap(\.postscriptNames))
        let availableNames = Set((CTFontManagerCopyAvailablePostScriptNames() as? [String]) ?? [])
        var declaredNames = Set<String>()

        func visit(_ nodes: [DesignNode]) {
            for node in nodes {
                if case .text(let text) = node.nodePayload {
                    declaredNames.insert(text.fontName)
                }
                visit(node.children)
            }
        }
        for page in document.pages {
            visit(page.rootLayers)
        }

        return declaredNames.filter {
            !embeddedNames.contains($0) && !availableNames.contains($0)
        }.sorted()
    }

    private static func embeddedFontResources(in packageRoot: URL) -> [EmbeddedFontResource] {
        let fontsDirectory = packageRoot.appendingPathComponent("fonts", isDirectory: true)
        guard let fontURLs = try? FileManager.default.contentsOfDirectory(
            at: fontsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return fontURLs.compactMap { fontURL in
            guard (try? fontURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                return nil
            }
            guard let data = try? Data(contentsOf: fontURL),
                  let descriptors = CTFontManagerCreateFontDescriptorsFromURL(fontURL as CFURL) as? [CTFontDescriptor] else {
                return nil
            }
            let names = descriptors.compactMap { descriptor in
                CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String
            }
            guard !names.isEmpty else { return nil }
            return EmbeddedFontResource(postscriptNames: names, data: data)
        }
    }

    private static func importPage(
        _ pageObject: [String: Any],
        pageURL: URL,
        pageDescriptors: [String: [String: Any]],
        packageRoot: URL,
        symbolMasters: [String: [String: Any]],
        foreignSymbolLibraries: [String: String],
        sharedStyles: [String: [String: Any]],
        colorVariableIDs: Set<String>
    ) throws -> DesignPage {
        let className = stringValue(pageObject, "_class") ?? ""
        guard className == "page" || pageObject["layers"] != nil else {
            throw ImportExportError.invalidSketchJSON(pageURL)
        }

        let pageID = nodeID(from: stringValue(pageObject, "do_objectID") ?? stringValue(pageObject, "objectID"))
        let pageDescriptor = pageDescriptors[pageID.rawValue.uuidString.uppercased()]
            ?? pageDescriptors[pageID.rawValue.uuidString]
        let artboardIDs = artboardIDs(from: pageDescriptor)
        let pageName = stringValue(pageObject, "name")
            ?? pageDescriptor.flatMap { stringValue($0, "name") }
            ?? pageURL.deletingPathExtension().lastPathComponent

        let layers = try importLayerArray(
            arrayValue(pageObject, "layers") ?? [],
            packageRoot: packageRoot,
            artboardIDs: artboardIDs,
            symbolMasters: symbolMasters,
            foreignSymbolLibraries: foreignSymbolLibraries,
            sharedStyles: sharedStyles,
            colorVariableIDs: colorVariableIDs,
            originOffset: .init()
        )

        return DesignPage(id: pageID, name: pageName, rootLayers: layers)
    }

    private static func importLayer(
        _ rawLayer: [String: Any],
        packageRoot: URL,
        artboardIDs: Set<NodeID>,
        symbolMasters: [String: [String: Any]],
        foreignSymbolLibraries: [String: String],
        sharedStyles: [String: [String: Any]],
        colorVariableIDs: Set<String>,
        originOffset: Point2D = .init()
    ) throws -> DesignNode {
        let layer = applyingSharedStyle(to: rawLayer, sharedStyles: sharedStyles)
        let className = normalizedClassName(layer)
        let frame = rectValue(layer, "frame") ?? SketchRect(x: 0, y: 0, width: 0, height: 0)
        let absoluteFrame = offset(frame, by: originOffset)
        let layerID = nodeID(from: stringValue(layer, "do_objectID") ?? stringValue(layer, "objectID"))
        let name = stringValue(layer, "name") ?? defaultLayerName(for: className)
        let visibility = boolValue(layer, "isVisible") ?? true
        let locked = boolValue(layer, "isLocked") ?? false
        let style = dictValue(layer, "style")
        // Sketch stores layer opacity in graphicsContextSettings, not in the
        // fill's alpha.  Keep the two paint levels separate: fill opacity is
        // consumed by the fill shader, while this value is the layer-wide
        // source-over alpha (and is inherited by descendants).  A few
        // Sketch revisions also emitted the same settings beside `style`, so
        // accept that documented-compatible location without changing the
        // precedence of an explicit layer opacity.
        let styleContext = dictValue(style, "contextSettings")
        let layerContext = dictValue(layer, "contextSettings")
        let explicitOpacity = doubleValue(layer, "opacity") ?? doubleValue(style, "opacity")
        let contextOpacity = styleContext.flatMap(opacityValue)
            ?? layerContext.flatMap(opacityValue)
            ?? 1
        let opacity = min(max((explicitOpacity ?? 1) * contextOpacity, 0), 1)
        let blendMode = stringValue(layer, "blendMode")
            ?? sketchBlendModeValue(intValue(layer, "blendMode"))
            ?? sketchBlendMode(from: dictValue(style, "contextSettings"))
        let transform = transformValue(from: layer)
        // Sketch uses `hasClippingMask` on the clipping-path layer itself.
        // It is the source geometry for the following clipped sibling(s), and
        // must enter the same Metal stencil path as an explicit `isMask`.
        // Keeping this semantic in the importer (rather than inferring it
        // from names or screenshots) preserves the source layer hierarchy and
        // lets the renderer apply the clip without changing any geometry.
        let isMask = boolValue(layer, "isMask")
            ?? boolValue(layer, "hasClippingMask")
            ?? false
        let exportSettings = importExportSettings(layer)
        let fills = importFillStyles(layer, packageRoot: packageRoot, defaultFillColor: classDefaultFillColor(className), colorVariableIDs: colorVariableIDs)
        let strokes = importStrokeStyles(layer, colorVariableIDs: colorVariableIDs)
        let effects = importEffects(layer, colorVariableIDs: colorVariableIDs)
        var children = try importChildren(
            layer,
            packageRoot: packageRoot,
            artboardIDs: artboardIDs,
            symbolMasters: symbolMasters,
            foreignSymbolLibraries: foreignSymbolLibraries,
            sharedStyles: sharedStyles,
            colorVariableIDs: colorVariableIDs,
            originOffset: .init(x: absoluteFrame.x, y: absoluteFrame.y)
        )
        // Some Sketch vector groups keep the effective icon color on an
        // ordinary parent `group` while the actual contours are several
        // ordinary-group levels below it. The parent has no drawable geometry
        // of its own, so route its serialized fill to the descendant
        // ShapeGroups that provide the actual contours. This must be recursive:
        // checking only direct children loses logos such as
        // `humanesociety-logo-blue`, whose three contour groups are wrapped by
        // two layout groups. Keep the parent's serialized fills intact; the
        // propagated copy is an effective render paint, not source deletion.
        if className == "group",
           fills.contains(where: { $0.enabled }),
           !children.isEmpty,
           containsOnlyVectorContent(children) {
            children = applyingInheritedGroupFills(fills, to: children)
        }
        // Keep every descendant style exactly as serialized. A ShapeGroup
        // decides paint ownership at Metal draw time after its compound mesh
        // has been validated; clearing child fills/strokes here loses source
        // data and makes an open ShapePath impossible to inspect or restore.
        // Sketch's meta.json can list symbol masters in the same artboards
        // index used by the layer navigator. The serialized layer class is
        // authoritative here: a symbol master must remain a group-like layer
        // rather than becoming an artboard container.
        let resolvedClassName: String = className == "symbolmaster"
            ? "symbolmaster"
            : (artboardIDs.contains(layerID) ? "artboard" : className)

        let payload: NodePayload
        switch resolvedClassName {
        case "page":
            throw ImportExportError.invalidSketchJSON(
                packageRoot.appendingPathComponent("layer-\(name)")
            )
        case "symbolinstance":
            guard let symbolID = stringValue(layer, "symbolID") else {
                return DesignNode(
                    id: layerID,
                    name: name,
                    booleanOperation: intValue(layer, "booleanOperation"),
                    children: children,
                    transform: transform,
                    bounds: absoluteFrame.rect,
                    visibility: visibility,
                    locked: locked,
                    opacity: opacity,
                    blendMode: blendMode,
                    fills: fills,
                    strokes: strokes,
                    effects: effects,
                    nodePayload: .group(.init()),
                    sketchLayout: sketchLayout(from: layer),
                    ignoresStackLayout: boolValue(layer, "ignoresStackLayout") ?? false,
                    preservesSpaceWhenHidden: boolValue(layer, "preservesSpaceInStackLayoutWhenHidden") ?? false,
                    isMask: isMask,
                    exportSettings: exportSettings
                )
            }
            guard let master = symbolMasters[symbolID] else {
                return DesignNode(
                    id: layerID,
                    name: name,
                    booleanOperation: intValue(layer, "booleanOperation"),
                    children: children,
                    transform: transform,
                    bounds: absoluteFrame.rect,
                    visibility: visibility,
                    locked: locked,
                    opacity: opacity,
                    blendMode: blendMode,
                    fills: fills,
                    strokes: strokes,
                    effects: effects,
                    nodePayload: .symbolInstance(.init(
                        symbolID: symbolID,
                        masterAvailable: false,
                        sourceLibraryName: foreignSymbolLibraries[symbolID],
                        masterName: nil,
                        overrides: importSymbolOverrides(from: layer)
                    )),
                    sketchLayout: sketchLayout(from: layer),
                    ignoresStackLayout: boolValue(layer, "ignoresStackLayout") ?? false,
                    preservesSpaceWhenHidden: boolValue(layer, "preservesSpaceInStackLayoutWhenHidden") ?? false,
                    isMask: isMask,
                    exportSettings: exportSettings
                )
            }
            // Symbol master child frames are local to the master. The master's
            // own frame is a document-space placement and must not be applied
            // again when expanding an instance, especially for nested symbols.
            let instanceOrigin = Point2D(x: absoluteFrame.x, y: absoluteFrame.y)
            let resolvedMaster = applyingSymbolOverrides(to: master, from: layer)
            let masterName = stringValue(resolvedMaster, "name")
            let sourceLibraryName = foreignSymbolLibraries[symbolID]
            // Image-based Symbol Sources commonly keep a white editor
            // background in the master style while the actual bitmap carries
            // its own alpha-rounded shape. Propagating that style to the
            // instance paints a square behind the bitmap. Keep master
            // appearance for real containers (Dock, frames, etc.), but let
            // bitmap-only symbols be composited from their image content.
            let imageOnlyMaster = isBitmapOnlySymbolMaster(resolvedMaster)
            let symbolFills = imageOnlyMaster ? [] : importSymbolInstanceFillStyles(resolvedMaster, packageRoot: packageRoot, colorVariableIDs: colorVariableIDs)
            let symbolStrokes = imageOnlyMaster ? [] : importStrokeStyles(resolvedMaster, colorVariableIDs: colorVariableIDs)
            let symbolEffects = importEffects(resolvedMaster, colorVariableIDs: colorVariableIDs)
            let masterFrame = rectValue(resolvedMaster, "frame")
            let scaleX = masterFrame.map { $0.width > 0 ? absoluteFrame.width / $0.width : 1 } ?? 1
            let scaleY = masterFrame.map { $0.height > 0 ? absoluteFrame.height / $0.height : 1 } ?? 1
            let symbolCornerRadius = cornerRadius(from: resolvedMaster) * min(abs(scaleX), abs(scaleY))
            let masterChildren = try importChildren(
                resolvedMaster,
                packageRoot: packageRoot,
                artboardIDs: artboardIDs,
                symbolMasters: symbolMasters,
                foreignSymbolLibraries: foreignSymbolLibraries,
                sharedStyles: sharedStyles,
                colorVariableIDs: colorVariableIDs,
                originOffset: instanceOrigin
            )
            // The source provides both frames. Use their serialized width and
            // height ratios to map master-local child geometry into the
            // instance frame; do not classify the child by its visual type.
            let scaledMasterChildren = scaleX == 1 && scaleY == 1
                ? masterChildren
                : scaledSymbolNodes(
                    masterChildren,
                    around: instanceOrigin,
                    sourceContainer: Rect2D(
                        origin: instanceOrigin,
                        size: Size2D(width: masterFrame?.width ?? absoluteFrame.width,
                                     height: masterFrame?.height ?? absoluteFrame.height)
                    ),
                    destinationContainer: absoluteFrame.rect,
                    scaleX: scaleX,
                    scaleY: scaleY
                )
            // A symbol master is a reusable definition. Expanded instances
            // need distinct runtime IDs so selection and indexing can address
            // each instance independently. This is identity allocation only:
            // no source layer is deduplicated, including same-named siblings.
            // The icon library stores the tint on the symbol-master style.
            // A few of its glyphs also contain dark fallback fills on nested
            // paths (the same master is reused by the dark theme).  Those
            // paths are implementation details of the library symbol, not a
            // per-instance color override.  Keep the serialized master tint
            // as the effective paint for DarkTheme glyph instances so the
            // expanded geometry preserves the symbol's intended appearance.
            let themedMasterChildren = applyingIconMasterTint(
                to: scaledMasterChildren,
                masterName: masterName,
                master: resolvedMaster,
                packageRoot: packageRoot,
                colorVariableIDs: colorVariableIDs
            )
            let instanceChildren = freshNodeIDs(in: themedMasterChildren)
            return DesignNode(
                id: layerID,
                name: name,
                booleanOperation: intValue(layer, "booleanOperation"),
                children: instanceChildren,
                transform: transform,
                bounds: absoluteFrame.rect,
                visibility: visibility,
                locked: locked,
                opacity: opacity,
                blendMode: blendMode,
                fills: symbolFills,
                strokes: symbolStrokes,
                effects: symbolEffects,
                nodePayload: .symbolInstance(.init(
                    symbolID: symbolID,
                    masterAvailable: sourceLibraryName == nil,
                    sourceLibraryName: sourceLibraryName,
                    masterName: masterName,
                    cornerRadius: symbolCornerRadius,
                    cornerStyle: cornerStyle(from: resolvedMaster),
                    cornerSmoothing: cornerSmoothing(from: resolvedMaster),
                    overrides: importSymbolOverrides(from: layer)
                )),
                stackLayout: sketchStackLayout(from: layer),
                pinning: sketchPinning(from: layer),
                lockedProportions: false,
                layoutWidthSizing: sketchSizing(from: layer, key: "horizontalSizing"),
                layoutHeightSizing: sketchSizing(from: layer, key: "verticalSizing"),
                layoutWidthRelative: nil,
                layoutHeightRelative: nil,
                sketchLayout: sketchLayout(from: layer),
                ignoresStackLayout: boolValue(layer, "ignoresStackLayout") ?? false,
                preservesSpaceWhenHidden: boolValue(layer, "preservesSpaceInStackLayoutWhenHidden") ?? false,
                isMask: isMask,
                exportSettings: exportSettings
            )
        case "artboard", "frame":
                let isRootArtboard = artboardIDs.contains(layerID)
                let explicitBackgroundColor = artboardBackgroundColor(layer)
                payload = .artboard(.init(
                    // A meta-listed artboard can still be serialized as a
                    // group. Its style fill belongs to the group composition
                    // and must not become an opaque Artboard rectangle.
                    backgroundColor: explicitBackgroundColor
                        ?? (isRootArtboard ? "#FFFFFF" : "#FFFFFF"),
                    // Sketch serializes these flags explicitly. A missing flag
                    // must not turn a symbol master into an opaque clipping
                    // surface, otherwise its expanded children are composited
                    // with the wrong container semantics. An artboard is the
                    // serialized canvas boundary; `hasClippingMask` belongs
                    // to layer-mask behavior and is not the artboard boundary
                    // switch. Symbol-source artboards are not page canvases.
                    // Some Sketch exports keep the white artboard surface in
                    // backgroundColor and mark it for export while leaving
                    // hasBackgroundColor false. In that combination the
                    // canvas still needs an artboard surface to occlude the
                    // editor grid; otherwise the imported screens appear
                    // transparent even though the serialized background is
                    // present.
                    backgroundEnabled: (boolValue(layer, "hasBackgroundColor") == true)
                        || (explicitBackgroundColor != nil
                            && boolValue(layer, "includeBackgroundColorInExport") == true)
                        || (boolValue(layer, "hasBackgroundColor") == nil
                            && (explicitBackgroundColor != nil || (isRootArtboard && className != "group"))),
                    clipsContent: isRootArtboard
                ))
        case "symbolmaster":
            payload = .group(.init(
                cornerRadius: cornerRadius(from: layer),
                cornerStyle: cornerStyle(from: layer),
                cornerSmoothing: cornerSmoothing(from: layer),
                isSymbolMaster: true,
                symbolMasterID: stringValue(layer, "symbolID")
            ))
        case "section":
            payload = .section(.init())
        case "slice":
            payload = .slice(.init())
        case "group":
            payload = .group(.init(
                cornerRadius: cornerRadius(from: layer),
                cornerStyle: cornerStyle(from: layer),
                cornerSmoothing: cornerSmoothing(from: layer),
                sketchWindingRule: intValue(layer, "windingRule") ?? intValue(style, "windingRule"),
                // Ordinary groups can be Boolean operands when nested inside
                // a Sketch ShapeGroup. Keep the serialized operation on the
                // group payload so the compound resolver can apply it.
                sketchBooleanOperation: intValue(layer, "booleanOperation")
            ))
        case "text":
            let bounds = absoluteFrame.rect
            let serializedTextFills = importFillStyles(
                layer,
                packageRoot: packageRoot,
                colorVariableIDs: colorVariableIDs
            )
            // Sketch has two color representations for text. `style.fills`
            // is the layer paint exposed by the inspector and must win when
            // it contains an enabled paint. `encodedAttributes` can also
            // carry a character color, but it is only the fallback when the
            // layer has no serialized text paint. Treating any encoded color
            // as authoritative hides the real fill on buttons and links.
            let hasSerializedTextFill = serializedTextFills.contains(where: { $0.enabled })
            let text = importTextData(
                layer,
                includeColorRuns: !hasSerializedTextFill
            )
            let textColor = textColorValue(from: layer)
            let textFills = serializedTextFills.contains(where: { $0.enabled })
                ? serializedTextFills
                : textColor.map {
                    [FillStyle(
                        enabled: true,
                        kind: .solid,
                        color: $0,
                        colorVariableID: colorVariableID(
                            from: textColorDictionary(from: layer),
                            allowed: colorVariableIDs
                        ),
                        opacity: textColorOpacity(from: layer)
                    )]
                } ?? serializedTextFills
            return DesignNode(
                id: layerID,
                name: name,
                booleanOperation: intValue(layer, "booleanOperation"),
                children: children,
                transform: transform,
                bounds: bounds,
                visibility: visibility,
                locked: locked,
                opacity: opacity,
                blendMode: blendMode,
                fills: textFills,
                strokes: [],
                effects: effects,
                nodePayload: .text(text),
                stackLayout: sketchStackLayout(from: layer),
                pinning: sketchPinning(from: layer),
                lockedProportions: false,
                layoutWidthSizing: sketchSizing(from: layer, key: "horizontalSizing"),
                layoutHeightSizing: sketchSizing(from: layer, key: "verticalSizing"),
                layoutWidthRelative: nil,
                layoutHeightRelative: nil,
                sketchLayout: sketchLayout(from: layer),
                ignoresStackLayout: boolValue(layer, "ignoresStackLayout") ?? false,
                preservesSpaceWhenHidden: boolValue(layer, "preservesSpaceInStackLayoutWhenHidden") ?? false,
                isMask: isMask,
                exportSettings: exportSettings
            )
        case "bitmap", "image":
            let imageData = importImageData(layer, packageRoot: packageRoot)
            return DesignNode(
                id: layerID,
                name: name,
                booleanOperation: intValue(layer, "booleanOperation"),
                children: children,
                transform: transform,
                bounds: absoluteFrame.rect,
                visibility: visibility,
                locked: locked,
                opacity: opacity,
                blendMode: blendMode,
                // Bitmap layers may also carry serialized image-fill records.
                // Preserve them for the inspector/resource picker. The Metal
                // image-node path renders nodePayload.image and does not draw
                // fills, so this does not double-render the bitmap.
                fills: fills,
                strokes: [],
                effects: effects,
                nodePayload: .image(imageData),
                stackLayout: sketchStackLayout(from: layer),
                pinning: sketchPinning(from: layer),
                lockedProportions: false,
                layoutWidthSizing: sketchSizing(from: layer, key: "horizontalSizing"),
                layoutHeightSizing: sketchSizing(from: layer, key: "verticalSizing"),
                layoutWidthRelative: nil,
                layoutHeightRelative: nil,
                sketchLayout: sketchLayout(from: layer),
                ignoresStackLayout: boolValue(layer, "ignoresStackLayout") ?? false,
                preservesSpaceWhenHidden: boolValue(layer, "preservesSpaceInStackLayoutWhenHidden") ?? false,
                isMask: isMask,
                exportSettings: exportSettings
            )
        default:
            // A Sketch shapeGroup with children is a compound container. Its
            // parent style/points are aggregate editor data; only the child
            // layers define the rendered geometry. Do not let a parent
            // payload become a fallback rectangle over those children.
            let isShapeGroupWithChildren = className == "shapegroup" && !children.isEmpty
            if !isShapeGroupWithChildren,
               let rawPayload = shapePayload(for: layer, className: className, frame: absoluteFrame, strokes: strokes) {
                let payload: NodePayload
                if case .path(var path) = rawPayload {
                    path.booleanOperation = intValue(layer, "booleanOperation")
                    // ShapePath styles carry the winding rule for complex
                    // closed contours. Preserve it before a parent Shape
                    // aggregates its sibling paths.
                    path.windingRule = intValue(layer, "windingRule")
                        ?? intValue(style, "windingRule")
                    // Unlike point.cornerRadius, this field belongs to the
                    // shapePath layer itself in Sketch's file format.
                    path.pointRadiusBehaviour = intValue(layer, "pointRadiusBehaviour")
                    path.isEdited = boolValue(layer, "edited")
                    payload = .path(path)
                } else {
                    payload = rawPayload
                }
                return DesignNode(
                    id: layerID,
                    name: name,
                    booleanOperation: intValue(layer, "booleanOperation"),
                    children: children,
                    transform: transform,
                    bounds: absoluteFrame.rect,
                    visibility: visibility,
                    locked: locked,
                    opacity: opacity,
                    blendMode: blendMode,
                    fills: fills,
                    strokes: strokes,
                    effects: effects,
                    nodePayload: payload,
                    stackLayout: sketchStackLayout(from: layer),
                    pinning: sketchPinning(from: layer),
                    lockedProportions: false,
                    layoutWidthSizing: sketchSizing(from: layer, key: "horizontalSizing"),
                    layoutHeightSizing: sketchSizing(from: layer, key: "verticalSizing"),
                    layoutWidthRelative: nil,
                    layoutHeightRelative: nil,
                    sketchLayout: sketchLayout(from: layer),
                    ignoresStackLayout: boolValue(layer, "ignoresStackLayout") ?? false,
                    preservesSpaceWhenHidden: boolValue(layer, "preservesSpaceInStackLayoutWhenHidden") ?? false,
                    isMask: isMask,
                    exportSettings: exportSettings
                )
            }

            if !children.isEmpty {
                return DesignNode(
                    id: layerID,
                    name: name,
                    booleanOperation: intValue(layer, "booleanOperation"),
                    children: children,
                    transform: transform,
                    bounds: absoluteFrame.rect,
                    visibility: visibility,
                    locked: locked,
                    opacity: opacity,
                    blendMode: blendMode,
                    fills: fills,
                    strokes: strokes,
                    effects: effects,
                    nodePayload: .group(.init(
                        cornerRadius: cornerRadius(from: layer),
                        cornerStyle: cornerStyle(from: layer),
                        cornerSmoothing: cornerSmoothing(from: layer),
                        isSketchShapeGroup: className == "shapegroup",
                        sketchWindingRule: intValue(layer, "windingRule") ?? intValue(style, "windingRule"),
                        // `booleanOperation` is serialized on ordinary groups
                        // too when a group is used as an operand inside a
                        // ShapeGroup (for example Hanami's Group 94 Copy).
                        // Preserve it rather than treating that operand as a
                        // purely visual container.
                        sketchBooleanOperation: intValue(layer, "booleanOperation")
                    )),
                    stackLayout: sketchStackLayout(from: layer),
                    pinning: sketchPinning(from: layer),
                    lockedProportions: false,
                    layoutWidthSizing: sketchSizing(from: layer, key: "horizontalSizing"),
                    layoutHeightSizing: sketchSizing(from: layer, key: "verticalSizing"),
                    layoutWidthRelative: nil,
                    layoutHeightRelative: nil,
                    sketchLayout: sketchLayout(from: layer),
                    ignoresStackLayout: boolValue(layer, "ignoresStackLayout") ?? false,
                    preservesSpaceWhenHidden: boolValue(layer, "preservesSpaceInStackLayoutWhenHidden") ?? false,
                    isMask: isMask,
                    exportSettings: exportSettings
                )
            }
            // Preserve valid Sketch layers even when their visual primitive is
            // not supported yet. Dropping them here makes the imported layer
            // tree diverge from Sketch and also loses their future-editable
            // children. Keep the source identity and hierarchy as a group
            // until a semantic renderer is added.
            return DesignNode(
                id: layerID,
                name: name,
                booleanOperation: intValue(layer, "booleanOperation"),
                children: children,
                transform: transform,
                bounds: absoluteFrame.rect,
                visibility: visibility,
                locked: locked,
                opacity: opacity,
                blendMode: blendMode,
                fills: fills,
                strokes: strokes,
                effects: effects,
                nodePayload: .group(.init()),
                stackLayout: sketchStackLayout(from: layer),
                sketchLayout: sketchLayout(from: layer),
                ignoresStackLayout: boolValue(layer, "ignoresStackLayout") ?? false,
                preservesSpaceWhenHidden: boolValue(layer, "preservesSpaceInStackLayoutWhenHidden") ?? false,
                isMask: isMask,
                exportSettings: exportSettings
            )
        }

        return DesignNode(
            id: layerID,
            name: name,
            booleanOperation: intValue(layer, "booleanOperation"),
            children: children,
            transform: transform,
            bounds: absoluteFrame.rect,
            visibility: visibility,
            locked: locked,
            opacity: opacity,
            blendMode: blendMode,
            fills: fills,
            strokes: strokes,
            effects: effects,
            nodePayload: payload,
            stackLayout: sketchStackLayout(from: layer),
            pinning: sketchPinning(from: layer),
            lockedProportions: false,
            layoutWidthSizing: sketchSizing(from: layer, key: "horizontalSizing"),
            layoutHeightSizing: sketchSizing(from: layer, key: "verticalSizing"),
            layoutWidthRelative: nil,
            layoutHeightRelative: nil,
            sketchLayout: sketchLayout(from: layer),
            ignoresStackLayout: boolValue(layer, "ignoresStackLayout") ?? false,
            preservesSpaceWhenHidden: boolValue(layer, "preservesSpaceInStackLayoutWhenHidden") ?? false,
            isMask: isMask,
            exportSettings: exportSettings
        )
    }

    /// Returns true when a container is made only of vector geometry. A
    /// parent fill should not be treated as an inherited icon tint if the
    /// same group also contains text, images, or another independently
    /// painted non-vector layer.
    private static func containsOnlyVectorContent(_ nodes: [DesignNode]) -> Bool {
        guard !nodes.isEmpty else { return false }
        return nodes.allSatisfy { node in
            switch node.nodePayload {
            case .group(let group):
                if group.isSketchShapeGroup { return true }
                return containsOnlyVectorContent(node.children)
            case .path, .rectangle, .ellipse:
                return true
            case .text, .image, .symbolInstance, .artboard, .section, .slice:
                return false
            }
        }
    }

    /// Copies a serialized ordinary-group fill onto the descendant
    /// ShapeGroups and leaf geometry that own the actual paint. ShapeGroups
    /// stop the walk because their renderer intentionally owns the resolved
    /// paint and does not draw their child operands a second time.
    private static func applyingInheritedGroupFills(
        _ fills: [FillStyle],
        to nodes: [DesignNode]
    ) -> [DesignNode] {
        nodes.map { node in
            var copy = node
            switch copy.nodePayload {
            case .group(let group) where group.isSketchShapeGroup:
                copy.fills = fills
                copy.strokes = []
            case .group:
                copy.children = applyingInheritedGroupFills(fills, to: copy.children)
            case .path, .rectangle, .ellipse:
                copy.fills = fills
            default:
                break
            }
            return copy
        }
    }

    private static func freshNodeIDs(in nodes: [DesignNode]) -> [DesignNode] {
        nodes.map { node in
            var copy = node
            copy.id = NodeID()
            copy.parentID = nil
            copy.children = freshNodeIDs(in: node.children)
            return copy
        }
    }

    private static func sketchStackLayout(from layer: [String: Any]) -> StackLayoutData? {
        guard let raw = dictValue(layer, "stackLayout") else { return nil }

        let direction = stringValue(raw, "direction")?.lowercased()
        let axis: StackAxis = direction == "row" || direction == "horizontal" ? .horizontal : .vertical
        let alignment = stackAlignment(stringValue(raw, "alignItems"))
        let distribution = stackDistribution(stringValue(raw, "justifyContent"))
        let padding: EdgeInsets2D
        if let value = doubleValue(raw, "padding") {
            padding = .init(all: max(value, 0))
        } else if let values = dictValue(raw, "padding") {
            padding = .init(
                top: max(doubleValue(values, "top") ?? 0, 0),
                leading: max(doubleValue(values, "left") ?? doubleValue(values, "leading") ?? 0, 0),
                bottom: max(doubleValue(values, "bottom") ?? 0, 0),
                trailing: max(doubleValue(values, "right") ?? doubleValue(values, "trailing") ?? 0, 0)
            )
        } else {
            padding = .init()
        }

        return StackLayoutData(
            axis: axis,
            spacing: doubleValue(raw, "gap") ?? doubleValue(raw, "spacing") ?? 8,
            padding: padding,
            alignment: alignment,
            crossAlignment: alignment,
            distribution: distribution,
            wrap: boolValue(raw, "wrap") ?? false,
            includeBorders: boolValue(raw, "includeBordersInLayout") ?? false,
            layering: stackLayering(stringValue(raw, "layering")),
            widthSizing: sketchSizing(from: layer, key: "horizontalSizing"),
            heightSizing: sketchSizing(from: layer, key: "verticalSizing")
        )
    }

    private static func stackAlignment(_ value: String?) -> StackAlignment {
        switch value?.lowercased().replacingOccurrences(of: "-", with: "") {
        case "center", "centre": return .center
        case "end", "right", "bottom": return .end
        case "stretch", "fill": return .stretch
        default: return .start
        }
    }

    private static func stackDistribution(_ value: String?) -> StackDistribution {
        switch value?.lowercased().replacingOccurrences(of: "-", with: "") {
        case "center", "centre": return .center
        case "end", "right", "bottom": return .end
        case "spacebetween": return .spaceBetween
        case "spacearound", "spacedaround": return .spaceAround
        case "spaceevenly": return .spaceEvenly
        default: return .start
        }
    }

    private static func stackLayering(_ value: String?) -> StackLayering {
        switch value?.lowercased().replacingOccurrences(of: "-", with: "") {
        case "lastontop", "last": return .lastOnTop
        default: return .firstOnTop
        }
    }

    private static func sketchLayout(from layer: [String: Any]) -> SketchLayoutSemantics? {
        let layout = SketchLayoutSemantics(
            horizontalSizing: intValue(layer, "horizontalSizing"),
            verticalSizing: intValue(layer, "verticalSizing"),
            horizontalPins: intValue(layer, "horizontalPins"),
            verticalPins: intValue(layer, "verticalPins"),
            resizingConstraint: intValue(layer, "resizingConstraint")
        )
        return layout.horizontalSizing != nil || layout.verticalSizing != nil
            || layout.horizontalPins != nil || layout.verticalPins != nil
            || layout.resizingConstraint != nil ? layout : nil
    }

    private static func sketchSizing(from layer: [String: Any], key: String) -> StackSizing {
        // The bundled Sketch document uses the serialized FlexSizing values:
        // 0 Fixed, 1 Fit, 2 Fill, and 3 Relative. Keep the editor's existing
        // fixed default when older files omit the field. In older Sketch
        // archives, a fully constrained layer (resizingConstraint=63) is the
        // equivalent of a relative layer even though the newer sizing fields
        // are absent. Preserve that source meaning for the inspector and for
        // any subsequent layout operation.
        switch intValue(layer, key) {
        case 1:
            return .fit
        case 2:
            return .fill
        case 3:
            return .relative
        default:
            return intValue(layer, "resizingConstraint") == 63 ? .relative : .fixed
        }
    }

    private static func sketchPinning(from layer: [String: Any]) -> PinningData? {
        let horizontalPins = intValue(layer, "horizontalPins")
        let verticalPins = intValue(layer, "verticalPins")
        let constraint = intValue(layer, "resizingConstraint")
        guard horizontalPins != nil || verticalPins != nil || constraint != nil else { return nil }

        // Modern Sketch files expose the pin mask directly. Sketch's Pin
        // values are bitmasks: Min = 1 and Max = 4. Min is the left/top edge
        // and Max is the right/bottom edge. Do not use the legacy
        // resizingConstraint values for modern horizontalPins/verticalPins.
        // In legacy files resizingConstraint uses top=1, right=2, bottom=4,
        // left=8.
        let left: Bool
        let right: Bool
        let top: Bool
        let bottom: Bool
        if horizontalPins != nil || verticalPins != nil {
            let horizontalMask = horizontalPins ?? 0
            let verticalMask = verticalPins ?? 0
            left = (horizontalMask & 1) != 0
            right = (horizontalMask & 4) != 0
            top = (verticalMask & 1) != 0
            bottom = (verticalMask & 4) != 0
        } else {
            let mask = constraint ?? 0
            left = (mask & 8) != 0
            right = (mask & 2) != 0
            top = (mask & 1) != 0
            bottom = (mask & 4) != 0
        }
        return PinningData(left: left, right: right, top: top, bottom: bottom)
    }

    private static func scaledSymbolNodes(
        _ nodes: [DesignNode],
        around origin: Point2D,
        sourceContainer: Rect2D,
        destinationContainer: Rect2D,
        scaleX: Double,
        scaleY: Double
    ) -> [DesignNode] {
        nodes.map { node in
            var copy = node
            // Sketch sizing is a source property of each layer, not a rule
            // inferred from the layer type. Fixed and fit layers keep their
            // serialized size when the containing symbol instance changes;
            // only relative layers receive the instance scale.
            let resizingConstraint = node.sketchLayout?.resizingConstraint ?? 0
            let stretchesHorizontally = (resizingConstraint & 1) != 0
                && (resizingConstraint & 2) != 0
            let stretchesVertically = (resizingConstraint & 8) != 0
                && (resizingConstraint & 16) != 0
            let nodeScaleX = node.sketchLayout?.horizontalSizing == 3
                || (node.sketchLayout == nil && node.layoutWidthSizing == .relative)
                || stretchesHorizontally
                ? scaleX : 1
            let nodeScaleY = node.sketchLayout?.verticalSizing == 3
                || (node.sketchLayout == nil && node.layoutHeightSizing == .relative)
                || stretchesVertically
                ? scaleY : 1
            let transform = Transform2D(scale: Size2D(width: nodeScaleX, height: nodeScaleY))
            let scaledTopLeft = Point2D(
                x: sourceContainer.minX + (node.bounds.minX - sourceContainer.minX) * nodeScaleX,
                y: sourceContainer.minY + (node.bounds.minY - sourceContainer.minY) * nodeScaleY
            )
            let topLeft = Point2D(
                x: destinationContainer.minX + (node.bounds.minX - sourceContainer.minX) * nodeScaleX,
                y: destinationContainer.minY + (node.bounds.minY - sourceContainer.minY) * nodeScaleY
            )
            let bottomRight = Point2D(
                x: topLeft.x + node.bounds.size.width * abs(nodeScaleX),
                y: topLeft.y + node.bounds.size.height * abs(nodeScaleY)
            )
            let sourceCenter = node.bounds.center
            let horizontalPins = node.sketchLayout?.horizontalPins ?? 0
            let verticalPins = node.sketchLayout?.verticalPins ?? 0
            let hasBothHorizontalPins = horizontalPins & 1 != 0 && horizontalPins & 4 != 0
            let hasBothVerticalPins = verticalPins & 1 != 0 && verticalPins & 4 != 0
            let centeredHorizontally = (horizontalPins == 0 || hasBothHorizontalPins)
                && node.sketchLayout?.horizontalSizing != 3
                && abs(sourceCenter.x - sourceContainer.center.x) < 0.0001
            let centeredVertically = (verticalPins == 0 || hasBothVerticalPins)
                && node.sketchLayout?.verticalSizing != 3
                && abs(sourceCenter.y - sourceContainer.center.y) < 0.0001
            let pinnedToRight = horizontalPins & 4 != 0 && horizontalPins & 1 == 0
            let pinnedToLeft = horizontalPins & 1 != 0 && horizontalPins & 4 == 0
            let pinnedToBottom = verticalPins & 4 != 0 && verticalPins & 1 == 0
            let pinnedToTop = verticalPins & 1 != 0 && verticalPins & 4 == 0
            let rightMargin = sourceContainer.maxX - node.bounds.maxX
            let bottomMargin = sourceContainer.maxY - node.bounds.maxY
            let mappedOrigin = Point2D(
                x: pinnedToRight
                    ? destinationContainer.maxX - rightMargin - abs(bottomRight.x - topLeft.x)
                    : pinnedToLeft
                    ? destinationContainer.minX + (node.bounds.minX - sourceContainer.minX) * nodeScaleX
                    : centeredHorizontally
                    ? destinationContainer.center.x - abs(bottomRight.x - topLeft.x) * 0.5
                    : topLeft.x,
                y: pinnedToBottom
                    ? destinationContainer.maxY - bottomMargin - abs(bottomRight.y - topLeft.y)
                    : pinnedToTop
                    ? destinationContainer.minY + (node.bounds.minY - sourceContainer.minY) * nodeScaleY
                    : centeredVertically
                    ? destinationContainer.center.y - abs(bottomRight.y - topLeft.y) * 0.5
                    : topLeft.y
            )

            copy.bounds = Rect2D(
                origin: mappedOrigin,
                size: Size2D(width: abs(bottomRight.x - topLeft.x), height: abs(bottomRight.y - topLeft.y))
            )
            // Children live in this node's layout coordinate space. Once a
            // fixed/fit node keeps its source size, its descendants must not
            // receive the ancestor's resize a second time. Relative nodes
            // pass the containing resize through to their own children.
            copy.children = scaledSymbolNodes(
                node.children,
                around: origin,
                sourceContainer: node.bounds,
                destinationContainer: copy.bounds,
                scaleX: nodeScaleX,
                scaleY: nodeScaleY
            )

            // A point-text override is content-sized in Sketch.  The symbol
            // master stores the frame for its default label (for example,
            // "Small"), while an instance may replace it with a wider label
            // such as "This Week".  Expand the imported text bounds before a
            // centered symbol group computes its content width; otherwise the
            // group is centered using the master's stale width and the
            // icon/label pair appears shifted to the right.
            if case .text(let text) = copy.nodePayload,
               !text.isFixedWidth,
               let contentWidth = pointTextWidth(text),
               contentWidth > copy.bounds.size.width + 0.0001 {
                let widthDelta = contentWidth - copy.bounds.size.width
                let originX: Double
                switch text.horizontalAlignment {
                case .center:
                    originX = copy.bounds.origin.x - widthDelta * 0.5
                case .right:
                    originX = copy.bounds.origin.x - widthDelta
                case .left, .justified:
                    originX = copy.bounds.origin.x
                }
                copy.bounds = Rect2D(
                    origin: Point2D(x: originX, y: copy.bounds.origin.y),
                    size: Size2D(width: contentWidth, height: copy.bounds.size.height)
                )
            }

            // Inferred centered groups use their serialized frame as the
            // centering box.  Once a point-text override expands, the actual
            // child content is wider than that frame.  Recenter the group
            // around the instance container using the expanded child bounds,
            // preserving the source icon-to-label spacing.
            if centeredHorizontally,
               let childBounds = unionBounds(of: copy.children),
               childBounds.size.width > copy.bounds.size.width + 0.0001 {
                let expandedWidth = childBounds.size.width
                let newOriginX = destinationContainer.center.x - expandedWidth * 0.5
                let deltaX = newOriginX - childBounds.origin.x
                copy.bounds = Rect2D(
                    origin: Point2D(x: newOriginX, y: copy.bounds.origin.y),
                    size: Size2D(width: expandedWidth, height: copy.bounds.size.height)
                )
                copy.children = copy.children.map {
                    translatedNode($0, by: Point2D(x: deltaX, y: 0))
                }
            }
            // Stroke attributes remain the values serialized on this layer.
            // Geometry size conversion must not manufacture a new stroke
            // width when the source did not provide one.
            copy.strokes = node.strokes
            copy.effects = node.effects.map { effect in
                var scaled = effect
                scaled.offsetX *= nodeScaleX
                scaled.offsetY *= nodeScaleY
                scaled.blur *= min(abs(nodeScaleX), abs(nodeScaleY))
                scaled.spread *= min(abs(nodeScaleX), abs(nodeScaleY))
                return scaled
            }
            switch node.nodePayload {
            case .rectangle(var data):
                // Preserve the source radius while mapping the rectangle
                // bounds; geometry generation performs the documented clamp
                // against the mapped rectangle.
                let factor = max(abs(nodeScaleX), abs(nodeScaleY))
                data.cornerRadius *= factor
                data.cornerRadii.topLeft *= factor
                data.cornerRadii.topRight *= factor
                data.cornerRadii.bottomRight *= factor
                data.cornerRadii.bottomLeft *= factor
                copy.nodePayload = .rectangle(data)
            case .path(let path):
                let translated = path.transformed(by: transform, around: sourceContainer.origin)
                let delta = Point2D(x: mappedOrigin.x - scaledTopLeft.x,
                                    y: mappedOrigin.y - scaledTopLeft.y)
                copy.nodePayload = .path(translatedPath(translated, by: delta))
            case .text(var data):
                // The text layer is mapped with the instance's vertical
                // frame ratio, which is the only size source available here.
                data.fontSize *= abs(nodeScaleY)
                data.lineSpacing *= nodeScaleY
                copy.nodePayload = .text(data)
            default:
                break
            }
            return copy
        }
    }

    private static func translatedPath(_ path: PathData, by delta: Point2D) -> PathData {
        PathData(
            contours: path.contours.map { contour in
                PathContour(points: contour.points.map { point in
                    var translated = point
                    translated.position = translated.position + delta
                    translated.inHandle = translated.inHandle.map { $0 + delta }
                    translated.outHandle = translated.outHandle.map { $0 + delta }
                    return translated
                })
            },
            isClosed: path.isClosed,
            intent: path.intent,
            polygonSides: path.polygonSides,
            windingRule: path.windingRule,
            booleanOperation: path.booleanOperation,
            contourBooleanOperations: path.contourBooleanOperations,
            contourGroupIDs: path.contourGroupIDs,
            contourWindingRules: path.contourWindingRules
        )
    }

    private static func translatedNode(_ node: DesignNode, by delta: Point2D) -> DesignNode {
        var translated = node
        translated.bounds = Rect2D(
            origin: translated.bounds.origin + delta,
            size: translated.bounds.size
        )
        translated.children = translated.children.map { translatedNode($0, by: delta) }
        if case .path(let path) = translated.nodePayload {
            translated.nodePayload = .path(translatedPath(path, by: delta))
        }
        return translated
    }

    private static func unionBounds(of nodes: [DesignNode]) -> Rect2D? {
        guard let first = nodes.first else { return nil }
        var minX = first.bounds.minX
        var minY = first.bounds.minY
        var maxX = first.bounds.maxX
        var maxY = first.bounds.maxY
        for node in nodes.dropFirst() {
            minX = min(minX, node.bounds.minX)
            minY = min(minY, node.bounds.minY)
            maxX = max(maxX, node.bounds.maxX)
            maxY = max(maxY, node.bounds.maxY)
        }
        return Rect2D(
            origin: Point2D(x: minX, y: minY),
            size: Size2D(width: maxX - minX, height: maxY - minY)
        )
    }

    private static func pointTextWidth(_ text: TextData) -> Double? {
        guard !text.content.isEmpty else { return nil }
        let font = CTFontCreateWithName(
            text.fontName as CFString,
            CGFloat(max(text.fontSize, 1)),
            nil
        )
        let attributed = NSAttributedString(
            string: text.content,
            attributes: [.font: font]
        )
        let line = CTLineCreateWithAttributedString(attributed as CFAttributedString)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        return width.isFinite ? ceil(width) : nil
    }

    private static func normalizedTextContent(_ content: String) -> String {
        // Sketch archives paragraph breaks as U+2029 (PARAGRAPH SEPARATOR),
        // including in ordinary text layers. Normalize it at the import
        // boundary so layout measurement and Metal text drawing agree on
        // wrapping and height.
        content
            .replacingOccurrences(of: "\u{2029}", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private static func importChildren(
        _ layer: [String: Any],
        packageRoot: URL,
        artboardIDs: Set<NodeID>,
        symbolMasters: [String: [String: Any]],
        foreignSymbolLibraries: [String: String],
        sharedStyles: [String: [String: Any]],
        colorVariableIDs: Set<String>,
        originOffset: Point2D
    ) throws -> [DesignNode] {
        guard let layers = arrayValue(layer, "layers") else { return [] }
        return try importLayerArray(
            layers,
            packageRoot: packageRoot,
            artboardIDs: artboardIDs,
            symbolMasters: symbolMasters,
            foreignSymbolLibraries: foreignSymbolLibraries,
            sharedStyles: sharedStyles,
            colorVariableIDs: colorVariableIDs,
            originOffset: originOffset
        )
    }

    private static func importLayerArray(
        _ rawLayers: [Any],
        packageRoot: URL,
        artboardIDs: Set<NodeID>,
        symbolMasters: [String: [String: Any]],
        foreignSymbolLibraries: [String: String],
        sharedStyles: [String: [String: Any]],
        colorVariableIDs: Set<String>,
        originOffset: Point2D
    ) throws -> [DesignNode] {
        try rawLayers.enumerated().map { index, rawLayer in
            guard let layer = rawLayer as? [String: Any] else {
                throw ImportExportError.invalidSketchJSON(
                    packageRoot.appendingPathComponent("layers[\(index)]")
                )
            }
            var node = try importLayer(
                layer,
                packageRoot: packageRoot,
                artboardIDs: artboardIDs,
                symbolMasters: symbolMasters,
                foreignSymbolLibraries: foreignSymbolLibraries,
                sharedStyles: sharedStyles,
                colorVariableIDs: colorVariableIDs,
                originOffset: originOffset
            )
            applyImportedStackItemMetadata(to: &node, from: layer)
            return node
        }
    }

    private static func applyImportedStackItemMetadata(to node: inout DesignNode, from layer: [String: Any]) {
        // Sketch exposes these as absolute values on the layer. Keep absent
        // values absent so the Inspector can distinguish an unconstrained
        // axis from an explicit zero/limit.
        node.layoutMinWidth = doubleValue(layer, "minWidth") ?? doubleValue(layer, "layoutMinWidth")
        node.layoutMaxWidth = doubleValue(layer, "maxWidth") ?? doubleValue(layer, "layoutMaxWidth")
        node.layoutMinHeight = doubleValue(layer, "minHeight") ?? doubleValue(layer, "layoutMinHeight")
        node.layoutMaxHeight = doubleValue(layer, "maxHeight") ?? doubleValue(layer, "layoutMaxHeight")

        if let value = stringValue(layer, "alignSelf") ?? stringValue(layer, "stackAlignment") {
            node.stackAlignmentOverride = stackAlignment(value)
        }
    }

    private static func shapePayload(for layer: [String: Any], className: String, frame: SketchRect, strokes: [StrokeStyle]) -> NodePayload? {
        let normalized = className.lowercased()
        let shapeType = stringValue(layer, "shapeType")?.lowercased()
        let points = importPathData(layer, frame: frame)
        let lineLikeShape = isLineLikeShape(
            className: normalized,
            shapeType: shapeType,
            points: points,
            hasArrowheads: strokes.contains { $0.startArrowhead != .none || $0.endArrowhead != .none }
        )
        let effectivePoints = lineLikeShape ? stripCurveHandles(from: points) : points
        let pathCorners = pathCorners(from: layer, points: effectivePoints)
        let cornerRadii = cornerRadii(from: layer, points: effectivePoints)
        let hasArrowheads = strokes.contains { $0.startArrowhead != .none || $0.endArrowhead != .none }

        func polygonSides(from layer: [String: Any]) -> Int {
            if let sides = intValue(layer, "polygonSides") { return max(sides, 3) }
            if !effectivePoints.isEmpty { return max(effectivePoints.count, 3) }
            return 6
        }

        func rectanglePayload(customPath: PathData? = nil) -> NodePayload {
            // Sketch uses fixedRadius=63.5 as the serialized max-corner
            // sentinel. It is meaningful only when the radius reaches the
            // rectangle's limiting half-dimension; preserve that semantic
            // instead of treating the generated point radii as independent
            // corners.
            let fixedRadius = doubleValue(layer, "fixedRadius") ?? 0
            let usesMaxCornerRadius = fixedRadius > 0
                && fixedRadius + 0.0001 >= min(abs(frame.width), abs(frame.height))
            // This is a layer-level Sketch field, not a point name or a
            // renderer default. Preserve it even for native Rectangle
            // layers so the imported model retains the exact source
            // semantics (`Rounded` = 1, `Smooth` = 2).
            let pointRadiusBehaviour = intValue(layer, "pointRadiusBehaviour")
            // When no newer `style.corners` object exists, Sketch's legacy
            // rectangle format uses this enum as the corner algorithm.
            // The enum is documented as Disabled=-1, Legacy=0,
            // Rounded=1, Smooth=2; do not collapse Smooth into Rounded.
            let cornerStyle: RectangleData.CornerStyle = {
                guard dictValue(dictValue(layer, "style"), "corners") == nil else {
                    return Self.cornerStyle(from: layer)
                }
                switch pointRadiusBehaviour {
                case 2: return .smooth
                default: return .rounded
                }
            }()
            if let cornerRadii {
                let isUniform = abs(cornerRadii.topLeft - cornerRadii.topRight) < 0.0001
                    && abs(cornerRadii.topLeft - cornerRadii.bottomRight) < 0.0001
                    && abs(cornerRadii.topLeft - cornerRadii.bottomLeft) < 0.0001
                if isUniform {
                    return .rectangle(.init(
                        cornerStyle: cornerStyle,
                        cornerRadius: cornerRadii.topLeft,
                        cornerSmoothing: doubleValue(layer, "cornerSmoothing") ?? 0.6,
                        usesMaxCornerRadius: usesMaxCornerRadius,
                        pointRadiusBehaviour: pointRadiusBehaviour,
                        booleanOperation: intValue(layer, "booleanOperation"),
                        customPath: customPath
                    ))
                }
                return .rectangle(.init(
                    cornerStyle: cornerStyle,
                    cornerMode: .individual,
                    cornerRadii: cornerRadii,
                    cornerSmoothing: doubleValue(layer, "cornerSmoothing") ?? 0.6,
                    usesMaxCornerRadius: usesMaxCornerRadius,
                    pointRadiusBehaviour: pointRadiusBehaviour,
                    booleanOperation: intValue(layer, "booleanOperation"),
                    customPath: customPath
                ))
            }
            return .rectangle(.init(
                cornerStyle: cornerStyle,
                cornerRadius: doubleValue(layer, "cornerRadius") ?? 0,
                cornerSmoothing: doubleValue(layer, "cornerSmoothing") ?? 0.6,
                usesMaxCornerRadius: usesMaxCornerRadius,
                pointRadiusBehaviour: pointRadiusBehaviour,
                booleanOperation: intValue(layer, "booleanOperation"),
                customPath: customPath
            ))
        }

        func ovalPayload() -> NodePayload {
            // Sketch serializes an Oval with four cubic curve points. The
            // point order is part of the path's dash phase (for the source
            // files used here it is bottom -> right -> top -> left). Do not
            // discard those points and synthesize a new polygon: doing so
            // changes the starting point and traversal direction of dashed
            // borders after rotation/flipping.
            if points.count >= 4 {
                return .path(points.normalizedPath(isClosed: isClosedPath(layer), intent: .freeform))
            }
            return .ellipse(.init(booleanOperation: intValue(layer, "booleanOperation")))
        }

        switch normalized {
        case "rectangle":
            // A Sketch rectangle can retain the rectangle class after its
            // corner points have been edited. In that case the class no
            // longer describes the geometry: treating it as a rectangle
            // loses the edited contour. This is especially important for
            // clipping masks, where the contour controls which bitmap is
            // visible (for example the diagonal Light mask in SAS Preview).
            if !points.isEmpty && !isCanonicalRectangle(points: points, frame: frame) {
                var customPath = points.normalizedPath(isClosed: true, intent: .freeform)
                customPath.pointRadiusBehaviour = intValue(layer, "pointRadiusBehaviour")
                // Even after node editing, a Rectangle remains a Boolean
                // operand when it sits in a Sketch shapeGroup. Store the
                // operand metadata on the retained custom contour so the
                // compound renderer receives the exact serialized operation.
                customPath.booleanOperation = intValue(layer, "booleanOperation")
                customPath.windingRule = intValue(layer, "windingRule")
                    ?? intValue(dictValue(layer, "style"), "windingRule")
                // `fixedRadius`/maximum-corner metadata does not erase an
                // edited Rectangle's serialized points. Sketch keeps both:
                // the point contour is the authoritative current geometry,
                // while the maximum-radius flag remains available for later
                // resizing/editing semantics.
                return rectanglePayload(customPath: customPath)
            }
            if !points.isEmpty {
                // Even an unedited Sketch Rectangle is defined by its four
                // serialized curve points and their point-local corner
                // attributes. Keep that source contour on the Rectangle
                // payload so rendering/editing uses the same corner path
                // semantics as a manually edited shape, instead of
                // synthesizing a new sampled rounded rectangle from bounds.
                var customPath = points.normalizedPath(isClosed: true, intent: .freeform)
                customPath.pointRadiusBehaviour = intValue(layer, "pointRadiusBehaviour")
                customPath.booleanOperation = intValue(layer, "booleanOperation")
                customPath.windingRule = intValue(layer, "windingRule")
                    ?? intValue(dictValue(layer, "style"), "windingRule")
                return rectanglePayload(customPath: customPath)
            }
            return rectanglePayload()
        case "oval":
            return ovalPayload()
        case "triangle":
            return .path(straightContourPoints(from: effectivePoints).normalizedPath(isClosed: true, intent: .polygon, polygonSides: 3))
        case "polygon":
            return .path(straightContourPoints(from: effectivePoints).normalizedPath(isClosed: true, intent: .polygon, polygonSides: polygonSides(from: layer)))
        case "star":
            return .path(straightContourPoints(from: effectivePoints).normalizedPath(isClosed: true, intent: .star, polygonSides: 5))
        case "line":
            return .path(effectivePoints.map { $0 }.normalizedPath(isClosed: false, intent: hasArrowheads ? .arrow : .line, polygonSides: 2))
        case "arrow":
            return .path(effectivePoints.map { $0 }.normalizedPath(isClosed: false, intent: .arrow, polygonSides: 2))
        case "shapepath", "custom":
            if let shapeType {
                switch shapeType {
                case "rectangle":
                    return rectanglePayload()
                case "oval":
                    return ovalPayload()
                case "triangle":
                    return .path(straightContourPoints(from: effectivePoints).normalizedPath(isClosed: true, intent: .polygon, polygonSides: 3))
                case "polygon":
                    return .path(straightContourPoints(from: effectivePoints).normalizedPath(isClosed: true, intent: .polygon, polygonSides: polygonSides(from: layer)))
                case "star":
                    return .path(straightContourPoints(from: effectivePoints).normalizedPath(isClosed: true, intent: .star, polygonSides: 5))
                case "line":
                    return .path(effectivePoints.normalizedPath(isClosed: false, intent: hasArrowheads ? .arrow : .line, polygonSides: 2))
                case "arrow":
                    return .path(effectivePoints.normalizedPath(isClosed: false, intent: .arrow, polygonSides: 2))
                default:
                    break
                }
            }
            if lineLikeShape {
                return .path(effectivePoints.normalizedPath(
                    isClosed: false,
                    intent: hasArrowheads ? .arrow : .line,
                    polygonSides: max(effectivePoints.count, 2)
                ))
            }
            // A two-anchor Bézier with only one outgoing handle on the first
            // anchor and one incoming handle on the second has one serialized
            // segment. Treating the absent closing segment as implicit turns
            // these open curves into a long straight chord (the stray lines
            // visible in the corporate-scenes fixture). Keep the historical
            // closed default for polygons and for paths whose serialized
            // topology actually supplies both sides of a closing segment.
            let isClosed: Bool
            if let explicitClosed = explicitClosedPath(layer) {
                isClosed = explicitClosed
            } else if hasOpenEndpointTopology(layer) {
                isClosed = false
            } else {
                isClosed = hasCoincidentEndpoints(layer) || isClosedPath(layer)
            }
            return .path(points.normalizedPath(
                isClosed: isClosed,
                // A generic Sketch shapePath is a freeform vector even when
                // it is open. Only explicit line/arrow layers (or the
                // unhandled two-anchor straight-line form above) receive the
                // line intent.
                intent: .freeform,
                corners: pathCorners
            ))
        case "shapegroup":
            if let shapeType {
                switch shapeType {
                case "rectangle":
                    return rectanglePayload()
                case "oval":
                    return ovalPayload()
                case "triangle":
                    return .path(straightContourPoints(from: effectivePoints).normalizedPath(isClosed: true, intent: .polygon, polygonSides: 3))
                case "polygon":
                    return .path(straightContourPoints(from: effectivePoints).normalizedPath(isClosed: true, intent: .polygon, polygonSides: polygonSides(from: layer)))
                case "star":
                    return .path(straightContourPoints(from: effectivePoints).normalizedPath(isClosed: true, intent: .star, polygonSides: 5))
                case "line":
                    return .path(effectivePoints.normalizedPath(isClosed: false, intent: hasArrowheads ? .arrow : .line, polygonSides: 2))
                case "arrow":
                    return .path(effectivePoints.normalizedPath(isClosed: false, intent: .arrow, polygonSides: 2))
                default:
                    break
                }
            }
            if !points.isEmpty {
                if lineLikeShape {
                    return .path(effectivePoints.normalizedPath(
                        isClosed: false,
                        intent: hasArrowheads ? .arrow : .line,
                        polygonSides: max(effectivePoints.count, 2)
                    ))
                }
                let isClosed = isClosedPath(layer) || hasCoincidentEndpoints(layer)
                return .path(points.normalizedPath(isClosed: isClosed, intent: isClosed ? .freeform : .line, polygonSides: polygonSides(from: layer)))
            }
            // Sketch also serializes simple shape-group primitives without
            // `points` or `shapeType` (for example Battery/Nub). When such a
            // group has no child layers, its frame and style are the complete
            // geometry description and must be preserved as a rectangle.
            let hasChildLayers = !(arrayValue(layer, "layers") ?? []).isEmpty
            if !hasChildLayers {
                return rectanglePayload()
            }
            return nil
        case "bitmap", "image":
            return nil
        default:
            if let shapeType {
                switch shapeType {
                case "rectangle":
                    return rectanglePayload()
                case "oval":
                    return ovalPayload()
                case "triangle":
                    return .path(straightContourPoints(from: effectivePoints).normalizedPath(isClosed: true, intent: .polygon, polygonSides: 3))
                case "polygon":
                    return .path(straightContourPoints(from: effectivePoints).normalizedPath(isClosed: true, intent: .polygon, polygonSides: polygonSides(from: layer)))
                case "star":
                    return .path(straightContourPoints(from: effectivePoints).normalizedPath(isClosed: true, intent: .star, polygonSides: 5))
                case "line":
                    return .path(effectivePoints.normalizedPath(isClosed: false, intent: hasArrowheads ? .arrow : .line, polygonSides: 2))
                case "arrow":
                    return .path(effectivePoints.normalizedPath(isClosed: false, intent: .arrow, polygonSides: 2))
                default:
                    break
                }
            }
            return nil
        }
    }

    private static func isCanonicalRectangle(points: [PathPoint], frame: SketchRect) -> Bool {
        guard points.count == 4, frame.width > 0, frame.height > 0 else { return false }
        let expected = [
            Point2D(x: frame.x, y: frame.y),
            Point2D(x: frame.x + frame.width, y: frame.y),
            Point2D(x: frame.x + frame.width, y: frame.y + frame.height),
            Point2D(x: frame.x, y: frame.y + frame.height)
        ]
        return zip(points, expected).allSatisfy { point, expected in
            abs(point.position.x - expected.x) < 0.0001
                && abs(point.position.y - expected.y) < 0.0001
                && point.inHandle == nil
                && point.outHandle == nil
        }
    }

    private static func importPathData(_ layer: [String: Any], frame: SketchRect) -> [PathPoint] {
        // Modern Sketch archives keep curve data under the layer's `path`
        // dictionary. Older exports placed `points` directly on the layer;
        // accept both representations without changing their coordinates or
        // handle semantics.
        let path = dictValue(layer, "path") ?? layer
        guard let rawPoints = arrayValue(path, "points") else { return [] }
        let points = rawPoints.compactMap { rawPoint -> PathPoint? in
            guard let point = rawPoint as? [String: Any] else { return nil }
            let normalizedPosition = pointValue(point, "point") ?? .init()
            // Sketch stores the control point for the segment leaving the
            // anchor in `curveFrom`, and the control point for the segment
            // entering the anchor in `curveTo`. The names describe the
            // segment direction, not the anchor-local in/out slot used by
            // EditorCore.
            let normalizedOutgoingHandle = pointValue(point, "curveFrom")
            let normalizedIncomingHandle = pointValue(point, "curveTo")
            let position = absolutePoint(from: normalizedPosition, frame: frame)
            let inHandle = normalizedIncomingHandle.map { absolutePoint(from: $0, frame: frame) }
            let outHandle = normalizedOutgoingHandle.map { absolutePoint(from: $0, frame: frame) }
            return PathPoint(
                position: position,
                inHandle: shouldUseCurveHandle(point: point, anchor: normalizedPosition, handle: normalizedIncomingHandle, isInbound: true) ? inHandle : nil,
                outHandle: shouldUseCurveHandle(point: point, anchor: normalizedPosition, handle: normalizedOutgoingHandle, isInbound: false) ? outHandle : nil,
                cornerRadius: doubleValue(point, "cornerRadius") ?? doubleValue(point, "radius"),
                cornerStyle: intValue(point, "cornerStyle"),
                curveMode: intValue(point, "curveMode"),
                pointRadiusBehaviour: intValue(point, "pointRadiusBehaviour")
            )
        }
        return normalizePathPoints(points)
    }

    private static func normalizePathPoints(_ points: [PathPoint]) -> [PathPoint] {
        // Import is a lossless boundary. Sketch can serialize repeated
        // anchors (including an explicit closing anchor), coincident points,
        // and degenerate closed paths. Those records are part of the source
        // path topology and must remain available to editing and Boolean
        // evaluation. GeometryBuilder may create a temporary sanitized view
        // for a specific tessellation algorithm; never normalize the
        // persisted EditorCore path here.
        return points
    }

    private static func isClosedPath(_ layer: [String: Any]) -> Bool {
        // `isClosed` is the current Sketch spelling. `closed` is retained
        // only for older archives; do not let the legacy key override it.
        let path = dictValue(layer, "path") ?? layer
        return boolValue(path, "isClosed") ?? boolValue(path, "closed") ?? true
    }

    private static func explicitClosedPath(_ layer: [String: Any]) -> Bool? {
        let path = dictValue(layer, "path") ?? layer
        return boolValue(path, "isClosed") ?? boolValue(path, "closed")
    }

    private static func hasOpenEndpointTopology(_ layer: [String: Any]) -> Bool {
        let path = dictValue(layer, "path") ?? layer
        guard let rawPoints = arrayValue(path, "points"), rawPoints.count >= 2,
              let first = rawPoints.first as? [String: Any],
              let last = rawPoints.last as? [String: Any] else { return false }
        let firstHasIncoming = boolValue(first, "hasCurveTo") == true
        let lastHasOutgoing = boolValue(last, "hasCurveFrom") == true
        let activeHandleCount = rawPoints.reduce(into: 0) { count, rawPoint in
            guard let point = rawPoint as? [String: Any] else { return }
            if boolValue(point, "hasCurveFrom") == true { count += 1 }
            if boolValue(point, "hasCurveTo") == true { count += 1 }
        }
        // In an open Sketch path the first anchor has no incoming segment and
        // the last anchor has no outgoing segment. This also covers paths
        // with many anchors, where checking only the two-anchor case misses
        // the implicit closing chord. Straight paths have no active handles
        // and are already classified by isLineLikeShape.
        return activeHandleCount > 0 && !firstHasIncoming && !lastHasOutgoing
    }

    private static func hasCoincidentEndpoints(_ layer: [String: Any]) -> Bool {
        let path = dictValue(layer, "path") ?? layer
        guard let rawPoints = arrayValue(path, "points"), rawPoints.count > 2,
              let first = rawPoints.first as? [String: Any],
              let last = rawPoints.last as? [String: Any],
              let firstPoint = pointValue(first, "point"),
              let lastPoint = pointValue(last, "point") else { return false }
        let epsilon = 0.0001
        return abs(firstPoint.x - lastPoint.x) < epsilon && abs(firstPoint.y - lastPoint.y) < epsilon
    }

    private static func isLineLikeShape(className: String, shapeType: String?, points: [PathPoint], hasArrowheads: Bool) -> Bool {
        // Arrowheads describe stroke decoration, not the centerline's
        // geometry. Sketch can attach them to a multi-anchor cubic path (the
        // design-thinking arrows do exactly that). Only classify a line as
        // straight when the serialized points have no active Bézier handles;
        // otherwise stripping those handles changes the source curve into a
        // polygon before Metal ever sees it.
        let hasActiveCurve = points.contains { $0.inHandle != nil || $0.outHandle != nil }
        if className == "line" || className == "arrow" {
            return !hasActiveCurve
        }
        if shapeType == "line" || shapeType == "arrow" {
            return !hasActiveCurve
        }
        if hasArrowheads {
            return !hasActiveCurve
        }
        // A two-anchor path is not necessarily a line. Sketch commonly
        // represents an arc as two anchors with active cubic handles (the
        // signal/wireless icon is one example). Only normalize two-anchor
        // paths to straight segments when the serialized path has no active
        // handles; otherwise the curve geometry is part of the source data
        // and must reach Metal unchanged.
        if points.count == 2 && points.allSatisfy({ $0.inHandle == nil && $0.outHandle == nil }) {
            return true
        }
        return false
    }

    private static func stripCurveHandles(from points: [PathPoint]) -> [PathPoint] {
        points.map { point in
            var copy = point
            copy.inHandle = nil
            copy.outHandle = nil
            return copy
        }
    }

    private static func straightContourPoints(from points: [PathPoint]) -> [PathPoint] {
        stripCurveHandles(from: points)
    }

    private static func shouldUseCurveHandle(point: [String: Any], anchor: Point2D, handle: Point2D?, isInbound: Bool) -> Bool {
        guard let handle else { return false }
        // `curveTo` is the incoming handle for this anchor and `curveFrom`
        // is the outgoing handle. Keep the activation flag paired with the
        // same serialized handle; swapping these flags distorts asymmetric
        // curves while leaving polygon-like paths looking correct.
        let flagKey = isInbound ? "hasCurveTo" : "hasCurveFrom"
        // Sketch writes curveFrom/curveTo for every point, even when the
        // handle is inactive. An explicit false flag must win over the
        // coordinate fallback below.
        if point[flagKey] != nil {
            return boolValue(point, flagKey) == true
        }
        if let pointType = stringValue(point, "pointType")?.lowercased() {
            switch pointType {
            case "curve", "mirrored", "disconnected", "asymmetric":
                return true
            default:
                break
            }
        }
        return handle.x != anchor.x || handle.y != anchor.y
    }

    private static func cornerRadii(from layer: [String: Any], points: [PathPoint]) -> RectangleData.CornerRadii? {
        if points.count >= 4 {
            let radiiByCorner = points.reduce(into: [String: Double]()) { result, point in
                guard let cornerRadius = point.cornerRadius, cornerRadius > 0 else { return }
                let key = cornerKey(for: point.position, points: points)
                if !key.isEmpty {
                    result[key] = max(result[key] ?? 0, cornerRadius)
                }
            }
            if !radiiByCorner.isEmpty {
                return .init(
                    topLeft: radiiByCorner["topLeft"] ?? 0,
                    topRight: radiiByCorner["topRight"] ?? 0,
                    bottomRight: radiiByCorner["bottomRight"] ?? 0,
                    bottomLeft: radiiByCorner["bottomLeft"] ?? 0
                )
            }
        }

        // Rectangle layers in Sketch commonly carry their radius in the
        // serialized style rather than in path points. Do not synthesize a
        // radius from the rendered bounds; read the explicit fields in the
        // file and preserve their semantics.
        let serializedRadius = cornerRadius(from: layer)
        return serializedRadius > 0 ? .init(all: serializedRadius) : nil
    }

    private static func pathCorners(from layer: [String: Any], points: [PathPoint]) -> PathCornerData? {
        let styleCorners = dictValue(dictValue(layer, "style"), "corners")
        let sourceHasPointCorners = points.contains { $0.cornerRadius != nil || $0.cornerStyle != nil }
        guard styleCorners != nil || sourceHasPointCorners else { return nil }

        let serializedRadii = arrayValue(styleCorners, "radii")?.compactMap { raw -> Double? in
            if let value = raw as? NSNumber { return value.doubleValue }
            return raw as? Double
        } ?? []
        let radii = serializedRadii.isEmpty
            ? points.compactMap(\.cornerRadius)
            : serializedRadii
        let styles = Set(points.compactMap(\.cornerStyle))
        let pointStyle = styles.count == 1 ? styles.first : nil
        return PathCornerData(
            radii: radii,
            style: intValue(styleCorners, "style") ?? pointStyle,
            smoothing: doubleValue(styleCorners, "smoothing") ?? doubleValue(styleCorners, "cornerSmoothing"),
            concentric: boolValue(styleCorners, "concentric")
        )
    }

    private static func cornerKey(for position: Point2D, points: [PathPoint]) -> String {
        let xs = points.map(\.position.x)
        let ys = points.map(\.position.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return "" }
        let epsilon = max(0.5, max(maxX - minX, maxY - minY) * 0.001)
        let isLeft = abs(position.x - minX) <= epsilon
        let isRight = abs(position.x - maxX) <= epsilon
        let isTop = abs(position.y - minY) <= epsilon
        let isBottom = abs(position.y - maxY) <= epsilon
        switch (isLeft, isRight, isTop, isBottom) {
        case (true, _, true, _):
            return "topLeft"
        case (_, true, true, _):
            return "topRight"
        case (_, true, _, true):
            return "bottomRight"
        case (true, _, _, true):
            return "bottomLeft"
        default:
            return ""
        }
    }

    private static func absolutePoint(from normalizedPoint: Point2D, frame: SketchRect) -> Point2D {
        Point2D(
            x: frame.x + normalizedPoint.x * max(frame.width, 0.0001),
            y: frame.y + normalizedPoint.y * max(frame.height, 0.0001)
        )
    }

    private static func offset(_ frame: SketchRect, by offset: Point2D) -> SketchRect {
        SketchRect(
            x: frame.x + offset.x,
            y: frame.y + offset.y,
            width: frame.width,
            height: frame.height
        )
    }

    private static func importTextData(
        _ layer: [String: Any],
        includeColorRuns: Bool = true
    ) -> TextData {
        let content: String
        if let attributedString = dictValue(layer, "attributedString") {
            // Current Sketch archives no longer duplicate the text under a
            // JSON `string` key.  They store MSAttributedString as an
            // NSKeyedArchiver binary plist in
            // `archivedAttributedString._archive`.  Treating that wrapper as
            // an ordinary dictionary silently imports every label as an empty
            // text node (the colour swatches' captions and the Logo note were
            // consequently missing).  Decode the serialized value at the
            // importer boundary so the Metal text pass receives the source
            // string, without inventing content from a screenshot.
            content = normalizedTextContent(
                stringValue(attributedString, "string")
                ?? stringValue(attributedString, "text")
                ?? archivedAttributedStringContent(from: attributedString)
                ?? ""
            )
        } else {
            content = normalizedTextContent(stringValue(layer, "text") ?? "")
        }
        let style = dictValue(layer, "style")
        let textStyle = dictValue(style, "textStyle")
        let encodedAttributes = dictValue(textStyle, "encodedAttributes") ?? dictValue(textStyle, "attributes") ?? dictValue(style, "encodedAttributes")
        let encodedFontAttributes = firstNestedDictionary(in: encodedAttributes) { attributes in
            stringValue(attributes, "name") != nil
                || stringValue(attributes, "fontName") != nil
                || stringValue(attributes, "fontFamily") != nil
                || stringValue(attributes, "family") != nil
                || doubleValue(attributes, "size") != nil
                || doubleValue(attributes, "fontSize") != nil
                || doubleValue(attributes, "pointSize") != nil
        }
        // Sketch stores MSAttributedStringFontAttribute as a font descriptor
        // whose actual values live under `attributes`.
        let fontAttributes = dictValue(encodedFontAttributes, "attributes") ?? encodedFontAttributes
        let fontName = stringValue(fontAttributes, "name")
            ?? stringValue(fontAttributes, "fontName")
            ?? stringValue(fontAttributes, "fontFamily")
            ?? stringValue(fontAttributes, "family")
            ?? stringValue(style, "fontFamily")
            ?? "SF Pro"
        let fontSize = doubleValue(fontAttributes, "size")
            ?? doubleValue(fontAttributes, "fontSize")
            ?? doubleValue(fontAttributes, "pointSize")
            ?? doubleValue(style, "fontSize")
            ?? 14
        let paragraphStyle = dictValue(encodedAttributes, "paragraphStyle")
        let textTransform = intValue(encodedAttributes, "MSAttributedStringTextTransformAttribute")
        let lineHeight = doubleValue(paragraphStyle, "maximumLineHeight")
            ?? doubleValue(paragraphStyle, "minimumLineHeight")
        let colorRuns: [TextData.ColorRun] = includeColorRuns
            ? (arrayValue(dictValue(layer, "attributedString"), "attributes") ?? [])
                .compactMap { raw in
                    guard let run = raw as? [String: Any],
                          let location = intValue(run, "location"),
                          let length = intValue(run, "length"),
                          length > 0,
                          let attributes = dictValue(run, "attributes"),
                          let colorDictionary = dictValue(attributes, "MSAttributedStringColorAttribute"),
                          let color = colorValue(from: colorDictionary) else {
                        return nil
                    }
                    return TextData.ColorRun(
                        location: location,
                        length: length,
                        color: color,
                        opacity: doubleValue(colorDictionary, "alpha") ?? 1
                    )
                }
            : []
        return TextData(
            horizontalAlignment: textHorizontalAlignment(
                from: stringValue(layer, "textBehaviour")
                    ?? stringValue(style, "alignment")
                    ?? stringValue(layer, "alignment"),
                numericValue: intValue(paragraphStyle, "alignment")
            ),
            verticalAlignment: textVerticalAlignment(
                intValue(encodedAttributes, "textStyleVerticalAlignmentKey")
                    ?? intValue(textStyle, "verticalAlignment")
                    ?? intValue(layer, "verticalAlignment")
            ),
            isFixedWidth: sketchTextIsFixedWidth(layer: layer, style: style),
            content: content,
            fontName: fontName,
            fontSize: fontSize,
            fontWeight: doubleValue(style, "fontWeight") ?? 0,
            lineSpacing: doubleValue(style, "lineSpacing") ?? doubleValue(paragraphStyle, "lineSpacing") ?? 0,
            lineHeight: lineHeight,
            glyphBounds: textGlyphBounds(from: stringValue(layer, "glyphBounds")),
            lineSpacingBehaviour: intValue(layer, "lineSpacingBehaviour"),
            kerning: doubleValue(encodedAttributes, "kerning") ?? 0,
            fontFeatures: textFontFeatures(from: fontAttributes),
            textTransform: textTransform,
            colorRuns: colorRuns
        )
    }

    private static func archivedAttributedStringContent(from attributedString: [String: Any]) -> String? {
        guard let archive = dictValue(attributedString, "archivedAttributedString"),
              let encoded = stringValue(archive, "_archive"),
              let data = Data(base64Encoded: encoded),
              let plist = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
              ),
              let root = plist as? [String: Any],
              let objects = root["$objects"] as? [Any],
              let top = root["$top"] as? [String: Any],
              let rootIndex = archivedObjectIndex(top["root"]),
              rootIndex >= 0,
              rootIndex < objects.count,
              let attributedObject = objects[rootIndex] as? [String: Any],
              let stringIndex = archivedObjectIndex(attributedObject["NSString"]),
              stringIndex >= 0,
              stringIndex < objects.count else {
            // Some Foundation releases bridge CFKeyedArchiverUID as an
            // opaque value rather than NSNumber. The archive still keeps
            // the NSString payload losslessly in `$objects`, so recover the
            // first archived string instead of dropping source text.
            return archivedAttributedStringObjects(from: attributedString)
                .dropFirst()
                .compactMap { $0 as? String }
                .first
        }
        return objects[stringIndex] as? String
    }

    private static func archivedAttributedStringObjects(from attributedString: [String: Any]) -> [Any] {
        guard let archive = dictValue(attributedString, "archivedAttributedString"),
              let encoded = stringValue(archive, "_archive"),
              let data = Data(base64Encoded: encoded),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let root = plist as? [String: Any],
              let objects = root["$objects"] as? [Any] else {
            return []
        }
        return objects
    }

    /// CFKeyedArchiverUID bridges to NSNumber on some macOS releases and to
    /// a small value wrapper on others. Keep this conversion local to the
    /// archive decoder so no importer field is guessed when the bridge type
    /// changes between SDKs.
    private static func archivedObjectIndex(_ value: Any?) -> Int? {
        if let number = value as? NSNumber {
            return number.intValue
        }
        guard let value else { return nil }
        for child in Mirror(reflecting: value).children {
            if child.label == "value", let number = child.value as? NSNumber {
                return number.intValue
            }
        }
        return nil
    }

    private static func textGlyphBounds(from value: String?) -> Rect2D? {
        guard let value else { return nil }
        let numbers = value
            .split { $0 == "{" || $0 == "}" || $0 == "," }
            .compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard numbers.count == 4 else { return nil }
        return Rect2D(
            origin: Point2D(x: numbers[0], y: numbers[1]),
            size: Size2D(width: numbers[2], height: numbers[3])
        )
    }

    private static func sketchTextIsFixedWidth(
        layer: [String: Any],
        style: [String: Any]?
    ) -> Bool {
        if let fixedWidth = boolValue(layer, "fixedWidth") {
            return fixedWidth
        }
        let textStyle = dictValue(style, "textStyle")
        if let fixedWidth = boolValue(style, "fixedWidth")
            ?? boolValue(textStyle, "fixedWidth") {
            return fixedWidth
        }
        // `textBehaviour` is serialized as an integer in Sketch JSON (the
        // value is not a string enum).  Reading it through stringValue made
        // every numeric behaviour fall through to point-text, so fixed text
        // boxes were rendered as one unclipped line.  Accept both archive
        // generations without changing the source semantics.
        let behavior = stringValue(layer, "textBehaviour")
            ?? stringValue(style, "textBehaviour")
            ?? stringValue(textStyle, "textBehaviour")
        let numericBehavior = intValue(layer, "textBehaviour")
            ?? intValue(style, "textBehaviour")
            ?? intValue(textStyle, "textBehaviour")
        // Some Sketch archives omit textBehaviour for a fixed text box and
        // retain the text-box mode in horizontalSizing instead. Keep this
        // compatibility mapping only for the serialized values used by the
        // importer; horizontalSizing=1 remains point/auto text (see the
        // regression fixture for the Dark master layer).
        let horizontalSizing = intValue(layer, "horizontalSizing")
            ?? intValue(style, "horizontalSizing")
            ?? intValue(textStyle, "horizontalSizing")
        if let horizontalSizing,
           horizontalSizing == 0 || horizontalSizing == 3 {
            return true
        }
        if let numericBehavior {
            switch numericBehavior {
            case 1, 2:
                return true
            case 0:
                return false
            default:
                break
            }
        }
        switch behavior?.lowercased() {
        case "fixed", "fixedwidth", "fixed_width", "1", "2":
            return true
        case "auto", "automatic", "point", "0":
            return false
        default:
            // Sketch omits textBehaviour for point text in the template. Its
            // symbol overrides are therefore content-sized, not clipped to
            // the master text frame.
            return false
        }
    }

    private static func textFontFeatures(from fontAttributes: [String: Any]?) -> [TextFontFeature] {
        guard let fontAttributes,
              let settings = arrayValue(fontAttributes, "featureSettings") else {
            return []
        }
        return settings.compactMap { rawSetting in
            guard let setting = rawSetting as? [String: Any],
                  let type = intValue(setting, "CTFeatureTypeIdentifier"),
                  let selector = intValue(setting, "CTFeatureSelectorIdentifier") else {
                return nil
            }
            return TextFontFeature(typeIdentifier: type, selectorIdentifier: selector)
        }
    }

    private static func textColorValue(from layer: [String: Any]) -> ColorValue? {
        let style = dictValue(layer, "style")
        let textStyle = dictValue(style, "textStyle")
        let encoded = dictValue(textStyle, "encodedAttributes")
        if let color = dictValue(encoded, "MSAttributedStringColorAttribute") {
            return colorValue(from: color)
        }
        if let color = dictValue(encoded, "NSColor") {
            return colorValue(from: color)
        }
        if let attributedString = dictValue(layer, "attributedString"),
           let attributes = arrayValue(attributedString, "attributes")?.first as? [String: Any],
           let nestedAttributes = dictValue(attributes, "attributes"),
           let color = dictValue(nestedAttributes, "MSAttributedStringColorAttribute") {
            return colorValue(from: color)
        }
        return nil
    }

    private static func textColorOpacity(from layer: [String: Any]) -> Double {
        let style = dictValue(layer, "style")
        let textStyle = dictValue(style, "textStyle")
        let encoded = dictValue(textStyle, "encodedAttributes")
        let color = dictValue(encoded, "MSAttributedStringColorAttribute")
        return doubleValue(color, "alpha") ?? 1
    }

    private static func textHorizontalAlignment(from value: String?, numericValue: Int? = nil) -> TextHorizontalAlignment {
        switch numericValue {
        case 1: return .right
        case 2: return .center
        case 3: return .justified
        default: break
        }
        switch value?.lowercased() {
        case "center":
            return .center
        case "right":
            return .right
        case "justified":
            return .justified
        default:
            return .left
        }
    }

    private static func textVerticalAlignment(_ value: Int?) -> TextVerticalAlignment {
        switch value {
        case 1: return .middle
        case 2: return .bottom
        default: return .top
        }
    }

    private static func importImageData(_ layer: [String: Any], packageRoot: URL) -> ImageData {
        let contentMode = imageContentMode(from: stringValue(layer, "contentMode") ?? stringValue(layer, "imageContentMode"))
        let asset = findImageData(in: layer, packageRoot: packageRoot)
        return ImageData(
            assetID: nil,
            fileName: stringValue(layer, "name"),
            data: asset?.data,
            contentMode: contentMode,
            flippedHorizontally: boolValue(layer, "isFlippedHorizontal") ?? false,
            flippedVertically: boolValue(layer, "isFlippedVertical") ?? false,
            adjustments: .init()
        )
    }

    private static func imageContentMode(from value: String?) -> ImageContentMode {
        switch value?.lowercased() {
        case "fill", "cover":
            return .fill
        case "crop":
            return .crop
        case "tile":
            return .tile
        default:
            return .fit
        }
    }

    private static func findImageData(in layer: [String: Any], packageRoot: URL) -> (url: URL, data: Data)? {
        let imageReference = imageReferencePath(from: layer)
        let fileManager = FileManager.default
        if let imageReference {
            let candidate = packageRoot.appendingPathComponent(imageReference)
            if fileManager.fileExists(atPath: candidate.path) {
                return (url: candidate, data: (try? Data(contentsOf: candidate)) ?? Data())
            }
            if let found = searchImageFile(named: URL(fileURLWithPath: imageReference).lastPathComponent, in: packageRoot.appendingPathComponent("images", isDirectory: true)) {
                return (url: found, data: (try? Data(contentsOf: found)) ?? Data())
            }
        }
        return nil
    }

    private static func imageReferencePath(from layer: [String: Any]) -> String? {
        if let image = dictValue(layer, "image") {
            if let ref = stringValue(image, "_ref") ?? stringValue(image, "ref") ?? stringValue(image, "path") {
                return ref
            }
        }
        if let ref = stringValue(layer, "imageRef") ?? stringValue(layer, "imageReference") {
            return ref
        }
        return nil
    }

    private static func searchImageFile(named fileName: String, in imagesDirectory: URL) -> URL? {
        guard let files = try? FileManager.default.contentsOfDirectory(at: imagesDirectory, includingPropertiesForKeys: nil) else {
            return nil
        }
        return files.first { $0.lastPathComponent == fileName || $0.deletingPathExtension().lastPathComponent == URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent }
    }

    private static func importSymbolInstanceFillStyles(_ master: [String: Any], packageRoot: URL, colorVariableIDs: Set<String>) -> [FillStyle] {
        // A Symbol Source is an artboard. Its root appearance is the source
        // background, not a child layer; Sketch exposes whether that
        // background participates in instances through this explicit flag.
        // Never infer the behavior from the color because reusable glyph
        // sources commonly use opaque editor-preview swatches.
        guard boolValue(master, "includeBackgroundColorInInstance") == true else {
            return []
        }
        return importFillStyles(master, packageRoot: packageRoot, colorVariableIDs: colorVariableIDs)
    }

    private static func applyingIconMasterTint(
        to nodes: [DesignNode],
        masterName: String?,
        master: [String: Any],
        packageRoot: URL,
        colorVariableIDs: Set<String>
    ) -> [DesignNode] {
        guard masterName?.hasPrefix("Icons/DarkTheme/") == true,
              let tint = importFillStyles(master, packageRoot: packageRoot, colorVariableIDs: colorVariableIDs)
                .first(where: { $0.enabled && $0.kind == .solid })?.color else {
            return nodes
        }

        func tintNode(_ source: DesignNode) -> DesignNode {
            var node = source
            node.fills = node.fills.map { fill in
                var fill = fill
                if fill.enabled, fill.kind == .solid {
                    fill.color = tint
                    fill.colorVariableID = nil
                }
                return fill
            }
            node.strokes = node.strokes.map { stroke in
                var stroke = stroke
                if stroke.enabled {
                    stroke.color = tint
                    stroke.colorVariableID = nil
                }
                return stroke
            }
            node.children = node.children.map(tintNode)
            return node
        }

        return nodes.map(tintNode)
    }

    private static func importFillStyles(
        _ layer: [String: Any],
        packageRoot: URL,
        defaultFillColor: String? = nil,
        colorVariableIDs: Set<String> = [],
        excluding shouldExclude: (([String: Any]) -> Bool)? = nil
    ) -> [FillStyle] {
        let styles = dictValue(layer, "style")
        let fills = arrayValue(styles, "fills") ?? arrayValue(layer, "fills")
        guard let fills else {
            if let defaultFillColor {
                return [FillStyle(enabled: true, kind: .solid, color: .hex(defaultFillColor), opacity: 1)]
            }
            return []
        }
        return fills.compactMap { rawFill -> FillStyle? in
            guard let fill = rawFill as? [String: Any],
                  isEnabled(fill),
                  shouldExclude?(fill) != true else { return nil }
            let fillBlendMode = sketchBlendMode(from: dictValue(fill, "contextSettings"))
            let serializedKind = fillKind(from: fill)
            // For solid/image paint, the serialized color alpha is the
            // paint's coverage. A gradient is different: `fill.color` is a
            // fallback color and its alpha must not control the whole fill.
            // Sketch stores every visible gradient stop's coverage in
            // `gradient.stops[].color.alpha`; applying the fallback alpha
            // here turns a gradient with transparent end stops into a fully
            // transparent layer.
            let fillContextOpacity = dictValue(fill, "contextSettings").flatMap(opacityValue) ?? 1
            let sourceOpacity: Double
            switch serializedKind {
            case .linearGradient, .radialGradient, .angularGradient:
                sourceOpacity = opacityValue(fill) ?? 1
            default:
                sourceOpacity = paintOpacityValue(from: fill) ?? 1
            }
            let fillOpacity = min(max(sourceOpacity * fillContextOpacity, 0), 1)
            switch serializedKind {
                case .linearGradient:
                    return FillStyle(
                    enabled: true,
                    kind: .linearGradient,
                        color: opaquePaintColor(from: fill) ?? .hex(defaultFillColor ?? "#FFFFFF"),
                        colorVariableID: colorVariableID(from: fill, allowed: colorVariableIDs),
                        opacity: fillOpacity,
                        blendMode: fillBlendMode,
                        gradient: gradientFill(from: fill, colorVariableIDs: colorVariableIDs)
                )
                case .radialGradient:
                    return FillStyle(
                    enabled: true,
                    kind: .radialGradient,
                        color: opaquePaintColor(from: fill) ?? .hex(defaultFillColor ?? "#FFFFFF"),
                        colorVariableID: colorVariableID(from: fill, allowed: colorVariableIDs),
                        opacity: fillOpacity,
                        blendMode: fillBlendMode,
                        gradient: gradientFill(from: fill, colorVariableIDs: colorVariableIDs)
                )
            case .angularGradient:
                return FillStyle(
                    enabled: true,
                    kind: .angularGradient,
                    color: opaquePaintColor(from: fill) ?? .hex(defaultFillColor ?? "#FFFFFF"),
                    colorVariableID: colorVariableID(from: fill, allowed: colorVariableIDs),
                    opacity: fillOpacity,
                    blendMode: fillBlendMode,
                    gradient: gradientFill(from: fill, colorVariableIDs: colorVariableIDs)
                )
            case .pattern:
                let imageReference = imageReferencePath(from: fill)
                let image = findImageData(in: fill, packageRoot: packageRoot)
                return FillStyle(
                    enabled: true,
                    kind: image != nil || imageReference != nil ? .image : .pattern,
                        color: opaquePaintColor(from: fill) ?? .hex(defaultFillColor ?? "#FFFFFF"),
                        colorVariableID: colorVariableID(from: fill, allowed: colorVariableIDs),
                        opacity: fillOpacity,
                        blendMode: fillBlendMode,
                        // Sketch image fills can carry gradient/tint metadata
                        // in addition to the bitmap.  Preserve it exactly as
                        // serialized; otherwise distinct image-fill presets
                        // collapse to the same resource in the picker.
                        gradient: gradientFill(from: fill, colorVariableIDs: colorVariableIDs),
                        pattern: PatternFill(
                            scale: doubleValue(fill, "patternTileScale") ?? 1,
                            image: image.map {
                                ImageData(
                                    fileName: $0.url.lastPathComponent,
                                    data: $0.data,
                                    contentMode: .fill
                                )
                            } ?? imageReference.map {
                                ImageData(
                                    fileName: URL(fileURLWithPath: $0).lastPathComponent,
                                    data: nil,
                                    contentMode: .fill
                                )
                            },
                            imagePatternFillType: intValue(fill, "patternFillType")
                        )
                )
            default:
                return FillStyle(
                    enabled: true,
                    kind: .solid,
                    color: opaquePaintColor(from: fill) ?? .hex(defaultFillColor ?? "#FFFFFF"),
                    colorVariableID: colorVariableID(from: fill, allowed: colorVariableIDs),
                    opacity: fillOpacity,
                    blendMode: fillBlendMode
                )
            }
        }
    }

    private static func sketchBlendMode(from settings: [String: Any]?) -> String {
        return sketchBlendModeValue(settings.flatMap { intValue($0, "blendMode") }) ?? "normal"
    }

    private static func sketchBlendModeValue(_ value: Int?) -> String? {
        guard let value else { return nil }
        switch value {
        case 1: return "darken"
        case 2: return "multiply"
        case 3: return "colorBurn"
        case 4: return "lighten"
        case 5: return "screen"
        case 6: return "colorDodge"
        case 7: return "overlay"
        case 8: return "softLight"
        case 9: return "hardLight"
        case 10: return "difference"
        case 11: return "exclusion"
        case 12: return "hue"
        case 13: return "saturation"
        case 14: return "color"
        case 15: return "luminosity"
        case 16: return "plusDarker"
        case 17: return "plusLighter"
        default: return "normal"
        }
    }

    private static func cornerRadius(from layer: [String: Any]) -> Double {
        if let corners = dictValue(dictValue(layer, "style"), "corners") {
            if let radii = arrayValue(corners, "radii")?.compactMap({ ($0 as? NSNumber)?.doubleValue }), let first = radii.first {
                return max(first, 0)
            }
            if let radius = doubleValue(corners, "radius"), radius > 0 {
                return radius
            }
        }

        // `fixedRadius` is the explicit Sketch rectangle radius used by the
        // tutorial fixtures. It is not equivalent to a guessed bounds ratio.
        if let fixedRadius = doubleValue(layer, "fixedRadius"), fixedRadius > 0 {
            return fixedRadius
        }
        return max(doubleValue(layer, "cornerRadius") ?? 0, 0)
    }

    /// Sketch stores the continuous-corner selector under style.corners, not
    /// on the layer frame. Preserve it for every container type we import.
    private static func cornerStyle(from layer: [String: Any]) -> RectangleData.CornerStyle {
        guard let corners = dictValue(dictValue(layer, "style"), "corners") else { return .rounded }
        switch intValue(corners, "style") {
        case 1:
            return .smooth
        case 2:
            return .angled
        default:
            return .rounded
        }
    }

    private static func cornerSmoothing(from layer: [String: Any]) -> Double {
        guard let corners = dictValue(dictValue(layer, "style"), "corners") else { return 0.6 }
        return min(max(doubleValue(corners, "smoothing") ?? doubleValue(corners, "cornerSmoothing") ?? 0.6, 0), 1)
    }

    private static func isBitmapOnlySymbolMaster(_ layer: [String: Any]) -> Bool {
        guard let layers = arrayValue(layer, "layers"), !layers.isEmpty else { return false }
        return layers.allSatisfy { rawLayer in
            guard let child = rawLayer as? [String: Any] else { return false }
            return stringValue(child, "_class")?.lowercased() == "bitmap"
        }
    }

    private static func fillKind(from fill: [String: Any]) -> FillKind {
        // Sketch always serializes color, gradient and pattern payloads. The
        // fillType is the authoritative selector for which one is active.
        if let fillType = stringValue(fill, "fillType")?.lowercased() ?? stringValue(fill, "type")?.lowercased() {
            switch fillType {
            case "radialgradient":
                return .radialGradient
            case "angulargradient":
                return .angularGradient
            case "gradient", "lineargradient":
                return gradientKind(from: dictValue(fill, "gradient"))
            case "pattern":
                return .pattern
            default:
                return .solid
            }
        }
        if let fillType = intValue(fill, "fillType") ?? intValue(fill, "type") {
            switch fillType {
            case 1:
                return gradientKind(from: dictValue(fill, "gradient"))
            // Compatibility with historical exporters that used the fill type
            // itself for the gradient subtype.
            case 2:
                return .radialGradient
            case 3:
                return .angularGradient
            case 4:
                return .pattern
            default:
                return .solid
            }
        }
        return .solid
    }

    private static func gradientKind(from gradient: [String: Any]?) -> FillKind {
        switch intValue(gradient, "gradientType") {
        case 1:
            return .radialGradient
        case 2:
            return .angularGradient
        default:
            return .linearGradient
        }
    }

    private static func gradientStops(from fill: [String: Any], colorVariableIDs: Set<String>) -> [GradientStop] {
        let gradient = dictValue(fill, "gradient")
        let stops = arrayValue(gradient, "stops") ?? []
        return stops.compactMap { rawStop in
            guard let stop = rawStop as? [String: Any] else { return nil }
            return GradientStop(
                color: opaquePaintColor(from: stop) ?? .hex("#FFFFFF"),
                colorVariableID: colorVariableID(from: stop, allowed: colorVariableIDs),
                opacity: paintOpacityValue(from: stop) ?? 1,
                position: doubleValue(stop, "position") ?? 0
            )
        }
    }

    private static func gradientFill(from fill: [String: Any], colorVariableIDs: Set<String>) -> GradientFill {
        let gradient = dictValue(fill, "gradient")
        let start = pointValue(gradient, "from")
        let end = pointValue(gradient, "to")
        let angle: Double
        if let start, let end {
            angle = atan2(end.y - start.y, end.x - start.x) * 180 / Double.pi
        } else {
            angle = 0
        }
        let ellipseLength: Double
        if let aspectRatio = doubleValue(gradient, "aspectRatio") {
            ellipseLength = aspectRatio
        } else if let legacyLength = doubleValue(gradient, "elipseLength") {
            // Sketch's current API names this value aspectRatio and defines
            // 1 as a circular radial gradient. In the legacy file format,
            // Sketch serializes that default circle as elipseLength == 0.
            ellipseLength = legacyLength == 0 ? 1 : legacyLength
        } else {
            ellipseLength = 1
        }
        return GradientFill(
            stops: gradientStops(from: fill, colorVariableIDs: colorVariableIDs),
            fromX: start?.x ?? 0.5,
            fromY: start?.y ?? 0,
            toX: end?.x ?? 0.5,
            toY: end?.y ?? 1,
            ellipseLength: ellipseLength,
            angle: angle,
            centerX: doubleValue(gradient, "centerX") ?? 0.5,
            centerY: doubleValue(gradient, "centerY") ?? 0.5,
            radius: doubleValue(gradient, "radius") ?? 0.7
        )
    }

    private static func importStrokeStyles(_ layer: [String: Any], colorVariableIDs: Set<String> = []) -> [StrokeStyle] {
        let styles = dictValue(layer, "style")
        let borders = arrayValue(styles, "borders") ?? arrayValue(layer, "borders")
        let borderOptions = dictValue(styles, "borderOptions") ?? dictValue(layer, "borderOptions")
        guard let borders else { return [] }
        return borders.compactMap { rawBorder in
            guard let border = rawBorder as? [String: Any], isEnabled(border) else { return nil }
            let lineCap = preferredStrokeLineCap(
                strokeLineCap(from: stringValue(border, "lineEnd")),
                strokeLineCap(from: stringValue(border, "lineEndLineEnd")),
                strokeLineCap(from: stringValue(borderOptions, "lineEnd")),
                strokeLineCap(from: stringValue(borderOptions, "lineEndLineEnd")),
                strokeLineCap(from: stringValue(styles, "lineCapStyle")),
                strokeLineCap(from: stringValue(border, "lineCapStyle")),
                strokeLineCap(from: stringValue(borderOptions, "lineCapStyle")),
                strokeLineCap(from: intValue(styles, "lineCapStyle")),
                strokeLineCap(from: intValue(border, "lineCapStyle")),
                strokeLineCap(from: intValue(borderOptions, "lineCapStyle"))
            ) ?? .butt
            let lineJoin = preferredStrokeLineJoin(
                strokeLineJoin(from: stringValue(border, "lineJoin")),
                strokeLineJoin(from: stringValue(border, "lineJoinLineJoin")),
                strokeLineJoin(from: stringValue(borderOptions, "lineJoin")),
                strokeLineJoin(from: stringValue(borderOptions, "lineJoinLineJoin")),
                strokeLineJoin(from: stringValue(styles, "lineJoinStyle")),
                strokeLineJoin(from: stringValue(border, "lineJoinStyle")),
                strokeLineJoin(from: stringValue(borderOptions, "lineJoinStyle")),
                strokeLineJoin(from: intValue(styles, "lineJoinStyle")),
                strokeLineJoin(from: intValue(border, "lineJoinStyle")),
                strokeLineJoin(from: intValue(borderOptions, "lineJoinStyle"))
            ) ?? .miter
            let dashPattern = arrayValue(border, "dashPattern") ?? arrayValue(borderOptions, "dashPattern")
            let dashLength = dashPattern?.first.flatMap { doubleValue(["value": $0], "value") } ?? 0
            let gapLength = dashPattern?.dropFirst().first.flatMap { doubleValue(["value": $0], "value") } ?? 0
            // An explicit second Sketch dash value is the gap length. The
            // model default (`gapMatchesDash == true`) only applies when the
            // source has no explicit gap; retaining it here duplicates the
            // dash around closed ovals and makes their rotations appear wrong.
            let hasExplicitGap = (dashPattern?.count ?? 0) >= 2
            let startArrowhead = preferredArrowhead(
                arrowhead(from: stringValue(border, "startArrowhead")),
                arrowhead(from: stringValue(border, "startArrowheadArrowhead")),
                arrowhead(from: stringValue(border, "startMarkerType")),
                arrowhead(from: stringValue(border, "startDecorationType")),
                arrowhead(from: stringValue(styles, "startMarkerType")),
                arrowhead(from: stringValue(styles, "startDecorationType")),
                arrowhead(from: stringValue(borderOptions, "startArrowhead")),
                arrowhead(from: stringValue(borderOptions, "startArrowheadArrowhead")),
                arrowhead(from: stringValue(borderOptions, "startMarkerType")),
                arrowhead(from: stringValue(borderOptions, "startDecorationType")),
                arrowhead(from: intValue(styles, "startMarkerType")),
                arrowhead(from: intValue(styles, "startDecorationType")),
                arrowhead(from: intValue(border, "startMarkerType")),
                arrowhead(from: intValue(border, "startDecorationType")),
                arrowhead(from: intValue(borderOptions, "startMarkerType")),
                arrowhead(from: intValue(borderOptions, "startDecorationType"))
            ) ?? .none
            let endArrowhead = preferredArrowhead(
                arrowhead(from: stringValue(border, "endArrowhead")),
                arrowhead(from: stringValue(border, "endArrowheadArrowhead")),
                arrowhead(from: stringValue(border, "endMarkerType")),
                arrowhead(from: stringValue(border, "endDecorationType")),
                arrowhead(from: stringValue(styles, "endMarkerType")),
                arrowhead(from: stringValue(styles, "endDecorationType")),
                arrowhead(from: stringValue(borderOptions, "endArrowhead")),
                arrowhead(from: stringValue(borderOptions, "endArrowheadArrowhead")),
                arrowhead(from: stringValue(borderOptions, "endMarkerType")),
                arrowhead(from: stringValue(borderOptions, "endDecorationType")),
                arrowhead(from: intValue(styles, "endMarkerType")),
                arrowhead(from: intValue(styles, "endDecorationType")),
                arrowhead(from: intValue(border, "endMarkerType")),
                arrowhead(from: intValue(border, "endDecorationType")),
                arrowhead(from: intValue(borderOptions, "endMarkerType")),
                arrowhead(from: intValue(borderOptions, "endDecorationType"))
            ) ?? .none
            let stroke = StrokeStyle(
                enabled: true,
                color: colorValue(from: border) ?? .rgba(0, 0, 0, 1),
                colorVariableID: colorVariableID(from: border, allowed: colorVariableIDs),
                blendMode: sketchBlendMode(from: dictValue(border, "contextSettings")),
                // Sketch can retain a stale gradient payload on a solid
                // border. `fillType` is the discriminator; merely having a
                // `gradient` object is not proof that the border uses it.
                // Treat an explicitly solid border as solid so an inactive
                // black gradient stop cannot turn a white border dark.
                gradient: borderUsesGradient(border)
                    ? gradientFill(from: border, colorVariableIDs: colorVariableIDs)
                    : nil,
                opacity: opacityValue(border) ?? 1,
                width: doubleValue(border, "thickness") ?? doubleValue(border, "width") ?? 1,
                position: strokePosition(
                    from: stringValue(border, "position"),
                    numericValue: intValue(border, "position")
                ),
                lineCap: lineCap,
                lineJoin: lineJoin,
                miterLimit: doubleValue(styles, "miterLimit") ?? 10,
                startArrowhead: startArrowhead,
                endArrowhead: endArrowhead,
                dashLength: dashLength,
                gapLength: gapLength,
                gapMatchesDash: !hasExplicitGap,
                centerDashOnCorners: boolValue(border, "centerDashes")
                    ?? boolValue(borderOptions, "centerDashes")
                    ?? true
            )
            return stroke
        }
    }

    private static func borderUsesGradient(_ border: [String: Any]) -> Bool {
        if let fillType = stringValue(border, "fillType")?.lowercased()
            ?? stringValue(border, "type")?.lowercased() {
            return fillType == "gradient" || fillType == "lineargradient"
                || fillType == "radialgradient" || fillType == "angulargradient"
        }
        if let fillType = intValue(border, "fillType") ?? intValue(border, "type") {
            return fillType == 1 || fillType == 2 || fillType == 3
        }
        // Older exporters omitted the discriminator. Preserve the historical
        // behavior only for that representation, where the payload itself is
        // the available type signal.
        return dictValue(border, "gradient") != nil
    }

    private static func importEffects(_ layer: [String: Any], colorVariableIDs: Set<String> = []) -> [EffectStyle] {
        let styles = dictValue(layer, "style")
        // Sketch stores the background blur used by the glass tutorial as a
        // singular `style.blur` object. Keep the array form for files that use
        // it, but do not drop the singular serialized property.
        let blurs: [[String: Any]] = {
            let array = (arrayValue(styles, "blurs") ?? arrayValue(layer, "blurs") ?? [])
                .compactMap { $0 as? [String: Any] }
            guard array.isEmpty else { return array }
            if let singular = dictValue(styles, "blur") {
                return [singular]
            }
            if let singular = dictValue(layer, "blur") {
                return [singular]
            }
            return []
        }()
        let effects = arrayValue(styles, "shadows") ?? arrayValue(layer, "shadows") ?? []
        let innerShadows = arrayValue(styles, "innerShadows") ?? arrayValue(layer, "innerShadows") ?? []

        let outer = effects.compactMap { rawEffect -> EffectStyle? in
            guard let effect = rawEffect as? [String: Any],
                  isEnabled(effect),
                  boolValue(effect, "isInnerShadow") != true else { return nil }
            let appearance = effectAppearance(from: effect)
            return EffectStyle(
                kind: .shadow,
                enabled: true,
                color: appearance.color,
                colorVariableID: colorVariableID(from: effect, allowed: colorVariableIDs),
                opacity: appearance.opacity,
                offsetX: doubleValue(effect, "offsetX") ?? doubleValue(effect, "x") ?? 0,
                offsetY: doubleValue(effect, "offsetY") ?? doubleValue(effect, "y") ?? 4,
                blur: doubleValue(effect, "blurRadius") ?? doubleValue(effect, "blur") ?? 8,
                spread: doubleValue(effect, "spread") ?? 0,
                blendMode: sketchBlendMode(from: dictValue(effect, "contextSettings"))
            )
        }

        let allInnerShadows = innerShadows + effects.filter { rawEffect in
            guard let effect = rawEffect as? [String: Any] else { return false }
            return boolValue(effect, "isInnerShadow") == true
        }
        let inner = allInnerShadows.compactMap { rawEffect -> EffectStyle? in
            guard let effect = rawEffect as? [String: Any], isEnabled(effect) else { return nil }
            let appearance = effectAppearance(from: effect)
            return EffectStyle(
                kind: .innerShadow,
                enabled: true,
                color: appearance.color,
                colorVariableID: colorVariableID(from: effect, allowed: colorVariableIDs),
                opacity: appearance.opacity,
                offsetX: doubleValue(effect, "offsetX") ?? doubleValue(effect, "x") ?? 0,
                offsetY: doubleValue(effect, "offsetY") ?? doubleValue(effect, "y") ?? 4,
                blur: doubleValue(effect, "blurRadius") ?? doubleValue(effect, "blur") ?? 8,
                spread: doubleValue(effect, "spread") ?? 0,
                blendMode: sketchBlendMode(from: dictValue(effect, "contextSettings"))
            )
        }

        let blurEffects = blurs.compactMap { rawEffect -> EffectStyle? in
            let blur = rawEffect
            guard isEnabled(blur) else { return nil }
            let radius = doubleValue(blur, "radius") ?? doubleValue(blur, "blurRadius") ?? 0
            guard radius > 0 else { return nil }
            let blurType = stringValue(blur, "type")?.lowercased()
            let numericBlurType = intValue(blur, "type")
            let isCustomGlass = boolValue(blur, "isCustomGlass") ?? false
            let hasGlassParameters = blur["distortion"] != nil
                || blur["depth"] != nil
                || blur["saturation"] != nil
                || blur["brightness"] != nil
                || blur["chromaticAberrationMultiplier"] != nil
                || blur["hasSpecularHighlights"] != nil
            let kind: EffectStyle.Kind
            // Sketch's serialized blur type is authoritative. In particular,
            // type 0 is a layer blur even when the file also carries
            // distortion/depth fields; those fields must not upgrade a layer
            // blur into a backdrop/glass effect. Only use the glass-parameter
            // compatibility path when Sketch did not serialize a type.
            if numericBlurType == 3 || blurType?.contains("background") == true {
                // Sketch stores background/glass blur as numeric type 3.
                // It must not blur the layer's own children.
                kind = .backgroundBlur
            } else if numericBlurType == 1 || blurType?.contains("motion") == true {
                kind = .motionBlur
            } else if numericBlurType == 2 || blurType?.contains("zoom") == true {
                kind = .zoomBlur
            } else if numericBlurType == 0 || blurType != nil {
                kind = .layerBlur
            } else if isCustomGlass || hasGlassParameters {
                kind = .glass
            } else {
                kind = .layerBlur
            }
            return EffectStyle(
                kind: kind,
                enabled: true,
                color: .hex("#000000"),
                opacity: 1,
                blur: radius,
                brightness: doubleValue(blur, "brightness") ?? 1,
                saturation: doubleValue(blur, "saturation") ?? 1,
                distortion: doubleValue(blur, "distortion") ?? 0,
                depth: doubleValue(blur, "depth") ?? 0,
                chromaticAberration: doubleValue(blur, "chromaticAberrationMultiplier") ?? 0,
                hasSpecularHighlights: boolValue(blur, "hasSpecularHighlights") ?? false
            )
        }

        return outer + inner + blurEffects
    }

    private static func importExportSettings(_ layer: [String: Any]) -> [ExportSetting] {
        let exportOptions = dictValue(layer, "exportOptions") ?? dictValue(layer, "exportSettings")
        let formats = arrayValue(exportOptions, "exportFormats") ?? arrayValue(layer, "exportFormats") ?? []
        return formats.compactMap { rawFormat -> ExportSetting? in
            guard let format = rawFormat as? [String: Any] else { return nil }
            let type = stringValue(format, "fileFormat") ?? stringValue(format, "format") ?? "png"
            let scale = doubleValue(format, "scale") ?? exportScale(from: stringValue(format, "size"))
            return ExportSetting(
                scale: scale,
                format: ExportFormat(rawValue: type.lowercased()) ?? .png,
                suffix: stringValue(format, "suffix") ?? "",
                enabled: true
            )
        }
    }

    private static func exportScale(from value: String?) -> Double {
        guard let value else { return 1 }
        let numeric = value.filter { "0123456789.".contains($0) }
        return Double(numeric) ?? 1
    }

    private static func artboardBackgroundColor(_ layer: [String: Any]) -> String? {
        if let background = dictValue(layer, "backgroundColor"),
           let color = colorValue(from: background),
           let hex = hexString(from: color) {
            return hex
        }
        // A layer can be listed as an artboard in meta.json while retaining
        // its serialized `_class` as `group`. In that case `style.fills` is
        // the group's appearance, not the Artboard background property.
        // Promoting it here paints the entire canvas rectangle and destroys
        // the source compositing (SAS Preview is one such group). Only the
        // explicit Sketch `backgroundColor` field is an Artboard background.
        return nil
    }

    private static func hexString(from value: ColorValue) -> String? {
        switch value {
        case .hex(let hex):
            return hex
        case .rgba(let red, let green, let blue, _):
            let components = [red, green, blue].map { component in
                UInt8((min(max(component, 0), 1) * 255).rounded())
            }
            return String(format: "#%02X%02X%02X", components[0], components[1], components[2])
        }
    }

    private static func firstEnabledFill(in style: [String: Any]) -> [String: Any]? {
        guard let fills = arrayValue(style, "fills") else { return nil }
        return fills.compactMap { $0 as? [String: Any] }.first(where: isEnabled)
    }

    private static func documentName(from meta: [String: Any], fallback: String) -> String {
        if let app = stringValue(meta, "name"), !app.isEmpty {
            return app
        }
        if let created = dictValue(meta, "created"), let version = stringValue(created, "appVersion"), !version.isEmpty {
            return version
        }
        return fallback.isEmpty ? "Untitled" : fallback
    }

    private static func pageDescriptors(from meta: [String: Any]) -> [String: [String: Any]] {
        guard let raw = dictValue(meta, "pagesAndArtboards") else { return [:] }
        return raw.compactMapValues { $0 as? [String: Any] }
    }

    private static func artboardIDs(from pageDescriptor: [String: Any]?) -> Set<NodeID> {
        guard let pageDescriptor else { return [] }
        guard let rawArtboards = dictValue(pageDescriptor, "artboards") else { return [] }
        return Set(rawArtboards.keys.map { nodeID(from: $0) })
    }

    private static func pageFiles(
        in pagesDirectory: URL,
        documentObject: [String: Any]
    ) throws -> [URL] {
        let files = try FileManager.default.contentsOfDirectory(at: pagesDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "json" }
        let fallbackOrder = files.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard let pageReferences = arrayValue(documentObject, "pages") else {
            return fallbackOrder
        }

        let filesByReference = Dictionary(
            uniqueKeysWithValues: fallbackOrder.map { file in
                (file.deletingPathExtension().lastPathComponent.uppercased(), file)
            }
        )
        var orderedFiles: [URL] = []
        var usedReferences: Set<String> = []

        for pageReference in pageReferences {
            guard let reference = pageReference as? [String: Any],
                  let rawPath = stringValue(reference, "_ref") else {
                continue
            }
            let referenceName = URL(fileURLWithPath: rawPath)
                .deletingPathExtension()
                .lastPathComponent
                .uppercased()
            guard let file = filesByReference[referenceName],
                  usedReferences.insert(referenceName).inserted else {
                continue
            }
            orderedFiles.append(file)
        }

        // Preserve unreferenced page files instead of silently dropping data
        // from malformed or newer Sketch packages.
        orderedFiles.append(contentsOf: fallbackOrder.filter {
            !usedReferences.contains($0.deletingPathExtension().lastPathComponent.uppercased())
        })
        return orderedFiles
    }

    private static func locateSketchPackageRoot(in root: URL) -> URL? {
        let fileManager = FileManager.default
        let children = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let candidates = [root] + children
        if fileManager.fileExists(atPath: root.appendingPathComponent("meta.json").path) &&
            fileManager.fileExists(atPath: root.appendingPathComponent("document.json").path) &&
            fileManager.fileExists(atPath: root.appendingPathComponent("pages", isDirectory: true).path) {
            return root
        }
        for candidate in candidates where candidate.hasDirectoryPath {
            if fileManager.fileExists(atPath: candidate.appendingPathComponent("meta.json").path),
               fileManager.fileExists(atPath: candidate.appendingPathComponent("document.json").path),
               fileManager.fileExists(atPath: candidate.appendingPathComponent("pages", isDirectory: true).path) {
                return candidate
            }
        }
        return nil
    }

    private static func unarchiveSketchDocument(at url: URL) throws -> URL {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("larkdraw-sketch-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        do {
            try FileManager.default.unzipItem(
                at: url,
                to: tempRoot,
                symlinksValidWithin: tempRoot
            )
        } catch {
            try? FileManager.default.removeItem(at: tempRoot)
            throw ImportExportError.unableToReadArchive(url)
        }
        return tempRoot
    }

    private static func readJSONObject(from url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data, options: [])
        guard let dictionary = object as? [String: Any] else {
            throw ImportExportError.invalidSketchJSON(url)
        }
        return dictionary
    }

    private static func collectSymbolMasters(
        from value: Any,
        into masters: inout [String: [String: Any]]
    ) {
        if let dictionary = value as? [String: Any] {
            if normalizedClassName(dictionary) == "symbolmaster",
               let symbolID = stringValue(dictionary, "symbolID") {
                masters[symbolID] = dictionary
            }
            for child in dictionary.values {
                collectSymbolMasters(from: child, into: &masters)
            }
        } else if let array = value as? [Any] {
            for child in array {
                collectSymbolMasters(from: child, into: &masters)
            }
        }
    }

    private static func collectSymbolMastersFromLayers(
        _ page: [String: Any],
        into masters: inout [String: [String: Any]]
    ) {
        func visit(_ rawLayers: [Any]) {
            for rawLayer in rawLayers {
                guard let layer = rawLayer as? [String: Any] else { continue }
                if normalizedClassName(layer) == "symbolmaster",
                   let symbolID = stringValue(layer, "symbolID") {
                    masters[symbolID] = layer
                }
                if let children = arrayValue(layer, "layers") {
                    visit(children)
                }
            }
        }
        visit(arrayValue(page, "layers") ?? [])
    }

    private static func collectForeignSymbolMasters(
        from document: [String: Any],
        into masters: inout [String: [String: Any]],
        libraries: inout [String: String]
    ) {
        // MSImmutableForeignSymbol wraps the actual symbolMaster in the
        // symbolMaster field. Keep this explicit rather than treating every
        // dictionary with a symbolID as a master, since symbol instances also
        // carry symbolID values.
        for rawForeignSymbol in arrayValue(document, "foreignSymbols") ?? [] {
            guard let foreignSymbol = rawForeignSymbol as? [String: Any],
                  let master = dictValue(foreignSymbol, "symbolMaster") else {
                continue
            }
            if let symbolID = stringValue(master, "symbolID"),
               let libraryName = stringValue(foreignSymbol, "sourceLibraryName") {
                libraries[symbolID] = libraryName
            }
            collectSymbolMasters(from: master, into: &masters)
        }
    }

    private static func sharedStyles(from document: [String: Any]?) -> [String: [String: Any]] {
        guard let document else { return [:] }
        var styles: [String: [String: Any]] = [:]

        // Sketch stores styles created in the current document in these
        // dictionaries. Foreign styles are handled below as well; both forms
        // use the same sharedStyleID reference on layers.
        for key in ["layerStyles", "textStyles", "sharedLayerStyles", "sharedTextStyles"] {
            guard let localStyles = dictValue(document, key) else { continue }
            for (identifier, rawStyle) in localStyles {
                guard let style = rawStyle as? [String: Any] else { continue }
                let value = dictValue(style, "value") ?? style
                styles[identifier] = value
                if let objectID = stringValue(style, "do_objectID") {
                    styles[objectID] = value
                }
            }
        }

        for raw in arrayValue(document, "foreignLayerStyles") ?? [] {
            guard let foreign = raw as? [String: Any],
                  let shared = dictValue(foreign, "localSharedStyle"),
                  let identifier = stringValue(shared, "do_objectID") ?? stringValue(foreign, "remoteStyleID"),
                  let value = dictValue(shared, "value") else { continue }
            styles[identifier] = value
        }
        for raw in arrayValue(document, "foreignTextStyles") ?? [] {
            guard let foreign = raw as? [String: Any],
                  // Older and current Sketch writers both encode foreign text
                  // styles as shared styles. The payload key changed over time.
                  let shared = dictValue(foreign, "localSharedTextStyle")
                    ?? dictValue(foreign, "localSharedStyle"),
                  let identifier = stringValue(shared, "do_objectID") ?? stringValue(foreign, "remoteStyleID"),
                  let value = dictValue(shared, "value") else { continue }
            styles[identifier] = value
        }
        return styles
    }

    private static func sharedColorVariables(from document: [String: Any]?) -> [ColorVariable] {
        guard let document,
              let container = dictValue(document, "sharedSwatches"),
              let objects = arrayValue(container, "objects") else { return [] }
        return objects.compactMap { raw in
            guard let swatch = raw as? [String: Any],
                  let identifier = stringValue(swatch, "do_objectID"),
                  let name = stringValue(swatch, "name"),
                  let value = dictValue(swatch, "value"),
                  let color = colorValue(from: value) else { return nil }
            return ColorVariable(id: .init(rawValue: identifier), name: name, color: color)
        }
    }

    private static func applyingSharedStyle(
        to layer: [String: Any],
        sharedStyles: [String: [String: Any]]
    ) -> [String: Any] {
        let localStyle = dictValue(layer, "style")
        guard let reference = stringValue(layer, "sharedStyleID")
            ?? stringValue(localStyle, "sharedObjectID"),
              !sharedStyles.isEmpty else { return layer }
        let identifier = reference.split(separator: "[").first.map(String.init) ?? reference
        guard let sharedStyle = sharedStyles[reference] ?? sharedStyles[identifier] else { return layer }

        var result = layer
        result["style"] = mergedStyle(shared: sharedStyle, local: localStyle ?? [:])
        return result
    }

    /// Text styles contain nested encoded attributes. A shallow merge drops
    /// inherited font attributes whenever the instance only overrides one key.
    private static func mergedStyle(
        shared: [String: Any],
        local: [String: Any]
    ) -> [String: Any] {
        var result = shared
        for (key, localValue) in local {
            if let sharedValue = result[key] as? [String: Any],
               let localDictionary = localValue as? [String: Any] {
                result[key] = mergedStyle(shared: sharedValue, local: localDictionary)
            } else {
                result[key] = localValue
            }
        }
        return result
    }

    private static func importSymbolOverrides(from instance: [String: Any]) -> [SymbolOverrideData] {
        guard let rawOverrides = arrayValue(instance, "overrideValues") else { return [] }
        return rawOverrides.compactMap { rawOverride in
            guard let override = rawOverride as? [String: Any],
                  let overrideName = stringValue(override, "overrideName"),
                  let value = override["value"] else {
                return nil
            }
            return SymbolOverrideData(
                overrideName: overrideName,
                valueDescription: overrideValueDescription(value)
            )
        }
    }

    private static func overrideValueDescription(_ value: Any) -> String {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        guard JSONSerialization.isValidJSONObject(value) else { return String(describing: value) }
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
              let description = String(data: data, encoding: .utf8) else {
            return String(describing: value)
        }
        return description
    }

    private static func applyingSymbolOverrides(
        to master: [String: Any],
        from instance: [String: Any]
    ) -> [String: Any] {
        guard let rawOverrides = arrayValue(instance, "overrideValues") else {
            return master
        }

        var resolved = master
        for rawOverride in rawOverrides {
            guard let override = rawOverride as? [String: Any],
                  let overrideName = stringValue(override, "overrideName"),
                  let value = override["value"] else {
                continue
            }
            var path = overrideName.split(separator: "/").map(String.init)
            guard !path.isEmpty else { continue }
            let property = path.last?.split(separator: "_").last.map(String.init) ?? ""
            guard !property.isEmpty else { continue }
            if path.count == 1 {
                let components = path[0].split(separator: "_", maxSplits: 1).map(String.init)
                guard components.count == 2 else { continue }
                path[0] = components[0]
            }
            let targetID = path[0]
            _ = updateSymbolLayer(
                &resolved,
                targetID: targetID,
                property: property,
                value: value,
                path: path
            )
            // An unresolved string override normally targets a text layer in a
            // nested symbol. Do not write it into the first text layer: that
            // changes an unrelated label when the nested symbol is expanded
            // separately (for example, the hidden shortcut in a submenu row).
            // Sketch's override path is authoritative; unresolved targets are
            // intentionally left for the nested symbol instance to resolve.
        }
        return resolved
    }

    @discardableResult
    private static func updateSymbolLayer(
        _ value: inout [String: Any],
        targetID: String,
        property: String,
        value overrideValue: Any,
        path: [String]
    ) -> Bool {
        if stringValue(value, "do_objectID") == targetID
            || stringValue(value, "objectID") == targetID {
            if normalizedClassName(value) == "symbolinstance", path.count > 1 {
                var nestedOverrides = arrayValue(value, "overrideValues") ?? []
                nestedOverrides.append([
                    "_class": "overrideValue",
                    "overrideName": path.dropFirst().joined(separator: "/"),
                    "value": overrideValue
                ])
                value["overrideValues"] = nestedOverrides
            } else {
                applySymbolProperty(&value, property: property, value: overrideValue)
            }
            return true
        }

        for key in Array(value.keys) {
            guard var child = value[key] else { continue }
            if var childDictionary = child as? [String: Any] {
                if updateSymbolLayer(
                    &childDictionary,
                    targetID: targetID,
                    property: property,
                    value: overrideValue,
                    path: path
                ) {
                    child = childDictionary
                    value[key] = child
                    return true
                }
                child = childDictionary
                value[key] = child
            } else if var childArray = child as? [Any] {
                for index in childArray.indices {
                    guard var childDictionary = childArray[index] as? [String: Any] else { continue }
                    if updateSymbolLayer(
                        &childDictionary,
                        targetID: targetID,
                        property: property,
                        value: overrideValue,
                        path: path
                    ) {
                        childArray[index] = childDictionary
                        value[key] = childArray
                        return true
                    }
                    childArray[index] = childDictionary
                }
                value[key] = childArray
            }
        }
        return false
    }

    private static func applySymbolProperty(
        _ layer: inout [String: Any],
        property: String,
        value: Any
    ) {
        switch property {
        case "image":
            updateImageFillOverride(&layer, value: value)
        case "stringValue":
            if let string = value as? String {
                layer["text"] = string
                var attributedString = dictValue(layer, "attributedString") ?? [:]
                attributedString["string"] = string
                layer["attributedString"] = attributedString
                // glyphBounds is derived from the serialized text string. A
                // symbol string override invalidates the master's cached
                // glyph geometry; retaining it would position the replacement
                // text using the master's old glyph metrics.
                layer.removeValue(forKey: "glyphBounds")
            }
        case "isVisible":
            layer[property] = boolValue(value) ?? true
        default:
            if layer[property] != nil {
                layer[property] = value
            } else {
                updateNestedSymbolProperty(&layer, property: property, value: value)
            }
        }
    }

    private static func updateImageFillOverride(
        _ value: inout [String: Any],
        value overrideValue: Any
    ) {
        if var style = value["style"] as? [String: Any] {
            updateImageFillOverride(in: &style, value: overrideValue)
            value["style"] = style
        }
        if var fills = value["fills"] as? [[String: Any]] {
            for index in fills.indices {
                if fills[index]["image"] != nil {
                    fills[index]["image"] = overrideValue
                }
                updateImageFillOverride(in: &fills[index], value: overrideValue)
            }
            value["fills"] = fills
        } else if var fills = value["fills"] as? [Any] {
            for index in fills.indices {
                guard var fill = fills[index] as? [String: Any] else { continue }
                if fill["image"] != nil {
                    fill["image"] = overrideValue
                }
                updateImageFillOverride(in: &fill, value: overrideValue)
                fills[index] = fill
            }
            value["fills"] = fills
        }
        for key in Array(value.keys) where key != "style" && key != "fills" {
            guard var child = value[key] as? [String: Any] else { continue }
            updateImageFillOverride(in: &child, value: overrideValue)
            value[key] = child
        }
    }

    private static func updateImageFillOverride(
        in value: inout [String: Any],
        value overrideValue: Any
    ) {
        if var style = value["style"] as? [String: Any] {
            updateImageFillOverride(in: &style, value: overrideValue)
            value["style"] = style
        }
        if var fills = value["fills"] as? [[String: Any]] {
            for index in fills.indices {
                if fills[index]["image"] != nil {
                    fills[index]["image"] = overrideValue
                }
                updateImageFillOverride(in: &fills[index], value: overrideValue)
            }
            value["fills"] = fills
        }
    }

    private static func updateNestedSymbolProperty(
        _ value: inout [String: Any],
        property: String,
        value overrideValue: Any
    ) {
        for key in Array(value.keys) {
            guard var child = value[key] else { continue }
            if var childDictionary = child as? [String: Any] {
                if childDictionary[property] != nil {
                    childDictionary[property] = overrideValue
                } else {
                    updateNestedSymbolProperty(
                        &childDictionary,
                        property: property,
                        value: overrideValue
                    )
                }
                child = childDictionary
                value[key] = child
            } else if var childArray = child as? [Any] {
                for index in childArray.indices {
                    guard var childDictionary = childArray[index] as? [String: Any] else { continue }
                    updateNestedSymbolProperty(
                        &childDictionary,
                        property: property,
                        value: overrideValue
                    )
                    childArray[index] = childDictionary
                }
                value[key] = childArray
            }
        }
    }

    private static func normalizedClassName(_ layer: [String: Any]) -> String {
        stringValue(layer, "_class")?.lowercased() ?? stringValue(layer, "class")?.lowercased() ?? "group"
    }

    private static func defaultLayerName(for className: String) -> String {
        switch className.lowercased() {
        case "artboard", "frame":
            return "Artboard"
        case "section":
            return "Section"
        case "slice":
            return "Slice"
        case "text":
            return "Text"
        case "bitmap", "image":
            return "Image"
        default:
            return "Layer"
        }
    }

    private static func transformValue(from layer: [String: Any]) -> Transform2D {
        let rotation = doubleValue(layer, "rotation") ?? 0
        let scale = doubleValue(layer, "scale") ?? 1
        let scaleX: Double = scale * (boolValue(layer, "isFlippedHorizontal") == true ? -1 : 1)
        let scaleY: Double = scale * (boolValue(layer, "isFlippedVertical") == true ? -1 : 1)
        return Transform2D(rotation: rotation, scale: .init(width: scaleX, height: scaleY))
    }

    private static func strokePosition(
        from value: String?,
        numericValue: Int? = nil
    ) -> StrokeStyle.StrokePosition {
        switch value?.lowercased() {
        case "inside":
            return .inside
        case "outside":
            return .outside
        default:
            // Sketch's MSImmutableBorderPosition uses 0=center,
            // 1=inside, 2=outside.
            switch numericValue {
            case 1: return .inside
            case 2: return .outside
            default: return .center
            }
        }
    }

    private static func strokeLineCap(from value: String?) -> StrokeStyle.StrokeLineCap? {
        switch value?.lowercased() {
        case "round":
            return .round
        case "projecting", "square":
            return .square
        case "butt":
            return .butt
        default:
            return nil
        }
    }

    private static func strokeLineCap(from value: Int?) -> StrokeStyle.StrokeLineCap? {
        switch value {
        case 1:
            return .round
        case 2:
            return .square
        case 0:
            return .butt
        default:
            return nil
        }
    }

    private static func strokeLineJoin(from value: String?) -> StrokeStyle.StrokeLineJoin? {
        switch value?.lowercased() {
        case "round":
            return .round
        case "bevel":
            return .bevel
        case "miter":
            return .miter
        default:
            return nil
        }
    }

    private static func strokeLineJoin(from value: Int?) -> StrokeStyle.StrokeLineJoin? {
        switch value {
        case 1:
            return .round
        case 2:
            return .bevel
        case 0:
            return .miter
        default:
            return nil
        }
    }

    private static func arrowhead(from value: String?) -> StrokeStyle.StrokeArrowheadStyle? {
        switch value?.lowercased() {
        case "openarrow":
            return .openArrow
        case "filledarrow":
            return .filledArrow
        case "line":
            return .line
        case "opencircle":
            return .openCircle
        case "filledcircle":
            return .filledCircle
        case "opensquare":
            return .openSquare
        case "filledsquare":
            return .filledSquare
        default:
            return nil
        }
    }

    private static func arrowhead(from value: Int?) -> StrokeStyle.StrokeArrowheadStyle? {
        switch value {
        case 1:
            return .openArrow
        case 2:
            return .filledArrow
        case 3:
            return .line
        case 4:
            return .openCircle
        case 5:
            return .filledCircle
        case 6:
            return .openSquare
        case 7:
            return .filledSquare
        case 0:
            return StrokeStyle.StrokeArrowheadStyle.none
        default:
            return nil
        }
    }

    private static func preferredArrowhead(_ values: StrokeStyle.StrokeArrowheadStyle?...) -> StrokeStyle.StrokeArrowheadStyle? {
        for value in values {
            guard let value else { continue }
            if value != .none {
                return value
            }
        }
        return values.compactMap { $0 }.first
    }

    private static func preferredStrokeLineCap(_ values: StrokeStyle.StrokeLineCap?...) -> StrokeStyle.StrokeLineCap? {
        values.compactMap { $0 }.first
    }

    private static func preferredStrokeLineJoin(_ values: StrokeStyle.StrokeLineJoin?...) -> StrokeStyle.StrokeLineJoin? {
        values.compactMap { $0 }.first
    }

    private static func colorValue(from dict: [String: Any]) -> ColorValue? {
        if let nsColor = dictValue(dict, "NSColor"), let color = colorValue(from: nsColor) {
            return color
        }
        // Text colors in newer Sketch archives are stored as an
        // NSKeyedArchiver payload under `_archive`, rather than as inline
        // red/green/blue keys. Decode the documented NSRGB/NSWhite payload
        // instead of falling back to the renderer's default black.
        if let archived = archivedColorValue(from: dict) {
            return archived
        }
        if let string = colorValueString(from: dict) {
            return .hex(string)
        }
        if let red = doubleValue(dict, "red"),
           let green = doubleValue(dict, "green"),
           let blue = doubleValue(dict, "blue") {
            return .rgba(red, green, blue, doubleValue(dict, "alpha") ?? 1)
        }
        if let nested = dictValue(dict, "color") {
            return colorValue(from: nested)
        }
        return nil
    }

    /// Sketch serializes a paint's opacity in the color alpha channel. The
    /// editor model carries that value separately as `FillStyle.opacity` so
    /// it can be edited in the inspector. Keep the RGB components here and
    /// remove alpha after `importFillStyles` has transferred it to opacity;
    /// otherwise Metal would multiply the same alpha twice.
    private static func opaquePaintColor(from dict: [String: Any]) -> ColorValue? {
        guard let color = colorValue(from: dict) else { return nil }
        switch color {
        case let .rgba(red, green, blue, _):
            return .rgba(red, green, blue, 1)
        case .hex:
            return color
        }
    }

    private static func archivedColorValue(from dict: [String: Any]) -> ColorValue? {
        guard let encoded = stringValue(dict, "_archive"),
              let data = Data(base64Encoded: encoded),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let root = plist as? [String: Any],
              let objects = root["$objects"] as? [Any],
              let color = objects.compactMap({ $0 as? [String: Any] }).first(where: {
                  $0["NSRGB"] != nil || $0["NSWhite"] != nil
              }) else {
            return nil
        }
        if let components = archivedColorComponents(color["NSRGB"]), components.count >= 3 {
            return .rgba(
                components[0],
                components[1],
                components[2],
                components.count > 3 ? components[3] : 1
            )
        }
        if let components = archivedColorComponents(color["NSWhite"]),
           let level = components.first {
            return .rgba(level, level, level, components.count > 1 ? components[1] : 1)
        }
        return nil
    }

    /// NSColor archives have appeared as ASCII component strings and as
    /// NSData containing native CGFloat values. Accept both documented
    /// representations; otherwise an archived text color silently becomes
    /// the renderer's black fallback.
    private static func archivedColorComponents(_ value: Any?) -> [Double]? {
        if let values = value as? [NSNumber] {
            return values.map(\.doubleValue)
        }
        if let value = value as? String {
            let components = value.split { $0 == " " || $0 == "\0" }.compactMap { Double($0) }
            return components.isEmpty ? nil : components
        }
        guard let data = value as? Data else { return nil }
        if let string = String(data: data, encoding: .utf8) {
            let components = string.split { $0 == " " || $0 == "\0" }.compactMap { Double($0) }
            if !components.isEmpty { return components }
        }

        func finiteNormalized(_ values: [Double]) -> [Double]? {
            values.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 } ? values : nil
        }
        if data.count % MemoryLayout<Double>.size == 0 {
            let values = data.withUnsafeBytes { rawBuffer in
                stride(from: 0, to: rawBuffer.count, by: MemoryLayout<Double>.size).map {
                    rawBuffer.loadUnaligned(fromByteOffset: $0, as: Double.self)
                }
            }
            if let values = finiteNormalized(values), !values.isEmpty { return values }
        }
        if data.count % MemoryLayout<Float>.size == 0 {
            let values = data.withUnsafeBytes { rawBuffer in
                stride(from: 0, to: rawBuffer.count, by: MemoryLayout<Float>.size).map {
                    Double(rawBuffer.loadUnaligned(fromByteOffset: $0, as: Float.self))
                }
            }
            if let values = finiteNormalized(values), !values.isEmpty { return values }
        }
        return nil
    }

    /// Sketch stores effect opacity in the color alpha channel. Keep color
    /// and opacity separate in EditorCore so the inspector and Metal both
    /// receive the same values that Sketch exposes. A default opacity must
    /// never turn a serialized alpha into the unrelated 25% fallback.
    private static func effectAppearance(from effect: [String: Any]) -> (color: ColorValue, opacity: Double) {
        let contextOpacity = dictValue(effect, "contextSettings").flatMap(opacityValue) ?? 1
        let explicitOpacity = opacityValue(effect)
        if let components = colorComponents(from: effect) {
            let opacity = (explicitOpacity ?? components.alpha) * contextOpacity
            return (
                .rgba(components.red, components.green, components.blue, 1),
                min(max(opacity, 0), 1)
            )
        }
        return (colorValue(from: effect) ?? .hex("#000000"), min(max((explicitOpacity ?? 1) * contextOpacity, 0), 1))
    }

    private static func colorVariableID(from dict: [String: Any]?, allowed: Set<String>) -> ColorVariableID? {
        guard let identifier = stringValue(dict, "swatchID"), allowed.contains(identifier) else { return nil }
        return ColorVariableID(rawValue: identifier)
    }

    private static func textColorDictionary(from layer: [String: Any]) -> [String: Any]? {
        let style = dictValue(layer, "style")
        let textStyle = dictValue(style, "textStyle")
        let encoded = dictValue(textStyle, "encodedAttributes")
        if let color = dictValue(encoded, "MSAttributedStringColorAttribute") { return color }
        if let color = dictValue(encoded, "NSColor") { return color }
        if let attributedString = dictValue(layer, "attributedString"),
           let attributes = arrayValue(attributedString, "attributes")?.first as? [String: Any],
           let nested = dictValue(attributes, "attributes") {
            return dictValue(nested, "MSAttributedStringColorAttribute")
        }
        return nil
    }

    private static func colorsMatch(_ lhs: [String: Any], _ rhs: [String: Any]) -> Bool {
        guard let left = colorComponents(from: lhs), let right = colorComponents(from: rhs) else {
            return false
        }
        return abs(left.red - right.red) < 0.0001
            && abs(left.green - right.green) < 0.0001
            && abs(left.blue - right.blue) < 0.0001
            && abs(left.alpha - right.alpha) < 0.0001
    }

    private static func colorComponents(from value: [String: Any]) -> (red: Double, green: Double, blue: Double, alpha: Double)? {
        if let color = dictValue(value, "color") {
            return colorComponents(from: color)
        }
        guard let red = doubleValue(value, "red"),
              let green = doubleValue(value, "green"),
              let blue = doubleValue(value, "blue") else {
            return nil
        }
        return (red, green, blue, doubleValue(value, "alpha") ?? 1)
    }

    private static func classDefaultFillColor(_ className: String) -> String? {
        switch className.lowercased() {
        case "line", "arrow", "group", "shapegroup", "symbolmaster":
            // Containers do not acquire a paint from their bounds. A fill is
            // valid only when Sketch serializes it explicitly in `style`.
            // Supplying the generic white default here turns multi-path
            // groups into white rectangles during Metal rendering.
            return nil
        default:
            return "#FFFFFF"
        }
    }

    private static func colorValueString(from dict: [String: Any]?) -> String? {
        guard let dict else { return nil }
        if let string = dict["hex"] as? String {
            return string.hasPrefix("#") ? string : "#\(string)"
        }
        if let string = dict["color"] as? String {
            return string.hasPrefix("#") ? string : "#\(string)"
        }
        return nil
    }

    private static func opacityValue(_ dict: [String: Any]) -> Double? {
        doubleValue(dict, "alpha") ?? doubleValue(dict, "opacity")
    }

    private static func paintOpacityValue(from dict: [String: Any]) -> Double? {
        opacityValue(dict) ?? dictValue(dict, "color").flatMap(opacityValue)
    }

    private static func dictValue(_ object: [String: Any]?, _ key: String) -> [String: Any]? {
        object?[key] as? [String: Any]
    }

    private static func firstNestedDictionary(in object: [String: Any]?, matching predicate: ([String: Any]) -> Bool) -> [String: Any]? {
        guard let object else { return nil }
        if predicate(object) {
            return object
        }
        for value in object.values {
            if let nested = value as? [String: Any] {
                if let match = firstNestedDictionary(in: nested, matching: predicate) {
                    return match
                }
            } else if let nestedArray = value as? [Any] {
                for item in nestedArray {
                    if let nested = item as? [String: Any],
                       let match = firstNestedDictionary(in: nested, matching: predicate) {
                        return match
                    }
                }
            }
        }
        return nil
    }

    private static func arrayValue(_ object: [String: Any]?, _ key: String) -> [Any]? {
        object?[key] as? [Any]
    }

    private static func stringValue(_ object: [String: Any]?, _ key: String) -> String? {
        object?[key] as? String
    }

    private static func boolValue(_ object: [String: Any]?, _ key: String) -> Bool? {
        guard let value = object?[key] else { return nil }
        return boolValue(value)
    }

    /// Sketch changed this spelling between archive generations. Prefer the
    /// explicit modern spelling while preserving legacy documents.
    private static func isEnabled(_ object: [String: Any]) -> Bool {
        boolValue(object, "isEnabled") ?? boolValue(object, "enabled") ?? true
    }

    private static func boolValue(_ value: Any) -> Bool? {
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String {
            switch string.lowercased() {
            case "true", "yes", "1":
                return true
            case "false", "no", "0":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    private static func nodeID(from string: String?) -> NodeID {
        guard let string else { return .init() }
        let normalized = string
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "{", with: "")
            .replacingOccurrences(of: "}", with: "")
            .uppercased()
        if let uuid = UUID(uuidString: normalized) {
            return NodeID(rawValue: uuid)
        }
        return .init()
    }

    private static func pointBool(_ object: [String: Any]?, _ key: String) -> Bool? {
        boolValue(object, key)
    }

    private static func doubleValue(_ object: [String: Any]?, _ key: String) -> Double? {
        guard let value = object?[key] else { return nil }
        if let double = value as? Double { return double }
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    private static func intValue(_ object: [String: Any]?, _ key: String) -> Int? {
        guard let value = object?[key] else { return nil }
        if let int = value as? Int { return int }
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String { return Int(string) }
        return nil
    }

    private static func pointValue(_ object: [String: Any]?, _ key: String) -> Point2D? {
        guard let value = object?[key] else { return nil }
        if let dict = value as? [String: Any] {
            return Point2D(x: doubleValue(dict, "x") ?? 0, y: doubleValue(dict, "y") ?? 0)
        }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: CharacterSet(charactersIn: "{} "))
            let components = trimmed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if components.count == 2, let x = Double(components[0]), let y = Double(components[1]) {
                return Point2D(x: x, y: y)
            }
        }
        return nil
    }

    private static func rectValue(_ object: [String: Any]?, _ key: String) -> SketchRect? {
        guard let value = object?[key] as? [String: Any] else { return nil }
        return SketchRect(
            x: doubleValue(value, "x") ?? 0,
            y: doubleValue(value, "y") ?? 0,
            width: doubleValue(value, "width") ?? 0,
            height: doubleValue(value, "height") ?? 0
        )
    }
}

private struct SketchRect {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var rect: Rect2D {
        Rect2D(origin: .init(x: x, y: y), size: .init(width: width, height: height))
    }
}

private extension [PathPoint] {
    func normalizedPath(isClosed: Bool, intent: PathData.PathIntent, polygonSides: Int = 6, corners: PathCornerData? = nil) -> PathData {
        PathData(
            contours: [PathContour(points: self)],
            isClosed: isClosed,
            intent: intent,
            polygonSides: polygonSides,
            corners: corners
        )
    }
}
