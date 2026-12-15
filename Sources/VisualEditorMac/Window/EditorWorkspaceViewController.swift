import AppKit
import EditorUI
import EditorInteraction
import MetalCanvas
import SwiftUI

@MainActor
final class EditorWorkspaceViewController: NSViewController {
    private let canvasController: CanvasMetalViewController
    private let workspaceState: DocumentWorkspaceState
    private let sidebarController: NSHostingController<LayerPanelView>
    private let inspectorController: NSHostingController<InspectorPanelView>
    private let splitViewController = NSSplitViewController()
    private let missingFontNames: [String]
    var onMissingFontsReplacement: ((String?) -> Void)?

    private let sidebarInitialWidth: CGFloat = 300
    private let inspectorInitialWidth: CGFloat = 360
    private let sidebarMinimumWidth: CGFloat = 300
    private let canvasMinimumWidth: CGFloat = 320

    init(canvasController: CanvasMetalViewController, workspaceState: DocumentWorkspaceState, missingFontNames: [String] = []) {
        self.canvasController = canvasController
        self.workspaceState = workspaceState
        self.missingFontNames = missingFontNames
        self.sidebarController = NSHostingController(
            rootView: LayerPanelView(session: canvasController.session)
        )
        self.inspectorController = NSHostingController(
            rootView: InspectorPanelView(
                session: canvasController.session,
                layoutMetrics: canvasController.layoutMetrics
            )
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        addChild(splitViewController)
        configureLayout()
        canvasController.onMessageCenterRequested = { [weak self] in
            self?.showMessageCenter()
        }
        canvasController.setMessageBadge(count: missingFontNames.count)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        layoutWorkspaceSubviews()
    }

    var session: CanvasEditorSession {
        canvasController.session
    }

    private func configureLayout() {
        splitViewController.view.translatesAutoresizingMaskIntoConstraints = true
        splitViewController.view.autoresizingMask = [.width, .height]

        let sidebarItem = NSSplitViewItem(viewController: sidebarController)
        sidebarItem.minimumThickness = sidebarMinimumWidth
        sidebarItem.maximumThickness = sidebarInitialWidth
        sidebarItem.canCollapse = false

        let canvasItem = NSSplitViewItem(viewController: canvasController)
        canvasItem.minimumThickness = canvasMinimumWidth
        canvasItem.canCollapse = false
        canvasItem.holdingPriority = .defaultLow

        let inspectorItem = NSSplitViewItem(viewController: inspectorController)
        inspectorItem.minimumThickness = inspectorInitialWidth
        inspectorItem.maximumThickness = inspectorInitialWidth
        inspectorItem.holdingPriority = .required
        inspectorItem.canCollapse = false
        inspectorController.view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        inspectorController.view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        splitViewController.addSplitViewItem(sidebarItem)
        splitViewController.addSplitViewItem(canvasItem)
        splitViewController.addSplitViewItem(inspectorItem)

        splitViewController.splitView.isVertical = true
        splitViewController.splitView.dividerStyle = .thin
        splitViewController.splitView.autoresizesSubviews = false

        view.addSubview(splitViewController.view)
        layoutWorkspaceSubviews()
    }

    private func layoutWorkspaceSubviews() {
        let bounds = view.bounds.integral
        splitViewController.view.frame = CGRect(
            x: 0,
            y: 0,
            width: bounds.width,
            height: bounds.height
        ).integral
    }

    @objc private func showMessageCenter() {
        guard !missingFontNames.isEmpty else {
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("消息中心", comment: "Message center title")
            alert.informativeText = NSLocalizedString("当前没有新消息。", comment: "Empty message center")
            alert.addButton(withTitle: NSLocalizedString("好", comment: "OK button"))
            alert.runModal()
            return
        }
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("导入时缺少字体", comment: "Missing fonts during import")
        let missingFontMessage = NSLocalizedString(
            "已使用占位字体显示。你可以稍后安装原字体，或为这些字体指定替代字体：\n\n%@",
            comment: "Missing fonts explanation"
        )
        alert.informativeText = String(format: missingFontMessage, missingFontNames.joined(separator: "\n"))
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 26), pullsDown: false)
        popup.addItems(withTitles: NSFontManager.shared.availableFontFamilies.sorted())
        alert.accessoryView = popup
        alert.addButton(withTitle: NSLocalizedString("继续使用占位字体", comment: "Continue with placeholder fonts"))
        alert.addButton(withTitle: NSLocalizedString("替换字体", comment: "Replace missing fonts"))
        if alert.runModal() == .alertSecondButtonReturn {
            onMissingFontsReplacement?(popup.titleOfSelectedItem)
        }
    }
}
