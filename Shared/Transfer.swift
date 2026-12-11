import Foundation
import Network

struct TransferHeader: Codable, Sendable {
    static let maximumSize: Int64 = 5_000_000_000
    let operation: String
    let id: UUID
    let name: String?
    let length: Int64?
    let throwSide: Double?
    let timing: ThrowTiming?

    static var handshake: Self {
        Self(operation: "pair", id: UUID(), name: nil, length: nil)
    }

    static var clockProbe: Self {
        Self(operation: "clock", id: UUID(), name: nil, length: nil)
    }

    init(id: UUID, file: URL) throws {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize,
              size >= 0, size <= Self.maximumSize else { throw FlickError.invalidFile }
        self.init(operation: "file", id: id, name: file.lastPathComponent, length: Int64(size))
    }

    func withThrow(side: Double, timing: ThrowTiming? = nil) -> Self {
        Self(operation: operation, id: id, name: name, length: length,
             throwSide: side.isFinite ? min(max(side, -1), 1) : 0, timing: timing)
    }

    private init(
        operation: String, id: UUID, name: String?, length: Int64?,
        throwSide: Double? = nil, timing: ThrowTiming? = nil
    ) {
        self.operation = operation
        self.id = id
        self.name = name
        self.length = length
        self.throwSide = throwSide
        self.timing = timing
    }
}

struct ThrowTiming: Codable, Sendable {
    let startedAt: Double
    let departureDelay: Double
    let clock: ThrowClock?

    var macHandoff: Double? {
        guard startedAt.isFinite, (0.2...0.55).contains(departureDelay),
              let clock, clock.offset.isFinite, (0...0.18).contains(clock.uncertainty)
        else { return nil }
        return startedAt + departureDelay + clock.offset
    }
}

struct ThrowClock: Codable, Sendable {
    let offset: Double
    let uncertainty: Double
}

struct ThrowClockReply: Codable, Sendable {
    let id: UUID
    let receivedAt: Double
    let repliedAt: Double
}

struct TransferReply: Codable, Sendable {
    let id: UUID
    let mac: String
    let saved: Bool
}

/// One framed request per encrypted connection, with a timeout refreshed on progress.
actor TransferStream {
    static let block = 512 * 1024
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "local.flick.connection")
    private var ready: CheckedContinuation<Void, any Error>?
    private var watchdog: Task<Void, Never>?
    private var timedOut = false
    private var closed = false

    init(_ connection: NWConnection) { self.connection = connection }

    func start() async throws {
        guard !closed else { throw FlickError.disconnected }
        refreshTimeout(seconds: 12)
        try await withCheckedThrowingContinuation { continuation in
            ready = continuation
            connection.stateUpdateHandler = { [weak self] state in
                Task { await self?.didUpdate(state) }
            }
            connection.start(queue: queue)
        }
    }

    private func didUpdate(_ state: NWConnection.State) {
        guard let ready else { return }
        switch state {
        case .ready:
            self.ready = nil
            refreshTimeout()
            ready.resume()
        case .failed(let error):
            self.ready = nil
            ready.resume(throwing: error)
        case .cancelled:
            self.ready = nil
            ready.resume(throwing: timedOut ? FlickError.unavailable : FlickError.disconnected)
        default: break
        }
    }

    func close() {
        closed = true
        watchdog?.cancel()
        connection.cancel()
        let waiting = ready
        ready = nil
        waiting?.resume(throwing: FlickError.disconnected)
    }

    private func refreshTimeout(seconds: UInt64 = 30) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            await self?.expire()
        }
    }

    private func expire() {
        guard !Task.isCancelled else { return }
        timedOut = true
        connection.cancel()
    }

    func send(_ bytes: Data) async throws {
        guard !closed else { throw FlickError.disconnected }
        refreshTimeout()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(content: bytes, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }

    func readAvailable(upTo maximum: Int) async throws -> Data {
        guard !closed else { throw FlickError.disconnected }
        refreshTimeout()
        return try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: maximum) { data, _, _, error in
                if let error { continuation.resume(throwing: error) }
                else if let data, !data.isEmpty { continuation.resume(returning: data) }
                else { continuation.resume(throwing: FlickError.disconnected) }
            }
        }
    }

    func read(_ count: Int) async throws -> Data {
        var bytes = Data()
        while bytes.count < count {
            bytes.append(try await readAvailable(upTo: count - bytes.count))
        }
        return bytes
    }

    func writeMessage<T: Encodable & Sendable>(_ value: T) async throws {
        let payload = try JSONEncoder().encode(value)
        guard payload.count <= 4096 else { throw FlickError.invalidMessage }
        let prefix = UInt16(payload.count).bigEndian
        let frame = withUnsafeBytes(of: prefix) { Data($0) } + payload
        try await send(frame)
    }

    func readMessage<T: Decodable & Sendable>(_ type: T.Type) async throws -> T {
        let prefix = try await read(2)
        let size = Int(prefix[0]) * 256 + Int(prefix[1])
        guard (1...4096).contains(size) else { throw FlickError.invalidMessage }
        return try JSONDecoder().decode(type, from: await read(size))
    }
}

enum FlickClient {
    static func synchronize(_ stream: TransferStream) async throws -> ThrowClock? {
        let probe = TransferHeader.clockProbe
        let started = Date.now.timeIntervalSinceReferenceDate
        try await stream.writeMessage(probe)
        let reply = try await stream.readMessage(ThrowClockReply.self)
        let finished = Date.now.timeIntervalSinceReferenceDate
        guard reply.id == probe.id else { throw FlickError.invalidMessage }
        let roundTrip = finished - started - (reply.repliedAt - reply.receivedAt)
        let offset = ((reply.receivedAt - started) + (reply.repliedAt - finished)) / 2
        guard (-0.01...0.36).contains(roundTrip), abs(offset) <= 300 else { return nil }
        return ThrowClock(offset: offset, uncertainty: max(0, roundTrip) / 2)
    }

    static func exchange(
        pairing: Pairing, header: TransferHeader, file: URL? = nil,
        connection: NWConnection? = nil, prepared: TransferStream? = nil,
        progress: @Sendable (Double) async -> Void = { _ in }
    ) async throws -> TransferReply {
        let stream = prepared ?? TransferStream(connection ?? pairing.connect())
        return try await withTaskCancellationHandler {
            do {
                try Task.checkCancellation()
                if prepared == nil { try await stream.start() }
                try await stream.writeMessage(header)
                if let file, let length = header.length {
                    let input = try FileHandle(forReadingFrom: file)
                    defer { try? input.close() }
                    var sent: Int64 = 0
                    let reportInterval = max(Int64(TransferStream.block), length / 80)
                    var nextReport = reportInterval
                    while sent < length {
                        try Task.checkCancellation()
                        let count = Int(min(length - sent, Int64(TransferStream.block)))
                        guard let bytes = try input.read(upToCount: count), !bytes.isEmpty else {
                            throw FlickError.disconnected
                        }
                        try await stream.send(bytes)
                        sent += Int64(bytes.count)
                        if sent >= nextReport || sent == length {
                            nextReport = sent + reportInterval
                            await progress(Double(sent) / Double(length))
                        }
                    }
                }
                let reply = try await stream.readMessage(TransferReply.self)
                guard reply.id == header.id else { throw FlickError.invalidMessage }
                guard reply.saved else { throw FlickError.saveFailed }
                await stream.close()
                return reply
            } catch {
                await stream.close()
                throw error
            }
        } onCancel: {
            Task { await stream.close() }
        }
    }
}
