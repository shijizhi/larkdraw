import ComponentLibrary
import EditorCore
import Foundation

public enum ComponentLibraryImporter {
    /// Imports the reusable Symbol Masters from a local Sketch document into
    /// the neutral LarkDraw library format. The original Sketch document is
    /// still imported separately when the user wants the full canvas.
    public static func importSketchLibrary(from url: URL) throws -> ComponentLibrary {
        let imported = try SketchDocumentImporter.importDocument(from: url)
        let nodes = imported.document.pages.flatMap { allNodes(in: $0.rootLayers) }
        let overridesBySymbolID = symbolOverrides(in: nodes)
        let components = imported.document.pages
            .flatMap { allNodes(in: $0.rootLayers) }
            .compactMap { node in
                let sourceKey = symbolID(of: node)
                return componentDefinition(
                    from: node,
                    properties: sourceKey.flatMap { overridesBySymbolID[$0] } ?? []
                )
            }

        let sourceURL = url.standardizedFileURL
        let libraryID = "sketch:\(sourceURL.path)"
        return ComponentLibrary(
            id: libraryID,
            name: imported.document.metadata.name,
            source: ComponentLibrarySource(
                format: .sketch,
                location: sourceURL
            ),
            components: uniqueComponents(components),
            colorVariables: imported.document.documentSettings.colorVariables
        )
    }

    private static func allNodes(in nodes: [DesignNode]) -> [DesignNode] {
        nodes.flatMap { node in
            [node] + allNodes(in: node.children)
        }
    }

    private static func componentDefinition(
        from node: DesignNode,
        properties: [ComponentPropertyDefinition]
    ) -> ComponentDefinition? {
        guard case let .group(group) = node.nodePayload,
              group.isSymbolMaster,
              let sourceKey = group.symbolMasterID else {
            return nil
        }
        return ComponentDefinition(
            id: "sketch:\(sourceKey)",
            sourceKey: sourceKey,
            name: node.name,
            root: node,
            properties: properties
        )
    }

    private static func symbolID(of node: DesignNode) -> String? {
        guard case .group(let group) = node.nodePayload, group.isSymbolMaster else { return nil }
        return group.symbolMasterID
    }

    private static func symbolOverrides(
        in nodes: [DesignNode]
    ) -> [String: [ComponentPropertyDefinition]] {
        let masters = Dictionary(
            nodes.compactMap { node -> (String, DesignNode)? in
                guard let id = symbolID(of: node) else { return nil }
                return (id, node)
            },
            uniquingKeysWith: { first, _ in first }
        )
        var collected: [String: [String: ComponentPropertyDefinition]] = [:]
        for node in nodes {
            if case .symbolInstance(let symbol) = node.nodePayload {
                for override in symbol.overrides {
                    guard let binding = overrideBinding(override) else { continue }
                    var resolvedBinding = binding
                    if let master = masters[symbol.symbolID],
                       let targetNodeID = binding.targetNodeID {
                        resolvedBinding.defaultValue = defaultValue(
                            for: targetNodeID,
                            type: binding.type,
                            in: master
                        )
                    }
                    collected[symbol.symbolID, default: [:]][binding.name] = resolvedBinding
                }
            }
        }
        return collected.mapValues { $0.values.sorted { $0.name < $1.name } }
    }

    private static func defaultValue(
        for targetNodeID: NodeID,
        type: ComponentPropertyType,
        in root: DesignNode
    ) -> String? {
        guard let target = allNodes(in: [root]).first(where: { $0.id == targetNodeID }) else { return nil }
        switch type {
        case .boolean:
            return target.visibility ? "true" : "false"
        case .text:
            if case .text(let text) = target.nodePayload { return text.content }
            return nil
        case .instanceSwap, .variant, .slot:
            return nil
        }
    }

    /// Sketch uses `layerID_property` (and nested slash paths) for an
    /// override. The first path component is the authoritative source layer
    /// ID. Only UUID-backed IDs become editable bindings; unresolved values
    /// remain represented by the normal instance override record.
    private static func overrideBinding(
        _ override: SymbolOverrideData
    ) -> ComponentPropertyDefinition? {
        let path = override.overrideName.split(separator: "/").map(String.init)
        guard let first = path.first else { return nil }
        let pieces = first.split(separator: "_", maxSplits: 1).map(String.init)
        guard pieces.count == 2,
              let targetUUID = UUID(uuidString: pieces[0]) else { return nil }
        let propertyName = override.overrideName
        let value = override.valueDescription
        let type: ComponentPropertyType = {
            switch pieces[1] {
            case "isVisible", "visible", "enabled": return .boolean
            case "symbolID", "symbolId", "instanceSwap": return .instanceSwap
            default: return .text
            }
        }()
        return ComponentPropertyDefinition(
            name: propertyName,
            type: type,
            defaultValue: value,
            targetNodeID: NodeID(rawValue: targetUUID)
        )
    }

    private static func uniqueComponents(_ components: [ComponentDefinition]) -> [ComponentDefinition] {
        var seen = Set<String>()
        return components.filter { seen.insert($0.sourceKey).inserted }
    }
}
