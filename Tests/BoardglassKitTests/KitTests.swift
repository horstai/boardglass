import XCTest
@testable import BoardglassKit

final class KitTests: XCTestCase {
    private func bytes(_ values: UInt16...) -> Data { Data(values.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }) }

    func testPictureUnpacksRunsAndSingles() throws {
        let p = try Picture(packed: bytes(3, 0xF800, 0x8002, 1, 2, 1, 0xFFFF), width: 3, height: 2)
        XCTAssertEqual(p.pixels, [0xF800, 0xF800, 0xF800, 1, 2, 0xFFFF])
        XCTAssertNotNil(p.png())
        XCTAssertNotNil(p.png(round: true))
    }

    func testDamagedPicturesAreRefused() {
        for bad in [Data(), Data([1]), bytes(6), bytes(0, 5), bytes(7, 5), bytes(5, 5), bytes(0x8006, 1, 2)] {
            XCTAssertThrowsError(try Picture(packed: bad, width: 3, height: 2))
        }
        XCTAssertThrowsError(try Picture(packed: Data(), width: 100_000, height: 100_000))
    }

    /// Pictures the demo pushed, some at half the size, and the checksum of what the reference decoder in tests/protocol_test.py makes of them.
    func testLivePicturesFromTheDemo() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Live.txt")
        var lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        let expected = String(lines.removeFirst())
        var canvas = LiveCanvas(width: 120, height: 120)
        for line in lines {
            let part = line.split(separator: " ").map(String.init)
            let picture = LivePicture(number: Int(part[0])!, packed: Data(base64Encoded: part[3])!, bytes: Int(part[1])!, crc: part[2])
            XCTAssertTrue(picture.isWhole)
            try canvas.apply(picture.packed)
        }
        let bytes = Data(canvas.pixels.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] })
        XCTAssertEqual(String(format: "%08x", crc32(bytes)), expected)
    }

    func testDamagedLivePicturesAreRefused() {
        XCTAssertFalse(LivePicture(number: 0, packed: Data([1, 2]), bytes: 3, crc: "0").isWhole)
        XCTAssertFalse(LivePicture(number: 0, packed: Data([1, 2]), bytes: 2, crc: "0").isWhole)
        func part(_ step: UInt8, _ x: UInt8, _ y: UInt8, _ w: UInt8, _ h: UInt8, _ rest: [UInt8]) -> Data { Data([step, x, 0, y, 0, w, 0, h, 0] + rest) }
        var canvas = LiveCanvas(width: 4, height: 4)
        XCTAssertNoThrow(try canvas.apply(part(1, 0, 0, 4, 4, [0xFE, 0, 0xF8, 14])))
        XCTAssertEqual(canvas.pixels, [UInt16](repeating: 0xF800, count: 16))
        for bad in [Data([1]), part(3, 0, 0, 1, 1, [0]), part(1, 3, 0, 2, 1, [1]), part(1, 0, 0, 0, 1, []), part(1, 0, 0, 2, 1, [2]), part(1, 0, 0, 2, 1, [0]), part(1, 0, 0, 1, 1, [0xFE, 1]), part(1, 0, 0, 1, 1, [0xFF])] {
            XCTAssertThrowsError(try canvas.apply(bad), "\(Array(bad))")
        }
    }

    func testPictureLines() {
        XCTAssertEqual(Line("@bg ! : AQI="), .live(Data([1, 2])))
        XCTAssertEqual(Line("@bg ! picture {\"number\":3,\"bytes\":2,\"crc\":\"0a\"}"), .picture(number: 3, bytes: 2, crc: "0a"))
        XCTAssertEqual(Line("@bg ! picture {"), .junk)
    }

    func testChecksum() { XCTAssertEqual(crc32(Data("123456789".utf8)), 0xCBF4_3926) }

    func testLines() {
        XCTAssertEqual(Line("I (312) wifi: up"), .log("I (312) wifi: up"))
        XCTAssertEqual(Line("@bg 7 ok"), .done(id: 7, ""))
        XCTAssertEqual(Line("@bg 7 ok {\"a\":1}"), .done(id: 7, "{\"a\":1}"))
        XCTAssertEqual(Line("half a log line@bg 8 err no such action"), .refused(id: 8, "no such action"))
        XCTAssertEqual(Line("@bg 9 : AQI="), .pixels(id: 9, Data([1, 2])))
        XCTAssertEqual(Line("@bg ! ready"), .ready)
        for junk in ["@bg ", "@bg x ok", "@bg 9 : ***", "@bg ! stats {", "@bg 3"] { XCTAssertEqual(Line(junk), .junk, junk) }
    }

    func testStillnessIsNotSlow() {
        XCTAssertNil(Smoothness([Frame(gap: nil, work: 4)]))
        let s = Smoothness([Frame(gap: nil, work: 4), Frame(gap: 20, work: 4), Frame(gap: 30, work: 9)])!
        XCTAssertEqual(s.fps, 40, accuracy: 0.01)
        XCTAssertEqual(s.late, 1)
    }

    func testAUSBResetNamesOneDeviceOnly() {
        let port = BoardglassKit.Port(path: "/dev/cu.none", vendor: 0x303A, product: 0x1001, productName: "JTAG", serial: "AA:BB:CC:DD:EE:02")
        let it = USB.Found(vendor: 0x303A, product: 0x1001, serial: "AA:BB:CC:DD:EE:02")
        let others = [USB.Found(vendor: 0x303A, product: 0x1001, serial: "AA:BB:CC:DD:EE:01"), USB.Found(vendor: 0x2109, product: 0x0817, serial: "000000000"),
                      USB.Found(vendor: 0x10C4, product: 0x1001, serial: "AA:BB:CC:DD:EE:02")]
        XCTAssertEqual(USB.pick(others + [it], for: port), 3)
        XCTAssertNil(USB.pick(others, for: port))
        XCTAssertNil(USB.pick([it, it], for: port))
        for serial in ["", "1234", "0000000000000000"] {
            var nameless = port
            nameless.serial = serial
            XCTAssertNil(USB.pick([USB.Found(vendor: 0x303A, product: 0x1001, serial: serial)], for: nameless), serial)
        }
    }

    func testChipFromItsBootLog() {
        XCTAssertEqual(Device.chip(in: "ESP-ROM:esp32s3-20210327"), "ESP32-S3")
        XCTAssertEqual(Device.chip(in: "ESP-ROM:esp32c6-20220919"), "ESP32-C6")
        XCTAssertEqual(Device.chip(in: "ets Jun  8 2016 00:22:57"), "ESP32")
        XCTAssertNil(Device.chip(in: "hello"))
    }

    @MainActor func testTwoBoardsAreTwoDevicesAndKeepTheirName() {
        let hub = Hub()
        func port(_ path: String, _ serial: String) -> BoardglassKit.Port { BoardglassKit.Port(path: path, vendor: 0xFFFF, product: 1, productName: "Gadget", serial: serial) }
        hub.see([port("/dev/cu.none1", "AA:BB:CC:DD:EE:01"), port("/dev/cu.none2", "AA:BB:CC:DD:EE:02")])
        XCTAssertEqual(hub.boards.map(\.id), ["board-ee01", "board-ee02"])
        hub.see([port("/dev/cu.none2", "AA:BB:CC:DD:EE:02")])
        XCTAssertEqual(hub.boards.map(\.state), [.gone, .released("It may not be a board. Connect it if it is")])
        hub.see([port("/dev/cu.none9", "AA:BB:CC:DD:EE:01"), port("/dev/cu.none2", "AA:BB:CC:DD:EE:02")])
        XCTAssertEqual(hub.boards.count, 2)
        XCTAssertEqual(hub.boards[0].port?.path, "/dev/cu.none9")
        for device in hub.devices { device.disconnect() }
    }

    func testAgentSpeaksMCP() async throws {
        let agent = Agent()
        let hello = await agent.answer(["id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]])
        XCTAssertEqual((hello?["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-06-18")
        let none = await agent.answer(["method": "notifications/initialized"])
        XCTAssertNil(none)
        let tools = await agent.answer(["id": 2, "method": "tools/list"])
        XCTAssertEqual(((tools?["result"] as? [String: Any])?["tools"] as? [Any])?.count, Tool.all.count)
        let wrong = await agent.answer(["id": 3, "method": "tools/call", "params": ["name": "explode"]])
        XCTAssertNotNil(wrong?["error"])
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: tools!))
    }

    func testRunReportsFailureAndTime() async throws {
        let ok = try await Agent.run(["sh", "-c", "echo $ESPPORT"], in: "/tmp", port: "/dev/x", seconds: 5)
        XCTAssertEqual(ok.status, 0); XCTAssertEqual(ok.output, "/dev/x\n")
        let bad = try await Agent.run(["sh", "-c", "echo no; exit 3"], in: "/tmp", port: "", seconds: 5)
        XCTAssertEqual(bad.status, 3)
        let slow = try await Agent.run(["sleep", "30"], in: "/tmp", port: "", seconds: 1)
        XCTAssertTrue(slow.output.contains("Stopped after"))
    }
}

/// With the demo simulator, the whole way an agent goes. Set BOARDGLASS_DEMO to its path.
final class DemoTests: XCTestCase {
    @MainActor func testTheLoop() async throws {
        guard let demo = ProcessInfo.processInfo.environment["BOARDGLASS_DEMO"] else { throw XCTSkip("BOARDGLASS_DEMO isn't set") }
        let hub = Hub(), desk = Desk(hub: hub, demo: demo)
        defer { hub.stop() }
        func call(_ tool: String, _ a: [String: Any] = [:]) async throws -> String {
            try await desk.call(tool, Arguments(a)).compactMap { if case .text(let t) = $0 { t } else { nil } }.joined()
        }
        _ = try await call("start_simulator")
        let shot = try await desk.call("screenshot", Arguments([:]))
        XCTAssertTrue(shot.contains { if case .png(let d) = $0 { d.count > 3000 } else { false } })
        for _ in 0..<2 {
            _ = try await call("swipe", ["from_x": 380, "from_y": 233, "to_x": 80, "to_y": 233])
            try await Task.sleep(for: .milliseconds(700))
        }
        _ = try await call("tap", ["text": "Tap to start"])
        _ = try await call("wait_for_text", ["text": "tap to pause", "seconds": 3])
        let log = try await call("read_logs", ["contains": "timer"])
        XCTAssertTrue(log.contains("running"), log)
        let speed = try await call("measure_frame_rate", ["seconds": 2, "from_x": 380, "from_y": 233, "to_x": 80, "to_y": 233])
        XCTAssertTrue(speed.contains("fps_while_moving"), speed)
        for (tool, wrong) in [("tap", ["x": 900, "y": 5]), ("tap", ["text": "Nowhere"]), ("run_action", ["name": "Boom"]), ("screenshot", ["device": "toaster"])] as [(String, [String: Any])] {
            do { _ = try await call(tool, wrong); XCTFail("\(tool) \(wrong) was allowed") } catch {}
        }
        XCTAssertEqual(hub.activity.filter(\.failed).count, 4)
        _ = try await call("stop_simulator", ["device": "demo"])
        XCTAssertTrue(hub.devices.isEmpty)
    }

    @MainActor func testADeviceWithoutLivePicturesIsStillMirrored() async throws {
        let old = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("old_device.py").path
        let hub = Hub(), desk = Desk(hub: hub, demo: nil)
        defer { hub.stop() }
        _ = try await desk.call("start_simulator", Arguments(["command": ["python3", old]]))
        let device = try XCTUnwrap(hub.devices.first)
        _ = try await desk.call("screenshot", Arguments([:]))
        for _ in 0..<50 where device.image == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(device.image)
        XCTAssertTrue(device.logs.contains { $0.text == "I (1) app: half of a line, and the rest" }, "\(device.logs.map(\.text))")
    }

    @MainActor func testASimulatorThatIsNoneSaysWhy() async {
        let desk = Desk(hub: Hub(), demo: nil)
        do {
            _ = try await desk.call("start_simulator", Arguments(["command": ["sh", "-c", "echo broken >&2; exit 4"]]))
            XCTFail("it started")
        } catch { XCTAssertTrue(error.localizedDescription.contains("broken"), error.localizedDescription) }
    }
}
