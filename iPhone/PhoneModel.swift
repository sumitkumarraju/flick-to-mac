import CoreMotion
import CoreTransferable
import Foundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct StagedFile: Sendable {
    let url: URL
    let directory: URL
    let header: TransferHeader

    static func copy(_ original: URL) throws -> StagedFile {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let accessing = original.startAccessingSecurityScopedResource()
        defer { if accessing { original.stopAccessingSecurityScopedResource() } }
        let header = try TransferHeader(id: UUID(), file: original)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: original.lastPathComponent)
        do {
            try fm.copyItem(at: original, to: url)
            return StagedFile(url: url, directory: directory, header: header)
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}

struct LibraryFile: Transferable, Sendable {
    let staged: StagedFile

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            LibraryFile(staged: try StagedFile.copy(file.file))
        }
        FileRepresentation(importedContentType: .movie) { file in
            LibraryFile(staged: try StagedFile.copy(file.file))
        }
    }
}

@MainActor @Observable
final class PhoneModel {
    enum Phase: Equatable { case initial, loading, ready, sending, delivered }

    private(set) var pairing: Pairing?
    private(set) var macName = "Mac"
    private(set) var file: StagedFile?
    private(set) var phase = Phase.initial
    private(set) var progress = 0.0
    private(set) var motionAvailable = true
    private(set) var motionReady = false
    private(set) var throwPose = ThrowPose()
    private(set) var launchPose = ThrowPose()
    private(set) var throwSequence = 0
    private(set) var throwStartedAt: Date?
    private(set) var pairingInProgress = false
    var pairingError: String?
    var message: String?

    private struct PreparedLink: Sendable {
        let stream: TransferStream
        let ready: Task<ThrowClock?, any Error>
        let expires: ContinuousClock.Instant

        init(pairing: Pairing) {
            let stream = TransferStream(pairing.connect())
            self.stream = stream
            self.expires = ContinuousClock.now.advanced(by: .seconds(15))
            self.ready = Task {
                do {
                    try await stream.start()
                    return try await FlickClient.synchronize(stream)
                } catch {
                    await stream.close()
                    throw error
                }
            }
        }

        func close() {
            ready.cancel()
            Task { await stream.close() }
        }
    }

    private let motion = CMMotionManager()
    private var preparedLink: PreparedLink?
    private var matcher = FlickGesture()
    private var neutralGravity: FlickGesture.Vector?
    private var transfer: Task<Void, Never>?
    private var foreground = false
    private var modal = false
    private let compactThrow: Bool

    init(compactThrow: Bool = false) {
        self.compactThrow = compactThrow
        do {
            pairing = try Pairing.load()
            macName = UserDefaults.standard.string(forKey: "paired-mac-name") ?? "Mac"
        } catch {
            message = error.localizedDescription
        }
        motionAvailable = motion.isDeviceMotionAvailable
    }

    func setContext(foreground: Bool, modal: Bool) {
        self.foreground = foreground
        self.modal = modal
        updateMotion()
    }

    func pair(_ code: String) async -> Bool {
        guard !pairingInProgress else { return false }
        pairingInProgress = true
        pairingError = nil
        defer { pairingInProgress = false }
        do {
            let key = try Pairing(code: code)
            let reply = try await FlickClient.exchange(pairing: key, header: .handshake)
            try key.save()
            macName = reply.mac
            UserDefaults.standard.set(macName, forKey: "paired-mac-name")
            pairing = key
            message = nil
            return true
        } catch {
            pairingError = error.localizedDescription
            return false
        }
    }

    func forget() {
        do {
            try Pairing.forget()
            pairing = nil
            UserDefaults.standard.removeObject(forKey: "paired-mac-name")
            updateMotion()
        } catch {
            message = error.localizedDescription
        }
    }

    func load(_ result: Result<URL, any Error>) async {
        guard phase != .sending, phase != .loading else { return }
        phase = .loading
        message = nil
        updateMotion()
        do {
            let url = try result.get()
            let staged = try await Task.detached(priority: .userInitiated) {
                try StagedFile.copy(url)
            }.value
            use(staged)
        } catch {
            importFailed(error)
        }
    }

    func load(_ item: PhotosPickerItem) async {
        guard phase != .sending, phase != .loading else { return }
        phase = .loading
        message = nil
        updateMotion()
        do {
            guard let item = try await item.loadTransferable(type: LibraryFile.self) else {
                throw FlickError.invalidFile
            }
            use(item.staged)
        } catch {
            importFailed(error)
        }
    }

    func beginSharedImport() {
        phase = .loading
        updateMotion()
    }

    func use(_ staged: StagedFile) {
        file?.remove()
        file = staged
        phase = .ready
        updateMotion()
    }

    private func importFailed(_ error: any Error) {
        message = error.localizedDescription
        phase = file == nil ? .initial : .ready
        updateMotion()
    }

