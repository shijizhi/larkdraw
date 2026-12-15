import AppKit
import ComponentLibrary
import EditorCore
import EditorInteraction
import MetalKit

@MainActor
public final class CanvasMetalView: NSView, @preconcurrency CALayerDelegate {
    private let device: MTLDevice
    private let renderer: CanvasMetalRenderer
    private var metalLayer: CAMetalLayer?
    private var completeRenderRequested = false
    private var drawablePerfSampleNumber = 0
    private var renderRequestScheduled = false
    private var renderPendingWhileInFlight = false
    public var mouseDownHandler: ((NSEvent) -> Void)?
    public var mouseDraggedHandler: ((NSEvent) -> Void)?
    public var mouseUpHandler: ((NSEvent) -> Void)?
    public var mouseMovedHandler: ((NSEvent) -> Void)?
    public var keyDownHandler: ((NSEvent) -> Bool)?
    public var componentDropHandler: ((ComponentDragPayload, Point2D) -> Bool)?
    private var trackingArea: NSTrackingArea?
    public var renderScene: RenderScene? {
        didSet {
            // The controller submits after synchronizing the scene. Assigning
            // state here must not become a second render driver.
        }
    }
    public var embeddedFonts: [EmbeddedFontResource] = [] {
        didSet {
            renderer.setEmbeddedFonts(embeddedFonts)
        }
    }
    public var interactionOverlay = CanvasMetalInteractionOverlay.empty
    public var viewport = EditorCore.CanvasViewport() {
        didSet {
            // Viewport changes are submitted explicitly by the controller.
        }
    }

    public func exportNodeImage(for nodeID: NodeID, scale: Double) -> CGImage? {
        guard let renderScene else { return nil }
        return renderer.exportNodeImage(for: nodeID, in: renderScene, scale: scale)
    }

    public init(frame frameRect: NSRect, device: MTLDevice?, embeddedFonts: [EmbeddedFontResource] = []) {
        guard let metalDevice = device ?? MTLCreateSystemDefaultDevice() else {
            fatalError("Metal is not supported on this device")
        }
        guard let renderer = CanvasMetalRenderer(device: metalDevice, embeddedFonts: embeddedFonts) else {
            fatalError("Unable to create Metal canvas renderer")
        }
        self.device = metalDevice
        self.renderer = renderer
        self.embeddedFonts = embeddedFonts
        super.init(frame: frameRect)
        renderer.frameCompletionHandler = { @Sendable [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.renderPendingWhileInFlight else { return }
                self.requestRender()
            }
        }
        commonInit()
    }

    public convenience init() {
        self.init(frame: .zero, device: nil, embeddedFonts: [])
    }

    public convenience init(embeddedFonts: [EmbeddedFontResource]) {
        self.init(frame: .zero, device: nil, embeddedFonts: embeddedFonts)
    }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public override func keyDown(with event: NSEvent) {
        if keyDownHandler?(event) == true { return }
        super.keyDown(with: event)
    }

    private func configureMetalLayer(_ metalLayer: CAMetalLayer) {
        metalLayer.device = device
        metalLayer.pixelFormat = .bgra8Unorm_srgb
        // Glass uses private render targets; the presented drawable is never
        // sampled. Keep the layer framebuffer-only so Core Animation can use
        // its fast presentation path.
        metalLayer.framebufferOnly = true
        // Presentation is scheduled directly on the Metal command buffer.
        // Do not ask Core Animation to wrap it in an implicit transaction.
        metalLayer.presentsWithTransaction = false
        metalLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        metalLayer.needsDisplayOnBoundsChange = true
        metalLayer.masksToBounds = true
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateMetalLayerGeometry()
        requestRender()
    }

    public override func layout() {
        super.layout()
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateMetalLayerGeometry()
        viewDidChangeBackingProperties()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard let metalLayer else { return }
        metalLayer.contentsScale = window?.backingScaleFactor ?? window?.screen?.backingScaleFactor ?? 1
    }

    @available(*, unavailable)
    public required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func commonInit() {
        wantsLayer = true
        registerForDraggedTypes([.string])
        // During live resize AppKit must ask the Metal layer for a drawable
        // at the new geometry instead of scaling the previous layer contents.
        layerContentsRedrawPolicy = .duringViewResize
        layerContentsPlacement = .scaleAxesIndependently
        updateTrackingArea()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        updateTrackingArea()
    }

    private func updateTrackingArea() {
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let nextTrackingArea = NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(nextTrackingArea)
        trackingArea = nextTrackingArea
    }

    public override func makeBackingLayer() -> CALayer {
        let metalLayer = CAMetalLayer()
        configureMetalLayer(metalLayer)
        metalLayer.delegate = self
        self.metalLayer = metalLayer
        return metalLayer
    }

