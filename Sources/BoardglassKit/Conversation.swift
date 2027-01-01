import Foundation

/// Questions and answers over a wire. Every question has a number, so an answer that comes late is never taken for another's.
public final class Conversation: @unchecked Sendable {
    public struct Answer: Sendable {
        public var text: String
        public var data: [String]
        public var pixels: Data
    }

    public enum Failure: LocalizedError, Equatable {
        case refused(String), silent, gone

        public var errorDescription: String? {
            switch self {
            case .refused(let why): "The device said: \(why)"
            case .silent: "The device didn't answer in time."
            case .gone: "The device was disconnected."
            }
        }
    }

    public enum Event: Sendable {
        case log(String), ready, stats(Stats), ended
    }

    private struct Open {
        var answer = Answer(text: "", data: [], pixels: Data())
        let then: CheckedContinuation<Answer, Error>
    }

    private let lock = NSLock()
    private var open: [Int: Open] = [:]
    private var last = 0
    private var over = false
    private var wire: Wire!
    private let onEvent: @Sendable (Event) -> Void

    public init(input: Int32, output: Int32, onEvent: @escaping @Sendable (Event) -> Void) {
        self.onEvent = onEvent
        wire = Wire(input: input, output: output, onLine: { [weak self] in self?.take($0) }, onEnd: { [weak self] in self?.end() })
    }

    public func start() { wire.start() }
    public func close() { wire.close() }

    public func ask(_ command: String, wait: Double = 4) async throws -> Answer {
        let id = lock.withLock { last += 1; return last }
        return try await withCheckedThrowingContinuation { then in
            let gone = lock.withLock { () -> Bool in
                if !over { open[id] = Open(then: then) }
                return over
            }
            if gone { then.resume(throwing: Failure.gone); return }
            wire.send("@bg \(id) \(command)")
            DispatchQueue.global().asyncAfter(deadline: .now() + wait) { [weak self] in self?.finish(id, .failure(Failure.silent)) }
        }
    }

    private func finish(_ id: Int, _ result: Result<String, Error>) {
        guard var it = lock.withLock({ open.removeValue(forKey: id) }) else { return }
        switch result {
        case .success(let text): it.answer.text = text; it.then.resume(returning: it.answer)
        case .failure(let why): it.then.resume(throwing: why)
        }
    }

    private func take(_ text: String) {
        switch Line(text) {
        case .log(let line): onEvent(.log(line))
        case .ready: onEvent(.ready)
        case .stats(let stats): onEvent(.stats(stats))
        case .data(let id, let json): lock.withLock { open[id]?.answer.data.append(json) }
        case .pixels(let id, let bytes): lock.withLock { open[id]?.answer.pixels.append(bytes) }
        case .done(let id, let json): finish(id, .success(json))
        case .refused(let id, let why): finish(id, .failure(Failure.refused(why)))
        case .junk: break
        }
    }

    private func end() {
        let left = lock.withLock { () -> [Open] in
            over = true
            defer { open = [:] }
            return Array(open.values)
        }
        for it in left { it.then.resume(throwing: Failure.gone) }
        onEvent(.ended)
    }
}