    private func updateMotion() {
        updatePreparedLink()
        let shouldListen = foreground && !modal && pairing != nil && phase == .ready && motionAvailable
        guard shouldListen else {
            motion.stopDeviceMotionUpdates()
            motionReady = false
            neutralGravity = nil
            throwPose = ThrowPose()
            matcher = FlickGesture()
            return
        }
        guard !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 60.0
        motion.startDeviceMotionUpdates(to: .main) { [weak self] sample, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if error != nil {
                    self.motionAvailable = false
                    self.updateMotion()
                    return
                }
                guard let sample, self.motion.isDeviceMotionActive else { return }
                if !self.motionReady { self.motionReady = true }
                let gravity = sample.gravity
                let rate = sample.rotationRate
                let acceleration = sample.userAcceleration
                self.updateThrowPose(gravity: .init(x: gravity.x, y: gravity.y, z: gravity.z),
                                     rate: .init(x: rate.x, y: rate.y, z: rate.z))
                if self.matcher.update(
                    time: sample.timestamp,
                    gravity: .init(x: gravity.x, y: gravity.y, z: gravity.z),
                    rotation: .init(x: rate.x, y: rate.y, z: rate.z),
                    acceleration: .init(x: acceleration.x, y: acceleration.y, z: acceleration.z)
                ) {
                    self.send()
                }
            }
        }
    }

    private func updateThrowPose(gravity: FlickGesture.Vector, rate: FlickGesture.Vector) {
        let neutral = neutralGravity ?? gravity
        neutralGravity = neutral
        var next = throwPose
        next.follow(
            side: (gravity.x - neutral.x) * 2.1 + rate.y * 0.10,
            forward: (neutral.z - gravity.z) * 2.35 + abs(rate.x) * 0.07,
            energy: rate.magnitude / 3.7
        )
        if max(abs(next.side - throwPose.side), abs(next.forward - throwPose.forward),
               abs(next.energy - throwPose.energy)) > 0.004 {
            throwPose = next
        }
    }

    private func updatePreparedLink() {
        guard foreground, let pairing, phase == .loading || (phase == .ready && !modal) else {
            preparedLink?.close()
            preparedLink = nil
            return
        }
        if let preparedLink, ContinuousClock.now < preparedLink.expires { return }
        preparedLink?.close()
        preparedLink = PreparedLink(pairing: pairing)
    }

    private func deliver(
        _ file: StagedFile, side: Double, launch: Date, pairing: Pairing, over link: PreparedLink?
    ) async throws -> TransferReply {
        let progress: @Sendable (Double) async -> Void = { [weak self] value in
            await self?.setProgress(value)
        }
        let departureDelay = compactThrow ? 0.315 : 0.365
        if let link, ContinuousClock.now < link.expires {
            let clock: ThrowClock?
            do {
                clock = try await withTaskCancellationHandler {
                    try await link.ready.value
                } onCancel: {
                    link.close()
                }
            } catch {
                try Task.checkCancellation()
                // A previous receiver version may close the optional clock probe.
                return try await FlickClient.exchange(
                    pairing: pairing, header: file.header.withThrow(side: side), file: file.url, progress: progress
                )
            }
            let timing = ThrowTiming(startedAt: launch.timeIntervalSinceReferenceDate,
                                     departureDelay: departureDelay, clock: clock)
            do {
                return try await FlickClient.exchange(
                    pairing: pairing, header: file.header.withThrow(side: side, timing: timing),
                    file: file.url, prepared: link.stream, progress: progress
                )
            } catch let error as FlickError where error != .disconnected && error != .unavailable {
                throw error
            } catch {
                try Task.checkCancellation()
            }
        } else {
            link?.close()
        }
        return try await FlickClient.exchange(
            pairing: pairing, header: file.header.withThrow(side: side), file: file.url, progress: progress
        )
    }

    func send() {
        guard let file, let pairing, phase == .ready, foreground, !modal else { return }
        message = nil
        progress = 0
        let link = preparedLink
        preparedLink = nil
        launchPose = throwPose
        let side = launchPose.side
        let launch = Date.now
        throwStartedAt = launch
        throwSequence += 1
        phase = .sending
        updateMotion()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        transfer = Task {
            do {
                let reply = try await deliver(file, side: side, launch: launch, pairing: pairing, over: link)
                macName = reply.mac
                UserDefaults.standard.set(macName, forKey: "paired-mac-name")
                phase = .delivered
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                phase = .ready
                if !Task.isCancelled { message = error.localizedDescription }
                updateMotion()
            }
            transfer = nil
        }
    }

    private func setProgress(_ value: Double) {
        if value >= 1 || value - progress >= 0.015 { progress = value }
    }

    func cancel() { transfer?.cancel() }

    func clear() {
        file?.remove()
        file = nil
        message = nil
        phase = .initial
        updateMotion()
    }
}
