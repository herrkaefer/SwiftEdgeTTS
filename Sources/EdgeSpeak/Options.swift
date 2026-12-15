import Foundation

enum UsageError: Error, CustomStringConvertible {
    case message(String)
    var description: String { switch self { case .message(let text): return text } }
}

struct Options {
    var voice = "zh-CN-XiaoxiaoNeural"
    var rate = "+0%"
    var text: String?
    var metrics = false
    var help = false

    init(_ args: [String]) throws {
        var words: [String] = []
        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "--" { words += args.dropFirst(i+1); break }
            if arg == "--help" || arg == "-h" { help = true }
            else if arg == "--metrics" { metrics = true }
            else if arg == "--voice" || arg == "--rate" {
                i += 1
                guard i < args.count else { throw UsageError.message("Missing value for \(arg)") }
                if arg == "--voice" { voice = args[i] } else { rate = args[i] }
            } else if arg.hasPrefix("--voice=") { voice = String(arg.dropFirst(8)) }
            else if arg.hasPrefix("--rate=") { rate = String(arg.dropFirst(7)) }
            else if arg.hasPrefix("-") { throw UsageError.message("Unknown option: \(arg)") }
            else { words.append(arg) }
            i += 1
        }
        guard rate.range(of: "^[+-][0-9]+%$", options: .regularExpression) != nil else {
            throw UsageError.message("Rate must be signed percent, for example +20% or -20%")
        }
        if !words.isEmpty { text = words.joined(separator: " ") }
    }
}
