import Combine
import Foundation

@MainActor
public final class CanvasLayoutMetrics: ObservableObject {
    @Published public private(set) var toolbarBottomY: CGFloat = 0

    public init() {}

    public func updateToolbarBottomY(_ value: CGFloat) {
        guard toolbarBottomY != value else { return }
        toolbarBottomY = value
    }
}
