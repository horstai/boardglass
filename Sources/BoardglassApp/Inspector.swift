import BoardglassKit
import Charts
import SwiftUI

struct Inspector: View {
    let device: Device

    var body: some View {
        VStack(spacing: 0) {
        Color.clear.frame(height: 1)     // keeps the scroll view off the toolbar, or macOS insets it twice
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if device.state == .live {
                    SpeedCard(device: device)
                    FramesCard(device: device)
                    if device.beats.contains(where: { $0.heap != nil }) { MemoryCard(device: device) }
                }
                AboutCard(device: device)
                ActivityCard(device: device)
            }
            .padding(18)
        }
        }
    }
}

private struct Card<Content: View>: View {
    let title: String, icon: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Frames a second while something moves. A still screen leaves a gap in the line, not a zero.
private struct SpeedCard: View {
    let device: Device
    private struct Point: Identifiable { let id: Int; let ago: Double; let fps: Double; let run: Int }

    var body: some View {
        let now = device.beats.last?.at ?? Date()
        let beats = device.beats.filter { now.timeIntervalSince($0.at) <= 60 }
        let points = Self.points(beats, now)
        let moving = beats.last?.smoothness.flatMap { $0.frames >= 5 ? $0 : nil }     // a lone redraw isn't motion
        Card(title: "Frame Rate", icon: "gauge.with.dots.needle.67percent") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let fps = (moving ?? beats.last { ($0.smoothness?.frames ?? 0) >= 5 }?.smoothness)?.fps {
                    Text(fps, format: .number.precision(.fractionLength(0))).font(.system(size: 40, weight: .semibold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText()).foregroundStyle(moving == nil ? .secondary : .primary)
                    Text("fps").foregroundStyle(.secondary)
                } else {
                    Text("Still").font(.system(size: 40, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                }
                Spacer()
                if moving == nil, beats.contains(where: { ($0.smoothness?.frames ?? 0) >= 5 }) { Text("Nothing is moving").font(.caption).foregroundStyle(.secondary) }
            }
            .animation(.snappy, value: moving?.fps)
            Chart(points) { p in
                AreaMark(x: .value("Seconds", p.ago), y: .value("fps", p.fps), series: .value("Run", p.run))
                    .foregroundStyle(LinearGradient(colors: [Look.accent.opacity(0.28), Look.accent.opacity(0.02)], startPoint: .top, endPoint: .bottom)).interpolationMethod(.monotone)
                LineMark(x: .value("Seconds", p.ago), y: .value("fps", p.fps), series: .value("Run", p.run))
                    .foregroundStyle(Look.accent).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round)).interpolationMethod(.monotone)
            }
            .chartXScale(domain: -60...0, range: .plotDimension(endPadding: 6))
            .chartYScale(domain: 0...max(62, (points.map(\.fps).max() ?? 0) * 1.05))
            .chartYAxis { AxisMarks(position: .trailing, values: [0, 30, 60]) { AxisGridLine().foregroundStyle(.quaternary); AxisValueLabel() } }
            .chartXAxis { AxisMarks(values: [-60, -30, 0]) { v in AxisValueLabel(anchor: v.index == v.count - 1 ? .topTrailing : .topLeading) { if let s = v.as(Int.self) { Text(s == 0 ? "now" : "\(-s) s ago") } } } }
            .frame(height: 110)
            .accessibilityLabel("Frame rate over the last minute")
        }
    }

    private static func points(_ beats: [Beat], _ now: Date) -> [Point] {
        var run = 0, points: [Point] = []
        var near: [Smoothness] = []       // three reports make a point, or half a second's few frames make it jump
        for beat in beats {
            guard let s = beat.smoothness, s.frames >= 5 else { run += 1; near = []; continue }
            near = Array((near + [s]).suffix(3))
            let fps = near.reduce(0) { $0 + $1.fps * Double($1.frames) } / Double(near.reduce(0) { $0 + $1.frames })
            points.append(Point(id: beat.id, ago: beat.at.timeIntervalSince(now), fps: fps, run: run))
        }
        return points
    }
}

/// Each of the newest frames as a bar: how long after the one before it came.
private struct FramesCard: View {
    let device: Device
    private struct Bar: Identifiable { let id: Int; let ms: Double }

