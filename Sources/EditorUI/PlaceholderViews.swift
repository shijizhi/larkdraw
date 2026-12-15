import AppKit
import CoreText
import EditorCore
import EditorCommands
import EditorInteraction
import ComponentLibrary
import SwiftUI
import UniformTypeIdentifiers

func localizedEditorString(_ key: String) -> String {
    NSLocalizedString(key, bundle: .module, comment: "Editor interface")
}

func localizedEditorFormat(_ key: String, _ value: CVarArg) -> String {
    String.localizedStringWithFormat(
        NSLocalizedString(key, bundle: .module, comment: "Editor interface"),
        value
    )
}

func editorLabel(_ title: String, systemImage: String) -> some View {
    Label {
        Text(verbatim: localizedEditorString(title))
    } icon: {
        Image(systemName: systemImage)
    }
}

func editorButton(_ title: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(verbatim: localizedEditorString(title))
    }
}

func editorToggle(_ title: String, isOn: Binding<Bool>) -> some View {
    Toggle(isOn: isOn) {
        Text(verbatim: localizedEditorString(title))
    }
}

func editorTextField(
    _ title: String,
    text: Binding<String>,
    onCommit: @escaping () -> Void = {}
) -> some View {
    TextField(text: text) {
        Text(verbatim: localizedEditorString(title))
    }
    .onSubmit(onCommit)
}

func editorPicker<SelectionValue: Hashable, Content: View>(
    _ title: String,
    selection: Binding<SelectionValue>,
    @ViewBuilder content: () -> Content
) -> some View {
    Picker(selection: selection, label: Text(verbatim: localizedEditorString(title)), content: content)
}

struct SketchBlendModeOption: Identifiable {
    let value: String
    let label: String
    let group: String

    var id: String { value }
}

let sketchBlendModeOptions: [SketchBlendModeOption] = [
    .init(value: "normal", label: localizedEditorString("正常"), group: localizedEditorString("正常")),
    .init(value: "darken", label: localizedEditorString("变暗"), group: localizedEditorString("变暗")),
    .init(value: "multiply", label: localizedEditorString("正片叠底"), group: localizedEditorString("变暗")),
    .init(value: "colorBurn", label: localizedEditorString("颜色加深"), group: localizedEditorString("变暗")),
    .init(value: "plusDarker", label: localizedEditorString("加暗"), group: localizedEditorString("变暗")),
    .init(value: "lighten", label: localizedEditorString("变亮"), group: localizedEditorString("变亮")),
    .init(value: "screen", label: localizedEditorString("滤色"), group: localizedEditorString("变亮")),
    .init(value: "colorDodge", label: localizedEditorString("颜色减淡"), group: localizedEditorString("变亮")),
    .init(value: "plusLighter", label: localizedEditorString("加亮"), group: localizedEditorString("变亮")),
    .init(value: "overlay", label: localizedEditorString("叠加"), group: localizedEditorString("对比度")),
    .init(value: "softLight", label: localizedEditorString("柔光"), group: localizedEditorString("对比度")),
    .init(value: "hardLight", label: localizedEditorString("强光"), group: localizedEditorString("对比度")),
    .init(value: "difference", label: localizedEditorString("差集"), group: localizedEditorString("比较")),
    .init(value: "exclusion", label: localizedEditorString("排除"), group: localizedEditorString("比较")),
    .init(value: "hue", label: localizedEditorString("色相"), group: localizedEditorString("颜色")),
    .init(value: "saturation", label: localizedEditorString("饱和度"), group: localizedEditorString("颜色")),
    .init(value: "color", label: localizedEditorString("颜色"), group: localizedEditorString("颜色")),
    .init(value: "luminosity", label: localizedEditorString("明度"), group: localizedEditorString("颜色"))
]

public struct LayerPanelView: View {
    @ObservedObject public var session: CanvasEditorSession
    @State private var editingPageID: NodeID?
    @State private var pageNameDraft: String = ""
    @State private var searchQuery: String = ""
    // Empty means all nodes are expanded by default.
    @State private var collapsedNodeIDs: Set<NodeID> = []
    // SwiftUI delivers the selected-page change before the onChange callback
    // that refreshes the collapse state. Keep large child lists collapsed
    // during that transient state so they are never materialized once using
    // the previous page's expansion state.
    @State private var collapsedStatePageID: NodeID?
    @State private var layerDropTarget: LayerDropTarget?
    @State private var draggedLayerID: NodeID?

    private let sidebarContentWidth: CGFloat = 280

    public init(session: CanvasEditorSession) {
        self.session = session
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            pageSwitcher
            Divider()
            layersSection
            Spacer(minLength: 0)
            searchBar
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(session.dispatcher.documentDidChange) { _ in
            // A successful layer move publishes a document change while the
            // drop delegate may still hold the old insertion marker.
            layerDropTarget = nil
            draggedLayerID = nil
        }
    }

    /*
    private var documentHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text("Document")
                    .font(.headline)
                Text(workspace.selectedDocument?.name ?? session.document.metadata.name)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Button {
                workspace.createDocument()
            } label: {
                Image(systemName: "plus")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help("Add document")
        }
        .padding(.vertical, 2)
    }

    private var documentList: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(workspace.documents) { document in
                documentRow(document)
            }
        }
    }

    private func documentRow(_ document: WorkspaceDocument) -> some View {
        let isSelected = workspace.selectedDocumentID == document.id

        return HStack(spacing: 8) {
            Button {
                workspace.selectDocument(document.id)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "doc")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .frame(width: 16, height: 16)

                    Text(verbatim: document.name)
                        .lineLimit(1)

                    Spacer(minLength: 0)

                    if isSelected {
                        Image(systemName: "checkmark")
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 5)
                .padding(.horizontal, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9)
                        .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
                )
            }
            .buttonStyle(.plain)

            Button(role: .destructive) {
                workspace.deleteDocument(document.id)
            } label: {
                Image(systemName: "trash")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help("Delete document")
        }
    }

    }
    */

    private var pageSwitcher: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Pages")
                    .font(.callout.weight(.semibold))
                Spacer()
                Button {
                    createPage()
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .help("Add page")
            }

            VStack(alignment: .leading, spacing: 2) {
                let pages = session.document.pages
                ForEach(pages, id: \.id) { page in
                    pageRow(page)
                }
            }
        }
    }

    private func pageRow(_ page: DesignPage) -> some View {
        let isSelected = session.selectedPageID == page.id
        let isEditing = editingPageID == page.id

        return HStack(spacing: 8) {
            if isEditing {
                pageIcon(isSelected: isSelected)

                TextField("Page name", text: $pageNameDraft, onCommit: {
                    commitPageRename(page)
                })
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Button(action: { session.selectPage(page.id) }) {
                    HStack(spacing: 8) {
                        pageIcon(isSelected: isSelected)

                        Text(verbatim: page.name)
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }

        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            guard editingPageID == nil else { return }
            editingPageID = page.id
            pageNameDraft = page.name
        }
        .contextMenu {
            Button {
                editingPageID = page.id
                pageNameDraft = page.name
            } label: {
                editorLabel("重命名", systemImage: "pencil")
            }

            Button(role: .destructive) {
                session.deletePage(page.id)
            } label: {
                editorLabel("删除", systemImage: "trash")
            }
            .disabled(session.document.pages.count <= 1)
        }
    }

    private func pageIcon(isSelected: Bool) -> some View {
        Group {
            if let image = EditorUIResources.image(named: "sticky-note") {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "doc")
            }
        }
        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
        .frame(width: 16, height: 16)
    }

    private func commitPageRename(_ page: DesignPage) {
        let trimmed = pageNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            editingPageID = nil
            pageNameDraft = ""
            return
        }
        session.renamePage(page.id, to: trimmed)
        editingPageID = nil
        pageNameDraft = ""
    }

    private func createPage() {
        do {
            let page = DesignPage(name: "Page \(session.document.pages.count + 1)")
            let preset = session.selectedArtboardPreset ?? ArtboardPreset(section: "Paper", name: "A5", size: .init(width: 595, height: 842))
            let artboard = DesignNode(
                name: preset.name,
                bounds: Rect2D(origin: .init(x: 120, y: 120), size: preset.size),
                strokes: [.defaultArtboardBorder],
                nodePayload: .artboard(.init(backgroundColor: "#FFFFFF"))
            )
            try session.dispatcher.execute(
                [
                    CreatePageCommand(page: page),
                    CreateNodeCommand(pageID: page.id, node: artboard)
                ],
                transactionName: "Create Page"
            )
            session.selectPage(page.id)
            session.setTool(.select)
        } catch {
            print("Failed to create page: \(error)")
        }
    }

    private var layersSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Layers")
                    .font(.callout.weight(.semibold))
            }

            // Keep the full tree inspectable; deep nesting scrolls horizontally
            // instead of being clipped by the sidebar width.
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                    if let page = selectedPage, collapsedStatePageID == page.id {
                        let entries = layerTreeEntries(for: filteredLayers(page.artboards))
                        if entries.isEmpty {
                            Text("No layers match")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 10)
                                .padding(.horizontal, 10)
                        } else {
                            ForEach(entries) { entry in
                                LayerNodeRow(
                                    session: session,
                                    node: entry.node,
                                    depth: entry.depth,
                                    isPrimary: session.selection.primaryNodeID == entry.node.id,
                                    collapsedNodeIDs: $collapsedNodeIDs,
                                    collapseLargeChildren: false,
                                    layerDropTarget: $layerDropTarget,
                                    draggedLayerID: $draggedLayerID
                                )
                                .id(entry.id)
                            }
                        }
                    } else {
                        Color.clear
                            .frame(height: 1)
                    }
                    }
                        .frame(minHeight: geometry.size.height, alignment: .topLeading)
                    }
                    .frame(width: sidebarContentWidth, alignment: .leading)
                    .onChange(of: session.selection.primaryNodeID) { selectedNodeID in
                        revealAndScroll(to: selectedNodeID, using: proxy)
                    }
                    .onChange(of: session.selectedPageID) { _ in
                        collapsedNodeIDs = collapsedLayerIDs(for: selectedPage)
                        collapsedStatePageID = selectedPage?.id
                    }
                    .onAppear {
                        collapsedNodeIDs = collapsedLayerIDs(for: selectedPage)
                        collapsedStatePageID = selectedPage?.id
                    }
                }
            }
        }
    }

    private func revealAndScroll(to nodeID: NodeID?, using proxy: ScrollViewProxy) {
        guard let nodeID, let page = selectedPage else { return }
        let ancestors = ancestorIDs(of: nodeID, in: page)
        let targetPageID = page.id
        for ancestorID in ancestors {
            collapsedNodeIDs.remove(ancestorID)
        }
        // The first pass may run before LazyVStack has materialized the
        // expanded descendants. Nested lazy stacks can require more than
        // one layout turn after their ancestors are opened, so retry while
        // the target row enters the scroll view's realization window.
        for delay in [0.0, 0.06, 0.18, 0.36] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard session.selectedPageID == targetPageID,
                      session.document.page(with: targetPageID)?.node(with: nodeID) != nil else { return }
                withAnimation(.easeOut(duration: 0.16)) {
                    proxy.scrollTo(nodeID, anchor: .center)
                }
            }
        }
    }

    private func ancestorIDs(of nodeID: NodeID, in page: DesignPage) -> [NodeID] {
        func find(in nodes: [DesignNode], ancestors: [NodeID]) -> [NodeID]? {
            for node in nodes {
                if node.id == nodeID { return ancestors }
                if let result = find(in: node.children, ancestors: ancestors + [node.id]) {
                    return result
                }
            }
            return nil
        }
        return find(in: page.rootLayers, ancestors: []) ?? []
    }

    private func collapsedLayerIDs(for page: DesignPage?) -> Set<NodeID> {
        guard let page else { return [] }
        // A collapsed parent prevents SwiftUI from evaluating its entire
        // descendant subtree. Tutorial has a root layer with a very large
        // number of direct children, so collapsing only child groups is not
        // sufficient: the root itself must remain collapsed until requested.
        var collapsed: Set<NodeID> = []
        for root in page.rootLayers {
            if root.children.count > 200 {
                collapsed.insert(root.id)
            } else {
                collapsed.formUnion(root.children.compactMap { child in
                    child.children.isEmpty ? nil : child.id
                })
            }
        }
        return collapsed
    }

    private func createArtboard() {
        guard let page = selectedPage else { return }
        let artboardIndex = page.artboards.count + 1
        let preset = session.selectedArtboardPreset ?? ArtboardPreset(section: "Paper", name: "A5", size: .init(width: 595, height: 842))
        let insertionOrigin = insertionOriginForNewArtboard(in: page, size: preset.size)
        let artboard = DesignNode(
            name: session.selectedArtboardPreset == nil && artboardIndex > 1 ? "Artboard \(artboardIndex)" : preset.name,
            bounds: Rect2D(
                origin: insertionOrigin,
                size: preset.size
            ),
            strokes: [.defaultArtboardBorder],
            nodePayload: .artboard(.init(backgroundColor: "#FFFFFF"))
        )
        try? session.dispatcher.execute(CreateNodeCommand(pageID: page.id, node: artboard))
        session.selectNodeInDocument(artboard.id)
        session.setTool(.select)
    }

    private func insertionOriginForNewArtboard(in page: DesignPage, size: Size2D) -> Point2D {
        let gap: Double = 160

        if let selectedNodeID = session.selection.primaryNodeID,
           let selectedNode = page.node(with: selectedNodeID),
           selectedNode.nodePayload.isArtboardContainer {
            let anchor = selectedNode.bounds.normalized
            return Point2D(
                x: anchor.maxX + gap,
                y: anchor.minY
            )
        }

        if let bounds = page.artboardBounds?.normalized {
            return Point2D(
                x: bounds.maxX + gap,
                y: bounds.minY
            )
        }

        return Point2D(x: 120, y: 120)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search layers...", text: $searchQuery)
                .textFieldStyle(.plain)
            Button {
                searchQuery = ""
            } label: {
                Image(systemName: "scope")
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.plain)
            .disabled(searchQuery.isEmpty)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        )
    }

    private var selectedPage: DesignPage? {
        session.document.page(with: session.selectedPageID) ?? session.document.pages.first
    }

    private func filteredLayers(_ nodes: [DesignNode]) -> [DesignNode] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.isEmpty == false else { return nodes }
        return nodes.compactMap { filterNode($0, query: query.lowercased()) }
    }

    private func layerTreeEntries(for roots: [DesignNode]) -> [LayerTreeEntry] {
        var entries: [LayerTreeEntry] = []
        entries.reserveCapacity(roots.count)

        func append(_ node: DesignNode, depth: Int) {
            entries.append(LayerTreeEntry(node: node, depth: depth))
            guard collapsedNodeIDs.contains(node.id) == false else { return }
            for child in node.children.reversed() {
                append(child, depth: depth + 1)
            }
        }

        for root in roots {
            append(root, depth: 0)
        }
        return entries
    }

    private func filterNode(_ node: DesignNode, query: String) -> DesignNode? {
        let nameMatches = node.name.lowercased().contains(query)
        if nameMatches {
            // A matching parent keeps its complete subtree. Replacing children
            // with the filtered result here would make matching Symbol
            // Instances appear as leaf nodes.
            return node
        }
        let children = node.children.compactMap { filterNode($0, query: query) }
        if children.isEmpty == false {
            var copy = node
            copy.children = children
            return copy
        }
        return nil
    }

}

public struct InspectorPanelView: View {
    @ObservedObject public var session: CanvasEditorSession
    @ObservedObject private var layoutMetrics: CanvasLayoutMetrics
    @State private var stackPaddingLinked = true
    @State private var showingStrokeSettings = false
    @State private var showingScaleSettingsNodeID: NodeID?
    @State private var scalePercent: Double = 100
    @State private var scaleAnchor: ScaleAnchor = .topLeft
    @State private var showingFontPicker = false
    @State private var symbolNavigationMessage: String?
    @State private var showingSymbolOverrideEditor = false
    @State private var symbolOverrideMessage: String?
    @State private var showingPathCornerSettings = false
    @State private var showingStackSettings = false

    public init(session: CanvasEditorSession, layoutMetrics: CanvasLayoutMetrics) {
        self.session = session
        self.layoutMetrics = layoutMetrics
    }

    /// Show the resolved Sketch swatch value in the inspector. The serialized
    /// color beside a swatchID is only the local fallback color.
    private func resolvedColor(_ color: ColorValue, variableID: ColorVariableID?) -> ColorValue {
        guard let variableID,
              let variable = session.colorVariables.first(where: { $0.id == variableID }) else {
            return color
        }
        return variable.color
    }

