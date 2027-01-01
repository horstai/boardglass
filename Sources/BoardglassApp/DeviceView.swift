import BoardglassKit
import SwiftUI

struct DeviceView: View {
    @Environment(Model.self) private var model
    let device: Device
    @Binding var log: Bool

    var body: some View {
        VStack(spacing: 0) {
        Color.clear.frame(height: 1)     // keeps the panes off the toolbar, or macOS insets each of them again
        VSplitView {
            Group {
                switch device.state {
                case .live: Stage(device: device)
                case .plain: SetupView(device: device)
                default: Waiting(device: device)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 220, idealHeight: 900, maxHeight: .infinity)
            .layoutPriority(1)
            if log || device.state == .plain { LogView(device: device).frame(minHeight: 120, idealHeight: 170, maxHeight: device.state == .plain ? .infinity : 420) }
        }
        }
        .background { if device.state == .live || device.state == .plain { Backdrop() } }     // up under the title, in one piece
        .navigationTitle(device.name)
        .navigationSubtitle(subtitle)
    }

    private var subtitle: String {
        guard let hello = device.hello, device.state == .live else { return device.state.short ?? device.detail }
        return [hello.board, "\(hello.width) x \(hello.height)", hello.version].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }
}

/// The screen in its frame. A mouse is a finger on it.
private struct Stage: View {
    @Environment(Model.self) private var model
    @Environment(\.displayScale) private var scale
    let device: Device
    @State private var from: CGPoint?
    @State private var began = Date()

    var body: some View {
        let hello = device.hello!
        GeometryReader { space in
            let edge = 44.0
            let size = CGSize(width: hello.width, height: hello.height)
            let fit = min((space.size.width - 2 * edge - 40) / size.width, (space.size.height - 2 * edge - 40) / size.height)
            let times = model.zoom == .actual ? 1 / scale : max(0.1, min(fit, 1.6))
            let screen = CGSize(width: size.width * times, height: size.height * times)
            ScrollView([.horizontal, .vertical]) {
                ZStack {
                    Bezel(round: hello.round, screen: screen)
                    content(hello, screen, times)
                }
                .frame(width: max(space.size.width, screen.width + 2 * edge), height: max(space.size.height, screen.height + 2 * edge))
            }
            .scrollDisabled(model.zoom == .fit)
            .scrollIndicators(model.zoom == .fit ? .never : .automatic)
        }
        .background { Backdrop() }
        .overlay(alignment: .bottom) { Actions(device: device).padding(.bottom, 14) }
        .overlay(alignment: .topTrailing) {
            if device.measuring { Label("Measuring", systemImage: "gauge.with.needle").font(.callout).padding(.horizontal, 12).padding(.vertical, 7).background(.regularMaterial, in: Capsule()).padding(14) }
        }
    }

    @ViewBuilder private func content(_ hello: Hello, _ screen: CGSize, _ times: Double) -> some View {
        let shape = hello.round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        ZStack {
            Color.black
            if let image = device.image {
                Image(decorative: image, scale: 1).resizable().interpolation(times * scale == 1 ? .none : .high).antialiased(true)
            } else {
                ProgressView().controlSize(.small).colorScheme(.dark)
            }
            ForEach(device.touches) { Ripple(touch: $0, times: times) }
        }
        .frame(width: screen.width, height: screen.height)
        .clipShape(shape)
        .contentShape(shape)
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { _ in if from == nil { from = .zero; began = Date() } }
            .onEnded { g in
                from = nil
                func point(_ p: CGPoint) -> CGPoint {
                    CGPoint(x: min(max(p.x / times, 0), Double(hello.width - 1)), y: min(max(p.y / times, 0), Double(hello.height - 1)))
                }
                let ms = Int(Date().timeIntervalSince(began) * 1000), still = hypot(g.translation.width, g.translation.height) < 4
                let a = point(g.startLocation), b = still ? a : point(g.location)
                Task { do { try await device.drag(from: a, to: b, ms: max(ms, 60)) } catch { model.trouble = error.localizedDescription } }
            })
        .accessibilityElement()
        .accessibilityLabel("Screen of \(device.name)")
        .accessibilityAddTraits(.isImage)
    }
}

private struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        RadialGradient(colors: scheme == .dark ? [Color(white: 0.17), Color(white: 0.09)] : [Color(white: 0.99), Color(white: 0.90)], center: .center, startRadius: 40, endRadius: 720)
            .ignoresSafeArea()
    }
}

private struct Bezel: View {
    let round: Bool
    let screen: CGSize

    var body: some View {
        let rim = max(10, min(screen.width, screen.height) * 0.045)
        let shape = round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 6 + rim, style: .continuous))
        shape
            .fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.07)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay { shape.stroke(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.04), .white.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1) }
            .frame(width: screen.width + 2 * rim, height: screen.height + 2 * rim)
            .shadow(color: .black.opacity(0.35), radius: 30, y: 18)
            .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
    }
}

private struct Ripple: View {
    let touch: Device.Touch
    let times: Double
    @State private var moved = false
    @State private var gone = false

    var body: some View {
        let at = moved ? touch.to : touch.from
        Circle()
            .fill(.white.opacity(0.35))
            .overlay { Circle().strokeBorder(.white.opacity(0.9), lineWidth: 2) }
            .frame(width: 34, height: 34)
            .scaleEffect(gone ? 1.7 : 1)
            .opacity(gone ? 0 : 1)
            .position(x: at.x * times, y: at.y * times)
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.linear(duration: Double(touch.ms) / 1000)) { moved = true }
                withAnimation(.easeOut(duration: 0.45).delay(Double(touch.ms) / 1000)) { gone = true }
            }
    }
}

