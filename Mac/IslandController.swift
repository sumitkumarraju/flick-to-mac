import AppKit
import CoreImage.CIFilterBuiltins
import QuickLookThumbnailing
import SwiftUI

@MainActor @Observable
final class IslandState {
    var expanded = false
    var showPairing = false
    var pinned = false
    var panelWidth: CGFloat = 82
    var detailsHeight: CGFloat = 130
    var incoming: String?
    var pulse: Date?
    var hasArrival = false
}

@MainActor
final class IslandController: NSObject {
    private let model: MacModel
    private let state = IslandState()
    private var panel: NSPanel?
    private var statusItem: NSStatusItem?
    private var closeTask: Task<Void, Never>?
    private var pulseTask: Task<Void, Never>?
    private var expandedUntil: ContinuousClock.Instant?
    private var incoming: [UUID: String] = [:]

    init(model: MacModel) { self.model = model }

    func start() {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.statusItem = statusItem
        statusItem.button?.image = NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: "Flick")
        statusItem.button?.toolTip = "Flick Receiver"
        let menu = NSMenu()
        menu.addItem(withTitle: "Show Flick Pill", action: #selector(showIsland), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Pair an iPhone", action: #selector(pairPhone), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Saved Files", action: #selector(openInbox), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Flick", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        statusItem.menu = menu

        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Flick Pill"
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none

        let host = IslandTrackingView(rootView: IslandContent(model: model, state: state, togglePinned: { [weak self] in
            self?.togglePinned()
        }, resize: { [weak self] in
            self?.layout(animated: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }))
        host.sizingOptions = []
        host.hover = { [weak self] inside in self?.hover(inside) }
        panel.contentView = host
        self.panel = panel
        relayout()
        panel.orderFrontRegardless()
    }

    @objc private func showIsland() { open() }

    @objc private func pairPhone() {
        state.showPairing = true
        open()
    }

    @objc private func openInbox() { model.openInbox() }

    func open() {
        state.pinned = true
        closeTask?.cancel()
        setExpanded(true)
    }

    private func togglePinned() {
        if state.pinned {
            state.pinned = false
            state.showPairing = false
            expandedUntil = nil
            setExpanded(false)
        } else {
            open()
        }
    }

    func receive(_ event: ReceiptEvent) {
        switch event {
        case .incoming(let header):
            incoming[header.id] = header.name ?? "File"
            state.hasArrival = false
        case .received(let header, _):
            incoming.removeValue(forKey: header.id)
            impact()
        case .interrupted(let id):
            incoming.removeValue(forKey: id)
        }
        state.incoming = incoming.values.first
    }

    private func impact() {
        state.showPairing = false
        state.hasArrival = true
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !reduceMotion {
            let pulse = Date.now
            state.pulse = pulse
            pulseTask?.cancel()
            pulseTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
                self?.state.pulse = nil
            }
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        expandedUntil = .now.advanced(by: .seconds(4))
        setExpanded(true)
        scheduleCollapse()
    }

    private func hover(_ inside: Bool) {
        if inside {
            closeTask?.cancel()
            if !state.expanded {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                setExpanded(true)
            }
        } else {
            scheduleCollapse()
        }
    }

    private func scheduleCollapse() {
        closeTask?.cancel()
        guard !state.pinned else { return }
        let time = max(.now.advanced(by: .milliseconds(280)), expandedUntil ?? .now)
        closeTask = Task { [weak self] in
            do { try await ContinuousClock().sleep(until: time) } catch { return }
            guard let self, !self.state.pinned, let panel = self.panel,
                  !panel.frame.contains(NSEvent.mouseLocation) else { return }
            self.state.showPairing = false
            self.setExpanded(false)
        }
    }

    private func setExpanded(_ expanded: Bool) {
        guard state.expanded != expanded else { return }
        let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(animated ? .spring(response: 0.34, dampingFraction: 0.85) : nil) {
            state.expanded = expanded
        }
        layout(animated: animated)
    }

    func relayout() { layout(animated: false) }

    private func layout(animated: Bool) {
        guard let panel, let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
                ?? NSScreen.main
                ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let width = state.expanded ? min(344, visible.width * 0.28) : 82
        let height = state.expanded ? 34 + state.detailsHeight : 34
        let top = min(visible.maxY, screen.frame.maxY - screen.safeAreaInsets.top) - 8
        let frame = CGRect(x: visible.maxX - 16 - width, y: top - height, width: width, height: height)
        state.panelWidth = width
        if animated {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.29
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.82, 0.28, 1)
                panel.animator().setFrame(frame, display: true)
            }, completionHandler: nil)
        } else {
            panel.setFrame(frame, display: true)
        }
    }
}

private final class IslandTrackingView: NSHostingView<IslandContent> {
    var hover: ((Bool) -> Void)?
    private var tracker: NSTrackingArea?

