import AppKit
import ComponentLibrary
import Combine
import EditorCore
import EditorCommands
import EditorInteraction
import MetalKit
import UniformTypeIdentifiers

@MainActor
public final class CanvasViewController: NSViewController {
    public private(set) var viewport: CanvasViewport
    private let selectToolButton = NSButton()
    private let selectToolDropdownButton = NSButton()
    private let frameToolButton = NSButton()
    private let frameToolDropdownButton = NSButton()
    private let shapeToolButton = NSButton()
    private let shapeToolDropdownButton = NSButton()
    private let penToolButton = NSButton()
    private let penToolDropdownButton = NSButton()
    private let vectorEditToolButton = NSButton()
    private let booleanToolButton = NSButton()
    private let booleanToolDropdownButton = NSButton()
    private let arrangeToolButton = NSButton()
    private let arrangeToolDropdownButton = NSButton()
    private let textToolButton = NSButton()
    private let messageCenterButton = NSButton()
    private let zoomPopupButton = ZoomControlView()
    private lazy var selectToolMenuInstance = makeSelectToolMenu()
    private lazy var frameToolMenuInstance = makeFrameToolMenu()
    private lazy var shapeToolMenuInstance = makeShapeToolMenu()
    private lazy var penToolMenuInstance = makePenToolMenu()
    private lazy var booleanToolMenuInstance = makeBooleanToolMenu()
    private lazy var arrangeToolMenuInstance = makeArrangeToolMenu()
    private let metalView: CanvasMetalView
    // Building a RenderScene walks and normalizes the complete selected page.
    // Keep that work off the main actor so selecting a large page cannot block
    // AppKit event delivery while the Metal view is being invalidated.
    private var sceneBuildTask: Task<Void, Never>?
    private var sceneBuildGeneration: UInt = 0
    private let canvasStackView = NSView()
    private let minimapView = CanvasMinimapView(frame: .zero)
    private let toolbarBottomBorder = NSView()
    private let toolbarClusterView = NSView()
    private var metalRenderScene: RenderScene?
    public let session: CanvasEditorSession
    public var onMessageCenterRequested: (() -> Void)?
    private var sessionSubscription: AnyCancellable?
    private var selectionSubscription: AnyCancellable?
    private var documentChangeSubscription: AnyCancellable?
    private var pageSelectionSubscription: AnyCancellable?
    private var didConfigureInitialViewport = false
    private var lastSyncedViewportSize = Size2D()
    private var redrawScheduled = false
    private var sessionUpdateScheduled = false
    private var sessionUpdateGeneration = 0
    private var lastToolbarSelectionState: ToolbarSelectionState?
    private var toolbarImageCache: [String: NSImage] = [:]
    private var toolbarSymbolImageCache: [String: NSImage] = [:]
    private var shapeToolIconImageCache: [String: NSImage] = [:]
    private enum RadialGradientDragHandle {
        case center
        case axisEnd
        case ratio
    }
    private var radialGradientDrag: (handle: RadialGradientDragHandle, fillIndex: Int, bounds: Rect2D)?
    private var pendingRadialGradient: GradientFill?
    private var hoveredNodeID: NodeID?
    // A resize commits the document before its replacement RenderScene has
    // finished building. Keep the last live overlay through that gap so the
    // renderer cannot briefly fall back to the previous static ICB.
    private var settlingResizeOverlay: CanvasMetalInteractionOverlay?
    public let layoutMetrics = CanvasLayoutMetrics()

