import AppKit
import Combine
import DocumentIO
import EditorCore
import MetalCanvas
import EditorInteraction
import ImportExport
import UniformTypeIdentifiers
import OSLog

@MainActor
final class DocumentWindowController: NSWindowController, NSWindowDelegate {
    private let recoveryLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.larkdraw.visualeditormac", category: "Recovery")
    private let undoManagerBox = UndoManager()
    private let canvasController: CanvasMetalViewController
    private let workspaceState: DocumentWorkspaceState
    private let workspaceController: EditorWorkspaceViewController
    private let recoveryStore: DocumentRecoveryStore
    private let recentDocumentsStore: RecentDocumentsStore
    private let autosaveCoordinator: DocumentAutosaveCoordinator
    private let missingFontNames: Set<String>
    private var autosaveSubscription: AnyCancellable?
    private var workspaceSelectionSubscription: AnyCancellable?
    private var sourceURL: URL?
    private var documentURL: URL?
    private var securityScopedURL: URL?
    private var retainedSourceSecurityScopedURL: URL?
    private var securityScopedBookmarkData: Data?
    private var isReloadingSymbolMaster = false
    private var documentID: UUID
    private(set) var recoverySessionID: UUID
    private var isRecoveredDocument: Bool
    private var discardRecoveryOnClose = false
    private var hasFinishedClosing = false
    var onWindowWillClose: (() -> Void)?
    var onWindowDidBecomeKey: (() -> Void)?
    var onRecentDocumentsChanged: (() -> Void)?

