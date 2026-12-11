import SwiftUI
import UniformTypeIdentifiers

struct ThrowPose: Equatable {
    var side = 0.0
    var forward = 0.0
    var energy = 0.0

    mutating func follow(side: Double, forward: Double, energy: Double) {
        self.side += (min(max(side, -1), 1) - self.side) * 0.25
        self.forward += (min(max(forward, -1), 1) - self.forward) * 0.25
        self.energy += (min(max(energy, 0), 1) - self.energy) * 0.30
    }
}

struct ThrowStage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flightStart: Date?
    let model: PhoneModel
    var compact = false

    var body: some View {
        TimelineView(.animation(paused: flightStart == nil || reduceMotion)) { timeline in
            GeometryReader { geometry in
                stage(size: geometry.size, date: timeline.date)
            }
        }
        .frame(height: compact ? 131 : 255)
        .frame(maxWidth: .infinity)
        .clipShape(.rect(cornerRadius: compact ? 19 : 27))
        .overlay {
            RoundedRectangle(cornerRadius: compact ? 19 : 27)
                .strokeBorder(.primary.opacity(0.08))
                .allowsHitTesting(false)
        }
        .task(id: model.throwSequence) {
            guard model.throwSequence > 0, isInTransfer, !reduceMotion else {
                flightStart = nil
                return
            }
            flightStart = model.throwStartedAt ?? .now
            do { try await Task.sleep(for: .milliseconds(490)) } catch { return }
            flightStart = nil
        }
        .onChange(of: model.phase) { _, phase in
            if phase == .ready || phase == .initial { flightStart = nil }
        }
    }

    private var isInTransfer: Bool { model.phase == .sending || model.phase == .delivered }

    private func stage(size: CGSize, date: Date) -> some View {
        let flight = flightStart.map { min(max(date.timeIntervalSince($0) / 0.46, 0), 1) } ?? 0
        let airborne = flightStart != nil && !reduceMotion
        let pose = reduceMotion ? ThrowPose() : airborne ? model.launchPose : model.throwPose
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let origin = CGPoint(
            x: center.x + pose.side * (compact ? 11 : 23),
            y: center.y - pose.forward * (compact ? 8 : 16)
        )
        let exit = CGPoint(x: center.x + 19 + pose.side * 37, y: -54)
        let travel = flight * flight * (2.2 - 1.2 * flight)
        let point = CGPoint(
            x: origin.x + (exit.x - origin.x) * travel,
            y: origin.y + (exit.y - origin.y) * travel
        )
        return ZStack {
            FlickStyle.surface
            RadialGradient(
                colors: [Color.accentColor.opacity(0.13 + pose.energy * 0.17), .clear],
                center: UnitPoint(x: 0.5 + pose.side * 0.17, y: airborne ? 0.27 : 0.5),
                startRadius: 4, endRadius: compact ? 80 : 155
            )
            guides
                .position(center)
                .opacity(airborne ? 0.55 : 0.78)
            if airborne {
                FlightTrail(origin: origin, point: point, progress: flight)
                    .accessibilityHidden(true)
            }
            if isInTransfer {
                receipt
                    .opacity(airborne ? max(0, (flight - 0.36) / 0.64) : 1)
                    .position(center)
            }
            if let file = model.file, model.phase == .ready || airborne {
                card(file.url)
                    .rotation3DEffect(.degrees(pose.forward * 14 + flight * 38), axis: (x: 1, y: 0, z: 0))
                    .rotation3DEffect(.degrees(pose.side * 17), axis: (x: 0, y: 1, z: 0))
                    .rotationEffect(.degrees(pose.side * 7 - flight * 14))
                    .scaleEffect(1 - travel * 0.56)
                    .opacity(airborne ? min(1, (1 - flight) * 4.2) : 1)
                    .position(airborne ? point : origin)
                    .accessibilityHidden(airborne || compact)
            } else if !isInTransfer {
                empty
                    .position(center)
            }
        }
    }

    private var guides: some View {
        ZStack {
            Circle().strokeBorder(Color.accentColor.opacity(0.20), lineWidth: 1)
                .frame(width: compact ? 89 : 147, height: compact ? 89 : 147)
            Circle().strokeBorder(Color.accentColor.opacity(0.29), style: StrokeStyle(lineWidth: 1, dash: [2, 8]))
                .frame(width: compact ? 115 : 207, height: compact ? 115 : 207)
        }
        .accessibilityHidden(true)
    }

    private func card(_ url: URL) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon(url))
                .font(.system(size: compact ? 25 : 33, weight: .light))
                .accessibilityHidden(true)
            if !compact {
                Text(url.lastPathComponent)
                    .font(.caption.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 9)
            }
        }
        .frame(width: compact ? 66 : 120, height: compact ? 67 : 112)
        .foregroundStyle(FlickStyle.ink)
        .background(
            LinearGradient(colors: [Color(red: 1, green: 0.76, blue: 0.53), FlickStyle.orange],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: .rect(cornerRadius: compact ? 15 : 19)
        )
        .overlay {
            RoundedRectangle(cornerRadius: compact ? 15 : 19)
                .strokeBorder(.white.opacity(0.38))
        }
        .shadow(color: FlickStyle.orange.opacity(0.23), radius: 19, y: 3)
        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
    }

    private var receipt: some View {
        VStack(spacing: 10) {
            Image(systemName: model.phase == .delivered ? "checkmark.circle" : "macbook")
                .font(.system(size: compact ? 32 : 46, weight: .light))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            if model.phase == .sending && !compact {
                ProgressView(value: model.progress)
                    .tint(Color.accentColor).frame(width: 104)
                    .accessibilityLabel("Transfer progress")
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if model.phase == .loading {
            ProgressView().tint(Color.accentColor)
        } else {
            Image(systemName: model.pairing == nil ? "qrcode.viewfinder" : "doc.badge.plus")
                .font(.system(size: compact ? 33 : 48, weight: .ultraLight))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
        }
    }

    private func icon(_ url: URL) -> String {
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .image) == true { return "photo" }
        if type?.conforms(to: .movie) == true { return "film" }
        if type?.conforms(to: .audio) == true { return "waveform" }
        return "doc"
    }
}

private struct FlightTrail: View {
    let origin: CGPoint
    let point: CGPoint
    let progress: Double

    var body: some View {
        Canvas { context, _ in
            let glow = sin(.pi * progress)
            let tail = CGPoint(x: origin.x + (point.x - origin.x) * 0.23, y: origin.y + (point.y - origin.y) * 0.23)
            for lane in -2...2 {
                let shift = Double(lane) * 8
                var streak = Path()
                streak.move(to: CGPoint(x: tail.x + shift * 1.8, y: tail.y + abs(shift) * 0.45))
                streak.addQuadCurve(
                    to: CGPoint(x: point.x + shift * 0.33, y: point.y + 12),
                    control: CGPoint(x: tail.x + shift, y: (tail.y + point.y) / 2)
                )
                context.stroke(
                    streak,
                    with: .linearGradient(
                        Gradient(colors: [.clear, FlickStyle.orange.opacity(glow * 0.85), .white.opacity(glow * 0.8)]),
                        startPoint: tail, endPoint: point
                    ),
                    style: StrokeStyle(lineWidth: lane == 0 ? 2.5 : 1, lineCap: .round)
                )
            }
            let radius = 14 + progress * 52
            let ring = CGRect(x: origin.x - radius, y: origin.y - radius, width: radius * 2, height: radius * 2)
            context.stroke(Path(ellipseIn: ring), with: .color(FlickStyle.orange.opacity(glow * 0.46)), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}
