import BoardglassKit
import SwiftUI

struct ContentView: View {
    @Environment(Model.self) private var model
    @AppStorage("inspector") private var inspector = true
    @AppStorage("log") private var log = false
    // For screenshots: BOARDGLASS_SIDEBAR=0 hides it, another number is its width.
    private static let side = ProcessInfo.processInfo.environment["BOARDGLASS_SIDEBAR"].flatMap(Double.init)
    @State private var columns = side == 0 ? NavigationSplitViewVisibility.detailOnly : side == nil ? .automatic : .all

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar().navigationSplitViewColumnWidth(min: Self.side ?? 210, ideal: Self.side ?? 240, max: Self.side ?? 320)
        } detail: {
            Group {
                if let device = model.selected { DeviceView(device: device, log: $log).id(device.id) } else { Welcome() }
            }
            .toolbar { tools }
            .toolbarBackground(.hidden, for: .windowToolbar)
            .inspector(isPresented: $inspector) {
                Group {
                    if let device = model.selected { Inspector(device: device) } else { ContentUnavailableView("No device", systemImage: "gauge.with.dots.needle.33percent") }
                }
                .inspectorColumnWidth(min: 270, ideal: 310, max: 420)
            }
        }
        .toolbarBackground(.hidden, for: .windowToolbar)
        .tint(Look.accent)
        .onAppear { model.settle() }
        .onChange(of: model.hub.devices.map(\.id)) { model.settle() }
        .sheet(item: $model.sheet) { sheet in
            Group {
                switch sheet {
                case .agent: AgentSheet()
                case .simulator: SimulatorSheet()
                }
            }
            .tint(Look.accent)
        }
        .alert("That didn't work", isPresented: Binding(get: { model.trouble != nil }, set: { if !$0 { model.trouble = nil } })) {} message: { Text(model.trouble ?? "") }
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if model.selected?.picture != nil {
                @Bindable var model = model
                Picker("Zoom", selection: $model.zoom) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").help("Fit in the window").tag(Model.Zoom.fit)
                    Image(systemName: "1.magnifyingglass").help("Actual size: one pixel for each pixel").tag(Model.Zoom.actual)
                }
                .pickerStyle(.segmented)
                Button { model.copyScreenshot() } label: { Label("Copy Screenshot", systemImage: model.copied ? "checkmark" : "camera").contentTransition(.symbolEffect(.replace)) }
                    .help("Copy a screenshot")
            }
            Button { withAnimation(.snappy) { log.toggle() } } label: { Label("Log", systemImage: "text.alignleft") }.help("Show or hide the log")
            Button { model.sheet = .agent } label: { Label("Connect Your Agent", systemImage: "sparkles") }.help("Connect your coding agent")
            Button { inspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.trailing") }.help("Show or hide the inspector")
        }
    }
}

struct Sidebar: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Section("Connected") {
                ForEach(model.hub.boards) { Row(device: $0).tag($0.id) }
                if model.hub.boards.isEmpty {
                    Label("Plug a board in over USB", systemImage: "cable.connector").foregroundStyle(.secondary).font(.callout).selectionDisabled()
                }
            }
            Section("Simulators") {
                ForEach(model.hub.simulators) { Row(device: $0).tag($0.id) }
                Button { model.sheet = .simulator } label: { Label("New Simulator", systemImage: "plus") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).font(.callout).selectionDisabled()
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { AgentStatus() }
    }
}

private struct Row: View {
    @Environment(Model.self) private var model
    let device: Device

    /// Another device goes by the same name.
    private var twin: Bool { model.hub.devices.contains { $0 !== device && $0.name == device.name } && device.port?.serial.isEmpty == false }

    var body: some View {
        HStack(spacing: 10) {
            Glyph(device: device).frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(twin ? "\(device.name)  \(device.port?.serial.replacingOccurrences(of: ":", with: "").suffix(4) ?? "")" : device.name).lineLimit(1)
                Text(device.state.short ?? device.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Circle().fill(model.selection == device.id ? AnyShapeStyle(.white) : AnyShapeStyle(device.state.color)).frame(width: 7, height: 7).accessibilityLabel(device.state.short ?? "Live")
        }
        .padding(.vertical, 3)
        .opacity(device.state == .gone ? 0.55 : 1)
        .contextMenu {
            Button("Reconnect") { device.reconnect() }
            if device.port != nil, device.state != .gone { Button("Release Port") { device.release("You released it") } }
            if device.isSimulator || device.state == .gone { Button(device.isSimulator ? "Stop" : "Remove", role: .destructive) { model.hub.forget(device) } }
            Divider()
            Button("Copy ID for Agents") { copy(device.id) }
        }
    }
}

/// The device's own screen, small; an icon until there is one.
struct Glyph: View {
    let device: Device
    var body: some View {
        if let image = device.image, let hello = device.hello {
            Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit()
                .clipShape(hello.round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 4)))
                .overlay { if hello.round { Circle().strokeBorder(.primary.opacity(0.15)) } else { RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.15)) } }
        } else {
            Image(systemName: device.isSimulator ? "display" : "cpu").font(.system(size: 17)).foregroundStyle(.secondary)
        }
    }
}

private struct AgentStatus: View {
    @Environment(Model.self) private var model
    var body: some View {
        let last = model.hub.activity.last
        Button { model.sheet = .agent } label: {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(last?.running == true ? AnyShapeStyle(Look.accent) : AnyShapeStyle(.secondary))
                    .symbolEffect(.pulse, isActive: last?.running == true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.agentsTrouble == nil ? (last == nil ? "Connect your agent" : "Agent") : "Agents can't connect").font(.callout)
                    if let text = model.agentsTrouble ?? last?.summary { Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.bar)
    }
}

private struct Welcome: View {
    @Environment(Model.self) private var model
    var body: some View {
        ContentUnavailableView {
            Label("Plug in a board", systemImage: "cable.connector")
        } description: {
            Text("Every ESP32 on USB shows up here by itself. No board at hand? Start with a simulator.")
        } actions: {
            Button("Start the Demo") { model.startDemo(size: "466x466", round: true, name: "Demo") }.buttonStyle(.borderedProminent)
            Button("New Simulator…") { model.sheet = .simulator }
        }
        .navigationTitle("Boardglass")
    }
}

extension Device.State {
    /// Nil when all is well.
    var short: String? {
        switch self {
        case .live: nil
        case .connecting: "Connecting…"
        case .plain: "Log only"
        case .busy: "Used by another app"
        case .released: "Released"
        case .gone: "Disconnected"
        case .failed: "Trouble"
        }
    }

    var color: Color {
        switch self {
        case .live: Look.mint
        case .plain: .blue
        case .connecting, .released: .secondary.opacity(0.6)
        case .busy, .failed: Look.amber
        case .gone: .secondary.opacity(0.3)
        }
    }
}

@MainActor func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
