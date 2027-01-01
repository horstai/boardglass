import BoardglassKit
import Foundation

let usage = """
boardglass \(Boardglass.version): see, touch and measure the screens of boards and simulators.

  boardglass list                                   devices
  boardglass screenshot FILE.png [--device ID]      a picture of the screen
  boardglass TOOL [--key value ...]                 any tool, such as: tap --x 120 --y 80
  boardglass flash [--device ID] -- COMMAND ...     free the port, run the command here, connect again
  boardglass tools                                  all tools and what they take
  boardglass mcp                                    the MCP server, for a coding agent to start

"""

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}

var words = Array(CommandLine.arguments.dropFirst())
guard let first = words.first, !["help", "--help", "-h"].contains(first) else { print(usage); exit(0) }
words.removeFirst()
if first == "--version" { print(Boardglass.version); exit(0) }
if first == "mcp" { await Agent.serve(); exit(0) }
if first == "tools" {
    for tool in Tool.all { print("\(tool.name)\n    \(tool.about)\n    \(tool.fields.map { $0.needed ? $0.name : "[\($0.name)]" }.joined(separator: " "))\n") }
    exit(0)
}

var arguments: [String: Any] = [:], file: String?
if let split = words.firstIndex(of: "--") {
    arguments["command"] = Array(words[(split + 1)...])
    words.removeSubrange(split...)
}
while !words.isEmpty {
    let word = words.removeFirst()
    if word.hasPrefix("--") {
        let key = word.dropFirst(2).replacingOccurrences(of: "-", with: "_")
        if key == "round" { arguments[key] = true; continue }
        guard !words.isEmpty else { fail("\(word) needs a value.") }
        arguments[key] = words.removeFirst()
    } else if first == "screenshot", file == nil { file = word } else { fail("What is \"\(word)\"? See boardglass help.") }
}
if first == "flash", arguments["folder"] == nil { arguments["folder"] = FileManager.default.currentDirectoryPath }
let name = first == "list" ? "list_devices" : first.replacingOccurrences(of: "-", with: "_")
guard Tool.all.contains(where: { $0.name == name }) else { fail("There is no \"\(first)\". See boardglass help.") }
if name == "screenshot", file == nil { fail("Say where to save it: boardglass screenshot FILE.png") }
do {
    for content in try await Agent().call(name, Arguments(arguments)) {
        switch content {
        case .text(let text): print(text)
        case .png(let data): if let file { try data.write(to: URL(fileURLWithPath: file)) }
        }
    }
} catch { fail(error.localizedDescription) }
