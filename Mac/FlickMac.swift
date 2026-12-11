import AppKit
import CoreImage.CIFilterBuiltins
import Network
import SwiftUI

@main
struct FlickMac: App {
    @NSApplicationDelegateAdaptor(ReceiverApplicationDelegate.self) private var delegate
    @State private var model = MacModel()

    var body: some Scene {
        WindowGroup("Flick") {
            ReceiverView(model: model)
                .task { await model.startOnce() }
        }
        .defaultSize(width: 540, height: 565)
        .windowResizability(.contentMinSize)
    }
}

@MainActor
final class ReceiverApplicationDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        try? FileManager.default.removeItem(at: FileStorage.previews)
    }
}

@MainActor @Observable
final class MacModel {
    var pairing: Pairing?
    var status = "Starting receiver"
    var online = false
    var recent: [URL] = []
    var generation = UUID()
    private var started = false
    private let receiver = Receiver(folder: FileStorage.previews)
    private let preview = ArrivalPreview()

    func startOnce() async {
        guard !started else { return }
        started = true
        await start(reset: false)
    }

    func start(reset: Bool) async {
        let generation = UUID()
        self.generation = generation
        online = false
        status = "Starting receiver"
        do {
            let saved = reset ? nil : try Pairing.load()
            let key = try saved ?? Pairing.generate()
            if saved == nil { try key.save() }
            pairing = key
            try await receiver.start(pairing: key) { [weak self] state, _ in
                Task { @MainActor in
                    guard let self, self.generation == generation else { return }
                    self.update(state)
                }
            } onEvent: { [weak self] event in
                await self?.receive(event)
            }
        } catch {
            status = error.localizedDescription
        }
    }

    private func update(_ state: NWListener.State) {
        online = state == .ready
        switch state {
        case .ready: status = "Listening"
        case .failed(let error), .waiting(let error): status = error.localizedDescription
        default: status = "Starting receiver"
        }
    }

    private func receive(_ event: ReceiptEvent) {
        if case let .received(_, url) = event {
            recent.insert(url, at: 0)
            if recent.count > 10 { recent.removeLast() }
        }
        preview.receive(event)
    }

    func reopen(_ url: URL) {
        preview.show(url)
    }

    func openInbox() {
        do {
            try FileManager.default.createDirectory(at: Receiver.inbox, withIntermediateDirectories: true)
            NSWorkspace.shared.open(Receiver.inbox)
        } catch {
            status = error.localizedDescription
        }
    }
}

struct ReceiverView: View {
    let model: MacModel
    @State private var copied = false
    @State private var confirmReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 11) {
                FlickMark()
                Text("Flick").font(.title2.bold())
                Spacer()
                StatusPill(label: model.online ? "Receiver online" : "Receiver offline", online: model.online)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Catch files here.").font(.system(size: 35, weight: .semibold, design: .rounded))
                Text("Incoming files open here. Save a copy when you want to keep one.")
                    .foregroundStyle(FlickStyle.muted)
                if !model.online {
                    Text(model.status).font(.footnote).foregroundStyle(FlickStyle.orange)
                }
            }
            if let pairing = model.pairing { pairingCard(pairing) }
            HStack {
                Text("Recent arrivals").font(.headline)
                Spacer()
                Button("Open Saved Files", systemImage: "folder") { model.openInbox() }
                    .buttonStyle(.borderless)
                    .foregroundStyle(FlickStyle.orange)
            }
            if model.recent.isEmpty {
                Text("Your next file will land here.")
                    .font(.callout)
                    .foregroundStyle(FlickStyle.muted)
                    .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(Array(model.recent.enumerated()), id: \.offset) { _, url in
                            Button {
                                model.reopen(url)
                            } label: {
                                Label(url.lastPathComponent, systemImage: "doc")
                                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                            }
                            .buttonStyle(.plain)
                            .background(FlickStyle.panel, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(28)
        .frame(minWidth: 510, minHeight: 530)
        .background(FlickStyle.ink)
        .preferredColorScheme(.dark)
        .confirmationDialog("Replace your pairing key?", isPresented: $confirmReset) {
            Button("Replace Key", role: .destructive) {
                copied = false
                Task { await model.start(reset: true) }
            }
        } message: {
            Text("You’ll need to pair your iPhone again.")
        }
    }

    private func pairingCard(_ pairing: Pairing) -> some View {
        HStack(spacing: 18) {
            if let qr = qrImage(for: pairing.code) {
                Image(nsImage: qr)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 104, height: 104)
                    .padding(8)
                    .background(.white, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("Pairing QR code")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Pair your iPhone").font(.headline)
                Text("In Flick on iPhone, tap Pair a Mac and scan this code.")
                    .font(.callout).foregroundStyle(FlickStyle.muted)
                Text(pairing.code)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                HStack(spacing: 14) {
                    Button(copied ? "Copied" : "Copy key") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(pairing.code, forType: .string)
                        copied = true
                    }
                    Button("Reset key") { confirmReset = true }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(FlickStyle.orange)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(FlickStyle.panel, in: RoundedRectangle(cornerRadius: 18))
    }

    private func qrImage(for code: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data("flick-pair:\(code)".utf8)
        guard let output = filter.outputImage else { return nil }
        let image = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cg = CIContext().createCGImage(image, from: image.extent) else { return nil }
        return NSImage(cgImage: cg, size: .zero)
    }
}
