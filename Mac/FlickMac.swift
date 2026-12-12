import AppKit
import Network
import SwiftUI

@main
struct FlickMac: App {
    @NSApplicationDelegateAdaptor(ReceiverApplicationDelegate.self) private var delegate
    var body: some Scene {
        Settings { EmptyView() }
    }
}

@MainActor
final class ReceiverApplicationDelegate: NSObject, NSApplicationDelegate {
    private let model = MacModel()
    private var island: IslandController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = IslandController(model: model)
        island = controller
        model.onReceipt = { [weak controller] event in controller?.receive(event) }
        controller.start()
        Task { await model.startOnce() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        island?.open()
        return false
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        island?.relayout()
    }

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
    var onReceipt: ((ReceiptEvent) -> Void)?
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
        onReceipt?(event)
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
