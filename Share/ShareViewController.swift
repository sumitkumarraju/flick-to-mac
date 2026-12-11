import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
final class ShareViewController: UIViewController {
    private let model = PhoneModel(compactThrow: true)
    private var loading: Task<Void, Never>?
    private var finished = false

    override func viewDidLoad() {
        super.viewDidLoad()
        let content = SharePanel(model: model, finish: { [weak self] success in
            self?.finish(success: success)
        })
        let host = UIHostingController(rootView: content)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
        preferredContentSize = CGSize(width: 420, height: 425)
        prepareAttachment()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        model.setContext(foreground: true, modal: false)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        model.setContext(foreground: false, modal: false)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // The host may dismiss the share sheet with a swipe.
        if isBeingDismissed || parent?.isBeingDismissed == true {
            stop()
        }
    }

    private func prepareAttachment() {
        guard model.pairing != nil else { return }
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
            .filter { ShareAttachment.canLoad($0) }
        guard providers.count == 1, let provider = providers.first else {
            model.message = "Share one photo, video, or file at a time."
            return
        }
        model.beginSharedImport()
        loading = Task { [weak self, provider] in
            do {
                let file = try await ShareAttachment.load(provider)
                guard let self, !Task.isCancelled, !self.finished else {
                    file.remove()
                    return
                }
                self.model.use(file)
            } catch {
                guard let self, !Task.isCancelled, !self.finished else { return }
                self.model.message = error.localizedDescription
            }
        }
    }

    private func finish(success: Bool) {
        guard !finished else { return }
        finished = true
        stop()
        if success {
            extensionContext?.completeRequest(returningItems: nil)
        } else {
            extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        }
    }

    private func stop() {
        loading?.cancel()
        model.setContext(foreground: false, modal: false)
        model.cancel()
        model.clear()
    }
}

@MainActor
enum ShareAttachment {
    static func canLoad(_ provider: NSItemProvider) -> Bool {
        provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) || !fileTypes(provider).isEmpty
    }

    static func load(_ provider: NSItemProvider) async throws -> StagedFile {
        var lastError: any Error = FlickError.invalidFile
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            do {
                return try await withCheckedThrowingContinuation { continuation in
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                        do {
                            if let error { throw error }
                            let url = (item as? URL) ??
                                (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                            guard let url, url.isFileURL else { throw FlickError.invalidFile }
                            continuation.resume(returning: try StagedFile.copy(url))
                        } catch {
                            continuation.resume(throwing: error)
                        }
                    }
                }
            } catch {
                lastError = error
            }
        }

        for identifier in fileTypes(provider) {
            try Task.checkCancellation()
            do {
                return try await withCheckedThrowingContinuation { continuation in
                    provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, error in
                        do {
                            if let error { throw error }
                            guard let url else { throw FlickError.invalidFile }
                            // iOS may remove the temporary representation when this callback returns.
                            continuation.resume(returning: try StagedFile.copy(url))
                        } catch {
                            continuation.resume(throwing: error)
                        }
                    }
                }
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private static func fileTypes(_ provider: NSItemProvider) -> [String] {
        provider.registeredTypeIdentifiers.filter {
            guard let type = UTType($0) else { return false }
            return type.conforms(to: .data) && !type.conforms(to: .url)
        }
    }
}

private struct SharePanel: View {
    let model: PhoneModel
    let finish: (Bool) -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                FlickMark()
                Text("Flick to Mac").font(.title3.bold())
                Spacer()
                Button(model.phase == .delivered ? "Done" : "Cancel") {
                    finish(model.phase == .delivered)
                }
                .tint(FlickStyle.orange)
            }
            Spacer(minLength: 3)
            ThrowStage(model: model, compact: true)
            Text(title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
            if let file = model.file {
                Text(file.url.lastPathComponent)
                    .font(.callout.weight(.medium)).lineLimit(1)
            }
            Text(instruction).font(.callout).foregroundStyle(FlickStyle.muted)
                .multilineTextAlignment(.center)
            if let message = model.message {
                Text(message).font(.footnote).foregroundStyle(FlickStyle.orange)
                    .multilineTextAlignment(.center)
            }
            switch model.phase {
            case .ready:
                Button("Send Now", systemImage: "arrow.up.right") { model.send() }
                    .buttonStyle(.borderedProminent)
                    .tint(FlickStyle.orange)
                    .foregroundStyle(FlickStyle.ink)
            case .sending:
                ProgressView(value: model.progress).tint(FlickStyle.orange)
                    .accessibilityLabel("Transfer progress")
            case .initial, .loading:
                if model.pairing != nil && model.message == nil { ProgressView().tint(FlickStyle.orange) }
            case .delivered:
                EmptyView()
            }
            Spacer(minLength: 3)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(FlickStyle.ink.ignoresSafeArea())
        .overlay { WaterThrowOverlay(model: model) }
        .preferredColorScheme(.dark)
    }

    private var title: String {
        if model.pairing == nil { return "Pair your Mac first" }
        switch model.phase {
        case .initial, .loading: return model.message == nil ? "Preparing your file" : "Couldn’t open this item"
        case .ready: return model.motionReady ? "Ready to flick" : "Ready to send"
        case .sending: return "Sending to your Mac"
        case .delivered: return "Landed on \(model.macName)"
        }
    }

    private var instruction: String {
        if model.pairing == nil { return "Open Flick once to scan the pairing code on your Mac." }
        switch model.phase {
        case .initial, .loading: return ""
        case .ready:
            if !model.motionAvailable { return "Tap Send Now to transfer to your paired Mac." }
            return model.motionReady
                ? "Hold the phone still for a beat, then flick your wrist forward."
                : "Getting the motion sensor ready…"
        case .sending: return "Keep this window open until the transfer finishes."
        case .delivered: return "Your Mac has the file."
        }
    }
}