    public var body: some View {
        ScrollView(.vertical) {
                let selectedNodeID = session.selection.primaryNodeID
                if let selectedNodeID,
                   let selectedNode = session.document.node(with: selectedNodeID) {
                   let sections = inspectorSections(for: selectedNode)
                   VStack(alignment: .leading, spacing: 0) {
                        inspectorIdentityRow(for: selectedNode)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity)
                            .frame(
                                // The inspector content starts at its own top edge.
                                // Use the toolbar's measured height directly so the
                                // following 1 px divider lands on the toolbar's
                                // bottom edge after accounting for its thickness.
                                height: max(layoutMetrics.toolbarBottomY - 1, 0),
                                alignment: .center
                            )
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor))
                            .frame(maxWidth: .infinity)
                            .frame(height: 1)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                                PropertyCard(title: section.title, accessory: section.accessory) {
                                    section.content
                                }
                                if index < sections.count - 1 {
                                    Rectangle()
                                        .fill(Color(nsColor: .separatorColor))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 1)
                                        .padding(.vertical, 10)
                                        .padding(.horizontal, -12)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 12)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(selectedNodeID)
                    if let symbolNavigationMessage {
                        Text(verbatim: symbolNavigationMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                    if let symbolOverrideMessage {
                        Text(verbatim: localizedEditorString(symbolOverrideMessage))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                } else if session.tool == .artboard {
                    VStack(alignment: .leading, spacing: 14) {
                        PropertyCard(title: "Artboard") {
                            artboardPresetPicker(selectedSize: nil)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: localizedEditorString("选择一个预设尺寸，或直接在画布中拖拽创建自定义 Artboard。"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "cursorarrow")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("Nothing selected")
                            .font(.headline)
                        Text("Select a layer to inspect its properties.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }

                Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func selectedNodeTypeDescription(_ node: DesignNode) -> String {
        if node.isImageComponent {
            return editorLocalizedString("Image")
        }
        switch node.nodePayload {
        case .rectangle:
            return editorLocalizedString("Rectangle")
        case .ellipse:
            return editorLocalizedString("Ellipse")
        case .path:
            return editorLocalizedString("Path")
        case .text:
            return editorLocalizedString("Text")
        case .image:
            return editorLocalizedString("Image")
        case .group:
            return editorLocalizedString("Group")
        case .symbolInstance(let symbol):
            return editorLocalizedString(symbol.masterAvailable ? "Symbol Instance" : "Unavailable Symbol Instance")
        case .artboard:
            return editorLocalizedString("Artboard")
        case .section:
            return editorLocalizedString("Section")
        case .slice:
            return editorLocalizedString("Slice")
        }
    }

    private func editorLocalizedString(_ key: String) -> String { localizedEditorString(key) }

    private func inspectorIdentityRow(for node: DesignNode) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: node.name)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Text(selectedNodeTypeDescription(node))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func radialGradientGeometryControls() -> some View {
        Button {
            session.toggleRadialGradientEditing()
        } label: {
            editorLabel("编辑", systemImage: "circle.lefthalf.filled")
            .font(.callout.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.gray.opacity(0.14))
            )
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .help(Text(verbatim: localizedEditorString("在画布上编辑径向渐变")))
    }

    private func layoutHeaderIcon(_ systemName: String, help: String, action: (() -> Void)? = nil) -> some View {
        Button {
            action?()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .regular))
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .help(Text(verbatim: localizedEditorString(help)))
        .disabled(action == nil)
    }

    private func inspectorSections(for node: DesignNode) -> [InspectorSectionDescriptor] {
        if isFixedSymbolComponentChild(node) {
            return fixedSymbolComponentChildInspectorSections(for: node)
        }
        switch node.nodePayload {
        case .symbolInstance(let symbol):
            return symbolInstanceInspectorSections(for: node, symbol: symbol)
        case .section:
            return sectionInspectorSections(for: node)
        case .artboard(let artboard):
            return frameInspectorSections(for: node, artboard: artboard)
        case .slice:
            return sliceInspectorSections(for: node)
        case .image(let image):
            return imageInspectorSections(for: node, image: image)
        case .text(let text):
            return regularInspectorSections(for: node, text: text)
        default:
            return regularInspectorSections(for: node, text: nil)
        }
    }

    /// Expanded symbol children are source layers of a fixed component, not
    /// independent style owners. Their geometry and layout remain editable in
    /// the same way Sketch exposes them, while appearance stays on the symbol
    /// instance/master relationship.
    private func isFixedSymbolComponentChild(_ node: DesignNode) -> Bool {
        if case .symbolInstance = node.nodePayload {
            return false
        }
        var parentID = node.parentID
        while let currentID = parentID,
              let parent = session.dispatcher.document.node(with: currentID) {
            if case .symbolInstance = parent.nodePayload {
                return true
            }
            parentID = parent.parentID
        }
        return false
    }

    private func fixedSymbolComponentChildInspectorSections(for node: DesignNode) -> [InspectorSectionDescriptor] {
        [
            fixedSymbolComponentLayoutSection(for: node),
            exportSection(for: node)
        ]
    }

    private func fixedSymbolComponentLayoutSection(for node: DesignNode) -> InspectorSectionDescriptor {
        inspectorSection(
            title: "布局",
            accessory: AnyView(layoutHeaderIcon("plus", help: "固定组件子层不可添加布局属性"))
        ) {
            HStack(spacing: 8) {
                layoutDimensionField(
                    title: "W",
                    value: .constant(node.bounds.size.width)
                )
                .disabled(true)

                layoutDimensionField(
                    title: "H",
                    value: .constant(node.bounds.size.height)
                )
                .disabled(true)

                layoutIconButton("lock") {}
                    .disabled(true)

                layoutIconButton("arrow.up.left.and.arrow.down.right") {}
                    .disabled(true)
            }
        }
    }

    private func symbolInstanceInspectorSections(
        for node: DesignNode,
        symbol: SymbolInstanceData
    ) -> [InspectorSectionDescriptor] {
        var sections = [
            symbolInstanceLayoutSection(for: node),
            symbolInstanceSection(node: node, symbol: symbol),
            exportSection(for: node)
        ]
        if let libraryName = symbol.sourceLibraryName,
           let definition = ComponentLibraryResolver.definition(
                libraryName: libraryName,
                sourceKey: symbol.symbolID
           ), definition.properties.isEmpty == false {
            sections.insert(symbolComponentPropertiesSection(definition, symbol: symbol), at: sections.count - 1)
        }
        if symbol.overrides.isEmpty == false {
            sections.insert(symbolOverrideSourceSection(symbol.overrides), at: sections.count - 1)
        }
        return sections
    }

    private func symbolComponentPropertiesSection(
        _ definition: ComponentDefinition,
        symbol: SymbolInstanceData
    ) -> InspectorSectionDescriptor {
        inspectorSection(title: "组件属性") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(definition.properties, id: \.name) { property in
                    let current = symbol.overrides.first(where: { $0.overrideName == property.name })?.valueDescription
                        ?? property.defaultValue
                        ?? ""
                    HStack(spacing: 8) {
                        Text(property.name)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        switch property.type {
                        case .boolean:
                            Toggle("", isOn: Binding(
                                get: { current.lowercased() == "true" },
                                set: { session.setSelectedSymbolOverride(name: property.name, valueDescription: $0 ? "true" : "false") }
                            ))
                            .labelsHidden()
                        case .variant where property.values.isEmpty == false,
                             .instanceSwap where property.values.isEmpty == false:
                            Picker("", selection: Binding(
                                get: { current },
                                set: { session.setSelectedSymbolOverride(name: property.name, valueDescription: $0) }
                            )) {
                                ForEach(property.values, id: \.self) { value in
                                    Text(value).tag(value)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 130)
                        default:
                            editorTextField("默认", text: Binding(
                                get: { current },
                                set: { session.setSelectedSymbolOverride(name: property.name, valueDescription: $0) }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 140)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func symbolInstanceLayoutSection(for node: DesignNode) -> InspectorSectionDescriptor {
        inspectorSection(
            title: "布局",
            accessory: AnyView(
                HStack(spacing: 8) {
                    layoutHeaderIcon("plus", help: "添加布局属性")
                }
            )
        ) {
            geometryLayoutFields(for: node)
        }
    }

    private func symbolOverrideSourceSection(_ overrides: [SymbolOverrideData]) -> InspectorSectionDescriptor {
        inspectorSection(title: "覆盖层") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(overrides.enumerated()), id: \.offset) { _, override in
                    HStack(spacing: 8) {
                        Text(override.overrideName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(override.valueDescription)
                            .font(.caption)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func symbolInstanceSection(
        node: DesignNode,
        symbol: SymbolInstanceData
    ) -> InspectorSectionDescriptor {
        let accessory = AnyView(
            HStack(spacing: 12) {
                Menu {
                    Button {
                        resetSymbolOverrides(symbol)
                    } label: {
                        editorLabel("重设所有覆盖层", systemImage: "arrow.counterclockwise")
                    }
                    Button {
                        unbindSymbol(symbol)
                    } label: {
                        editorLabel("与控件解绑", systemImage: "square.dashed")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .help(Text(verbatim: localizedEditorString("符号实例操作")))

                Button {
                    openSymbolMaster(symbol)
                } label: {
                    Image(systemName: "arrow.up.right.circle")
                        .font(.system(size: 20, weight: .regular))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Open symbol master")
            }
        )

        return inspectorSection(title: "符号实例", accessory: accessory) {
            let masterName = symbol.masterName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = masterName?.split(separator: "/").last.map(String.init)
                ?? (symbol.masterAvailable ? "Symbol" : "Unavailable Symbol")
            let sourcePath: String = {
                if let sourceLibraryName = symbol.sourceLibraryName {
                    if let masterName {
                        return "\(sourceLibraryName) / ..." + masterName + "/"
                    }
                    return sourceLibraryName
                }
                guard let masterName, let slash = masterName.lastIndex(of: "/") else {
                    return symbol.masterAvailable ? "" : "Unavailable symbol source"
                }
                let parent = String(masterName[..<slash])
                return "..." + parent + "/"
            }()

            HStack(spacing: 10) {
                SymbolInstancePreview(node: node)
                    .frame(width: 40, height: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.callout)
                        .lineLimit(1)
                    if sourcePath.isEmpty == false {
                        Text(sourcePath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)

                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                showingSymbolOverrideEditor = true
            }
            .popover(isPresented: $showingSymbolOverrideEditor, arrowEdge: .trailing) {
                SymbolOverrideEditorView(
                    node: node,
                    title: title,
                    sourcePath: sourcePath,
                    onDismiss: { showingSymbolOverrideEditor = false }
                )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
            )
        }
    }

    private func resetSymbolOverrides(_ symbol: SymbolInstanceData) {
        symbolOverrideMessage = session.resetSelectedSymbolOverrides()
            ? "已重设所有覆盖层"
            : "无法重设：未找到符号 master"
    }

    private func unbindSymbol(_ symbol: SymbolInstanceData) {
        symbolOverrideMessage = session.unbindSelectedSymbol()
            ? "已与控件解绑"
            : "无法解绑：当前选择不是符号实例"
    }

    private func openSymbolMaster(_ symbol: SymbolInstanceData) {
        guard symbol.sourceLibraryName == nil else {
            symbolNavigationMessage = localizedEditorFormat(
                "组件库“%@”不可用，无法打开来源 master",
                symbol.sourceLibraryName ?? ""
            )
            return
        }
        if session.openSymbolMaster(symbolID: symbol.symbolID, masterName: symbol.masterName) {
            symbolNavigationMessage = nil
        } else {
            symbolNavigationMessage = localizedEditorFormat(
                "未找到该符号的来源页面或 master（symbolID: %@）",
                symbol.symbolID
            )
        }
    }

    private func regularInspectorSections(for node: DesignNode, text: TextData?) -> [InspectorSectionDescriptor] {
        var sections: [InspectorSectionDescriptor] = [
            positionSection(for: node),
            layoutSection(for: node),
            styleSection(for: node)
        ]

        if node.nodePayload.supportsPolygonInspector,
           case .path(let path) = node.nodePayload {
            sections.append(polygonSection(for: node, path: path))
        }

        if let text {
            sections.append(contentsOf: textSections(for: node, selectedText: text))
        }

        if node.nodePayload.supportsFillInspector || node.nodePayload.supportsStrokeInspector || node.nodePayload.supportsCornerInspector || node.nodePayload.supportsEffectsInspector {
            sections.append(contentsOf: appearanceSections(for: node))
        }

        if node.nodePayload.supportsMaskInspector {
            sections.append(maskSection(for: node))
        }
        sections.append(exportSection(for: node))

        return sections
    }

    private func sectionInspectorSections(for node: DesignNode) -> [InspectorSectionDescriptor] {
        var sections: [InspectorSectionDescriptor] = [
            positionInspectorSection(
                for: node,
                title: "Position",
                showsRotation: false,
                showsMirrorButtons: false,
                showsAnchorPad: false
            ),
            layoutInspectorSection(
                for: node,
                title: "Layout",
                showsFlow: false,
                showsClipContent: false,
                showsLayoutSizing: false
            ),
            styleSection(for: node),
            fillSection(for: node),
            strokeSection(for: node),
            exportSection(for: node)
        ]
        if node.nodePayload.supportsMaskInspector {
            sections.append(maskSection(for: node))
        }
        return sections
    }

    private func sliceInspectorSections(for node: DesignNode) -> [InspectorSectionDescriptor] {
        var sections: [InspectorSectionDescriptor] = [
            positionInspectorSection(
                for: node,
                title: "Position",
                showsRotation: false,
                showsMirrorButtons: false,
                showsAnchorPad: false
            ),
            layoutInspectorSection(
                for: node,
                title: "Layout",
                showsFlow: false,
                showsClipContent: false,
                showsLayoutSizing: false
            ),
            styleSection(for: node),
            exportSection(for: node)
        ]
        if node.nodePayload.supportsMaskInspector {
            sections.append(maskSection(for: node))
        }
        return sections
    }

    private func imageInspectorSections(for node: DesignNode, image: ImageData) -> [InspectorSectionDescriptor] {
        var sections: [InspectorSectionDescriptor] = [
            layoutSection(for: node),
            styleSection(for: node),
            inspectorSection(title: "图像", accessory: AnyView(
                Button {
                    replaceSelectedImage()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 14, weight: .regular))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: localizedEditorString("替换图片")))
            )) {
                VStack(alignment: .leading, spacing: 10) {
                    imageContentModeMenu(value: Binding(
                        get: { image.contentMode },
                        set: { session.setSelectedImageContentMode($0) }
                    ))

                    HStack(spacing: 8) {
                        Text(verbatim: localizedEditorString("翻转"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .leading)

                        imageFlipToggleButton(
                            resourceName: "horizontal_flip",
                            isSelected: image.flippedHorizontally,
                            help: "水平翻转"
                        ) {
                            session.setSelectedImageFlippedHorizontally(!image.flippedHorizontally)
                        }

                        imageFlipToggleButton(
                            resourceName: "vertical_flip",
                            isSelected: image.flippedVertically,
                            help: "垂直翻转"
                        ) {
                            session.setSelectedImageFlippedVertically(!image.flippedVertically)
                        }

                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 8) {
                        Text(verbatim: localizedEditorString("文件"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text(image.fileName ?? "Untitled")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            },
            inspectorSection(title: "调整") {
                VStack(alignment: .leading, spacing: 10) {
                    imageAdjustmentSlider(
                        title: "亮度",
                        value: Binding(
                            get: { image.adjustments.brightness },
                            set: { session.setSelectedImageBrightness($0) }
                        ),
                        range: -1...1,
                        displayValue: { String(format: "%.2f", $0) }
                    )
                    imageAdjustmentSlider(
                        title: "对比度",
                        value: Binding(
                            get: { image.adjustments.contrast },
                            set: { session.setSelectedImageContrast($0) }
                        ),
                        range: 0...2,
                        displayValue: { String(format: "%.2f", $0) }
                    )
                    imageAdjustmentSlider(
                        title: "饱和度",
                        value: Binding(
                            get: { image.adjustments.saturation },
                            set: { session.setSelectedImageSaturation($0) }
                        ),
                        range: 0...2,
                        displayValue: { String(format: "%.2f", $0) }
                    )
                    imageAdjustmentSlider(
                        title: "曝光",
                        value: Binding(
                            get: { image.adjustments.exposure },
                            set: { session.setSelectedImageExposure($0) }
                        ),
                        range: -2...2,
                        displayValue: { String(format: "%.2f", $0) }
                    )
                    imageAdjustmentSlider(
                        title: "色温",
                        value: Binding(
                            get: { image.adjustments.temperature },
                            set: { session.setSelectedImageTemperature($0) }
                        ),
                        range: 2000...12000,
                        displayValue: { "\(Int($0))K" }
                    )
                    imageAdjustmentSlider(
                        title: "色调",
                        value: Binding(
                            get: { image.adjustments.tint },
                            set: { session.setSelectedImageTint($0) }
                        ),
                        range: -100...100,
                        displayValue: { String(format: "%.0f", $0) }
                    )
                }
            },
        ]
        if node.nodePayload.supportsEffectsInspector {
            sections.append(contentsOf: effectSections(for: node))
        }
        if node.nodePayload.supportsMaskInspector {
            sections.append(maskSection(for: node))
        }
        sections.append(exportSection(for: node))
        return sections
    }

    private func frameInspectorSections(for node: DesignNode, artboard: ArtboardData) -> [InspectorSectionDescriptor] {
        var sections: [InspectorSectionDescriptor] = [
            positionInspectorSection(
                for: node,
                title: "Position",
                showsRotation: true,
                showsMirrorButtons: true,
                showsAnchorPad: true
            ),
            layoutInspectorSection(
                for: node,
                title: "Layout",
                showsFlow: true,
                showsClipContent: true,
                showsLayoutSizing: true
            ),
            styleSection(for: node)
        ]
        if node.nodePayload.supportsMaskInspector {
            sections.append(maskSection(for: node))
        }
        sections.append(artboardSections(for: artboard))
        sections.append(strokeSection(for: node))
        sections.append(contentsOf: effectSections(for: node))
        sections.append(layoutGuideSection())
        sections.append(exportSection(for: node))
        return sections
    }

    private func cornerSection(for node: DesignNode) -> InspectorSectionDescriptor {
        if case .path(let path) = node.nodePayload, let corners = path.corners {
            return pathCornerSection(corners)
        }
        let rectangle = node.rectangleData ?? RectangleData()
        let maxCornerRadius = max(0, min(node.bounds.size.width, node.bounds.size.height) * 0.5)
        let accessory = AnyView(
            HStack(spacing: 8) {
                cornerAccessoryToggleButton(
                    isSelected: rectangle.usesMaxCornerRadius,
                    help: "最大半径",
                    action: { session.setSelectedRectangleUsesMaxCornerRadius(!rectangle.usesMaxCornerRadius) }
                ) {
                    cornerMaxIcon()
                }
                cornerAccessoryToggleButton(
                    isSelected: rectangle.cornerMode == .individual,
                    help: "独立角",
                    action: { session.setSelectedRectangleCornerMode(rectangle.cornerMode == .individual ? .uniform : .individual) }
                ) {
                    cornerIndividualIcon()
                }
            }
        )

        return inspectorSection(title: "角", accessory: accessory) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    cornerStyleMenu(
                        value: Binding(
                            get: { rectangle.cornerStyle },
                            set: { session.setSelectedRectangleCornerStyle($0) }
                        )
                    )

                    if rectangle.cornerMode == .uniform {
                        cornerRadiusField(
                            position: .uniform,
                            value: Binding(
                                get: { rectangle.usesMaxCornerRadius ? maxCornerRadius : rectangle.cornerRadius },
                                set: { session.setSelectedRectangleCornerRadius($0) }
                            ),
                            width: 156
                        )
                    } else {
                        cornerRadiusField(
                            position: .topLeft,
                            value: Binding(
                                get: { rectangle.usesMaxCornerRadius ? maxCornerRadius : rectangle.cornerRadii.topLeft },
                                set: { session.setSelectedRectangleCornerRadius(topLeft: $0) }
                            ),
                            width: 76
                        )
                        cornerRadiusField(
                            position: .topRight,
                            value: Binding(
                                get: { rectangle.usesMaxCornerRadius ? maxCornerRadius : rectangle.cornerRadii.topRight },
                                set: { session.setSelectedRectangleCornerRadius(topRight: $0) }
                            ),
                            width: 76
                        )
                    }
                }

                if rectangle.cornerMode == .individual {
                    HStack(spacing: 10) {
                        Spacer(minLength: 0)

                        cornerRadiusField(
                            position: .bottomLeft,
                            value: Binding(
                                get: { rectangle.usesMaxCornerRadius ? maxCornerRadius : rectangle.cornerRadii.bottomLeft },
                                set: { session.setSelectedRectangleCornerRadius(bottomLeft: $0) }
                            ),
                            width: 76
                        )
                        cornerRadiusField(
                            position: .bottomRight,
                            value: Binding(
                                get: { rectangle.usesMaxCornerRadius ? maxCornerRadius : rectangle.cornerRadii.bottomRight },
                                set: { session.setSelectedRectangleCornerRadius(bottomRight: $0) }
                            ),
                            width: 76
                        )
                    }
                    .frame(maxWidth: .infinity)
                }

                cornerSmoothingControl(
                    value: Binding(
                        get: { rectangle.cornerSmoothing },
                        set: { session.setSelectedRectangleCornerSmoothing($0) }
                    ),
                    isEnabled: rectangle.cornerStyle == .smooth
                )
            }

        }
    }

    private func optionalLayoutLimitField(_ title: String, value: Double?, onChange: @escaping (Double?) -> Void) -> some View {
        layoutDimensionField(
            title: title,
            value: Binding(
                get: { value ?? 0 },
                set: { onChange($0 > 0 ? $0 : nil) }
            )
        )
    }

    private func pathCornerSection(_ corners: PathCornerData) -> InspectorSectionDescriptor {
        let rawStyle = corners.style ?? 0
        let accessory = AnyView(
            HStack(spacing: 8) {
                Button {
                    showingPathCornerSettings.toggle()
                } label: {
                    Image(systemName: "gearshape")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .foregroundStyle(showingPathCornerSettings ? Color.accentColor : Color.secondary)
                .help(Text(verbatim: localizedEditorString("圆角设置")))
                .popover(isPresented: $showingPathCornerSettings, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(verbatim: localizedEditorString("圆角设置"))
                            .font(.headline)
                        cornerSmoothingControl(
                            value: Binding(
                                get: { corners.smoothing ?? 0 },
                                set: { session.setSelectedPathCornerSmoothing($0) }
                            ),
                            isEnabled: rawStyle == 1
                        )
                    }
                    .padding(16)
                    .frame(width: 280)
                }

                cornerAccessoryToggleButton(
                    isSelected: corners.usesMaximumRadius == true,
                    help: "最大圆角",
                    action: { session.setSelectedPathUsesMaximumCornerRadius(corners.usesMaximumRadius != true) }
                ) {
                    cornerMaxIcon()
                }
            }
        )
        return inspectorSection(title: "角", accessory: accessory) {
            GeometryReader { geometry in
                let fieldWidth = max(0, (geometry.size.width - 10) * 0.5)
                HStack(spacing: 10) {
                    pathCornerStyleMenu(value: Binding(
                        get: { corners.style ?? 0 },
                        set: { session.setSelectedPathCornerStyle($0) }
                    ))
                    .frame(width: fieldWidth)

                    cornerRadiusField(
                        position: .uniform,
                        value: Binding(
                            get: { corners.radii.first ?? 0 },
                            set: { session.setSelectedPathCornerRadius($0) }
                        ),
                        width: fieldWidth
                    )
                }
            }
            .frame(height: 42)
        }
    }

    private func layoutSection(for node: DesignNode) -> InspectorSectionDescriptor {
        let canAddStack = true
        let accessory: AnyView = AnyView(
            HStack(spacing: 8) {
                if node.stackLayout == nil {
                    layoutHeaderIcon("plus", help: "添加层叠") {
                        session.addOrNestStackLayout()
                    }
                    .disabled(!canAddStack)
                } else {
                    layoutHeaderIcon("minus", help: "移除层叠") {
                        session.clearSelectedStackLayout()
                    }
                    layoutHeaderIcon("plus", help: "添加层叠") {
                        session.addOrNestStackLayout()
                    }
                }
            }
        )

        return inspectorSection(title: "布局", accessory: accessory) {
            VStack(alignment: .leading, spacing: 10) {
                // Sketch exposes size and horizontal/vertical sizing for all
                // drawable layers, not only artboards. Keeping these controls
                // on ordinary paths, rectangles, and symbol instances is
                // required for imported `relative` sizing to be inspectable
                // and editable.
                geometryLayoutFields(for: node)

                if node.stackLayout == nil && canAddStack {
                    HStack {
                        Spacer(minLength: 0)
                        Button {
                            session.addOrNestStackLayout()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus")
                                Text(verbatim: localizedEditorString("添加层叠"))
                            }
                        }
                        .buttonStyle(.plain)
                        .help(Text(verbatim: localizedEditorString("添加层叠")))
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                } else {
                    stackControls(for: node, stackLayout: node.stackLayout)
                }

                if let parentID = node.parentID,
                   session.document.node(with: parentID)?.stackLayout != nil {
                    stackItemOptions(for: node)
                }
            }
            .padding(.top, 2)
        }
    }

    private func positionSection(for node: DesignNode) -> InspectorSectionDescriptor {
        inspectorSection(title: "位置") {
            VStack(alignment: .leading, spacing: 10) {
                layoutAlignmentBar(for: node)
                positionControls(for: node, showsMirrorButtons: true)
            }
            .padding(.top, 2)
        }
    }

    private func positionInspectorSection(
        for node: DesignNode,
        title: String,
        showsRotation: Bool,
        showsMirrorButtons: Bool,
        showsAnchorPad: Bool
    ) -> InspectorSectionDescriptor {
        inspectorSection(title: title) {
            positionControls(
                for: node,
                showsRotation: showsRotation,
                showsMirrorButtons: showsMirrorButtons,
                showsAnchorPad: showsAnchorPad
            )
        }
    }

    private func layoutInspectorSection(
        for node: DesignNode,
        title: String,
        showsFlow: Bool,
        showsClipContent: Bool,
        showsLayoutSizing: Bool
    ) -> InspectorSectionDescriptor {
        inspectorSection(title: title) {
            VStack(alignment: .leading, spacing: 10) {
                if showsFlow, let stackLayout = node.stackLayout {
                    stackControls(for: node, stackLayout: stackLayout)
                }

                if showsLayoutSizing {
                    geometryLayoutFields(for: node)
                } else {
                    sectionLayoutFields(for: node)
                }

                if showsClipContent {
                    editorToggle("裁剪内容", isOn: Binding(
                        get: { node.nodePayload.artboardData?.clipsContent ?? false },
                        set: { session.setSelectedArtboardClipsContent($0) }
                    ))
                }
            }
        }
    }

    private func positionControls(
        for node: DesignNode,
        showsRotation: Bool = true,
        showsMirrorButtons: Bool = true,
        showsAnchorPad: Bool = true
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        layoutCoordinateField(
                            title: "X",
                            value: Binding(
                                get: { node.bounds.origin.x },
                                set: { newValue in
                                    session.setSelectedNodeOrigin(.init(x: newValue, y: node.bounds.origin.y))
                                }
                            )
                        )

                        layoutCoordinateField(
                            title: "Y",
                            value: Binding(
                                get: { node.bounds.origin.y },
                                set: { newValue in
                                    session.setSelectedNodeOrigin(.init(x: node.bounds.origin.x, y: newValue))
                                }
                            )
                        )
                    }

                    if showsRotation || showsMirrorButtons {
                        HStack(spacing: 6) {
                            if showsRotation {
                                layoutRotationField(
                                    value: Binding(
                                        get: { node.transform.rotation },
                                        set: { newValue in
                                            session.setSelectedNodeRotation(newValue)
                                        }
                                    )
                                )
                            }

                            if showsMirrorButtons {
                                layoutMirrorButton(resourceName: "horizontal_flip", help: "水平镜像翻转") {
                                    session.flipSelectedNodeHorizontally()
                                } isSelected: { node.transform.scale.width < 0 }

                                layoutMirrorButton(resourceName: "vertical_flip", help: "纵向镜像翻转") {
                                    session.flipSelectedNodeVertically()
                                } isSelected: { node.transform.scale.height < 0 }
                            }
                        }
                    }
                }

                if showsAnchorPad {
                    layoutAnchorPad(for: node)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    layoutCoordinateField(
                        title: "X",
                        value: Binding(
                            get: { node.bounds.origin.x },
                            set: { newValue in
                                session.setSelectedNodeOrigin(.init(x: newValue, y: node.bounds.origin.y))
                            }
                        )
                    )

                    layoutCoordinateField(
                        title: "Y",
                        value: Binding(
                            get: { node.bounds.origin.y },
                            set: { newValue in
                                session.setSelectedNodeOrigin(.init(x: node.bounds.origin.x, y: newValue))
                            }
                        )
                    )
                }

                if showsRotation || showsMirrorButtons {
                    HStack(alignment: .top, spacing: 6) {
                        if showsRotation {
                            layoutRotationField(
                                value: Binding(
                                    get: { node.transform.rotation },
                                    set: { newValue in
                                        session.setSelectedNodeRotation(newValue)
                                    }
                                )
                            )
                        }

                        if showsMirrorButtons {
                            layoutMirrorButton(resourceName: "horizontal_flip", help: "水平镜像翻转") {
                                session.flipSelectedNodeHorizontally()
                            } isSelected: { node.transform.scale.width < 0 }

                            layoutMirrorButton(resourceName: "vertical_flip", help: "纵向镜像翻转") {
                                session.flipSelectedNodeVertically()
                            } isSelected: { node.transform.scale.height < 0 }
                        }
                    }
                }

                if showsAnchorPad {
                    HStack {
                        Spacer(minLength: 0)
                        layoutAnchorPad(for: node)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func sectionLayoutFields(for node: DesignNode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                layoutDimensionField(
                    title: "W",
                    value: Binding(
                        get: { node.bounds.size.width },
                        set: { newValue in
                            session.resizeSelectedNode(to: .init(width: newValue, height: node.bounds.size.height))
                        }
                    )
                )

                layoutDimensionField(
                    title: "H",
                    value: Binding(
                        get: { node.bounds.size.height },
                        set: { newValue in
                            session.resizeSelectedNode(to: .init(width: node.bounds.size.width, height: newValue))
                        }
                    )
                )
            }
        }
    }

    private func artboardSections(for artboard: ArtboardData) -> InspectorSectionDescriptor {
        inspectorSection(title: "填充") {
            HStack(spacing: 10) {
                Toggle("", isOn: Binding(
                    get: { artboard.backgroundEnabled },
                    set: { session.setSelectedArtboardBackgroundEnabled($0) }
                ))
                .labelsHidden()

                InspectorColorEditor(
                    color: Binding(
                        get: { ColorValue(hexString: artboard.backgroundColor) ?? .hex(artboard.backgroundColor) },
                        set: { session.setSelectedArtboardBackground($0.inspectorHexString) }
                    ),
                    opacity: .constant(1),
                    isEnabled: artboard.backgroundEnabled,
                    showsOpacity: false
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func fillSection(for node: DesignNode) -> InspectorSectionDescriptor {
        let title: String
        switch node.nodePayload {
        case .text:
            title = "颜色"
        default:
            title = "填充"
        }

        return inspectorSection(
            title: title,
            accessory: AnyView(
                layoutHeaderIcon("plus", help: "添加填充") {
                    session.addSelectedFill()
                }
            )
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if node.fills.isEmpty {
                    fillRow(fill: EditorCore.FillStyle(enabled: false), index: 0, canDelete: false)
                } else {
                    ForEach(Array(node.fills.enumerated()), id: \.offset) { index, fill in
                        fillRow(fill: fill, index: index, canDelete: node.fills.count > 1)
                    }
                }
            }
        }
    }

    private func polygonSection(for node: DesignNode, path: EditorCore.PathData) -> InspectorSectionDescriptor {
        inspectorSection(title: "多边形") {
            HStack(spacing: 10) {
                Text(verbatim: localizedEditorString("边数"))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .leading)

                DeferredInspectorNumberField(
                    value: Binding(
                        get: { Double(max(path.polygonSides, 3)) },
                        set: { session.setSelectedPolygonSides($0) }
                    ),
                    integerOnly: true
                )
                .frame(width: 84)
            }
            .padding(.vertical, 2)
        }
    }

    private func layoutGuideSection() -> InspectorSectionDescriptor {
        inspectorSection(
            title: "布局参考线",
            accessory: AnyView(layoutHeaderIcon("plus", help: "添加布局参考线") {})
        ) {
            Text(verbatim: localizedEditorString("点击 + 添加布局参考线"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.vertical, 2)
        }
    }

    private func maskSection(for node: DesignNode) -> InspectorSectionDescriptor {
        inspectorSection(title: "蒙版") {
            editorToggle("作为蒙版", isOn: Binding(
                get: { node.isMask },
                set: { session.setSelectedNodeMask($0) }
            ))
            .toggleStyle(.switch)

            Text(verbatim: localizedEditorString("将当前层作为其后续图层的蒙版。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func blendModeSection(for node: DesignNode) -> InspectorSectionDescriptor {
        let currentLabel = sketchBlendModeOptions.first(where: { $0.value == node.blendMode })?.label ?? node.blendMode

        return inspectorSection(title: "混合") {
            Menu {
                Picker("", selection: Binding(
                    get: { node.blendMode },
                    set: { session.setSelectedNodeBlendMode($0) }
                )) {
                    ForEach(sketchBlendModeOptions) { mode in
                        Text(mode.label).tag(mode.value)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "circle.lefthalf.filled")
                        .font(.system(size: 14, weight: .regular))
                        .frame(width: 18, height: 18)
                    Text(currentLabel)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.gray.opacity(0.14))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(Color.black.opacity(0.025), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func styleSection(for node: DesignNode) -> InspectorSectionDescriptor {
        inspectorSection(title: "样式") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "paintbrush")
                        .foregroundStyle(.secondary)
                    Text(verbatim: localizedEditorString("无图层样式"))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "arrow.left.arrow.right")
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 13).fill(Color.gray.opacity(0.14)))

                HStack(spacing: 10) {
                    blendModeControl(for: node)
                    effectOpacityField(value: Binding(
                        get: { node.opacity * 100 },
                        set: { session.setSelectedNodeOpacity(min(max($0, 0), 100) / 100) }
                    ))
                    .frame(width: 84)
                }
            }
        }
    }

    private func blendModeControl(for node: DesignNode) -> some View {
        let currentLabel = sketchBlendModeOptions.first(where: { $0.value == node.blendMode })?.label ?? node.blendMode
        return Menu {
            Picker("", selection: Binding(get: { node.blendMode }, set: { session.setSelectedNodeBlendMode($0) })) {
                ForEach(sketchBlendModeOptions) { mode in Text(mode.label).tag(mode.value) }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "circle.lefthalf.filled").foregroundStyle(.secondary)
                Text(currentLabel).font(.callout.weight(.medium))
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 13).fill(Color.gray.opacity(0.14)))
        }.buttonStyle(.plain)
    }

    private func exportSection(for node: DesignNode) -> InspectorSectionDescriptor {
        inspectorSection(
            title: "导出",
            accessory: AnyView(layoutHeaderIcon("plus", help: "添加导出设置") {
                session.addSelectedExportSetting()
            })
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if node.exportSettings.isEmpty {
                    Text(verbatim: localizedEditorString("点击 + 添加导出设置"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                } else {
                    ForEach(Array(node.exportSettings.enumerated()), id: \.offset) { index, setting in
                        exportSettingRow(setting: setting, index: index)
                    }
                }
            }
        }
    }

    private func exportSettingRow(setting: ExportSetting, index: Int) -> some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { setting.enabled },
                set: { enabled in
                    session.updateSelectedExportSetting(at: index) { $0.enabled = enabled }
                }
            ))
            .labelsHidden()

            exportScaleMenu(setting: setting, index: index)
                .frame(width: 76)

            exportFormatMenu(setting: setting, index: index)
                .frame(width: 92)

            DeferredInspectorTextField(
                placeholder: "后缀",
                value: Binding(
                    get: { setting.suffix },
                    set: { suffix in
                        session.updateSelectedExportSetting(at: index) { $0.suffix = suffix }
                    }
                )
            )
            .frame(width: 88)

            Button {
                session.removeSelectedExportSetting(at: index)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(Text(verbatim: localizedEditorString("删除导出设置")))

            Button {
                session.exportSelectedExportSetting(at: index)
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(setting.enabled ? .secondary : .tertiary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(!setting.enabled)
            .help(Text(verbatim: localizedEditorString("导出此设置")))
        }
    }

    private func exportScaleMenu(setting: ExportSetting, index: Int) -> some View {
        Menu {
            ForEach([0.5, 1, 2, 3, 4], id: \.self) { scale in
                Button(exportScaleLabel(scale)) {
                    session.updateSelectedExportSetting(at: index) { $0.scale = scale }
                }
            }
        } label: {
            InspectorMenuLabel(title: exportScaleLabel(setting.scale), icon: "plus.magnifyingglass")
        }
        .buttonStyle(.plain)
    }

    private func exportFormatMenu(setting: ExportSetting, index: Int) -> some View {
        Menu {
            ForEach(ExportFormat.allCases, id: \.self) { format in
                Button(format.displayName) {
                    session.updateSelectedExportSetting(at: index) { $0.format = format }
                }
            }
        } label: {
            InspectorMenuLabel(title: setting.format.displayName, icon: "doc")
        }
        .buttonStyle(.plain)
    }

    private func exportScaleLabel(_ scale: Double) -> String {
        if scale.rounded() == scale {
            return "\(Int(scale))x"
        }
        return "\(scale)x"
    }

    private var artboardPresetSections: [ArtboardPresetSection] {
        [
            ArtboardPresetSection(title: "Phone", presets: [
                ArtboardPreset(section: "Phone", name: "iPhone 17", size: .init(width: 402, height: 874)),
                ArtboardPreset(section: "Phone", name: "iPhone 16 & 17 Pro", size: .init(width: 402, height: 874)),
                ArtboardPreset(section: "Phone", name: "iPhone 16", size: .init(width: 393, height: 852)),
                ArtboardPreset(section: "Phone", name: "iPhone 16 & 17 Pro Max", size: .init(width: 440, height: 956)),
                ArtboardPreset(section: "Phone", name: "iPhone 16 Plus", size: .init(width: 430, height: 932)),
                ArtboardPreset(section: "Phone", name: "iPhone Air", size: .init(width: 420, height: 912)),
                ArtboardPreset(section: "Phone", name: "iPhone 14 & 15 Pro Max", size: .init(width: 430, height: 932)),
                ArtboardPreset(section: "Phone", name: "iPhone 14 & 15 Pro", size: .init(width: 393, height: 852)),
                ArtboardPreset(section: "Phone", name: "iPhone 13 & 14", size: .init(width: 390, height: 844)),
                ArtboardPreset(section: "Phone", name: "iPhone 14 Plus", size: .init(width: 428, height: 926)),
                ArtboardPreset(section: "Phone", name: "Android Compact", size: .init(width: 412, height: 917)),
                ArtboardPreset(section: "Phone", name: "Android Medium", size: .init(width: 700, height: 840))
            ]),
            ArtboardPresetSection(title: "Tablet", presets: [
                ArtboardPreset(section: "Tablet", name: "iPad Pro 11\"", size: .init(width: 834, height: 1194)),
                ArtboardPreset(section: "Tablet", name: "iPad Air", size: .init(width: 820, height: 1180)),
                ArtboardPreset(section: "Tablet", name: "iPad mini", size: .init(width: 744, height: 1133))
            ]),
            ArtboardPresetSection(title: "Desktop", presets: [
                ArtboardPreset(section: "Desktop", name: "Desktop 1440", size: .init(width: 1440, height: 1024)),
                ArtboardPreset(section: "Desktop", name: "Desktop 1280", size: .init(width: 1280, height: 800))
            ]),
            ArtboardPresetSection(title: "Presentation", presets: [
                ArtboardPreset(section: "Presentation", name: "Presentation 16:9", size: .init(width: 1920, height: 1080))
            ]),
            ArtboardPresetSection(title: "Watch", presets: [
                ArtboardPreset(section: "Watch", name: "Apple Watch 45mm", size: .init(width: 396, height: 484))
            ]),
            ArtboardPresetSection(title: "Paper", presets: [
                ArtboardPreset(section: "Paper", name: "A5", size: .init(width: 595, height: 842)),
                ArtboardPreset(section: "Paper", name: "A4", size: .init(width: 794, height: 1123))
            ]),
            ArtboardPresetSection(title: "Social media", presets: [
                ArtboardPreset(section: "Social media", name: "Instagram Post", size: .init(width: 1080, height: 1080)),
                ArtboardPreset(section: "Social media", name: "Story", size: .init(width: 1080, height: 1920))
            ]),
            ArtboardPresetSection(title: "Figma Community", presets: [
                ArtboardPreset(section: "Figma Community", name: "Community Cover", size: .init(width: 1600, height: 900))
            ]),
            ArtboardPresetSection(title: "Archive", presets: [
                ArtboardPreset(section: "Archive", name: "Old iPhone", size: .init(width: 375, height: 667))
            ])
        ]
    }

    private func artboardPresetPicker(selectedSize: Size2D?) -> some View {
        ArtboardPresetPickerView(
            session: session,
            sections: artboardPresetSections,
            selectedSize: selectedSize,
            onSelect: { preset in
                session.setSelectedArtboardPreset(preset)
                session.setTool(.artboard)
            },
            onClearPreset: {
                session.setSelectedArtboardPreset(nil)
                session.setTool(.artboard)
            }
        )
    }

    private func strokeSection(for node: DesignNode) -> InspectorSectionDescriptor {
        inspectorSection(
            title: "边框",
            accessory: AnyView(
                HStack(spacing: 8) {
                    strokeSettingsButton(for: node)
                    layoutHeaderIcon("plus", help: "添加边框") {
                        session.addSelectedStroke()
                    }
                }
            )
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if node.strokes.isEmpty {
                    strokeRow(stroke: EditorCore.StrokeStyle(enabled: false), index: 0, canDelete: false)
                } else {
                    ForEach(Array(node.strokes.enumerated()), id: \.offset) { index, stroke in
                        strokeRow(stroke: stroke, index: index, canDelete: node.strokes.count > 1)
                    }
                }
            }
        }
    }

    private func strokeRow(stroke: EditorCore.StrokeStyle, index: Int, canDelete: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding(
                    get: { stroke.enabled },
                    set: { session.setSelectedStrokeEnabled(at: index, enabled: $0) }
                ))
                .labelsHidden()

                InspectorColorEditor(
                    color: Binding(
                    get: { resolvedColor(stroke.color, variableID: stroke.colorVariableID) },
                        set: { session.setSelectedStrokeColor(at: index, color: $0) }
                    ),
                    opacity: Binding(
                        get: { stroke.opacity },
                        set: { session.setSelectedStrokeOpacity(at: index, opacity: $0) }
                    ),
                    isEnabled: stroke.enabled,
                    showsOpacity: false,
                    showsHex: false,
                    blendMode: Binding(
                        get: { stroke.blendMode },
                        set: { mode in session.updateSelectedStroke(at: index) { $0.blendMode = mode } }
                    ),
                    colorVariableID: stroke.colorVariableID,
                    colorVariables: session.colorVariables,
                    onBindVariable: { session.bindSelectedStrokeColor(at: index, to: $0) },
                    onUnbindVariable: { session.unbindSelectedStrokeColor(at: index) },
                    onCreateVariable: { name, color in
                        if let variable = session.createColorVariable(name: name, color: color) {
                            session.bindSelectedStrokeColor(at: index, to: variable)
                        }
                    }
                )

                effectOpacityField(
                    value: Binding(
                        get: { stroke.opacity * 100 },
                        set: { session.setSelectedStrokeOpacity(at: index, opacity: min(max($0, 0), 100) / 100) }
                    )
                )
                .frame(width: 84)
                .disabled(!stroke.enabled)

                if canDelete {
                    Button {
                        session.removeSelectedStroke(at: index)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.gray.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .help(Text(verbatim: localizedEditorString("删除边框")))
                }
            }

            HStack(spacing: 8) {
                layoutStrokePositionMenu(
                    value: Binding(
                        get: { stroke.position },
                        set: { session.setSelectedStrokePosition(at: index, position: $0) }
                    )
                )
                .frame(width: 104)

                layoutStrokeWidthField(
                    value: Binding(
                        get: { stroke.width },
                        set: { session.setSelectedStrokeWidth(at: index, width: $0) }
                    )
                )
                .frame(width: 84)
            }
        }
        .padding(7)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.gray.opacity(0.06))
        )
    }

    private func strokeSettingsButton(for node: DesignNode) -> some View {
        Button {
            showingStrokeSettings.toggle()
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 14, weight: .regular))
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .help(Text(verbatim: localizedEditorString("边框设置")))
        .popover(isPresented: $showingStrokeSettings, arrowEdge: .trailing) {
            strokeSettingsPopover(for: node)
        }
    }

    private func strokeSettingsPopover(for node: DesignNode) -> some View {
        let stroke = node.strokes.first ?? EditorCore.StrokeStyle()
        let supportsLineCap = node.nodePayload.supportsLineCap
        let supportsLineJoin = node.nodePayload.supportsLineJoin
        let supportsArrowheads = node.nodePayload.supportsArrowheadInspector

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text(verbatim: localizedEditorString("边框设置"))
                    .font(.headline)
                Spacer()
                Button {
                    showingStrokeSettings = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.gray.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }

            strokeSettingsRow(
                title: "端点",
                content: {
                    strokeCapStrip(
                        value: Binding(
                            get: { stroke.lineCap },
                            set: { session.setSelectedStrokeLineCap($0) }
                        )
                    )
                    .disabled(!supportsLineCap)
                    .opacity(supportsLineCap ? 1 : 0.38)
                }
            )

            strokeSettingsRow(
                title: "节点",
                content: {
                    strokeJoinStrip(
                        value: Binding(
                            get: { stroke.lineJoin },
                            set: { session.setSelectedStrokeLineJoin($0) }
                        )
                    )
                    .disabled(!supportsLineJoin)
                    .opacity(supportsLineJoin ? 1 : 0.38)
                }
            )

            if supportsArrowheads {
                strokeSettingsRow(
                    title: "箭头",
                    content: {
                        HStack(spacing: 8) {
                            strokeArrowheadMenu(
                                title: "起点",
                                value: Binding(
                                    get: { stroke.startArrowhead },
                                    set: { session.setSelectedStrokeStartArrowhead($0) }
                                )
                            )

                            strokeArrowheadMenu(
                                title: "终点",
                                value: Binding(
                                    get: { stroke.endArrowhead },
                                    set: { session.setSelectedStrokeEndArrowhead($0) }
                                )
                            )
                        }
                    }
                )
            }

            strokeSettingsRow(
                title: "虚线",
                content: {
                    HStack(spacing: 10) {
                        layoutStrokeDashField(
                            value: Binding(
                                get: { stroke.dashLength },
                                set: { session.setSelectedStrokeDashLength($0) }
                            ),
                            title: "—"
                        )
                        layoutStrokeDashField(
                            value: Binding(
                                get: { stroke.gapLength },
                                set: { session.setSelectedStrokeGapLength($0) }
                            ),
                            title: "0"
                        )
                    }
                }
            )

            editorToggle("在拐角居中", isOn: Binding(
                get: { stroke.centerDashOnCorners },
                set: { session.setSelectedStrokeDashCentered($0) }
            ))
            .toggleStyle(.switch)
        }
        .padding(18)
        .frame(width: 390)
    }

    private func strokeSettingsRow<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 12) {
                Text(verbatim: localizedEditorString(title))
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 52, alignment: .leading)
            content()
        }
    }

    private func textSections(for node: DesignNode, selectedText: TextData) -> [InspectorSectionDescriptor] {
        [
            inspectorSection(title: "内容") {
                TextEditor(text: Binding(
                    get: { selectedText.content },
                    set: { newValue in
                        var updated = selectedText
                        updated.content = newValue
                        session.setSelectedText(updated)
                    }
                ))
                .frame(minHeight: 88)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.secondary.opacity(0.15), lineWidth: 1)
                )
            },
            inspectorSection(title: "字体") {
                VStack(alignment: .leading, spacing: 10) {
                    fontFamilyMenu(
                        usedFontNames: usedFontNamesInCurrentDocument(),
                        value: Binding(
                            get: { selectedText.fontName },
                            set: { newValue in
                                var updated = selectedText
                                updated.fontName = newValue
                                session.setSelectedText(updated)
                            }
                        )
                    )

                    HStack(spacing: 10) {
                        fontStyleMenu(
                            value: Binding(
                                get: { selectedText.fontWeight },
                                set: { newValue in
                                    var updated = selectedText
                                    updated.fontWeight = newValue
                                    session.setSelectedText(updated)
                                }
                            )
                        )

                        effectMetricField(
                            systemIcon: "textformat.size",
                            value: Binding(
                                get: { selectedText.fontSize },
                                set: { newValue in
                                    var updated = selectedText
                                    updated.fontSize = newValue
                                    session.setSelectedText(updated)
                                }
                            ),
                            width: 94
                        )
                    }

                    HStack(spacing: 10) {
                        textHorizontalAlignmentControl(
                            value: Binding(
                                get: { selectedText.horizontalAlignment },
                                set: { newValue in
                                    var updated = selectedText
                                    updated.horizontalAlignment = newValue
                                    session.setSelectedText(updated)
                                }
                            )
                        )

                        textVerticalAlignmentControl(
                            value: Binding(
                                get: { selectedText.verticalAlignment },
                                set: { newValue in
                                    var updated = selectedText
                                    updated.verticalAlignment = newValue
                                    session.setSelectedText(updated)
                                }
                            )
                        )
                    }

                    effectMetricField(
                        label: "行高",
                        value: Binding(
                            get: { selectedText.lineSpacing },
                            set: { newValue in
                                var updated = selectedText
                                updated.lineSpacing = newValue
                                session.setSelectedText(updated)
                            }
                        ),
                        width: 132
                    )

                    Button("Edit in Canvas") {
                        session.beginTextEditing(nodeID: node.id)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        ]
    }

    private func fontFamilyMenu(usedFontNames: [String], value: Binding<String>) -> some View {
        Button {
            showingFontPicker = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "text.alignleft")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                Text(FontFamilyOption.displayName(for: value.wrappedValue))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.gray.opacity(0.14))
            )
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showingFontPicker, arrowEdge: .trailing) {
            FontFamilyPicker(
                selectedFontName: value,
                usedFontNames: usedFontNames,
                isPresented: $showingFontPicker
            )
        }
    }

    private func usedFontNamesInCurrentDocument() -> [String] {
        var names = Set<String>()
        for page in session.document.pages {
            collectUsedFontNames(from: page.rootLayers, into: &names)
        }
        return names.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    private func collectUsedFontNames(from nodes: [DesignNode], into names: inout Set<String>) {
        for node in nodes {
            if case .text(let text) = node.nodePayload {
                let fontName = text.fontName.trimmingCharacters(in: .whitespacesAndNewlines)
                if fontName.isEmpty == false {
                    names.insert(fontName)
                }
            }
            if node.children.isEmpty == false {
                collectUsedFontNames(from: node.children, into: &names)
            }
        }
    }

    private func fontStyleMenu(value: Binding<Double>) -> some View {
        let style = FontStylePreset(presentingWeight: value.wrappedValue)

        return Menu {
            Picker("", selection: Binding(
                get: { style },
                set: { value.wrappedValue = $0.weight }
            )) {
                ForEach(FontStylePreset.allCases, id: \.self) { preset in
                    Text(preset.label).tag(preset)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                Text(style.label)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(width: 142)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.gray.opacity(0.14))
            )
        }
        .buttonStyle(.plain)
    }

    private func textHorizontalAlignmentControl(value: Binding<TextHorizontalAlignment>) -> some View {
        segmentedControl(
            value: value,
            width: 170,
            items: [
                (.left, "text.alignleft"),
                (.center, "text.aligncenter"),
                (.right, "text.alignright"),
                (.justified, "text.justify")
            ]
        )
    }

    private func textVerticalAlignmentControl(value: Binding<TextVerticalAlignment>) -> some View {
        segmentedControl(
            value: value,
            width: 120,
            items: [
                (.top, "arrow.up.to.line"),
                (.middle, "arrow.up.and.down"),
                (.bottom, "arrow.down.to.line")
            ]
        )
    }

    private func segmentedControl<Selection: Hashable>(
        value: Binding<Selection>,
        width: CGFloat,
        items: [(Selection, String)]
    ) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                Button {
                    value.wrappedValue = item.0
                } label: {
                    Image(systemName: item.1)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(value.wrappedValue == item.0 ? Color.white : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(value.wrappedValue == item.0 ? Color.accentColor : Color.clear)

                if index < items.count - 1 {
                    Divider()
                        .opacity(0.35)
                }
            }
        }
        .frame(width: width, height: 32)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.gray.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.black.opacity(0.025), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private enum FontStylePreset: CaseIterable, Hashable {
        case regular
        case medium
        case semibold
        case bold

        init(presentingWeight weight: Double) {
            switch weight {
            case ..<0.15:
                self = .regular
            case ..<0.4:
                self = .medium
            case ..<0.8:
                self = .semibold
            default:
                self = .bold
            }
        }

        var label: String {
            switch self {
            case .regular:
                return "Regular"
            case .medium:
                return "Medium"
            case .semibold:
                return "Semibold"
            case .bold:
                return "Bold"
            }
        }

        var weight: Double {
            switch self {
            case .regular:
                return 0
            case .medium:
                return 0.25
            case .semibold:
                return 0.55
            case .bold:
                return 1
            }
        }
    }

    private func appearanceSections(for node: DesignNode) -> [InspectorSectionDescriptor] {
        let cornerSection: InspectorSectionDescriptor? = {
            guard node.nodePayload.supportsCornerInspector else { return nil }
            return self.cornerSection(for: node)
        }()
        let borderSection = node.nodePayload.supportsStrokeInspector ? strokeSection(for: node) : nil
        let fillSection: InspectorSectionDescriptor? = {
            if case .text = node.nodePayload {
                return textColorSection(for: node)
            }
            // Sketch can keep a serialized fill on an editable Path even
            // when its current contour is open. The fill belongs to the
            // imported node and must remain inspectable; capability based
            // hiding otherwise makes the component appear to have lost its
            // fill property.
            guard node.nodePayload.supportsFillInspector
                || !node.fills.isEmpty else { return nil }
            return self.fillSection(for: node)
        }()
        let isStylelessChild = node.parentID != nil
            && node.fills.isEmpty
            && node.strokes.isEmpty
            && node.effects.isEmpty
        let effectsSections = node.nodePayload.supportsEffectsInspector && !isStylelessChild
            ? effectSections(for: node)
            : []

        if session.selection.selectedNodeIDs.count >= 2 {
            var sections: [InspectorSectionDescriptor] = []
            if let borderSection {
                sections.append(borderSection)
            }
            if let cornerSection {
                sections.append(cornerSection)
            }
            if let fillSection {
                sections.append(fillSection)
            }
            sections.append(contentsOf: effectsSections)
            if session.canApplyBooleanOperation() || session.canFlattenSelectionToPaths() {
                sections.append(
                    inspectorSection(title: "图形合并") {
                        HStack(spacing: 8) {
                            actionChip(label: "Union") { session.applyBooleanOperation(.union) }
                            actionChip(label: "Subtract") { session.applyBooleanOperation(.subtract) }
                            actionChip(label: "Intersect") { session.applyBooleanOperation(.intersect) }
                            actionChip(label: "Difference") { session.applyBooleanOperation(.exclude) }
                            actionChip(label: "Flatten") { session.flattenSelectionToPaths() }
                        }
                    }
                )
            }
            return sections
        }

        var sections: [InspectorSectionDescriptor] = []
        if let borderSection {
            sections.append(borderSection)
        }
        if let cornerSection {
            sections.append(cornerSection)
        }
        if let fillSection {
            sections.append(fillSection)
        }
        sections.append(contentsOf: effectsSections)
        sections.append(
            inspectorSection(title: "转换") {
                actionChip(label: "Convert to Path") {
                    session.convertSelectedNodeToPath()
                }
            }
        )
        return sections
    }

    private func textColorSection(for node: DesignNode) -> InspectorSectionDescriptor {
        let textFill = node.fills.first(where: \.enabled) ?? FillStyle(enabled: true, kind: .solid, color: .hex("#000000"), opacity: 1)

        return inspectorSection(title: "颜色") {
            InspectorColorEditor(
                color: Binding(
                    get: { resolvedColor(textFill.color, variableID: textFill.colorVariableID) },
                    set: { session.setSelectedFillColor($0) }
                ),
                opacity: Binding(
                    get: { textFill.opacity },
                    set: { session.setSelectedFillOpacity($0) }
                ),
                isEnabled: true,
                showsOpacity: true,
                showsHex: true,
                colorVariableID: textFill.colorVariableID,
                colorVariables: session.colorVariables,
                onBindVariable: { session.bindSelectedFillColor(at: 0, to: $0) },
                onUnbindVariable: { session.unbindSelectedFillColor(at: 0) },
                    onCreateVariable: { name, color in
                        if let variable = session.createColorVariable(name: name, color: color) {
                            session.bindSelectedFillColor(at: 0, to: variable)
                        }
                    },
                    onUpdateVariable: { session.updateColorVariable($0) },
                    onDeleteVariable: { session.deleteColorVariable(id: $0) }
            )
        }
    }

    private func fillRow(fill: EditorCore.FillStyle, index: Int, canDelete: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 8) {
                Toggle("", isOn: Binding(
                    get: { fill.enabled },
                    set: { session.setSelectedFillEnabled(at: index, enabled: $0) }
                ))
                .labelsHidden()

                fillKindPicker(fill: fill, index: index)
                    .disabled(!fill.enabled)

                if fill.kind == .radialGradient {
                    radialGradientGeometryControls()
                        .disabled(!fill.enabled)
                }

                effectOpacityField(
                    value: Binding(
                        get: { fill.opacity * 100 },
                        set: { session.setSelectedFillOpacity(at: index, opacity: min(max($0, 0), 100) / 100) }
                    )
                )
                .frame(width: 84)
                .disabled(!fill.enabled)

                if canDelete {
                    Button {
                        session.removeSelectedFill(at: index)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.gray.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .help(Text(verbatim: localizedEditorString("删除填充")))
                }
            }

            switch inspectorFillKind(for: fill) {
            case .solid:
                InspectorColorEditor(
                    color: Binding(
                        get: { resolvedColor(fill.color, variableID: fill.colorVariableID) },
                        set: { session.setSelectedFillColor(at: index, color: $0) }
                    ),
                    opacity: Binding(
                        get: { fill.opacity },
                        set: { session.setSelectedFillOpacity(at: index, opacity: $0) }
                    ),
                    isEnabled: fill.enabled,
                    showsOpacity: false,
                    blendMode: Binding(
                        get: { fill.blendMode },
                        set: { mode in session.updateSelectedFill(at: index) { $0.blendMode = mode } }
                    ),
                    colorVariableID: fill.colorVariableID,
                    colorVariables: session.colorVariables,
                    onBindVariable: { session.bindSelectedFillColor(at: index, to: $0) },
                    onUnbindVariable: { session.unbindSelectedFillColor(at: index) },
                    onCreateVariable: { name, color in
                        if let variable = session.createColorVariable(name: name, color: color) {
                            session.bindSelectedFillColor(at: index, to: variable)
                        }
                    },
                    onUpdateVariable: { session.updateColorVariable($0) },
                    onDeleteVariable: { session.deleteColorVariable(id: $0) }
                )
            case .linearGradient, .radialGradient, .angularGradient:
                gradientFillControls(fill: fill, index: index)
                    .disabled(!fill.enabled)
            case .pattern:
                patternFillControls(fill: fill, index: index)
                    .disabled(!fill.enabled)
            case .image:
                imageFillControls(fill: fill, index: index)
                    .disabled(!fill.enabled)
            }
        }
        .padding(7)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.gray.opacity(0.07))
        )
    }

    private func cornerAccessoryToggleButton<Label: View>(
        isSelected: Bool,
        help: String,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button(action: action) {
            label()
                .frame(width: 24, height: 24)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
        }
        .buttonStyle(.plain)
        .help(Text(verbatim: localizedEditorString(help)))
    }

    private func cornerSmoothingControl(value: Binding<Double>, isEnabled: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(verbatim: localizedEditorString("平滑"))
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 84, alignment: .leading)

            Slider(value: value, in: 0...1)
                .frame(maxWidth: .infinity)
                .disabled(!isEnabled)

            Text("\(Int((value.wrappedValue * 100).rounded()))%")
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
        }
        .opacity(isEnabled ? 1 : 0.55)
    }

    private func cornerStyleMenu(value: Binding<RectangleData.CornerStyle>) -> some View {
        Menu {
            Picker("", selection: value) {
                Label(title: { Text(verbatim: localizedEditorString("自动")) }, icon: { cornerStyleMenuIcon(for: .auto) })
                    .tag(RectangleData.CornerStyle.auto)
                Label(title: { Text(verbatim: localizedEditorString("圆角")) }, icon: { cornerStyleMenuIcon(for: .rounded) })
                    .tag(RectangleData.CornerStyle.rounded)
                Label(title: { Text(verbatim: localizedEditorString("平滑")) }, icon: { cornerStyleMenuIcon(for: .smooth) })
                    .tag(RectangleData.CornerStyle.smooth)
            }
            .pickerStyle(.inline)
            Divider()
            Picker("", selection: value) {
                Label(title: { Text(verbatim: localizedEditorString("成角度")) }, icon: { cornerStyleMenuIcon(for: .angled) })
                    .tag(RectangleData.CornerStyle.angled)
                Label(title: { Text(verbatim: localizedEditorString("内直角")) }, icon: { cornerStyleMenuIcon(for: .insideSquare) })
                    .tag(RectangleData.CornerStyle.insideSquare)
                Label(title: { Text(verbatim: localizedEditorString("内弧")) }, icon: { cornerStyleMenuIcon(for: .insideArc) })
                    .tag(RectangleData.CornerStyle.insideArc)
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                cornerStyleIcon(value.wrappedValue)
                Text(verbatim: localizedEditorString(cornerStyleLabel(for: value.wrappedValue)))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(width: 172)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.gray.opacity(0.14))
            )
        }
        .buttonStyle(.plain)
    }

