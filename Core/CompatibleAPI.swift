#if os(iOS)
import CryptoKit
import Foundation

/// A custom endpoint never goes into a signed MBoard request.
struct CompatibleAPI {
    static let name = "OpenAI Compatible"
    static let offline = "Offline (On Device)"
    static let sample = "မင်္ဂလာပါ။ ဒီနေ့ နေကောင်းလား။"
    enum Check: String { case untested, verified, incompatible }
    struct VoiceUnavailable: Error {}
    typealias Failure = ProConnection.Failure
    typealias Transport = (URLRequest) async throws -> (Int, Data)
    let profile: ProProfile
    private let store: UserDefaults?
    private let send: Transport

    init(_ profile: ProProfile, store: UserDefaults? = UserDefaults(suiteName: "group.com.eimg.mboard"),
         send: @escaping Transport = CompatibleAPI.fetch) {
        self.profile = profile
        self.store = store
        self.send = send
    }

    init(_ test: BYOKTest) {
        self.init(ProProfile(provider: test.provider, key: test.key, voice: "", writing: "",
                             providerPolicy: true, baseURL: test.baseURL))
    }

    static func endpoint(_ input: String) -> String? {
        var base = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.last == "/" { base.removeLast() }
        guard base.utf8.count <= 1024,
              base.range(of: #"^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~-]+)*$"#,
                         options: .regularExpression) != nil,
              let url = URL(string: base), let host = url.host, !host.isEmpty,
              (1...65535).contains(url.port ?? 443),
              !base.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        return base
    }

    private func marker(_ audio: Bool) -> String {
        // No raw key, endpoint, model ID or user content in shared preferences.
        let parts = [Self.name, profile.baseURL ?? "", profile.key, audio ? "voice" : "text",
                     audio ? profile.voice : profile.writing]
        return "compatible." + Data(SHA256.hash(data: Data(parts.joined(separator: "\0").utf8))).base64EncodedString()
    }

    func check(_ audio: Bool) -> Check {
        Check(rawValue: store?.string(forKey: marker(audio)) ?? "") ?? .untested
    }

    private func mark(_ audio: Bool, _ value: Check) {
        if check(audio) != value { store?.set(value.rawValue, forKey: marker(audio)) }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 60
        return URLSession(configuration: config, delegate: VoiceTransport(), delegateQueue: nil)
    }()