    private func updateMetalLayerGeometry() {
        guard let metalLayer, bounds.width > 0, bounds.height > 0 else { return }
        let backingScale = window?.backingScaleFactor ?? window?.screen?.backingScaleFactor ?? 1
        metalLayer.contentsScale = backingScale

        // CAMetalLayer creates the drawable before the renderer gets a chance
        // to apply its own render-target limits. A document-sized view can be
        // several thousand points wide, so on a 2x display that drawable can
        // exceed Metal's guaranteed 2D texture dimension even though the
        // visible editor viewport is ordinary-sized. Keep the presentation
        // drawable within the device limit; the layer still presents into the
        // full view bounds and the renderer uses this actual drawable size for
        // its camera uniforms.
        let backingSize = convertToBacking(bounds.size)
        let maxTextureDimension: CGFloat = 16_384
        let drawableSize = CGSize(
            width: min(backingSize.width, maxTextureDimension),
            height: min(backingSize.height, maxTextureDimension)
        )
#if DEBUG
        if drawableSize != backingSize {
            print("[MetalTexture] clamped CAMetalLayer drawable bounds=\(bounds.size) backing=\(backingSize) drawable=\(drawableSize) maximum=16384")
        }
#endif
        metalLayer.drawableSize = drawableSize
    }

    public func renderNowIfPossible() {
        guard window != nil else {
            return
        }
        guard bounds.width > 0, bounds.height > 0 else {
            return
        }
        renderMetalDrawable()
    }