    /// Sketch's ShapePath corner styles are serialized as integers, unlike
    /// RectangleData's local enum. Keep the raw value at the document boundary
    /// so importing a newer, unknown Sketch value cannot be destructively
    /// converted to a guessed style.
    private func pathCornerStyleMenu(value: Binding<Int>) -> some View {
        Menu {
            Button { value.wrappedValue = -1 } label: { editorLabel("自动", systemImage: "sparkles") }
            Button { value.wrappedValue = 0 } label: { Text(verbatim: localizedEditorString("圆角")) }
            Button { value.wrappedValue = 1 } label: { Text(verbatim: localizedEditorString("平滑")) }
            Divider()
            Button { value.wrappedValue = 2 } label: { Text(verbatim: localizedEditorString("成角度")) }
            Button { value.wrappedValue = 3 } label: { Text(verbatim: localizedEditorString("内直角")) }
            Button { value.wrappedValue = 4 } label: { Text(verbatim: localizedEditorString("内弧")) }
        } label: {
            HStack(spacing: 8) {
                cornerStyleIcon(pathCornerStyleVisual(for: value.wrappedValue))
                Text(verbatim: localizedEditorString(pathCornerStyleLabel(for: value.wrappedValue)))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.gray.opacity(0.14))
            )
        }
        .buttonStyle(.plain)
    }

    private func pathCornerStyleLabel(for rawStyle: Int) -> String {
        switch rawStyle {
        case -1: return "自动"
        case 0: return "圆角"
        case 1: return "平滑"
        case 2: return "成角度"
        case 3: return "内直角"
        case 4: return "内弧"
        default: return localizedEditorFormat("原始角样式 %@", String(rawStyle))
        }
    }

    private func pathCornerStyleVisual(for rawStyle: Int) -> RectangleData.CornerStyle {
        switch rawStyle {
        case -1: return .auto
        case 0: return .rounded
        case 1: return .smooth
        case 2: return .angled
        case 3: return .insideSquare
        case 4: return .insideArc
        default: return .rounded
        }
    }

    private func fillKindPicker(fill: EditorCore.FillStyle, index: Int) -> some View {
        Picker("", selection: Binding(
            get: { inspectorFillKind(for: fill) },
            set: { session.setSelectedFillKind(at: index, kind: $0) }
        )) {
            editorLabel("纯色", systemImage: fillKindIconName(for: .solid))
                .tag(EditorCore.FillKind.solid)
            editorLabel("线性渐变", systemImage: fillKindIconName(for: .linearGradient))
                .tag(EditorCore.FillKind.linearGradient)
            editorLabel("径向渐变", systemImage: fillKindIconName(for: .radialGradient))
                .tag(EditorCore.FillKind.radialGradient)
            editorLabel("角向渐变", systemImage: fillKindIconName(for: .angularGradient))
                .tag(EditorCore.FillKind.angularGradient)
            editorLabel("图案", systemImage: fillKindIconName(for: .pattern))
                .tag(EditorCore.FillKind.pattern)
            editorLabel("图片", systemImage: fillKindIconName(for: .image))
                .tag(EditorCore.FillKind.image)
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(width: 144)
    }

    private func inspectorFillKind(for fill: EditorCore.FillStyle) -> EditorCore.FillKind {
        if fill.pattern.image != nil {
            return .image
        }
        return fill.kind
    }

    private func fillKindIconName(for kind: EditorCore.FillKind) -> String {
        switch kind {
        case .solid:
            return "drop.fill"
        case .linearGradient:
            return "rectangle.on.rectangle.angled"
        case .radialGradient:
            return "circle.lefthalf.filled"
        case .angularGradient:
            return "circle.dotted"
        case .pattern:
            return "checkerboard.rectangle"
        case .image:
            return "photo"
        }
    }

    private func imageContentModeMenu(value: Binding<ImageContentMode>) -> some View {
        Menu {
            Picker("", selection: value) {
                Label(title: { Text(verbatim: localizedEditorString("适应")) }, icon: { Image(systemName: "aspectratio") })
                    .tag(ImageContentMode.fit)
                Label(title: { Text(verbatim: localizedEditorString("填充")) }, icon: { Image(systemName: "arrow.up.left.and.arrow.down.right") })
                    .tag(ImageContentMode.fill)
                Label(title: { Text(verbatim: localizedEditorString("裁剪")) }, icon: { Image(systemName: "crop") })
                    .tag(ImageContentMode.crop)
                Label(title: { Text(verbatim: localizedEditorString("平铺")) }, icon: { Image(systemName: "square.grid.2x2") })
                    .tag(ImageContentMode.tile)
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: imageContentModeSystemIconName(for: value.wrappedValue))
                    .font(.system(size: 14, weight: .regular))
                    .frame(width: 18, height: 18)
                Text(verbatim: localizedEditorString(imageContentModeLabel(for: value.wrappedValue)))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(width: 172)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.gray.opacity(0.14))
            )
        }
        .buttonStyle(.plain)
    }

    private func imageContentModeLabel(for mode: ImageContentMode) -> String {
        switch mode {
        case .fit:
            return "适应"
        case .fill:
            return "填充"
        case .crop:
            return "裁剪"
        case .tile:
            return "平铺"
        }
    }

    private func imageContentModeSystemIconName(for mode: ImageContentMode) -> String {
        switch mode {
        case .fit:
            return "aspectratio"
        case .fill:
            return "arrow.up.left.and.arrow.down.right"
        case .crop:
            return "crop"
        case .tile:
            return "square.grid.2x2"
        }
    }

    private func imageAdjustmentSlider(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        displayValue: @escaping (Double) -> String
    ) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: localizedEditorString(title))
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 92, alignment: .leading)

            Slider(value: value, in: range)
                .frame(maxWidth: .infinity)

            Text(displayValue(value.wrappedValue))
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 68, alignment: .trailing)
        }
    }

    private func replaceSelectedImage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "Replace"
        panel.message = "Select a replacement image."

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let current = session.selectedImage()
            let image = ImageData(
                assetID: current?.assetID,
                fileName: url.lastPathComponent,
                data: data,
                contentMode: current?.contentMode ?? .fit,
                adjustments: current?.adjustments ?? .init()
            )
            session.setSelectedImage(image)
        } catch {
            print("Failed to replace image: \(error)")
        }
    }

    private func replaceSelectedFillImage(at index: Int) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "Replace"
        panel.message = "Select an image for this fill."

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            session.updateSelectedFill(at: index) { fill in
                fill.kind = .image
                fill.pattern.image = ImageData(
                    fileName: url.lastPathComponent,
                    data: data,
                    contentMode: .fill
                )
            }
        } catch {
            print("Failed to replace fill image: \(error)")
        }
    }

    private func effectKindLabel(for kind: EditorCore.EffectStyle.Kind) -> String {
        switch kind {
        case .shadow:
            return "阴影"
        case .innerShadow:
            return "内阴影"
        case .glass:
            return "玻璃"
        case .fade:
            return "淡化"
        case .layerBlur:
            return "图层模糊"
        case .backgroundBlur:
            return "背景模糊"
        case .motionBlur:
            return "运动模糊"
        case .zoomBlur:
            return "缩放模糊"
        }
    }

    private func effectKindIcon(for kind: EditorCore.EffectStyle.Kind) -> some View {
        Image(systemName: effectKindSystemIconName(for: kind))
            .font(.system(size: 14, weight: .regular))
            .frame(width: 18, height: 18)
    }

    private func effectKindSystemIconName(for kind: EditorCore.EffectStyle.Kind) -> String {
        switch kind {
        case .shadow:
            return "drop.fill"
        case .innerShadow:
            return "arrow.down.right.and.arrow.up.left"
        case .glass:
            return "capsule.portrait.fill"
        case .fade:
            return "circle.lefthalf.filled"
        case .layerBlur:
            return "circle.dashed"
        case .backgroundBlur:
            return "square.stack.3d.down.right"
        case .motionBlur:
            return "arrow.left.and.right"
        case .zoomBlur:
            return "arrow.up.left.and.arrow.down.right"
        }
    }

    private func gradientFillControls(fill: EditorCore.FillStyle, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                if fill.kind == .linearGradient {
                    effectMetricField(
                        label: "角度",
                        value: Binding(
                            get: { fill.gradient.angle },
                            set: { session.setSelectedGradientAngle(at: index, angle: $0) }
                        ),
                        width: 104
                    )
                } else if fill.kind != .radialGradient {
                    effectMetricField(
                        label: "X",
                        value: Binding(
                            get: { fill.gradient.centerX * 100 },
                            set: { session.setSelectedGradientCenterX(at: index, centerX: $0 / 100) }
                        ),
                        width: 70
                    )
                    effectMetricField(
                        label: "Y",
                        value: Binding(
                            get: { fill.gradient.centerY * 100 },
                            set: { session.setSelectedGradientCenterY(at: index, centerY: $0 / 100) }
                        ),
                        width: 70
                    )
                    effectMetricField(
                        label: "R",
                        value: Binding(
                            get: { fill.gradient.radius * 100 },
                            set: { session.setSelectedGradientRadius(at: index, radius: $0 / 100) }
                        ),
                        width: 70
                    )
                }

                Spacer(minLength: 0)

                Button {
                    session.reverseSelectedGradientStops(at: index)
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.gray.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: localizedEditorString("反转渐变")))

                Button {
                    session.addSelectedGradientStop(at: index)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.gray.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: localizedEditorString("添加色标")))
            }

            ForEach(Array(fill.gradient.stops.enumerated()), id: \.offset) { stopIndex, stop in
                gradientStopRow(stop: stop, fillIndex: index, stopIndex: stopIndex, canDelete: fill.gradient.stops.count > 2)
            }
        }
    }

    private func gradientStopRow(
        stop: EditorCore.GradientStop,
        fillIndex: Int,
        stopIndex: Int,
        canDelete: Bool
    ) -> some View {
        HStack(spacing: 7) {
            InspectorColorEditor(
                color: Binding(
                    get: { resolvedColor(stop.color, variableID: stop.colorVariableID) },
                    set: { session.setSelectedGradientStopColor(fillIndex: fillIndex, stopIndex: stopIndex, color: $0) }
                ),
                opacity: Binding(
                    get: { stop.opacity },
                    set: { session.setSelectedGradientStopOpacity(fillIndex: fillIndex, stopIndex: stopIndex, opacity: $0) }
                ),
                isEnabled: true,
                showsOpacity: false,
                colorVariableID: stop.colorVariableID,
                colorVariables: session.colorVariables,
                onBindVariable: { session.bindSelectedGradientStopColor(fillIndex: fillIndex, stopIndex: stopIndex, to: $0) },
                onUnbindVariable: { session.unbindSelectedGradientStopColor(fillIndex: fillIndex, stopIndex: stopIndex) },
                onCreateVariable: { name, color in
                    if let variable = session.createColorVariable(name: name, color: color) {
                        session.bindSelectedGradientStopColor(fillIndex: fillIndex, stopIndex: stopIndex, to: variable)
                    }
                }
            )

            effectMetricField(
                label: "%",
                value: Binding(
                    get: { stop.position * 100 },
                    set: { session.setSelectedGradientStopPosition(fillIndex: fillIndex, stopIndex: stopIndex, position: $0 / 100) }
                ),
                width: 72
            )

            if canDelete {
                Button {
                    session.removeSelectedGradientStop(fillIndex: fillIndex, stopIndex: stopIndex)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.gray.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: localizedEditorString("删除色标")))
            }
        }
    }

    private func patternFillControls(fill: EditorCore.FillStyle, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Picker("", selection: Binding(
                    get: { fill.pattern.kind },
                    set: { session.setSelectedPatternKind(at: index, kind: $0) }
                )) {
                    Text(verbatim: localizedEditorString("棋盘")).tag(EditorCore.PatternFillKind.checkerboard)
                    Text(verbatim: localizedEditorString("条纹")).tag(EditorCore.PatternFillKind.stripes)
                    Text(verbatim: localizedEditorString("圆点")).tag(EditorCore.PatternFillKind.dots)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 82)

                effectMetricField(
                    label: "S",
                    value: Binding(
                        get: { fill.pattern.scale },
                        set: { session.setSelectedPatternScale(at: index, scale: $0) }
                    ),
                    width: 70
                )

                effectMetricField(
                    label: "角度",
                    value: Binding(
                        get: { fill.pattern.angle },
                        set: { session.setSelectedPatternAngle(at: index, angle: $0) }
                    ),
                    width: 96
                )
            }

            HStack(spacing: 7) {
                InspectorColorEditor(
                    color: Binding(
                        get: { fill.pattern.foregroundColor },
                        set: { session.setSelectedPatternForegroundColor(at: index, color: $0) }
                    ),
                    opacity: .constant(fill.pattern.foregroundOpacity),
                    isEnabled: true,
                    showsOpacity: false
                )
                Text(verbatim: localizedEditorString("前景"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                InspectorColorEditor(
                    color: Binding(
                        get: { fill.pattern.backgroundColor },
                        set: { session.setSelectedPatternBackgroundColor(at: index, color: $0) }
                    ),
                    opacity: .constant(fill.pattern.backgroundOpacity),
                    isEnabled: true,
                    showsOpacity: false
                )
                Text(verbatim: localizedEditorString("背景"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func imageFillControls(fill: EditorCore.FillStyle, index: Int) -> some View {
        ImageFillControlsView(
            session: session,
            fill: fill,
            index: index,
            onReplace: { replaceSelectedFillImage(at: index) }
        )
    }

    private func effectSections(for node: DesignNode) -> [InspectorSectionDescriptor] {
        let shadowSection = effectSection(for: node, kind: .shadow, title: "阴影")
        let innerShadowSection = node.nodePayload.supportsInnerShadowInspector
            ? effectSection(for: node, kind: .innerShadow, title: "内阴影")
            : nil
        let sketchEffectSection = sketchEffectSection(for: node)
        return [shadowSection] + (innerShadowSection.map { [$0] } ?? []) + [sketchEffectSection]
    }

    private func sketchEffectSection(for node: DesignNode) -> InspectorSectionDescriptor {
        let sketchEffects = node.effects.filter { $0.kind.isSketchEffect && $0.kind.isMetalRenderable }
        let accessory = AnyView(
            Menu {
                // Sketch exposes the complete effect family from the section
                // add button; do not force a single default effect here.
                ForEach([
                    EditorCore.EffectStyle.Kind.glass,
                    .fade,
                    .layerBlur,
                    .backgroundBlur,
                    .motionBlur,
                    .zoomBlur
                ], id: \.self) { kind in
                    Button {
                        session.addSelectedEffect(kind)
                    } label: {
                        editorLabel(effectKindLabel(for: kind), systemImage: effectKindSystemIconName(for: kind))
                    }
                }
            } label: {
                layoutHeaderIcon("plus", help: "添加效果")
            }
            .menuIndicator(.hidden)
        )

        return inspectorSection(title: "效果", accessory: accessory) {
            VStack(alignment: .leading, spacing: 10) {
                if sketchEffects.isEmpty {
                    Text(verbatim: localizedEditorString("点击 + 添加效果"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                } else {
                    ForEach(Array(sketchEffects.enumerated()), id: \.offset) { index, effect in
                        sketchEffectRow(
                            effect: effectBinding(for: effect.kind, index: index, fallback: effect),
                            index: index,
                            canDelete: true
                        )
                    }
                }
            }
        }
    }

    private func effectSection(for node: DesignNode, kind: EditorCore.EffectStyle.Kind, title: String) -> InspectorSectionDescriptor {
        let accessory = AnyView(
            layoutHeaderIcon("plus", help: localizedEditorFormat("添加%@", localizedEditorString(title))) {
                session.addSelectedEffect(kind)
            }
        )

        return inspectorSection(title: title, accessory: accessory) {
            let effects = node.effects.filter { $0.kind == kind }
            VStack(alignment: .leading, spacing: 10) {
                if effects.isEmpty {
                    Text(verbatim: localizedEditorFormat("点击 + 添加%@", localizedEditorString(title)))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                } else {
                    ForEach(Array(effects.enumerated()), id: \.offset) { index, effect in
                        effectRow(
                            effect: effectBinding(for: kind, index: index, fallback: effect),
                            kind: kind,
                            index: index,
                            canDelete: true
                        )
                    }
                }
            }
        }
    }

    private func effectRow(effect: Binding<EditorCore.EffectStyle>, kind: EditorCore.EffectStyle.Kind, index: Int, canDelete: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Toggle("", isOn: Binding(
                    get: { effect.wrappedValue.enabled },
                    set: { session.setSelectedEffectEnabled(of: kind, at: index, enabled: $0) }
                ))
                .labelsHidden()

                InspectorColorEditor(
                    color: Binding(
                        get: { resolvedColor(effect.wrappedValue.color, variableID: effect.wrappedValue.colorVariableID) },
                        set: { effect.wrappedValue.color = $0 }
                    ),
                    opacity: Binding(
                        get: { effect.wrappedValue.opacity },
                        set: { effect.wrappedValue.opacity = $0 }
                    ),
                    isEnabled: effect.wrappedValue.enabled,
                    showsOpacity: false,
                    blendMode: Binding(
                        get: { effect.wrappedValue.blendMode },
                        set: { effect.wrappedValue.blendMode = $0 }
                    )
                )

                effectOpacityField(
                    value: Binding(
                        get: { effect.wrappedValue.opacity * 100 },
                        set: { effect.wrappedValue.opacity = min(max($0, 0), 100) / 100 }
                    )
                )

                Spacer(minLength: 0)

                if canDelete {
                    Button {
                        session.removeSelectedEffect(of: kind, at: index)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.gray.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .help(Text(verbatim: localizedEditorString("删除效果")))
                }
            }

            HStack(spacing: 8) {
                effectMetricField(
                    label: "X",
                    value: Binding(
                        get: { effect.wrappedValue.offsetX },
                        set: { effect.wrappedValue.offsetX = $0 }
                    ),
                    width: 76
                )
                effectMetricField(
                    label: "Y",
                    value: Binding(
                        get: { effect.wrappedValue.offsetY },
                        set: { effect.wrappedValue.offsetY = $0 }
                    ),
                    width: 76
                )
                effectMetricField(
                    systemIcon: "circle.grid.3x3",
                    value: Binding(
                        get: { effect.wrappedValue.blur },
                        set: { effect.wrappedValue.blur = max($0, 0) }
                    ),
                    width: 76
                )
                effectMetricField(
                    systemIcon: "arrow.up.left.and.arrow.down.right",
                    value: Binding(
                        get: { effect.wrappedValue.spread },
                        set: { effect.wrappedValue.spread = $0 }
                    ),
                    width: 76
                )
            }
        }
    }

    private func sketchEffectRow(effect: Binding<EditorCore.EffectStyle>, index: Int, canDelete: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Toggle("", isOn: Binding(
                    get: { effect.wrappedValue.enabled },
                    set: { effect.wrappedValue.enabled = $0 }
                ))
                .labelsHidden()

                sketchEffectKindMenu(effect: effect)

                Spacer(minLength: 0)

                if canDelete {
                    Button {
                        session.removeSelectedEffect(of: effect.wrappedValue.kind, at: index)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.gray.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .help(Text(verbatim: localizedEditorString("删除效果")))
                }
            }

            HStack(spacing: 8) {
                switch effect.wrappedValue.kind {
                case .glass, .fade:
                    effectOpacityField(
                        value: Binding(
                            get: { effect.wrappedValue.opacity * 100 },
                            set: { effect.wrappedValue.opacity = min(max($0, 0), 100) / 100 }
                        )
                    )
                    .frame(width: 84)
                case .layerBlur, .backgroundBlur, .motionBlur, .zoomBlur:
                    effectMetricField(
                        systemIcon: "circle.grid.3x3",
                        value: Binding(
                            get: { effect.wrappedValue.blur },
                            set: { effect.wrappedValue.blur = max($0, 0) }
                        ),
                        width: 84
                    )
                    effectOpacityField(
                        value: Binding(
                            get: { effect.wrappedValue.opacity * 100 },
                            set: { effect.wrappedValue.opacity = min(max($0, 0), 100) / 100 }
                        )
                    )
                    .frame(width: 84)
                default:
                    effectMetricField(
                        label: "X",
                        value: Binding(
                            get: { effect.wrappedValue.offsetX },
                            set: { effect.wrappedValue.offsetX = $0 }
                        ),
                        width: 76
                    )
                    effectMetricField(
                        label: "Y",
                        value: Binding(
                            get: { effect.wrappedValue.offsetY },
                            set: { effect.wrappedValue.offsetY = $0 }
                        ),
                        width: 76
                    )
                    effectMetricField(
                        systemIcon: "circle.grid.3x3",
                        value: Binding(
                            get: { effect.wrappedValue.blur },
                            set: { effect.wrappedValue.blur = max($0, 0) }
                        ),
                        width: 76
                    )
                    effectMetricField(
                        systemIcon: "arrow.up.left.and.arrow.down.right",
                        value: Binding(
                            get: { effect.wrappedValue.spread },
                            set: { effect.wrappedValue.spread = $0 }
                        ),
                        width: 76
                    )
                }
            }
        }
    }

    private func sketchEffectKindMenu(effect: Binding<EditorCore.EffectStyle>) -> some View {
        Menu {
            Picker("", selection: Binding(
                get: { effect.wrappedValue.kind },
                set: { effect.wrappedValue.kind = $0 }
            )) {
                Label(title: { Text(verbatim: localizedEditorString("阴影")) }, icon: { effectKindIcon(for: .shadow) })
                    .tag(EditorCore.EffectStyle.Kind.shadow)
                Label(title: { Text(verbatim: localizedEditorString("内阴影")) }, icon: { effectKindIcon(for: .innerShadow) })
                    .tag(EditorCore.EffectStyle.Kind.innerShadow)
                Divider()
                Label(title: { Text(verbatim: localizedEditorString("玻璃")) }, icon: { effectKindIcon(for: .glass) })
                    .tag(EditorCore.EffectStyle.Kind.glass)
                Label(title: { Text(verbatim: localizedEditorString("淡化")) }, icon: { effectKindIcon(for: .fade) })
                    .tag(EditorCore.EffectStyle.Kind.fade)
                Label(title: { Text(verbatim: localizedEditorString("图层模糊")) }, icon: { effectKindIcon(for: .layerBlur) })
                    .tag(EditorCore.EffectStyle.Kind.layerBlur)
                Label(title: { Text(verbatim: localizedEditorString("背景模糊")) }, icon: { effectKindIcon(for: .backgroundBlur) })
                    .tag(EditorCore.EffectStyle.Kind.backgroundBlur)
                Label(title: { Text(verbatim: localizedEditorString("运动模糊")) }, icon: { effectKindIcon(for: .motionBlur) })
                    .tag(EditorCore.EffectStyle.Kind.motionBlur)
                Label(title: { Text(verbatim: localizedEditorString("缩放模糊")) }, icon: { effectKindIcon(for: .zoomBlur) })
                    .tag(EditorCore.EffectStyle.Kind.zoomBlur)
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                effectKindIcon(for: effect.wrappedValue.kind)
                Text(verbatim: localizedEditorString(effectKindLabel(for: effect.wrappedValue.kind)))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(width: 172, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.gray.opacity(0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(Color.black.opacity(0.025), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func effectBinding(
        for kind: EditorCore.EffectStyle.Kind,
        index: Int,
        fallback: EditorCore.EffectStyle? = nil
    ) -> Binding<EditorCore.EffectStyle> {
        Binding(
            get: {
                if let effect = session.selectedEffects(of: kind).enumerated().first(where: { $0.offset == index })?.element {
                    return effect
                }
                return fallback ?? EditorCore.EffectStyle(kind: kind)
            },
            set: { newValue in
                session.replaceSelectedEffect(newValue, of: kind, at: index)
            }
        )
    }

    private func effectOpacityField(value: Binding<Double>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkerboard.rectangle")
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            DeferredInspectorNumberField(
                value: value,
                integerOnly: false
            )
            Text("%")
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: 84, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.gray.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.black.opacity(0.025), lineWidth: 1)
        )
    }

    private func effectMetricField(
        label: String? = nil,
        systemIcon: String? = nil,
        value: Binding<Double>,
        width: CGFloat
    ) -> some View {
        HStack(spacing: 6) {
            if let label {
                Text(verbatim: localizedEditorString(label))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(width: label == "角度" ? 42 : 18, alignment: .leading)
            } else if let systemIcon {
                Image(systemName: systemIcon)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
            }

            DeferredInspectorNumberField(value: value, integerOnly: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: width, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.gray.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.black.opacity(0.025), lineWidth: 1)
        )
    }

    private func geometryLayoutFields(for node: DesignNode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                layoutDimensionField(
                    title: "W",
                    value: Binding(
                        get: { node.bounds.size.width },
                        set: { newValue in
                            session.resizeSelectedNode(to: .init(width: newValue, height: node.bounds.size.height))
                        }
                    )
                )

                layoutDimensionField(
                    title: "H",
                    value: Binding(
                        get: { node.bounds.size.height },
                        set: { newValue in
                            session.resizeSelectedNode(to: .init(width: node.bounds.size.width, height: newValue))
                        }
                    )
                )

                layoutIconButton(node.lockedProportions ? "lock.fill" : "lock") {
                    session.toggleSelectedNodeLockedProportions()
                }

                layoutIconButton("arrow.up.left.and.arrow.down.right") {
                    if showingScaleSettingsNodeID == node.id {
                        showingScaleSettingsNodeID = nil
                    } else {
                        showingScaleSettingsNodeID = node.id
                        scalePercent = 100
                        scaleAnchor = .topLeft
                    }
                }
            }

            if showingScaleSettingsNodeID == node.id {
                scaleSettingsPanel()
            }

            HStack(spacing: 8) {
                layoutSizingMenu(
                    value: Binding(
                        get: { node.layoutWidthSizing },
                        set: { newValue in session.setSelectedNodeWidthSizing(newValue) }
                    ),
                    options: layoutSizingOptions(for: node)
                )

                layoutSizingMenu(
                    value: Binding(
                        get: { node.layoutHeightSizing },
                        set: { newValue in session.setSelectedNodeHeightSizing(newValue) }
                    ),
                    options: layoutSizingOptions(for: node)
                )
            }

            if session.document.parentNode(of: node.id)?.stackLayout != nil {
                if node.layoutWidthSizing != .fixed {
                    HStack(spacing: 8) {
                        optionalLayoutLimitField("Min W", value: node.layoutMinWidth) { value in
                            session.setSelectedNodeLayoutLimits(minWidth: value, maxWidth: node.layoutMaxWidth, minHeight: node.layoutMinHeight, maxHeight: node.layoutMaxHeight)
                        }
                        optionalLayoutLimitField("Max W", value: node.layoutMaxWidth) { value in
                            session.setSelectedNodeLayoutLimits(minWidth: node.layoutMinWidth, maxWidth: value, minHeight: node.layoutMinHeight, maxHeight: node.layoutMaxHeight)
                        }
                    }
                }
                if node.layoutHeightSizing != .fixed {
                    HStack(spacing: 8) {
                        optionalLayoutLimitField("Min H", value: node.layoutMinHeight) { value in
                            session.setSelectedNodeLayoutLimits(minWidth: node.layoutMinWidth, maxWidth: node.layoutMaxWidth, minHeight: value, maxHeight: node.layoutMaxHeight)
                        }
                        optionalLayoutLimitField("Max H", value: node.layoutMaxHeight) { value in
                            session.setSelectedNodeLayoutLimits(minWidth: node.layoutMinWidth, maxWidth: node.layoutMaxWidth, minHeight: node.layoutMinHeight, maxHeight: value)
                        }
                    }
                }
            }
        }
    }

    private func scaleSettingsPanel() -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: localizedEditorString("布局 · 缩放"))
                        .font(.headline)
                    Text(scaleAnchorDescription(scaleAnchor))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                scalePercentField
            }

            HStack(alignment: .top, spacing: 14) {
                scaleAnchorGrid

                Spacer(minLength: 0)

                Button {
                    showingScaleSettingsNodeID = nil
                } label: {
                    Text(verbatim: localizedEditorString("完成"))
                        .font(.headline.weight(.semibold))
                        .frame(width: 110, height: 40)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.accentColor)
                )
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.black.opacity(0.05), lineWidth: 1)
        )
    }

    private var scalePercentField: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)

            DeferredInspectorNumberField(
                value: Binding(
                    get: { scalePercent },
                    set: { newValue in
                        let sanitized = max(newValue, 1)
                        let factor = sanitized / max(scalePercent, 0.0001)
                        scalePercent = sanitized
                        if showingScaleSettingsNodeID != nil {
                            session.scaleSelectedNode(by: factor, anchoredAt: scaleAnchor)
                        }
                    }
                ),
                integerOnly: false,
                placeholder: "100"
            )

            Text("%")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: 140)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.gray.opacity(0.12))
        )
    }

    private var scaleAnchorGrid: some View {
        let columns = Array(repeating: GridItem(.fixed(14), spacing: 4), count: 3)
        return VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(ScaleAnchor.allCases, id: \.self) { anchor in
                    Button {
                        scaleAnchor = anchor
                    } label: {
                        Circle()
                            .fill(scaleAnchor == anchor ? Color.accentColor : Color.gray.opacity(0.28))
                            .frame(width: 12, height: 12)
                    }
                    .buttonStyle(.plain)
                    .frame(width: 16, height: 16)
                }
            }

            Text(scaleAnchorDescription(scaleAnchor))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func scaleAnchorDescription(_ anchor: ScaleAnchor) -> String {
        switch anchor {
        case .topLeft:
            return "从左上角扩展"
        case .top:
            return "从顶部中心扩展"
        case .topRight:
            return "从右上角扩展"
        case .left:
            return "从左侧中心扩展"
        case .center:
            return "从中心扩展"
        case .right:
            return "从右侧中心扩展"
        case .bottomLeft:
            return "从左下角扩展"
        case .bottom:
            return "从底部中心扩展"
        case .bottomRight:
            return "从右下角扩展"
        }
    }

    private func layoutCoordinateField(title: String, value: Binding<Double>) -> some View {
        return HStack(spacing: 5) {
            Text(verbatim: localizedEditorString(title))
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .leading)

            DeferredInspectorNumberField(
                value: value,
                integerOnly: true
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(width: 104)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.gray.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.black.opacity(0.025), lineWidth: 1)
        )
    }

    private func layoutRotationField(value: Binding<Double>) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .leading)

            DeferredInspectorNumberField(
                value: value,
                integerOnly: false
            )

            Text("°")
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(width: 104)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.gray.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.black.opacity(0.025), lineWidth: 1)
        )
    }

    private func layoutAlignmentBar(for node: DesignNode) -> some View {
        let canAlign = session.canAlignSelectedNode()
        let canDistribute = session.canDistributeSelectedNodesHorizontally()

        return HStack(spacing: 4) {
            alignmentButton(
                resourceName: "align-start-vertical",
                help: "水平左对齐",
                isEnabled: canAlign
            ) {
                session.alignSelectedNode(.left)
            }

            alignmentButton(
                resourceName: "align-center-vertical",
                help: "水平居中对齐",
                isEnabled: canAlign
            ) {
                session.alignSelectedNode(.horizontalCenter)
            }

            alignmentButton(
                resourceName: "align-end-vertical",
                help: "水平右对齐",
                isEnabled: canAlign
            ) {
                session.alignSelectedNode(.right)
            }

            alignmentButton(
                resourceName: "align-start-horizontal",
                help: "垂直顶部对齐",
                isEnabled: canAlign
            ) {
                session.alignSelectedNode(.top)
            }

            alignmentButton(
                resourceName: "align-center-horizontal",
                help: "垂直居中对齐",
                isEnabled: canAlign
            ) {
                session.alignSelectedNode(.verticalCenter)
            }

            alignmentButton(
                resourceName: "align-end-horizontal",
                help: "垂直底部对齐",
                isEnabled: canAlign
            ) {
                session.alignSelectedNode(.bottom)
            }

            Divider()
                .frame(height: 18)
                .padding(.horizontal, 2)

            alignmentButton(
                resourceName: "align-horizontal-distribute-center",
                help: "水平等距分布",
                isEnabled: canDistribute
            ) {
                session.distributeSelectedNodesHorizontally()
            }

            alignmentButton(
                resourceName: "align-vertical-distribute-center",
                help: "垂直等距分布",
                isEnabled: canDistribute
            ) {
                session.distributeSelectedNodesVertically()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(Text(verbatim: localizedEditorString(canAlign ? "对齐到父容器" : "Select a layer inside a frame")))
    }

    private func alignmentButton(
        resourceName: String,
        help: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            if let image = lucideIcon(named: resourceName) {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 15, height: 15)
            } else {
                Color.clear.frame(width: 18, height: 18)
            }
        }
        .foregroundStyle(isEnabled ? Color.primary.opacity(0.72) : Color.secondary.opacity(0.60))
        .frame(width: 20, height: 20)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isEnabled ? Color.gray.opacity(0.12) : Color.gray.opacity(0.085))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Color.black.opacity(isEnabled ? 0.05 : 0.035), lineWidth: 1)
        )
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.96)
        .help(Text(verbatim: isEnabled
            ? localizedEditorString(help)
            : localizedEditorFormat("当前不可用：%@", localizedEditorString(help))))
    }

    private func lucideIcon(named name: String) -> NSImage? {
        let bundles = [Bundle.main] + Bundle.allBundles + Bundle.allFrameworks
        for bundle in bundles {
            if let url = bundle.url(forResource: name, withExtension: "svg"),
               let image = NSImage(contentsOf: url) {
                image.isTemplate = true
                return image
            }
        }
        return nil
    }

    private func layoutAnchorPad(for node: DesignNode) -> some View {
        let canPin = session.canAutoPinSelectedNode()
        let pinning = node.pinning

        return ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.gray.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.black.opacity(0.03), lineWidth: 1)
                )

            GeometryReader { proxy in
                let side = min(proxy.size.width, proxy.size.height)
                let inset = max(10, side * 0.18)
                let centerX = proxy.size.width / 2
                let centerY = proxy.size.height / 2

                ZStack {
                    anchorPadCornerButton(.topLeft, active: isCornerActive(pinning, corner: .topLeft), enabled: canPin)
                        .frame(width: 18, height: 18)
                        .position(x: inset, y: inset)

                    anchorPadEdgeButton(.top, active: pinning?.top == true, enabled: canPin)
                        .frame(width: 18, height: 18)
                        .position(x: centerX, y: inset)

                    anchorPadCornerButton(.topRight, active: isCornerActive(pinning, corner: .topRight), enabled: canPin)
                        .frame(width: 18, height: 18)
                        .position(x: proxy.size.width - inset, y: inset)

                    anchorPadEdgeButton(.left, active: pinning?.left == true, enabled: canPin)
                        .frame(width: 18, height: 18)
                        .position(x: inset, y: centerY)

                    anchorPadCenter(enabled: canPin)
                        .position(x: centerX, y: centerY)

                    anchorPadEdgeButton(.right, active: pinning?.right == true, enabled: canPin)
                        .frame(width: 18, height: 18)
                        .position(x: proxy.size.width - inset, y: centerY)

                    anchorPadCornerButton(.bottomLeft, active: isCornerActive(pinning, corner: .bottomLeft), enabled: canPin)
                        .frame(width: 18, height: 18)
                        .position(x: inset, y: proxy.size.height - inset)

                    anchorPadEdgeButton(.bottom, active: pinning?.bottom == true, enabled: canPin)
                        .frame(width: 18, height: 18)
                        .position(x: centerX, y: proxy.size.height - inset)

                    anchorPadCornerButton(.bottomRight, active: isCornerActive(pinning, corner: .bottomRight), enabled: canPin)
                        .frame(width: 18, height: 18)
                        .position(x: proxy.size.width - inset, y: proxy.size.height - inset)
                }
            }
        }
        .frame(width: 66, height: 66)
        .opacity(canPin ? 1 : 0.7)
        .help(canPin ? "Auto Pin selected layer" : "Select a layer inside a frame")
    }

    private enum AnchorPadEdge {
        case topLeft
        case top
        case topRight
        case left
        case right
        case bottomLeft
        case bottom
        case bottomRight
    }

    private func isCornerActive(_ pinning: PinningData?, corner: AnchorPadEdge) -> Bool {
        guard let pinning else { return false }
        switch corner {
        case .topLeft:
            return pinning.left == true && pinning.top == true
        case .topRight:
            return pinning.right == true && pinning.top == true
        case .bottomLeft:
            return pinning.left == true && pinning.bottom == true
        case .bottomRight:
            return pinning.right == true && pinning.bottom == true
        default:
            return false
        }
    }

    private func anchorPadCornerButton(_ corner: AnchorPadEdge, active: Bool, enabled: Bool) -> some View {
        Button {
            switch corner {
            case .topLeft:
                session.toggleSelectedNodePinning(left: true, right: false, top: true, bottom: false)
            case .topRight:
                session.toggleSelectedNodePinning(left: false, right: true, top: true, bottom: false)
            case .bottomLeft:
                session.toggleSelectedNodePinning(left: true, right: false, top: false, bottom: true)
            case .bottomRight:
                session.toggleSelectedNodePinning(left: false, right: true, top: false, bottom: true)
            default:
                break
            }
        } label: {
            CornerPinShape(corner: corner)
                .stroke(
                    active ? Color.accentColor : Color.secondary.opacity(0.22),
                    style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round)
                )
        }
        .buttonStyle(.plain)
        .frame(width: 18, height: 18)
        .contentShape(Rectangle())
        .opacity(enabled ? (active ? 1 : 0.88) : 0.34)
        .disabled(!enabled)
    }

    private func anchorPadEdgeButton(_ edge: AnchorPadEdge, active: Bool, enabled: Bool) -> some View {
        Button {
            switch edge {
            case .top:
                session.toggleSelectedNodePinning(left: false, right: false, top: true, bottom: false)
            case .left:
                session.toggleSelectedNodePinning(left: true, right: false, top: false, bottom: false)
            case .right:
                session.toggleSelectedNodePinning(left: false, right: true, top: false, bottom: false)
            case .bottom:
                session.toggleSelectedNodePinning(left: false, right: false, top: false, bottom: true)
            default:
                break
            }
        } label: {
            EdgePinShape(edge: edge)
                .stroke(
                    active ? Color.accentColor : Color.secondary.opacity(0.28),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
                )
        }
        .buttonStyle(.plain)
        .frame(width: 18, height: 18)
        .contentShape(Rectangle())
        .opacity(enabled ? (active ? 1 : 0.84) : 0.34)
        .disabled(!enabled)
    }

    private func anchorPadCenter(enabled: Bool) -> some View {
        Button {
            session.setSelectedNodePinning(.auto)
        } label: {
            Text("A")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.96))
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.secondary.opacity(0.70))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(Color.black.opacity(0.06), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private struct EdgePinShape: Shape {
        var edge: AnchorPadEdge

        func path(in rect: CGRect) -> Path {
            var path = Path()
            let inset: CGFloat = 2
            switch edge {
            case .top, .bottom:
                path.move(to: CGPoint(x: rect.midX, y: rect.minY + inset))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - inset))
            case .left, .right:
                path.move(to: CGPoint(x: rect.minX + inset, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.midY))
            default:
                break
            }
            return path
        }
    }

    private struct CornerPinShape: Shape {
        var corner: AnchorPadEdge

        func path(in rect: CGRect) -> Path {
            var path = Path()
            let inset: CGFloat = 2
            switch corner {
            case .topLeft:
                path.move(to: CGPoint(x: rect.minX + inset, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.minX + inset, y: rect.minY + inset))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.minY + inset))
            case .topRight:
                path.move(to: CGPoint(x: rect.maxX - inset, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.minY + inset))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.minY + inset))
            case .bottomLeft:
                path.move(to: CGPoint(x: rect.minX + inset, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.minX + inset, y: rect.maxY - inset))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - inset))
            case .bottomRight:
                path.move(to: CGPoint(x: rect.maxX - inset, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.maxY - inset))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - inset))
            default:
                break
            }
            return path
        }
    }

    private func layoutMirrorButton(resourceName: String, help: String, action: @escaping () -> Void, isSelected: @escaping () -> Bool = { false }) -> some View {
        Button(action: action) {
            if let nsImage = bundleIcon(named: resourceName) {
                Image(nsImage: nsImage)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    // Keep the glyph visually lighter inside the 28pt control,
                    // matching the breathing room used by the other inspector
                    // buttons.
                    .frame(width: 18, height: 18)
            } else {
                Image(systemName: "questionmark.square.dashed")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
            }
        }
        .buttonStyle(.plain)
        .frame(width: 28, height: 28)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected() ? Color.accentColor : Color.gray.opacity(0.14))
        )
        .help(Text(verbatim: localizedEditorString(help)))
    }

    private func imageFlipToggleButton(resourceName: String, isSelected: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if let nsImage = bundleTemplateIcon(named: resourceName) {
                Image(nsImage: nsImage)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                .frame(width: 20, height: 20)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
            } else {
                Image(systemName: "questionmark.square.dashed")
                    .font(.system(size: 14, weight: .regular))
                    .frame(width: 20, height: 20)
                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
            }
        }
        .buttonStyle(.plain)
        .frame(width: 28, height: 28)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.blue : Color.gray.opacity(0.14))
        )
        .help(Text(verbatim: localizedEditorString(help)))
    }

    private func bundleIcon(named name: String) -> NSImage? {
        guard let image = EditorUIResources.image(named: name) else { return nil }
        image.isTemplate = false
        return image
    }

    private func bundleTemplateIcon(named name: String) -> NSImage? {
        guard let image = EditorUIResources.image(named: name) else { return nil }
        image.isTemplate = true
        return image
    }

    private func layoutDimensionField(title: String, value: Binding<Double>) -> some View {
        return HStack(spacing: 6) {
            Text(verbatim: localizedEditorString(title))
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 18, alignment: .leading)

            DeferredInspectorNumberField(
                value: value,
                integerOnly: true
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(width: 104)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.gray.opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.black.opacity(0.025), lineWidth: 1)
        )
    }

    private func stackControls(for node: DesignNode, stackLayout: StackLayoutData?) -> some View {
        guard let stackLayout else {
            return AnyView(
                HStack {
                    Spacer(minLength: 0)
                    Button {
                        session.addOrNestStackLayout()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                            Text(verbatim: localizedEditorString("添加层叠"))
                        }
                    }
                    .buttonStyle(.plain)
                    .help(Text(verbatim: localizedEditorString("添加层叠")))
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            )
        }

        return AnyView(
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        showingStackSettings.toggle()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.callout.weight(.medium))
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help(Text(verbatim: localizedEditorString("自动布局设置")))
                    .popover(isPresented: $showingStackSettings, arrowEdge: .trailing) {
                        stackSettingsPopover(stackLayout: stackLayout)
                    }

                    Picker("", selection: Binding(
                        get: { stackLayout.axis },
                        set: { newValue in session.updateSelectedStackLayout { $0.axis = newValue } }
                    )) {
                        Image(systemName: "rectangle.split.1x2")
                            .tag(StackAxis.vertical)
                        Image(systemName: "rectangle.split.2x1")
                            .tag(StackAxis.horizontal)
                    }
                    .pickerStyle(.segmented)

                    squareIconButton("arrow.uturn.backward") {
                        session.reverseSelectedStackItems()
                    }
                    .help(Text(verbatim: localizedEditorString("反转层叠顺序")))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }

                HStack(spacing: 10) {
                    layoutAlignmentMenu(
                        value: Binding(
                            get: { stackLayout.crossAlignment },
                            set: { newValue in
                                session.updateSelectedStackLayout { $0.crossAlignment = newValue }
                            }
                        )
                    )

                    compactNumericField(
                        title: "0",
                        value: Binding(
                            get: { stackLayout.spacing },
                            set: { newValue in
                                session.updateSelectedStackLayout { $0.spacing = newValue }
                            }
                        ),
                        width: 72
                    )
                    .disabled(
                        stackLayout.distribution == .spaceBetween
                            || stackLayout.distribution == .spaceEvenly
                            || stackLayout.distribution == .spaceAround
                    )
                    .help(
                        stackLayout.distribution == .spaceBetween
                            || stackLayout.distribution == .spaceEvenly
                            || stackLayout.distribution == .spaceAround
                            ? "当前分布方式使用自动间距"
                            : "项目间距"
                    )

                    editorToggle("换行", isOn: Binding(
                        get: { stackLayout.wrap },
                        set: { newValue in session.updateSelectedStackLayout { $0.wrap = newValue } }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.callout)
                }

                HStack(spacing: 10) {
                    layoutDistributionStrip(
                        selection: Binding(
                            get: { stackLayout.distribution },
                            set: { newValue in
                                session.updateSelectedStackLayout { $0.distribution = newValue }
                            }
                        )
                    )
                }

                HStack(spacing: 10) {
                    squareIconButton(stackPaddingLinked ? "lock.fill" : "lock.open") {
                        stackPaddingLinked.toggle()
                    }
                    .help(Text(verbatim: localizedEditorString(stackPaddingLinked ? "取消链接内边距" : "链接内边距")))

                    compactNumericField(
                        title: "L",
                        value: Binding(
                            get: { stackLayout.padding.leading },
                            set: { newValue in
                                session.updateSelectedStackLayout {
                                    if stackPaddingLinked {
                                        $0.padding = .init(all: newValue)
                                    } else {
                                        $0.padding.leading = max(newValue, 0)
                                    }
                                }
                            }
                        ),
                        width: 72
                    )

                    compactNumericField(
                        title: "T",
                        value: Binding(
                            get: { stackLayout.padding.top },
                            set: { newValue in
                                session.updateSelectedStackLayout {
                                    if stackPaddingLinked {
                                        $0.padding = .init(all: newValue)
                                    } else {
                                        $0.padding.top = max(newValue, 0)
                                    }
                                }
                            }
                        ),
                        width: 72
                    )
                }

                if stackPaddingLinked == false {
                    HStack(spacing: 10) {
                        compactNumericField(
                            title: "R",
                            value: Binding(
                                get: { stackLayout.padding.trailing },
                                set: { newValue in
                                    session.updateSelectedStackLayout { $0.padding.trailing = max(newValue, 0) }
                                }
                            ),
                            width: 72
                        )
                        compactNumericField(
                            title: "B",
                            value: Binding(
                                get: { stackLayout.padding.bottom },
                                set: { newValue in
                                    session.updateSelectedStackLayout { $0.padding.bottom = max(newValue, 0) }
                                }
                            ),
                            width: 72
                        )
                    }
                }

            }
        )
    }

    private func stackItemOptions(for node: DesignNode) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            editorToggle("忽略自动布局", isOn: Binding(
                get: { node.ignoresStackLayout },
                set: { session.setSelectedStackItemIgnoresLayout($0) }
            ))
            editorToggle("隐藏时保留空间", isOn: Binding(
                get: { node.preservesSpaceWhenHidden },
                set: { session.setSelectedStackItemPreservesSpaceWhenHidden($0) }
            ))
            .disabled(node.ignoresStackLayout)
            editorPicker("单项对齐", selection: Binding<StackAlignment?>(
                get: { node.stackAlignmentOverride },
                set: { session.setSelectedStackItemAlignment($0) }
            )) {
                Text(verbatim: localizedEditorString("继承")).tag(nil as StackAlignment?)
                Text(verbatim: localizedEditorString("起始")).tag(StackAlignment.start as StackAlignment?)
                Text(verbatim: localizedEditorString("居中")).tag(StackAlignment.center as StackAlignment?)
                Text(verbatim: localizedEditorString("结束")).tag(StackAlignment.end as StackAlignment?)
                Text(verbatim: localizedEditorString("拉伸")).tag(StackAlignment.stretch as StackAlignment?)
            }
            .pickerStyle(.menu)
        }
        .toggleStyle(.checkbox)
        .font(.callout)
    }

    private func stackSettingsPopover(stackLayout: StackLayoutData) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: localizedEditorString("自动布局设置"))
                .font(.callout.weight(.semibold))
            editorToggle("边框参与布局", isOn: Binding(
                get: { stackLayout.includeBorders },
                set: { newValue in session.updateSelectedStackLayout { $0.includeBorders = newValue } }
            ))
            editorPicker("重叠顺序", selection: Binding(
                get: { stackLayout.layering },
                set: { newValue in session.updateSelectedStackLayout { $0.layering = newValue } }
            )) {
                Text(verbatim: localizedEditorString("第一个在上")).tag(StackLayering.firstOnTop)
                Text(verbatim: localizedEditorString("最后一个在上")).tag(StackLayering.lastOnTop)
            }
            .pickerStyle(.menu)
        }
        .toggleStyle(.checkbox)
        .padding(14)
        .frame(width: 190)
    }

    private func compactNumericField(title: String, value: Binding<Double>, width: CGFloat = 78) -> some View {
        DeferredInspectorNumberField(
            value: value,
            integerOnly: false,
            placeholder: title
        )
        .textFieldStyle(.roundedBorder)
        .frame(width: width)
    }

    private func squareIconButton(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.callout.weight(.medium))
                .frame(width: 20, height: 20)
        }
        .buttonStyle(.plain)
    }

    private func layoutIconButton(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .regular))
                .frame(width: 20, height: 20)
        }
        .buttonStyle(.plain)
        .frame(width: 28, height: 28)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.gray.opacity(0.14))
        )
    }

    private func layoutSizingMenu(value: Binding<StackSizing>, options: [StackSizing]) -> some View {
        Menu {
            ForEach(options, id: \.self) { sizing in
                Button {
                    value.wrappedValue = sizing
                } label: {
                    Label {
                Text(verbatim: localizedEditorString(layoutSizingLabel(for: sizing)))
                    } icon: {
                        sizingOptionIcon(sizing)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(verbatim: localizedEditorString(layoutSizingLabel(for: value.wrappedValue)))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(width: 104)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.gray.opacity(0.14))
            )
        }
        .buttonStyle(.plain)
    }

    private func sizingOptionIcon(_ sizing: StackSizing) -> AnyView {
        let resourceName: String
        switch sizing {
        case .fixed:
            resourceName = "box"
        case .fit:
            resourceName = "expand"
        case .fill:
            resourceName = "maximize-2"
        case .relative:
            resourceName = "scale"
        }

        if let image = lucideIcon(named: resourceName) {
            return AnyView(Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18))
        } else {
            return AnyView(Image(systemName: "square.dashed")
                .font(.system(size: 14, weight: .regular))
                .frame(width: 18, height: 18))
        }
    }

    private func layoutSizingOptions(for node: DesignNode) -> [StackSizing] {
        if node.nodePayload.isArtboardContainer {
            return [.fixed]
        }

        if let parent = session.document.parentNode(of: node.id), parent.stackLayout != nil {
            var options: [StackSizing] = [.fixed]
            if node.nodePayload.isText {
                options.append(.fit)
            }
            options.append(.fill)
            options.append(.relative)
            return options
        }

        var options: [StackSizing] = [.fixed, .fit]
        if node.parentID != nil {
            options.append(.relative)
        }
        return options
    }

    private func layoutStrokePositionMenu(value: Binding<EditorCore.StrokeStyle.StrokePosition>) -> some View {
        Menu {
            Picker("", selection: value) {
                Text(verbatim: localizedEditorString("内部")).tag(EditorCore.StrokeStyle.StrokePosition.inside)
                Text(verbatim: localizedEditorString("居中")).tag(EditorCore.StrokeStyle.StrokePosition.center)
                Text(verbatim: localizedEditorString("外部")).tag(EditorCore.StrokeStyle.StrokePosition.outside)
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                Text(verbatim: localizedEditorString(layoutStrokePositionLabel(for: value.wrappedValue)))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(width: 104)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.gray.opacity(0.14))
            )
        }
        .buttonStyle(.plain)
    }

    private func layoutStrokePositionLabel(for position: EditorCore.StrokeStyle.StrokePosition) -> String {
        switch position {
        case .inside:
            return "内部"
        case .center:
            return "居中"
        case .outside:
            return "外部"
        }
    }

    private func layoutStrokeWidthField(value: Binding<Double>) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "square.dashed")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: 14, height: 14)

            DeferredInspectorNumberField(
                value: value,
                integerOnly: true
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: 84)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.gray.opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(Color.black.opacity(0.025), lineWidth: 1)
        )
    }

    private func strokeCapStrip(value: Binding<EditorCore.StrokeStyle.StrokeLineCap>) -> some View {
        HStack(spacing: 0) {
            strokeSegmentButton(
                isSelected: value.wrappedValue == .butt,
                accessibilityLabel: "平端点"
            ) {
                value.wrappedValue = .butt
            } label: {
                strokeCapIcon(.butt)
            }

            strokeSegmentButton(
                isSelected: value.wrappedValue == .round,
                accessibilityLabel: "圆端点"
            ) {
                value.wrappedValue = .round
            } label: {
                strokeCapIcon(.round)
            }

            strokeSegmentButton(
                isSelected: value.wrappedValue == .square,
                accessibilityLabel: "方端点"
            ) {
                value.wrappedValue = .square
            } label: {
                strokeCapIcon(.square)
            }
        }
        .frame(width: 180)
    }

    private func strokeJoinStrip(value: Binding<EditorCore.StrokeStyle.StrokeLineJoin>) -> some View {
        HStack(spacing: 0) {
            strokeSegmentButton(
                isSelected: value.wrappedValue == .miter,
                accessibilityLabel: "尖角连接"
            ) {
                value.wrappedValue = .miter
            } label: {
                strokeJoinIcon(.miter)
            }

            strokeSegmentButton(
                isSelected: value.wrappedValue == .round,
                accessibilityLabel: "圆角连接"
            ) {
                value.wrappedValue = .round
            } label: {
                strokeJoinIcon(.round)
            }

            strokeSegmentButton(
                isSelected: value.wrappedValue == .bevel,
                accessibilityLabel: "斜角连接"
            ) {
                value.wrappedValue = .bevel
            } label: {
                strokeJoinIcon(.bevel)
            }
        }
        .frame(width: 180)
    }

    private func strokeArrowheadMenu(title: String, value: Binding<EditorCore.StrokeStyle.StrokeArrowheadStyle>) -> some View {
        Menu {
            Picker("", selection: value) {
                strokeArrowheadPickerOption("无", .none)
                strokeArrowheadPickerOption("开放箭头", .openArrow)
                strokeArrowheadPickerOption("实心箭头", .filledArrow)
                strokeArrowheadPickerOption("线端点", .line)
                strokeArrowheadPickerOption("空心圆", .openCircle)
                strokeArrowheadPickerOption("实心圆", .filledCircle)
                strokeArrowheadPickerOption("空心方", .openSquare)
                strokeArrowheadPickerOption("实心方", .filledSquare)
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                strokeArrowheadIcon(value.wrappedValue)
                    .frame(width: 18, height: 18)
                Text(verbatim: localizedEditorString(title))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(width: 142)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.gray.opacity(0.14))
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func strokeArrowheadPickerOption(
        _ label: String,
        _ style: EditorCore.StrokeStyle.StrokeArrowheadStyle
    ) -> some View {
        HStack(spacing: 8) {
            strokeArrowheadIcon(style)
                .frame(width: 18, height: 18)
            Text(verbatim: localizedEditorString(label))
        }
        .tag(style)
    }

    @ViewBuilder
    private func strokeArrowheadIcon(_ style: EditorCore.StrokeStyle.StrokeArrowheadStyle) -> some View {
        Canvas { context, size in
            let midY = size.height * 0.5
            let left = CGPoint(x: size.width * 0.18, y: midY)
            let top = CGPoint(x: size.width * 0.54, y: size.height * 0.18)
            let center = CGPoint(x: size.width * 0.52, y: midY)
            var lineStyle = StrokeStyle(lineWidth: 2.2)
            lineStyle.lineCap = .round
            lineStyle.lineJoin = .round

            let arrowPath = Path { path in
                path.move(to: left)
                path.addLine(to: center)
                path.addLine(to: top)
            }
            let linePath = Path { path in
                path.move(to: CGPoint(x: size.width * 0.24, y: midY))
                path.addLine(to: CGPoint(x: size.width * 0.76, y: midY))
            }
            let circleRect = CGRect(x: size.width * 0.30, y: size.height * 0.26, width: size.width * 0.40, height: size.height * 0.40)
            let squareRect = CGRect(x: size.width * 0.30, y: size.height * 0.26, width: size.width * 0.40, height: size.height * 0.40)

            switch style {
            case .none:
                break
            case .openArrow:
                context.stroke(arrowPath, with: .color(.primary), style: lineStyle)
            case .filledArrow:
                var fillPath = Path()
                fillPath.move(to: CGPoint(x: size.width * 0.18, y: midY))
                fillPath.addLine(to: CGPoint(x: size.width * 0.54, y: size.height * 0.20))
                fillPath.addLine(to: CGPoint(x: size.width * 0.54, y: size.height * 0.80))
                fillPath.closeSubpath()
                context.fill(fillPath, with: .color(.primary))
            case .line:
                context.stroke(linePath, with: .color(.primary), style: lineStyle)
            case .openCircle:
                context.stroke(Path(ellipseIn: circleRect), with: .color(.primary), style: lineStyle)
            case .filledCircle:
                context.fill(Path(ellipseIn: circleRect), with: .color(.primary))
            case .openSquare:
                context.stroke(Path(roundedRect: squareRect, cornerSize: CGSize(width: 1.5, height: 1.5)), with: .color(.primary), style: lineStyle)
            case .filledSquare:
                context.fill(Path(roundedRect: squareRect, cornerSize: CGSize(width: 1.5, height: 1.5)), with: .color(.primary))
            }
        }
        .frame(width: 18, height: 18)
    }

    private func strokeSegmentButton<Label: View>(
        isSelected: Bool,
        accessibilityLabel: String,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button(action: action) {
            label()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(width: 62, height: 44)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? Color.accentColor.opacity(0.46) : Color.gray.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isSelected ? Color.accentColor.opacity(0.38) : Color.black.opacity(0.03), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .foregroundStyle(Color.primary)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.trailing, 4)
        .compositingGroup()
    }

    private func strokeCapIcon(_ cap: EditorCore.StrokeStyle.StrokeLineCap) -> some View {
        Canvas { context, size in
            let y = size.height * 0.5
            let leftX = size.width * 0.18
            let rightX = size.width * 0.82
            var style = StrokeStyle(lineWidth: 3)
            var path = Path()
            path.move(to: CGPoint(x: leftX, y: y))
            path.addLine(to: CGPoint(x: rightX, y: y))

            switch cap {
            case .butt:
                style.lineCap = .butt
            case .round:
                style.lineCap = .round
            case .square:
                style.lineCap = .square
            }

            context.stroke(path, with: .color(.primary), style: style)
        }
        .frame(width: 20, height: 20)
    }

    private func strokeJoinIcon(_ join: EditorCore.StrokeStyle.StrokeLineJoin) -> some View {
        Canvas { context, size in
            let left = CGPoint(x: size.width * 0.22, y: size.height * 0.72)
            let corner = CGPoint(x: size.width * 0.22, y: size.height * 0.28)
            let topRight = CGPoint(x: size.width * 0.70, y: size.height * 0.28)

            var style = StrokeStyle(lineWidth: 3)
            style.lineCap = .round

            switch join {
            case .miter:
                style.lineJoin = .miter
            case .round:
                style.lineJoin = .round
            case .bevel:
                style.lineJoin = .bevel
            }

            var path = Path()
            path.move(to: left)
            path.addLine(to: corner)
            path.addLine(to: topRight)
            context.stroke(path, with: .color(.primary), style: style)
        }
        .frame(width: 20, height: 20)
    }

    private func layoutStrokeDashField(value: Binding<Double>, title: String) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: localizedEditorString(title))
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            DeferredInspectorNumberField(
                value: value,
                integerOnly: true
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: 116)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.gray.opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(Color.black.opacity(0.025), lineWidth: 1)
        )
    }

    private func inspectorMenuRow<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(verbatim: localizedEditorString(title))
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 52, alignment: .leading)
            content()
        }
    }

    private func cornerStyleLabel(for style: RectangleData.CornerStyle) -> String {
        switch style {
        case .auto:
            return "自动"
        case .rounded:
            return "圆角"
        case .smooth:
            return "平滑"
        case .angled:
            return "成角度"
        case .insideSquare:
            return "内直角"
        case .insideArc:
            return "内弧"
        }
    }

    private func cornerStyleStrip(value: Binding<RectangleData.CornerStyle>) -> some View {
        HStack(spacing: 0) {
            strokeSegmentButton(
                isSelected: value.wrappedValue == .rounded,
                accessibilityLabel: "圆角"
            ) {
                value.wrappedValue = .rounded
            } label: {
                cornerStyleIcon(.rounded)
            }

            strokeSegmentButton(
                isSelected: value.wrappedValue == .smooth,
                accessibilityLabel: "平滑"
            ) {
                value.wrappedValue = .smooth
            } label: {
                cornerStyleIcon(.smooth)
            }

            strokeSegmentButton(
                isSelected: value.wrappedValue == .angled,
                accessibilityLabel: "斜角"
            ) {
                value.wrappedValue = .angled
            } label: {
                cornerStyleIcon(.angled)
            }
        }
        .frame(width: 180)
    }

    private func cornerModeStrip(value: Binding<RectangleData.CornerMode>) -> some View {
        HStack(spacing: 0) {
            strokeSegmentButton(
                isSelected: value.wrappedValue == .uniform,
                accessibilityLabel: "统一圆角"
            ) {
                value.wrappedValue = .uniform
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle")
                        .font(.system(size: 14, weight: .regular))
                    Text(verbatim: localizedEditorString("统一"))
                        .font(.system(size: 13, weight: .medium))
                }
            }

            strokeSegmentButton(
                isSelected: value.wrappedValue == .individual,
                accessibilityLabel: "独立圆角"
            ) {
                value.wrappedValue = .individual
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 14, weight: .regular))
                    Text(verbatim: localizedEditorString("独立"))
                        .font(.system(size: 13, weight: .medium))
                }
            }
        }
        .frame(width: 180)
    }

    private enum CornerFieldPosition {
        case uniform
        case topLeft
        case topRight
        case bottomLeft
        case bottomRight
    }

    private func cornerRadiusField(position: CornerFieldPosition, value: Binding<Double>, width: CGFloat) -> some View {
        HStack(spacing: 8) {
            cornerFieldIcon(position: position)
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
            DeferredInspectorNumberField(
                value: value,
                integerOnly: true
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: width)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.gray.opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(Color.black.opacity(0.025), lineWidth: 1)
        )
    }

    private func cornerFieldIcon(position: CornerFieldPosition) -> some View {
        Canvas { context, size in
            let rect = CGRect(x: size.width * 0.18, y: size.height * 0.18, width: size.width * 0.64, height: size.height * 0.64)
            let cut = min(rect.width, rect.height) * 0.34
            let path = CGMutablePath()

            switch position {
            case .uniform:
                path.addRoundedRect(in: rect, cornerWidth: cut * 0.55, cornerHeight: cut * 0.55)
            case .topLeft:
                path.move(to: CGPoint(x: rect.minX + cut, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.minX + cut * 0.35, y: rect.minY))
                path.addQuadCurve(
                    to: CGPoint(x: rect.minX, y: rect.minY + cut * 0.35),
                    control: CGPoint(x: rect.minX, y: rect.minY)
                )
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + cut))
            case .topRight:
                path.move(to: CGPoint(x: rect.maxX - cut, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX - cut * 0.35, y: rect.minY))
                path.addQuadCurve(
                    to: CGPoint(x: rect.maxX, y: rect.minY + cut * 0.35),
                    control: CGPoint(x: rect.maxX, y: rect.minY)
                )
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + cut))
            case .bottomLeft:
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cut))
                path.addLine(to: CGPoint(x: rect.minX + cut, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX + cut * 0.35, y: rect.maxY))
                path.addQuadCurve(
                    to: CGPoint(x: rect.minX, y: rect.maxY - cut * 0.35),
                    control: CGPoint(x: rect.minX, y: rect.maxY)
                )
            case .bottomRight:
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cut * 0.35))
                path.addQuadCurve(
                    to: CGPoint(x: rect.maxX - cut * 0.35, y: rect.maxY),
                    control: CGPoint(x: rect.maxX, y: rect.maxY)
                )
                path.addLine(to: CGPoint(x: rect.minX + cut, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - cut))
            }

            context.stroke(Path(path), with: .color(.primary), style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 18, height: 18)
    }

    private func cornerStyleIcon(_ style: RectangleData.CornerStyle) -> some View {
        Canvas { context, size in
            let rect = CGRect(x: size.width * 0.18, y: size.height * 0.18, width: size.width * 0.64, height: size.height * 0.64)
            let path = CGMutablePath()
            let radius = min(rect.width, rect.height) * 0.22

            switch style {
            case .rounded, .auto, .insideArc:
                path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
            case .smooth:
                let inset = radius * 0.85
                path.move(to: CGPoint(x: rect.minX + inset, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.minY))
                path.addCurve(
                    to: CGPoint(x: rect.maxX, y: rect.minY + inset),
                    control1: CGPoint(x: rect.maxX - inset * 0.25, y: rect.minY),
                    control2: CGPoint(x: rect.maxX, y: rect.minY + inset * 0.25)
                )
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - inset))
                path.addCurve(
                    to: CGPoint(x: rect.maxX - inset, y: rect.maxY),
                    control1: CGPoint(x: rect.maxX, y: rect.maxY - inset * 0.25),
                    control2: CGPoint(x: rect.maxX - inset * 0.25, y: rect.maxY)
                )
                path.addLine(to: CGPoint(x: rect.minX + inset, y: rect.maxY))
                path.addCurve(
                    to: CGPoint(x: rect.minX, y: rect.maxY - inset),
                    control1: CGPoint(x: rect.minX + inset * 0.25, y: rect.maxY),
                    control2: CGPoint(x: rect.minX, y: rect.maxY - inset * 0.25)
                )
                path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + inset))
                path.addCurve(
                    to: CGPoint(x: rect.minX + inset, y: rect.minY),
                    control1: CGPoint(x: rect.minX, y: rect.minY + inset * 0.25),
                    control2: CGPoint(x: rect.minX + inset * 0.25, y: rect.minY)
                )
                path.closeSubpath()
            case .angled, .insideSquare:
                let cut = radius
                path.move(to: CGPoint(x: rect.minX + cut, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + cut))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cut))
                path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX + cut, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - cut))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + cut))
                path.closeSubpath()
            }

            context.stroke(Path(path), with: .color(.primary), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 20, height: 20)
    }

    private func cornerStyleMenuIcon(for style: RectangleData.CornerStyle) -> some View {
        Canvas { context, size in
            let rect = CGRect(x: size.width * 0.15, y: size.height * 0.15, width: size.width * 0.7, height: size.height * 0.7)
            let path = CGMutablePath()
            let radius = min(rect.width, rect.height) * 0.26

            switch style {
            case .auto:
                path.move(to: CGPoint(x: rect.minX + radius, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.minX + radius * 0.5, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius * 0.5))
                path.move(to: CGPoint(x: rect.maxX - radius * 0.5, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + radius * 0.5))
                path.move(to: CGPoint(x: rect.minX, y: rect.maxY - radius * 0.5))
                path.addLine(to: CGPoint(x: rect.minX + radius * 0.5, y: rect.maxY))
                path.move(to: CGPoint(x: rect.maxX - radius * 0.5, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius * 0.5))
            case .rounded:
                path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
            case .smooth:
                let inset = radius * 0.9
                path.move(to: CGPoint(x: rect.minX + inset, y: rect.minY))
                path.addCurve(
                    to: CGPoint(x: rect.maxX, y: rect.minY + inset),
                    control1: CGPoint(x: rect.maxX - inset * 0.35, y: rect.minY),
                    control2: CGPoint(x: rect.maxX, y: rect.minY + inset * 0.35)
                )
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - inset))
                path.addCurve(
                    to: CGPoint(x: rect.maxX - inset, y: rect.maxY),
                    control1: CGPoint(x: rect.maxX, y: rect.maxY - inset * 0.35),
                    control2: CGPoint(x: rect.maxX - inset * 0.35, y: rect.maxY)
                )
                path.addLine(to: CGPoint(x: rect.minX + inset, y: rect.maxY))
                path.addCurve(
                    to: CGPoint(x: rect.minX, y: rect.maxY - inset),
                    control1: CGPoint(x: rect.minX + inset * 0.35, y: rect.maxY),
                    control2: CGPoint(x: rect.minX, y: rect.maxY - inset * 0.35)
                )
                path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + inset))
                path.addCurve(
                    to: CGPoint(x: rect.minX + inset, y: rect.minY),
                    control1: CGPoint(x: rect.minX, y: rect.minY + inset * 0.35),
                    control2: CGPoint(x: rect.minX + inset * 0.35, y: rect.minY)
                )
                path.closeSubpath()
            case .angled:
                let cut = radius
                path.move(to: CGPoint(x: rect.minX + cut, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + cut))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cut))
                path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX + cut, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - cut))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + cut))
                path.closeSubpath()
            case .insideSquare, .insideArc:
                let cut = radius * 0.88
                path.move(to: CGPoint(x: rect.minX + cut, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + cut))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cut))
                path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX + cut, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - cut))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + cut))
                path.closeSubpath()
            }
            context.stroke(Path(path), with: .color(.primary), style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 18, height: 18)
    }

    private func cornerMaxIcon() -> some View {
        Image(systemName: "circle")
            .font(.system(size: 16, weight: .regular))
            .frame(width: 20, height: 20)
    }

    private func cornerIndividualIcon() -> some View {
        Image(systemName: "square.dashed")
            .font(.system(size: 15, weight: .regular))
            .frame(width: 20, height: 20)
    }

    private func layoutAlignmentMenu(value: Binding<StackAlignment>) -> some View {
        Menu {
            Picker("", selection: value) {
                Text(verbatim: localizedEditorString("居中对齐")).tag(StackAlignment.center)
                Text(verbatim: localizedEditorString("起始")).tag(StackAlignment.start)
                Text(verbatim: localizedEditorString("结束")).tag(StackAlignment.end)
                Text(verbatim: localizedEditorString("拉伸")).tag(StackAlignment.stretch)
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                Text(verbatim: localizedEditorString(layoutAlignmentLabel(for: value.wrappedValue)))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(width: 176)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.gray.opacity(0.14))
            )
        }
        .buttonStyle(.plain)
    }

    private func layoutDistributionStrip(selection: Binding<StackDistribution>) -> some View {
        Picker("", selection: selection) {
            Image(systemName: "arrow.left")
                .tag(StackDistribution.start)
            Image(systemName: "arrow.left.and.right")
                .tag(StackDistribution.center)
            Image(systemName: "arrow.right")
                .tag(StackDistribution.end)
            Image(systemName: "line.3.horizontal.decrease.circle")
                .tag(StackDistribution.spaceBetween)
            Image(systemName: "arrow.left.and.right.circle")
                .tag(StackDistribution.spaceEvenly)
            Image(systemName: "arrow.left.and.right")
                .tag(StackDistribution.spaceAround)
        }
        .pickerStyle(.segmented)
    }

    private func layoutSizingLabel(for sizing: StackSizing) -> String {
        switch sizing {
        case .fixed:
            return "固定"
        case .fit:
            return "适应"
        case .fill:
            return "填充"
        case .relative:
            return "相对"
        }
    }

    private func layoutAlignmentLabel(for alignment: StackAlignment) -> String {
        switch alignment {
        case .center:
            return "居中对齐"
        case .start:
            return "起始"
        case .end:
            return "结束"
        case .stretch:
            return "拉伸"
        }
    }

    @ViewBuilder
    private func sizingOptionLabel(_ title: String, _ sizing: StackSizing) -> some View {
        Text(verbatim: localizedEditorString(title)).tag(sizing)
    }

    @ViewBuilder
    private func colorChip(color: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(verbatim: localizedEditorString(label))
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func actionChip(label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .buttonStyle(.plain)
    }
}

