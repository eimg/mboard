import XCTest
@testable import MBoardCore

final class TranslationModelTests: XCTestCase {
    func testVerifiedPrivatePackMigratesOnceAndRemovalKeepsMappedFilesReadable() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let model = TranslationModel(root: base.appendingPathComponent("shared"))
        func staging(_ key: String) throws -> URL {
            let dir = base.appendingPathComponent(key)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for asset in TranslationModel.assets {
                let url = dir.appendingPathComponent(asset.name)
                try Data([1]).write(to: url)
                let handle = try FileHandle(forWritingTo: url)
                try handle.truncate(atOffset: UInt64(asset.bytes))
                try handle.close()
            }
            return dir
        }
        let first = try staging("MSpeech")
        XCTAssertThrowsError(try model.publish(from: first))
        XCTAssertFalse(model.installed)
        try Data([7]).write(to: first.appendingPathComponent("model.safetensors.resume"))
        try Data().write(to: first.appendingPathComponent("ready"))
        try model.publish(from: first)
        XCTAssertTrue(model.installed)
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: model.directory.path)),
                       ["model.safetensors", "tokenizer.model", "ready"])
        XCTAssertFalse(fm.fileExists(atPath: first.path))
        let alias = base.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: model.root)
        XCTAssertThrowsError(try model.publish(from: alias.appendingPathComponent(TranslationModel.revision)))
        XCTAssertTrue(model.installed)
        let other = try staging("MBoard")
        try Data().write(to: other.appendingPathComponent("ready"))
        let url = model.directory.appendingPathComponent("tokenizer.model")
        let bytes = try Data(contentsOf: url, options: .alwaysMapped)
        let inode = try fm.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber
        try model.publish(from: other)
        XCTAssertEqual(try fm.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber, inode)
        XCTAssertFalse(fm.fileExists(atPath: other.path))
        try model.remove()
        XCTAssertFalse(model.installed)
        XCTAssertEqual(bytes.first, 1)
        let broken = try staging("partial")
        try Data().write(to: broken.appendingPathComponent("ready"))
        try Data().write(to: broken.appendingPathComponent("model.safetensors"))
        XCTAssertThrowsError(try model.publish(from: broken))
        XCTAssertTrue(fm.fileExists(atPath: broken.path))
    }

    func testBusyPublisherProtectsInstalledModelAndPrivateDownload() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let model = TranslationModel(root: base.appendingPathComponent("shared"))
        let source = base.appendingPathComponent("private")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        for asset in TranslationModel.assets {
            let file = source.appendingPathComponent(asset.name)
            try Data().write(to: file)
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: UInt64(asset.bytes))
            try handle.close()
        }
        try Data().write(to: source.appendingPathComponent("ready"))
        try model.publish(from: source)
        try fm.copyItem(at: model.directory, to: source)
        let copy = model.root.appendingPathComponent(".publishing-" + TranslationModel.revision)
        let other = model.root.appendingPathComponent(".publishing-other")
        try fm.createDirectory(at: copy, withIntermediateDirectories: false)
        let weights = copy.appendingPathComponent("model.safetensors")
        try Data([7]).write(to: weights)
        try Data([8]).write(to: other)
        let lock = try FileHandle(forWritingTo: model.root.appendingPathComponent(".lock"))
        defer { try? lock.close() }
        XCTAssertEqual(flock(lock.fileDescriptor, LOCK_EX | LOCK_NB), 0)
        XCTAssertThrowsError(try model.remove())
        XCTAssertThrowsError(try model.publish(from: source))
        await model.reclaimInterruptedCopy()
        XCTAssertEqual(try Data(contentsOf: weights), Data([7]))
        XCTAssertEqual(flock(lock.fileDescriptor, LOCK_UN), 0)
        await model.reclaimInterruptedCopy()
        XCTAssertFalse(fm.fileExists(atPath: copy.path))
        XCTAssertEqual(try Data(contentsOf: other), Data([8]))
        XCTAssertTrue(model.installed)
        XCTAssertTrue(TranslationModel.complete(source))
    }
}
