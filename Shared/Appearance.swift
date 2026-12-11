import SwiftUI

enum FlickStyle {
    static let ink = Color(red: 0.055, green: 0.067, blue: 0.083)
    static let panel = Color(red: 0.104, green: 0.122, blue: 0.149)
    static let orange = Color(red: 1, green: 0.55, blue: 0.33)
    static let muted = Color(red: 0.68, green: 0.72, blue: 0.77)
}

struct FlickMark: View {
    var body: some View {
        Image(systemName: "arrow.up.right")
            .font(.system(size: 20, weight: .semibold))
            .frame(width: 42, height: 42)
            .foregroundStyle(FlickStyle.ink)
            .background(FlickStyle.orange, in: RoundedRectangle(cornerRadius: 13))
            .accessibilityHidden(true)
    }
}

struct StatusPill: View {
    let label: String
    let online: Bool

    var body: some View {
        Label {
            Text(label).lineLimit(1)
        } icon: {
            Circle().fill(online ? .green : FlickStyle.orange)
                .frame(width: 6, height: 6)
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(FlickStyle.panel, in: Capsule())
    }
}
