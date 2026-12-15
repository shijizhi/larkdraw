import AppKit
import EditorCore
import EditorInteraction

@MainActor
public final class CanvasMetalViewController: NSViewController {
    private let canvasViewController: CanvasViewController

    public init(document: DesignDocument? = nil, selectedPageID: NodeID? = nil) {
        self.canvasViewController = CanvasViewController(document: document, selectedPageID: selectedPageID)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func loadView() {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        view = container

        addChild(canvasViewController)
        let canvasView = canvasViewController.view
        canvasView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(canvasView)
        NSLayoutConstraint.activate([
            canvasView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            canvasView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            canvasView.topAnchor.constraint(equalTo: container.topAnchor),
            canvasView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }

    public func resetViewport() {
        canvasViewController.resetViewport()
    }

    public var session: CanvasEditorSession {
        canvasViewController.session
    }

    public var layoutMetrics: CanvasLayoutMetrics {
        canvasViewController.layoutMetrics
    }

    public var viewport: CanvasViewport {
        canvasViewController.viewport
    }

    public var onMessageCenterRequested: (() -> Void)? {
        get { canvasViewController.onMessageCenterRequested }
        set { canvasViewController.onMessageCenterRequested = newValue }
    }

    public func setMessageBadge(count: Int) {
        canvasViewController.setMessageBadge(count: count)
    }

    public func documentPoint(from viewPoint: Point2D) -> Point2D {
        canvasViewController.documentPoint(from: viewPoint)
    }

    public func exportNodeImage(for nodeID: NodeID, format: ExportFormat, scale: Double) -> CGImage? {
        canvasViewController.exportNodeImage(for: nodeID, format: format, scale: scale)
    }

    public func exportNodeSVG(for nodeID: NodeID) throws -> Data {
        try canvasViewController.exportNodeSVG(for: nodeID)
    }
}
