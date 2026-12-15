import Foundation
import SwiftEdgeTTS
#if os(macOS)
import Darwin
#endif

@main struct EdgeSpeak {
    static func main() async {
        #if os(macOS)
        let invoked = MP3Player.now
        do {
            let options = try Options(Array(CommandLine.arguments.dropFirst()))
            if options.help {
                print("""
                Usage: edge-speak [--voice NAME] [--rate +/-N%] [--metrics] [--] [TEXT ...]
                       printf '你好' | edge-speak
                """)
                return
            }
            let text: String
            if let argument = options.text { text = argument }
            else {
                guard isatty(STDIN_FILENO) == 0 else { throw UsageError.message("Pass text or pipe UTF-8 text on standard input") }
                guard let input = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) else {
                    throw UsageError.message("Standard input must be UTF-8")
                }
                text = input
            }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw UsageError.message("Text is empty") }
            let ready = MP3Player.now
            let player = try MP3Player(measure: options.metrics)
            var firstByte: TimeInterval?
            var bytes = 0
            var received: TimeInterval?
            var success = false
            defer {
                if !success { player.stop() }
                if options.metrics {
                    let ended = MP3Player.now
                    let values: [String: Any] = [
                        "success": success,
                        "entryHostSeconds": invoked,
                        "firstSignalHostSeconds": player.firstSignalAt ?? NSNull() as Any,
                        "commandEntryToFirstSignalSeconds": player.firstSignalAt.map { $0-invoked } ?? NSNull() as Any,
                        "inputReadySeconds": ready-invoked,
                        "firstAudioByteSeconds": firstByte.map { $0-ready } ?? NSNull() as Any,
                        "firstDecodedPacketSeconds": player.firstPacketAt.map { $0-ready } ?? NSNull() as Any,
                        "queueStartedSeconds": player.startedAt.map { $0-ready } ?? NSNull() as Any,
                        "firstSignalSeconds": player.firstSignalAt.map { $0-ready } ?? NSNull() as Any,
                        "signalMeasurement": player.signalMeasurement,
                        "receiveCompleteSeconds": received.map { $0-ready } ?? NSNull() as Any,
                        "playbackCompleteSeconds": success ? ended-ready : NSNull() as Any,
                        "observationEndSeconds": ended-ready,
                        "audioSeconds": player.audioSeconds, "audioBytes": bytes
                    ]
                    if let data = try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys]) {
                        FileHandle.standardError.write(data + Data([10]))
                    }
                }
            }
            try await EdgeTTSService().stream(text: text, voice: options.voice, rate: options.rate) { data in
                if firstByte == nil { firstByte = MP3Player.now }
                bytes += data.count
                try player.append(data)
            }
            received = MP3Player.now
            try player.finish()
            success = true

        } catch {
            FileHandle.standardError.write(Data("edge-speak: \(error)\n".utf8))
            exit(1)
        }
        #else
        print("edge-speak requires macOS 12 or later")
        #endif
    }
}
