import AppKit

@MainActor
final class PrivacyPolicyWindowController: NSWindowController {
    init(policy: String) {
        let textView = NSTextView(frame: .zero)
        textView.string = policy
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.font = .systemFont(ofSize: 13)
        textView.textContainerInset = NSSize(width: 24, height: 22)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView

        scrollView.frame = NSRect(x: 0, y: 0, width: 640, height: 680)
        scrollView.autoresizingMask = [.width, .height]
        let window = NSWindow(
            contentRect: scrollView.frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = scrollView
        window.title = NSLocalizedString("Privacy Policy", comment: "Privacy policy window title")
        window.setContentSize(NSSize(width: 640, height: 680))
        window.minSize = NSSize(width: 520, height: 440)
        window.center()
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
