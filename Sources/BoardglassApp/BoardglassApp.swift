import AppKit
import BoardglassKit
import SwiftUI

@main
struct BoardglassApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    @State private var model = Model.shared

    var body: some Scene {
        Window("Boardglass", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 860, minHeight: 560)
        }
        .defaultSize(width: 1240, height: 800)
        .windowToolbarStyle(.unified)
        .commands {
            if let updates = Updates.shared { CommandGroup(after: .appInfo) { UpdateCommands(updates: updates) } }
            CommandGroup(replacing: .newItem) {
                Button("New Simulator…") { model.sheet = .simulator }.keyboardShortcut("n")
                Button("Connect Your Agent…") { model.sheet = .agent }.keyboardShortcut("k")
            }
            CommandMenu("Device") {
                Button("Copy Screenshot") { model.copyScreenshot() }.keyboardShortcut("c", modifiers: [.command, .shift]).disabled(model.selected?.image == nil)
                Button("Save Screenshot…") { model.saveScreenshot() }.keyboardShortcut("s").disabled(model.selected?.image == nil)
                Divider()
                Button("Actual Size") { model.zoom = .actual }.keyboardShortcut("1")
                Button("Fit in Window") { model.zoom = .fit }.keyboardShortcut("0")
                Divider()
                Button("Reconnect") { model.selected?.reconnect() }.keyboardShortcut("r").disabled(model.selected == nil)
                Button("Release Port") { model.selected?.release("You released it") }.disabled(model.selected?.port == nil)
            }
            CommandGroup(replacing: .help) { Link("Boardglass on GitHub", destination: URL(string: Boardglass.home)!) }
        }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        // For screenshots: BOARDGLASS_APPEARANCE=light or dark, whatever the Mac is set to.
        if let wanted = ProcessInfo.processInfo.environment["BOARDGLASS_APPEARANCE"] { NSApp.appearance = NSAppearance(named: wanted == "light" ? .aqua : .darkAqua) }
        MainActor.assumeIsolated {
            Model.shared.start()
            _ = Updates.shared
        }
        // For stills and footage: BOARDGLASS_SCREEN=retina puts the window on a screen with two pixels to the point, if there is one.
        if ProcessInfo.processInfo.environment["BOARDGLASS_SCREEN"] == "retina" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard let screen = NSScreen.screens.first(where: { $0.backingScaleFactor >= 2 }), let window = NSApp.windows.first(where: \.isVisible) else { return }
                let room = screen.visibleFrame, size = NSSize(width: min(1240, room.width), height: min(800, room.height))
                window.setFrame(NSRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height), display: true)
            }
        }
    }
    func applicationWillTerminate(_ notification: Notification) { MainActor.assumeIsolated { Model.shared.stop() } }
    // Agents go on working with the window closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@MainActor @Observable
final class Model {
    static let shared = Model()

    enum Sheet: String, Identifiable { case agent, simulator; var id: String { rawValue } }
    enum Zoom { case fit, actual }

    let hub = Hub()
    let desk: Desk
    @ObservationIgnored private var server: HubServer?
    var selection: String? { didSet { show() } }
    var sheet: Sheet?
    var zoom = Zoom.fit
    var trouble: String?
    var agentsTrouble: String?
    var copied = false

    private init() {
        desk = Desk(hub: hub, demo: Self.demo)
    }

    /// Next to the app's other resources, or where a build from source leaves it.
    private static var demo: String? {
        let here = [Bundle.main.resourceURL?.appendingPathComponent("bin/boardglass-demo").path, ProcessInfo.processInfo.environment["BOARDGLASS_DEMO"],
                    FileManager.default.currentDirectoryPath + "/build/demo/boardglass-demo"]
        return here.compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    var selected: Device? { hub.device(selection) }

    func start() {
        let env = ProcessInfo.processInfo.environment
        if env["BOARDGLASS_PORTS"] != "off" { hub.start() }     // off: simulators only, for screenshots
        let server = HubServer(desk: desk)
        do { try server.start(); self.server = server } catch { agentsTrouble = error.localizedDescription }
        let sizes = env["BOARDGLASS_SIMULATORS"]?.split(separator: ",") ?? [], names = sizes.count
        for name in sizes { startDemo(size: String(name), round: name == "466x466", name: names == 1 ? "Demo" : nil) }
        sheet = env["BOARDGLASS_SHEET"].flatMap(Sheet.init(rawValue:))
        if let id = env["BOARDGLASS_SELECT"] { Task { try? await Task.sleep(for: .seconds(3)); selection = id } }
    }

    func stop() {
        server?.stop()
        hub.stop()
    }

    private func show() { for device in hub.devices { device.seen = device.id == selection } }

    /// The first device that comes is shown by itself.
    func settle() {
        if selected == nil { selection = hub.devices.first { $0.state == .live }?.id ?? hub.devices.first?.id }
        show()     // the selected one may only just have come
    }

    func startDemo(size: String, round: Bool, name: String? = nil) {
        do { selection = hub.start(try desk.demo(size: size, round: round, name: name ?? "Demo \(size)")).id } catch { trouble = error.localizedDescription }
    }

    func copyScreenshot() {
        shoot { _, png in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setData(png, forType: .png)
            withAnimation { self.copied = true }
            Task { try? await Task.sleep(for: .seconds(1.4)); withAnimation { self.copied = false } }
        }
    }

    func saveScreenshot() {
        shoot { device, png in
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "\(device.name).png"
            panel.allowedContentTypes = [.png]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do { try png.write(to: url) } catch { self.trouble = error.localizedDescription }
        }
    }

    /// A screenshot is asked for whole: what is mirrored may be at half the size while it moves.
    private func shoot(_ then: @escaping @MainActor (Device, Data) -> Void) {
        guard let device = selected else { return }
        Task {
            do {
                if let png = try await device.screenshot().png(round: device.hello?.round ?? false) { then(device, png) }
            } catch { trouble = error.localizedDescription }
        }
    }
}

enum Look {
    static let mint = Color(red: 0.24, green: 0.86, blue: 0.71)
    static let accent = Color(red: 0.13, green: 0.66, blue: 0.56)
    static let amber = Color(red: 1, green: 0.72, blue: 0.30)
    static let coral = Color(red: 1, green: 0.42, blue: 0.37)
}
