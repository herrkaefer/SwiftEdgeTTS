import Foundation

/// Swift implementation of Edge-TTS without Python dependencies
/// Directly calls Microsoft's Edge TTS API endpoints
@available(macOS 12.0, iOS 15.0, *)
public final class EdgeTTSService: EdgeTTSClient {

    private let preparedConnection: PreparedWebSocket

    /// Open one connection ahead of submission. Sends configuration only, never text.
    /// Single-use; expires after 15 seconds. Failure is optional: stream falls back to a fresh connection.
    public func prepareConnection() async throws {
        try Task.checkCancellation()
        let pending = await preparedConnection.prepare { [self] in
            let socket = try await makeWebSocket()
            return try await withTaskCancellationHandler(operation: {
                do {
                    try Task.checkCancellation()
                    try await sendSpeechConfig(on: socket)
                    try Task.checkCancellation()
                    return socket
                } catch {
                    socket.cancel(with: .goingAway, reason: nil)
                    throw error
                }
            }, onCancel: { socket.cancel(with: .goingAway, reason: nil) })
        }
        _ = try await pending.value
        try Task.checkCancellation()
    }

    /// Discard unused preparation; does not interrupt an active stream.
    public func cancelPreparedConnection() async {
        await preparedConnection.discard()
    }

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
        self.preparedConnection = PreparedWebSocket()
    }

    init(session: URLSession, preparedConnection: PreparedWebSocket) {
        self.session = session
        self.preparedConnection = preparedConnection
    }

    private actor Clock {
        var skew: TimeInterval = 0
        func get() -> TimeInterval { skew }
        func set(_ value: TimeInterval) { skew = value }
    }
    private static let clock = Clock()

    // Edge-TTS API endpoints
    private static let synthesizeBaseURL = "wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1"
    private static let trustedClientToken = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
    private static let secMsGecVersion = EdgeSignature.version
    private static let baseHeaders: [String: String] = [
        "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36 Edg/143.0.0.0",
        "Accept-Encoding": "gzip, deflate, br, zstd",
        "Accept-Language": "en-US,en;q=0.9"
    ]
    private static let websocketHeaders: [String: String] = [
        "Pragma": "no-cache",
        "Cache-Control": "no-cache",
        "Origin": "chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold",
        "Sec-WebSocket-Version": "13"
    ]

    private static let rfc2616Formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter
    }()

    private static let edgeTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT+0000 (Coordinated Universal Time)'"
        return formatter
    }()

    private func generateSecMsGecToken() async -> String {
        EdgeSignature.token(timestamp: Date().timeIntervalSince1970 + (await Self.clock.get()))
    }

    private func generateMuid() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").uppercased()
    }

    // MARK: - Public API

    public func synthesize(text: String, voice: String, outputURL: URL, rate: String? = nil, volume: String? = nil, pitch: String? = nil) async throws -> URL {
        // Input validation
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw EdgeTTSError.synthesisFailed
        }
        guard !voice.isEmpty else {
            throw EdgeTTSError.invalidVoice
        }

        do {
            var audioData = Data()
            try await stream(text: text, voice: voice, rate: rate, volume: volume, pitch: pitch) {
                audioData.append($0)
            }

            guard !audioData.isEmpty else {
                throw EdgeTTSError.synthesisFailed
            }

            // Ensure directory exists
            let directory = outputURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)

            try audioData.write(to: outputURL, options: .atomic)
            return outputURL
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as EdgeTTSError {
            throw error
        } catch {
            // File write errors should be wrapped appropriately
            if (error as NSError).domain == NSCocoaErrorDomain {
                throw EdgeTTSError.fileWriteFailed(error)
            }
            throw EdgeTTSError.synthesisFailed
        }
    }

    public func synthesizeMultiple(texts: [String], voice: String, outputDirectory: URL, rate: String? = nil, volume: String? = nil, pitch: String? = nil) async throws -> [URL?] {
        // Input validation
        guard !texts.isEmpty else {
            return []
        }
        guard !voice.isEmpty else {
            throw EdgeTTSError.invalidVoice
        }

        // Ensure directory exists
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true, attributes: nil)

        var results: [URL?] = []

        for text in texts {
            try Task.checkCancellation()
            do {
                let filename = UUID().uuidString + ".mp3"
                let outputURL = outputDirectory.appendingPathComponent(filename)
                let url = try await synthesize(text: text, voice: voice, outputURL: outputURL, rate: rate, volume: volume, pitch: pitch)
                results.append(url)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                results.append(nil)
            }
        }

        return results
    }

    /// Fetch the current service catalog, retaining exact language/locale filter semantics.
    public func getAvailableVoices(languageCode: String?) async throws -> [String: [EdgeTTSVoice]] {
        var components = URLComponents(string: "https://speech.platform.bing.com/consumer/speech/synthesize/readaloud/voices/list")!
        components.queryItems = [URLQueryItem(name: "trustedclienttoken", value: Self.trustedClientToken),
                                 URLQueryItem(name: "Sec-MS-GEC", value: await generateSecMsGecToken()),
                                 URLQueryItem(name: "Sec-MS-GEC-Version", value: Self.secMsGecVersion)]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 30
        for (key, value) in Self.baseHeaders { request.setValue(value, forHTTPHeaderField: key) }
        do {
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw EdgeTTSError.invalidResponse }
            guard response.statusCode == 200 else {
                throw EdgeTTSError.networkError(NSError(domain: "EdgeTTS.HTTP", code: response.statusCode))
            }
            let groups = try Self.voiceGroups(from: data)
            if let filter = languageCode?.lowercased() { return groups[filter].map { [filter: $0] } ?? [:] }
            return groups
        } catch is CancellationError { throw CancellationError() }
        catch let error as EdgeTTSError { throw error }
        catch { throw EdgeTTSError.networkError(error) }
    }

    static func voiceGroups(from data: Data) throws -> [String: [EdgeTTSVoice]] {
        struct Tags: Decodable { let ContentCategories: [String]?; let VoicePersonalities: [String]? }
        struct Voice: Decodable { let ShortName: String; let Gender: String; let Locale: String; let VoiceTag: Tags? }
        let catalog: [Voice]
        do { catalog = try JSONDecoder().decode([Voice].self, from: data) }
        catch { throw EdgeTTSError.invalidResponse }
        guard !catalog.isEmpty else { throw EdgeTTSError.invalidResponse }
        var groups: [String: [EdgeTTSVoice]] = [:]
        for item in catalog {
            let voice = EdgeTTSVoice(shortName: item.ShortName, gender: item.Gender,
                contentCategories: item.VoiceTag?.ContentCategories?.joined(separator: ", ") ?? "",
                voicePersonalities: item.VoiceTag?.VoicePersonalities?.joined(separator: ", ") ?? "", locale: item.Locale)
            let locale = voice.locale.lowercased()
            let language = String(locale.split(separator: "-").first ?? "")
            for key in Set([locale, language]) { groups[key, default: []].append(voice) }
        }
        return groups
    }

    // MARK: - Private Implementation

    /// Receive MP3 bytes as they arrive, before the complete utterance is available.
    /// The callback is awaited in order; throwing cancels the connection.
    /// Output is 24 kHz, 48 kbps, mono MP3. No temporary file is created.
    public func stream(text: String, voice: String, rate: String? = nil, volume: String? = nil,
                       pitch: String? = nil, onAudio: (Data) async throws -> Void) async throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw EdgeTTSError.synthesisFailed }
        let shortVoice = voice.range(of: "^[a-z]{2,3}-[A-Za-z0-9-]+Neural$", options: .regularExpression) != nil
        let fullVoice = voice.range(of: #"^Microsoft Server Speech Text to Speech Voice \([A-Za-z0-9-]+, [A-Za-z0-9-]+Neural\)$"#, options: .regularExpression) != nil
        guard shortVoice || fullVoice else { throw EdgeTTSError.invalidVoice }
        for (value, pattern) in [(rate, "^[+-][0-9]+%$"), (volume, "^[+-][0-9]+%$"), (pitch, "^[+-][0-9]+Hz$")] {
            if let value = value, value.range(of: pattern, options: .regularExpression) == nil { throw EdgeTTSError.invalidResponse }
        }
        try Task.checkCancellation()
        for chunk in try Self.textChunks(text) where !chunk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try Task.checkCancellation()
            try await synthesizeViaWebSocket(text: chunk, voice: voice, rate: rate, volume: volume, pitch: pitch, retryClock: true, onAudio: onAudio)
        }
    }

    /// Bound escaped UTF-8 text per request without splitting a grapheme or XML entity.
    static func textChunks(_ text: String) throws -> [String] {
        var chunks: [String] = [], current = ""
        var bytes = 0
        for character in text {
            let part = String(character)
            // XML 1.0 disallows these control characters.
            guard part.unicodeScalars.allSatisfy({ $0.value >= 32 || [9,10,13].contains($0.value) }) else {
                throw EdgeTTSError.invalidResponse
            }
            let size = part.reduce(0) { total, c in
                total + (["&":5,"<":4,">":4,"\"":6,"'":6][String(c)] ?? String(c).utf8.count)
            }
            guard size <= 4096 else { throw EdgeTTSError.invalidResponse }
            if bytes + size > 4096 { chunks.append(current); current = ""; bytes = 0 }
            current += part; bytes += size
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    private func makeWebSocket() async throws -> URLSessionWebSocketTask {
        let connectionId = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        var components = URLComponents(string: Self.synthesizeBaseURL)!
        components.queryItems = [
            URLQueryItem(name: "TrustedClientToken", value: Self.trustedClientToken),
            URLQueryItem(name: "Sec-MS-GEC", value: await generateSecMsGecToken()),
            URLQueryItem(name: "Sec-MS-GEC-Version", value: Self.secMsGecVersion),
            URLQueryItem(name: "ConnectionId", value: connectionId)
        ]

        guard let url = components.url else {
            throw EdgeTTSError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        for (key, value) in Self.baseHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        for (key, value) in Self.websocketHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.setValue("muid=\(generateMuid());", forHTTPHeaderField: "Cookie")

        let task = session.webSocketTask(with: request)
        task.resume()
        return task
    }

    private func synthesizeViaWebSocket(text: String, voice: String, rate: String?, volume: String?, pitch: String?,
                                       retryClock: Bool, allowPrepared: Bool = true, onAudio: (Data) async throws -> Void) async throws {
        let ssml = createSSML(text: text, voice: voice, rate: rate, volume: volume, pitch: pitch)

        let pending = allowPrepared ? await preparedConnection.take() : nil
        let task: URLSessionWebSocketTask
        do {
            if let pending {
                task = try await withTaskCancellationHandler(operation: {
                    try await pending.value
                }, onCancel: { pending.cancel() })
            } else {
                task = try await makeWebSocket()
            }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            guard pending != nil else { throw EdgeTTSError.networkError(error) }
            // A failed warmup has sent no synthesis text, so a fresh attempt is safe.
            try await synthesizeViaWebSocket(text: text, voice: voice, rate: rate, volume: volume,
                pitch: pitch, retryClock: retryClock, allowPrepared: false, onAudio: onAudio)
            return
        }
        defer { task.cancel(with: .goingAway, reason: nil) }
        var receivedAudio = false
        try await withTaskCancellationHandler(operation: {
        do {
            try Task.checkCancellation()
            if pending == nil { try await sendSpeechConfig(on: task) }
            try await sendSSML(ssml, on: task)


            receiveLoop: while true {
                try Task.checkCancellation()
                let deadline = Task {
                    do { try await Task.sleep(nanoseconds: 30_000_000_000) }
                    catch { return }
                    task.cancel(with: .goingAway, reason: nil)
                }
                let message: URLSessionWebSocketTask.Message
                do { message = try await task.receive(); deadline.cancel() }
                catch { deadline.cancel(); throw error }
                switch message {
                case .string(let textMessage):
                    let headers = parseHeaders(from: textMessage)
                    if let path = headers["Path"] {
                        if path == "turn.end" {
                            break receiveLoop
                        }
                        // Ignore other textual events (turn.start, response, audio.metadata)
                    }
                case .data(let binaryData):
                    if let audioChunk = extractAudioChunk(from: binaryData) {
                        receivedAudio = true
                        try await onAudio(audioChunk)
                    }
                @unknown default:
                    break receiveLoop
                }
            }

            guard receivedAudio else { throw EdgeTTSError.synthesisFailed }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            if let response = task.response as? HTTPURLResponse, response.statusCode == 403,
               retryClock, !receivedAudio,
               let date = response.value(forHTTPHeaderField: "Date"),
               let serverDate = Self.rfc2616Formatter.date(from: date),
               abs(serverDate.timeIntervalSinceNow - (await Self.clock.get())) > 300 {
                await Self.clock.set(serverDate.timeIntervalSinceNow)
                try await synthesizeViaWebSocket(text: text, voice: voice, rate: rate, volume: volume, pitch: pitch,
                                                retryClock: false, onAudio: onAudio)
                return
            }
            if pending != nil, !receivedAudio {
                // A server may close an idle prepared socket. Never retry after audio delivery.
                try await synthesizeViaWebSocket(text: text, voice: voice, rate: rate, volume: volume,
                    pitch: pitch, retryClock: retryClock, allowPrepared: false, onAudio: onAudio)
                return
            }
            if let error = error as? EdgeTTSError { throw error }
            if let response = task.response as? HTTPURLResponse, response.statusCode != 101 {
                throw EdgeTTSError.networkError(NSError(domain: "EdgeTTS.HTTP", code: response.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "Edge TTS HTTP \(response.statusCode)", NSUnderlyingErrorKey: error]))
            }
            throw EdgeTTSError.networkError(error)
        }
        }, onCancel: { task.cancel(with: .goingAway, reason: nil) })
    }

    private func sendSpeechConfig(on task: URLSessionWebSocketTask) async throws {
        let timestamp = Self.edgeTimestampFormatter.string(from: Date())
        let payload = "{" +
            "\"context\":{\"synthesis\":{\"audio\":{\"metadataoptions\":{\"sentenceBoundaryEnabled\":\"false\",\"wordBoundaryEnabled\":\"false\"},\"outputFormat\":\"audio-24khz-48kbitrate-mono-mp3\"}}}}" +
            "\r\n"
        let message = "X-Timestamp:\(timestamp)\r\n" +
            "Content-Type:application/json; charset=utf-8\r\n" +
            "Path:speech.config\r\n\r\n" +
            payload
        try await task.send(.string(message))
    }

    private func sendSSML(_ ssml: String, on task: URLSessionWebSocketTask) async throws {
        let requestId = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let timestamp = Self.edgeTimestampFormatter.string(from: Date())
        let message = "X-RequestId:\(requestId)\r\n" +
            "Content-Type:application/ssml+xml\r\n" +
            "X-Timestamp:\(timestamp)Z\r\n" +
            "Path:ssml\r\n\r\n" +
            ssml
        try await task.send(.string(message))
    }

    private func parseHeaders(from raw: String) -> [String: String] {
        var result: [String: String] = [:]
        let lines = raw.components(separatedBy: "\r\n")
        for line in lines where !line.isEmpty {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<separator])
            let valueStart = line.index(after: separator)
            let value = line[valueStart...].trimmingCharacters(in: .whitespaces)
            result[key] = value
        }
        return result
    }

    func extractAudioChunk(from data: Data) -> Data? {
        guard data.count >= 2 else { return nil }
        let headerLength = Int(data[0]) << 8 | Int(data[1])
        guard headerLength >= 0, data.count >= headerLength + 2 else { return nil }

        let headerStart = data.index(data.startIndex, offsetBy: 2)
        let headerEnd = data.index(headerStart, offsetBy: headerLength)
        let headerData = data[headerStart..<headerEnd]

        guard let headerString = String(data: headerData, encoding: .utf8) else { return nil }
        let headers = parseHeaders(from: headerString)
        guard headers["Path"] == "audio" else { return nil }

        let audioData = data[headerEnd...]
        return audioData.isEmpty ? nil : Data(audioData)
    }

    /// Create SSML (Speech Synthesis Markup Language) for the text
    private func createSSML(text: String, voice: String, rate: String?, volume: String?, pitch: String?) -> String {
        // Escape XML special characters (must escape & first to avoid double-escaping)
        let escapedText = text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")

        let locale = "en-US" // Edge sends a fixed SSML language; the voice selects the spoken locale.

        // Sanitize voice name to prevent XML injection (voice names should not contain special chars anyway)
        let canonicalVoice: String
        if voice.hasPrefix("Microsoft Server Speech Text to Speech Voice") { canonicalVoice = voice }
        else {
            let parts = voice.split(separator: "-")
            canonicalVoice = "Microsoft Server Speech Text to Speech Voice (\(parts.dropLast().joined(separator: "-")), \(parts.last!))"
        }
        let escapedVoice = canonicalVoice
            .replacingOccurrences(of: "&", with: "")
            .replacingOccurrences(of: "<", with: "")
            .replacingOccurrences(of: ">", with: "")
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "'", with: "")

        // Sanitize prosody parameters to prevent XML injection
        let sanitizedRate = sanitizeProsodyValue(rate ?? "+0%")
        let sanitizedVolume = sanitizeProsodyValue(volume ?? "+0%")
        let sanitizedPitch = sanitizeProsodyValue(pitch ?? "+0Hz")

        // One voice/prosody block, following the current Edge read-aloud protocol.
        return "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xmlns:mstts='http://www.w3.org/2001/mstts' xml:lang='\(locale)'><voice name='\(escapedVoice)'><prosody rate='\(sanitizedRate)' pitch='\(sanitizedPitch)' volume='\(sanitizedVolume)'>\(escapedText)</prosody></voice></speak>"
    }

    /// Sanitize prosody parameter values to prevent XML injection
    private func sanitizeProsodyValue(_ value: String) -> String {
        // Remove XML special characters and keep only safe characters (+, -, 0-9, %, Hz, ., etc.)
        return value
            .replacingOccurrences(of: "&", with: "")
            .replacingOccurrences(of: "<", with: "")
            .replacingOccurrences(of: ">", with: "")
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "'", with: "")
    }

}
