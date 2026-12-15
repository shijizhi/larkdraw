import AppKit
import DocumentIO
import SwiftUI

@MainActor
final class WelcomeWindowController: NSWindowController {
    private let hostingController: NSHostingController<WelcomeView>

    init(
        recentDocuments: [WelcomeRecentItem],
        onNewDocument: @escaping () -> Void,
        onOpenDocument: @escaping () -> Void,
        onOpenRecentDocument: @escaping (WelcomeRecentItem) -> Void,
        onRemoveRecentDocument: @escaping (WelcomeRecentItem) -> Void
    ) {
        self.hostingController = NSHostingController(
            rootView: WelcomeView(
                recentDocuments: recentDocuments,
                onNewDocument: onNewDocument,
                onOpenDocument: onOpenDocument,
                onOpenRecentDocument: onOpenRecentDocument,
                onRemoveRecentDocument: onRemoveRecentDocument
            )
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
            styleMask: [
                .titled,
                .closable,
                .miniaturizable,
                .resizable
            ],
            backing: .buffered,
            defer: false
        )
        window.title = NSLocalizedString("Recent", comment: "Welcome window title")
        window.center()
        window.minSize = NSSize(width: 920, height: 620)
        window.contentViewController = hostingController
        window.setFrameAutosaveName("WelcomeWindow")

        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reload(recentDocuments: [WelcomeRecentItem]) {
        let view = hostingController.rootView
        hostingController.rootView = WelcomeView(
            recentDocuments: recentDocuments,
            onNewDocument: view.onNewDocument,
            onOpenDocument: view.onOpenDocument,
            onOpenRecentDocument: view.onOpenRecentDocument,
            onRemoveRecentDocument: view.onRemoveRecentDocument
        )
    }

}

struct WelcomeRecentItem: Hashable, Identifiable, Sendable {
    enum Source: Hashable, Sendable {
        case file(URL)
        case recovery(UUID, URL?)
    }

    var displayName: String
    var subtitle: String
    var lastOpenedAt: Date
    var source: Source

    var id: String {
        switch source {
        case .file(let url):
            return "file:\(url.standardizedFileURL.absoluteString)"
        case .recovery(let documentID, _):
            return "recovery:\(documentID.uuidString)"
        }
    }
}

private struct WelcomeView: View {
    let recentDocuments: [WelcomeRecentItem]
    let onNewDocument: () -> Void
    let onOpenDocument: () -> Void
    let onOpenRecentDocument: (WelcomeRecentItem) -> Void
    let onRemoveRecentDocument: (WelcomeRecentItem) -> Void

    private let columns = [GridItem(.adaptive(minimum: 240, maximum: 320), spacing: 18)]

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(nsColor: .windowBackgroundColor),
                    Color(nsColor: .controlBackgroundColor).opacity(0.55)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 20) {
                header
                content
                Spacer(minLength: 0)
            }
            .padding(28)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Recent")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                Text("Open a recent document or start a new canvas.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                actionButton(title: "Open…", systemImage: "folder") {
                    onOpenDocument()
                }

                actionButton(title: "New Document", systemImage: "plus") {
                    onNewDocument()
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if recentDocuments.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                    ForEach(recentDocuments) { document in
                        recentDocumentCard(document)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("No recent documents")
                .font(.title3.weight(.semibold))
            Text("Create a new document or open a file from your Mac.")
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                actionButton(title: "New Document", systemImage: "plus") {
                    onNewDocument()
                }
                actionButton(title: "Open from Mac", systemImage: "folder") {
                    onOpenDocument()
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.white.opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.black.opacity(0.05), lineWidth: 1)
        )
    }

    private func recentDocumentCard(_ document: WelcomeRecentItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.blue.opacity(0.16), Color.cyan.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        Image(systemName: "doc.text")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(Color.blue.opacity(0.8))
                    )
                    .frame(width: 64, height: 84)

                Spacer(minLength: 0)

                Button(role: .destructive) {
                    onRemoveRecentDocument(document)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(document.displayName)
                    .font(.headline)
                    .lineLimit(1)
                Text(document.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text(document.lastOpenedAt.formatted(date: .abbreviated, time: .shortened))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 176, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.white.opacity(0.78))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.black.opacity(0.06), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture {
            onOpenRecentDocument(document)
        }
    }

    private func actionButton(title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                Text(title)
            }
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
            )
        }
        .buttonStyle(.plain)
    }
}