public struct SidebarPlaceholderView: View {
    public let title: String
    public let subtitle: String

    public init(title: String, subtitle: String) {
        self.title = title
        self.subtitle = subtitle
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Divider()
            PlaceholderRow(title: "Layer 1", isPrimary: true)
            PlaceholderRow(title: "Layer 2", isPrimary: false)
            PlaceholderRow(title: "Layer 3", isPrimary: false)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            LinearGradient(
                colors: [
                    Color(nsColor: .windowBackgroundColor),
                    Color(nsColor: .controlBackgroundColor.withAlphaComponent(0.55))
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}

public struct StatusBarPlaceholderView: View {
    public let message: String

    public init(message: String) {
        self.message = message
    }

    public var body: some View {
        HStack(spacing: 12) {
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text("Ready")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .frame(height: 28)
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

private struct LayerTreeEntry: Identifiable {
    let node: DesignNode
    let depth: Int

    var id: NodeID { node.id }
}

private struct LayerNodeRow: View {
    // Rows are lazily materialized, so only the visible part of the tree
    // observes selection changes. This keeps the highlight synchronized
    // without eagerly subscribing the entire document tree.
    @ObservedObject var session: CanvasEditorSession
    let node: DesignNode
    let depth: Int
    let isPrimary: Bool
    @Binding var collapsedNodeIDs: Set<NodeID>
    let collapseLargeChildren: Bool
    @Binding var layerDropTarget: LayerDropTarget?
    @Binding var draggedLayerID: NodeID?
    @State private var isBooleanOperationMenuPresented = false
    @State private var isRenaming = false
    @State private var nameDraft = ""

    private var isExpanded: Bool {
        !collapsedNodeIDs.contains(node.id)
            && !(collapseLargeChildren && node.children.count > 200)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if node.children.isEmpty == false {
                    Button {
                        if isExpanded {
                            collapsedNodeIDs.insert(node.id)
                        } else {
                            collapsedNodeIDs.remove(node.id)
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 12, height: 14)
                    }
                    .buttonStyle(.plain)
                    .help(isExpanded ? "Collapse layer" : "Expand layer")
                } else {
                    Color.clear
                        .frame(width: 12, height: 14)
                }

                if isRenaming {
                    layerIcon(for: node)
                        .foregroundStyle(isPrimary ? Color.accentColor : Color.secondary.opacity(0.75))
                    editorTextField("图层名称", text: $nameDraft, onCommit: commitRename)
                        .textFieldStyle(.plain)
                        .onExitCommand(perform: cancelRename)
                } else {
                    HStack(spacing: 6) {
                        layerIcon(for: node)
                            .foregroundStyle(isPrimary ? Color.accentColor : Color.secondary.opacity(0.75))
                        Text(node.name)
                            .font(.subheadline)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        let flags = NSEvent.modifierFlags
                        let additive = flags.contains(.shift) || flags.contains(.command)
                        session.selectNodeInDocument(node.id, additive: additive)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, isPrimary ? 28 : 0)
                    .help(node.name)
                    .onDrag {
                        draggedLayerID = node.id
                        return NSItemProvider(object: NSString(string: node.id.rawValue.uuidString))
                    } preview: {
                        layerDragPreview
                    }
                }

            }
            .padding(.leading, CGFloat(depth) * 10)
            .frame(height: 24)
            .padding(.horizontal, 8)
            .frame(width: 280, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isPrimary ? Color.accentColor.opacity(0.12) : Color.clear)
            )
            .contentShape(Rectangle())
            // Recognize rename alongside the row's immediate selection tap.
            // A competing nested double-tap recognizer otherwise makes
            // SwiftUI wait for the double-click timeout before committing a
            // normal tree selection.
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    beginRename()
                }
            )
            .contextMenu {
                Button { beginRename() } label: {
                    editorLabel("重命名", systemImage: "pencil")
                }
                Divider()
                Button {
                    selectForContext()
                    session.reorderSelection(.bringToFront)
                } label: {
                    editorLabel("置于顶层", systemImage: "rectangle.3.layers.3d.top.filled")
                }
                .disabled(!canReorder)
                Button {
                    selectForContext()
                    session.reorderSelection(.bringForward)
                } label: {
                    editorLabel("上移一层", systemImage: "chevron.up")
                }
                .disabled(!canReorder)
                Button {
                    selectForContext()
                    session.reorderSelection(.sendBackward)
                } label: {
                    editorLabel("下移一层", systemImage: "chevron.down")
                }
                .disabled(!canReorder)
                Button {
                    selectForContext()
                    session.reorderSelection(.sendToBack)
                } label: {
                    editorLabel("置于底层", systemImage: "rectangle.3.layers.3d.bottom.filled")
                }
                .disabled(!canReorder)
                Divider()
                Button { session.toggleVisibility(for: node.id) } label: {
                    editorLabel(node.visibility ? "隐藏图层" : "显示图层", systemImage: node.visibility ? "eye.slash" : "eye")
                }
                Button { session.toggleLocked(for: node.id) } label: {
                    editorLabel(node.locked ? "解锁图层" : "锁定图层", systemImage: node.locked ? "lock.open" : "lock")
                }
                if node.children.isEmpty == false {
                    Divider()
                    Button {
                        selectForContext()
                        session.ungroupSelection()
                    } label: {
                        editorLabel("取消编组", systemImage: "rectangle.3.group")
                    }
                }
                if node.children.isEmpty {
                    Button {
                        selectForContext()
                        session.groupSelection()
                    } label: {
                        editorLabel("编组", systemImage: "rectangle.3.group")
                    }
                }
                if canFlatten {
                    Button {
                        selectForContext()
                        session.flattenSelectionToPaths()
                    } label: {
                        editorLabel("扁平化", systemImage: "square.3.layers.3d")
                    }
                }
                Divider()
                Button(role: .destructive) { session.deleteNode(node.id) } label: {
                    editorLabel("删除", systemImage: "trash")
                }
            }
            .onDrop(
                of: [.text],
                delegate: LayerTreeDropDelegate(
                    pageID: session.selectedPageID,
                    targetNode: node,
                    session: session,
                    dropTarget: $layerDropTarget,
                    draggedLayerID: $draggedLayerID
                )
            )
        .overlay(alignment: .top) {
                if layerDropTarget == LayerDropTarget(nodeID: node.id, position: .above) {
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(height: 2)
                        .padding(.leading, CGFloat(depth) * 10 + 20)
                        .padding(.trailing, 8)
                }
            }
            .overlay(alignment: .bottom) {
                if layerDropTarget == LayerDropTarget(nodeID: node.id, position: .below) {
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(height: 2)
                        .padding(.leading, CGFloat(depth) * 10 + 20)
                        .padding(.trailing, 8)
                }
            }
            .overlay {
                if layerDropTarget == LayerDropTarget(nodeID: node.id, position: .inside) {
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(Color.accentColor, lineWidth: 2)
                }
            }

            .overlay(alignment: .trailing) {
                HStack(spacing: 2) {
                    if hasSketchBooleanOperationMenu {
                        HStack(spacing: 0) {
                            Button {
                                isBooleanOperationMenuPresented.toggle()
                            } label: {
                                BooleanOperationGlyph(operation: nodePathOperation(node))
                                    .frame(width: 40, height: 24)
                                    .foregroundStyle(.secondary)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .popover(isPresented: $isBooleanOperationMenuPresented, arrowEdge: .trailing) {
                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(SketchBooleanOperation.allCases, id: \.rawValue) { operation in
                                        Button {
                                            session.setPathBooleanOperation(operation, for: node.id)
                                            isBooleanOperationMenuPresented = false
                                        } label: {
                                            HStack(spacing: 8) {
                                                if nodePathOperation(node) == operation {
                                                    Image(systemName: "checkmark")
                                                        .frame(width: 16)
                                                } else {
                                                    Color.clear.frame(width: 16, height: 1)
                                                }
                                                BooleanOperationGlyph(operation: operation)
                                                    .frame(width: 16, height: 16)
                                                Text(operation.displayName)
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(8)
                                .frame(width: 190)
                            }
                        }
                        .frame(width: 56, height: 24, alignment: .trailing)
                        .help("Boolean Operation")
                    } else {
                        Button(action: { session.toggleVisibility(for: node.id) }) {
                            Image(systemName: node.visibility ? "eye" : "eye.slash")
                                .font(.system(size: 13, weight: .regular))
                                .frame(width: 16, height: 16)
                        }
                        .buttonStyle(.plain)

                    }
                }
                .frame(width: hasSketchBooleanOperationMenu ? 56 : 24, height: 18)
                .padding(.trailing, 8)
                .opacity(hasSketchBooleanOperationMenu || isPrimary ? 1 : 0)
                .allowsHitTesting(hasSketchBooleanOperationMenu || isPrimary)
            }

        }
        .overlay(alignment: .leading) {
            layerGuides
        }
    }

    private func beginRename() {
        session.selectNodeInDocument(node.id)
        nameDraft = node.name
        isRenaming = true
    }

    private var canReorder: Bool {
        session.selectedNodeIDs().contains(node.id) && session.canReorderSelection()
    }

    private var canFlatten: Bool {
        session.selectedNodeIDs().contains(node.id) && session.canFlattenSelectionToPaths()
    }

    private func selectForContext() {
        if !session.selectedNodeIDs().contains(node.id) {
            session.selectNodeInDocument(node.id)
        }
    }

    private func commitRename() {
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            cancelRename()
            return
        }
        session.renameSelectedNode(to: trimmed)
        isRenaming = false
    }

    private func cancelRename() {
        isRenaming = false
        nameDraft = ""
    }

    private var layerDragPreview: some View {
        HStack(spacing: 7) {
            layerIcon(for: node)
                .foregroundStyle(Color.accentColor)
            Text(verbatim: node.name)
                .font(.subheadline)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .frame(minWidth: 100, maxWidth: 220, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Color.accentColor.opacity(0.35), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
    }

    private var layerGuides: some View {
        GeometryReader { proxy in
            ForEach(0..<depth, id: \.self) { level in
                Rectangle()
                    .fill(Color.secondary.opacity(0.2))
                    .frame(width: 1, height: max(0, proxy.size.height - 24))
                    .offset(
                        x: CGFloat(level) * 10 + 20,
                        y: 24
                    )
            }
        }
        .allowsHitTesting(false)
    }

    private func iconName(for node: DesignNode) -> String {
        if node.isImageComponent {
            return "photo"
        }
        switch node.nodePayload {
        case .artboard:
            return "rectangle.dashed"
        case .section:
            return "rectangle.dashed"
        case .slice:
            return "scissors"
        case .rectangle:
            return "rectangle"
        case .ellipse:
            return "circle"
        case .path:
            return "scribble"
        case .text:
            return "text.alignleft"
        case .image:
            return "photo"
        case .group:
            return "square.stack.3d.up"
        case .symbolInstance:
            return "point.3.connected.trianglepath.dotted"
        }
    }

    private func nodePathOperation(_ node: DesignNode) -> SketchBooleanOperation {
        if let operation = node.booleanOperation,
           let decoded = SketchBooleanOperation(rawValue: operation) {
            return decoded
        }
        switch node.nodePayload {
        case .path(let path):
            return SketchBooleanOperation(rawValue: path.booleanOperation ?? -1) ?? .add
        case .rectangle(let rectangle):
            return SketchBooleanOperation(rawValue: rectangle.booleanOperation ?? rectangle.customPath?.booleanOperation ?? -1) ?? .add
        case .ellipse(let ellipse):
            return SketchBooleanOperation(rawValue: ellipse.booleanOperation ?? -1) ?? .add
        case .group(let group) where group.isSketchShapeGroup:
            return SketchBooleanOperation(rawValue: group.sketchBooleanOperation ?? -1) ?? .add
        default:
            return .add
        }
    }

    private var hasSketchBooleanOperationMenu: Bool {
        // Resolve the parent from the document hierarchy instead of trusting
        // the cached parentID on a copied/filtering tree row. Sketch's
        // operation affordance belongs to the actual ShapeGroup relationship;
        // a stale parentID must not make the control disappear.
        guard let parent = parentInDocument(of: node.id),
              case .group(let groupData) = parent.nodePayload,
              parent.children.count > 1,
              parent.children.contains(where: { $0.id == node.id }),
              // LayerTree renders children in reverse order. The visually
              // last (bottom-most) operand is the first serialized child and
              // is the base shape in Sketch, so it has no operation glyph.
              parent.children.first?.id != node.id else {
            return false
        }
        // The affordance belongs to every editable operand in a ShapeGroup,
        // including the first operand whose serialized value is Add (-1).
        // Do not infer ShapeGroup-ness from whether a child already has a
        // non-Add operation: freshly imported Sketch groups commonly have
        // only Add/None values, yet Sketch still shows the operation control.
        guard groupData.isSketchShapeGroup else { return false }
        switch node.nodePayload {
        case .path, .rectangle, .ellipse:
            return true
        case .group(let group):
            return group.isSketchShapeGroup && !node.children.isEmpty
        default:
            return false
        }
    }

    private func parentInDocument(of nodeID: NodeID) -> DesignNode? {
        func findParent(of nodeID: NodeID, in nodes: [DesignNode]) -> DesignNode? {
            for candidate in nodes {
                if candidate.children.contains(where: { $0.id == nodeID }) {
                    return candidate
                }
                if let parent = findParent(of: nodeID, in: candidate.children) {
                    return parent
                }
            }
            return nil
        }
        for page in session.dispatcher.document.pages {
            if let parent = findParent(of: nodeID, in: page.rootLayers) {
                return parent
            }
        }
        return nil
    }

    @ViewBuilder
    private func layerIcon(for node: DesignNode) -> some View {
        switch node.nodePayload {
        case .group(let group) where group.isSketchShapeGroup:
            // The group icon is a miniature of the current compound shape.
            // Rebuild it from the group's serialized child geometry so it
            // follows operand moves instead of showing a fixed union glyph.
            if let path = compoundShapePath(for: node) {
                layerPathIcon(path, node: node)
            } else {
                BooleanOperationGlyph(operation: .union)
                    .frame(width: 14, height: 14, alignment: .center)
            }
        case .path(let path):
            layerPathIcon(path, node: node)
        case .rectangle(let rectangle):
            // A Sketch rectangle with edited points is still named
            // “Rectangle”, but its custom contour is the authoritative layer
            // icon. Falling back to the generic square hides the serialized
            // asymmetric/rounded shape shown in Sketch's layer tree.
            let path = rectangle.customPath.map {
                GeometryBuilder.resolvedCustomRectanglePath($0, in: node.bounds)
            } ?? PathData(
                contours: GeometryBuilder.rectangleMesh(for: node.bounds, rectangle: rectangle).contours.map { contour in
                    PathContour(points: contour.map { PathPoint(position: $0) })
                },
                isClosed: true
            )
            layerPathIcon(path, node: node)
        default:
            Image(systemName: iconName(for: node))
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 14, height: 14, alignment: .center)
        }
    }

    private func compoundShapePath(for node: DesignNode) -> PathData? {
        guard case .group(let group) = node.nodePayload,
              group.isSketchShapeGroup else { return nil }
        let renderNode = RenderNode(
            id: node.id,
            name: node.name,
            bounds: node.bounds,
            transform: node.transform,
            booleanOperation: node.booleanOperation,
            visibility: node.visibility,
            locked: node.locked,
            opacity: node.opacity,
            blendMode: node.blendMode,
            fills: node.fills,
            strokes: node.strokes,
            effects: node.effects,
            nodePayload: node.nodePayload,
            isMask: node.isMask,
            children: node.children.map { child in
                RenderNode(
                    id: child.id,
                    name: child.name,
                    bounds: child.bounds,
                    transform: child.transform,
                    booleanOperation: child.booleanOperation,
                    visibility: child.visibility,
                    locked: child.locked,
                    opacity: child.opacity,
                    blendMode: child.blendMode,
                    fills: child.fills,
                    strokes: child.strokes,
                    effects: child.effects,
                    nodePayload: child.nodePayload,
                    isMask: child.isMask
                )
            }
        )
        let mesh = GeometryBuilder.buildMesh(for: renderNode)
        guard mesh.contours.isEmpty == false else { return nil }
        return PathData(
            contours: mesh.contours.map { contour in
                PathContour(points: contour.map { PathPoint(position: $0) })
            },
            isClosed: mesh.isClosed
        )
    }

    private func layerPathIcon(_ path: EditorCore.PathData, node: DesignNode) -> some View {
        LayerPathIcon(path: path, transform: node.transform, bounds: node.bounds)
            .stroke(
                style: StrokeStyle(
                    lineWidth: 1.35,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
            .frame(width: 16, height: 16)
    }
}

private struct BooleanOperationGlyph: View {
    let operation: SketchBooleanOperation

    var body: some View {
        Group {
            if let image = booleanOperationImage {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityLabel(operation.displayName)
    }

    private var booleanOperationImage: NSImage? {
        guard let url = Bundle.module.url(
            forResource: booleanOperationAssetName,
            withExtension: "svg"
        ), let image = NSImage(contentsOf: url) else {
            return nil
        }
        image.isTemplate = true
        return image
    }

    private var booleanOperationAssetName: String {
        switch operation {
        case .add: return "squares-add"
        case .union: return "squares-unite"
        case .subtract: return "squares-subtract"
        case .intersect: return "squares-intersect"
        case .exclude: return "squares-exclude"
        }
    }
}

private struct LayerDropTarget: Equatable {
    enum Position: Equatable {
        case above
        case below
        case inside
    }

    let nodeID: NodeID
    let position: Position
}

private struct LayerTreeDragSourceView: NSViewRepresentable {
    let nodeID: UUID
    let nodeName: String
    let onSelect: (Bool) -> Void
    let onRename: () -> Void

    func makeNSView(context: Context) -> LayerTreeDragSourceNSView {
        let view = LayerTreeDragSourceNSView()
        view.nodeID = nodeID
        view.nodeName = nodeName
        view.onSelect = onSelect
        view.onRename = onRename
        return view
    }

    func updateNSView(_ view: LayerTreeDragSourceNSView, context: Context) {
        view.nodeID = nodeID
        view.nodeName = nodeName
        view.onSelect = onSelect
        view.onRename = onRename
    }
}

private final class LayerTreeDragSourceNSView: NSView, NSDraggingSource {
    var nodeID = UUID()
    var nodeName = ""
    var onSelect: ((Bool) -> Void)?
    var onRename: (() -> Void)?
    private var mouseDownPoint = NSPoint.zero
    private var didBeginDragging = false

    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didBeginDragging = false
        let flags = event.modifierFlags
        onSelect?(flags.contains(.shift) || flags.contains(.command))
        if event.clickCount >= 2 {
            onRename?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard didBeginDragging == false else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - mouseDownPoint.x, point.y - mouseDownPoint.y) >= 4 else { return }

        didBeginDragging = true
        let item = NSDraggingItem(pasteboardWriter: NSString(string: nodeID.uuidString))
        let image = Self.makeDragImage(for: nodeName)
        item.setDraggingFrame(
            NSRect(origin: mouseDownPoint, size: image.size),
            contents: image
        )
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .move
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    private static func makeDragImage(for name: String) -> NSImage {
        let text = NSAttributedString(
            string: name,
            attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]
        )
        let textSize = text.size()
        let image = NSImage(size: NSSize(width: min(max(textSize.width + 28, 100), 220), height: 28))
        image.lockFocus()
        let rect = NSRect(origin: .zero, size: image.size)
        NSColor.controlBackgroundColor.withAlphaComponent(0.94).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
        NSColor.controlAccentColor.withAlphaComponent(0.35).setStroke()
        NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7).stroke()
        text.draw(at: NSPoint(x: 14, y: (image.size.height - textSize.height) * 0.5))
        image.unlockFocus()
        return image
    }
}

private struct LayerTreeDropDelegate: DropDelegate {
    let pageID: NodeID
    let targetNode: DesignNode
    let session: CanvasEditorSession
    @Binding var dropTarget: LayerDropTarget?
    @Binding var draggedLayerID: NodeID?

    func dropEntered(info: DropInfo) {
        guard let draggedLayerID, draggedLayerID != targetNode.id else {
            dropTarget = nil
            return
        }
        updateTarget(at: info.location)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard let draggedLayerID, draggedLayerID != targetNode.id else {
            dropTarget = nil
            return nil
        }
        updateTarget(at: info.location)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        // The marker is shared by every row. Leaving one row must not leave a
        // stale marker behind when the drag session ends without a new target.
        // A previous row can receive this callback after the next row has
        // already accepted the drag, so only the delegate that owns the
        // current marker may clear it.
        guard dropTarget?.nodeID == targetNode.id else { return }
        dropTarget = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        // Recompute from the final pointer location. SwiftUI may call
        // dropExited while the pointer leaves the previous target before it
        // calls performDrop, so the shared marker is not authoritative here.
        let finalPosition = position(at: info.location)
        // Do not read `dropTarget` back here: Binding updates are delivered
        // asynchronously by SwiftUI. Resolve the placement from the final
        // pointer position directly so a drop cannot use a stale row/zone.
        guard let placement = resolvedPlacement(for: finalPosition) else {
            clearDropStateAfterMove()
            return false
        }
        let sourceID = draggedLayerID
        let providers = info.itemProviders(for: [.text])
        guard sourceID != nil || providers.isEmpty == false else {
            dropTarget = nil
            draggedLayerID = nil
            return false
        }

        // End the visual drag state before applying the document mutation.
        // Any final dropUpdated callback delivered by AppKit after this point
        // is therefore ignored instead of restoring the old insertion line.
        dropTarget = nil
        draggedLayerID = nil

        // Internal layer-tree drags already have a stable source ID. Apply
        // them synchronously instead of depending on NSItemProvider decoding.
        if let sourceID {
            session.moveNodeInLayerTree(sourceID, to: placement)
            clearDropStateAfterMove()
            return true
        }

        guard let provider = providers.first else {
            clearDropStateAfterMove()
            return false
        }
        provider.loadDataRepresentation(forTypeIdentifier: UTType.text.identifier) { data, _ in
            let value = data.flatMap { String(data: $0, encoding: .utf8) }
            guard let value,
                  let uuid = UUID(uuidString: value) else {
                DispatchQueue.main.async {
                    clearDropStateAfterMove()
                }
                return
            }
            DispatchQueue.main.async {
                session.moveNodeInLayerTree(NodeID(rawValue: uuid), to: placement)
                clearDropStateAfterMove()
            }
        }
        return true
    }

    private func clearDropStateAfterMove() {
        dropTarget = nil
        draggedLayerID = nil
    }

    private func updateTarget(at location: CGPoint) {
        dropTarget = LayerDropTarget(nodeID: targetNode.id, position: position(at: location))
    }

    private func position(at location: CGPoint) -> LayerDropTarget.Position {
        let height: CGFloat = 24
        let y = min(max(location.y, 0), height)
        if targetNode.canContainLayerChildren && y >= height * 0.28 && y <= height * 0.72 {
            return .inside
        }
        return y < height / 2 ? .above : .below
    }

    private func resolvedPlacement(for position: LayerDropTarget.Position) -> NodePlacement? {
        guard let page = session.dispatcher.document.page(with: pageID) else {
            return nil
        }

        if position == .inside, targetNode.canContainLayerChildren {
            return NodePlacement(pageID: pageID, parentID: targetNode.id, index: targetNode.children.count)
        }

        let parentID = targetNode.parentID
        let siblings = parentID.flatMap { session.dispatcher.document.node(with: $0)?.children }
            ?? page.rootLayers
        guard let targetIndex = siblings.firstIndex(where: { $0.id == targetNode.id }) else {
            return nil
        }

        // The layer panel displays the topmost sibling first, while the
        // document stores siblings in paint order. Translate the visual drop
        // direction back to that canonical document order.
        let index: Int
        switch position {
        case .above:
            index = targetIndex + 1
        case .below:
            index = targetIndex
        case .inside:
            return nil
        }
        return NodePlacement(pageID: pageID, parentID: parentID, index: index)
    }
}

private extension DesignNode {
    var canContainLayerChildren: Bool {
        switch nodePayload {
        case .group, .artboard, .section:
            return true
        case .rectangle, .ellipse, .path, .text, .image, .symbolInstance, .slice:
            return false
        }
    }
}

/// The layer list uses the actual path outline instead of one generic path
/// glyph, matching Sketch's per-layer shape previews.
private struct LayerPathIcon: Shape {
    let path: EditorCore.PathData
    let transform: EditorCore.Transform2D
    let bounds: EditorCore.Rect2D

    func path(in rect: CGRect) -> Path {
        // Path points are stored in document coordinates, while Sketch's
        // layer thumbnail reflects the layer transform (including mirror).
        // Apply that serialized transform before fitting the outline; using
        // only the raw points makes mirrored operands indistinguishable in
        // the component tree.
        // Use the same contour construction as canvas geometry. `cgPath()`
        // only emits anchors and explicit Bézier handles; edited Sketch
        // rectangles also encode their visible rounding in point radii.
        // Omitting that step makes both Rectangle operands look like plain
        // polygons in the layer tree.
        let mesh = GeometryBuilder.pathMesh(for: bounds, path: path)
        let rawPath = CGMutablePath()
        for contour in mesh.contours {
            guard let first = contour.first else { continue }
            rawPath.move(to: first.cgPoint)
            for point in contour.dropFirst() {
                rawPath.addLine(to: point.cgPoint)
            }
            if path.isClosed { rawPath.closeSubpath() }
        }
        let center = CGPoint(
            x: (bounds.minX + bounds.maxX) * 0.5,
            y: (bounds.minY + bounds.maxY) * 0.5
        )
        var sourceTransform = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: transform.rotation * .pi / 180)
            .scaledBy(
                x: transform.scale.width == 0 ? 1 : transform.scale.width,
                y: transform.scale.height == 0 ? 1 : transform.scale.height
            )
            .translatedBy(x: -center.x, y: -center.y)
        let sourcePath = rawPath.copy(using: &sourceTransform) ?? rawPath
        let bounds = sourcePath.boundingBoxOfPath
        guard bounds.width > 0, bounds.height > 0 else { return Path() }

        let inset: CGFloat = 1.5
        let target = rect.insetBy(dx: inset, dy: inset)
        let scale = min(target.width / bounds.width, target.height / bounds.height)
        let scaledWidth = bounds.width * scale
        let scaledHeight = bounds.height * scale
        let offsetX = target.midX - scaledWidth / 2 - bounds.minX * scale
        let offsetY = target.midY - scaledHeight / 2 - bounds.minY * scale
        let transform = CGAffineTransform(translationX: offsetX, y: offsetY)
            .scaledBy(x: scale, y: scale)
        return Path(sourcePath).applying(transform)
    }
}

/// A small source-driven preview for a symbol instance. It walks the
/// expanded master tree instead of drawing a preset-specific bitmap or icon.
/// Nested symbol instances therefore contribute their own children naturally.
private struct SymbolInstancePreview: View {
    let node: DesignNode

    var body: some View {
        Canvas { context, size in
            let rootBounds = node.bounds.normalized
            drawChildren(node.children, in: &context, rootBounds: rootBounds, size: size)
        }
        .frame(width: 40, height: 30)
        .clipped()
    }

    private func drawChildren(
        _ children: [DesignNode],
        in context: inout GraphicsContext,
        rootBounds: Rect2D,
        size: CGSize
    ) {
        var index = 0
        while index < children.count {
            let child = children[index]
            guard child.visibility else {
                index += 1
                continue
            }

            if child.isMask,
               let maskPath = maskPath(for: child, rootBounds: rootBounds, size: size),
               index + 1 < children.count {
                var clippedContext = context
                clippedContext.clip(to: maskPath)
                drawNode(children[index + 1], in: &clippedContext, rootBounds: rootBounds, size: size)
                index += 2
                continue
            }

            drawNode(child, in: &context, rootBounds: rootBounds, size: size)
            index += 1
        }
    }

    private func drawNode(
        _ node: DesignNode,
        in context: inout GraphicsContext,
        rootBounds: Rect2D,
        size: CGSize
    ) {
        guard node.visibility else { return }
        let frame = mappedFrame(node.bounds, rootBounds: rootBounds, size: size)

        switch node.nodePayload {
        case .ellipse:
            drawShape(Path(ellipseIn: frame), node: node, in: &context)
        case .rectangle, .artboard, .section, .slice:
            drawShape(Path(frame), node: node, in: &context)
        case .path(let path):
            let source = path.cgPath()
            let sourceBounds = source.boundingBoxOfPath
            guard sourceBounds.width > 0, sourceBounds.height > 0 else { break }
            let scale = min(frame.width / sourceBounds.width, frame.height / sourceBounds.height)
            let transform = CGAffineTransform(
                translationX: frame.midX - sourceBounds.midX * scale,
                y: frame.midY - sourceBounds.midY * scale
            ).scaledBy(x: scale, y: scale)
            drawShape(Path(source).applying(transform), node: node, in: &context)
        case .group(let group):
            // ShapeGroup paint is serialized on the group in Sketch. The
            // importer intentionally leaves direct paths unpainted so the
            // Metal renderer can resolve the compound geometry once. This
            // preview uses the same source-derived compound mesh rather than
            // drawing overlapping child paths independently.
            if group.isSketchShapeGroup,
               node.fills.contains(where: \.enabled) || node.strokes.contains(where: \.enabled) {
                drawCompoundShapeGroup(node, rootBounds: rootBounds, size: size, in: &context)
            }
        case .symbolInstance, .text, .image:
            break
        }

        if case .group(let group) = node.nodePayload,
           group.isSketchShapeGroup,
           node.fills.contains(where: \.enabled) || node.strokes.contains(where: \.enabled) {
            return
        }
        drawChildren(node.children, in: &context, rootBounds: rootBounds, size: size)
    }

    private func drawCompoundShapeGroup(
        _ node: DesignNode,
        rootBounds: Rect2D,
        size: CGSize,
        in context: inout GraphicsContext
    ) {
        let mesh = GeometryBuilder.buildMesh(for: renderNode(from: node))
        guard mesh.triangles.isEmpty == false else { return }
        let fill = node.fills.first(where: \.enabled)
        let color = fill.map {
            Color(nsColor: $0.color.inspectorNSColor).opacity($0.opacity * node.opacity)
        }
        guard let color else { return }

        for triangle in mesh.triangles {
            var path = Path()
            path.move(to: mappedPoint(triangle.a, rootBounds: rootBounds, size: size))
            path.addLine(to: mappedPoint(triangle.b, rootBounds: rootBounds, size: size))
            path.addLine(to: mappedPoint(triangle.c, rootBounds: rootBounds, size: size))
            path.closeSubpath()
            context.fill(path, with: .color(color))
        }
    }

    private func drawShape(
        _ path: Path,
        node: DesignNode,
        in context: inout GraphicsContext
    ) {
        if let fill = node.fills.first(where: \.enabled) {
            context.fill(
                path,
                with: .color(Color(nsColor: fill.color.inspectorNSColor).opacity(fill.opacity * node.opacity))
            )
        }
        if let stroke = node.strokes.first(where: \.enabled) {
            context.stroke(
                path,
                with: .color(Color(nsColor: stroke.color.inspectorNSColor).opacity(node.opacity)),
                lineWidth: max(0.5, stroke.width)
            )
        }
    }

    private func maskPath(
        for node: DesignNode,
        rootBounds: Rect2D,
        size: CGSize
    ) -> Path? {
        if case .ellipse = node.nodePayload {
            return Path(ellipseIn: mappedFrame(node.bounds, rootBounds: rootBounds, size: size))
        }
        for child in node.children {
            if let path = maskPath(for: child, rootBounds: rootBounds, size: size) {
                return path
            }
        }
        return nil
    }

    private func mappedFrame(_ bounds: Rect2D, rootBounds: Rect2D, size: CGSize) -> CGRect {
        let frame = bounds.normalized
        let root = rootBounds.normalized
        let width = max(root.size.width, 0.001)
        let height = max(root.size.height, 0.001)
        let scale = min(size.width / width, size.height / height)
        let contentWidth = width * scale
        let contentHeight = height * scale
        let originX = (size.width - contentWidth) * 0.5
        let originY = (size.height - contentHeight) * 0.5
        return CGRect(
            x: originX + (frame.minX - root.minX) * scale,
            y: originY + (frame.minY - root.minY) * scale,
            width: frame.size.width * scale,
            height: frame.size.height * scale
        )
    }

    private func renderNode(from node: DesignNode) -> RenderNode {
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
            children: node.children.map(renderNode(from:))
        )
    }

    private func mappedPoint(_ point: Point2D, rootBounds: Rect2D, size: CGSize) -> CGPoint {
        let root = rootBounds.normalized
        let scale = min(size.width / max(root.size.width, 0.001), size.height / max(root.size.height, 0.001))
        return CGPoint(
            x: (size.width - root.size.width * scale) * 0.5 + (point.x - root.minX) * scale,
            y: (size.height - root.size.height * scale) * 0.5 + (point.y - root.minY) * scale
        )
    }
}

private struct ArtboardPresetSection: Identifiable {
    let title: String
    let presets: [ArtboardPreset]

    var id: String { title }
}

private struct ArtboardPresetPickerView: View {
    @ObservedObject var session: CanvasEditorSession
    let sections: [ArtboardPresetSection]
    let selectedSize: Size2D?
    let onSelect: (ArtboardPreset) -> Void
    let onClearPreset: () -> Void

    @State private var expandedSections: Set<String> = ["Phone"]

    private let accent = Color(nsColor: .systemBlue)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                onClearPreset()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Artboard")
                        .font(.system(size: 15, weight: .regular))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isCustomSelected ? accent.opacity(0.12) : Color.clear)
                )
            }
            .buttonStyle(.plain)

            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                DisclosureGroup(
                    isExpanded: binding(for: section.title)
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(section.presets, id: \.self) { preset in
                            Button {
                                onSelect(preset)
                            } label: {
                                HStack(spacing: 12) {
                                    Text(preset.name)
                                        .font(.system(size: 15, weight: .regular))
                                        .foregroundStyle(.primary)
                                    Spacer(minLength: 0)
                                    Text(preset.sizeLabel)
                                        .font(.system(size: 15, weight: .regular))
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(isPresetSelected(preset) ? accent.opacity(0.12) : Color.clear)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.leading, 4)
                    .padding(.top, 4)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: expandedSections.contains(section.title) ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 12, height: 12)
                        Text(verbatim: localizedEditorString(section.title))
                            .font(.system(size: 16, weight: .regular))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
                .tint(.primary)

                if index < sections.count - 1 {
                    Divider().padding(.vertical, 6)
                }
            }
        }
    }

    private var isCustomSelected: Bool {
        session.selectedArtboardPreset == nil && selectedSize == nil
    }

    private func isPresetSelected(_ preset: ArtboardPreset) -> Bool {
        if let selectedPreset = session.selectedArtboardPreset {
            return selectedPreset == preset
        }
        guard let selectedSize else { return false }
        return abs(selectedSize.width - preset.size.width) < 0.5
            && abs(selectedSize.height - preset.size.height) < 0.5
    }

    private func binding(for section: String) -> Binding<Bool> {
        Binding(
            get: { expandedSections.contains(section) },
            set: { isExpanded in
                if isExpanded {
                    expandedSections.insert(section)
                } else {
                    expandedSections.remove(section)
                }
            }
        )
    }
}

private struct InspectorSectionDescriptor {
    let title: String
    let accessory: AnyView?
    let content: AnyView
}

private struct SymbolOverrideEditorView: View {
    let node: DesignNode
    let title: String
    let sourcePath: String
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "command")
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.headline)
                Spacer(minLength: 0)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            editorTextField("搜索", text: .constant(""))
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 10) {
                SymbolInstancePreview(node: node)
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.callout.weight(.medium))
                    Text(verbatim: localizedEditorString("当前"))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.9))
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor)
            )

            if sourcePath.isEmpty == false {
                Text(sourcePath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(12)
        .frame(width: 280)
    }
}

