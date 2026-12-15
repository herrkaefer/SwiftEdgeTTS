import Foundation
import AVFoundation

final class Diagnostics: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        print("HTTP_STATUS", (task.response as? HTTPURLResponse)?.statusCode as Any)
    }
}
@main struct Smoke {
    static func main() async {
        let session = URLSession(configuration: .default, delegate: Diagnostics(), delegateQueue: nil)
        let service = EdgeTTSService(session: session)
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let samples = [
            ("en", "en-US-JennyNeural", "Hello. This is a live speech synthesis test of Swift Edge TTS."),
            ("zh", "zh-CN-XiaoxiaoNeural", "你好。这是 Swift Edge TTS 的实时语音合成测试。我们希望继续使用这个项目，开发命令行朗读工具。")
        ]
        var results: [[String: Any]] = []
        for (name, voice, text) in samples {
            let start = Date()
            let url = root.appendingPathComponent("live-\(name).mp3")
            do {
                _ = try await service.synthesize(text: text, voice: voice, outputURL: url)
                let file = try AVAudioFile(forReading: url)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { fatalError("Cannot allocate PCM buffer") }
                try file.read(into: buffer)
                var peak: Float = 0
                if let channel = buffer.floatChannelData?[0] {
                    for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(channel[i])) }
                }
                let result: [String: Any] = ["sample": name, "voice": voice, "text": text, "success": true, "bytes": try Data(contentsOf: url).count, "durationSeconds": Double(file.length) / file.processingFormat.sampleRate, "sampleRate": file.processingFormat.sampleRate, "channels": file.processingFormat.channelCount, "decodedFrames": buffer.frameLength, "peak": peak, "elapsedSeconds": Date().timeIntervalSince(start)]
                results.append(result)
                print(result)
            } catch {
                let result: [String: Any] = ["sample": name, "voice": voice, "text": text, "success": false, "error": String(reflecting: error), "elapsedSeconds": Date().timeIntervalSince(start)]
                results.append(result)
                print(result)
            }
        }
        let voices = try! await service.getAvailableVoices(languageCode: nil)
        let receipt: [String: Any] = ["timestamp": ISO8601DateFormatter().string(from: Date()), "samples": results, "voiceGroups": voices.count, "uniqueVoices": Set(voices.values.flatMap { $0 }.map { $0.shortName }).count]
        try! JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys]).write(to: root.appendingPathComponent("live-receipt.json"))
    }
}
