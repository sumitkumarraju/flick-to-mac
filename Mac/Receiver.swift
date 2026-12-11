import Foundation
import Network
import OSLog

enum ReceiptEvent: Sendable {
    case incoming(TransferHeader)
    case received(TransferHeader, URL)
    case interrupted(UUID)
}

actor Receiver {
    static let timingLog = Logger(subsystem: "local.flick.receiver", category: "Throw timing")
    static let inbox = URL.downloadsDirectory.appending(path: "Flick", directoryHint: .isDirectory)
    private let folder: URL
    private let macName: String
    private var active = 0
    private var receipts: [UUID: URL] = [:]
    private var announced: Set<UUID> = []
    private var epoch = UUID()
    private var listener: NWListener?

    init(folder: URL = Receiver.inbox, macName: String = Host.current().localizedName ?? "Mac") {
        self.folder = folder
        self.macName = macName
    }

    func start(
        pairing: Pairing, peerToPeer: Bool = true,
        onState: @escaping @Sendable (NWListener.State, UInt16?) -> Void,
        onEvent: @escaping @Sendable (ReceiptEvent) async -> Void
    ) throws {
        stop()
        let epoch = epoch
        let listener = try NWListener(using: pairing.parameters(peerToPeer: peerToPeer))
        listener.service = .init(name: pairing.serviceName, type: Pairing.service)
        listener.stateUpdateHandler = { [weak listener] state in
            onState(state, listener?.port?.rawValue)
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task {
                guard let self else { connection.cancel(); return }
                await self.accept(connection, epoch: epoch, onEvent: onEvent)
            }
        }
        self.listener = listener
        listener.start(queue: DispatchQueue(label: "local.flick.listener"))
    }

    func stop() {
        epoch = UUID()
        listener?.cancel()
        listener = nil
    }

    private func accept(
        _ connection: NWConnection, epoch: UUID,
        onEvent: @Sendable (ReceiptEvent) async -> Void
    ) async {
        guard self.epoch == epoch, active < 4 else { connection.cancel(); return }
        active += 1
        defer { active -= 1 }
        let stream = TransferStream(connection)
        do {
            try await stream.start()
            var header = try await stream.readMessage(TransferHeader.self)
            if header.operation == "clock" {
                let received = Date.now.timeIntervalSinceReferenceDate
                try await stream.writeMessage(ThrowClockReply(
                    id: header.id, receivedAt: received, repliedAt: Date.now.timeIntervalSinceReferenceDate
                ))
                header = try await stream.readMessage(TransferHeader.self)
            }
            switch header.operation {
            case "pair":
                try await stream.writeMessage(TransferReply(id: header.id, mac: macName, saved: true))
            case "file":
                try await receive(header, from: stream, epoch: epoch, onEvent: onEvent)
            default:
                throw FlickError.invalidMessage
            }
        } catch {
            // Failed or unauthenticated connections never publish an arrival.
        }
        await stream.close()
    }

    private func receive(
        _ header: TransferHeader, from stream: TransferStream, epoch: UUID,
        onEvent: @Sendable (ReceiptEvent) async -> Void
    ) async throws {
        let id = header.id
        let started = ContinuousClock.now
        guard self.epoch == epoch,
              let name = header.name, let length = header.length,
              (0...TransferHeader.maximumSize).contains(length),
              !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 255,
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)) == nil
        else {
            try? await stream.writeMessage(TransferReply(id: id, mac: macName, saved: false))
            throw FlickError.invalidFile
        }
        let shouldAnnounce = receipts[id] == nil && announced.insert(id).inserted
        defer { if shouldAnnounce { announced.remove(id) } }

        // Start reading the payload even if the Mac is still laying out the flight card.
        async let announcement: Void = announce(header, if: shouldAnnounce, to: onEvent)
        let url: URL?
        do {
            url = try await save(id, named: name, length: length, from: stream, epoch: epoch)
        } catch {
            await announcement
            if shouldAnnounce && receipts[id] == nil { await onEvent(.interrupted(id)) }
            try? await stream.writeMessage(TransferReply(id: id, mac: macName, saved: false))
            throw error
        }
        let elapsed = started.duration(to: .now).components
        let milliseconds = Int((Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18) * 1000)
        Self.timingLog.notice("transfer id=\(id.uuidString, privacy: .public) bytes=\(length, privacy: .public) mac_receive_ms=\(milliseconds, privacy: .public)")
        async let reply: Void = stream.writeMessage(TransferReply(id: id, mac: macName, saved: true))
        await announcement
        if let url { await onEvent(.received(header, url)) }
        try await reply
    }

    private nonisolated func announce(
        _ header: TransferHeader, if shouldAnnounce: Bool, to onEvent: @Sendable (ReceiptEvent) async -> Void
    ) async {
        if shouldAnnounce { await onEvent(.incoming(header)) }
    }

    private func save(
        _ id: UUID, named name: String, length: Int64, from stream: TransferStream, epoch: UUID
    ) async throws -> URL? {
        guard self.epoch == epoch else { throw FlickError.disconnected }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let staging = folder.appending(path: ".flick-\(UUID().uuidString).part")
        guard fm.createFile(atPath: staging.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw FlickError.saveFailed
        }
        defer { try? fm.removeItem(at: staging) }
        let output = try FileHandle(forWritingTo: staging)
        defer { try? output.close() }
        var remaining = length
        do {
            while remaining > 0 {
                let bytes = try await stream.readAvailable(upTo: Int(min(remaining, Int64(TransferStream.block))))
                guard self.epoch == epoch else { throw FlickError.disconnected }
                try output.write(contentsOf: bytes)
                remaining -= Int64(bytes.count)
            }
        } catch {
            Self.timingLog.notice("interrupted id=\(id.uuidString, privacy: .public) bytes_received=\(length - remaining, privacy: .public) expected=\(length, privacy: .public)")
            throw error
        }
        try output.close()
        guard self.epoch == epoch else { throw FlickError.disconnected }
        if let existing = receipts[id], fm.fileExists(atPath: existing.path) { return nil }

        let destination = try FileStorage.publish(staging, named: name, in: folder)
        receipts[id] = destination
        return destination
    }

}

enum FileStorage {
    static let previews = FileManager.default.temporaryDirectory
        .appending(path: "Flick Previews \(UUID().uuidString)", directoryHint: .isDirectory)

    static func saveCopy(_ file: URL) throws -> URL {
        let fm = FileManager.default
        let folder = Receiver.inbox
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let staging = folder.appending(path: ".flick-\(UUID().uuidString).part")
        defer { try? fm.removeItem(at: staging) }
        try fm.copyItem(at: file, to: staging)
        return try publish(staging, named: file.lastPathComponent, in: folder)
    }

    static func publish(_ staging: URL, named name: String, in folder: URL) throws -> URL {
        let original = folder.appending(path: name)
        var destination = original
        let ext = original.pathExtension
        let stem = original.deletingPathExtension().lastPathComponent
        var suffix = 2
        while true {
            do {
                try FileManager.default.moveItem(at: staging, to: destination)
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                let shortStem = String(String.UnicodeScalarView(stem.unicodeScalars.prefix(45)))
                let number = "\(shortStem) \(suffix)"
                destination = folder.appending(path: ext.isEmpty || ext.utf8.count > 60 ? number : "\(number).\(ext)")
                suffix += 1
            }
        }
    }
}
