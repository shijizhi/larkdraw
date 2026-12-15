import Combine
import EditorCore

public final class CommandDispatcher {
    public private(set) var document: DesignDocument
    public var didExecuteTransaction: ((String) -> Void)?
    public let documentDidChange = PassthroughSubject<Void, Never>()

    private struct HistoryEntry {
        var name: String
        var commands: [any EditorCommand]
    }

    private var undoStack: [HistoryEntry] = []
    private var redoStack: [HistoryEntry] = []

    public init(document: DesignDocument = .init()) {
        self.document = document
        normalizeAndApplyLayout()
    }

    public func replaceDocument(_ document: DesignDocument) {
        self.document = document
        normalizeAndApplyLayout()
        undoStack.removeAll()
        redoStack.removeAll()
    }

    private func normalizeAndApplyLayout() {
        LayoutNormalizationEngine.normalize(document: &document)
        _ = StackLayoutEngine.reflow(document: &document)
        _ = PinningLayoutEngine.reflow(document: &document)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoTitle: String? { undoStack.last?.name }
    public var redoTitle: String? { redoStack.last?.name }

    public func execute(_ command: any EditorCommand) throws {
        try execute([command], transactionName: command.name)
    }

    public func createPage(_ page: DesignPage) throws {
        try execute(CreatePageCommand(page: page))
    }

    public func deletePage(_ pageID: NodeID) throws {
        guard let page = document.page(with: pageID) else {
            throw CommandError.pageNotFound(pageID)
        }
        try execute(DeletePageCommand(page: page))
    }

    public func renamePage(_ pageID: NodeID, to newName: String) throws {
        try execute(RenamePageCommand(pageID: pageID, newName: newName))
    }

    public func deleteColorVariable(id: ColorVariableID) throws {
        try execute(DeleteColorVariableCommand(id: id))
    }

    public func setArtboard(_ artboard: ArtboardData, for nodeID: NodeID) throws {
        try execute(SetArtboardCommand(nodeID: nodeID, artboard: artboard))
    }

    public func setRectangle(_ rectangle: RectangleData, for nodeID: NodeID) throws {
        try execute(SetRectangleCommand(nodeID: nodeID, rectangle: rectangle))
    }

    public func setImage(_ image: ImageData, for nodeID: NodeID) throws {
        try execute(SetImageCommand(nodeID: nodeID, image: image))
    }

    public func setNodeMask(_ isMask: Bool, for nodeID: NodeID) throws {
        try execute(SetNodeMaskCommand(nodeID: nodeID, isMask: isMask))
    }

    public func setPath(_ path: PathData, for nodeID: NodeID) throws {
        try execute(SetPathCommand(nodeID: nodeID, path: path))
    }

    public func setPathBooleanOperation(_ operation: SketchBooleanOperation, for nodeID: NodeID) throws {
        try execute(SetPathBooleanOperationCommand(nodeID: nodeID, operation: operation))
    }

    public func setLayoutPreferences(
        lockedProportions: Bool? = nil,
        widthSizing: StackSizing? = nil,
        heightSizing: StackSizing? = nil,
        minWidth: Double? = nil,
        maxWidth: Double? = nil,
        minHeight: Double? = nil,
        maxHeight: Double? = nil,
        for nodeID: NodeID
    ) throws {
        try execute(
            SetNodeLayoutPreferencesCommand(
                nodeID: nodeID,
                lockedProportions: lockedProportions,
                widthSizing: widthSizing,
                heightSizing: heightSizing,
                minWidth: minWidth,
                maxWidth: maxWidth,
                minHeight: minHeight,
                maxHeight: maxHeight
            )
        )
    }

    public func scaleNode(by factor: Double, anchoredAt anchor: ScaleAnchor, for nodeID: NodeID) throws {
        try execute([ScaleNodeCommand(nodeID: nodeID, factor: factor, anchor: anchor)], applyLayout: false)
    }

    public func translateNodeSubtree(by delta: Point2D, for nodeID: NodeID) throws {
        try execute(TranslateNodeSubtreeCommand(nodeID: nodeID, delta: delta))
    }

    public func replaceNode(_ node: DesignNode) throws {
        try execute(ReplaceNodeCommand(node: node))
    }

    public func renameNode(_ nodeID: NodeID, to newName: String) throws {
        try execute(RenameNodeCommand(nodeID: nodeID, newName: newName))
    }

    public func toggleVisibility(of nodeID: NodeID, inPage pageID: NodeID? = nil) throws {
        try execute(ToggleVisibilityCommand(nodeID: nodeID, pageID: pageID))
    }

    public func toggleLocked(of nodeID: NodeID) throws {
        try execute(ToggleLockedCommand(nodeID: nodeID))
    }

    public func setNodeBounds(_ bounds: Rect2D, for nodeID: NodeID) throws {
        try execute(SetNodeBoundsCommand(nodeID: nodeID, bounds: bounds))
    }

    public func setTransform(_ transform: Transform2D, for nodeID: NodeID) throws {
        try execute(SetTransformCommand(nodeID: nodeID, transform: transform))
    }

    public func setStackLayout(_ stackLayout: StackLayoutData?, for nodeID: NodeID) throws {
        try execute(SetStackLayoutCommand(nodeID: nodeID, stackLayout: stackLayout))
    }

    public func setStackItemPreferences(
        ignoresStackLayout: Bool? = nil,
        preservesSpaceWhenHidden: Bool? = nil,
        stackAlignmentOverride: StackAlignment?? = nil,
        for nodeID: NodeID
    ) throws {
        try execute(
            SetStackItemPreferencesCommand(
                nodeID: nodeID,
                ignoresStackLayout: ignoresStackLayout,
                preservesSpaceWhenHidden: preservesSpaceWhenHidden
                , stackAlignmentOverride: stackAlignmentOverride
            )
        )
    }

    public func reverseStackItems(for nodeID: NodeID) throws {
        try execute(ReverseStackItemsCommand(nodeID: nodeID))
    }

    public func setPinning(_ pinning: PinningData?, for nodeID: NodeID) throws {
        try execute(SetPinningCommand(nodeID: nodeID, pinning: pinning))
    }

    public func setFill(_ fills: [FillStyle], for nodeID: NodeID) throws {
        try execute(SetFillCommand(nodeID: nodeID, fills: fills))
    }

    public func setStroke(_ strokes: [StrokeStyle], for nodeID: NodeID) throws {
        try execute(SetStrokeCommand(nodeID: nodeID, strokes: strokes))
    }

    public func setEffects(_ effects: [EffectStyle], for nodeID: NodeID) throws {
        try execute(SetEffectsCommand(nodeID: nodeID, effects: effects))
    }

    public func setBlendMode(_ blendMode: String, for nodeID: NodeID) throws {
        try execute(SetBlendModeCommand(nodeID: nodeID, blendMode: blendMode))
    }

    public func setNodeOpacity(_ opacity: Double, for nodeID: NodeID) throws {
        try execute(SetNodeOpacityCommand(nodeID: nodeID, opacity: opacity))
    }

    public func setExportSettings(_ exportSettings: [ExportSetting], for nodeID: NodeID) throws {
        try execute(SetExportSettingsCommand(nodeID: nodeID, exportSettings: exportSettings))
    }

    public func setText(_ text: TextData, for nodeID: NodeID) throws {
        try execute(SetTextCommand(nodeID: nodeID, text: text))
    }

    public func setDocumentSettings(_ settings: DocumentSettings) throws {
        try execute(SetDocumentSettingsCommand(settings: settings))
    }

    public func convertToPath(_ nodeID: NodeID) throws {
        try execute(ConvertToPathCommand(nodeID: nodeID))
    }

    public func applyBooleanOperation(
        _ operation: SketchBooleanOperation,
        to nodeIDs: [NodeID],
        resultID: NodeID = .init()
    ) throws {
        try execute(BooleanOperationCommand(nodeIDs: nodeIDs, operation: operation, resultID: resultID))
    }

    public func execute(
        _ commands: [any EditorCommand],
        transactionName: String = "Transaction",
        applyLayout: Bool = true
    ) throws {
        var draft = document
        let inverses = try apply(commands: commands, to: &draft)
        var layoutInverses: [any EditorCommand] = []
        if applyLayout {
            LayoutNormalizationEngine.normalize(document: &draft)
            layoutInverses = StackLayoutEngine.reflow(document: &draft)
            layoutInverses += PinningLayoutEngine.reflow(document: &draft)
        }
        document = draft
        undoStack.append(HistoryEntry(name: transactionName, commands: layoutInverses + inverses))
        redoStack.removeAll()
        document.metadata.modifiedAt = .now
        didExecuteTransaction?(transactionName)
        documentDidChange.send()
    }

    public func execute(_ commands: [any EditorCommand], transactionName: String) throws {
        try execute(commands, transactionName: transactionName, applyLayout: true)
    }

    public func undo() throws {
        guard let entry = undoStack.popLast() else { return }
        var draft = document
        let redoCommands = try apply(commands: entry.commands, to: &draft)
        document = draft
        redoStack.append(HistoryEntry(name: entry.name, commands: redoCommands))
        document.metadata.modifiedAt = .now
        documentDidChange.send()
    }

    public func redo() throws {
        guard let entry = redoStack.popLast() else { return }
        var draft = document
        let undoCommands = try apply(commands: entry.commands, to: &draft)
        document = draft
        undoStack.append(HistoryEntry(name: entry.name, commands: undoCommands))
        document.metadata.modifiedAt = .now
        documentDidChange.send()
    }

    private func apply(commands: [any EditorCommand], to document: inout DesignDocument) throws -> [any EditorCommand] {
        var inverses: [any EditorCommand] = []
        inverses.reserveCapacity(commands.count)
        for command in commands {
            if let inverse = try command.apply(to: &document) {
                inverses.append(inverse)
            }
        }
        return inverses.reversed()
    }
}
