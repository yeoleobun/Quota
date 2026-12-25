import AppKit
import QuotaBarCore
import SwiftUI

// MARK: - Shared Dashboard Design Tokens

enum DashboardTheme {
    static let cardCornerRadius: CGFloat = 12
    static let cardFill: Color = Color(nsColor: .controlBackgroundColor).opacity(0.65)
    static let cardStroke: Color = Color.primary.opacity(0.07)
    static let dividerOpacity: Double = 0.45

    static let pageHorizontalPadding: CGFloat = 24
    static let pageTopPadding: CGFloat = 18
    static let pageBottomPadding: CGFloat = 24
    static let sectionSpacing: CGFloat = 20

    static let rowHorizontalPadding: CGFloat = 16
    static let rowVerticalPadding: CGFloat = 11

    static let toolbarControlHeight: CGFloat = 30
    static let toolbarCornerRadius: CGFloat = 8
    static let inlineControlHeight: CGFloat = 26
    static let inlineCornerRadius: CGFloat = 7
}

// MARK: - Provider Branding (Single Source of Truth)

extension ProviderID {
    var accentColor: Color {
        switch self {
        case .codex:
            return Color(red: 0.14, green: 0.68, blue: 0.46)
        case .antigravity:
            return Color(red: 0.25, green: 0.47, blue: 0.96)
        }
    }

    var iconName: String {
        switch self {
        case .codex:
            return "terminal.fill"
        case .antigravity:
            return "sparkles"
        }
    }
}

// MARK: - Shared Card Surface, Section Header, Divider & Plan Tag

private struct DashboardCardModifier: ViewModifier {
    var cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(
                DashboardTheme.cardFill,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(DashboardTheme.cardStroke, lineWidth: 1)
            )
    }
}

extension View {
    func dashboardCard(cornerRadius: CGFloat = DashboardTheme.cardCornerRadius) -> some View {
        modifier(DashboardCardModifier(cornerRadius: cornerRadius))
    }

    /// Forces the enclosing macOS NSScrollView to use overlay scrollers so appearing/disappearing
    /// scrollbars never shift content horizontally when switching views or time ranges.
    func stableOverlayScrollIndicators() -> some View {
        background(OverlayScrollerEnforcer())
    }
}

struct DashboardSectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: () -> Trailing

    init(_ title: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .tracking(0.4)
            Spacer()
            trailing()
        }
        .padding(.horizontal, 4)
    }
}

extension DashboardSectionHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.title = title
        self.trailing = { EmptyView() }
    }
}

struct DashboardDivider: View {
    var leadingInset: CGFloat = 0

    var body: some View {
        Divider()
            .opacity(DashboardTheme.dividerOpacity)
            .padding(.leading, leadingInset)
    }
}

struct DashboardPlanTag: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Color.primary.opacity(0.06), in: Capsule())
    }
}

// MARK: - Unified Flat Pill Text Field (Matches SubtlePillButtonStyle)

struct DashboardPillTextField: View {
    let placeholder: String
    @Binding var text: String
    var onSubmit: (() -> Void)? = nil

    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 12, design: .monospaced))
            .focused($isFocused)
            .onSubmit {
                onSubmit?()
            }
            .padding(.horizontal, 9)
            .frame(height: DashboardTheme.inlineControlHeight)
            .background(
                Color.primary.opacity(isFocused ? 0.04 : 0.055),
                in: RoundedRectangle(cornerRadius: DashboardTheme.inlineCornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DashboardTheme.inlineCornerRadius, style: .continuous)
                    .stroke(
                        isFocused ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.08),
                        lineWidth: isFocused ? 1.25 : 0.75
                    )
            )
            .animation(.easeOut(duration: 0.14), value: isFocused)
    }
}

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
    var height: CGFloat = DashboardTheme.inlineControlHeight
    var horizontalPadding: CGFloat = 10
    var minWidth: CGFloat? = nil
    var cornerRadius: CGFloat = DashboardTheme.inlineCornerRadius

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
    var height: CGFloat = DashboardTheme.inlineControlHeight
    var horizontalPadding: CGFloat = 11
    var cornerRadius: CGFloat = DashboardTheme.inlineCornerRadius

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

// MARK: - Unified Spinning Refresh Button

struct DashboardRefreshButton: View {
    var title: String? = nil
    var height: CGFloat = DashboardTheme.toolbarControlHeight
    var cornerRadius: CGFloat = DashboardTheme.toolbarCornerRadius
    var isDisabled: Bool = false
    var helpText: String
    @Binding var rotation: Double
    var action: () -> Void

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.55)) {
                rotation += 360
            }
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: height >= 30 ? 12 : 11, weight: .medium))
                    .rotationEffect(.degrees(rotation))
                if let title {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                }
            }
        }
        .buttonStyle(
            SubtlePillButtonStyle(
                height: height,
                horizontalPadding: title == nil ? 0 : 11,
                minWidth: title == nil ? height : nil,
                cornerRadius: cornerRadius
            )
        )
        .disabled(isDisabled)
        .help(helpText)
    }
}

// MARK: - Overlay Scroller Enforcer (Prevents Horizontal Content Shift)

private struct OverlayScrollerEnforcer: NSViewRepresentable {
    func makeNSView(context: Context) -> EnforcerView {
        EnforcerView()
    }

    func updateNSView(_ nsView: EnforcerView, context: Context) {
        nsView.enforceOverlayScroller()
    }

    final class EnforcerView: NSView {
        private var observer: NSObjectProtocol?

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            enforceOverlayScroller()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            enforceOverlayScroller()
            installObserverIfNeeded()
        }

        override func layout() {
            super.layout()
            enforceOverlayScroller()
        }

        deinit {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        private func installObserverIfNeeded() {
            guard observer == nil else { return }
            observer = NotificationCenter.default.addObserver(
                forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.enforceOverlayScroller()
                }
            }
        }

        func enforceOverlayScroller() {
            guard let scrollView = enclosingScrollView ?? findAncestorScrollView() else { return }
            if scrollView.scrollerStyle != .overlay {
                scrollView.scrollerStyle = .overlay
            }
            if !scrollView.autohidesScrollers {
                scrollView.autohidesScrollers = true
            }
        }

        private func findAncestorScrollView() -> NSScrollView? {
            var current = superview
            while let view = current {
                if let scrollView = view as? NSScrollView {
                    return scrollView
                }
                current = view.superview
            }
            return nil
        }
    }
}
