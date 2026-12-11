import AppKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ArrivalPreview: NSObject, NSWindowDelegate {
    private struct Flight {
        let screen: NSScreen
        let landing: NSRect
        let panel: NSPanel?
        let artwork: ArrivalArtwork
        var landed = false
        var url: URL?
        var animation: Task<Void, Never>?
    }

    private var flights: [UUID: Flight] = [:]
    private var windows: [URL: NSPanel] = [:]

    func receive(_ event: ReceiptEvent) {
        switch event {
        case .incoming(let header):
            begin(header)
        case .received(let header, let url):
            begin(header)
            if flights[header.id] == nil {
                show(url)
            } else {
                flights[header.id]?.url = url
                openIfReady(header.id)
            }
        case .interrupted(let id):
            let flight = flights.removeValue(forKey: id)
            flight?.animation?.cancel()
            flight?.panel?.orderOut(nil)
        }
    }

    private func begin(_ header: TransferHeader) {
        let id = header.id
        guard flights[id] == nil,
              let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let side = (header.throwSide ?? 0).isFinite ? min(max(header.throwSide ?? 0, -1), 1) : 0
        let landing = NSRect(x: area.midX + area.width * side * 0.065 - 60,
                             y: area.midY - area.height * 0.035 - 56, width: 120, height: 112)
        let artwork = ArrivalArtwork(name: header.name ?? "File")

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            flights[id] = Flight(screen: screen, landing: landing, panel: nil, artwork: artwork, landed: true)
            return
        }

        // The card sits at the top of the flight panel, with the trail below it.
        let tail: CGFloat = 95
        let destination = NSRect(x: landing.minX - 31, y: landing.minY - tail,
                                 width: landing.width + 62, height: landing.height + tail)
        let entry = NSRect(x: area.midX + area.width * (0.045 + side * 0.10) - destination.width / 2,
                           y: screen.frame.minY - destination.height + 3,
                           width: destination.width, height: destination.height)
        let panel = NSPanel(contentRect: entry, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false, screen: screen)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        configure(panel)
        let hosting = NSHostingView(rootView: ArrivalCard(artwork: artwork, side: side))
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.setFrame(entry, display: false)
        flights[id] = Flight(screen: screen, landing: landing, panel: panel, artwork: artwork)
        flights[id]?.animation = Task { [weak self, weak panel] in
            let now = Date.now.timeIntervalSinceReferenceDate
            let estimatedHandoff = header.timing?.macHandoff.flatMap { target in
                (-3...0.55).contains(target - now) ? target : nil
            }
            let remaining = estimatedHandoff.map { max(0, $0 - now) } ?? 0.12
            if remaining > 0 {
                do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            }
            guard let panel else { return }
            panel.orderFrontRegardless()
            if let estimatedHandoff, let clock = header.timing?.clock {
                let gap = Int((Date.now.timeIntervalSinceReferenceDate - estimatedHandoff) * 1000)
                let uncertainty = Int(clock.uncertainty * 1000)
                Receiver.timingLog.notice("handoff id=\(id.uuidString, privacy: .public) offset_ms=\(gap, privacy: .public) clock_uncertainty_ms=\(uncertainty, privacy: .public)")
            } else {
                Receiver.timingLog.notice("handoff id=\(id.uuidString, privacy: .public) unsynchronized")
            }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.30
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.12, 0.49, 0.27, 1)
                panel.animator().setFrame(destination, display: true)
            }
            guard let self, !Task.isCancelled else { return }
            self.flights[id]?.landed = true
            withAnimation(.easeOut(duration: 0.12)) { artwork.landed = true }
            self.openIfReady(id)
        }
    }

    private func openIfReady(_ id: UUID) {
        guard let flight = flights[id], flight.landed, let url = flight.url else { return }
        flights.removeValue(forKey: id)
        show(url, on: flight.screen, from: flight.panel == nil ? nil : flight.landing)
        if let panel = flight.panel {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                panel.animator().alphaValue = 0
            } completionHandler: {
                Task { @MainActor in panel.orderOut(nil) }
            }
        }
    }

    func show(_ url: URL, on screen: NSScreen? = nil, from landing: NSRect? = nil) {
        if let existing = windows[url] { existing.orderFrontRegardless(); return }
        guard FileManager.default.fileExists(atPath: url.path),
              let screen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let width = min(920, area.width * 0.77)
        let height = min(680, area.height * 0.79)
        let center = landing.map { CGPoint(x: $0.midX, y: $0.midY) } ??
            CGPoint(x: area.midX, y: area.midY)
        let destination = NSRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        let panel = NSPanel(
            contentRect: landing ?? destination,
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
            backing: .buffered, defer: false, screen: screen
        )
        panel.title = "Flick Preview"
        panel.delegate = self
        panel.appearance = NSAppearance(named: .darkAqua)
        configure(panel)
        let host = NSHostingView(rootView: PreviewContent(url: url))
        host.sizingOptions = []
        panel.contentView = host
        windows[url] = panel
        let previewMinimum = NSSize(width: min(width, 440), height: min(height, 310))

        if let landing {
            panel.setFrame(panel.frameRect(forContentRect: landing), display: false)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.29
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.15, 0.63, 0.25, 1)
                panel.animator().setFrame(panel.frameRect(forContentRect: destination), display: true)
                panel.animator().alphaValue = 1
            } completionHandler: {
                Task { @MainActor in panel.contentMinSize = previewMinimum }
            }
        } else {
            panel.contentMinSize = previewMinimum
            panel.orderFrontRegardless()
        }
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

