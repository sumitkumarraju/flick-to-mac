import SwiftUI

struct WaterThrowOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt: Date?
    let model: PhoneModel

    var body: some View {
        GeometryReader { geometry in
            if let startedAt, !reduceMotion {
                TimelineView(.animation) { frame in
                    let elapsed = frame.date.timeIntervalSince(startedAt)
                    let progress = min(max(elapsed / 0.88, 0), 1)
                    if progress < 1 {
                        WaterBurst(progress: progress, side: model.launchPose.side, size: geometry.size)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: model.throwSequence) {
            guard model.throwSequence > 0, !reduceMotion, let launch = model.throwStartedAt,
                  Date.now.timeIntervalSince(launch) < 0.88 else {
                startedAt = nil
                return
            }
            startedAt = launch
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            startedAt = nil
        }
    }
}

private struct WaterBurst: View {
    let progress: Double
    let side: Double
    let size: CGSize

    private let ice = Color(red: 0.42, green: 0.91, blue: 1)
    private let violet = Color(red: 0.63, green: 0.55, blue: 1)

    var body: some View {
        let origin = CGPoint(x: size.width * (0.50 + side * 0.13), y: 0)
        let reach = hypot(max(origin.x, size.width - origin.x), size.height)
        let crest = waveRadius(reach: reach, age: progress)
        let pulse = min(1, progress * 18) * pow(1 - progress, 1.25)

        ZStack {
            ripples(origin: origin)
                .distortionEffect(
                    ShaderLibrary.flickTopWave(
                        .float2(Float(origin.x), Float(origin.y)),
                        .float(Float(crest)), .float(Float(pulse * 13))
                    ),
                    maxSampleOffset: CGSize(width: 14, height: 14)
                )
            if progress < 0.46 {
                WaterGlassLens(expanded: progress >= 0.16, tint: ice)
                    .rotationEffect(.degrees(side * 15 - 5))
                    .scaleEffect(0.68 + 0.48 * sin(.pi * min(1, progress / 0.46)))
                    .opacity(min(1, progress * 18) * max(0, 1 - progress / 0.46))
                    .position(x: origin.x + side * progress * 17, y: 29 + 38 * progress)
            }
        }
    }

    private func waveRadius(reach: Double, age: Double) -> Double {
        9 + reach * 1.12 * (1 - pow(1 - age, 1.62))
    }

    private func ripples(origin: CGPoint) -> some View {
        Canvas { context, dimensions in
            let p = progress
            let strength = min(1, p * 18) * pow(1 - p, 1.25)
            let width = dimensions.width
            let height = dimensions.height
            let far = hypot(max(origin.x, width - origin.x), max(origin.y, height - origin.y))
            let light = Gradient(stops: [
                .init(color: .clear, location: 0.02),
                .init(color: violet.opacity(0.60), location: 0.25),
                .init(color: ice, location: 0.48),
                .init(color: .white, location: 0.61),
                .init(color: FlickStyle.orange, location: 0.77),
                .init(color: .clear, location: 0.98)
            ])
            let diagonal = GraphicsContext.Shading.linearGradient(
                light, startPoint: CGPoint(x: origin.x - width * 0.7, y: 0),
                endPoint: CGPoint(x: origin.x + width * 0.7, y: height * 0.83)
            )

            context.fill(
                Path(CGRect(origin: .zero, size: dimensions)),
                with: .radialGradient(
                    Gradient(colors: [ice.opacity(strength * 0.18), violet.opacity(strength * 0.07), .clear]),
                    center: origin, startRadius: 0, endRadius: far * (0.24 + p * 0.47)
                )
            )
            for index in 0..<3 {
                let age = (p - 0.08 * Double(index)) / (1 - 0.08 * Double(index))
                guard age > 0, age < 1 else { continue }
                let falloff = min(1, age * 13) * pow(1 - age, 1.24) / (1 + Double(index) * 0.76)
                let radius = waveRadius(reach: far, age: age)
                let wave = wavePath(center: origin, radius: radius, phase: p, offset: Double(index))

                context.drawLayer { bloom in
                    var bloom = bloom
                    bloom.addFilter(.blur(radius: index == 0 ? 11 : 6))
                    bloom.opacity = falloff * 0.92
                    bloom.stroke(wave, with: diagonal, style: StrokeStyle(lineWidth: index == 0 ? 16 : 9))
                }
                context.drawLayer { sparkle in
                    var sparkle = sparkle
                    sparkle.opacity = falloff * 0.92
                    sparkle.stroke(wave, with: diagonal, style: StrokeStyle(lineWidth: index == 0 ? 2.8 : 1.3))
                }
            }

            let edge = strength * max(0, 1 - p * 1.3)
            if edge > 0 {
                let border = RoundedRectangle(cornerRadius: 42)
                    .path(in: CGRect(origin: .zero, size: dimensions).insetBy(dx: 3, dy: 3))
                context.drawLayer { rim in
                    var rim = rim
                    rim.addFilter(.blur(radius: 9))
                    rim.opacity = edge * 0.74
                    rim.stroke(border, with: diagonal, lineWidth: 14)
                }
                context.drawLayer { rim in
                    var rim = rim
                    rim.opacity = edge * 0.52
                    rim.stroke(border, with: diagonal, lineWidth: 2)
                }
            }
        }
    }

    private func wavePath(center: CGPoint, radius: Double, phase: Double, offset: Double) -> Path {
        var path = Path()
        let segments = 72
        for index in 0...segments {
            let angle = Double(index) / Double(segments) * 2 * .pi
            let bend = (sin(3 * angle + phase * 4 + offset) * 0.039 +
                        sin(5 * angle - phase * 6) * 0.018) * (1 - phase)
            let distance = radius * (1 + bend)
            let point = CGPoint(x: center.x + cos(angle) * distance,
                                y: center.y + sin(angle) * distance * 1.07)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

}

private struct WaterGlassLens: View {
    @Namespace private var lens
    let expanded: Bool
    let tint: Color

    var body: some View {
        Group {
            if #available(iOS 26, *) {
                GlassEffectContainer(spacing: 0) {
                    if expanded {
                        Color.clear.frame(width: 86, height: 39)
                            .glassEffect(.regular.tint(tint.opacity(0.27)), in: .capsule)
                            .glassEffectID("throw-lens", in: lens)
                    } else {
                        Color.clear.frame(width: 52, height: 64)
                            .glassEffect(.regular.tint(tint.opacity(0.29)), in: DropSilhouette())
                            .glassEffectID("throw-lens", in: lens)
                    }
                }
            } else if expanded {
                Capsule().fill(.ultraThinMaterial).frame(width: 86, height: 39)
            } else {
                DropSilhouette().fill(.ultraThinMaterial).frame(width: 52, height: 64)
            }
        }
        .animation(.spring(duration: 0.30, bounce: 0.18), value: expanded)
        .shadow(color: tint.opacity(0.57), radius: 15)
    }
}

private struct DropSilhouette: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: point(0.50, 0.04))
        path.addQuadCurve(to: point(0.91, 0.63), control: point(0.95, 0.40))
        path.addQuadCurve(to: point(0.51, 0.96), control: point(0.92, 0.95))
        path.addQuadCurve(to: point(0.10, 0.62), control: point(0.12, 0.96))
        path.addQuadCurve(to: point(0.50, 0.04), control: point(0.09, 0.39))
        path.closeSubpath()
        return path
    }
}
