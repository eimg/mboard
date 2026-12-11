import XCTest
import CryptoKit
@testable import MBoardCore

private final class PackProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let mode = url.lastPathComponent
        let prefix = mode == "pause" || mode == "resume" ? String(repeating: "a", count: 262144) : "abc"
        let ranged = request.value(forHTTPHeaderField: "Range") == "bytes=\(prefix.count)-"
        let response: HTTPURLResponse
        let body: String
        if mode == "full" || mode == "pause" {
            response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/octet-stream", "Content-Length": "\(prefix.count + 3)"])!
            body = mode == "pause" ? prefix : "abcdef"
        } else {
            XCTAssertTrue(ranged)
            let range = mode == "wrong" ? "bytes 2-4/6" : "bytes \(prefix.count)-\(prefix.count + 2)/\(prefix.count + 3)"
            response = HTTPURLResponse(url: url, statusCode: 206, httpVersion: nil,
                                       headerFields: ["Content-Range": range])!
            body = mode == "corrupt" ? "xyz" : "def"
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        if mode != "pause" { client?.urlProtocolDidFinishLoading(self) }
    }
}

@available(macOS 12, *)
final class TranslationTransferTests: XCTestCase {
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func tearDown() { try? FileManager.default.removeItem(at: file) }

    private func fetch(_ mode: String) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PackProtocol.self]
        let expected = mode == "pause" || mode == "resume" ? String(repeating: "a", count: 262144) + "def" : "abcdef"
        let checksum = SHA256.hash(data: Data(expected.utf8)).map { String(format: "%02x", $0) }.joined()
        try await TranslationTransfer.fetch(from: URL(string: "https://example.invalid/" + mode)!,
            to: file, bytes: Int64(expected.count), sha256: checksum,
            configuration: config, progress: { _ in })
    }

    func testPauseAndResumeWithVerifiedPrefix() async throws {
        let transfer = Task { try await fetch("pause") }
        for _ in 0..<100 where TranslationTransfer.size(file) != 262144 {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        transfer.cancel()
        do { try await transfer.value; XCTFail("Pause must stop the download") } catch {}
        let prefix = String(repeating: "a", count: 262144)
        XCTAssertEqual(try Data(contentsOf: file), Data(prefix.utf8))
        try await fetch("resume")
        XCTAssertEqual(try Data(contentsOf: file), Data((prefix + "def").utf8))
    }

    func testIgnoredRangeRestartsAndBadRangeNeverAppends() async throws {
        try Data("bad".utf8).write(to: file)
        do { try await fetch("wrong"); XCTFail("Wrong offset must fail") } catch {}
        XCTAssertEqual(try Data(contentsOf: file), Data("bad".utf8))
        try await fetch("full")
        XCTAssertEqual(try Data(contentsOf: file), Data("abcdef".utf8))
    }

    func testFailedChecksumDiscardsUntrustedBytes() async throws {
        try Data("abc".utf8).write(to: file)
        do { try await fetch("corrupt"); XCTFail("Corrupted pack must fail") } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