@MainActor @Observable
private final class ArrivalArtwork {
    let name: String
    var landed = false

    init(name: String) { self.name = name }
}

private struct ArrivalCard: View {
    let artwork: ArrivalArtwork
    let side: Double

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 33, weight: .light))
                Text(artwork.name).font(.caption.weight(.semibold))
                    .lineLimit(2).multilineTextAlignment(.center).padding(.horizontal, 9)
            }
            .frame(width: 120, height: 112)
            .foregroundStyle(FlickStyle.ink)
            .background(
                LinearGradient(colors: [Color(red: 1, green: 0.76, blue: 0.53), FlickStyle.orange],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: .rect(cornerRadius: 19)
            )
            .overlay { RoundedRectangle(cornerRadius: 19).strokeBorder(.white.opacity(0.38)) }
            .shadow(color: FlickStyle.orange.opacity(0.27), radius: 21, y: 3)
            .rotationEffect(.degrees(artwork.landed ? 0 : -9 + side * 7))

            Canvas { context, size in
                let center = size.width / 2
                for lane in -2...2 {
                    let shift = Double(lane) * 8
                    var line = Path()
                    line.move(to: CGPoint(x: center + shift * 0.55, y: 0))
                    line.addQuadCurve(to: CGPoint(x: center + shift * 1.42 - side * 25, y: size.height),
                                      control: CGPoint(x: center + shift, y: size.height * 0.55))
                    context.stroke(
                        line,
                        with: .linearGradient(Gradient(colors: [.white.opacity(0.8), FlickStyle.orange.opacity(0.75), .clear]),
                                              startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)),
                        style: StrokeStyle(lineWidth: lane == 0 ? 2.4 : 1, lineCap: .round)
                    )
                }
            }
            .frame(height: 95)
            .opacity(artwork.landed ? 0 : 1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    private var icon: String {
        let type = UTType(filenameExtension: (artwork.name as NSString).pathExtension)
        if type?.conforms(to: .image) == true { return "photo" }
        if type?.conforms(to: .movie) == true { return "film" }
        if type?.conforms(to: .audio) == true { return "waveform" }
        return "doc"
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
                        .font(.caption).foregroundStyle(FlickStyle.muted)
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
                    .tint(FlickStyle.orange)
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            if let error {
                Text(error).font(.caption).foregroundStyle(FlickStyle.orange)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            Divider()
            QuickLookContent(url: url)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(.white)
        .background(FlickStyle.ink)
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
