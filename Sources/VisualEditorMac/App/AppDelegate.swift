import AppKit
import ComponentLibrary
import ImportExport
import DocumentIO
import EditorCore
import UniformTypeIdentifiers
import OSLog

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let recoveryLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.larkdraw.visualeditormac", category: "Recovery")
    private var windowControllers: [DocumentWindowController] = []
    private weak var libraryInsertionController: DocumentWindowController?
    private var welcomeWindowController: WelcomeWindowController?
    private let recoveryStore = DocumentRecoveryStore()
    private let recentDocumentsStore = RecentDocumentsStore()
    private var openRecentMenu: NSMenu?
    private var preferencesWindowController: PreferencesWindowController?
    private var privacyPolicyWindowController: PrivacyPolicyWindowController?
    private var lastRecoveryErrorMessage: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        do {
            try recoveryStore.beginApplicationSession()
        } catch {
            presentRecoveryError(error)
        }
        seedRecentDocumentsFromSystemIfNeeded()
        showWelcomeWindow()
        refreshRecentDocumentsMenu()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        windowControllers.forEach { $0.finishClosing() }
        do {
            try recoveryStore.endApplicationSession()
        } catch {
            // Termination cannot reliably present a sheet. Retain the marker
            // and record a diagnostic in Console instead of swallowing failure.
            recoveryLogger.error("Could not clear recovery session marker at shutdown: \(String(describing: error), privacy: .private)")
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for controller in windowControllers {
            guard controller.prepareForClose() else {
                windowControllers.forEach { $0.cancelPreparedClose() }
                return .terminateCancel
            }
        }
        return .terminateNow
    }

    @objc func newDocument(_ sender: Any?) {
        openNewWindow()
    }

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.canCreateDirectories = false
        panel.allowedContentTypes = [DocumentPackageFileType.contentType, ImportExportFileType.sketch]
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.openDocumentFromPanel(url)
        }
    }

    @objc func saveDocument(_ sender: Any?) {
        guard let controller = NSApp.keyWindow?.windowController as? DocumentWindowController else { return }
        if let url = controller.currentDocumentURL {
            do {
                try controller.saveDocument(to: url)
            } catch {
                NSAlert(error: error).runModal()
            }
        } else {
            saveDocumentAs(sender)
        }
    }

    @objc func saveDocumentAs(_ sender: Any?) {
        guard let controller = NSApp.keyWindow?.windowController as? DocumentWindowController else { return }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [DocumentPackageFileType.contentType]
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "Untitled.vdesign"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try controller.saveDocument(to: url)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    @objc func exportDocument(_ sender: Any?) {
        currentDocumentController()?.exportSelectedNodeFromMenu()
    }

    @objc func closeDocument(_ sender: Any?) {
        NSApp.keyWindow?.performClose(sender)
    }

    @objc func showPreferences(_ sender: Any?) {
        if preferencesWindowController == nil {
            preferencesWindowController = PreferencesWindowController { [weak self] definition, libraryName in
                guard let self else { return }
                guard let controller = self.libraryInsertionController,
                      self.windowControllers.contains(where: { $0 === controller }) else {
                    let alert = NSAlert()
                    alert.messageText = NSLocalizedString("请先打开或选择文档窗口", comment: "Component insertion unavailable")
                    alert.informativeText = NSLocalizedString("组件会插入最近激活的文档。请打开文档后重试。", comment: "Component insertion explanation")
                    alert.runModal()
                    return
                }
                controller.session.insertComponent(definition, libraryName: libraryName)
                controller.window?.makeKeyAndOrderFront(nil)
            }
        }
        preferencesWindowController?.showWindow(self)
        preferencesWindowController?.window?.makeKeyAndOrderFront(self)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func showAbout(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "larkdraw",
            .applicationVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1"
        ])
    }

    @objc func showPrivacyPolicy(_ sender: Any?) {
        guard let url = Bundle.main.url(forResource: "PrivacyPolicy", withExtension: "txt"),
              let policy = try? String(contentsOf: url, encoding: .utf8) else {
            let alert = NSAlert()
            alert.messageText = localizedString("Privacy Policy Unavailable")
            alert.informativeText = localizedString("The privacy policy resource could not be loaded.")
            alert.runModal()
            return
        }
        privacyPolicyWindowController = PrivacyPolicyWindowController(policy: policy)
        privacyPolicyWindowController?.showWindow(self)
        privacyPolicyWindowController?.window?.makeKeyAndOrderFront(self)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func undo(_ sender: Any?) {
        currentDocumentController()?.undoEditingAction()
    }

    @objc func redo(_ sender: Any?) {
        currentDocumentController()?.redoEditingAction()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undo(_:)):
            return currentDocumentController()?.canUndo() ?? false
        case #selector(redo(_:)):
            return currentDocumentController()?.canRedo() ?? false
        case #selector(exportDocument(_:)):
            return currentDocumentController() != nil
        default:
            return true
        }
    }

    private func openNewWindow() {
        openWindow(document: DocumentWindowController.makeUntitledDocument(), documentID: UUID(), documentURL: nil)
        dismissWelcomeWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openWindow(
        document: DesignDocument,
        documentID: UUID,
        recoveryID: UUID? = nil,
        documentURL: URL?,
        sourceURL: URL? = nil,
        missingFontNames: [String] = [],
        securityScopedURL: URL? = nil,
        bookmarkData: Data? = nil,
        previousRecentURL: URL? = nil
    ) {
        if let recoveryID,
           let existing = windowControllers.first(where: { $0.recoverySessionID == recoveryID }) {
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        if let documentURL,
           let existing = windowControllers.first(where: { $0.currentOpenURL == documentURL.standardizedFileURL }) {
            existing.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let controller = DocumentWindowController(
            document: document,
            documentID: documentID,
            recoveryID: recoveryID,
            documentURL: documentURL,
            sourceURL: sourceURL,
            securityScopedURL: securityScopedURL,
            securityScopedBookmarkData: bookmarkData,
            previousRecentURL: previousRecentURL,
            recoveryStore: recoveryStore,
            recentDocumentsStore: recentDocumentsStore,
            missingFontNames: missingFontNames
        )
        controller.onWindowDidBecomeKey = { [weak self, weak controller] in
            self?.libraryInsertionController = controller
        }
        controller.onWindowWillClose = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.removeWindowController(controller)
            self.refreshRecentDocumentsMenu()
            self.refreshWelcomeWindowIfNeeded()
        }
        controller.onRecentDocumentsChanged = { [weak self] in
            self?.refreshRecentDocumentsMenu()
            self?.refreshWelcomeWindowIfNeeded()
        }
        windowControllers.append(controller)
        libraryInsertionController = controller
        controller.showWindow(nil)
        // Match a double-click on the title bar: maximize the window in the
        // current desktop space while keeping the title bar and menu bar.
        DispatchQueue.main.async { [weak controller] in
            guard let window = controller?.window,
                  window.styleMask.contains(.titled) else { return }
            window.zoom(nil)
        }
        if let openURL = documentURL ?? sourceURL {
            recentDocumentsStore.recordOpen(
                packageURL: openURL,
                displayName: document.metadata.name,
                bookmarkData: bookmarkData,
                replacingPreviousURL: previousRecentURL
            )
            NSDocumentController.shared.noteNewRecentDocumentURL(openURL)
            refreshRecentDocumentsMenu()
        }
    }

    private func openDocumentFromPanel(_ url: URL) {
        let accessStarted = url.startAccessingSecurityScopedResource()
        let bookmarkData = makeSecurityScopedBookmark(for: url)
        openDocument(
            at: url,
            bookmarkData: bookmarkData,
            alreadyAccessingURL: accessStarted ? url : nil,
            allowReauthorization: false
        )
    }

    private func openDocument(
        at url: URL,
        bookmarkData: Data? = nil,
        alreadyAccessingURL: URL? = nil,
        allowReauthorization: Bool = true
    ) {
        var scopedURL: URL?
        var accessStarted = false
        var activeBookmarkData = bookmarkData
        var resolvingBookmark = false
        do {
            let normalizedURL: URL
            if let alreadyAccessingURL {
                normalizedURL = url.standardizedFileURL
                scopedURL = alreadyAccessingURL
                accessStarted = true
            } else if let bookmarkData {
                resolvingBookmark = true
                var isStale = false
                let resolvedURL = try URL(
                    resolvingBookmarkData: bookmarkData,
                    options: documentBookmarkResolutionOptions,
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                )
                resolvingBookmark = false
                normalizedURL = resolvedURL.standardizedFileURL
                accessStarted = normalizedURL.startAccessingSecurityScopedResource()
                scopedURL = accessStarted ? normalizedURL : nil
                if isStale {
                    activeBookmarkData = makeSecurityScopedBookmark(for: normalizedURL) ?? bookmarkData
                }
            } else {
                normalizedURL = url.standardizedFileURL
            }
            let previousRecentURL = bookmarkData != nil && normalizedURL != url.standardizedFileURL ? url : nil
            if let existing = windowControllers.first(where: { $0.currentOpenURL == normalizedURL }) {
                if isSketchDocument(url: normalizedURL), confirmSketchReimport() {
                    let imported = try DocumentImporter.importDocument(from: normalizedURL)
                    existing.replaceWithImportedSketch(imported.document, sourceURL: imported.sourceURL)
                }
                if let currentOpenURL = existing.currentOpenURL {
                    if accessStarted {
                        existing.adoptFileAccess(scopedURL, bookmarkData: activeBookmarkData)
                        accessStarted = false
                    } else {
                        existing.refreshFileBookmark(activeBookmarkData)
                    }
                    recentDocumentsStore.recordOpen(packageURL: currentOpenURL, displayName: existing.session.document.metadata.name,
                                                    bookmarkData: activeBookmarkData, replacingPreviousURL: previousRecentURL)
                    NSDocumentController.shared.noteNewRecentDocumentURL(currentOpenURL)
                }
                refreshRecentDocumentsMenu()
                refreshWelcomeWindowIfNeeded()
                existing.showWindow(nil)
                dismissWelcomeWindow()
                NSApp.activate(ignoringOtherApps: true)
                if accessStarted, let scopedURL {
                    scopedURL.stopAccessingSecurityScopedResource()
                }
                return
            }
            if isSketchDocument(url: normalizedURL) {
                let imported = try DocumentImporter.importDocument(from: normalizedURL)
                openWindow(
                    document: imported.document,
                    documentID: UUID(),
                    documentURL: nil,
                    sourceURL: imported.sourceURL,
                    missingFontNames: imported.missingFontNames,
                    securityScopedURL: scopedURL,
                    bookmarkData: activeBookmarkData,
                    previousRecentURL: previousRecentURL
                )
            } else {
                let package = try DocumentPackageStore.load(from: normalizedURL)
                openWindow(
                    document: package.archive.document,
                    documentID: package.manifest.documentID,
                    documentURL: normalizedURL,
                    sourceURL: package.manifest.sourceURL ?? normalizedURL,
                    securityScopedURL: scopedURL,
                    bookmarkData: activeBookmarkData,
                    previousRecentURL: previousRecentURL
                )
            }
            dismissWelcomeWindow()
            refreshWelcomeWindowIfNeeded()
            refreshRecentDocumentsMenu()
        } catch {
            if accessStarted, let scopedURL {
                scopedURL.stopAccessingSecurityScopedResource()
            }
            if allowReauthorization, resolvingBookmark || DocumentFileAccessError.isPermissionDenied(error) {
                requestFileReauthorization(for: url)
                return
            }
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }

    private func requestFileReauthorization(for url: URL) {
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("请重新选择文档以恢复访问权限", comment: "File authorization required")
        let permissionMessage = NSLocalizedString(
            "无法使用已保存的授权打开“%@”。请在系统文件面板中重新选择该文档；也可以选择其移动后的新位置。",
            comment: "File authorization explanation"
        )
        alert.informativeText = String(format: permissionMessage, url.lastPathComponent)
        alert.addButton(withTitle: localizedString("重新选择…"))
        alert.addButton(withTitle: localizedString("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let panel = NSOpenPanel()
        panel.title = localizedString("重新授权文档")
        panel.allowedContentTypes = [DocumentPackageFileType.contentType, ImportExportFileType.sketch]
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }
        // A panel-based retry does not recurse into another authorization prompt.
        openDocumentFromPanel(selectedURL)
    }

    private func confirmSketchReimport() -> Bool {
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("重新导入 Sketch 文件？", comment: "Confirm Sketch reimport")
        alert.informativeText = NSLocalizedString("将使用源文件重新建立当前文档，未保存的编辑会被替换。", comment: "Sketch reimport warning")
        alert.addButton(withTitle: localizedString("重新导入"))
        alert.addButton(withTitle: localizedString("取消"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu(title: "MainMenu")

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: localizedString("Application"))
        appMenuItem.submenu = appMenu
        appMenu.addItem(withTitle: localizedString("About larkdraw"), action: #selector(showAbout(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: localizedString("Preferences…"), action: #selector(showPreferences(_:)), keyEquivalent: ",")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: localizedString("Quit larkdraw"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: localizedString("File"))
        fileMenuItem.submenu = fileMenu
        fileMenu.addItem(withTitle: localizedString("New Window"), action: #selector(newDocument(_:)), keyEquivalent: "n")
        fileMenu.addItem(withTitle: localizedString("Open…"), action: #selector(openDocument(_:)), keyEquivalent: "o")
        let recentMenuItem = NSMenuItem(title: localizedString("Open Recent"), action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: localizedString("Open Recent"))
        recentMenuItem.submenu = recentMenu
        fileMenu.addItem(recentMenuItem)
        openRecentMenu = recentMenu
        fileMenu.addItem(withTitle: localizedString("Save"), action: #selector(saveDocument(_:)), keyEquivalent: "s")
        fileMenu.addItem(withTitle: localizedString("Save As…"), action: #selector(saveDocumentAs(_:)), keyEquivalent: "S")
        let exportItem = NSMenuItem(title: localizedString("Export…"), action: #selector(exportDocument(_:)), keyEquivalent: "e")
        exportItem.target = self
        fileMenu.addItem(exportItem)
        fileMenu.addItem(NSMenuItem.separator())
        fileMenu.addItem(withTitle: localizedString("Close"), action: #selector(closeDocument(_:)), keyEquivalent: "w")

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: localizedString("Edit"))
        editMenuItem.submenu = editMenu
        let undoItem = NSMenuItem(title: localizedString("Undo"), action: #selector(undo(_:)), keyEquivalent: "z")
        undoItem.target = self
        editMenu.addItem(undoItem)
        let redoItem = NSMenuItem(title: localizedString("Redo"), action: #selector(redo(_:)), keyEquivalent: "Z")
        redoItem.target = self
        editMenu.addItem(redoItem)
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: localizedString("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: localizedString("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: localizedString("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: localizedString("Select All"), action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: localizedString("Window"))
        windowMenuItem.submenu = windowMenu
        windowMenu.addItem(withTitle: localizedString("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")

        let helpMenuItem = NSMenuItem()
        mainMenu.addItem(helpMenuItem)
        let helpMenu = NSMenu(title: localizedString("Help"))
        helpMenuItem.submenu = helpMenu
        helpMenu.addItem(withTitle: localizedString("larkdraw Help"), action: #selector(showAbout(_:)), keyEquivalent: "?")
        helpMenu.addItem(withTitle: localizedString("Privacy Policy"), action: #selector(showPrivacyPolicy(_:)), keyEquivalent: "")

        return mainMenu
    }

    private func currentDocumentController() -> DocumentWindowController? {
        NSApp.keyWindow?.windowController as? DocumentWindowController
    }

    private func removeWindowController(_ controller: DocumentWindowController) {
        if libraryInsertionController === controller { libraryInsertionController = nil }
        windowControllers.removeAll { $0 === controller }
    }

    private func showWelcomeWindow() {
        let controller = WelcomeWindowController(
            recentDocuments: currentRecentDocuments(),
            onNewDocument: { [weak self] in
                self?.openNewWindow()
            },
            onOpenDocument: { [weak self] in
                self?.openDocumentPanel()
            },
            onOpenRecentDocument: { [weak self] item in
                self?.openRecentItem(item)
            },
            onRemoveRecentDocument: { [weak self] item in
                self?.removeRecentItem(item)
            }
        )
        welcomeWindowController = controller
        controller.showWindow(nil)
    }

    private func dismissWelcomeWindow() {
        welcomeWindowController?.close()
        welcomeWindowController = nil
    }

    private func refreshWelcomeWindowIfNeeded() {
        welcomeWindowController?.reload(recentDocuments: currentRecentDocuments())
    }

    private func refreshRecentDocumentsMenu() {
        guard let openRecentMenu else { return }
        openRecentMenu.removeAllItems()

        let recents = currentRecentDocuments()
        if recents.isEmpty {
            let emptyItem = NSMenuItem(title: localizedString("No Recent Documents"), action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            openRecentMenu.addItem(emptyItem)
        } else {
            for document in recents {
                let item = NSMenuItem(title: document.displayName, action: #selector(openRecentDocumentFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = document.id
                openRecentMenu.addItem(item)
            }
        }

        openRecentMenu.addItem(.separator())
        let clearItem = NSMenuItem(title: localizedString("Clear Menu"), action: #selector(clearRecentDocuments(_:)), keyEquivalent: "")
        clearItem.target = self
        openRecentMenu.addItem(clearItem)
    }

    @objc private func openRecentDocumentFromMenu(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String,
              let item = currentRecentDocuments().first(where: { $0.id == value }) else { return }
        openRecentItem(item)
    }

    @objc private func clearRecentDocuments(_ sender: Any?) {
        recentDocumentsStore.clear()
        NSDocumentController.shared.clearRecentDocuments(sender)
        refreshRecentDocumentsMenu()
        refreshWelcomeWindowIfNeeded()
    }

    private func openDocumentPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.canCreateDirectories = false
        panel.allowedContentTypes = [DocumentPackageFileType.contentType, ImportExportFileType.sketch]
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.openDocumentFromPanel(url)
        }
    }

    private func seedRecentDocumentsFromSystemIfNeeded() {
        guard recentDocumentsStore.recentDocuments().isEmpty else { return }

        let systemRecentURLs = NSDocumentController.shared.recentDocumentURLs
        guard !systemRecentURLs.isEmpty else { return }

        let baseDate = Date.distantPast.addingTimeInterval(1)
        for (index, url) in systemRecentURLs.reversed().enumerated() {
            recentDocumentsStore.recordOpen(
                packageURL: url,
                displayName: url.deletingPathExtension().lastPathComponent,
                lastOpenedAt: baseDate.addingTimeInterval(Double(index))
            )
        }
    }

    private func currentRecentDocuments() -> [WelcomeRecentItem] {
        var items: [WelcomeRecentItem] = recentDocumentsStore.recentDocuments().map { record in
            WelcomeRecentItem(
                displayName: record.displayName,
                subtitle: record.packageURL.deletingPathExtension().lastPathComponent,
                lastOpenedAt: record.lastOpenedAt,
                source: .file(record.packageURL)
            )
        }

        do {
            let recoveryRecords = try recoveryStore.recoveryRecords()
            let activeRecoveryIDs = Set(windowControllers.map(\.recoverySessionID))
            let recoveredItems = recoveryRecords.compactMap { record -> WelcomeRecentItem? in
                guard !activeRecoveryIDs.contains(record.documentID) else { return nil }
                return WelcomeRecentItem(
                    displayName: "Recovered Document",
                    subtitle: record.packageURL?.deletingPathExtension().lastPathComponent ?? "Recovered session",
                    lastOpenedAt: record.updatedAt,
                    source: .recovery(record.documentID, record.packageURL)
                )
            }
            items.append(contentsOf: recoveredItems)
            lastRecoveryErrorMessage = nil
        } catch {
            presentRecoveryError(error)
        }

        if items.isEmpty {
            items = NSDocumentController.shared.recentDocumentURLs.map { url in
                WelcomeRecentItem(
                    displayName: url.deletingPathExtension().lastPathComponent,
                    subtitle: url.deletingPathExtension().lastPathComponent,
                    lastOpenedAt: .now,
                    source: .file(url)
                )
            }
        }

        return items.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
    }

    private func openRecentItem(_ item: WelcomeRecentItem) {
        switch item.source {
        case .file(let url):
            let storedBookmark = recentDocumentsStore.recentDocuments()
                .first(where: { $0.packageURL.standardizedFileURL == url.standardizedFileURL })?
                .bookmarkData
            let bookmarkData = storedBookmark ?? makeSecurityScopedBookmark(for: url)
            openDocument(at: url, bookmarkData: bookmarkData)
        case .recovery(let documentID, _):
            do {
                guard let recovered = try recoveryStore.recoverDocument(documentID: documentID) else {
                    throw NSError(
                        domain: "larkdraw.Recovery",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "No recoverable document data was found for this session."]
                    )
                }
                dismissWelcomeWindow()
                openWindow(
                    document: recovered,
                    documentID: UUID(),
                    recoveryID: documentID,
                    documentURL: nil
                )
                NSApp.activate(ignoringOtherApps: true)
                lastRecoveryErrorMessage = nil
            } catch {
                presentRecoveryError(error)
            }
        }
    }

    private func makeSecurityScopedBookmark(for url: URL) -> Data? {
        do {
            return try url.bookmarkData(
                options: documentBookmarkCreationOptions,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } catch {
            return nil
        }
    }

    private var documentBookmarkResolutionOptions: URL.BookmarkResolutionOptions {
        #if DIRECT_DISTRIBUTION
        return [.withoutUI]
        #else
        return [.withSecurityScope, .withoutUI]
        #endif
    }

    private var documentBookmarkCreationOptions: URL.BookmarkCreationOptions {
        #if DIRECT_DISTRIBUTION
        return []
        #else
        return [.withSecurityScope]
        #endif
    }

    private func removeRecentItem(_ item: WelcomeRecentItem) {
        switch item.source {
        case .file(let url):
            recentDocumentsStore.remove(packageURL: url)
        case .recovery(let documentID, _):
            do {
                try recoveryStore.clearRecovery(documentID: documentID)
            } catch {
                presentRecoveryError(error)
                return
            }
        }
        refreshRecentDocumentsMenu()
        refreshWelcomeWindowIfNeeded()
    }

    private func presentRecoveryError(_ error: Error) {
        let message = error.localizedDescription
        guard message != lastRecoveryErrorMessage else { return }
        lastRecoveryErrorMessage = message
        let alert = NSAlert(error: error)
        if let window = welcomeWindowController?.window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    private func localizedString(_ key: String) -> String {
        NSLocalizedString(key, comment: "")
    }

    private func isSketchDocument(url: URL) -> Bool {
        if url.pathExtension.lowercased() == "sketch" {
            return true
        }
        guard url.hasDirectoryPath else { return false }
        let metaURL = url.appendingPathComponent("meta.json")
        let documentURL = url.appendingPathComponent("document.json")
        let pagesURL = url.appendingPathComponent("pages", isDirectory: true)
        return FileManager.default.fileExists(atPath: metaURL.path)
            && FileManager.default.fileExists(atPath: documentURL.path)
            && FileManager.default.fileExists(atPath: pagesURL.path)
    }
}
