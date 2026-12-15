import AppKit

public final class PlaceholderCanvasView: NSView {
    private let titleLabel: NSTextField = {
        let label = NSTextField(labelWithString: "Canvas Placeholder")
        label.font = .systemFont(ofSize: 18, weight: .semibold)
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        return label
    }()

    private let subtitleLabel: NSTextField = {
        let label = NSTextField(labelWithString: "Stage 1: App shell and window system")
        label.font = .systemFont(ofSize: 12, weight: .regular)
        label.alignment = .center
        label.textColor = .tertiaryLabelColor
        return label
    }()

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
        configureContent()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureContent() {
        let stack = NSStackView(views: [titleLabel, subtitleLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
}
