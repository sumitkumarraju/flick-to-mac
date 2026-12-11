import AVFoundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import VisionKit

@main
struct FlickPhone: App {
    var body: some Scene {
        WindowGroup { SenderView() }
    }
}

struct SenderView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = PhoneModel()
    @State private var importing = false
    @State private var pickingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var showingPairing = false
    @State private var share: ShareFile?

    private var busy: Bool { model.phase == .loading || model.phase == .sending }
    private var showingModal: Bool { importing || pickingPhoto || showingPairing || share != nil }

    var body: some View {
        NavigationStack {
            pickerContent
                .navigationTitle("Flick")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { pairingButton }
                }
        }
            .sheet(isPresented: $showingPairing) { PairView(model: model) }
            .sheet(item: $share) { item in SystemShare(url: item.url) }
            .onChange(of: scenePhase, initial: true) { _, _ in updateContext() }
            .onChange(of: showingModal) { _, _ in updateContext() }
    }

    private var pickerContent: some View {
        content
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item], onCompletion: importFile)
            .photosPicker(isPresented: $pickingPhoto, selection: $photo, matching: .any(of: [.images, .videos]))
            .onChange(of: photo) { _, item in importPhoto(item) }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(title)
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(instruction).font(.subheadline).foregroundStyle(.secondary)
                }
                ThrowStage(model: model)
                controls
                if let message = model.message {
                    Label(message, systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .background(FlickStyle.canvas.ignoresSafeArea())
        .overlay { WaterThrowOverlay(model: model).ignoresSafeArea() }
    }

    private func importFile(_ result: Result<URL, any Error>) {
        Task { await model.load(result) }
    }

    private func importPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            await model.load(item)
            photo = nil
        }
    }

    private func updateContext() {
        model.setContext(foreground: scenePhase == .active, modal: showingModal)
    }

    private var pairingButton: some View {
        Button {
            showingPairing = true
        } label: {
            Label(model.pairing == nil ? "Pair Mac" : model.macName,
                  systemImage: model.pairing == nil ? "qrcode.viewfinder" : "macbook")
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .labelStyle(.titleAndIcon)
        }
        .disabled(busy)
        .accessibilityLabel(model.pairing == nil ? "Pair a Mac" : "Paired with \(model.macName). Manage pairing")
    }

    private var title: String {
        switch model.phase {
        case .initial: model.pairing == nil ? "Pair your Mac" : "Pick a file"
        case .loading: "Getting it ready"
        case .ready: model.pairing == nil ? "Ready to share" : "Ready to flick"
        case .sending: "On its way"
        case .delivered: "Landed"
        }
    }

    private var instruction: String {
        switch model.phase {
        case .initial:
            return model.pairing == nil
                ? "Open Flick on your Mac and scan its QR code once."
                : "Send a document, photo or video to your Mac."
        case .loading: return "Preparing your file for sharing."
        case .ready:
            if model.pairing == nil { return "Pair your Mac for flick-to-send, or share with AirDrop." }
            if !model.motionAvailable { return "Tap Send now to transfer to \(model.macName)." }
            if !model.motionReady { return "Getting the motion sensor ready…" }
            return "Hold your iPhone still for a beat, then flick your wrist forward toward \(model.macName)."
        case .sending: return "Sending to \(model.macName). Keep Flick open."
        case .delivered: return "Received on \(model.macName)."
        }
    }

    @ViewBuilder private var controls: some View {
        switch model.phase {
        case .initial:
            if model.pairing == nil {
                action("Pair a Mac", symbol: "qrcode.viewfinder") { showingPairing = true }
                secondary("Browse Files", symbol: "folder") { importing = true }
            } else {
                action("Browse Files", symbol: "folder") { importing = true }
            }
            secondary("Choose from Photos", symbol: "photo.on.rectangle") { pickingPhoto = true }
        case .loading:
            EmptyView()
        case .ready:
            if model.pairing != nil {
                action("Send now", symbol: "arrow.up.right") { model.send() }
            } else {
                action("Pair a Mac", symbol: "macbook") { showingPairing = true }
            }
            secondary("Share with AirDrop", symbol: "airplayaudio") {
                if let url = model.file?.url { share = ShareFile(url: url) }
            }
            secondary("Choose another file", symbol: "xmark.circle") { model.clear() }
        case .sending:
            secondary("Cancel transfer", symbol: "xmark.circle") { model.cancel() }
        case .delivered:
            action("Send another file", symbol: "plus") { model.clear() }
        }
    }

    private func action(_ label: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(label, systemImage: symbol)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .controlSize(.large)
        .flickPrimaryAction()
    }

    private func secondary(_ label: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(label, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderless)
    }

}

