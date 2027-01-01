import BoardglassKit
import SwiftUI

/// Everything an agent needs, one click each.
struct AgentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Model.self) private var model
    @State private var agent = 0

    private var program: String {
        let inside = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/bin/boardglass").path
        return FileManager.default.isExecutableFile(atPath: inside) ? inside : "boardglass"
    }

    private var quoted: String { program.contains(" ") ? "\"\(program)\"" : program }

    private var ways: [(name: String, how: String, text: String)] {
        [("Claude Code", "Run this once in a terminal:", "claude mcp add --scope user boardglass -- \(quoted) mcp"),
         ("Codex", "Run this once in a terminal:", "codex mcp add boardglass -- \(quoted) mcp"),
         ("Cursor", "Put this into ~/.cursor/mcp.json:", json),
         ("Others", "Any agent that speaks MCP over stdio takes this:", json)]
    }

    private var json: String {
        "{\n  \"mcpServers\": {\n    \"boardglass\": {\n      \"command\": \"\(program)\",\n      \"args\": [\"mcp\"]\n    }\n  }\n}"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "sparkles").font(.system(size: 26)).foregroundStyle(Look.accent)
                    .frame(width: 54, height: 54).background(Look.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Connect your agent").font(.title2.weight(.semibold))
                    Text("It can then flash, look, tap, swipe and measure by itself.").foregroundStyle(.secondary)
                }
            }
            Picker("", selection: $agent) { ForEach(ways.indices, id: \.self) { Text(ways[$0].name).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            VStack(alignment: .leading, spacing: 8) {
                Text(ways[agent].how)
                Snippet(text: ways[agent].text)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Then ask it, for example:")
                Snippet(text: "Use Boardglass: start the demo simulator, open the timer, start it, and tell me how smooth the swipe is.", code: false)
            }
            if let trouble = model.agentsTrouble { Label(trouble, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            HStack {
                Text("Agents work on this Mac only, through a file that is yours alone.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 580)
    }
}

struct SimulatorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Model.self) private var model
    @State private var own = false
    @State private var choice = 0
    @State private var program = ""
    @State private var words = ""

    private struct Shape { let name: String, w: Int, h: Int, round: Bool }
    private let shapes = [Shape(name: "Round 1.75\"", w: 466, h: 466, round: true), Shape(name: "Round 1.28\"", w: 240, h: 240, round: true),
                          Shape(name: "Landscape 2.8\"", w: 320, h: 240, round: false), Shape(name: "Tall 1.47\"", w: 172, h: 320, round: false),
                          Shape(name: "Panel 4.3\"", w: 480, h: 272, round: false), Shape(name: "Panel 7\"", w: 800, h: 480, round: false)]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("New Simulator").font(.title2.weight(.semibold))
            Picker("", selection: $own) { Text("Demo").tag(false); Text("Your Own").tag(true) }.pickerStyle(.segmented).labelsHidden()
            if own {
                Text("Any program that speaks Boardglass on stdin and stdout. Your firmware's screens, built for the Mac, are one: examples/demo shows how.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    TextField("Program", text: $program)
                    Button("Choose…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = false
                        if panel.runModal() == .OK, let url = panel.url { program = url.path }
                    }
                }
                TextField("Arguments", text: $words)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                    ForEach(shapes.indices, id: \.self) { tile($0) }
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Start") { start() }.keyboardShortcut(.defaultAction).disabled(own && program.isEmpty)
            }
        }
        .padding(26)
        .frame(width: 520)
    }

    private func tile(_ i: Int) -> some View {
        let s = shapes[i], most = 46.0, times = most / Double(max(s.w, s.h)), on = choice == i
        return Button { choice = i } label: {
            VStack(spacing: 8) {
                Group { if s.round { Circle().strokeBorder(lineWidth: 2.5) } else { RoundedRectangle(cornerRadius: 5).strokeBorder(lineWidth: 2.5) } }
                    .frame(width: Double(s.w) * times, height: Double(s.h) * times).frame(height: most).foregroundStyle(on ? Look.accent : .secondary)
                VStack(spacing: 1) { Text(s.name).font(.callout.weight(.medium)); Text(verbatim: "\(s.w) x \(s.h)").font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14)
            .background(on ? AnyShapeStyle(Look.accent.opacity(0.1)) : AnyShapeStyle(.background.secondary), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.separator), lineWidth: on ? 2 : 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func start() {
        if own {
            let name = (program as NSString).lastPathComponent
            model.selection = model.hub.start(Simulator(name: name, command: [program] + words.split(separator: " ").map(String.init), folder: (program as NSString).deletingLastPathComponent)).id
        } else {
            let s = shapes[choice]
            model.startDemo(size: "\(s.w)x\(s.h)", round: s.round, name: s.name.replacingOccurrences(of: "\"", with: "-inch"))
        }
        dismiss()
    }
}