    public init(document: DesignDocument? = nil, selectedPageID: NodeID? = nil) {
        let initialDocument = document ?? Self.makeDefaultDocument()
        let initialPageID = selectedPageID ?? initialDocument.pages.first?.id ?? NodeID()
        let dispatcher = CommandDispatcher(document: initialDocument)
        self.session = CanvasEditorSession(dispatcher: dispatcher, selectedPageID: initialPageID)
        self.viewport = CanvasViewport(
            origin: .init(),
            zoomScale: 1,
            viewportSize: .init(width: 1, height: 1)
        )
        self.metalView = CanvasMetalView(embeddedFonts: initialDocument.embeddedFonts)
        super.init(nibName: nil, bundle: nil)
        self.metalView.componentDropHandler = { [weak self] payload, point in
            guard let self else { return false }
            self.session.insertComponent(payload.component, libraryName: payload.libraryName, at: point)
            return true
        }
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func makeDefaultDocument() -> DesignDocument {
        let pageID = NodeID()
        return DesignDocument(
            metadata: .init(name: "Untitled"),
            pages: [
                DesignPage(id: pageID, name: "Page 1", rootLayers: [])
            ]
        )
    }

    public override func loadView() {
        let container = CanvasRootView()
        container.wantsLayer = true

        let chrome = NSStackView()
        chrome.orientation = .vertical
        chrome.spacing = 8
        chrome.translatesAutoresizingMaskIntoConstraints = false

        configureToolbarButtons()
        session.setTool(.select)
        session.setMoveToolMode(.move)
        sessionSubscription = session.objectWillChange.sink { [weak self] _ in
            guard let self else { return }
            // Dragging already submits the lightweight interaction overlay
            // directly from handleCanvasMouseDragged. Do not also rebuild the
            // toolbar/inspector hierarchy for every NSEvent while the pointer
            // is moving; that work runs on the main actor and starves both
            // guide updates and Metal frame submission. The final mouse-up
            // notification still performs the full session synchronization.
            guard !self.session.isInteractionActive else { return }
            self.scheduleSessionUpdate()
        }
        // Selection is the latency-sensitive path. `objectWillChange` is
        // emitted before @Published installs the new SelectionState, so the
        // generic session update intentionally hops to the next main-queue
        // turn. Subscribe to the published value as well: this fires after
        // the new selection is installed and lets the canvas submit its
        // lightweight selection overlay in the same event turn as the layer
        // tree and Inspector updates.
        selectionSubscription = session.$selection.sink { [weak self] _ in
            guard let self, !self.session.isInteractionActive else { return }
            // Invalidate a generic objectWillChange refresh that was queued
            // before @Published delivered this selection. The immediate
            // path below supersedes it and prevents a duplicate Metal frame.
            self.sessionUpdateGeneration &+= 1
            self.sessionUpdateScheduled = false
            self.updateToolbarSelection()
            self.syncInteractionOverlay()
            self.requestCanvasRedraw()
        }
        documentChangeSubscription = session.dispatcher.documentDidChange.sink { [weak self] _ in
            self?.refreshMetalScene()
        }
        pageSelectionSubscription = session.$selectedPageID
            .sink { [weak self] pageID in
                // Use the page ID carried by the published selection event.
                // Reading session.selectedPageID again here can observe the
                // previous value while SwiftUI is still committing the row.
                let callbackStart = DispatchTime.now().uptimeNanoseconds
                print("[PagePerf] pageSelection sink begin page=\(String(describing: pageID))")
                self?.refreshMetalScene(for: pageID)
                let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - callbackStart) / 1_000_000
                print("[PagePerf] pageSelection sink end ms=\(String(format: "%.2f", elapsedMs))")
            }
        zoomPopupButton.onOptionSelected = { [weak self] index in
            self?.zoomSelectionChanged(index: index)
        }

        messageCenterButton.image = cachedToolbarImage(
            named: "bell",
            canvasSize: 28,
            template: true
        )
        messageCenterButton.imagePosition = .imageOnly
        messageCenterButton.title = ""
        messageCenterButton.bezelStyle = .shadowlessSquare
        messageCenterButton.controlSize = .small
        messageCenterButton.isBordered = false
        messageCenterButton.translatesAutoresizingMaskIntoConstraints = false
        messageCenterButton.contentTintColor = NSColor(calibratedRed: 0.541, green: 0.541, blue: 0.541, alpha: 1)
        messageCenterButton.toolTip = NSLocalizedString("消息中心", bundle: .module, comment: "Message Center tooltip")
        messageCenterButton.target = self
        messageCenterButton.action = #selector(messageCenterPressed(_:))
        messageCenterButton.setContentHuggingPriority(.required, for: .horizontal)
        messageCenterButton.setContentCompressionResistancePriority(.required, for: .horizontal)
 
        let selectToolGroup = NSStackView(views: [selectToolButton, selectToolDropdownButton])
        let frameToolGroup = NSStackView(views: [frameToolButton, frameToolDropdownButton])
        let shapeToolGroup = NSStackView(views: [shapeToolButton, shapeToolDropdownButton])
        let penToolGroup = NSStackView(views: [penToolButton, penToolDropdownButton])
        let booleanToolGroup = NSStackView(views: [booleanToolButton, booleanToolDropdownButton])
        let arrangeToolGroup = NSStackView(views: [arrangeToolButton, arrangeToolDropdownButton])
        [selectToolGroup, frameToolGroup, shapeToolGroup, penToolGroup, booleanToolGroup, arrangeToolGroup].forEach {
            $0.orientation = .horizontal
            $0.alignment = .centerY
            $0.distribution = .fill
            $0.spacing = 2
            $0.translatesAutoresizingMaskIntoConstraints = false
        }

        let toolbarGroup = NSStackView(views: [selectToolGroup, frameToolGroup, shapeToolGroup, penToolGroup, vectorEditToolButton, booleanToolGroup, arrangeToolGroup, textToolButton])
        toolbarGroup.orientation = .horizontal
        toolbarGroup.alignment = .centerY
        toolbarGroup.distribution = .fill
        toolbarGroup.spacing = 6
        toolbarGroup.translatesAutoresizingMaskIntoConstraints = false

        let toolbarLeadingSpacer = NSView()
        let toolbarMiddleSpacer = NSView()
        let toolbarDivider = NSView()
        [toolbarLeadingSpacer, toolbarMiddleSpacer].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            $0.setContentHuggingPriority(.defaultLow, for: .horizontal)
            $0.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        toolbarDivider.translatesAutoresizingMaskIntoConstraints = false
        toolbarDivider.wantsLayer = true
        toolbarDivider.layer?.backgroundColor = NSColor.separatorColor.cgColor

        let toolbarRow = NSStackView(views: [
            toolbarLeadingSpacer,
            toolbarGroup,
            toolbarMiddleSpacer,
            toolbarDivider,
            messageCenterButton,
            zoomPopupButton
        ])
        toolbarRow.orientation = .horizontal
        toolbarRow.alignment = .centerY
        toolbarRow.distribution = .fill
        toolbarRow.spacing = 12
        toolbarRow.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            toolbarLeadingSpacer.widthAnchor.constraint(equalTo: toolbarMiddleSpacer.widthAnchor),
            toolbarDivider.widthAnchor.constraint(equalToConstant: 1),
            toolbarDivider.heightAnchor.constraint(equalToConstant: 20)
        ])

        prepareToolbarLayoutLayers(
            toolbarRow: toolbarRow,
            toolbarGroup: toolbarGroup,
            selectToolGroup: selectToolGroup,
            frameToolGroup: frameToolGroup,
            shapeToolGroup: shapeToolGroup
        )

        metalView.translatesAutoresizingMaskIntoConstraints = false
        metalView.viewport = viewport
        installCanvasInteractionHandlers()

        chrome.addArrangedSubview(toolbarRow)

        canvasStackView.translatesAutoresizingMaskIntoConstraints = false
        // Give the CAMetalLayer a stable local coordinate space.
        canvasStackView.wantsLayer = true
        canvasStackView.addSubview(metalView)
        minimapView.translatesAutoresizingMaskIntoConstraints = false
        canvasStackView.addSubview(minimapView)
        minimapView.onNavigate = { [weak self] documentPoint in
            guard let self else { return }
            let nextOrigin = Point2D(
                x: documentPoint.x - self.viewport.viewportSize.width * 0.5 / self.viewport.zoomScale,
                y: documentPoint.y - self.viewport.viewportSize.height * 0.5 / self.viewport.zoomScale
            )
            self.applyViewport(CanvasViewport(
                origin: nextOrigin,
                zoomScale: self.viewport.zoomScale,
                viewportSize: self.viewport.viewportSize
            ))
        }

        toolbarBottomBorder.translatesAutoresizingMaskIntoConstraints = false
        toolbarBottomBorder.wantsLayer = true
        toolbarBottomBorder.layer?.backgroundColor = NSColor(calibratedWhite: 0.88, alpha: 1).cgColor

        container.addSubview(chrome)
        container.addSubview(canvasStackView)
        container.addSubview(toolbarBottomBorder)

        container.scrollWheelHandler = { [weak self] event in
            self?.handleScrollWheel(event)
        }

        NSLayoutConstraint.activate([
            chrome.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            chrome.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            chrome.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),

            canvasStackView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            canvasStackView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            canvasStackView.topAnchor.constraint(equalTo: chrome.bottomAnchor, constant: 10),
            canvasStackView.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            toolbarBottomBorder.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            toolbarBottomBorder.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            toolbarBottomBorder.bottomAnchor.constraint(equalTo: canvasStackView.topAnchor),
            toolbarBottomBorder.heightAnchor.constraint(equalToConstant: 1),

            metalView.leadingAnchor.constraint(equalTo: canvasStackView.leadingAnchor),
            metalView.trailingAnchor.constraint(equalTo: canvasStackView.trailingAnchor),
            metalView.topAnchor.constraint(equalTo: canvasStackView.topAnchor),
            metalView.bottomAnchor.constraint(equalTo: canvasStackView.bottomAnchor)
            ,minimapView.leadingAnchor.constraint(equalTo: canvasStackView.leadingAnchor, constant: 16)
            ,minimapView.bottomAnchor.constraint(equalTo: canvasStackView.bottomAnchor, constant: -16)
            ,minimapView.widthAnchor.constraint(equalToConstant: 190)
            ,minimapView.heightAnchor.constraint(equalToConstant: 128)
        ])

        view = container

        updateToolbarSelection()
        syncViewportStateIfPossible()
    }

    public override func viewDidLayout() {
        super.viewDidLayout()
        layoutMetrics.updateToolbarBottomY(toolbarBottomBorder.frame.maxY)
        // The camera rectangle in the minimap is derived from the logical
        // canvas viewport. Keep that size synchronized after the window or
        // split view is resized; otherwise the canvas uses the new drawable
        // size while the minimap keeps drawing the old white viewport frame.
        syncViewportStateIfPossible()
    }

    public override func viewDidAppear() {
        super.viewDidAppear()
        syncViewportStateIfPossible()
    }

    @objc private func messageCenterPressed(_ sender: NSButton) {
        onMessageCenterRequested?()
    }

    public func setMessageBadge(count: Int) {
        messageCenterButton.image = cachedToolbarImage(
            named: count > 0 ? "bell-dot" : "bell",
            canvasSize: 28,
            // bell-dot is a双色 asset: keep the bell gray and the unread dot red.
            template: count == 0
        )
    }

    public override func scrollWheel(with event: NSEvent) {
        handleScrollWheel(event)
    }

    private func handleScrollWheel(_ event: NSEvent) {
        let anchorPoint = metalView.convert(event.locationInWindow, from: nil)
        let anchorInCanvas = Point2D(x: Double(anchorPoint.x), y: Double(anchorPoint.y))
        if event.modifierFlags.contains(.command) {
            let scrollDelta = event.scrollingDeltaY == 0 ? event.deltaY : event.scrollingDeltaY
            let nextZoom = viewport.zoomScale * pow(2, Double(scrollDelta) * 0.02)
            applyViewport(viewport.zoomed(to: nextZoom, anchoredAt: anchorInCanvas))
        } else {
            applyViewport(viewport.panned(by: Point2D(x: Double(event.scrollingDeltaX), y: Double(event.scrollingDeltaY))))
        }
    }

    private func handleCanvasKeyDown(_ event: NSEvent) -> Bool {
        guard let characters = event.charactersIgnoringModifiers?.lowercased(), !characters.isEmpty else { return false }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers.contains(.shift), characters == "1" {
            fitViewportOnSelectedPage()
            syncViewportViews(refreshImmediately: true)
            return true
        }
        if modifiers.contains(.shift), characters == "2" {
            fitViewportOnSelection()
            return true
        }
        guard modifiers.contains(.command) else { return false }
        switch characters {
        case "+", "=":
            zoomAroundViewportCenter(by: 2)
            return true
        case "-", "_":
            zoomAroundViewportCenter(by: 0.5)
            return true
        case "0":
            fitViewportOnSelectedPage()
            syncViewportViews(refreshImmediately: true)
            return true
        default:
            return false
        }
    }

    private func zoomAroundViewportCenter(by factor: Double) {
        let center = Point2D(x: viewport.viewportSize.width * 0.5, y: viewport.viewportSize.height * 0.5)
        applyViewport(viewport.zoomed(to: viewport.zoomScale * factor, anchoredAt: center))
    }

    public override func mouseDown(with event: NSEvent) {
        handleCanvasMouseDown(event)
    }

    public override func mouseDragged(with event: NSEvent) {
        handleCanvasMouseDragged(event)
    }

    public override func mouseUp(with event: NSEvent) {
        handleCanvasMouseUp(event)
    }

    private func installCanvasInteractionHandlers() {
        metalView.mouseDownHandler = { [weak self] event in
            self?.handleCanvasMouseDown(event)
        }
        metalView.mouseDraggedHandler = { [weak self] event in
            self?.handleCanvasMouseDragged(event)
        }
        metalView.mouseUpHandler = { [weak self] event in
            self?.handleCanvasMouseUp(event)
        }
        metalView.mouseMovedHandler = { [weak self] event in
            self?.handleCanvasMouseMoved(event)
        }
        metalView.keyDownHandler = { [weak self] event in
            self?.handleCanvasKeyDown(event) ?? false
        }
    }

    private func handleCanvasMouseMoved(_ event: NSEvent) {
        let point = documentPoint(from: event)
        let nextHoveredNodeID = session.tool == .select ? session.hitTest(point)?.nodeID : nil
        guard nextHoveredNodeID != hoveredNodeID else { return }
        hoveredNodeID = nextHoveredNodeID
        syncInteractionOverlay()
        requestCanvasRedraw()
    }

    private func handleCanvasMouseDown(_ event: NSEvent) {
        view.window?.makeFirstResponder(metalView)
        settlingResizeOverlay = nil
        let point = documentPoint(from: event)
        if beginRadialGradientDrag(at: point) {
            return
        }
        // Vector editing owns all pointer input for the active path. Resize
        // must not get a chance to consume a path-point drag, even when the
        // point sits on the layer bounds corner.
        if !session.isVectorEditingActive(),
           session.beginResizeSelection(at: point, hitRadius: resizeHandleHitRadius()) {
            syncInteractionOverlay()
            requestCanvasRedraw()
            return
        }
        session.mouseDown(
            at: point,
            modifiers: canvasInputModifiers(from: event),
            clickCount: event.clickCount
        )
        if session.tool == .select {
            return
        }
        updateToolbarSelection()
        syncInteractionOverlay()
        requestCanvasRedraw()
    }

    private func resizeHandleHitRadius() -> Double {
        // Match the visible handle's half-size in document coordinates.
        // The previous 10-point floor made a small Boolean shape's handle
        // hit area overlap its interior, so an ordinary drag was interpreted
        // as a resize.
        max(4, 7 / max(viewport.zoomScale, 0.1))
    }

    private func handleCanvasMouseDragged(_ event: NSEvent) {
        if let drag = radialGradientDrag {
            updateRadialGradientDrag(drag, at: documentPoint(from: event))
            syncInteractionOverlay()
            requestCanvasRedraw()
            return
        }
        session.mouseDragged(at: documentPoint(from: event), modifiers: canvasInputModifiers(from: event))
        syncInteractionOverlay()
        requestCanvasRedraw()
    }

    private func handleCanvasMouseUp(_ event: NSEvent) {
        if radialGradientDrag != nil {
            if let pendingRadialGradient {
                let fillIndex = radialGradientDrag?.fillIndex ?? 0
                session.updateSelectedFill(at: fillIndex) { fill in
                    guard fill.kind == .radialGradient else { return }
                    fill.gradient = pendingRadialGradient
                }
            }
            pendingRadialGradient = nil
            radialGradientDrag = nil
            syncInteractionOverlay()
            requestCanvasRedraw()
            return
        }
        let resizeOverlay = session.isResizingSelection ? metalView.interactionOverlay : nil
        session.mouseUp(at: documentPoint(from: event))
        if let resizeOverlay, resizeOverlay.hasGeometryPreview {
            settlingResizeOverlay = resizeOverlay
        }
        updateToolbarSelection()
        syncInteractionOverlay()
        // The document mutation may publish on the next main-queue turn.
        // Mark the next settled frame as complete so it cannot reuse the
        // interaction-time culling result.
        metalView.requestCompleteRender()
        requestCanvasRedraw()
    }

    private func documentPoint(from event: NSEvent) -> Point2D {
        let localPoint = metalView.convert(event.locationInWindow, from: nil)
        return viewport.documentPoint(from: Point2D(x: Double(localPoint.x), y: Double(localPoint.y)))
    }

    private func canvasInputModifiers(from event: NSEvent) -> CanvasInputModifiers {
        var modifiers: CanvasInputModifiers = []
        if event.modifierFlags.contains(.shift) {
            modifiers.insert(.shift)
        }
        if event.modifierFlags.contains(.command) {
            modifiers.insert(.command)
        }
        if event.modifierFlags.contains(.option) {
            modifiers.insert(.option)
        }
        return modifiers
    }

    @objc private func selectToolPressed(_ sender: NSButton) {
        session.setTool(.select)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func penToolPressed(_ sender: NSButton) {
        session.setTool(.pen)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func penToolDropdownPressed(_ sender: NSButton) {
        updateMenuSelectionStates()
        showMenu(penToolMenuInstance, from: sender)
    }

    @objc private func vectorEditToolPressed(_ sender: NSButton) {
        if session.isVectorEditingActive() {
            session.endVectorEditing()
        } else {
            session.setTool(.select)
            session.beginVectorEditingSelectedNode()
        }
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func textToolPressed(_ sender: NSButton) {
        session.setTool(.text)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    private func zoomSelectionChanged(index: Int) {
        let anchor = Point2D(x: viewport.viewportSize.width * 0.5, y: viewport.viewportSize.height * 0.5)
        switch index {
        case 0:
            zoomAroundViewportCenter(by: 2)
        case 1:
            zoomAroundViewportCenter(by: 0.5)
        case 2:
            fitViewportOnSelectedPage()
            syncViewportViews()
        case 3:
            applyViewport(viewport.zoomed(to: 0.5, anchoredAt: anchor))
        case 4:
            applyViewport(viewport.zoomed(to: 1.0, anchoredAt: anchor))
        case 5:
            applyViewport(viewport.zoomed(to: 2.0, anchoredAt: anchor))
        case 6:
            presentCustomZoomDialog()
        default:
            break
        }
    }

    private func presentCustomZoomDialog() {
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("自定义缩放", bundle: .module, comment: "Custom zoom dialog title")
        alert.informativeText = NSLocalizedString("请输入缩放倍率（百分比）", bundle: .module, comment: "Custom zoom dialog description")
        alert.addButton(withTitle: NSLocalizedString("确定", bundle: .module, comment: "Confirm button"))
        alert.addButton(withTitle: NSLocalizedString("取消", bundle: .module, comment: "Cancel button"))

        let field = NSTextField(string: "\(Int((viewport.zoomScale * 100).rounded()))%")
        field.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
        field.alignment = .right
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        field.selectText(nil)

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let raw = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = raw.hasSuffix("%") ? String(raw.dropLast()) : raw
        guard let percentage = Double(number), percentage.isFinite, percentage > 0 else { return }
        applyViewport(viewport.zoomed(to: percentage / 100, anchoredAt: Point2D(
            x: viewport.viewportSize.width * 0.5,
            y: viewport.viewportSize.height * 0.5
        )))
    }

    public func resetViewport() {
        fitViewportOnSelectedPage()
        didConfigureInitialViewport = true
        syncViewportViews()
    }

    public func documentPoint(from viewPoint: Point2D) -> Point2D {
        viewport.documentPoint(from: viewPoint)
    }

    public func viewPoint(from documentPoint: Point2D) -> Point2D {
        viewport.viewPoint(from: documentPoint)
    }

    public func exportNodeImage(for nodeID: NodeID, format: ExportFormat, scale: Double) -> CGImage? {
        metalView.exportNodeImage(for: nodeID, scale: scale)
    }

    public func exportNodeSVG(for nodeID: NodeID) throws -> Data {
        let scene = SceneBuilder().build(from: session.document, pageID: session.selectedPageID)
        func find(_ nodes: [RenderNode], ancestors: [RenderNode] = []) -> (RenderNode, [RenderNode])? {
            for node in nodes {
                if node.id == nodeID { return (node, ancestors) }
                if let found = find(node.children, ancestors: ancestors + [node]) { return found }
            }
            return nil
        }
        guard let (node, ancestors) = find(scene.rootNodes) else { throw SVGExportError.emptyGeometry }
        return try SVGExporter.export(node, ancestors: ancestors, embeddedFonts: session.document.embeddedFonts)
    }

    private func fitViewportOnSelectedPage() {
        let viewportSize = currentViewportSize()
        guard viewportSize.width > 0, viewportSize.height > 0 else { return }
        let artboardBounds = session.document.page(with: session.selectedPageID)?.artboardBounds
            ?? session.document.pages.first?.artboardBounds
            ?? Rect2D(origin: .init(), size: .init(width: 595, height: 842))
        let artboardSize = artboardBounds.size
        let fitWidth = viewportSize.width / max(artboardSize.width, 1)
        let fitHeight = viewportSize.height / max(artboardSize.height, 1)
        let fitScale = max(0.1, min(fitWidth, fitHeight) * 0.8)
        let viewportCenter = Point2D(
            x: viewportSize.width * 0.5,
            y: viewportSize.height * 0.5
        )
        let artboardCenter = artboardBounds.center
        let origin = Point2D(
            x: artboardCenter.x - viewportCenter.x / fitScale,
            y: artboardCenter.y - viewportCenter.y / fitScale
        )
        viewport = CanvasViewport(
            origin: origin,
            zoomScale: fitScale,
            viewportSize: viewportSize
        )
    }

    private func fitViewportOnSelection() {
        guard let bounds = session.selectedBoundsList().reduce(nil, { (result: Rect2D?, next: Rect2D) in
            result.map { $0.union(next) } ?? next
        }) else {
            fitViewportOnSelectedPage()
            syncViewportViews(refreshImmediately: true)
            return
        }
        let viewportSize = currentViewportSize()
        guard viewportSize.width > 0, viewportSize.height > 0 else { return }
        let scale = min(
            viewportSize.width / max(bounds.size.width * 1.2, 1),
            viewportSize.height / max(bounds.size.height * 1.2, 1)
        )
        let fitScale = min(max(scale, CanvasViewport.minimumZoomScale), CanvasViewport.maximumZoomScale)
        let center = Point2D(x: viewportSize.width * 0.5, y: viewportSize.height * 0.5)
        viewport = CanvasViewport(
            origin: Point2D(x: bounds.center.x - center.x / fitScale, y: bounds.center.y - center.y / fitScale),
            zoomScale: fitScale,
            viewportSize: viewportSize
        )
        syncViewportViews(refreshImmediately: true)
    }

    private func syncViewportStateIfPossible() {
        syncViewportStateIfPossible(viewportSizeOverride: nil)
    }

    private func syncViewportStateIfPossible(viewportSizeOverride: Size2D?) {
        let currentSize = viewportSizeOverride ?? currentViewportSize()
        guard currentSize.width > 0, currentSize.height > 0 else { return }
        if !didConfigureInitialViewport || viewport.viewportSize != currentSize {
            viewport.viewportSize = currentSize
            didConfigureInitialViewport = true
        }
        syncViewportViews()
    }

    private func applyViewport(_ nextViewport: CanvasViewport) {
        viewport = nextViewport
        syncViewportViews(refreshImmediately: true)
    }

    private func syncViewportViews(refreshImmediately: Bool = false) {
        syncViewportViews(refreshImmediately: refreshImmediately, viewportSizeOverride: nil)
    }

    private func syncViewportViews(refreshImmediately: Bool = false, viewportSizeOverride: Size2D?) {
        let nextViewportSize = viewportSizeOverride ?? currentViewportSize()
        guard nextViewportSize.width > 0, nextViewportSize.height > 0 else { return }
        lastSyncedViewportSize = nextViewportSize
        if metalView.viewport != viewport { metalView.viewport = viewport }
        // Keep the editable field synchronized with the camera without
        // rebuilding the combo-box item list.
        zoomPopupButton.setPercentage(viewport.zoomScale * 100)
        syncMetalScene()
        minimapView.update(
            scene: metalRenderScene,
            viewport: viewport,
            embeddedFonts: session.document.embeddedFonts
        )
        if refreshImmediately {
            requestCanvasRedraw()
        }
    }

    private func syncMetalScene() {
        if metalRenderScene == nil {
            refreshMetalScene()
            return
        }
        syncInteractionOverlay()
        if metalView.renderScene != metalRenderScene {
            metalView.renderScene = metalRenderScene
        }
    }

    private func refreshMetalScene(for pageID: NodeID? = nil) {
        let viewportSize = currentViewportSize()
        guard viewportSize.width > 0, viewportSize.height > 0 else {
            return
        }
        let selectedPageID = pageID ?? session.selectedPageID
        let document = session.dispatcher.document
        sceneBuildGeneration &+= 1
        let generation = sceneBuildGeneration
        let buildStart = DispatchTime.now().uptimeNanoseconds
        let pageLayerCount = document.page(with: selectedPageID)?.rootLayers.count ?? 0
        print("[PagePerf] request page=\(selectedPageID) rootLayers=\(pageLayerCount) generation=\(generation)")
        DispatchQueue.main.async { [weak self] in
            guard let self, self.sceneBuildGeneration == generation else { return }
            let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - buildStart) / 1_000_000
            print("[PagePerf] main-turn-after-request page=\(selectedPageID) ms=\(String(format: "%.2f", elapsedMs))")
        }

        sceneBuildTask?.cancel()
        sceneBuildTask = Task { [weak self] in
            // Use a fresh builder for each immutable document snapshot. The
            // builder owns diff state and is not shared across concurrent
            // page-build tasks.
            let detachedStart = DispatchTime.now().uptimeNanoseconds
            var scene = await Task.detached(priority: .userInitiated) {
                SceneBuilder().build(from: document, pageID: selectedPageID)
            }.value
            // SceneBuilder is intentionally created per immutable background
            // build, so its local revision starts at 1 for every build. The
            // Metal renderer needs a controller-wide identity instead;
            // otherwise a committed edit can be paired with the same
            // pageID/revision and incorrectly reuse the previous static ICB.
            scene.revision = Int(generation)
            let detachedMs = Double(DispatchTime.now().uptimeNanoseconds - detachedStart) / 1_000_000
            let resumedMs = Double(DispatchTime.now().uptimeNanoseconds - buildStart) / 1_000_000
            print("[PagePerf] scene-build-continuation page=\(selectedPageID) detachedMs=\(String(format: "%.2f", detachedMs)) elapsedMs=\(String(format: "%.2f", resumedMs))")

            guard !Task.isCancelled else { return }
            guard let self,
                  self.sceneBuildGeneration == generation,
                  self.session.selectedPageID == selectedPageID else {
                print("[PagePerf] discarded page=\(selectedPageID) generation=\(generation)")
                return
            }
            let totalMs = Double(DispatchTime.now().uptimeNanoseconds - buildStart) / 1_000_000
            print("[PagePerf] ready page=\(scene.pageName) revision=\(scene.revision) rootNodes=\(scene.rootNodes.count) detachedMs=\(String(format: "%.2f", detachedMs)) totalMs=\(String(format: "%.2f", totalMs))")
            self.metalRenderScene = scene
            self.metalView.embeddedFonts = document.embeddedFonts
            self.settlingResizeOverlay = nil
            self.syncInteractionOverlay()
            self.metalView.renderScene = scene
            self.minimapView.update(
                scene: scene,
                viewport: self.viewport,
                embeddedFonts: document.embeddedFonts
            )
            self.requestCanvasRedraw()
        }
    }

    private func syncInteractionOverlay() {
        if let settlingResizeOverlay {
            if metalView.interactionOverlay != settlingResizeOverlay {
                metalView.interactionOverlay = settlingResizeOverlay
            }
            return
        }
        let radialEditor = session.radialGradientEditingNodeID == session.selection.primaryNodeID
            ? radialGradientEditor()
            : nil
        let nextOverlay = CanvasMetalInteractionOverlay(
            selectedNodeIDs: Set(session.selection.selectedNodeIDs),
            primaryNodeID: session.selection.primaryNodeID,
            hoveredNodeID: hoveredNodeID,
            editingNodeID: session.selection.editingNodeID,
            editingPath: session.selection.editingNodeID.flatMap { nodeID in
                guard let node = session.document.node(with: nodeID),
                      case .path(let path) = node.nodePayload else { return nil }
                return path
            },
            selectedPathPointIDs: Set(session.selection.selectedPathPointIDs),
            pendingBoundsByNodeID: session.pendingBoundsByNodeID,
            pendingPathByNodeID: session.pendingPathByNodeID,
            activeAlignmentGuides: session.activeAlignmentGuides,
            stackDropGuide: session.stackDropGuide,
            marqueeRect: session.marqueeRect,
            isInteractionActive: session.isInteractionActive,
            radialGradientEditor: radialEditor,
            radialGradientOverride: pendingRadialGradient.flatMap { gradient in
                guard let editor = radialEditor else { return nil }
                return CanvasRadialGradientOverride(nodeID: editor.nodeID, fillIndex: editor.fillIndex, gradient: gradient)
            }
        )
        if metalView.interactionOverlay != nextOverlay {
            metalView.interactionOverlay = nextOverlay
        }
    }

    private func radialGradientEditor() -> CanvasRadialGradientEditor? {
        guard let nodeID = session.selection.primaryNodeID,
              let node = session.dispatcher.document.node(with: nodeID),
              let fillIndex = node.fills.firstIndex(where: { $0.enabled && $0.kind == .radialGradient }),
              node.fills.indices.contains(fillIndex) else { return nil }
        let fill = node.fills[fillIndex]
        let gradient = pendingRadialGradient ?? fill.gradient
        let center = Point2D(
            x: node.bounds.origin.x + gradient.fromX * node.bounds.size.width,
            y: node.bounds.origin.y + gradient.fromY * node.bounds.size.height
        )
        let axisEnd = Point2D(
            x: node.bounds.origin.x + gradient.toX * node.bounds.size.width,
            y: node.bounds.origin.y + gradient.toY * node.bounds.size.height
        )
        let axis = Point2D(x: axisEnd.x - center.x, y: axisEnd.y - center.y)
        let axisLength = max(hypot(axis.x, axis.y), 0.0001)
        let perpendicular = Point2D(x: -axis.y / axisLength, y: axis.x / axisLength)
        let ratioPoint = Point2D(
            x: center.x + perpendicular.x * axisLength * gradient.aspectRatio,
            y: center.y + perpendicular.y * axisLength * gradient.aspectRatio
        )
        return CanvasRadialGradientEditor(
            nodeID: nodeID,
            fillIndex: fillIndex,
            center: center,
            axisEnd: axisEnd,
            ratioPoint: ratioPoint,
            radius: axisLength
        )
    }

    private func beginRadialGradientDrag(at point: Point2D) -> Bool {
        guard session.radialGradientEditingNodeID == session.selection.primaryNodeID else { return false }
        guard let editor = radialGradientEditor() else { return false }
        let tolerance = max(8 / max(viewport.zoomScale, 0.01), 10)
        let candidates: [(RadialGradientDragHandle, Point2D)] = [
            (.center, editor.center),
            (.axisEnd, editor.axisEnd),
            (.ratio, editor.ratioPoint)
        ]
        guard let hit = candidates.min(by: { distance($0.1, point) < distance($1.1, point) }),
              distance(hit.1, point) <= tolerance else { return false }
        radialGradientDrag = (hit.0, editor.fillIndex, session.dispatcher.document.node(with: editor.nodeID)?.bounds ?? .init())
        pendingRadialGradient = session.dispatcher.document.node(with: editor.nodeID)?.fills[editor.fillIndex].gradient
        return true
    }

    private func updateRadialGradientDrag(
        _ drag: (handle: RadialGradientDragHandle, fillIndex: Int, bounds: Rect2D),
        at point: Point2D
    ) {
        guard var gradient = pendingRadialGradient,
              let editor = radialGradientEditor() else { return }
        let bounds = drag.bounds
        let normalizedX = (point.x - bounds.origin.x) / max(bounds.size.width, 0.0001)
        let normalizedY = (point.y - bounds.origin.y) / max(bounds.size.height, 0.0001)
        switch drag.handle {
        case .center:
            let dx = editor.axisEnd.x - editor.center.x
            let dy = editor.axisEnd.y - editor.center.y
            let next = Point2D(x: normalizedX, y: normalizedY)
            gradient.fromX = next.x
            gradient.fromY = next.y
            gradient.toX = next.x + dx / max(bounds.size.width, 0.0001)
            gradient.toY = next.y + dy / max(bounds.size.height, 0.0001)
        case .axisEnd:
            gradient.toX = normalizedX
            gradient.toY = normalizedY
        case .ratio:
            let axis = Point2D(x: editor.axisEnd.x - editor.center.x, y: editor.axisEnd.y - editor.center.y)
            let axisLength = max(hypot(axis.x, axis.y), 0.0001)
            let delta = Point2D(x: point.x - editor.center.x, y: point.y - editor.center.y)
            let ratio = abs((-axis.y * delta.x + axis.x * delta.y) / (axisLength * axisLength))
            gradient.aspectRatio = max(ratio, 0.0001)
        }
        pendingRadialGradient = gradient
    }

    private func distance(_ lhs: Point2D, _ rhs: Point2D) -> Double {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }

    private func requestCanvasRedraw() {
        metalView.requestRender()
    }

    private func scheduleSessionUpdate() {
        guard !sessionUpdateScheduled else { return }
        sessionUpdateScheduled = true
        let generation = sessionUpdateGeneration
        let scheduledAt = DispatchTime.now().uptimeNanoseconds
        print("[PagePerf] session-update scheduled")
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.sessionUpdateGeneration == generation else {
                self.sessionUpdateScheduled = false
                return
            }
            let startMs = Double(DispatchTime.now().uptimeNanoseconds - scheduledAt) / 1_000_000
            print("[PagePerf] session-update begin queuedMs=\(String(format: "%.2f", startMs))")
            self.sessionUpdateScheduled = false
            let toolbarStart = DispatchTime.now().uptimeNanoseconds
            self.updateToolbarSelection()
            let toolbarMs = Double(DispatchTime.now().uptimeNanoseconds - toolbarStart) / 1_000_000
            let overlayStart = DispatchTime.now().uptimeNanoseconds
            self.syncInteractionOverlay()
            let overlayMs = Double(DispatchTime.now().uptimeNanoseconds - overlayStart) / 1_000_000
            self.metalView.requestCompleteRender()
            self.scheduleCanvasRedraw()
            let totalMs = Double(DispatchTime.now().uptimeNanoseconds - scheduledAt) / 1_000_000
            print("[PagePerf] session-update end toolbarMs=\(String(format: "%.2f", toolbarMs)) overlayMs=\(String(format: "%.2f", overlayMs)) totalMs=\(String(format: "%.2f", totalMs))")
        }
    }

    // Selection changes should not wait for a synchronous Metal submission
    // before SwiftUI can update the layer tree and Inspector.
    private func scheduleCanvasRedraw() {
        guard !redrawScheduled else { return }
        redrawScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.redrawScheduled = false
            self.requestCanvasRedraw()
        }
    }

    private func currentViewportSize() -> Size2D {
        let metalSize = metalView.bounds.size
        return Size2D(width: Double(max(metalSize.width, 0)), height: Double(max(metalSize.height, 0)))
    }

    private var toolDescription: String {
        if let shapeToolMode = session.tool.shapeToolMode {
            return shapeToolDisplayName(for: shapeToolMode.canvasTool)
        }
        switch session.tool {
        case .select:
            return "Select"
        case .rectangle, .line, .arrow, .ellipse, .triangle, .polygon, .star:
            return shapeToolDisplayName(for: session.tool)
        case .artboard:
            return "Artboard"
        case .section:
            return "Section"
        case .slice:
            return "Slice"
        case .pen:
            return "Pen"
        case .pencil:
            return "Pencil"
        case .text:
            return "Text"
        }
    }

    private func configureToolbarButtons() {
        configureToolbarButton(selectToolButton, image: moveToolButtonImage(), action: #selector(selectToolPressed(_:)))
        configureDropdownButton(selectToolDropdownButton, action: #selector(selectToolDropdownPressed(_:)))

        configureToolbarButton(frameToolButton, image: frameToolButtonImage(), action: #selector(frameToolPressed(_:)))
        configureDropdownButton(frameToolDropdownButton, action: #selector(frameToolDropdownPressed(_:)))

        configureToolbarButton(shapeToolButton, image: shapeToolButtonImage(), action: #selector(shapeToolPressed(_:)))
        configureDropdownButton(shapeToolDropdownButton, action: #selector(shapeToolDropdownPressed(_:)))

        configureToolbarButton(penToolButton, image: penToolButtonImage(), action: #selector(penToolPressed(_:)))
        configureDropdownButton(penToolDropdownButton, action: #selector(penToolDropdownPressed(_:)))
        configureToolbarButton(vectorEditToolButton, image: vectorEditToolButtonImage(), action: #selector(vectorEditToolPressed(_:)))
        configureToolbarButton(booleanToolButton, image: booleanToolButtonImage(), action: #selector(booleanToolPressed(_:)))
        configureDropdownButton(booleanToolDropdownButton, action: #selector(booleanToolDropdownPressed(_:)))
        configureToolbarButton(arrangeToolButton, image: arrangeToolButtonImage(), action: #selector(arrangeToolPressed(_:)))
        configureDropdownButton(arrangeToolDropdownButton, action: #selector(arrangeToolDropdownPressed(_:)))
        configureToolbarButton(textToolButton, image: toolbarImage(named: "type", canvasSize: 28, template: true), action: #selector(textToolPressed(_:)))

        configureSelectMenu()
        configureFrameMenu()
        configureShapeMenu()
        configurePenMenu()
        configureBooleanMenu()
        configureArrangeMenu()
        updateToolbarSelection()
    }

    private func configureToolbarButton(_ button: NSButton, image: NSImage?, action: Selector) {
        button.image = image
        button.imagePosition = .imageOnly
        button.title = ""
        button.controlSize = .small
        button.bezelStyle = .shadowlessSquare
        button.isBordered = false
        button.translatesAutoresizingMaskIntoConstraints = false
        button.target = self
        button.action = action
        button.wantsLayer = true
        button.layer?.cornerRadius = 4
        if #available(macOS 10.15, *) {
            button.layer?.cornerCurve = .continuous
        }
        button.layer?.masksToBounds = true
        // Keep the hit target and selected background aligned with the
        // 24×24 Figma-style assets. The previous 40 pt square was sized for
        // the old padded PNGs and made the new SVG toolbar look oversized.
        button.heightAnchor.constraint(equalToConstant: 32).isActive = true
        button.widthAnchor.constraint(equalToConstant: 32).isActive = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .vertical)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .vertical)
    }

    private func configureDropdownButton(_ button: NSButton, action: Selector) {
        button.image = toolbarDropdownImage(systemName: "chevron.down")
        button.imagePosition = .imageOnly
        button.title = ""
        button.controlSize = .small
        button.bezelStyle = .shadowlessSquare
        button.isBordered = false
        button.translatesAutoresizingMaskIntoConstraints = false
        button.target = self
        button.action = action
        button.wantsLayer = false
        button.heightAnchor.constraint(equalToConstant: 32).isActive = true
        button.widthAnchor.constraint(equalToConstant: 12).isActive = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .vertical)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .vertical)
    }

    private func updateToolbarSelection() {
        let nextState = ToolbarSelectionState(
            tool: session.tool,
            moveToolMode: session.moveToolMode,
            frameToolMode: session.frameToolMode,
            shapeToolMode: session.shapeToolMode,
            isVectorEditing: session.isVectorEditingActive(),
            canEditVector: session.isVectorEditingActive() || session.canBeginVectorEditingSelectedNode(),
            canUseBoolean: session.canApplyBooleanOperation(.add)
                || session.canApplyBooleanOperation(.union)
                || session.canFlattenSelectionToPaths(),
            canArrange: session.canGroupSelection() || session.canUngroupSelection() || session.canReorderSelection()
        )
        guard lastToolbarSelectionState != nextState else { return }
        lastToolbarSelectionState = nextState

        let activeBlue = NSColor.systemBlue
        let normalGray = NSColor(calibratedRed: 0.541, green: 0.541, blue: 0.541, alpha: 1)
        let selectedBackground = activeBlue.cgColor
        let normalBackground = NSColor.white.cgColor

        let isVectorEditing = nextState.isVectorEditing
        selectToolButton.contentTintColor = session.tool == .select && !isVectorEditing ? .white : normalGray
        selectToolDropdownButton.contentTintColor = normalGray
        frameToolButton.contentTintColor = (session.tool == .artboard || session.tool == .section || session.tool == .slice) ? .white : normalGray
        frameToolDropdownButton.contentTintColor = normalGray
        shapeToolButton.contentTintColor = session.tool.isShapeTool ? .white : normalGray
        shapeToolDropdownButton.contentTintColor = normalGray
        penToolButton.contentTintColor = (session.tool == .pen || session.tool == .pencil) ? .white : normalGray
        penToolDropdownButton.contentTintColor = normalGray
        let canEditVector = nextState.canEditVector
        vectorEditToolButton.isEnabled = canEditVector
        vectorEditToolButton.contentTintColor = isVectorEditing ? .white : (canEditVector ? normalGray : NSColor.disabledControlTextColor)
        let canUseBoolean = nextState.canUseBoolean
        booleanToolButton.isEnabled = canUseBoolean
        booleanToolDropdownButton.isEnabled = canUseBoolean
        booleanToolButton.contentTintColor = canUseBoolean ? normalGray : NSColor.disabledControlTextColor
        booleanToolDropdownButton.contentTintColor = canUseBoolean ? normalGray : NSColor.disabledControlTextColor
        let canArrange = nextState.canArrange
        arrangeToolButton.isEnabled = canArrange
        arrangeToolDropdownButton.isEnabled = canArrange
        arrangeToolButton.contentTintColor = canArrange ? normalGray : NSColor.disabledControlTextColor
        arrangeToolDropdownButton.contentTintColor = canArrange ? normalGray : NSColor.disabledControlTextColor
        textToolButton.contentTintColor = session.tool == .text ? .white : normalGray

        selectToolButton.layer?.backgroundColor = session.tool == .select && !isVectorEditing ? selectedBackground : normalBackground
        frameToolButton.layer?.backgroundColor = (session.tool == .artboard || session.tool == .section || session.tool == .slice) ? selectedBackground : normalBackground
        shapeToolButton.layer?.backgroundColor = session.tool.isShapeTool ? selectedBackground : normalBackground
        penToolButton.layer?.backgroundColor = (session.tool == .pen || session.tool == .pencil) ? selectedBackground : normalBackground
        vectorEditToolButton.layer?.backgroundColor = isVectorEditing ? selectedBackground : normalBackground
        booleanToolButton.layer?.backgroundColor = normalBackground
        arrangeToolButton.layer?.backgroundColor = normalBackground
        textToolButton.layer?.backgroundColor = session.tool == .text ? selectedBackground : normalBackground

        selectToolButton.image = moveToolButtonImage()
        frameToolButton.image = frameToolButtonImage()
        shapeToolButton.image = shapeToolButtonImage()
        penToolButton.image = penToolButtonImage()
        vectorEditToolButton.image = vectorEditToolButtonImage()
        booleanToolButton.image = booleanToolButtonImage()
        arrangeToolButton.image = arrangeToolButtonImage()
        textToolButton.image = cachedToolbarImage(named: "type", canvasSize: 28, template: true)
        textToolButton.contentTintColor = session.tool == .text ? .white : normalGray

        updateMenuSelectionStates()
    }

    @objc private func selectToolDropdownPressed(_ sender: NSButton) {
        showMenu(selectToolMenuInstance, from: sender)
    }

    @objc private func frameToolDropdownPressed(_ sender: NSButton) {
        showMenu(frameToolMenuInstance, from: sender)
    }

    @objc private func shapeToolDropdownPressed(_ sender: NSButton) {
        showMenu(shapeToolMenuInstance, from: sender)
    }

    @objc private func arrangeToolPressed(_ sender: NSButton) {
        if session.canUngroupSelection() {
            session.ungroupSelection()
            updateToolbarSelection()
            requestCanvasRedraw()
            return
        }
        if session.canGroupSelection() {
            session.groupSelection()
            updateToolbarSelection()
            requestCanvasRedraw()
            return
        }
        updateMenuSelectionStates()
        showMenu(arrangeToolMenuInstance, from: sender)
    }

    @objc private func arrangeToolDropdownPressed(_ sender: NSButton) {
        updateMenuSelectionStates()
        showMenu(arrangeToolMenuInstance, from: sender)
    }

    @objc private func booleanToolPressed(_ sender: NSButton) {
        updateMenuSelectionStates()
        showMenu(booleanToolMenuInstance, from: sender)
    }

    @objc private func booleanToolDropdownPressed(_ sender: NSButton) {
        updateMenuSelectionStates()
        showMenu(booleanToolMenuInstance, from: sender)
    }

    @objc private func frameToolPressed(_ sender: NSButton) {
        switch session.frameToolMode {
        case .artboard:
            session.setTool(.artboard)
        case .section:
            session.setTool(.section)
        case .slice:
            session.setTool(.slice)
        }
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func shapeToolPressed(_ sender: NSButton) {
        session.setTool(session.shapeToolMode.canvasTool)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    private func toolbarImage(systemName: String, pointSize: CGFloat = 14) -> NSImage? {
        let cacheKey = "system:\(systemName):\(pointSize)"
        if let cached = toolbarSymbolImageCache[cacheKey] {
            return cached
        }
        let symbol = NSImage(systemSymbolName: systemName, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: .regular))
        guard let symbol else { return nil }
        let rendered = toolbarCanvasImage(from: symbol, canvasSize: 16)
        toolbarSymbolImageCache[cacheKey] = rendered
        return rendered
    }

    private func frameToolButtonImage() -> NSImage? {
        let selected = session.tool == .artboard || session.tool == .section || session.tool == .slice
        switch session.frameToolMode {
        case .artboard:
            return cachedToolbarImage(named: "frame", canvasSize: selected ? 28 : 26, template: true)
        case .section:
            return cachedToolbarImage(named: "app-window", canvasSize: selected ? 28 : 26, template: true)
        case .slice:
            return cachedToolbarImage(named: "slice", canvasSize: selected ? 28 : 26, template: true)
        }
    }

    private func shapeToolButtonImage() -> NSImage? {
        shapeToolIconImage(for: session.shapeToolMode, canvasSize: 28)
    }

    private func shapeToolIconImage(for mode: CanvasShapeToolMode, canvasSize: CGFloat) -> NSImage? {
        let cacheKey = "\(mode)-\(canvasSize)"
        if let cached = shapeToolIconImageCache[cacheKey] {
            return cached
        }
        let assetName: String
        switch mode {
        case .rectangle: assetName = "square"
        case .line: assetName = "minus"
        case .arrow: assetName = "arrow-up-right"
        case .ellipse: assetName = "circle"
        case .triangle: assetName = "triangle"
        case .polygon: assetName = "hexagon"
        case .star: assetName = "star"
        }
        let rendered = toolbarImage(named: assetName, canvasSize: canvasSize, template: true)
        if let rendered {
            shapeToolIconImageCache[cacheKey] = rendered
        }
        return rendered
    }

    private func regularPolygonPoints(in rect: NSRect, sides: Int) -> [NSPoint] {
        let count = max(sides, 3)
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let rx = rect.width * 0.44
        let ry = rect.height * 0.44
        return (0..<count).map { index in
            let angle = (-Double.pi / 2) + (Double(index) / Double(count)) * Double.pi * 2
            return NSPoint(
                x: center.x + CGFloat(cos(angle)) * rx,
                y: center.y + CGFloat(sin(angle)) * ry
            )
        }
    }

    private func starIconPoints(in rect: NSRect, points: Int, ratio: CGFloat) -> [NSPoint] {
        let pointCount = max(points, 3)
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let outerRx = rect.width * 0.44
        let outerRy = rect.height * 0.44
        let innerRatio = min(max(ratio, 0.05), 0.95)
        let innerRx = outerRx * innerRatio
        let innerRy = outerRy * innerRatio
        return (0..<(pointCount * 2)).map { index in
            let angle = (-Double.pi / 2) + (Double(index) / Double(pointCount * 2)) * Double.pi * 2
            let useOuter = index.isMultiple(of: 2)
            let rx = useOuter ? outerRx : innerRx
            let ry = useOuter ? outerRy : innerRy
            return NSPoint(
                x: center.x + CGFloat(cos(angle)) * rx,
                y: center.y + CGFloat(sin(angle)) * ry
            )
        }
    }

    private func toolbarDropdownImage(systemName: String) -> NSImage? {
        let canvasSize: CGFloat = 12
        let image = NSImage(size: NSSize(width: canvasSize, height: canvasSize))
        image.lockFocus()

        let path = NSBezierPath()
        path.lineWidth = 1.4
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: NSPoint(x: 3.0, y: 7.0))
        path.line(to: NSPoint(x: 6.0, y: 4.0))
        path.line(to: NSPoint(x: 9.0, y: 7.0))
        NSColor(calibratedWhite: 0.18, alpha: 1).setStroke()
        path.stroke()

        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    private func moveToolButtonImage() -> NSImage? {
        let selected = session.tool == .select
        switch session.moveToolMode {
        case .move:
            return cachedToolbarImage(named: "mouse-pointer-2", canvasSize: selected ? 28 : 26, template: true)
        case .hand:
            return cachedToolbarImage(named: "hand", canvasSize: selected ? 28 : 26, template: true)
        case .scale:
            return cachedToolbarImage(named: "maximize-2", canvasSize: selected ? 28 : 26, template: true)
        }
    }

    private func penToolButtonImage() -> NSImage? {
        let selected = session.tool == .pen || session.tool == .pencil
        if session.tool == .pencil {
            return cachedToolbarImage(named: "pencil", canvasSize: selected ? 28 : 26, template: true)
        }
        return cachedToolbarImage(named: "pen-tool", canvasSize: selected ? 28 : 26, template: true)
    }

    private func vectorEditToolButtonImage() -> NSImage? {
        cachedToolbarImage(named: "vector-square", canvasSize: session.isVectorEditingActive() ? 28 : 26, template: true)
    }

    private func booleanToolButtonImage() -> NSImage? {
        cachedToolbarImage(named: "squares-add", canvasSize: 28, template: true)
    }

    private func arrangeToolButtonImage() -> NSImage? {
        let symbol = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 22, weight: .regular))
        guard let symbol else { return nil }
        return toolbarCanvasImage(from: symbol, canvasSize: 28)
    }

    private func booleanOperationIcon(_ operation: SketchBooleanOperation) -> NSImage? {
        let assetName: String
        switch operation {
        case .add:
            assetName = "squares-add"
        case .union:
            assetName = "squares-unite"
        case .subtract:
            assetName = "squares-subtract"
        case .intersect:
            assetName = "squares-intersect"
        case .exclude:
            assetName = "squares-exclude"
        }
        return toolbarImage(named: assetName, canvasSize: 16, template: true)
    }

    private func toolbarImage(named name: String, canvasSize: CGFloat = 16, template: Bool = true) -> NSImage? {
        cachedToolbarImage(named: name, canvasSize: canvasSize, template: template)
    }

    private func cachedToolbarImage(named name: String, canvasSize: CGFloat = 16, template: Bool = true) -> NSImage? {
        let cacheKey = "asset:\(name):\(canvasSize):\(template)"
        if let cached = toolbarImageCache[cacheKey] {
            return cached
        }
        // The Figma-style SVG set is the canonical toolbar icon source. Keep
        // PNG lookup as a compatibility fallback for legacy custom assets.
        let url = Bundle.module.url(forResource: name, withExtension: "svg")
            ?? Bundle.module.url(forResource: name, withExtension: "png")
        guard let url,
              let image = NSImage(contentsOf: url) else {
            return nil
        }
        image.isTemplate = template
        let rendered = toolbarCanvasImage(from: image, canvasSize: canvasSize)
        toolbarImageCache[cacheKey] = rendered
        return rendered
    }

    private func toolbarImage(monogram: String, color: NSColor) -> NSImage? {
        let canvasSize: CGFloat = 16
        let image = NSImage(size: NSSize(width: canvasSize, height: canvasSize))
        image.lockFocus()
        let rect = NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
        monogram.draw(in: rect, withAttributes: attributes)
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    private func toolbarCanvasImage(from image: NSImage, canvasSize: CGFloat, fillRatio: CGFloat = 0.9) -> NSImage {
        let canvas = NSImage(size: NSSize(width: canvasSize, height: canvasSize))
        canvas.lockFocus()
        NSColor.clear.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize)).fill()

        // SVGs already carry the complete 24×24 viewBox. Do not trim their
        // rasterized alpha bounds: the old RGBA-byte cropper can misread an
        // NSImage representation created from SVG and cut off edge strokes.
        let sourceImage = image
        let sourceSize = sourceImage.size
        let targetSize = canvasSize * fillRatio
        let scale = min(targetSize / max(sourceSize.width, 1), targetSize / max(sourceSize.height, 1))
        let fittedSize = NSSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
        let origin = NSPoint(
            x: (canvasSize - fittedSize.width) / 2,
            y: (canvasSize - fittedSize.height) / 2
        )
        sourceImage.draw(
            in: NSRect(origin: origin, size: fittedSize),
            from: .zero,
            operation: .sourceOver,
            fraction: 1
        )
        canvas.unlockFocus()
        canvas.isTemplate = sourceImage.isTemplate
        return canvas
    }

    private func trimmedToolbarImage(from image: NSImage) -> NSImage? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        guard let data = cgImage.dataProvider?.data as Data? else { return nil }
        let bytesPerPixel = 4
        let bytesPerRow = cgImage.bytesPerRow
        let alphaIndex = 3
        let buffer = data

        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1

        for y in 0..<height {
            for x in 0..<width {
                let byteIndex = y * bytesPerRow + x * bytesPerPixel + alphaIndex
                guard byteIndex < buffer.count else { continue }
                if buffer[buffer.startIndex.advanced(by: byteIndex)] > 0 {
                    minX = min(minX, x)
                    minY = min(minY, y)
                    maxX = max(maxX, x)
                    maxY = max(maxY, y)
                }
            }
        }

        guard maxX >= minX, maxY >= minY else { return nil }

        let cropRect = CGRect(
            x: minX,
            y: minY,
            width: maxX - minX + 1,
            height: maxY - minY + 1
        )
        guard let cropped = cgImage.cropping(to: cropRect) else { return nil }
        let trimmed = NSImage(cgImage: cropped, size: NSSize(width: cropRect.width, height: cropRect.height))
        trimmed.isTemplate = image.isTemplate
        return trimmed
    }

    private func prepareToolbarLayoutLayers(
        toolbarRow: NSStackView,
        toolbarGroup: NSStackView,
        selectToolGroup: NSStackView,
        frameToolGroup: NSStackView,
        shapeToolGroup: NSStackView
    ) {
        [toolbarRow, toolbarGroup, selectToolGroup, frameToolGroup, shapeToolGroup].forEach { view in
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.clear.cgColor
            view.layer?.borderWidth = 0
            view.layer?.borderColor = NSColor.clear.cgColor
            view.layer?.shadowOpacity = 0
            view.layer?.cornerRadius = 0
        }
    }

    private func showMenu(_ menu: NSMenu, from button: NSButton) {
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    private func configureSelectMenu() {
        _ = selectToolMenuInstance
    }

    private func configureFrameMenu() {
        _ = frameToolMenuInstance
    }

    private func configureShapeMenu() {
        _ = shapeToolMenuInstance
    }

    private func configurePenMenu() {
        _ = penToolMenuInstance
    }

    private func configureBooleanMenu() {
        _ = booleanToolMenuInstance
    }

    private func configureArrangeMenu() {
        _ = arrangeToolMenuInstance
    }

    private func updateMenuSelectionStates() {
        selectToolMenuInstance.items.forEach { item in
            switch item.action {
            case #selector(moveToolMenuItemSelected(_:)):
                item.state = session.tool == .select && session.moveToolMode == .move ? .on : .off
            case #selector(handToolMenuItemSelected(_:)):
                item.state = session.tool == .select && session.moveToolMode == .hand ? .on : .off
            case #selector(scaleToolMenuItemSelected(_:)):
                item.state = session.tool == .select && session.moveToolMode == .scale ? .on : .off
            default:
                item.state = .off
            }
        }

        frameToolMenuInstance.items.forEach { item in
            let activeFrameMode: CanvasFrameToolMode? = {
                switch session.tool {
                case .artboard:
                    return .artboard
                case .section:
                    return .section
                case .slice:
                    return .slice
                case .select:
                    return session.frameToolMode
                default:
                    return nil
                }
            }()
            switch item.action {
            case #selector(frameToolMenuItemSelected(_:)):
                item.state = activeFrameMode == .artboard ? .on : .off
            case #selector(sectionToolMenuItemSelected(_:)):
                item.state = activeFrameMode == .section ? .on : .off
            case #selector(sliceToolMenuItemSelected(_:)):
                item.state = activeFrameMode == .slice ? .on : .off
            default:
                item.state = .off
            }
        }

        shapeToolMenuInstance.items.forEach { item in
            switch item.action {
            case #selector(rectangleToolMenuItemSelected(_:)):
                item.state = session.shapeToolMode == .rectangle ? .on : .off
            case #selector(lineToolMenuItemSelected(_:)):
                item.state = session.shapeToolMode == .line ? .on : .off
            case #selector(arrowToolMenuItemSelected(_:)):
                item.state = session.shapeToolMode == .arrow ? .on : .off
            case #selector(ellipseToolMenuItemSelected(_:)):
                item.state = session.shapeToolMode == .ellipse ? .on : .off
            case #selector(triangleToolMenuItemSelected(_:)):
                item.state = session.shapeToolMode == .triangle ? .on : .off
            case #selector(polygonToolMenuItemSelected(_:)):
                item.state = session.shapeToolMode == .polygon ? .on : .off
            case #selector(starToolMenuItemSelected(_:)):
                item.state = session.shapeToolMode == .star ? .on : .off
            default:
                item.state = .off
            }
        }

        penToolMenuInstance.items.forEach { item in
            switch item.action {
            case #selector(penToolMenuItemSelected(_:)):
                item.state = session.tool == .pen ? .on : .off
            case #selector(pencilToolMenuItemSelected(_:)):
                item.state = session.tool == .pencil ? .on : .off
            default:
                item.state = .off
            }
        }

        booleanToolMenuInstance.items.forEach { item in
            switch item.action {
            case #selector(booleanAddMenuItemSelected(_:)):
                item.isEnabled = session.canApplyBooleanOperation(.add)
            case #selector(booleanUnionMenuItemSelected(_:)),
                #selector(booleanSubtractMenuItemSelected(_:)),
                #selector(booleanIntersectMenuItemSelected(_:)),
                #selector(booleanExcludeMenuItemSelected(_:)):
                item.isEnabled = session.canApplyBooleanOperation()
            case #selector(flattenMenuItemSelected(_:)):
                item.isEnabled = session.canFlattenSelectionToPaths()
            default:
                break
            }
        }

        arrangeToolMenuInstance.items.forEach { item in
            switch item.action {
            case #selector(groupMenuItemSelected(_:)):
                item.isEnabled = session.canGroupSelection()
            case #selector(ungroupMenuItemSelected(_:)):
                item.isEnabled = session.canUngroupSelection()
            case #selector(bringToFrontMenuItemSelected(_:)),
                #selector(bringForwardMenuItemSelected(_:)),
                #selector(sendBackwardMenuItemSelected(_:)),
                #selector(sendToBackMenuItemSelected(_:)):
                item.isEnabled = session.canReorderSelection()
            default:
                break
            }
        }
    }

    private func makeSelectToolMenu() -> NSMenu {
        let menu = NSMenu(title: "Move tools")
        menu.autoenablesItems = false
        menu.addItem(makeMenuItem("Move", image: toolbarImage(named: "mouse-pointer-2", canvasSize: 16, template: true), action: #selector(moveToolMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Hand tool", image: toolbarImage(named: "hand", canvasSize: 16, template: true), action: #selector(handToolMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Scale", image: toolbarImage(named: "maximize-2", canvasSize: 16, template: true), action: #selector(scaleToolMenuItemSelected(_:)), keyEquivalent: ""))
        return menu
    }

    private func makeFrameToolMenu() -> NSMenu {
        let menu = NSMenu(title: "Artboard")
        menu.autoenablesItems = false
        menu.addItem(makeMenuItem("Artboard", image: toolbarImage(named: "frame", canvasSize: 16, template: true), action: #selector(frameToolMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Section", image: toolbarImage(named: "app-window", canvasSize: 16, template: true), action: #selector(sectionToolMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Slice", image: toolbarImage(named: "slice", canvasSize: 16, template: true), action: #selector(sliceToolMenuItemSelected(_:)), keyEquivalent: ""))
        return menu
    }

    private func makeShapeToolMenu() -> NSMenu {
        let menu = NSMenu(title: "Shape")
        menu.autoenablesItems = false
        menu.addItem(makeMenuItem("Rectangle", image: shapeToolIconImage(for: .rectangle, canvasSize: 16), action: #selector(rectangleToolMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Line", image: shapeToolIconImage(for: .line, canvasSize: 16), action: #selector(lineToolMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Arrow", image: shapeToolIconImage(for: .arrow, canvasSize: 16), action: #selector(arrowToolMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Ellipse", image: shapeToolIconImage(for: .ellipse, canvasSize: 16), action: #selector(ellipseToolMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Triangle", image: shapeToolIconImage(for: .triangle, canvasSize: 16), action: #selector(triangleToolMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Polygon", image: shapeToolIconImage(for: .polygon, canvasSize: 16), action: #selector(polygonToolMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Star", image: shapeToolIconImage(for: .star, canvasSize: 16), action: #selector(starToolMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("Image…", image: toolbarImage(named: "image", canvasSize: 16, template: true), action: #selector(imageToolMenuItemSelected(_:)), keyEquivalent: ""))
        return menu
    }

    private func makePenToolMenu() -> NSMenu {
        let menu = NSMenu(title: "Vector tools")
        menu.autoenablesItems = false
        menu.addItem(makeMenuItem("Pen", image: toolbarImage(named: "pen-tool", canvasSize: 16, template: true), action: #selector(penToolMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Pencil", image: toolbarImage(named: "pencil", canvasSize: 16, template: true), action: #selector(pencilToolMenuItemSelected(_:)), keyEquivalent: ""))
        return menu
    }

    private func makeBooleanToolMenu() -> NSMenu {
        let menu = NSMenu(title: "Combine Shapes")
        menu.autoenablesItems = false
        menu.addItem(makeMenuItem("Add", image: booleanOperationIcon(.add), action: #selector(booleanAddMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Union", image: booleanOperationIcon(.union), action: #selector(booleanUnionMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Subtract", image: booleanOperationIcon(.subtract), action: #selector(booleanSubtractMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Intersect", image: booleanOperationIcon(.intersect), action: #selector(booleanIntersectMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Difference", image: booleanOperationIcon(.exclude), action: #selector(booleanExcludeMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("Flatten", image: toolbarImage(named: "square-dot", canvasSize: 16, template: true), action: #selector(flattenMenuItemSelected(_:)), keyEquivalent: ""))
        return menu
    }

    private func makeArrangeToolMenu() -> NSMenu {
        let menu = NSMenu(title: "Arrange")
        menu.autoenablesItems = false
        menu.addItem(makeMenuItem("Group", image: toolbarImage(systemName: "square.stack.3d.up", pointSize: 13), action: #selector(groupMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Ungroup", image: toolbarImage(systemName: "square.stack.3d.down.right", pointSize: 13), action: #selector(ungroupMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("Bring to Front", image: toolbarImage(systemName: "square.3.layers.3d.top.filled", pointSize: 13), action: #selector(bringToFrontMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Bring Forward", image: toolbarImage(systemName: "square.2.layers.3d.top.filled", pointSize: 13), action: #selector(bringForwardMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Send Backward", image: toolbarImage(systemName: "square.2.layers.3d.bottom.filled", pointSize: 13), action: #selector(sendBackwardMenuItemSelected(_:)), keyEquivalent: ""))
        menu.addItem(makeMenuItem("Send to Back", image: toolbarImage(systemName: "square.3.layers.3d.bottom.filled", pointSize: 13), action: #selector(sendToBackMenuItemSelected(_:)), keyEquivalent: ""))
        return menu
    }

    private func makeMenuItem(_ title: String, image: NSImage? = nil, action: Selector, keyEquivalent: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        item.image = image
        return item
    }

    @objc private func moveToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setMoveToolMode(.move)
        session.setTool(.select)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func handToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setMoveToolMode(.hand)
        session.setTool(.select)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func scaleToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setMoveToolMode(.scale)
        session.setTool(.select)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func frameToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setFrameToolMode(.artboard)
        session.setTool(.artboard)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func sectionToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setFrameToolMode(.section)
        session.setTool(.section)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func sliceToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setFrameToolMode(.slice)
        session.setTool(.slice)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func rectangleToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setTool(.rectangle)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func lineToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setTool(.line)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func arrowToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setTool(.arrow)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func ellipseToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setTool(.ellipse)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func triangleToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setTool(.triangle)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func polygonToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setTool(.polygon)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func starToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setTool(.star)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func penToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setTool(.pen)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func pencilToolMenuItemSelected(_ sender: NSMenuItem) {
        session.setTool(.pencil)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func groupMenuItemSelected(_ sender: NSMenuItem) {
        session.groupSelection()
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func ungroupMenuItemSelected(_ sender: NSMenuItem) {
        session.ungroupSelection()
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func booleanUnionMenuItemSelected(_ sender: NSMenuItem) {
        applyBooleanOperation(.union)
    }

    @objc private func booleanAddMenuItemSelected(_ sender: NSMenuItem) {
        applyBooleanOperation(.add)
    }

    @objc private func booleanSubtractMenuItemSelected(_ sender: NSMenuItem) {
        applyBooleanOperation(.subtract)
    }

    @objc private func booleanIntersectMenuItemSelected(_ sender: NSMenuItem) {
        applyBooleanOperation(.intersect)
    }

    @objc private func booleanExcludeMenuItemSelected(_ sender: NSMenuItem) {
        applyBooleanOperation(.exclude)
    }

    @objc private func flattenMenuItemSelected(_ sender: NSMenuItem) {
        session.flattenSelectionToPaths()
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    private func applyBooleanOperation(_ operation: SketchBooleanOperation) {
        session.applyBooleanOperation(operation)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func bringToFrontMenuItemSelected(_ sender: NSMenuItem) {
        session.reorderSelection(.bringToFront)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func bringForwardMenuItemSelected(_ sender: NSMenuItem) {
        session.reorderSelection(.bringForward)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func sendBackwardMenuItemSelected(_ sender: NSMenuItem) {
        session.reorderSelection(.sendBackward)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func sendToBackMenuItemSelected(_ sender: NSMenuItem) {
        session.reorderSelection(.sendToBack)
        updateToolbarSelection()
        requestCanvasRedraw()
    }

    @objc private func imageToolMenuItemSelected(_ sender: NSMenuItem) {
        presentImageImporter()
    }

    private func presentImageImporter() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "Insert"
        panel.message = "Select an image to place on the canvas."

        guard panel.runModal() == .OK, let url = panel.url else { return }
        insertImage(from: url)
    }

    private func insertImage(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let fileName = url.deletingPathExtension().lastPathComponent
            let nsImage = NSImage(data: data)
            let naturalSize = nsImage?.size ?? .zero
            let size = Size2D(
                width: Double(max(naturalSize.width, 240)),
                height: Double(max(naturalSize.height, 180))
            )
            let node = DesignNode(
                name: fileName.isEmpty ? "Image" : fileName,
                bounds: Rect2D(origin: .init(x: 120, y: 120), size: size),
                fills: [],
                strokes: [],
                effects: [],
                nodePayload: .image(ImageData(fileName: url.lastPathComponent, data: data, contentMode: .fit))
            )
            try session.dispatcher.execute(
                [CreateNodeCommand(pageID: session.selectedPageID, parentID: session.insertionContainerID(), node: node)],
                transactionName: "Insert Image"
            )
            session.selectNodeInDocument(node.id)
            session.setTool(.select)
            updateToolbarSelection()
            requestCanvasRedraw()
        } catch {
            print("Failed to insert image: \(error)")
        }
    }
}

private final class CanvasRootView: NSView {
    var scrollWheelHandler: ((NSEvent) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func scrollWheel(with event: NSEvent) {
        scrollWheelHandler?(event)
    }
}

@MainActor
private final class ZoomControlView: NSView {
    var onOptionSelected: ((Int) -> Void)?

    private let percentageLabel = NSTextField(labelWithString: "100%")
    private let arrowButton = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        percentageLabel.translatesAutoresizingMaskIntoConstraints = false
        percentageLabel.alignment = .right
        percentageLabel.font = NSFont.systemFont(ofSize: 13)
        percentageLabel.textColor = .labelColor
        percentageLabel.isSelectable = false
        percentageLabel.target = self
        percentageLabel.action = #selector(openMenu(_:))

        arrowButton.translatesAutoresizingMaskIntoConstraints = false
        arrowButton.image = Self.lucideImage(named: "chevron-down", size: 14)
        arrowButton.imageScaling = .scaleProportionallyDown
        arrowButton.isBordered = false
        arrowButton.focusRingType = .none
        arrowButton.target = self
        arrowButton.action = #selector(openMenu(_:))

        addSubview(percentageLabel)
        addSubview(arrowButton)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 72),
            heightAnchor.constraint(equalToConstant: 24),
            percentageLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            percentageLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            percentageLabel.trailingAnchor.constraint(equalTo: arrowButton.leadingAnchor, constant: -5),
            arrowButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            arrowButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            arrowButton.widthAnchor.constraint(equalToConstant: 16),
            arrowButton.heightAnchor.constraint(equalToConstant: 20)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setPercentage(_ percentage: Double) {
        percentageLabel.stringValue = "\(Int(percentage.rounded()))%"
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // NSTextField otherwise becomes the hit-test target and consumes the
        // click. Return the control itself for the number area so a single
        // click opens the same menu as the chevron and never reaches canvas.
        if percentageLabel.frame.contains(point) {
            return self
        }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        openMenu(self)
    }

    @objc private func openMenu(_ sender: Any) {
        let menu = NSMenu()
        [
            ("放大", "zoom-in"),
            ("缩小", "zoom-out"),
            ("适应画布", "scan")
        ].enumerated().forEach { index, entry in
            menu.addItem(makeMenuItem(title: entry.0, iconName: entry.1, tag: index))
        }
        menu.addItem(.separator())
        [
            ("缩放至 50%", "percent"),
            ("缩放至 100%", "percent"),
            ("缩放至 200%", "percent"),
            ("自定义缩放…", "sliders-horizontal")
        ].enumerated().forEach { index, entry in
            menu.addItem(makeMenuItem(title: entry.0, iconName: entry.1, tag: index + 3))
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height), in: self)
    }

    private func makeMenuItem(title: String, iconName: String, tag: Int) -> NSMenuItem {
        let localizedTitle = NSLocalizedString(title, bundle: .module, comment: "Zoom menu item")
        let item = NSMenuItem(title: localizedTitle, action: #selector(selectOption(_:)), keyEquivalent: "")
        item.target = self
        item.tag = tag
        item.image = Self.lucideImage(named: iconName, size: 16)
        return item
    }

    private static func lucideImage(named name: String, size: CGFloat) -> NSImage? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "svg"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = true
        image.size = NSSize(width: size, height: size)
        return image
    }

    @objc private func selectOption(_ sender: NSMenuItem) {
        onOptionSelected?(sender.tag)
    }
}

private struct ToolbarSelectionState: Equatable {
    var tool: CanvasTool
    var moveToolMode: CanvasMoveToolMode
    var frameToolMode: CanvasFrameToolMode
    var shapeToolMode: CanvasShapeToolMode
    var isVectorEditing: Bool
    var canEditVector: Bool
    var canUseBoolean: Bool
    var canArrange: Bool
}
