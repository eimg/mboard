import CryptoKit
import XCTest
@testable import MBoardCore

@available(macOS 12, *)
final class ReadingVoiceTests: XCTestCase {
    func testOnlyVerifiedRangesPublishAndBadDataLeavesInstalledVoiceIntact() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // A raw DEFLATE stream for {} surrounded by bytes the installer must skip.
        let data = Data([0xff, 0xab, 0xae, 0x05, 0, 0xff])
        let archive = root.appendingPathComponent("sample.zip")
        try data.write(to: archive)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        func pack(_ size: Int) -> VoicePack {
            VoicePack(id: .shoon, bytes: Int64(data.count), sha256: hash,
                      files: [.init(name: "voice.json", offset: 1, compressed: 4, size: size)])
        }
        let valid = pack(2)
        let interrupted = valid.stagingFolder(in: root)
        try FileManager.default.createDirectory(at: interrupted, withIntermediateDirectories: true)
        try data.write(to: interrupted.appendingPathComponent("incomplete.bin"))
        try valid.install(archive: archive, in: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: interrupted.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: valid.folder(in: root).path), ["voice.json"])
        try FileManager.default.removeItem(at: valid.folder(in: root))
        XCTAssertThrowsError(try pack(3).install(archive: archive, in: root))
        XCTAssertFalse(valid.ready(in: root))
        try valid.install(archive: archive, in: root)
        XCTAssertTrue(valid.ready(in: root))
        try Data(repeating: 0, count: data.count).write(to: archive)
        XCTAssertThrowsError(try valid.install(archive: archive, in: root))
        XCTAssertEqual(try Data(contentsOf: valid.folder(in: root).appendingPathComponent("voice.json")), Data("{}".utf8))
    }

    func testMigratesOnlyCompletePacksAndPreservesBusyStaging() throws {
        let fm = FileManager.default
        let old = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: old) }
        let shared = old.appendingPathComponent("shared")
        let pack = VoicePack(id: .shoon, bytes: 1, sha256: "",
                             files: [.init(name: "voice.json", offset: 0, compressed: 1, size: 2)])
        try fm.createDirectory(at: pack.folder(in: old), withIntermediateDirectories: true)
        let metadata = pack.folder(in: old).appendingPathComponent("voice.json")
        try Data().write(to: metadata)
        try pack.migrate(from: old, to: shared)
        XCTAssertFalse(pack.ready(in: shared))
        try Data("{}".utf8).write(to: metadata)
        try pack.migrate(from: old, to: old)
        XCTAssertTrue(pack.ready(in: old))
        let unrelated = pack.folder(in: old).appendingPathComponent("other")
        try Data().write(to: unrelated)
        try pack.migrate(from: old, to: shared)
        XCTAssertFalse(pack.ready(in: shared))
        try fm.removeItem(at: unrelated)
        try pack.coordinated(in: shared) {
            try fm.createDirectory(at: pack.stagingFolder(in: shared), withIntermediateDirectories: true)
            pack.cleanStaging(in: shared)
            XCTAssertTrue(fm.fileExists(atPath: pack.stagingFolder(in: shared).path))
            XCTAssertThrowsError(try pack.migrate(from: old, to: shared))
        }
        XCTAssertTrue(pack.ready(in: old))
        try pack.migrate(from: old, to: shared)
        XCTAssertTrue(pack.ready(in: shared))
        XCTAssertFalse(pack.ready(in: old))
    }

    func testRemovalClearsBothCopiesAfterInterruptedMigrationAndPreservesOtherFiles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let old = root.appendingPathComponent("preferences")
        let shared = root.appendingPathComponent("shared")
        let pack = VoicePack(id: .shoon, bytes: 1, sha256: "",
                             files: [.init(name: "voice.json", offset: 0, compressed: 1, size: 2)])
        for location in [old, shared] {
            let folder = pack.folder(in: location)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: folder.appendingPathComponent("voice.json"))
        }
        let other = pack.folder(in: old).appendingPathComponent("other")
        try Data("keep".utf8).write(to: other)
        try pack.coordinated(in: shared) {
            XCTAssertThrowsError(try pack.remove(in: shared, legacy: old))
            XCTAssertTrue(pack.ready(in: old))
            XCTAssertTrue(pack.ready(in: shared))
        }
        try pack.remove(in: shared, legacy: old)
        XCTAssertFalse(pack.ready(in: old))
        XCTAssertFalse(fm.fileExists(atPath: pack.folder(in: shared).path))
        XCTAssertEqual(try Data(contentsOf: other), Data("keep".utf8))
        try pack.migrate(from: old, to: shared)
        XCTAssertFalse(pack.ready(in: shared))
    }

    func testCatalogAndVerifiedInstallation() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let library = repo.appendingPathComponent("android/app/src/main/assets/voices")
        let packs = try JSONDecoder().decode([VoicePack].self, from: Data(contentsOf: library.appendingPathComponent("catalog.json")))
        XCTAssertEqual(packs.map(\.id), ReadingVoice.allCases)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for voice in ReadingVoice.allCases {
            XCTAssertTrue(fm.fileExists(atPath: library.appendingPathComponent(voice.rawValue + ".m4a").path))
        }
        let cache = KeyboardVoiceCache(root: root.appendingPathComponent("keyboard"),
                                       plans: repo.appendingPathComponent("Scripts/voices/plans"))
        for pack in packs {
            XCTAssertEqual(try cache.hashes(for: pack.id).count, 2)
            XCTAssertTrue(fm.fileExists(atPath: cache.plans.appendingPathComponent(pack.id.id + ".plan").path))
            XCTAssertEqual(Set(pack.files.map(\.name)), ["voice.json", "encoder.bin", "encoder.onnx", "decoder.bin", "decoder.onnx"])
            XCTAssertFalse(pack.ready(in: root))
            let archive = repo.appendingPathComponent("releases/voices-v1/" + pack.source.lastPathComponent)
            if ProcessInfo.processInfo.environment["MBOARD_TEST_RELEASE_PACKS"] == "1" {
                try pack.install(archive: archive, in: root)
                XCTAssertTrue(pack.ready(in: root))
                if pack.id == .htetMyat {
                    // An interrupted conversion and a damaged download must
                    // never leave a partially published keyboard model.
                    let staging = cache.root.appendingPathComponent(".preparing")
                    try fm.createDirectory(at: staging, withIntermediateDirectories: true)
                    try Data([1]).write(to: staging.appendingPathComponent("encoder.ort"))
                    let source = pack.folder(in: root)
                    let decoder = source.appendingPathComponent("decoder.bin")
                    let backup = root.appendingPathComponent("decoder-backup")
                    try fm.moveItem(at: decoder, to: backup)
                    XCTAssertThrowsError(try cache.prepare(pack.id, from: source))
                    XCTAssertTrue(try fm.contentsOfDirectory(atPath: cache.root.path).isEmpty)
                    try fm.moveItem(at: backup, to: decoder)
                }
                try cache.prepare(pack.id, from: pack.folder(in: root))
                XCTAssertTrue(cache.hasFiles(for: pack.folder(in: root)))
                let expanded = try cache.directory(for: pack.id)
                XCTAssertEqual(try fm.contentsOfDirectory(atPath: cache.root.path), [expanded.lastPathComponent])
                XCTAssertEqual(try fm.contentsOfDirectory(atPath: expanded.path).sorted(), ["decoder.ort", "encoder.ort"])
                let metadata = pack.folder(in: root).appendingPathComponent("voice.json")
                XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(contentsOf: metadata)))
                try fm.removeItem(at: metadata)
                XCTAssertFalse(pack.ready(in: root))
            }
        }
        if fm.fileExists(atPath: cache.root.path) {
            try cache.prepare(nil, from: nil)
            XCTAssertTrue(try fm.contentsOfDirectory(atPath: cache.root.path).isEmpty)
        }
    }
}