    override func updateTrackingAreas() {
        if let tracker { removeTrackingArea(tracker) }
        let next = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(next)
        tracker = next
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { hover?(true) }
    override func mouseExited(with event: NSEvent) { hover?(false) }
}

private struct IslandContent: View {
    let model: MacModel
    let state: IslandState
    let togglePinned: () -> Void
    let resize: () -> Void
    @State private var thumbnail: NSImage?
    @State private var confirmReset = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar.frame(height: 34)
            if state.expanded {
                Group {
                    if state.showPairing { pairing } else { activity }
                }
                .padding(.horizontal, 19)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    guard state.expanded, abs(size.width - state.panelWidth) < 1, size.height > 0,
                          abs(state.detailsHeight - size.height) >= 1 else { return }
                    state.detailsHeight = ceil(size.height)
                    resize()
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.black.opacity(0.93), in: shape)
        .overlay { shape.strokeBorder(.white.opacity(0.17)).allowsHitTesting(false) }
        .overlay {
            GeometryReader { geo in
                if let pulse = state.pulse {
                    TimelineView(.animation) { timeline in
                        let progress = min(1, max(0, timeline.date.timeIntervalSince(pulse) / 0.82))
                        if progress < 1 {
                            WaterRipple(progress: progress,
                                        origin: CGPoint(x: geo.size.width - 40, y: 19),
                                        size: geo.size)
                                .opacity(0.88)
                        }
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .clipShape(shape)
        .preferredColorScheme(.dark)
        .confirmationDialog("Replace the pairing key?", isPresented: $confirmReset) {
            Button("Replace Key", role: .destructive) {
                copied = false
                Task { await model.start(reset: true) }
            }
        } message: {
            Text("You’ll need to pair your iPhone again.")
        }
        .task(id: model.recent.first) {
            thumbnail = nil
            guard let url = model.recent.first else { return }
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 110, height: 90),
                                                        scale: 2, representationTypes: [.thumbnail])
            if let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
               !Task.isCancelled { thumbnail = result.nsImage }
        }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: state.expanded ? 20 : 17)
    }

    private var topBar: some View {
        Button(action: togglePinned) {
            HStack(spacing: 6) {
                Spacer()
                if state.pinned {
                    Image(systemName: "pin.fill").font(.system(size: 9))
                        .foregroundStyle(.secondary).padding(.trailing, 4)
                }
                Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold))
                Rectangle().fill(.white.opacity(0.16)).frame(width: 1, height: 11)
                Image(systemName: statusSymbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(statusColor)
                    .frame(width: 16)
                    .contentTransition(.symbolEffect(.replace))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 15)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state.pinned ? "Close Flick pill" : "Keep Flick pill open")
        .accessibilityValue(statusText)
        .help(statusText)
    }

    private var statusSymbol: String {
        if state.incoming != nil { return "arrow.down" }
        if state.hasArrival { return "checkmark" }
        return model.online ? "circle.fill" : "wifi.slash"
    }

    private var statusColor: Color {
        if state.incoming != nil { return .cyan }
        if state.hasArrival || model.online { return .green }
        return .secondary
    }

    private var statusText: String {
        if let name = state.incoming { return "Receiving \(name)" }
        if state.hasArrival { return "File received" }
        return model.online ? "Ready to receive" : model.status
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Flick").font(.headline)
                Spacer()
                Button("Pair iPhone", systemImage: "qrcode.viewfinder") { state.showPairing = true }
                    .buttonStyle(.bordered)
            }
            if let name = state.incoming {
                Label("Receiving \(name)", systemImage: "arrow.down.circle")
                    .foregroundStyle(.secondary).lineLimit(1)
            }
            if let latest = model.recent.first {
                HStack(spacing: 12) {
                    Image(nsImage: thumbnail ?? NSWorkspace.shared.icon(forFile: latest.path))
                        .resizable().scaledToFit().frame(width: 69, height: 56)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(latest.lastPathComponent).font(.callout.weight(.semibold)).lineLimit(2)
                        Button("Open Preview", systemImage: "arrow.up.forward.app") { model.reopen(latest) }
                            .buttonStyle(.borderless)
                    }
                    Spacer(minLength: 4)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.08), in: .rect(cornerRadius: 12))
                ForEach(Array(model.recent.dropFirst().prefix(3)), id: \.self) { url in
                    Button { model.reopen(url) } label: {
                        Label(url.lastPathComponent, systemImage: "doc").lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
            } else if state.incoming == nil {
                Label(model.online ? "Ready for a throw" : model.status, systemImage: "tray")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var pairing: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Pair your iPhone").font(.headline)
                Spacer()
                Button("Back", systemImage: "chevron.backward") { state.showPairing = false }
                    .buttonStyle(.borderless)
            }
            if let pairing = model.pairing {
                HStack(alignment: .center, spacing: 14) {
                    if let qr = qrImage(pairing.code) {
                        Image(nsImage: qr).interpolation(.none).resizable()
                            .frame(width: 106, height: 106)
                            .padding(8).background(.white, in: .rect(cornerRadius: 8))
                            .accessibilityLabel("Pairing QR code")
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text("In Flick on iPhone, tap Pair a Mac and scan this code.").font(.callout)
                        Button(copied ? "Copied" : "Copy Key") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(pairing.code, forType: .string)
                            copied = true
                        }
                        Button("Reset Pairing") { confirmReset = true }
                            .buttonStyle(.borderless)
                    }
                }
            } else {
                Text(model.status).foregroundStyle(.secondary)
            }
        }
    }

    private func qrImage(_ code: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data("flick-pair:\(code)".utf8)
        guard let expanded = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let image = CIContext().createCGImage(expanded, from: expanded.extent) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}
