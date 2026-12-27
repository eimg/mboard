import Compression
import CryptoKit
import Foundation

/// The app is the only writer. Plans come from the signed bundle. No graph,
/// operator, file name or instruction is parsed from a downloaded ONNX file.
@available(macOS 12, *)
struct KeyboardVoiceCache: Sendable {
    let root: URL
    let plans: URL
    private var fm: FileManager { .default }
    private var invalid: URLError { URLError(.cannotDecodeContentData) }

    func hashes(for voice: ReadingVoice) throws -> [String] {
        let data = try Data(contentsOf: plans.appendingPathComponent("manifest.json"))
        let manifest = try JSONDecoder().decode([String: [String]].self, from: data)
        guard let hashes = manifest[voice.id], hashes.count == 2 else { throw invalid }
        return hashes
    }

    func directory(for voice: ReadingVoice) throws -> URL {
        let revision = try hashes(for: voice).map { $0.prefix(16) }.joined()
        return root.appendingPathComponent(voice.id + "-" + revision, isDirectory: true)
    }

    #if os(iOS)
    static let supported: Bool = {
        #if arch(arm64)
        var enabled: Int32 = 0
        var size = MemoryLayout.size(ofValue: enabled)
        return sysctlbyname("hw.optional.arm.FEAT_DotProd", &enabled, &size, nil, 0) == 0 && enabled != 0
        #else
        return false
        #endif
    }()