    private static func fetch(_ request: URLRequest) async throws -> (Int, Data) {
        #if DEBUG && targetEnvironment(simulator) && MBOARD_DICTATION_SAMPLE
        throw Failure.unavailable
        #else
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == request.url else { throw Failure.unavailable }
        let limit = request.httpMethod == "GET" ? 4_194_304 : 524_288
        guard response.expectedContentLength <= limit else { throw Failure.unavailable }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { bytes.task.cancel(); throw Failure.unavailable }
            data.append(byte)
        }
        return (http.statusCode, data)
        #endif
    }

    func validID(_ id: String) -> Bool {
        !id.contains(profile.key) && id.utf8.count <= 256 &&
            id.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9._/:+-]*\z"#, options: .regularExpression) != nil
    }

    var validCredentials: Bool {
        guard profile.provider == Self.name, profile.providerPolicy == true,
              let base = profile.baseURL, Self.endpoint(base) == base, !base.contains(profile.key),
              (1...512).contains(profile.key.utf8.count) else { return false }
        return profile.key.utf8.allSatisfy { (33...126).contains($0) }
    }

    var verifiedModels: Bool {
        validCredentials && validID(profile.writing) && check(false) == .verified &&
            (profile.voice == Self.offline || (validID(profile.voice) && check(true) == .verified))
    }

    private func request(_ path: String, body: Data? = nil, type: String = "application/json",
                         audio: Bool? = nil, current: () throws -> Void) async throws -> [String: Any] {
        guard validCredentials, let base = profile.baseURL, let url = URL(string: base + path)
        else { throw Failure.credential }
        var request = URLRequest(url: url, timeoutInterval: body == nil ? 15 : 60)
        request.setValue("Bearer " + profile.key, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue(type, forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        try Task.checkCancellation()
        try current()
        let (status, bytes) = try await send(request)
        try Task.checkCancellation()
        try current()
        let json = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any]
        switch status {
        case 200:
            guard let json else { throw Failure.unavailable }
            return json
        case 401: throw Failure.rejectedKey
        case 403: throw Failure.providerAccess
        case 402: throw Failure.providerQuota
        case 429:
            let error = json?["error"] as? [String: Any]
            if error?["code"] as? String == "insufficient_quota" || error?["type"] as? String == "insufficient_quota" {
                throw Failure.providerQuota
            }
            throw Failure.providerBusy
        case 400, 404, 405, 422:
            guard let audio else { throw Failure.catalog }
            let error = json?["error"] as? [String: Any]
            let code = error?["code"] as? String ?? ""
            // Generic 400/404 errors may reflect permissions, missing routes or bad parameters.
            if ["unsupported_model", "model_not_supported", "unsupported_model_for_endpoint",
                "model_not_supported_for_endpoint", "unsupported_endpoint"].contains(code) {
                mark(audio, .incompatible)
            }
            if audio && check(true) == .incompatible { throw VoiceUnavailable() }
            throw audio ? Failure.voiceRequest : Failure.textRequest
        default: throw Failure.unavailable
        }
    }

    func catalog(current: () throws -> Void = {}) async throws -> ProReply {
        let result = try await request("/models", current: current)
        guard let rows = result["data"] as? [[String: Any]] else { throw Failure.catalog }
        var voice = [String](), text = [String](), other = [String](), seen = Set<String>()
        for row in rows {
            guard let id = row["id"] as? String, validID(id), seen.insert(id).inserted else { continue }
            let outputs = row["output_modalities"] as? [Any] ?? []
            let mode = (row["model_info"] as? [String: Any])?["mode"] as? String ?? row["mode"] as? String
            let routes = row["supported_endpoints"] as? [String] ?? []
            let hasRoute = routes.contains("/v1/audio/transcriptions") || routes.contains("/audio/transcriptions")
            let speech = mode == "audio_transcription" || hasRoute || outputs.contains { value in
                (value as? String ?? (value as? [String: Any])?["type"] as? String) == "transcription"
            } || id.range(of: #"(?i)(^|[/_.:-])(whisper|transcribe|transcription|asr|stt)([/_.:-]|$)"#,
                          options: .regularExpression) != nil
            if speech { voice.append(id) }
            else if id.range(of: #"(?i)(^|[/_.:-])(embeddings?|rerank|tts|image|realtime|moderation)([/_.:-]|$)"#,
                             options: .regularExpression) != nil { other.append(id) }
            else { text.append(id) }
        }
        guard !seen.isEmpty else { throw Failure.noModels }
        let choices = ProReply.Catalog(provider: Self.name, voices: voice + [Self.offline] + text + other,
                                       writings: text + voice + other)
        return ProReply(provider: Self.name, catalog: choices, quota: try JSONDecoder().decode(ProQuota.self, from: Data("{}".utf8)))
    }

    func status(current: () throws -> Void) async throws -> ProReply {
        if profile.manualModels == true {
            try Task.checkCancellation()
            try current()
            guard verifiedModels else { throw Failure.modelUnavailable }
            return ProReply(provider: Self.name, quota: try JSONDecoder().decode(ProQuota.self, from: Data("{}".utf8)),
                            asr: profile.voice, model: profile.writing, configured: true)
        }
        var reply = try await catalog(current: current)
        let voice = reply.catalog?.voices.contains(profile.voice) == true
        let writing = reply.catalog?.writings.contains(profile.writing) == true
        guard voice && writing else { throw ProConnection.missingSelection(voice: !voice, text: !writing) }
        reply.configured = true
        reply.catalog = nil
        reply.asr = profile.voice
        reply.model = profile.writing
        return reply
    }

    private func clean(_ value: Any?, audio: Bool, limit: Int = 10_000) throws -> String {
        guard let string = value as? String, !string.contains(profile.key), !string.utf8.contains(0),
              string.unicodeScalars.count <= limit,
              string.range(of: #"[\p{L}\p{M}\p{N}]"#, options: .regularExpression) != nil,
              string.trimmingCharacters(in: .whitespacesAndNewlines) != "[EMPTY]"
        else { throw audio ? Failure.voiceOutput : Failure.textOutput }
        return string.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func transcribe(_ pcm: Data, current: () throws -> Void) async throws -> String {
        guard validID(profile.voice), !pcm.isEmpty, pcm.count <= 1_920_000, pcm.count.isMultiple(of: 2)
        else { throw Failure.voiceRequest }
        let boundary = UUID().uuidString
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\n\(profile.voice)\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\nRIFF".utf8)
        body.reserveCapacity(pcm.count + 512)
        func number<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { body.append(contentsOf: $0) }
        }
        number(UInt32(pcm.count + 36))
        body.append(Data("WAVEfmt ".utf8))
        number(UInt32(16))
        number(UInt16(1))
        number(UInt16(1))
        number(UInt32(16_000))
        number(UInt32(32_000))
        number(UInt16(2))
        number(UInt16(16))
        body.append(Data("data".utf8))
        number(UInt32(pcm.count))
        body.append(pcm)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let result = try await request("/audio/transcriptions", body: body,
                                       type: "multipart/form-data; boundary=\(boundary)", audio: true, current: current)
        if let text = result["text"] as? String, text.unicodeScalars.count <= 10_000,
           text.allSatisfy(\.isWhitespace) { return "" }
        let words = try clean(result["text"], audio: true)
        mark(true, .verified)
        return words
    }

    // Generated by server/mobile_prompts.py. Only the small lookup table survives a request.
    private struct PromptIndex: Decodable {
        let styles: [String: [String]]
        let replies: Set<String>
        let preference: String
        let command, english: String
        let phrases: [String]

        // Match intent.echoes on Unicode scalars. A rejected direction never triggers a paid retry.
        func echoes(_ raw: String, _ text: String, _ draft: String) throws -> Bool {
            func compact(_ value: String) -> String {
                value.precomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: nil)
                    .replacingOccurrences(of: #"[^\p{L}\p{M}\p{N}]"#, with: "", options: .regularExpression)
            }
            let instruction = compact(raw), output = compact(text)
            let end = try NSRegularExpression(pattern: command)
            func direction(_ value: String) -> (stem: String, verb: String)? {
                let s = value as NSString
                guard let match = end.firstMatch(in: value, range: NSRange(location: 0, length: s.length)) else { return nil }
                return (s.substring(to: match.range.location), s.substring(with: match.range(at: 1)))
            }
            if let cue = direction(instruction) {
                let stem = cue.stem.unicodeScalars
                if (stem.count >= 3 && output.contains(cue.stem + cue.verb)) || output.contains(instruction) { return true }
                if let tail = direction(output) {
                    if cue.verb == tail.verb && stem.count >= 6 &&
                        tail.stem.unicodeScalars.suffix(6).elementsEqual(stem.suffix(6)) { return true }
                    if phrases.contains(where: { instruction.contains($0) && output.contains($0) }) { return true }
                }
            }
            if instruction.unicodeScalars.count >= 8, output.hasPrefix(instruction),
               raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .range(of: english, options: [.regularExpression, .caseInsensitive]) != nil { return true }
            return !draft.isEmpty && output == instruction && output != compact(draft)
        }
    }

    private static let index = try? prompt("index", as: PromptIndex.self)

    private static func prompt<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "ProPrompts"),
              let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(type, from: data)
        else { throw Failure.textRequest }
        return value
    }

    private func writingBody(_ input: ProRequest, instruction: String?) throws -> (Data, Bool) {
        guard validID(profile.writing), let draft = input.draft, draft.unicodeScalars.count <= 10_000
        else { throw Failure.textRequest }
        let name: String
        var replies = false
        var fields = [String: String]()
        var rules = ""
        switch input.op {
        case "intent":
            guard let instruction else { throw Failure.textRequest }
            name = draft.isEmpty ? "voice-compose" : "voice-edit"
            fields["instruction"] = instruction
            if !draft.isEmpty { fields["draft"] = draft }
        case "style":
            guard let style = input.style, let index = Self.index,
                  let variants = index.styles[style], let first = variants.first else { throw Failure.textRequest }
            // Same script cue as refine.MYANMAR_LETTER, including mixed-language drafts.
            let burmese = variants.count == 2 && draft.unicodeScalars.contains {
                (0x1000...0x102A).contains($0.value) || $0.value == 0x103F
            }
            name = burmese ? variants[1] : first
            replies = index.replies.contains(style)
            fields[replies ? "incoming" : "draft"] = draft
            if let preference = input.preference?.trimmingCharacters(in: .whitespacesAndNewlines), !preference.isEmpty {
                fields["preference"] = preference
                rules = index.preference
            }
        default: throw Failure.textRequest
        }
        var messages = try Self.prompt(name, as: [[String: String]].self)
        guard messages.first?["role"] == "system", let system = messages.first?["content"] else {
            throw Failure.textRequest
        }
        if !rules.isEmpty { messages[0]["content"] = system + rules }
        let content = String(decoding: try JSONEncoder().encode(fields), as: UTF8.self)
        messages.append(["role": "user", "content": content])
        let body = try JSONSerialization.data(withJSONObject: ["model": profile.writing, "messages": messages])
        return (body, replies)
    }

    func perform(_ input: ProRequest, test: Bool = false, localVoice: ((Data) async throws -> String)? = nil,
                 current: () throws -> Void = {}) async throws -> ProReply {
        var reply = ProReply(provider: Self.name, asr: profile.voice, model: profile.writing)
        try Task.checkCancellation()
        try current()
        if !test && input.op != "dictate" && check(false) == .incompatible { throw Failure.textRequest }
        if let audio = input.audio {
            if !test && (profile.voice == Self.offline || check(true) == .incompatible) {
                guard let localVoice else { throw VoiceUnavailable() }
                reply.raw = try await localVoice(audio)
            } else {
                reply.raw = try await transcribe(audio, current: current)
            }
            if reply.raw == "" { return reply }
            if input.op == "dictate" { reply.text = reply.raw; return reply }
        }
        let (body, replies) = try writingBody(input, instruction: reply.raw)
        let result = try await request("/chat/completions", body: body, audio: false, current: current)
        guard let choice = (result["choices"] as? [[String: Any]])?.first, choice["finish_reason"] as? String == "stop",
              let message = choice["message"] as? [String: Any] else { throw Failure.textOutput }
        let text = try clean(message["content"], audio: false)
        if input.op == "intent" {
            guard let index = Self.index, let raw = reply.raw,
                  try !index.echoes(raw, text, input.draft ?? "") else { throw Failure.textOutput }
        }
        if replies {
            let list = text.replacingOccurrences(of: #"(?i)^\x60{3}(json)?\s*|\s*\x60{3}$"#, with: "", options: .regularExpression)
            guard let values = try? JSONDecoder().decode([String].self, from: Data(list.utf8)), values.count == 3
            else { throw Failure.textOutput }
            let cleanReplies = try values.map { try clean($0, audio: false, limit: 500) }
            guard Set(cleanReplies.map { $0.lowercased() }).count == 3 else { throw Failure.textOutput }
            reply.replies = cleanReplies
        } else {
            reply.text = text
        }
        mark(false, .verified)
        return reply
    }
}
#endif
