import AppKit
import QuickLookUI
import SwiftUI

@MainActor
final class ArrivalPreview: NSObject, NSWindowDelegate {
    private var windows: [URL: NSPanel] = [:]

    func show(_ url: URL) {
        if let existing = windows[url] { existing.orderFrontRegardless(); return }
        guard FileManager.default.fileExists(atPath: url.path),
              let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let width = min(920, area.width * 0.77)
        let height = min(680, area.height * 0.79)
        let destination = NSRect(x: area.midX - width / 2, y: area.midY - height / 2,
                                 width: width, height: height)
        let panel = NSPanel(
            contentRect: destination,
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
            backing: .buffered, defer: false, screen: screen
        )
        panel.title = "Flick Preview"
        panel.delegate = self
        configure(panel)
        let host = NSHostingView(rootView: PreviewContent(url: url))
        host.sizingOptions = []
        panel.contentView = host
        windows[url] = panel
        let previewMinimum = NSSize(width: min(width, 440), height: min(height, 310))

        panel.contentMinSize = previewMinimum
        panel.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let url = windows.first(where: { $0.value === window })?.key else { return }
        windows.removeValue(forKey: url)
    }

    private func configure(_ panel: NSPanel) {
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    }
}

private struct PreviewContent: View {
    let url: URL
    @State private var saving = false
    @State private var savedCopy: URL?
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                FlickMark()
                VStack(alignment: .leading, spacing: 3) {
                    Text(url.lastPathComponent).font(.headline).lineLimit(1)
                    Text(savedCopy == nil ? "Received from iPhone" : "Saved to Downloads → Flick")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("Open in App", systemImage: "arrow.up.forward.app") {
                    if !NSWorkspace.shared.open(url) { error = "macOS couldn’t open this file." }
                }
                if let savedCopy {
                    Button("Show in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([savedCopy])
                    }
                } else {
                    Button(saving ? "Saving…" : "Save to Downloads", systemImage: "arrow.down.to.line") {
                        save()
                    }
                    .disabled(saving)
                    .flickPrimaryAction()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            if let error {
                Text(error).font(.caption).foregroundStyle(.orange)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            Divider()
            QuickLookContent(url: url)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(FlickStyle.canvas)
    }

    private func save() {
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                savedCopy = try await Task.detached(priority: .userInitiated) {
                    try FileStorage.saveCopy(url)
                }.value
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private struct QuickLookContent: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSView {
        guard let view = QLPreviewView(frame: .zero, style: .normal) else {
            let fallback = NSTextField(labelWithString: "Use Open in App to view this file.")
            fallback.alignment = .center
            return fallback
        }
        view.shouldCloseWithWindow = true
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

}