    init(
        document: DesignDocument,
        documentID: UUID,
        recoveryID: UUID? = nil,
        documentURL: URL? = nil,
        sourceURL: URL? = nil,
        securityScopedURL: URL? = nil,
        securityScopedBookmarkData: Data? = nil,
        previousRecentURL: URL? = nil,
        recoveryStore: DocumentRecoveryStore = .init(),
        recentDocumentsStore: RecentDocumentsStore = .init(),
        missingFontNames: [String] = []
    ) {
        self.canvasController = CanvasMetalViewController(
            document: document,
            selectedPageID: document.pages.first?.id
        )
        let initialWorkspaceDocument = WorkspaceDocument(
            id: documentID,
            name: document.metadata.name,
            document: document,
            sourceURL: sourceURL ?? documentURL,
            packageURL: documentURL,
            selectedPageID: document.pages.first?.id
        )
        let workspaceState = DocumentWorkspaceState(
            documents: [initialWorkspaceDocument],
            selectedDocumentID: initialWorkspaceDocument.id
        )
        self.workspaceState = workspaceState
        self.workspaceController = EditorWorkspaceViewController(
            canvasController: canvasController,
            workspaceState: workspaceState,
            missingFontNames: missingFontNames
        )
        self.recoveryStore = recoveryStore
        self.recentDocumentsStore = recentDocumentsStore
        self.autosaveCoordinator = DocumentAutosaveCoordinator(recoveryStore: recoveryStore)
        self.missingFontNames = Set(missingFontNames)
        self.documentID = documentID
        self.recoverySessionID = recoveryID ?? UUID()
        self.isRecoveredDocument = recoveryID != nil
        self.sourceURL = sourceURL ?? documentURL
        self.documentURL = documentURL
        self.securityScopedURL = securityScopedURL
        self.securityScopedBookmarkData = securityScopedBookmarkData

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1440, height: 960),
            styleMask: [
                .titled,
                .closable,
                .miniaturizable,
                .resizable
            ],
            backing: .buffered,
            defer: false
        )
        window.title = "larkdraw"
        // The Metal canvas must not participate in AppKit live-resize content preservation.
        window.preservesContentDuringLiveResize = false
        window.center()
        window.minSize = NSSize(width: 240 + 300 + 640 + 16, height: 600)
        window.contentViewController = workspaceController
        window.setFrameAutosaveName("MainDocumentWindow")

        super.init(window: window)
        window.delegate = self

        autosaveCoordinator.onFailure = { [weak self] error in
            guard let self, let window = self.window else { return }
            let alert = NSAlert(error: error)
            alert.messageText = NSLocalizedString("自动保存遇到问题", comment: "Autosave failure title")
            alert.informativeText += "\n" + NSLocalizedString("请立即使用“文件 > 存储”保存文档，并检查目标磁盘和文件权限。", comment: "Autosave failure guidance")
            alert.beginSheetModal(for: window)
        }

        self.canvasController.session.symbolMasterReloadHandler = { [weak self] symbolID, masterName in
            guard let self,
                  let sourceURL = self.sourceURL,
                  sourceURL.pathExtension.lowercased() == "sketch",
                  !self.isReloadingSymbolMaster else {
                return false
            }
            self.isReloadingSymbolMaster = true
            defer { self.isReloadingSymbolMaster = false }
            do {
                let imported = try SketchDocumentImporter.importDocument(from: sourceURL)
                self.canvasController.session.replaceDocument(imported.document)
                return self.canvasController.session.openSymbolMaster(
                    symbolID: symbolID,
                    masterName: masterName
                )
            } catch {
                print("Symbol master reimport failed: \(error)")
                return false
            }
        }

        workspaceController.session.dispatcher.didExecuteTransaction = { [weak self] transactionName in
            guard let self else { return }
            self.undoManagerBox.registerUndo(withTarget: self) { target in
                MainActor.assumeIsolated {
                    target.undoEditingAction()
                }
            }
            self.undoManagerBox.setActionName(transactionName)
        }
        bindWorkspaceSelection()
        bindAutosave()
        workspaceController.session.exportSelectedNodeHandler = { [weak self] setting in
            self?.exportSelectedNode(using: setting)
        }
        workspaceController.onMissingFontsReplacement = { [weak self] replacement in
            self?.replaceMissingFonts(with: replacement)
        }
        updateWindowTitle()
        recordRecentDocumentIfPossible(replacingPreviousURL: previousRecentURL)
    }

    convenience init() {
        self.init(document: Self.makeUntitledDocument(), documentID: UUID())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var session: CanvasEditorSession {
        workspaceController.session
    }

    var currentDocumentURL: URL? {
        documentURL
    }

    var currentOpenURL: URL? {
        documentURL ?? sourceURL
    }

    private func replaceMissingFonts(with replacement: String?) {
        guard let replacement, !replacement.isEmpty, !missingFontNames.isEmpty else { return }
        var document = session.document
        func replace(in nodes: inout [DesignNode]) {
            for index in nodes.indices {
                if case .text(var text) = nodes[index].nodePayload,
                   missingFontNames.contains(text.fontName) {
                    text.fontName = replacement
                    nodes[index].nodePayload = .text(text)
                }
                replace(in: &nodes[index].children)
            }
        }
        for pageIndex in document.pages.indices {
            replace(in: &document.pages[pageIndex].rootLayers)
        }
        session.replaceDocument(document, selectedPageID: session.selectedPageID)
        canvasController.setMessageBadge(count: 0)
    }

    func loadDocument(from packageURL: URL) throws {
        let package = try DocumentPackageStore.load(from: packageURL)
        isRecoveredDocument = false
        documentID = package.manifest.documentID
        sourceURL = package.manifest.sourceURL ?? packageURL
        documentURL = packageURL
        workspaceController.session.replaceDocument(package.archive.document, selectedPageID: package.archive.document.pages.first?.id)
        workspaceState.updateCurrentDocument(
            package.archive.document,
            sourceURL: package.manifest.sourceURL ?? packageURL,
            packageURL: packageURL,
            selectedPageID: package.archive.document.pages.first?.id
        )
        updateWindowTitle()
        autosaveCoordinator.noteChange(document: session.document, documentID: documentID, packageURL: documentURL, recoveryID: recoverySessionID)
        recordRecentDocumentIfPossible()
    }

    func replaceWithImportedSketch(_ document: DesignDocument, sourceURL: URL) {
        let previousRecoveryID = recoverySessionID
        recoverySessionID = UUID()
        isRecoveredDocument = false
        documentID = UUID()
        documentURL = nil
        self.sourceURL = sourceURL.standardizedFileURL
        workspaceController.session.replaceDocument(
            document,
            selectedPageID: document.pages.first?.id
        )
        workspaceState.updateCurrentDocument(
            document,
            sourceURL: self.sourceURL,
            packageURL: nil,
            selectedPageID: document.pages.first?.id
        )
        do {
            try recoveryStore.clearRecovery(documentID: previousRecoveryID)
        } catch {
            recoveryLogger.error("Could not clear recovery data after replacing a document: \(String(describing: error), privacy: .private)")
        }
        autosaveCoordinator.noteChange(document: document, documentID: documentID, packageURL: nil, recoveryID: recoverySessionID)
        updateWindowTitle()
        recordRecentDocumentIfPossible()
    }

    func saveDocument() throws {
        guard let documentURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        try saveDocument(to: documentURL)
    }

    func saveDocument(to packageURL: URL) throws {
        let destination = packageURL.standardizedFileURL
        let changesDestination = documentURL?.standardizedFileURL != destination
        let started = changesDestination && destination.startAccessingSecurityScopedResource()
        var transferredAccess = false
        defer {
            if started && !transferredAccess { destination.stopAccessingSecurityScopedResource() }
        }
        let package = try DocumentPackageStore.save(
            document: session.document,
            to: destination,
            documentID: documentID,
            sourceURL: sourceURL?.pathExtension.lowercased() == "sketch" ? sourceURL : nil
        )
        if changesDestination {
            let bookmark: Data?
            do {
                #if DIRECT_DISTRIBUTION
                let options: URL.BookmarkCreationOptions = []
                #else
                let options: URL.BookmarkCreationOptions = [.withSecurityScope]
                #endif
                bookmark = try destination.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
            } catch {
                // The document was saved successfully; never attach the old
                // source bookmark to this new destination on a bookmark error.
                bookmark = nil
                recoveryLogger.error("Saved document but could not create its recent-file bookmark: \(String(describing: error), privacy: .private)")
            }
            adoptFileAccess(started ? destination : nil, bookmarkData: bookmark)
            transferredAccess = true
        }
        documentURL = destination
        isRecoveredDocument = false
        documentID = package.manifest.documentID
        workspaceState.updateCurrentDocument(session.document, sourceURL: sourceURL, packageURL: documentURL, selectedPageID: session.selectedPageID)
        updateWindowTitle()
        autosaveCoordinator.noteChange(document: session.document, documentID: documentID, packageURL: documentURL, recoveryID: recoverySessionID)
        recordRecentDocumentIfPossible()
    }

    /// Takes ownership of one successfully started scope, if present. Keep a
    /// Sketch source scope alive for symbol reload even after Save As.
    func adoptFileAccess(_ url: URL?, bookmarkData: Data?) {
        if let previous = securityScopedURL {
            if retainedSourceSecurityScopedURL == nil,
               previous.standardizedFileURL == sourceURL?.standardizedFileURL,
               previous.pathExtension.lowercased() == "sketch" {
                retainedSourceSecurityScopedURL = previous
            } else {
                previous.stopAccessingSecurityScopedResource()
            }
        }
        securityScopedURL = url
        securityScopedBookmarkData = bookmarkData
    }

    func refreshFileBookmark(_ bookmarkData: Data?) {
        if let bookmarkData { securityScopedBookmarkData = bookmarkData }
    }

    func saveDocumentAs(defaultName: String? = nil) throws {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = defaultName ?? (window?.title ?? "Untitled").replacingOccurrences(of: ".vdesign", with: "")
        panel.isExtensionHidden = false
        panel.title = NSLocalizedString("Save Document", comment: "Save document panel title")
        panel.allowedContentTypes = [DocumentPackageFileType.contentType]
        panel.nameFieldLabel = "Document Name"
        panel.allowsOtherFileTypes = false
        panel.beginSheetModal(for: window!) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            guard let self else { return }
            do {
                try self.saveDocument(to: url)
            } catch {
                let alert = NSAlert(error: error)
                alert.beginSheetModal(for: self.window!)
            }
        }
    }

    func documentDidUpdate() {
        guard !hasFinishedClosing else { return }
        discardRecoveryOnClose = false
        workspaceState.updateCurrentDocument(
            session.document,
            sourceURL: sourceURL,
            packageURL: documentURL,
            selectedPageID: session.selectedPageID
        )
        autosaveCoordinator.noteChange(document: session.document, documentID: documentID, packageURL: documentURL, recoveryID: recoverySessionID)
        updateWindowTitle()
    }

    func canUndo() -> Bool {
        session.dispatcher.canUndo
    }

    func canRedo() -> Bool {
        session.dispatcher.canRedo
    }

    func undoEditingAction() {
        guard session.dispatcher.canUndo else { return }
        try? session.dispatcher.undo()
        undoManagerBox.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.redoEditingAction()
            }
        }
        undoManagerBox.setActionName(session.dispatcher.redoTitle ?? "Redo")
        session.objectWillChange.send()
    }

    func redoEditingAction() {
        guard session.dispatcher.canRedo else { return }
        try? session.dispatcher.redo()
        undoManagerBox.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.undoEditingAction()
            }
        }
        undoManagerBox.setActionName(session.dispatcher.undoTitle ?? "Undo")
        session.objectWillChange.send()
    }

    func cancelPreparedClose() {
        discardRecoveryOnClose = false
    }

    /// Used for both the close button and application termination.
    func prepareForClose() -> Bool {
        discardRecoveryOnClose = false
        guard window?.attachedSheet == nil else {
            window?.makeKeyAndOrderFront(nil)
            return false
        }
        autosaveCoordinator.noteChange(document: session.document, documentID: documentID, packageURL: documentURL, recoveryID: recoverySessionID)
        if autosaveCoordinator.flush(reportFailure: false) == .saved { return true }

        let alert = NSAlert()
        let documentTitle = window?.title ?? NSLocalizedString("未命名文档", comment: "Untitled document")
        let closePrompt = NSLocalizedString("是否存储对“%@”的更改？", comment: "Unsaved changes prompt")
        alert.messageText = String(format: closePrompt, documentTitle)
        alert.informativeText = NSLocalizedString("当前内容尚未存储到文档文件。请选择存储位置，或取消关闭继续编辑。选择“不存储”会放弃这些更改及自动恢复备份。", comment: "Unsaved changes explanation")
        alert.addButton(withTitle: NSLocalizedString("存储", comment: "Save button"))
        alert.addButton(withTitle: NSLocalizedString("不存储", comment: "Don't save button"))
        alert.addButton(withTitle: NSLocalizedString("取消", comment: "Cancel button"))
        alert.buttons[1].hasDestructiveAction = true
        alert.buttons[2].keyEquivalent = "\u{1b}"
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            var destination = documentURL
            if destination == nil {
                let panel = NSSavePanel()
                panel.allowedContentTypes = [DocumentPackageFileType.contentType]
                panel.canCreateDirectories = true
                panel.nameFieldStringValue = session.document.metadata.name + ".vdesign"
                guard panel.runModal() == .OK, let url = panel.url else { return false }
                destination = url
            }
            guard let destination else { return false }
            do {
                try saveDocument(to: destination)
                return true
            } catch {
                NSAlert(error: error).runModal()
                return false
            }
        case .alertSecondButtonReturn:
            discardRecoveryOnClose = true
            return true
        default:
            return false
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        prepareForClose()
    }

    func exportSelectedNodeFromMenu() {
        guard let selectedNodeID = session.selection.primaryNodeID,
              let selectedNode = session.document.node(with: selectedNodeID) else {
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("无法导出", comment: "Export error title")
            alert.informativeText = NSLocalizedString("请先选中一个可导出的图层。", comment: "No exportable layer selected")
            alert.runModal()
            return
        }

        guard let settingIndex = selectedNode.exportSettings.firstIndex(where: { $0.enabled }) else {
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("无法导出", comment: "Export error title")
            alert.informativeText = NSLocalizedString("当前图层还没有启用的导出设置，请先在右侧面板添加导出设置。", comment: "No enabled export preset")
            alert.runModal()
            return
        }

        exportSelectedNode(using: selectedNode.exportSettings[settingIndex])
    }

    private func exportSelectedNode(using setting: ExportSetting) {
        guard let selectedNodeID = session.selection.primaryNodeID,
              let selectedNode = session.document.node(with: selectedNodeID) else { return }

        if setting.format == .svg {
            let svgData: Data
            do {
                svgData = try canvasController.exportNodeSVG(for: selectedNodeID)
            } catch {
                let alert = NSAlert()
                alert.messageText = NSLocalizedString("无法导出", comment: "Export error title")
                alert.informativeText = error.localizedDescription
                alert.runModal()
                return
            }

            let panel = NSSavePanel()
            panel.canCreateDirectories = true
            panel.isExtensionHidden = false
            panel.title = String(format: NSLocalizedString("Export %@", comment: "Export panel title"), setting.format.displayName)
            panel.allowedContentTypes = [allowedContentType(for: setting.format)]
            panel.nameFieldStringValue = exportFileName(for: selectedNode, setting: setting)
            panel.beginSheetModal(for: window!) { [weak self] response in
                guard response == .OK, let url = panel.url else { return }
                do {
                    try svgData.write(to: url, options: .atomic)
                } catch {
                    self?.presentExportError(error)
                }
            }
            return
        }

        guard let image = canvasController.exportNodeImage(for: selectedNodeID, format: setting.format, scale: setting.scale) else {
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("无法导出", comment: "Export error title")
            alert.informativeText = NSLocalizedString("没有生成出可导出的位图。", comment: "Export image unavailable")
            alert.runModal()
            return
        }

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.title = String(format: NSLocalizedString("Export %@", comment: "Export panel title"), setting.format.displayName)
        panel.allowedContentTypes = [allowedContentType(for: setting.format)]
        panel.nameFieldStringValue = exportFileName(for: selectedNode, setting: setting)
        panel.beginSheetModal(for: window!) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try self?.writeExportImage(image, to: url, format: setting.format)
            } catch {
                self?.presentExportError(error)
            }
        }
    }

    private func writeExportImage(_ image: CGImage, to url: URL, format: ExportFormat) throws {
        let bitmap = NSBitmapImageRep(cgImage: image)
        let representation: Data?
        switch format {
        case .png:
            representation = bitmap.representation(using: .png, properties: [:])
        case .jpg:
            representation = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
        case .pdf:
            try savePDF(from: image, to: url)
            return
        case .svg:
            representation = nil
        }
        guard let representation else {
            throw CocoaError(.fileWriteUnknown)
        }
        try representation.write(to: url, options: .atomic)
    }

    private func savePDF(from image: CGImage, to url: URL) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }

        context.beginPDFPage(nil)
        context.saveGState()
        context.translateBy(x: 0, y: mediaBox.height)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: mediaBox)
        context.restoreGState()
        context.endPDFPage()
        context.closePDF()
    }

    private func presentExportError(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = NSLocalizedString("导出失败", comment: "Export failure title")
        alert.runModal()
    }

    private func exportFileName(for node: DesignNode, setting: ExportSetting) -> String {
        let base = sanitizedFileName(node.name.isEmpty ? "Export" : node.name)
        let suffix = sanitizedFileName(setting.suffix)
        let name = suffix.isEmpty ? base : base + suffix
        return "\(name).\(setting.format.fileExtension)"
    }

    private func allowedContentType(for format: ExportFormat) -> UTType {
        switch format {
        case .png:
            return .png
        case .jpg:
            return .jpeg
        case .svg:
            return .svg
        case .pdf:
            return .pdf
        }
    }

    private func sanitizedFileName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let pieces = name.components(separatedBy: invalid)
        let filtered = pieces.joined(separator: "-")
        return filtered.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        undoManagerBox
    }

    func windowWillClose(_ notification: Notification) {
        finishClosing()
        onWindowWillClose?()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        onWindowDidBecomeKey?()
    }

    func finishClosing() {
        guard !hasFinishedClosing else { return }
        hasFinishedClosing = true
        autosaveSubscription?.cancel()
        autosaveSubscription = nil
        workspaceSelectionSubscription?.cancel()
        workspaceSelectionSubscription = nil
        let result: DocumentAutosaveResult = discardRecoveryOnClose ? .noChanges : autosaveCoordinator.flush(reportFailure: false)
        autosaveCoordinator.cancel()
        if result == .saved || discardRecoveryOnClose {
            do {
                try recoveryStore.clearRecovery(documentID: recoverySessionID)
            } catch {
                recoveryLogger.error("Could not clear recovery data when closing a document: \(String(describing: error), privacy: .private)")
            }
        }
        if let securityScopedURL {
            securityScopedURL.stopAccessingSecurityScopedResource()
        }
        securityScopedURL = nil
        retainedSourceSecurityScopedURL?.stopAccessingSecurityScopedResource()
        retainedSourceSecurityScopedURL = nil
    }

    private func bindAutosave() {
        autosaveSubscription = session.dispatcher.documentDidChange.sink { [weak self] in
            guard let self else { return }
            self.documentDidUpdate()
        }
    }

    private func bindWorkspaceSelection() {
        workspaceSelectionSubscription = workspaceState.$selectedDocumentID
            .sink { [weak self] documentID in
                guard let self else { return }
                guard documentID != self.documentID else { return }
                self.applyWorkspaceSelection(documentID: documentID)
            }
    }

    private func applyWorkspaceSelection(documentID: UUID) {
        guard let selectedDocument = workspaceState.document(with: documentID) else { return }
        self.documentID = selectedDocument.id
        self.sourceURL = selectedDocument.sourceURL
        self.documentURL = selectedDocument.packageURL
        workspaceController.session.replaceDocument(
            selectedDocument.document,
            selectedPageID: selectedDocument.selectedPageID
        )
        updateWindowTitle()
    }

    private func updateWindowTitle() {
        let title = documentURL?.deletingPathExtension().lastPathComponent
            ?? session.document.metadata.name
        window?.title = isRecoveredDocument ? "Recovered — " + title : title
    }

    private func recordRecentDocumentIfPossible(replacingPreviousURL: URL? = nil) {
        guard let openURL = currentOpenURL else { return }
        recentDocumentsStore.recordOpen(
            packageURL: openURL,
            displayName: session.document.metadata.name,
            bookmarkData: securityScopedBookmarkData,
            replacingPreviousURL: replacingPreviousURL
        )
        NSDocumentController.shared.noteNewRecentDocumentURL(openURL)
        onRecentDocumentsChanged?()
    }

    static func makeUntitledDocument() -> DesignDocument {
        let page = DesignPage(name: "Page 1")
        return DesignDocument(
            metadata: .init(name: "Untitled"),
            pages: [
                DesignPage(name: page.name, rootLayers: [], pageSettings: page.pageSettings)
            ]
        )
    }
}