private func inspectorSection<Content: View>(
    title: String,
    accessory: AnyView? = nil,
    @ViewBuilder content: () -> Content
) -> InspectorSectionDescriptor {
    InspectorSectionDescriptor(title: title, accessory: accessory, content: AnyView(content()))
}

private struct InspectorMenuLabel: View {
    let title: String
    let icon: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            Text(verbatim: localizedEditorString(title))
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .frame(height: 32)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        )
    }
}

private struct PropertyCard<Content: View>: View {
    let title: String
    let accessory: AnyView?
    @ViewBuilder let content: Content

    init(title: String, accessory: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.accessory = accessory
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(verbatim: localizedEditorString(title))
                    // Keep section labels at the same scale as inspector
                    // controls such as the font-family selector. The
                    // previous fixed semibold size made labels like Layout
                    // and Style visually compete with the selected layer.
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                accessory
            }
            content
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PlaceholderRow: View {
    let title: String
    let isPrimary: Bool

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3)
                .fill(isPrimary ? Color.accentColor : Color.secondary.opacity(0.55))
                .frame(width: 10, height: 10)
            Text(title)
                .font(.callout)
            Spacer()
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isPrimary ? Color.accentColor.opacity(0.12) : Color.clear)
        )
    }
}

private struct FontFamilyPicker: View {
    @Binding var selectedFontName: String
    let usedFontNames: [String]
    @Binding var isPresented: Bool
    @State private var searchText = ""
    @State private var filter: FontLibraryFilter = .all

