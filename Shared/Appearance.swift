import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

enum FlickStyle {
    static let canvas: Color = {
        #if os(iOS)
        Color(uiColor: .systemGroupedBackground)
        #elseif os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #endif
    }()

    static let surface: Color = {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #elseif os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #endif
    }()

    // The same file and highlights travel from the sender to the receiver.
    static let ink = Color(red: 0.055, green: 0.067, blue: 0.083)
    static let orange = Color(red: 1, green: 0.55, blue: 0.33)
}

extension View {
    @ViewBuilder
    func flickPrimaryAction() -> some View {
        if #available(iOS 26, macOS 26, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
    }
}

struct FlickMark: View {
    var body: some View {
        Image(systemName: "arrow.up.right")
            .font(.system(size: 19, weight: .semibold))
            .frame(width: 42, height: 42)
            .foregroundStyle(Color.accentColor)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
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
            Circle().fill(online ? Color.green : Color.secondary)
                .frame(width: 7, height: 7)
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(FlickStyle.surface, in: Capsule())
        .overlay { Capsule().strokeBorder(.primary.opacity(0.08)) }
    }
}
