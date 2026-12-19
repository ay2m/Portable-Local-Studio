import SwiftUI

/// Colors, shapes and reusable pieces that give the app one consistent look
enum Theme {
    /// The brand orange from the app icon
    static let accent = Color("AccentColor")
    static let accentDeep = Color(red: 0.86, green: 0.30, blue: 0.16)
    static let ink = Color(red: 0.20, green: 0.21, blue: 0.24)

    static let cornerRadius: CGFloat = 20
    static let smallCornerRadius: CGFloat = 12

    static var accentGradient: LinearGradient {
        LinearGradient(colors: [accent, accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// A soft wash behind the Create screen
    static var backdrop: some View {
        ZStack {
            #if os(macOS)
            Color(nsColor: .windowBackgroundColor)
            #else
            Color(uiColor: .systemGroupedBackground)
            #endif
            RadialGradient(colors: [accent.opacity(0.16), .clear], center: .topLeading, startRadius: 0, endRadius: 520)
            RadialGradient(colors: [accentDeep.opacity(0.08), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 600)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// The Create screen's soft backdrop behind a List or Form, so every screen looks the same
    func themedListBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.backdrop)
    }
}

// MARK: Cards

struct CardModifier: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .strokeBorder(.primary.opacity(0.06))
            )
    }
}

extension View {
    /// A rounded material card, the main building block of the Create screen
    func card(padding: CGFloat = 16) -> some View {
        modifier(CardModifier(padding: padding))
    }

    /// Liquid Glass on systems that have it, a material capsule elsewhere
    @ViewBuilder
    func glassCapsule(interactive: Bool = false) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: Capsule())
        } else {
            background(.thinMaterial, in: Capsule())
        }
    }

    /// Liquid Glass in a rounded rectangle, with a material fallback
    @ViewBuilder
    func glassPanel(cornerRadius: CGFloat = Theme.cornerRadius) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            background(.thinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }

    /// Bordered buttons that become glass buttons on systems with Liquid Glass
    @ViewBuilder
    func adaptiveGlassButtonStyle() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
    }

    /// Keeps English-only text (prompts, numbers, paths) left-to-right inside the Arabic interface
    func forceLeftToRight() -> some View {
        environment(\.layoutDirection, .leftToRight)
    }
}

// MARK: Section header

struct SectionHeader: View {
    let title: LocalizedStringKey
    var symbol: String?
    var trailing: AnyView?

    init(_ title: LocalizedStringKey, symbol: String? = nil) {
        self.title = title
        self.symbol = symbol
    }

    init<Trailing: View>(_ title: LocalizedStringKey, symbol: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.symbol = symbol
        self.trailing = AnyView(trailing())
    }

    var body: some View {
        HStack(spacing: 8) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
            }
            Text(title)
                .font(.headline)
            Spacer(minLength: 8)
            trailing
        }
    }
}

// MARK: Chips and badges

/// A selectable pill used for styles, presets and quick choices
struct Chip: View {
    let title: LocalizedStringKey
    var symbol: String?
    var isSelected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).imageScale(.small) }
                Text(title).lineLimit(1)
            }
            .font(.subheadline.weight(isSelected ? .semibold : .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background {
                if isSelected {
                    Capsule().fill(Theme.accentGradient)
                } else {
                    Capsule().fill(.quaternary)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        #if os(iOS)
        // A light tick when this chip becomes the chosen one
        .sensoryFeedback(.selection, trigger: isSelected) { _, selected in selected }
        #endif
    }
}

/// A small label such as "6-bit" or "Built in"
struct Badge: View {
    let text: String
    var symbol: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol) }
            Text(verbatim: text)
        }
        .font(.caption2.weight(.semibold))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .foregroundStyle(tint)
        .background(tint.opacity(0.14), in: Capsule())
    }
}

extension View {
    /// Fades the ends of a horizontal scroller so it's clear there's more to scroll to
    func horizontalScrollFade() -> some View {
        mask(
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.03),
                .init(color: .black, location: 0.92),
                .init(color: .clear, location: 1),
            ], startPoint: .leading, endPoint: .trailing)
        )
    }
}

// MARK: Primary button

/// The big orange Generate button
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            // White on grey is hard to read; a disabled button uses the normal secondary text color
            .foregroundStyle(isEnabled ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .background {
                let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                if isEnabled {
                    shape.fill(Theme.accentGradient)
                } else {
                    // Opaque, so nothing scrolling underneath shows through
                    shape.fill(.background).overlay(shape.fill(Color.primary.opacity(0.08)))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: isEnabled ? Theme.accent.opacity(0.35) : .clear, radius: configuration.isPressed ? 4 : 12, y: configuration.isPressed ? 2 : 6)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

// MARK: Labeled slider

/// A slider with its title and current value on one line, and a hint underneath
struct LabeledSlider<Value: View>: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var hint: LocalizedStringKey?
    @ViewBuilder var valueLabel: () -> Value

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.subheadline.weight(.medium))
                Spacer()
                valueLabel()
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .forceLeftToRight()
            }
            Slider(value: $value, in: range, step: step)
            if let hint {
                Text(hint).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: Formatting

enum Format {
    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    static func seconds(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }

    /// "12 s" or "1 min 5 s"
    static func duration(_ value: Double) -> String {
        Duration.seconds(max(value, 0).rounded()).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))
    }
}

// MARK: Flow layout

/// Lays views out left to right (right to left in Arabic) and wraps to a new line when they don't fit
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
