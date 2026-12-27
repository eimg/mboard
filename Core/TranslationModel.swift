import Foundation

/// The two apps publish complete, verified packs. The keyboard only reads them.
struct TranslationModel {
    static let revision = "a54829110fb5e663fadd427c13270fde8636060c"
    static let assets: [(name: String, bytes: Int64, sha256: String)] = [
        ("tokenizer.model", 2_210_735, "abb0486c9edaaf32ee5b10074db0077263407d1fe4006c74ad2c6261285b6403"),
        ("model.safetensors", 421_812_880, "b5792cccff854efe02b92ee77817de84786ddcadb022a26bdfe9ee6c594a2349")
    ]
    static let size = assets.reduce(Int64(0)) { $0 + $1.bytes }
    let root: URL
    var directory: URL { root.appendingPathComponent(Self.revision, isDirectory: true) }

    #if os(iOS)
    static var shared: Self? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: DictationBridge.group).map {
            Self(root: $0.appendingPathComponent("Library/Application Support/Translation/English", isDirectory: true))
        }
    }
    #endif

    var installed: Bool { Self.complete(directory) }

    static func complete(_ folder: URL) -> Bool {
        let fm = FileManager.default
        let marker = try? fm.attributesOfItem(atPath: folder.appendingPathComponent("ready").path)
        return marker?[.type] as? FileAttributeType == .typeRegular && assets.allSatisfy { asset in
            let attributes = try? fm.attributesOfItem(atPath: folder.appendingPathComponent(asset.name).path)
            return attributes?[.type] as? FileAttributeType == .typeRegular
                && (attributes?[.size] as? NSNumber)?.int64Value == asset.bytes
        }
    }

    // Never change the contents of a file that a running translator may have mapped.
    // Only the two apps write here. Keep the lock outside the replaceable revision.
    private func coordinated(_ work: () throws -> Void) throws {
        let fm = FileManager.default
        var folder = root
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let fd = open(folder.appendingPathComponent(".lock").path, O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { throw POSIXError(.EACCES) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw POSIXError(.EBUSY) }
        try work()
    }

    private var publishingDirectory: URL { root.appendingPathComponent(".publishing-" + Self.revision) }

    // A crashed copy can consume the space needed to reach publish() again.
    // The other app may still be copying, so use the same nonblocking lock.
    func reclaimInterruptedCopy() async {
        let temp = publishingDirectory
        guard FileManager.default.fileExists(atPath: temp.path) else { return }
        try? coordinated { try FileManager.default.removeItem(at: temp) }
    }

    /// Accept only previously verified private downloads. Keep the original on failure.
    func publish(from source: URL) throws {
        guard Self.complete(source), source.resolvingSymlinksInPath().path != directory.resolvingSymlinksInPath().path else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let fm = FileManager.default
        try coordinated {
            // Only a crashed publisher can leave this path while we own the lock.
            let temp = publishingDirectory
            if fm.fileExists(atPath: temp.path) { try fm.removeItem(at: temp) }
            guard !installed else { return }
            if fm.fileExists(atPath: directory.path) { try fm.removeItem(at: directory) }
            // A resumed MSpeech download can leave URLSession metadata in its
            // private folder. Only publish the two verified assets and marker.
            let names = Self.assets.map(\.name) + ["ready"]
            let contents = try fm.contentsOfDirectory(atPath: source.path)
            if Set(contents) == Set(names), rename(source.path, directory.path) == 0 { return }
            try fm.createDirectory(at: temp, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: temp) }
            for name in names {
                try fm.copyItem(at: source.appendingPathComponent(name), to: temp.appendingPathComponent(name))
            }
            guard Self.complete(temp) else { throw CocoaError(.fileReadCorruptFile) }
            try fm.moveItem(at: temp, to: directory)
        }
        if installed, fm.fileExists(atPath: source.path) { try? fm.removeItem(at: source) }
    }

    func remove() throws {
        try coordinated {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
        }
    }
}
