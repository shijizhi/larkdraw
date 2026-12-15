import AppKit
import Foundation

/// Public bridge for executable targets that host EditorUI views. SwiftPM's
/// generated Bundle.module accessor is intentionally internal to its target.
public enum EditorUIResources {
    public static func image(named name: String) -> NSImage? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "svg") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }
}
