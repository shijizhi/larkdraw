import Foundation
import Testing

/// Optional, privately supplied interoperability samples are never CI fixtures.
enum ExternalSketchFixtures {
    static var enabled: Bool {
        ProcessInfo.processInfo.environment["LARKDRAW_SKETCH_FIXTURES"] != nil
    }

    static func url(_ relativePath: String) throws -> URL {
        let directory = try #require(ProcessInfo.processInfo.environment["LARKDRAW_SKETCH_FIXTURES"])
        let root = URL(fileURLWithPath: directory, isDirectory: true).standardizedFileURL
        let url = root.appendingPathComponent(relativePath).standardizedFileURL
        try #require(url.path.hasPrefix(root.path + "/"), "Fixture must be inside the supplied directory")
        try #require(FileManager.default.fileExists(atPath: url.path), "Missing opted-in external Sketch fixture: \(relativePath)")
        return url
    }
}