    static var current: Self? {
        guard supported, let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: DictationBridge.group),
              let assets = Bundle.keyboardResources.url(forResource: "nara", withExtension: nil) else { return nil }
        return Self(root: group.appendingPathComponent("Library/Caches/MBoardKeyboardVoice", isDirectory: true),
                    plans: assets.appendingPathComponent("plans"))
    }
    #endif

    // The system can purge either file. This is only a readiness check.
    // The renderer verifies both mapped files before using them.
    func hasFiles(for folder: URL) -> Bool {
        guard let voice = ReadingVoice(rawValue: folder.lastPathComponent),
              let directory = try? directory(for: voice) else { return false }
        return ["encoder.ort", "decoder.ort"].allSatisfy {
            fm.isReadableFile(atPath: directory.appendingPathComponent($0).path)
        }
    }

    #if !KEYBOARD_NATIVE
    struct FileStamp: Equatable {
        let path: String
        let modified: Date
        let size: Int
    }

    // Avoid paging in both models every time MBoard returns to the foreground.
    // The extension still verifies the exact mapped bytes before loading ORT.
    func stamp(for voice: ReadingVoice) throws -> [FileStamp] {
        let folder = try directory(for: voice)
        return try ["encoder.ort", "decoder.ort"].map { name in
            let url = folder.appendingPathComponent(name)
            let info = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            guard let modified = info.contentModificationDate, let size = info.fileSize else { throw invalid }
            return FileStamp(path: url.path, modified: modified, size: size)
        }
    }

    // A serial worker owns this directory. Retire the old voice first so the
    // disk budget is one expanded voice even when changing speakers.
    func prepare(_ voice: ReadingVoice?, from source: URL?) throws {
        let destination = try voice.map { try directory(for: $0) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for item in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            if item.lastPathComponent != destination?.lastPathComponent { try fm.removeItem(at: item) }
        }
        guard let voice, let destination else { return }
        guard let source else { throw invalid }
        let hashes = try hashes(for: voice)
        let files = ["encoder", "decoder"]
        if fm.fileExists(atPath: destination.path) {
            if try files.enumerated().allSatisfy({ i, part in
                try Self.matches(destination.appendingPathComponent(part + ".ort"), hashes[i])
            }) { return }
            try fm.removeItem(at: destination)
        }
        let staging = root.appendingPathComponent(".preparing", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let metadata = try Data(contentsOf: source.appendingPathComponent("voice.json"))
        struct Voice: Decodable { let styles: [[Float]] }
        let styles = try JSONDecoder().decode(Voice.self, from: metadata).styles
        guard (7...8).contains(styles.count), styles.allSatisfy({ $0.count == 256 }) else { throw invalid }
        let packed = try Data(contentsOf: plans.appendingPathComponent(voice.id + ".plan"))
        var plan = try Plan(packed)
        for (i, part) in files.enumerated() {
            let output = staging.appendingPathComponent(part + ".ort")
            try plan.write(part, from: source, to: output, styles: styles)
            guard try Self.matches(output, hashes[i]) else { throw invalid }
        }
        try Task.checkCancellation()
        guard plan.offset == plan.data.count else { throw invalid }
        try fm.moveItem(at: staging, to: destination)
    }

    private static func matches(_ url: URL, _ hash: String) throws -> Bool {
        guard let bytes = try? Data(contentsOf: url, options: .alwaysMapped) else { return false }
        try Task.checkCancellation()
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == hash
    }

    private struct Plan {
        let data: Data
        var offset = 0
        let invalid = URLError(.cannotDecodeContentData)

        init(_ input: Data) throws {
            var result = Data()
            let filter = try OutputFilter(.decompress, using: .zlib) { chunk in
                if let chunk { result.append(chunk) }
            }
            try filter.write(input)
            try filter.finalize()
            data = result
        }

        mutating func number() throws -> Int {
            guard offset + 4 <= data.count else { throw invalid }
            defer { offset += 4 }
            return data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
        }

        mutating func write(_ part: String, from source: URL, to url: URL, styles: [[Float]]) throws {
            let bin = try Data(contentsOf: source.appendingPathComponent(part + ".bin"), options: .alwaysMapped)
            let graph = try Data(contentsOf: source.appendingPathComponent(part + ".onnx"), options: .alwaysMapped)
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw invalid }
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            // Each record emits a literal span followed by a mapped tensor.
            while true {
                try Task.checkCancellation()
                let literal = try number()
                let end = offset + literal
                guard end <= data.count else { throw invalid }
                try file.write(contentsOf: data[offset..<end])
                offset = end
                let size = try number()
                if size == 0 { break }
                let op = try number(), a = try number(), b = try number(), c = try number(), d = try number()
                guard size <= 64 << 20 else { throw invalid }
                func slice(_ start: Int, _ count: Int) throws -> Data {
                    let bytes = start < bin.count ? bin : graph
                    let pos = start < bin.count ? start : start - bin.count
                    guard pos + count <= bytes.count else { throw URLError(.cannotDecodeContentData) }
                    return bytes[pos..<(pos + count)]
                }
                switch op {
                case 1:
                    try file.write(contentsOf: slice(a, size))
                case 2, 4:
                    let elements = op == 2 ? size / 4 : size / (4 * styles.count) * 128
                    guard elements % 64 == 0, elements <= 16 << 20 else { throw invalid }
                    let q = try slice(a, elements / 2), scales = try slice(b, elements / 16)
                    let weights = Self.expand(q, scales, elements)
                    if op == 2 {
                        try weights.withUnsafeBytes { try file.write(contentsOf: $0) }
                    } else {
                        guard d == 0 || d == 128, elements % 128 == 0 else { throw invalid }
                        let bias = try slice(c, elements / 32)
                        let table = Self.project(weights, bias, styles, d)
                        try table.withUnsafeBytes { try file.write(contentsOf: $0) }
                    }
                case 3:
                    guard (b == 128 || b == 256), [3, 7, 11].contains(c), size == b*b*c else { throw invalid }
                    let packed = Self.tile(try slice(a, size), channels: b, width: c)
                    try file.write(contentsOf: packed)
                default: throw invalid
                }
            }
            try file.synchronize()
        }

        // The first signed nibble is low. Each 64-element group shares a scale.
        static func expand(_ source: Data, _ scales: Data, _ count: Int) -> [Float] {
            var output = [Float](repeating: 0, count: count)
            source.withUnsafeBytes { (q: UnsafeRawBufferPointer) in
                scales.withUnsafeBytes { scale in
                    for i in 0..<(count / 64) {
                        let f = scale.loadUnaligned(fromByteOffset: i * 4, as: Float.self)
                        for j in 0..<32 {
                            let v = Int8(bitPattern: q[i*32+j])
                            output[i*64+j*2] = Float((v << 4) >> 4) * f
                            output[i*64+j*2+1] = Float(v >> 4) * f
                        }
                    }
                }
            }
            return output
        }

        static func project(_ weights: [Float], _ bias: Data, _ styles: [[Float]], _ half: Int) -> [Float] {
            var table = [Float]()
            bias.withUnsafeBytes { b in
                for style in styles {
                    for i in 0..<(weights.count / 128) {
                        var sum: Float = 0
                        for j in 0..<128 { sum += weights[i*128+j] * style[half+j] }
                        table.append(sum + b.loadUnaligned(fromByteOffset: i*4, as: Float.self))
                    }
                }
            }
            return table
        }

        // [output, input, tap] -> [output/8, tap, input/4, 8, 4].
        static func tile(_ source: Data, channels: Int, width: Int) -> Data {
            var packed = Data(count: source.count)
            packed.withUnsafeMutableBytes { (dest: UnsafeMutableRawBufferPointer) in
                source.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                    var pos = 0
                    for out in stride(from: 0, to: channels, by: 8) {
                        for tap in 0..<width {
                            for input in stride(from: 0, to: channels, by: 4) {
                                for row in out..<(out + 8) {
                                    for lane in input..<(input + 4) {
                                        dest[pos] = src[(row*channels+lane)*width + tap]
                                        pos += 1
                                    }
                                }
                            }
                        }
                    }
                }
            }
            return packed
        }
    }
    #endif
}
