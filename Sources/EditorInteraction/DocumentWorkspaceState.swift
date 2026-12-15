import Combine
import EditorCore
import Foundation

public struct WorkspaceDocument: Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var document: DesignDocument
    public var sourceURL: URL?
    public var packageURL: URL?
    public var selectedPageID: NodeID?

    public init(
        id: UUID = UUID(),
        name: String,
        document: DesignDocument,
        sourceURL: URL? = nil,
        packageURL: URL? = nil,
        selectedPageID: NodeID? = nil
    ) {
        self.id = id
        self.name = name
        self.document = document
        self.sourceURL = sourceURL
        self.packageURL = packageURL
        self.selectedPageID = selectedPageID
    }
}

@MainActor
public final class DocumentWorkspaceState: ObservableObject {
    @Published public private(set) var documents: [WorkspaceDocument]
    @Published public var selectedDocumentID: UUID

    public init(documents: [WorkspaceDocument], selectedDocumentID: UUID? = nil) {
        self.documents = documents
        self.selectedDocumentID = selectedDocumentID ?? documents.first?.id ?? UUID()
    }

    public var selectedDocument: WorkspaceDocument? {
        documents.first { $0.id == selectedDocumentID }
    }

    public func document(with documentID: UUID) -> WorkspaceDocument? {
        documents.first { $0.id == documentID }
    }

    public func selectDocument(_ documentID: UUID) {
        guard documents.contains(where: { $0.id == documentID }) else { return }
        selectedDocumentID = documentID
    }

    public func createDocument() {
        let document = makeUntitledDocument(name: documents.isEmpty ? "Untitled" : "Untitled \(documents.count + 1)")
        let workspaceDocument = WorkspaceDocument(
            name: document.metadata.name,
            document: document,
            selectedPageID: document.pages.first?.id
        )
        documents.append(workspaceDocument)
        selectedDocumentID = workspaceDocument.id
    }

    public func deleteDocument(_ documentID: UUID) {
        guard let index = documents.firstIndex(where: { $0.id == documentID }) else { return }
        documents.remove(at: index)
        if documents.isEmpty {
            let document = makeUntitledDocument(name: "Untitled")
            let workspaceDocument = WorkspaceDocument(
                name: document.metadata.name,
                document: document,
                selectedPageID: document.pages.first?.id
            )
            documents = [workspaceDocument]
            selectedDocumentID = workspaceDocument.id
            return
        }
        if selectedDocumentID == documentID {
            let nextIndex = min(index, documents.count - 1)
            selectedDocumentID = documents[nextIndex].id
        }
    }

    public func updateCurrentDocument(
        _ document: DesignDocument,
        sourceURL: URL? = nil,
        packageURL: URL? = nil,
        selectedPageID: NodeID? = nil
    ) {
        guard let index = documents.firstIndex(where: { $0.id == selectedDocumentID }) else { return }
        documents[index].document = document
        documents[index].name = document.metadata.name
        documents[index].sourceURL = sourceURL
        documents[index].packageURL = packageURL
        if let selectedPageID {
            documents[index].selectedPageID = selectedPageID
        } else if documents[index].selectedPageID == nil {
            documents[index].selectedPageID = document.pages.first?.id
        }
    }

    public func updateDocument(
        with documentID: UUID,
        document: DesignDocument,
        sourceURL: URL? = nil,
        packageURL: URL? = nil,
        selectedPageID: NodeID? = nil,
        name: String? = nil
    ) {
        guard let index = documents.firstIndex(where: { $0.id == documentID }) else { return }
        documents[index].document = document
        if let name {
            documents[index].name = name
        } else {
            documents[index].name = document.metadata.name
        }
        documents[index].sourceURL = sourceURL
        documents[index].packageURL = packageURL
        if let selectedPageID {
            documents[index].selectedPageID = selectedPageID
        } else if documents[index].selectedPageID == nil {
            documents[index].selectedPageID = document.pages.first?.id
        }
    }

    public func currentDocumentID() -> UUID? {
        selectedDocument?.id
    }

    private func makeUntitledDocument(name: String) -> DesignDocument {
        let page = DesignPage(name: "Page 1")
        return DesignDocument(
            metadata: .init(name: name),
            pages: [
                DesignPage(name: page.name, rootLayers: [], pageSettings: page.pageSettings)
            ]
        )
    }
}
