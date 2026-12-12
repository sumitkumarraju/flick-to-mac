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

    var body: some View {
        let origin = CGPoint(x: size.width * (0.50 + side * 0.13), y: 0)

        ZStack {
            WaterRipple(progress: progress, origin: origin, size: size)
            if progress < 0.46 {
                WaterGlassLens(expanded: progress >= 0.16, tint: ice)
                    .rotationEffect(.degrees(side * 15 - 5))
                    .scaleEffect(0.68 + 0.48 * sin(.pi * min(1, progress / 0.46)))
                    .opacity(min(1, progress * 18) * max(0, 1 - progress / 0.46))
                    .position(x: origin.x + side * progress * 17, y: 29 + 38 * progress)
            }
        }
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