    var body: some View {
        let gaps = device.recent.compactMap(\.gap).suffix(90)
        let bars = gaps.enumerated().map { Bar(id: $0.offset, ms: min($0.element, 60)) }
        let s = Smoothness(device.recent)
        let work = device.recent.map(\.work).sorted()
        Card(title: "Frame Times", icon: "chart.bar.xaxis") {
            Chart {
                ForEach(bars) { bar in
                    RectangleMark(xStart: .value("From", Double(bar.id) - 0.35), xEnd: .value("To", Double(bar.id) + 0.35), yStart: .value("Zero", 0), yEnd: .value("ms", bar.ms))
                        .foregroundStyle(bar.ms <= 20 ? Look.accent : bar.ms <= 34 ? Look.amber : Look.coral)
                }
                RuleMark(y: .value("60 fps", 16.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(.secondary)
            }
            .chartXScale(domain: -1.0...90.0)
            .chartYScale(domain: 0...max(40, bars.map(\.ms).max() ?? 0))
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(position: .trailing, values: [16.7, 33.3]) { v in AxisValueLabel { Text(v.index == 0 ? "60 fps" : "30 fps") } } }
            .frame(height: 84)
            .accessibilityLabel("Time between the newest frames")
            HStack {
                Figure("Usual", s.map { ms($0.typicalMs) })
                Figure("Slowest", s.map { ms($0.slowestMs) })
                Figure("Drawing", work.isEmpty ? nil : ms(work[work.count / 2]))
                Figure("Late", s.map { "\($0.late)" })
            }
        }
    }

    private func ms(_ v: Double) -> String { String(format: v < 10 ? "%.1f ms" : "%.0f ms", v) }
}

private struct Figure: View {
    let name: String, value: String?
    init(_ name: String, _ value: String?) { self.name = name; self.value = value }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value ?? "–").font(.callout.weight(.medium)).monospacedDigit()
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MemoryCard: View {
    let device: Device
    private struct Point: Identifiable { let id: Int; let ago: Double; let kb: Double }

    var body: some View {
        let now = device.beats.last?.at ?? Date()
        let points = device.beats.filter { now.timeIntervalSince($0.at) <= 60 }.compactMap { b in b.heap.map { Point(id: b.id, ago: b.at.timeIntervalSince(now), kb: Double($0) / 1024) } }
        Card(title: "Free Memory", icon: "memorychip") {
            HStack {
                Figure("Now", points.last.map { size($0.kb) })
                Figure("Least ever", device.heapLeast.map { size(Double($0) / 1024) })
            }
            Chart(points) { LineMark(x: .value("Seconds", $0.ago), y: .value("KB", $0.kb)).foregroundStyle(.blue).interpolationMethod(.monotone) }
                .chartXScale(domain: -60...0).chartYScale(domain: .automatic(includesZero: false)).chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 44)
                .accessibilityLabel("Free memory over the last minute")
        }
    }

    private func size(_ kb: Double) -> String { kb >= 2048 ? String(format: "%.1f MB", kb / 1024) : String(format: "%.0f KB", kb) }
}

private struct AboutCard: View {
    let device: Device
    var body: some View {
        Card(title: "About", icon: "info.circle") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 6) {
                if let hello = device.hello {
                    row("Screen", "\(hello.width) x \(hello.height)\(hello.round ? ", round" : "")")
                    if !hello.version.isEmpty { row("Firmware", hello.version) }
                }
                if let chip = device.chip { row("Chip", chip) }
                if let port = device.port {
                    row("Port", (port.path as NSString).lastPathComponent)
                    if !port.serial.isEmpty { row("Serial", port.serial) }
                    if let bridge = port.bridge { row("USB chip", bridge) }
                }
                row("Agent ID", device.id)
            }
        }
    }

    private func row(_ name: String, _ value: String) -> some View {
        GridRow { Text(name).foregroundStyle(.secondary); Text(value).textSelection(.enabled).lineLimit(1).truncationMode(.middle) }.font(.callout)
    }
}

/// What agents did with this device, newest first.
private struct ActivityCard: View {
    @Environment(Model.self) private var model
    let device: Device

    var body: some View {
        let list = model.hub.activity.filter { $0.device == device.id }.suffix(6).reversed()
        if !list.isEmpty {
            Card(title: "Agent", icon: "sparkles") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(list)) { it in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: Self.icon(it.tool)).frame(width: 18).foregroundStyle(it.failed ? AnyShapeStyle(Look.amber) : AnyShapeStyle(Look.accent))
                            Text(it.summary).lineLimit(2)
                            Spacer(minLength: 4)
                            if it.running { ProgressView().controlSize(.mini) } else {
                                Text(it.at, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                        .font(.callout)
                    }
                }
            }
        }
    }

    static func icon(_ tool: String) -> String {
        switch tool {
        case "screenshot": "camera"
        case "read_screen": "text.viewfinder"
        case "tap": "hand.tap"
        case "swipe": "hand.draw"
        case "wait_for_text": "hourglass"
        case "measure_frame_rate": "gauge.with.needle"
        case "read_logs": "text.alignleft"
        case "release": "bolt"
        case "reconnect": "cable.connector"
        case "run_action": "button.programmable"
        default: "display"
        }
    }
}
