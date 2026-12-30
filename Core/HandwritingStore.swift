import Foundation

/// ML Kit Digital Ink 8.0 has neither a local-model initializer nor an App Group
/// setting. Let the app's SDK own its entire cache in the group. The extension
/// references only the completed pack and uses its own scratch and lock files.
/// This layout is specific to the pinned SDK. Never parse or redistribute a model.
struct HandwritingStore: Sendable {
    let group: URL
    let support: URL
    let bundleID: String

    private let sdk = "com.google.mlkit.vision.digitalinkrecognition"
    private var files: FileManager { .default }
    private var shared: URL { group.appendingPathComponent("Library/Application Support/Handwriting-v1") }
    private var owner: URL { shared.appendingPathComponent("Manager") }
    private var download: URL { owner.appendingPathComponent("Download") }
    private var local: URL { support.appendingPathComponent(sdk) }
    private var ready: URL { shared.appendingPathComponent("ready") }

    enum Failure: Error { case unavailable, incompatible }

    var hasSetup: Bool { files.fileExists(atPath: owner.path) }

    // Sandbox root URLs can change across upgrades. Replace only our links,
    // never remove an actual directory or an unrecognized SDK cache.
    private func link(_ path: URL, to destination: URL) throws {
        if let old = try? files.destinationOfSymbolicLink(atPath: path.path) {
            if old == destination.path { return }
            try files.removeItem(at: path)
        }
        try files.createSymbolicLink(at: path, withDestinationURL: destination)
    }

    func prepareApp() throws {
        try files.createDirectory(at: support, withIntermediateDirectories: true)
        try files.createDirectory(at: owner, withIntermediateDirectories: true)
        var folder = shared
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
        try link(local, to: owner)
    }

    private func prefix(_ identifier: String) -> String {
        identifier + ".com.google.mlkit.mdd.cellular." + sdk + ".my."
    }

    private func metadata(_ identifier: String) throws -> URL {
        let dir = download.appendingPathComponent("FileGroupMetadata")
        let start = prefix(identifier)
        let matches = try files.contentsOfDirectory(atPath: dir.path).filter {
            $0.hasPrefix(start) && $0.count > start.count && $0.dropFirst(start.count).allSatisfy(\.isNumber)
        }
        guard matches.count == 1, let name = matches.first else { throw Failure.incompatible }
        return dir.appendingPathComponent(name)
    }

    /// Publish only after ModelManager verifies the download. A new token revokes
    /// old candidate taps even if the user removes and reinstalls the same pack.
    func publish() throws {
        let file = try metadata(bundleID)
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              try !files.contentsOfDirectory(atPath: download.appendingPathComponent("FileData").path).isEmpty
        else { throw Failure.incompatible }
        if token == nil { try Data(UUID().uuidString.utf8).write(to: ready, options: .atomic) }
    }

    var token: UUID? {
        guard let data = try? Data(contentsOf: ready), data.count == 36 else { return nil }
        return UUID(uuidString: String(decoding: data, as: UTF8.self))
    }

    func revoke() throws {
        if files.fileExists(atPath: ready.path) { try files.removeItem(at: ready) }
    }

    func prepareKeyboard(appID: String) throws -> UUID {
        guard let installed = token else { throw Failure.unavailable }
        let original = try metadata(appID)
        let cache = local.appendingPathComponent("Download")
        let dir = cache.appendingPathComponent("FileGroupMetadata")
        try files.createDirectory(at: dir, withIntermediateDirectories: true)
        try link(cache.appendingPathComponent("FileData"), to: download.appendingPathComponent("FileData"))
        let name = prefix(bundleID) + original.lastPathComponent.dropFirst(prefix(appID).count)
        for previous in try files.contentsOfDirectory(atPath: dir.path)
            where previous.hasPrefix(prefix(bundleID)) && previous != name {
            let path = dir.appendingPathComponent(previous)
            if (try? files.destinationOfSymbolicLink(atPath: path.path)) != nil {
                try files.removeItem(at: path)
            }
        }
        try link(dir.appendingPathComponent(name), to: original)
        guard installed == token else { throw Failure.unavailable }
        return installed
    }
}
