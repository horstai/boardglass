import Darwin
import Foundation

/// Two file descriptors with text lines on them: a serial port, or a simulator's stdin and stdout.
public final class Wire: @unchecked Sendable {
    public struct Failure: LocalizedError, Equatable {
        public var errorDescription: String?
        public var busy = false
    }

    private let queue = DispatchQueue(label: "boardglass.wire", qos: .userInitiated)
    private let writing = DispatchQueue(label: "boardglass.wire.out", qos: .userInitiated)
    private let input: Int32, output: Int32
    private var source: DispatchSourceRead?
    private var rest = Data()
    private var closed = false
    private let lock = NSLock()
    private let onLine: @Sendable (String) -> Void
    private let onEnd: @Sendable () -> Void

    init(input: Int32, output: Int32, onLine: @escaping @Sendable (String) -> Void, onEnd: @escaping @Sendable () -> Void) {
        self.input = input
        self.output = output
        self.onLine = onLine
        self.onEnd = onEnd
        _ = fcntl(input, F_SETFL, fcntl(input, F_GETFL) | O_NONBLOCK)
    }

    func start() {
        let source = DispatchSource.makeReadSource(fileDescriptor: input, queue: queue)
        source.setEventHandler { [weak self] in self?.read() }
        let input = input, output = output
        source.setCancelHandler { [writing] in
            writing.async {
                Darwin.close(input)
                if output != input { Darwin.close(output) }
            }
        }
        self.source = source
        source.resume()
    }

    private func read() {
        var buffer = [UInt8](repeating: 0, count: 16384)
        let n = Darwin.read(input, &buffer, buffer.count)
        if n < 0, errno == EAGAIN || errno == EINTR { return }
        guard n > 0 else { close(); return }
        rest.append(contentsOf: buffer[0..<n])
        while let end = rest.firstIndex(of: 10) {
            var line = rest[rest.startIndex..<end]
            if line.last == 13 { line = line.dropLast() }
            onLine(String(decoding: line, as: UTF8.self))
            rest = Data(rest[rest.index(after: end)...])
        }
        if rest.count > 65536 { rest.removeAll() }   // not text: the wrong speed, or something else entirely
    }

    func send(_ line: String) {
        writing.async { [self] in
            guard !isClosed else { return }
            var bytes = Array((line + "\n").utf8)[...]
            let until = Date().addingTimeInterval(2)
            while !bytes.isEmpty, Date() < until {
                let n = bytes.withUnsafeBytes { Darwin.write(output, $0.baseAddress, $0.count) }
                if n > 0 { bytes = bytes.dropFirst(n) } else if errno == EAGAIN { usleep(2000) } else { return }
            }
        }
    }

    private var isClosed: Bool { lock.withLock { closed } }

    public func close() {
        let first = lock.withLock { defer { closed = true }; return !closed }
        guard first else { return }
        source?.cancel()
        onEnd()
    }

    /// Opens a serial port without restarting the board, and for this app alone: two readers would each get half.
    static func openPort(_ path: String, baud: Int) throws -> Int32 {
        let fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { throw Failure(errorDescription: String(cString: strerror(errno)), busy: errno == EBUSY) }
        guard ioctl(fd, TIOCEXCL) == 0 else {
            Darwin.close(fd)
            throw Failure(errorDescription: "The port can't be used.")
        }
        var t = termios()
        tcgetattr(fd, &t)
        cfmakeraw(&t)
        t.c_cflag |= tcflag_t(CLOCAL | CREAD)
        t.c_cflag &= ~tcflag_t(HUPCL | CRTSCTS)   // closing it doesn't pull the lines that restart a board
        cfsetspeed(&t, speed_t(min(baud, 230_400)))
        tcsetattr(fd, TCSANOW, &t)
        if baud > 230_400 {                       // IOSSIOSPEED, which Swift can't import
            var speed = speed_t(baud)
            _ = ioctl(fd, 0x8008_5402, &speed)
        }
        return fd
    }
}
