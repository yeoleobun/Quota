import AppKit
import SwiftUI

// MARK: - Unified Sliding Pill Picker (Used in Usage Toolbar & Settings)

struct SlidingPillPicker<Option: Hashable & Identifiable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    var icon: ((Option) -> String)? = nil
    var segmentWidth: CGFloat = 58
    var segmentHeight: CGFloat = 24

    private var selectedIndex: Int {
        options.firstIndex(of: selection) ?? 0
    }

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(0.08), radius: 2, x: 0, y: 1)
                .frame(width: segmentWidth, height: segmentHeight)
                .offset(x: CGFloat(selectedIndex) * segmentWidth)
                .animation(.spring(response: 0.26, dampingFraction: 0.86), value: selectedIndex)

            HStack(spacing: 0) {
                ForEach(options) { option in
                    let isSelected = (selection == option)
                    Button {
                        selection = option
                    } label: {
                        HStack(spacing: 5) {
                            if let iconName = icon?(option) {
                                Image(systemName: iconName)
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            Text(label(option))
                                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .frame(width: segmentWidth, height: segmentHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .fixedSize()
    }
}

// MARK: - Unified Subtle Pill Button Style (Toolbar & Secondary Actions)

struct SubtlePillButtonStyle: ButtonStyle {
    var height: CGFloat = 28
    var horizontalPadding: CGFloat = 10
    var minWidth: CGFloat? = nil
    var cornerRadius: CGFloat = 8

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: minWidth, minHeight: height, maxHeight: height)
            .background(
                Color.primary.opacity(configuration.isPressed ? 0.12 : 0.06),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.07), lineWidth: 0.75)
            )
            .opacity(isEnabled ? 1.0 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - Unified Accent Pill Button Style (Primary Actions)

struct AccentPillButtonStyle: ButtonStyle {
    var tint: Color = .accentColor
    var height: CGFloat = 28
    var horizontalPadding: CGFloat = 12
    var cornerRadius: CGFloat = 8

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, horizontalPadding)
            .frame(minHeight: height, maxHeight: height)
            .background(
                tint.opacity(configuration.isPressed ? 0.82 : 1.0),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .opacity(isEnabled ? 1.0 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
