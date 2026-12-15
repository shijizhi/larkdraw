import Foundation

/// Classifies access failures without treating malformed documents as a reason
/// to request broader file access. Wrapped Foundation/POSIX errors are common.
public enum DocumentFileAccessError {
    public static func isPermissionDenied(_ error: Error) -> Bool {
        var current = error as NSError
        for _ in 0..<8 {
            if current.domain == NSCocoaErrorDomain,
               current.code == CocoaError.fileReadNoPermission.rawValue || current.code == CocoaError.fileWriteNoPermission.rawValue {
                return true
            }
            if current.domain == NSPOSIXErrorDomain,
               current.code == Int(POSIXError.Code.EACCES.rawValue) || current.code == Int(POSIXError.Code.EPERM.rawValue) {
                return true
            }
            guard let underlying = current.userInfo[NSUnderlyingErrorKey] as? NSError else { return false }
            current = underlying
        }
        return false
    }
}
