import DocumentIO
import Foundation
import Testing

@Test func recentDocumentRegistrationRetainsAndRefreshesBookmarkForSameFileOnly() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = RecentDocumentsStore(rootURL: root)
    let first = root.appendingPathComponent("first.vdesign")
    let second = root.appendingPathComponent("second.vdesign")
    let original = Data("original access bookmark".utf8)
    let renewed = Data("renewed access bookmark".utf8)
    store.recordOpen(packageURL: first, displayName: "First", bookmarkData: original)
    store.recordOpen(packageURL: first, displayName: "Renamed")
    #expect(store.recentDocuments().first?.displayName == "Renamed")
    #expect(store.recentDocuments().first?.bookmarkData == original)
    store.recordOpen(packageURL: first, displayName: "First", bookmarkData: renewed)
    store.recordOpen(packageURL: second, displayName: "Save As destination")
    let reloaded = RecentDocumentsStore(rootURL: root).recentDocuments()
    #expect(reloaded.first { $0.packageURL == first }?.bookmarkData == renewed)
    #expect(reloaded.first { $0.packageURL == second }?.bookmarkData == nil)
}

@Test func documentAccessErrorRecognizesWrappedPermissionsButNotInvalidContent() {
    #expect(DocumentFileAccessError.isPermissionDenied(CocoaError(.fileReadNoPermission)))
    #expect(DocumentFileAccessError.isPermissionDenied(CocoaError(.fileWriteNoPermission)))
    let wrapped = NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileReadUnknown.rawValue,
                          userInfo: [NSUnderlyingErrorKey: POSIXError(.EACCES)])
    #expect(DocumentFileAccessError.isPermissionDenied(wrapped))
    #expect(DocumentFileAccessError.isPermissionDenied(POSIXError(.EPERM)))
    #expect(!DocumentFileAccessError.isPermissionDenied(CocoaError(.fileReadCorruptFile)))
    #expect(!DocumentFileAccessError.isPermissionDenied(CocoaError(.fileNoSuchFile)))
    #expect(!DocumentFileAccessError.isPermissionDenied(POSIXError(.ENOSPC)))
    #expect(!DocumentFileAccessError.isPermissionDenied(NSError(domain: "Unrelated", code: CocoaError.fileReadNoPermission.rawValue)))
}