private struct Actions: View {
    @Environment(Model.self) private var model
    let device: Device

    var body: some View {
        if let actions = device.hello?.actions, !actions.isEmpty {
            HStack(spacing: 18) {
                ForEach(actions, id: \.self) { name in
                    Button(name) { Task { do { try await device.run(action: name) } catch { model.trouble = error.localizedDescription } } }
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
        }
    }
}

private struct Waiting: View {
    @Environment(Model.self) private var model
    let device: Device

    var body: some View {
        switch device.state {
        case .busy:
            empty("Another app is using this board", "lock", "Close the serial monitor or flasher that has its port. Boardglass connects by itself when it's free.")
        case .released(let why):
            empty("Port released", "cable.connector.slash", "\(why). Other programs can use the board now.") { Button("Connect") { device.reconnect() }.buttonStyle(.borderedProminent) }
        case .gone where device.isSimulator:
            empty("The simulator stopped", "display", device.logs.last?.text ?? "") {
                Button("Start Again") { device.reconnect() }.buttonStyle(.borderedProminent)
                Button("Remove") { model.hub.forget(device) }
            }
        case .gone:
            empty("Disconnected", "cable.connector.slash", "Plug it in again and it carries on.") { Button("Remove") { model.hub.forget(device) } }
        case .failed(let why):
            empty("Can't connect", "exclamationmark.triangle", why) { Button("Try Again") { device.reconnect() } }
        default:
            ProgressView("Connecting…")
        }
    }

    private func empty(_ title: String, _ icon: String, _ text: String, @ViewBuilder actions: () -> some View = { EmptyView() }) -> some View {
        ContentUnavailableView { Label(title, systemImage: icon) } description: { Text(text) } actions: { actions() }
    }
}

/// A board whose firmware doesn't have the library: it works, its log is below, and this is how to see its screen.
private struct SetupView: View {
    let device: Device
    @State private var way = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 16) {
                    Image(systemName: "cpu").font(.system(size: 34, weight: .light)).foregroundStyle(Look.accent)
                        .frame(width: 68, height: 68).background(Look.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(device.name) is connected").font(.title2.weight(.semibold))
                        Text(device.announced ? "Its firmware has Boardglass but isn't answering. The log below shows how far it got." : "Its log is below. To see and touch its screen, add a small library to its firmware.").foregroundStyle(.secondary)
                    }
                }
                Picker("", selection: $way) { Text("Ask Your Agent").tag(0); Text("ESP-IDF").tag(1); Text("Arduino").tag(2) }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 380)
                Snippet(text: [Boardglass.prompt, Boardglass.idf, Boardglass.arduino][way], code: way > 0)
                HStack {
                    Link("All the steps", destination: URL(string: Boardglass.home + "#add-the-library")!)
                    Spacer()
                    if device.port?.bridge != nil {
                        Picker("Speed", selection: Binding(get: { device.baud }, set: { device.baud = $0 })) {
                            ForEach([115_200, 230_400, 460_800, 921_600], id: \.self) { Text(verbatim: "\($0)").tag($0) }
                        }.fixedSize()
                    }
                    Button("I've Flashed It") { device.lookAgain() }
                }
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(36)
            .frame(maxWidth: .infinity)
        }
        .background { Backdrop() }
    }
}

struct Snippet: View {
    let text: String
    var code = true
    @State private var copied = false

    var body: some View {
        Text(text)
            .font(code ? .system(.callout, design: .monospaced) : .body)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14).padding(.trailing, 34)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator) }
            .overlay(alignment: .topTrailing) {
                Button {
                    copy(text)
                    withAnimation { copied = true }
                    Task { try? await Task.sleep(for: .seconds(1.4)); withAnimation { copied = false } }
                } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc").contentTransition(.symbolEffect(.replace)).frame(width: 22, height: 22).contentShape(Rectangle()) }
                .buttonStyle(.borderless).padding(9).help("Copy").accessibilityLabel("Copy")
            }
    }
}

private struct LogView: View {
    let device: Device
    @State private var filter = ""

    var body: some View {
        let lines = filter.isEmpty ? device.logs : device.logs.filter { $0.text.localizedCaseInsensitiveContains(filter) }
        VStack(spacing: 0) {
            HStack {
                Label("Log", systemImage: "text.alignleft").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                TextField("Filter", text: $filter).textFieldStyle(.roundedBorder).controlSize(.small).frame(width: 180)
                Button { copy(lines.map(\.text).joined(separator: "\n")) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless).help("Copy the log").disabled(lines.isEmpty)
            }
            .padding(.horizontal, 14).padding(.vertical, 7)
            Divider()
            if lines.isEmpty {
                Text(filter.isEmpty ? "Nothing printed yet." : "No lines with \"\(filter)\".").font(.callout).foregroundStyle(.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(lines) { line in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(line.at, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second()).foregroundStyle(.tertiary)
                                Text(line.text).foregroundStyle(Self.color(line.text)).textSelection(.enabled)
                            }
                        }
                    }
                    .font(.system(size: 11.5, design: .monospaced))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
            }
        }
        .background(.background)
    }

    /// ESP-IDF starts its lines with E and W.
    static func color(_ text: String) -> Color {
        if text.hasPrefix("E (") || text.localizedCaseInsensitiveContains("guru meditation") { return Look.coral }
        return text.hasPrefix("W (") ? .orange : .primary
    }
}