private struct ShareFile: Identifiable {
    var id: URL { url }
    let url: URL
}

private struct SystemShare: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct PairView: View {
    @Environment(\.dismiss) private var dismiss
    let model: PhoneModel
    @State private var code = ""
    @State private var scanning = false

    var body: some View {
        NavigationStack {
            Form {
                if model.pairing != nil {
                    Section {
                        LabeledContent("Paired Mac", value: model.macName)
                        Button("Forget Mac", role: .destructive) { model.forget() }
                    }
                } else {
                    Section("Pair once") {
                        Text("Open Flick on your Mac. Scan its QR code or paste its pairing key.")
                        if DataScannerViewController.isSupported {
                            Button("Scan Mac QR code", systemImage: "qrcode.viewfinder") { openScanner() }
                                .disabled(model.pairingInProgress)
                        }
                        TextField("Pairing key", text: $code)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .font(.system(.body, design: .monospaced))
                            .disabled(model.pairingInProgress)
                        Button("Pair Mac") { pair(code) }.disabled(code.isEmpty || model.pairingInProgress)
                        if model.pairingInProgress { ProgressView("Connecting…") }
                        if let error = model.pairingError { Text(error).foregroundStyle(.orange) }
                    }
                }
            }
            .navigationTitle("Pair a Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.disabled(model.pairingInProgress)
                }
            }
            .interactiveDismissDisabled(model.pairingInProgress)
            .sheet(isPresented: $scanning) {
                NavigationStack {
                    PairScanner {
                        code = $0
                        scanning = false
                        pair($0)
                    } onFailure: {
                        scanning = false
                        model.pairingError = "Camera unavailable. Paste the pairing key from your Mac."
                    }
                    .navigationTitle("Scan Mac QR code")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Cancel") { scanning = false } }
                }
            }
        }
    }

    private func pair(_ code: String) {
        Task {
            if await model.pair(code) { dismiss() }
        }
    }

    private func openScanner() {
        Task {
            let authorization = AVCaptureDevice.authorizationStatus(for: .video)
            let permitted = if authorization == .notDetermined {
                await AVCaptureDevice.requestAccess(for: .video)
            } else {
                authorization == .authorized
            }
            if permitted && DataScannerViewController.isAvailable {
                model.pairingError = nil
                scanning = true
            } else {
                model.pairingError = "Camera unavailable. Paste the pairing key from your Mac."
            }
        }
    }
}

private struct PairScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode, onFailure: onFailure)
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: true,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        let coordinator = context.coordinator
        Task { @MainActor [weak scanner] in
            guard let scanner, !coordinator.finished else { return }
            do { try scanner.startScanning() }
            catch { coordinator.fail() }
        }
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        coordinator.finished = true
        scanner.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        let onFailure: () -> Void
        var finished = false

        init(onCode: @escaping (String) -> Void, onFailure: @escaping () -> Void) {
            self.onCode = onCode
            self.onFailure = onFailure
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !finished else { return }
            for item in addedItems {
                guard case .barcode(let barcode) = item, let text = barcode.payloadStringValue,
                      text.hasPrefix("flick-pair:") else { continue }
                let code = String(text.dropFirst("flick-pair:".count))
                guard (try? Pairing(code: code)) != nil else { continue }
                finished = true
                scanner.stopScanning()
                onCode(code)
                return
            }
        }

        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            fail()
        }

        func fail() {
            guard !finished else { return }
            finished = true
            onFailure()
        }
    }
}
