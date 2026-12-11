import CryptoKit
import Foundation

/// Only the containing app downloads files. Keep a revision-specific prefix
/// in its private cache and verify the entire file before publication.
@available(macOS 12, *)
enum TranslationTransfer {
    static func size(_ url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    static func fetch(from source: URL, to file: URL, bytes: Int64, sha256: String,
                      configuration: URLSessionConfiguration = .ephemeral,
                      progress: @escaping @Sendable (Int64) -> Void) async throws {
        try Task.checkCancellation()
        let offset = size(file)
        if offset != bytes {
            var request = URLRequest(url: source)
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            if offset > 0 && offset < bytes { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
            let writer = Writer(file: file, bytes: bytes, offset: offset, progress: progress)
            let session = URLSession(configuration: configuration, delegate: writer, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            let transfer = session.dataTask(with: request)
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    writer.start(transfer, continuation: continuation)
                }
            } onCancel: {
                writer.cancel(transfer)
            }
        }
        try Task.checkCancellation()
        guard size(file) == bytes else { throw URLError(.networkConnectionLost) }
        progress(bytes)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var digest = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            digest.update(data: chunk)
        }
        guard digest.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else {
            try FileManager.default.removeItem(at: file)
            throw URLError(.cannotDecodeContentData)
        }
    }

    // After start, only URLSession's serial delegate queue touches the writer.
    // Complete cancellation after closing the file so a retry cannot overlap.
    private final class Writer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let file: URL
        let bytes: Int64
        let progress: @Sendable (Int64) -> Void
        var written: Int64
        var handle: FileHandle?
        var failure: Error?
        var continuation: CheckedContinuation<Void, Error>?
        private let startup = NSLock()
        private var started = false
        private var cancelled = false

        init(file: URL, bytes: Int64, offset: Int64, progress: @escaping @Sendable (Int64) -> Void) {
            self.file = file
            self.bytes = bytes
            self.written = offset
            self.progress = progress
        }

        func start(_ task: URLSessionDataTask, continuation: CheckedContinuation<Void, Error>) {
            startup.lock()
            defer { startup.unlock() }
            self.continuation = continuation
            started = true
            if cancelled { task.cancel() } else { task.resume() }
        }

        func cancel(_ task: URLSessionDataTask) {
            // Cancellation can arrive before the continuation is registered.
            startup.lock()
            defer { startup.unlock() }
            cancelled = true
            if started { task.cancel() }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            do {
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                switch http.statusCode {
                case 200: written = 0 // The server ignored Range. Replace the partial file.
                case 206:
                    guard http.value(forHTTPHeaderField: "Content-Range") == "bytes \(written)-\(bytes - 1)/\(bytes)"
                    else { throw URLError(.badServerResponse) }
                case 416:
                    try? FileManager.default.removeItem(at: file)
                    throw URLError(.badServerResponse)
                default: throw URLError(.badServerResponse)
                }
                guard response.expectedContentLength < 0 || response.expectedContentLength == bytes - written
                else { throw URLError(.badServerResponse) }
                if written == 0 { FileManager.default.createFile(atPath: file.path, contents: nil) }
                let output = try FileHandle(forWritingTo: file)
                handle = output
                if written == 0 { try output.truncate(atOffset: 0) }
                guard try output.seekToEnd() == UInt64(written) else { throw URLError(.cannotWriteToFile) }
                progress(written)
                completionHandler(.allow)
            } catch {
                failure = error
                completionHandler(.cancel)
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard let handle, failure == nil else { return }
            do {
                let next = written + Int64(data.count)
                guard next <= bytes else { throw URLError(.dataLengthExceedsMaximum) }
                try handle.write(contentsOf: data)
                if next / 262144 != written / 262144 { progress(next) }
                written = next
            } catch {
                failure = error
                dataTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            do {
                try handle?.close()
                if let problem = failure ?? error { throw problem }
                continuation?.resume()
            } catch { continuation?.resume(throwing: error) }
            continuation = nil
        }
    }
}