    private var options: [FontFamilyOption] {
        FontFamilyOption.allOptions(selectedFontName: selectedFontName)
    }

    private var libraryOptions: [FontFamilyOption] {
        switch filter {
        case .used:
            return FontFamilyOption.usedOptions(
                usedFontNames: usedFontNames,
                selectedFontName: selectedFontName
            )
        case .all:
            return options
        }
    }

    private var filteredOptions: [FontFamilyOption] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.isEmpty == false else { return libraryOptions }
        return libraryOptions.filter { option in
            option.searchText.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Fonts")
                    .font(.headline)
                Spacer(minLength: 0)
                Button {
                    isPresented = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }

            Picker("", selection: $filter) {
                Text(verbatim: localizedEditorString("使用中")).tag(FontLibraryFilter.used)
                Text(verbatim: localizedEditorString("所有字体")).tag(FontLibraryFilter.all)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.secondary)

                TextField("Search fonts", text: $searchText)
                    .textFieldStyle(.plain)

                if searchText.isEmpty == false {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.55), lineWidth: 1)
            )

            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(filteredOptions) { option in
                        Button {
                            selectedFontName = option.fontName
                            isPresented = false
                        } label: {
                            FontPreviewRow(
                                option: option,
                                isSelected: option.matches(selectedFontName)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 460)
        }
        .padding(14)
        .frame(width: 360)
    }
}

