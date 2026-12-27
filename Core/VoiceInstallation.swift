import Compression
import CryptoKit
import Foundation

@available(macOS 12, *)
extension VoicePack {
    // Both apps can publish, recover or remove the same voice. Readers only
    // see complete folders. Never let one app delete another's live staging.
    func coordinated(in root: URL, _ work: () throws -> Void) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fd = open(root.appendingPathComponent("." + id.rawValue + ".lock").path, O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { throw POSIXError(.EACCES) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw POSIXError(.EBUSY) }
        try work()
    }

    func cleanStaging(in root: URL) {
        let staging = stagingFolder(in: root)
        guard FileManager.default.fileExists(atPath: staging.path) else { return }
        try? coordinated(in: root) { try FileManager.default.removeItem(at: staging) }
    }

    func stagingFolder(in root: URL) -> URL {
        root.appendingPathComponent("." + id.rawValue + ".installing", isDirectory: true)
    }

    /// Called off the main thread. Authenticate before decompression and publish
    /// all five files together. No scripts or paths from the archive are used.
    func install(archive: URL, in root: URL) throws {
        let input = try FileHandle(forReadingFrom: archive)
        defer { try? input.close() }
        let invalid = URLError(.cannotDecodeContentData)
        guard try input.seekToEnd() == UInt64(bytes) else { throw invalid }
        try input.seek(toOffset: 0)
        var digest = SHA256()
        while let data = try input.read(upToCount: 131072), !data.isEmpty {
            try Task.checkCancellation()
            digest.update(data: data)
        }
        guard digest.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else { throw invalid }

        try coordinated(in: root) {
            try extract(input, in: root)
        }
    }

    private func extract(_ input: FileHandle, in root: URL) throws {
        let invalid = URLError(.cannotDecodeContentData)
        let fm = FileManager.default
        var staging = stagingFolder(in: root)
        if fm.fileExists(atPath: staging.path) { try fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try staging.setResourceValues(flags)
        for part in files {
            try input.seek(toOffset: UInt64(part.offset))
            let path = staging.appendingPathComponent(part.name)
            guard fm.createFile(atPath: path.path, contents: nil) else { throw URLError(.cannotCreateFile) }
            let file = try FileHandle(forWritingTo: path)
            defer { try? file.close() }
            var size = 0
            let filter = try OutputFilter(.decompress, using: .zlib) { data in
                guard let data else { return }
                size += data.count
                guard size <= part.size else { throw invalid }
                try file.write(contentsOf: data)
            }
            var remaining = part.compressed
            while remaining > 0 {
                try Task.checkCancellation()
                guard let block = try input.read(upToCount: min(remaining, 131072)), !block.isEmpty else { throw invalid }
                remaining -= block.count
                try filter.write(block)
            }
            try filter.finalize()
            guard size == part.size else { throw invalid }
            try file.synchronize()
        }
        try Task.checkCancellation()
        if ready(in: root) { return }
        let destination = folder(in: root)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: staging, to: destination)
    }

    // Migration can leave two complete copies. Delete the fallback first so an
    // interruption cannot make a removed voice reappear on the next launch.
    func remove(in root: URL, legacy: URL?) throws {
        try coordinated(in: root) {
            for location in [legacy, root].compactMap({ $0 }) where ready(in: location) {
                let directory = folder(in: location)
                for part in files {
                    try FileManager.default.removeItem(at: directory.appendingPathComponent(part.name))
                }
                // Only remove an empty folder. Migration leaves unrelated files in place.
                _ = rmdir(directory.path)
            }
        }
    }

    // Earlier builds published verified voices beside keyboard preferences.
    // Move only a complete catalog entry. Retain the original on failure.
    func migrate(from old: URL, to root: URL) throws {
        guard old.standardizedFileURL != root.standardizedFileURL, ready(in: old) else { return }
        let fm = FileManager.default
        let source = folder(in: old)
        let expected = Set(files.map(\.name))
        guard try Set(fm.contentsOfDirectory(atPath: source.path)) == expected else { return }
        try coordinated(in: root) {
            let destination = folder(in: root)
            if !ready(in: root) {
                if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
                if rename(source.path, destination.path) == 0 { return }
                // Cross-container moves may need a copy. Publish only once complete.
                var staging = stagingFolder(in: root)
                if fm.fileExists(atPath: staging.path) { try fm.removeItem(at: staging) }
                try fm.copyItem(at: source, to: staging)
                defer { try? fm.removeItem(at: staging) }
                var flags = URLResourceValues()
                flags.isExcludedFromBackup = true
                try staging.setResourceValues(flags)
                try fm.moveItem(at: staging, to: destination)
            }
            if ready(in: root) { try fm.removeItem(at: source) }
        }
    }
}