    public func requestRender() {
        renderPendingWhileInFlight = true
        guard !renderRequestScheduled else { return }
        renderRequestScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderRequestScheduled = false
            self.renderNowIfPossible()
        }
    }

    /// Requests one unculled Metal frame after an interaction settles.
    /// The camera and scene coordinates remain unchanged; this only prevents
    /// the transient interaction culling policy from becoming the final image.
    public func requestCompleteRender() {
        completeRenderRequested = true
    }

    public override func mouseDown(with event: NSEvent) {
        mouseDownHandler?(event)
    }

    public override func mouseDragged(with event: NSEvent) {
        mouseDraggedHandler?(event)
    }

    public override func mouseUp(with event: NSEvent) {
        mouseUpHandler?(event)
    }

    public override func mouseMoved(with event: NSEvent) {
        mouseMovedHandler?(event)
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let payload = componentPayload(from: sender.draggingPasteboard), payload.component.root.bounds.size.width > 0 else {
            return []
        }
        return .copy
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let payload = componentPayload(from: sender.draggingPasteboard) else { return false }
        let local = convert(sender.draggingLocation, from: nil)
        let documentPoint = viewport.documentPoint(from: Point2D(x: Double(local.x), y: Double(local.y)))
        return componentDropHandler?(payload, documentPoint) ?? false
    }

    private func componentPayload(from pasteboard: NSPasteboard) -> ComponentDragPayload? {
        guard let string = pasteboard.string(forType: .string) else { return nil }
        return try? ComponentDragPayload.decode(string)
    }

    public override func mouseExited(with event: NSEvent) {
        mouseMovedHandler?(event)
    }

    public func display(_ layer: CALayer) {
        guard let metalLayer, layer === metalLayer else { return }
        // The layer callback is the resize presentation driver. The callback
        // itself still submits only Metal work; AppKit does not draw canvas
        // contents here.
        renderMetalDrawable()
    }

    public func draw() {
        // AppKit draw is not part of the Metal render path.
    }

    private func renderMetalDrawable() {
        let renderStart = DispatchTime.now().uptimeNanoseconds
        guard let metalLayer else {
            return
        }
        // Do not acquire a drawable when the cached GPU scene is still in
        // flight. nextDrawable() may block, while this path can simply let
        // the next real viewport or interaction update request a new frame.
        guard renderer.canSubmitFrame else {
            renderPendingWhileInFlight = true
            return
        }
        renderPendingWhileInFlight = false
        let completeRender = completeRenderRequested
        completeRenderRequested = false
        drawablePerfSampleNumber += 1
        let drawableStart = DispatchTime.now().uptimeNanoseconds
        guard let drawable = metalLayer.nextDrawable() else {
            return
        }
        let drawableWaitMs = Double(DispatchTime.now().uptimeNanoseconds - drawableStart) / 1_000_000
        if drawableWaitMs > 100 {
            print("[PagePerf] main nextDrawable waitMs=\(String(format: "%.2f", drawableWaitMs))")
        }
        guard let commandBuffer = renderer.draw(
                targetTexture: drawable.texture,
                drawableSize: metalLayer.drawableSize,
                backingScale: metalLayer.contentsScale,
                viewport: viewport,
                renderScene: renderScene,
                interactionOverlay: interactionOverlay,
                completeRender: completeRender
              ) else {
            renderPendingWhileInFlight = true
            if completeRender {
                completeRenderRequested = true
            }
            return
        }
        let encodeMs = Double(DispatchTime.now().uptimeNanoseconds - drawableStart) / 1_000_000
        if encodeMs > 100 {
            print("[PagePerf] main renderer.drawMs=\(String(format: "%.2f", encodeMs - drawableWaitMs)) totalRenderCallMs=\(String(format: "%.2f", Double(DispatchTime.now().uptimeNanoseconds - renderStart) / 1_000_000)) scene=\(renderScene?.pageName ?? "nil")")
        }
        if drawableWaitMs > 1, drawablePerfSampleNumber.isMultiple(of: 30) {
            print("[CanvasPerf] drawableWaitMs=\(String(format: "%.2f", drawableWaitMs))")
        }
        // Present as part of the command buffer and return immediately. The
        // main thread must never wait for GPU scheduling during a pan.
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

@MainActor
final class CanvasMinimapView: NSView {
    private let metalView = CanvasMetalView()
    private let viewportOverlay = CanvasMinimapViewportOverlay()
    private var minimapViewport = CanvasViewport()
    private var contentBounds = Rect2D()
    private var lastSceneRevision: Int?
    private var lastMinimapSize = CGSize.zero
    private var isDragging = false
    var onNavigate: ((Point2D) -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
        metalView.translatesAutoresizingMaskIntoConstraints = false
        viewportOverlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(metalView)
        addSubview(viewportOverlay)
        NSLayoutConstraint.activate([
            metalView.leadingAnchor.constraint(equalTo: leadingAnchor),
            metalView.trailingAnchor.constraint(equalTo: trailingAnchor),
            metalView.topAnchor.constraint(equalTo: topAnchor),
            metalView.bottomAnchor.constraint(equalTo: bottomAnchor),
            viewportOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            viewportOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            viewportOverlay.topAnchor.constraint(equalTo: topAnchor),
            viewportOverlay.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(scene: RenderScene?, viewport: CanvasViewport, embeddedFonts: [EmbeddedFontResource]) {
        guard let scene else {
            isHidden = true
            return
        }
        let visible = viewport.visibleDocumentRect
        let sceneBounds = scene.rootNodes.reduce(scene.pageBounds.normalized) { result, node in
            result.union(CanvasMinimapView.bounds(of: node))
        }.normalized
        // Keep the overview coordinate system stable while the user pans or
        // zooms. Only the white camera rectangle changes; otherwise the
        // scene itself appears to move or resize inside the minimap.
        if lastSceneRevision != scene.revision || lastMinimapSize != bounds.size {
            let overviewBounds = sceneBounds
            contentBounds = overviewBounds
            let width = max(overviewBounds.size.width, 1)
            let height = max(overviewBounds.size.height, 1)
            let scale = min(
                Double(max(bounds.width - 10, 1)) / width,
                Double(max(bounds.height - 10, 1)) / height
            )
            guard scale > 0 else { return }
            let miniWidth = Double(bounds.width) / scale
            let miniHeight = Double(bounds.height) / scale
            minimapViewport = CanvasViewport(
                origin: Point2D(
                    x: overviewBounds.minX - (miniWidth - width) * 0.5,
                    y: overviewBounds.minY - (miniHeight - height) * 0.5
                ),
                zoomScale: scale,
                viewportSize: Size2D(width: miniWidth, height: miniHeight)
            )
            lastSceneRevision = scene.revision
            lastMinimapSize = bounds.size
        }
        metalView.embeddedFonts = embeddedFonts
        metalView.renderScene = scene
        metalView.viewport = minimapViewport
        let viewportRect = minimapViewport.viewRect(from: visible)
        viewportOverlay.viewportRect = viewportRect
        viewportOverlay.needsDisplay = true
        // The navigator is a persistent floating control. It must remain
        // available even when the camera is over an empty canvas area.
        isHidden = false
        metalView.requestRender()
    }

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        navigate(to: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        navigate(to: event)
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
    }

    private func navigate(to event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let documentPoint = minimapViewport.documentPoint(
            from: Point2D(x: Double(point.x), y: Double(point.y))
        )
        onNavigate?(documentPoint)
    }

    private static func bounds(of node: RenderNode) -> Rect2D {
        node.children.reduce(node.bounds.normalized) { result, child in
            result.union(bounds(of: child))
        }
    }
}

private final class CanvasMinimapViewportOverlay: NSView {
    var viewportRect = Rect2D()

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard viewportRect.size.width > 0, viewportRect.size.height > 0 else { return }
        let rect = NSRect(
            x: viewportRect.origin.x,
            y: viewportRect.origin.y,
            width: viewportRect.size.width,
            height: viewportRect.size.height
        ).intersection(bounds)
        guard !rect.isNull, !rect.isEmpty else { return }
        let path = NSBezierPath(rect: rect)
        // Use a contrast under-stroke so the viewport remains visible over
        // both the white canvas background and dark artwork. The geometry is
        // unchanged; only the chrome's contrast is increased.
        NSColor.black.withAlphaComponent(0.6).setStroke()
        path.lineWidth = 4
        path.stroke()
        NSColor.white.withAlphaComponent(0.98).setStroke()
        path.lineWidth = 2
        path.stroke()
    }
}