private enum FontLibraryFilter: Hashable {
    case used
    case all
}

private struct FontFamilyOption: Identifiable, Hashable {
    let familyName: String
    let fontName: String
    let displayName: String

    var id: String { familyName }

    var searchText: String {
        "\(displayName) \(familyName) \(fontName)"
    }

    func matches(_ selectedFontName: String) -> Bool {
        selectedFontName == fontName
            || selectedFontName == familyName
            || selectedFontName == displayName
    }

    static func allOptions(selectedFontName: String) -> [FontFamilyOption] {
        let manager = NSFontManager.shared
        var optionsByFamily: [String: FontFamilyOption] = [:]

        for family in manager.availableFontFamilies {
            let representativeFontName = representativeFontName(for: family, manager: manager)
            let option = FontFamilyOption(
                familyName: family,
                fontName: representativeFontName,
                displayName: displayName(for: representativeFontName, fallback: family)
            )
            optionsByFamily[family] = option
        }

        if optionsByFamily.values.contains(where: { $0.matches(selectedFontName) }) == false {
            optionsByFamily[selectedFontName] = FontFamilyOption(
                familyName: selectedFontName,
                fontName: selectedFontName,
                displayName: displayName(for: selectedFontName, fallback: selectedFontName)
            )
        }

        return optionsByFamily.values.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    static func usedOptions(usedFontNames: [String], selectedFontName: String) -> [FontFamilyOption] {
        let all = allOptions(selectedFontName: selectedFontName)
        let usedKeys = Set(usedFontNames.flatMap { normalizedKeys(for: $0) })

        let filtered = all.filter { option in
            [option.familyName, option.fontName, option.displayName].contains { candidate in
                usedKeys.contains(normalized(candidate))
            }
        }

        let selectedOption = all.first(where: { $0.matches(selectedFontName) })
        var combined = filtered
        if let selectedOption, combined.contains(where: { $0.id == selectedOption.id }) == false {
            combined.insert(selectedOption, at: 0)
        }

        return combined.isEmpty ? all : combined.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    static func displayName(for fontName: String) -> String {
        let manager = NSFontManager.shared
        if let family = manager.availableFontFamilies.first(where: { $0 == fontName }),
           let option = allOptions(selectedFontName: fontName).first(where: { $0.familyName == family }) {
            return option.displayName
        }
        return displayName(for: fontName, fallback: fontName)
    }

    private static func representativeFontName(for family: String, manager: NSFontManager) -> String {
        guard let members = manager.availableMembers(ofFontFamily: family),
              members.isEmpty == false else {
            return family
        }

        let candidates = members.compactMap { member -> (fontName: String, faceName: String) in
            let fontName = member.first as? String ?? family
            let faceName = member.dropFirst().first as? String ?? ""
            return (fontName, faceName)
        }

        if let regular = candidates.first(where: { candidate in
            let font = candidate.fontName.lowercased()
            let face = candidate.faceName.lowercased()
            return font.contains("regular")
                || face.contains("regular")
                || font.contains("roman")
                || face.contains("roman")
                || face.contains("常规")
        }) {
            return regular.fontName
        }

        return candidates.first?.fontName ?? family
    }

    private static func displayName(for fontName: String, fallback: String) -> String {
        let font = CTFontCreateWithName(fontName as CFString, 17, nil)
        if let localized = CTFontCopyLocalizedName(font, kCTFontFamilyNameKey, nil) as String?,
           localized.isEmpty == false {
            return localized
        }
        return fallback
    }

    private static func normalizedKeys(for fontName: String) -> [String] {
        let font = CTFontCreateWithName(fontName as CFString, 17, nil)
        let familyName = CTFontCopyFamilyName(font) as String
        let displayName = CTFontCopyDisplayName(font) as String
        return [
            normalized(fontName),
            normalized(familyName),
            normalized(displayName)
        ]
    }

    private static func normalized(_ string: String) -> String {
        string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

private struct FontPreviewRow: View {
    let option: FontFamilyOption
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                } else {
                    Color.clear
                }
            }
            .frame(width: 18, height: 18)

            Text(option.displayName)
                .font(Font.custom(option.fontName, size: 15))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? Color.gray.opacity(0.12) : Color.clear)
        )
    }
}

