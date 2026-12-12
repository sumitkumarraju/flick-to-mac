import SwiftUI

struct WaterRipple: View {
    let progress: Double
    let origin: CGPoint
    let size: CGSize
    var scale: Double = 1

    private let ice = Color(red: 0.42, green: 0.91, blue: 1)
    private let violet = Color(red: 0.63, green: 0.55, blue: 1)

    private var reach: Double {
        hypot(max(origin.x, size.width - origin.x), max(origin.y, size.height - origin.y))
    }

    var body: some View {
        let crest = waveRadius(reach: reach, age: progress)
        let pulse = min(1, progress * 18) * pow(1 - progress, 1.25)
        return ripples.distortionEffect(
            ShaderLibrary.flickTopWave(
                .float2(Float(origin.x), Float(origin.y)),
                .float(Float(crest)), .float(Float(pulse * 13 * scale))
            ),
            maxSampleOffset: CGSize(width: 14 * scale, height: 14 * scale)
        )
    }

    private func waveRadius(reach: Double, age: Double) -> Double {
        9 + reach * 1.12 * (1 - pow(1 - age, 1.62))
    }

    private var ripples: some View {
        Canvas { context, dimensions in
            let p = progress
            let strength = min(1, p * 18) * pow(1 - p, 1.25)
            let width = dimensions.width
            let height = dimensions.height
            let far = reach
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
                    bloom.addFilter(.blur(radius: (index == 0 ? 11 : 6) * scale))
                    bloom.opacity = falloff * 0.92
                    bloom.stroke(wave, with: diagonal, style: StrokeStyle(lineWidth: (index == 0 ? 16 : 9) * scale))
                }
                context.drawLayer { sparkle in
                    var sparkle = sparkle
                    sparkle.opacity = falloff * 0.92
                    sparkle.stroke(wave, with: diagonal, style: StrokeStyle(lineWidth: (index == 0 ? 2.8 : 1.3) * scale))
                }
            }

            let edge = strength * max(0, 1 - p * 1.3)
            if edge > 0 {
                let border = RoundedRectangle(cornerRadius: 42 * scale)
                    .path(in: CGRect(origin: .zero, size: dimensions).insetBy(dx: 3, dy: 3))
                context.drawLayer { rim in
                    var rim = rim
                    rim.addFilter(.blur(radius: 9 * scale))
                    rim.opacity = edge * 0.74
                    rim.stroke(border, with: diagonal, lineWidth: 14 * scale)
                }
                context.drawLayer { rim in
                    var rim = rim
                    rim.opacity = edge * 0.52
                    rim.stroke(border, with: diagonal, lineWidth: 2 * scale)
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