private struct DeferredInspectorTextField: View {
    let placeholder: String
    @Binding var value: String
    @State private var draft: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(placeholder, text: $draft)
            .textFieldStyle(.roundedBorder)
            .focused($isFocused)
            .onAppear(perform: syncDraftFromValue)
            .onChange(of: value) { _ in
                if !isFocused {
                    syncDraftFromValue()
                }
            }
            .onChange(of: isFocused) { focused in
                if !focused {
                    commitDraft()
                }
            }
            .onSubmit(commitDraft)
    }

    private func syncDraftFromValue() {
        draft = value
    }

    private func commitDraft() {
        guard draft != value else { return }
        value = draft
    }
}

private struct DeferredInspectorNumberField: View {
    @Binding var value: Double
    let integerOnly: Bool
    let placeholder: String

    @State private var draft: String = ""
    @FocusState private var isFocused: Bool

    init(value: Binding<Double>, integerOnly: Bool, placeholder: String = "") {
        self._value = value
        self.integerOnly = integerOnly
        self.placeholder = placeholder
    }

    var body: some View {
        TextField(placeholder, text: $draft)
            // Match the color inspector's numeric fields. Explicitly using
            // the macOS callout size and tabular-looking monospaced metrics
            // keeps X/Y/W/H and style values consistent with hex/opacity.
            .font(.system(.callout, design: .monospaced))
            .multilineTextAlignment(.trailing)
            .textFieldStyle(.plain)
            .focused($isFocused)
            .onAppear(perform: syncDraftFromValue)
            .onChange(of: value) { _ in
                if !isFocused {
                    syncDraftFromValue()
                }
            }
            .onChange(of: isFocused) { focused in
                if !focused {
                    commitDraft()
                }
            }
            .onSubmit(commitDraft)
    }

    private func syncDraftFromValue() {
        draft = integerOnly
            ? String(Int(value.rounded()))
            : Self.format(value)
    }

    private func commitDraft() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            syncDraftFromValue()
            return
        }

        if integerOnly {
            guard let parsed = Double(trimmed) else {
                syncDraftFromValue()
                return
            }
            let nextValue = Double(Int(parsed.rounded()))
            guard nextValue != value else { return }
            value = nextValue
        } else {
            guard let parsed = Double(trimmed) else {
                syncDraftFromValue()
                return
            }
            guard parsed != value else { return }
            value = parsed
        }
    }

    private static func format(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        return String(value)
    }
}

/// Sketch-style editor for an image fill.  The image preview is the imported
/// source asset only; it never reads from, or rasterizes, the canvas drawable.
private struct ImageFillControlsView: View {
    @ObservedObject var session: CanvasEditorSession
    let fill: EditorCore.FillStyle
    let index: Int
    let onReplace: () -> Void

    @State private var showingImageResourcePopover = false

    private var image: ImageData? { fill.pattern.image }
    private var mode: Int { fill.pattern.imagePatternFillType ?? 2 }
    private var modeLabel: String {
        switch mode {
        case 0: return "平铺"
        case 1: return "填充"
        default: return "拉伸"
        }
    }
    private var blendLabel: String {
        sketchBlendModeOptions.first(where: { $0.value == fill.blendMode })?.label ?? fill.blendMode
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                showingImageResourcePopover = true
            } label: {
                HStack(spacing: 8) {
                    imageThumbnail(image)
                        .frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                    Text(verbatim: image?.fileName ?? localizedEditorString("未选择图片"))
                        .lineLimit(1)
                        .foregroundStyle(image == nil ? .secondary : .primary)
                    Spacer(minLength: 0)
                    Text(verbatim: localizedEditorString("替换"))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.gray.opacity(0.10)))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showingImageResourcePopover, arrowEdge: .trailing) {
                imageResourcePopover
            }

            HStack(spacing: 8) {
                imageFillModePicker
                imageFillNumberField(
                    label: "比例",
                    value: Binding(
                        get: { fill.pattern.scale },
                        set: { value in
                            session.updateSelectedFill(at: index) { $0.pattern.scale = max(value, 0.0001) }
                        }
                    ),
                    width: 92
                )
            }

            blendModePicker
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.gray.opacity(0.1)))
    }

    private var imageFillModePicker: some View {
        Menu {
            editorButton("平铺") { setMode(0) }
            editorButton("填充") { setMode(1) }
            editorButton("拉伸") { setMode(2) }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "photo.on.rectangle")
                    .foregroundStyle(.secondary)
                Text(verbatim: localizedEditorString(modeLabel))
                    .font(.callout.weight(.medium))
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(width: 132, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.gray.opacity(0.14)))
        }
        .menuStyle(.borderlessButton)
    }

    private var blendModePicker: some View {
        Menu {
            editorPicker("混合模式", selection: Binding(
                get: { fill.blendMode },
                set: { value in session.updateSelectedFill(at: index) { $0.blendMode = value } }
            )) {
                ForEach(sketchBlendModeOptions) { option in
                    Text(option.label).tag(option.value)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "circle.lefthalf.filled")
                    .font(.system(size: 14))
                Text(verbatim: localizedEditorString(blendLabel))
                    .font(.callout.weight(.medium))
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.gray.opacity(0.14)))
        }
        .menuStyle(.borderlessButton)
    }

    private var imageResourcePopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "square.3.layers.3d")
                Spacer()
                Image(systemName: "circle")
                Image(systemName: "rectangle.grid.3x3")
                Image(systemName: "photo.on.rectangle")
                    .foregroundStyle(.tint)
                Button {
                    showingImageResourcePopover = false
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
            }
            .font(.system(size: 16, weight: .medium))

            imagePreview(image)
                .frame(width: 360, height: 230)
                .background(Color.gray.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            imageResourceModePicker

            HStack(spacing: 8) {
                blendModePicker
                imageFillNumberField(
                    label: "不透明度",
                    value: Binding(
                        get: { fill.opacity * 100 },
                        set: { value in session.updateSelectedFill(at: index) { $0.opacity = min(max(value, 0), 100) / 100 } }
                    ),
                    width: 100
                )
            }

            Divider()

            resourceMenuRow(title: "通用图像", icon: "globe") {
                onReplace()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(EditorCore.FillTexturePreset.all) { preset in
                        fillTextureThumbnail(preset)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(isSelected(preset) ? Color.accentColor : .clear, lineWidth: 2)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .onTapGesture { setPreset(preset) }
                            .help(preset.title)
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 390)
    }

    private func resourceMenuRow(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(.secondary)
                Text(verbatim: localizedEditorString(title)).font(.callout.weight(.medium))
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.gray.opacity(0.14)))
        }
        .buttonStyle(.plain)
    }

    private var imageResourceModePicker: some View {
        Menu {
            editorButton("平铺") { setMode(0) }
            editorButton("填充") { setMode(1) }
            editorButton("拉伸") { setMode(2) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "photo.on.rectangle")
                    .foregroundStyle(.secondary)
                    Text(verbatim: localizedEditorString(modeLabel))
                    .font(.callout.weight(.medium))
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.gray.opacity(0.14)))
        }
        .menuStyle(.borderlessButton)
    }

    private func imagePreview(_ image: ImageData?) -> some View {
        Group {
            if let data = previewData(for: image), let nsImage = NSImage(data: data) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else if image != nil {
                editorLabel("图像数据缺失", systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func previewData(for image: ImageData?) -> Data? {
        image?.data
    }

    private func imageThumbnail(_ image: ImageData?) -> some View {
        imagePreview(image)
            .frame(width: 38, height: 38)
            .background(Color.gray.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func imageFillNumberField(label: String, value: Binding<Double>, width: CGFloat) -> some View {
        HStack(spacing: 5) {
            Text(verbatim: localizedEditorString(label)).foregroundStyle(.secondary)
            DeferredInspectorNumberField(value: value, integerOnly: false)
                .frame(width: width - 42)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.gray.opacity(0.14)))
    }

    private func setMode(_ value: Int) {
        session.updateSelectedFill(at: index) { $0.pattern.imagePatternFillType = value }
    }

    private func setImage(_ image: ImageData?) {
        session.updateSelectedFill(at: index) { fill in
            fill.kind = image == nil ? .solid : .image
            fill.pattern.image = image
        }
    }

    private func isSelected(_ preset: EditorCore.FillTexturePreset) -> Bool {
        guard fill.kind == .image, let image = fill.pattern.image else { return false }
        return image.fileName == preset.fileName
    }

    private func setPreset(_ preset: EditorCore.FillTexturePreset) {
        session.updateSelectedFill(at: index) { fill in
            let wasEnabled = fill.enabled
            fill.kind = .image
            fill.pattern.image = preset.imageData
            fill.pattern.imagePatternFillType = 0
            fill.pattern.scale = 1
            fill.enabled = wasEnabled
        }
    }

    private func fillTextureThumbnail(_ preset: EditorCore.FillTexturePreset) -> some View {
        imagePreview(preset.imageData)
        .frame(width: 38, height: 38)
        .background(Color.gray.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

}
