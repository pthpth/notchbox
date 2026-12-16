import AppKit
import SwiftUI

// MARK: - Design Tokens (monochrome obsidian)

public enum NB {
    // Surfaces
    public static let ink = Color.black
    public static let surface = Color.white.opacity(0.045)
    public static let surfaceHover = Color.white.opacity(0.08)
    public static let surfaceActive = Color.white.opacity(0.12)
    public static let hairline = Color.white.opacity(0.08)
    public static let hairlineStrong = Color.white.opacity(0.16)

    // Text
    public static let text = Color.white.opacity(0.93)
    public static let text2 = Color.white.opacity(0.56)
    public static let text3 = Color.white.opacity(0.32)

    // Restrained semantic accents (used sparingly)
    public static let green = Color(red: 0.40, green: 0.87, blue: 0.58)
    public static let red = Color(red: 1.00, green: 0.42, blue: 0.40)
    public static let amber = Color(red: 1.00, green: 0.78, blue: 0.38)

    // Motion
    public static let morph = Animation.spring(response: 0.42, dampingFraction: 0.80, blendDuration: 0.1)
    public static let collapse = Animation.spring(response: 0.34, dampingFraction: 0.92, blendDuration: 0.1)
    public static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.86)
    public static let micro = Animation.easeOut(duration: 0.14)

    // Geometry
    public static let radius: CGFloat = 14
    public static let smallRadius: CGFloat = 10

    public static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    public static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

// MARK: - Press Style

public struct NBPressStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(NB.micro, value: configuration.isPressed)
    }
}

// MARK: - Surface

public struct NBSurface<Content: View>: View {
    var padding: CGFloat
    var radius: CGFloat
    var fill: Bool
    var hoverable: Bool
    let content: Content
    @State private var hovering = false

    public init(
        padding: CGFloat = 12,
        radius: CGFloat = NB.radius,
        fill: Bool = false,
        hoverable: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.radius = radius
        self.fill = fill
        self.hoverable = hoverable
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(hovering ? NB.surfaceHover : NB.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(NB.hairline, lineWidth: 0.5)
            )
            .onHover { h in
                guard hoverable else { return }
                withAnimation(NB.micro) { hovering = h }
            }
    }
}

// MARK: - Buttons

public struct NBButton: View {
    public enum Kind { case primary, secondary, ghost, destructive }

    let title: String
    var icon: String?
    var kind: Kind
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    public init(_ title: String, icon: String? = nil, kind: Kind = .secondary, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.kind = kind
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                }
                Text(title).font(NB.font(11.5, .medium)).lineLimit(1)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(Capsule().fill(background))
            .overlay(Capsule().strokeBorder(kind == .secondary ? NB.hairline : Color.clear, lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(NBPressStyle())
        .opacity(isEnabled ? 1 : 0.35)
        .onHover { h in withAnimation(NB.micro) { hovering = h } }
    }

    private var foreground: Color {
        switch kind {
        case .primary: return .black
        case .destructive: return NB.red
        case .secondary: return NB.text
        case .ghost: return hovering ? NB.text : NB.text2
        }
    }

    private var background: Color {
        switch kind {
        case .primary: return Color.white.opacity(hovering ? 1.0 : 0.9)
        case .secondary: return hovering ? NB.surfaceActive : NB.surfaceHover
        case .ghost: return hovering ? NB.surfaceHover : Color.clear
        case .destructive: return NB.red.opacity(hovering ? 0.18 : 0.09)
        }
    }
}

public struct NBIconButton: View {
    let icon: String
    var active: Bool
    var size: CGFloat
    var tint: Color?
    var help: String
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    public init(
        icon: String,
        active: Bool = false,
        size: CGFloat = 26,
        tint: Color? = nil,
        help: String = "",
        action: @escaping () -> Void
    ) {
        self.icon = icon
        self.active = active
        self.size = size
        self.tint = tint
        self.help = help
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(foreground)
                .frame(width: size, height: size)
                .background(Circle().fill(background))
                .contentShape(Circle())
        }
        .buttonStyle(NBPressStyle())
        .opacity(isEnabled ? 1 : 0.35)
        .help(help)
        .onHover { h in withAnimation(NB.micro) { hovering = h } }
    }

    private var foreground: Color {
        if active { return tint ?? .black }
        return hovering ? NB.text : NB.text2
    }

    private var background: Color {
        if active {
            if let tint { return tint.opacity(0.18) }
            return Color.white.opacity(0.92)
        }
        return hovering ? NB.surfaceHover : Color.clear
    }
}

public struct NBChip: View {
    let title: String
    var icon: String?
    var active: Bool
    var expand: Bool
    let action: () -> Void
    @State private var hovering = false

    public init(_ title: String, icon: String? = nil, active: Bool = false, expand: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.active = active
        self.expand = expand
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 10, weight: .medium)) }
                Text(title).font(NB.font(11, .medium)).lineLimit(1).fixedSize(horizontal: !expand, vertical: false)
            }
            .foregroundStyle(active ? Color.black : (hovering ? NB.text : NB.text2))
            .padding(.horizontal, 10)
            .frame(maxWidth: expand ? .infinity : nil)
            .frame(height: 24)
            .background(Capsule().fill(active ? Color.white.opacity(0.92) : (hovering ? NB.surfaceHover : NB.surface)))
            .overlay(Capsule().strokeBorder(active ? Color.clear : NB.hairline, lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(NBPressStyle())
        .onHover { h in withAnimation(NB.micro) { hovering = h } }
    }
}

// MARK: - Tile

public struct NBTile: View {
    let icon: String
    let title: String
    var subtitle: String?
    var active: Bool
    var tint: Color?
    var vertical: Bool
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    public init(
        icon: String,
        title: String,
        subtitle: String? = nil,
        active: Bool = false,
        tint: Color? = nil,
        vertical: Bool = false,
        action: @escaping () -> Void
    ) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.active = active
        self.tint = tint
        self.vertical = vertical
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Group {
                if vertical {
                    VStack(alignment: .leading, spacing: 10) {
                        glyph
                        labels
                    }
                } else {
                    HStack(spacing: 10) {
                        glyph
                        labels
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, vertical ? 12 : 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(hovering ? NB.surfaceHover : NB.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(active ? (tint ?? Color.white).opacity(0.32) : NB.hairline, lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(NBPressStyle())
        .opacity(isEnabled ? 1 : 0.38)
        .onHover { h in withAnimation(NB.micro) { hovering = h } }
    }

    private var glyph: some View {
        ZStack {
            Circle().fill(glyphBackground)
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(glyphForeground)
        }
        .frame(width: 28, height: 28)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(NB.font(11.5, .medium))
                .foregroundStyle(NB.text)
                .lineLimit(1)
            if let subtitle {
                Text(subtitle)
                    .font(NB.font(10))
                    .foregroundStyle(NB.text3)
                    .lineLimit(1)
            }
        }
    }

    private var glyphBackground: Color {
        guard active else { return Color.white.opacity(0.06) }
        if let tint { return tint.opacity(0.2) }
        return Color.white.opacity(0.92)
    }

    private var glyphForeground: Color {
        guard active else { return NB.text2 }
        return tint ?? .black
    }
}

// MARK: - Row

public struct NBRow<Content: View>: View {
    var verticalPadding: CGFloat
    let content: (Bool) -> Content
    @State private var hovering = false

    public init(verticalPadding: CGFloat = 7, @ViewBuilder content: @escaping (Bool) -> Content) {
        self.verticalPadding = verticalPadding
        self.content = content
    }

    public var body: some View {
        content(hovering)
            .padding(.horizontal, 10)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hovering ? NB.surfaceHover : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .onHover { h in withAnimation(NB.micro) { hovering = h } }
    }
}

// MARK: - Inputs

public struct NBTextField: View {
    let placeholder: String
    @Binding var text: String
    var icon: String?
    var monospaced: Bool
    var onSubmit: () -> Void
    @FocusState private var focused: Bool

    public init(
        _ placeholder: String,
        text: Binding<String>,
        icon: String? = nil,
        monospaced: Bool = false,
        onSubmit: @escaping () -> Void = {}
    ) {
        self.placeholder = placeholder
        self._text = text
        self.icon = icon
        self.monospaced = monospaced
        self.onSubmit = onSubmit
    }

    public var body: some View {
        HStack(spacing: 7) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(focused ? NB.text : NB.text3)
            }
            TextField("", text: $text, prompt: Text(placeholder).foregroundColor(NB.text3))
                .textFieldStyle(.plain)
                .font(monospaced ? NB.mono(11.5, .regular) : NB.font(12))
                .foregroundStyle(NB.text)
                .tint(.white)
                .focused($focused)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(NB.text3)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(focused ? 0.10 : 0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(focused ? 0.68 : 0.08), lineWidth: focused ? 1.25 : 0.5)
        )
        .shadow(color: Color.white.opacity(focused ? 0.14 : 0), radius: 4, x: 0, y: 0)
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .simultaneousGesture(
            TapGesture().onEnded {
                NotchWindowController.shared.activateForTextInput()
                focused = true
            }
        )
        .animation(NB.micro, value: focused)
    }
}

public struct NBSecureField: View {
    let placeholder: String
    @Binding var text: String
    var icon: String?
    var onSubmit: () -> Void
    @State private var revealed = false
    @FocusState private var focused: Bool

    public init(
        _ placeholder: String,
        text: Binding<String>,
        icon: String? = nil,
        onSubmit: @escaping () -> Void = {}
    ) {
        self.placeholder = placeholder
        self._text = text
        self.icon = icon
        self.onSubmit = onSubmit
    }

    public var body: some View {
        HStack(spacing: 7) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(focused ? NB.text : NB.text3)
            }
            Group {
                if revealed {
                    TextField("", text: $text, prompt: Text(placeholder).foregroundColor(NB.text3))
                } else {
                    SecureField("", text: $text, prompt: Text(placeholder).foregroundColor(NB.text3))
                }
            }
            .textFieldStyle(.plain)
            .font(NB.mono(11.5, .regular))
            .foregroundStyle(NB.text)
            .tint(.white)
            .focused($focused)
            .onSubmit(onSubmit)

            if !text.isEmpty {
                Button { revealed.toggle() } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye")
                        .font(.system(size: 10.5))
                        .foregroundStyle(NB.text3)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(focused ? 0.10 : 0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(focused ? 0.68 : 0.08), lineWidth: focused ? 1.25 : 0.5)
        )
        .shadow(color: Color.white.opacity(focused ? 0.14 : 0), radius: 4, x: 0, y: 0)
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .simultaneousGesture(
            TapGesture().onEnded {
                NotchWindowController.shared.activateForTextInput()
                focused = true
            }
        )
        .animation(NB.micro, value: focused)
    }
}

public struct NBSegmented<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    @Namespace private var ns

    public init(_ options: [(T, String)], selection: Binding<T>) {
        self.options = options
        self._selection = selection
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { idx in
                let option = options[idx]
                let selected = option.0 == selection
                Button {
                    withAnimation(NB.snappy) { selection = option.0 }
                } label: {
                    Text(option.1)
                        .font(NB.font(11, selected ? .semibold : .medium))
                        .foregroundStyle(selected ? NB.text : NB.text2)
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(Color.white.opacity(0.13))
                                    .matchedGeometryEffect(id: "segment", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.white.opacity(0.04)))
        .overlay(Capsule().strokeBorder(NB.hairline, lineWidth: 0.5))
    }
}

public struct NBToggle: View {
    @Binding var isOn: Bool

    public init(isOn: Binding<Bool>) {
        self._isOn = isOn
    }

    public var body: some View {
        Button {
            withAnimation(NB.snappy) { isOn.toggle() }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? Color.white.opacity(0.92) : Color.white.opacity(0.12))
                    .frame(width: 30, height: 17)
                Circle()
                    .fill(isOn ? Color.black : Color.white.opacity(0.8))
                    .frame(width: 13, height: 13)
                    .padding(2)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

public struct NBToggleRow: View {
    let title: String
    var subtitle: String?
    @Binding var isOn: Bool

    public init(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        self._isOn = isOn
    }

    public var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(NB.font(12)).foregroundStyle(NB.text)
                if let subtitle {
                    Text(subtitle).font(NB.font(10.5)).foregroundStyle(NB.text3)
                }
            }
            Spacer(minLength: 8)
            NBToggle(isOn: $isOn)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

public struct NBSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    @State private var dragging = false
    @State private var hovering = false

    public init(value: Binding<Double>, range: ClosedRange<Double> = 0...1) {
        self._value = value
        self.range = range
    }

    public var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let span = max(0.0001, range.upperBound - range.lowerBound)
            let fraction = CGFloat(min(max((value - range.lowerBound) / span, 0), 1))
            let thick: CGFloat = (dragging || hovering) ? 6 : 4

            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1)).frame(height: thick)
                Capsule().fill(Color.white.opacity(0.9)).frame(width: max(thick, width * fraction), height: thick)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        let f = min(max(0, g.location.x / width), 1)
                        value = range.lowerBound + Double(f) * span
                    }
                    .onEnded { _ in dragging = false }
            )
            .onHover { h in hovering = h }
            .animation(NB.micro, value: thick)
        }
        .frame(height: 16)
    }
}

public struct NBProgress: View {
    var value: Double
    var tint: Color
    var height: CGFloat

    public init(value: Double, tint: Color = .white, height: CGFloat = 3) {
        self.value = value
        self.tint = tint
        self.height = height
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule()
                    .fill(tint.opacity(0.9))
                    .frame(width: max(height, geo.size.width * CGFloat(min(max(value, 0), 1))))
            }
        }
        .frame(height: height)
        .animation(NB.snappy, value: value)
    }
}

public struct NBRing: View {
    var progress: Double
    var lineWidth: CGFloat
    var tint: Color

    public init(progress: Double, lineWidth: CGFloat = 3, tint: Color = .white) {
        self.progress = progress
        self.lineWidth = lineWidth
        self.tint = tint
    }

    public var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(progress, 0), 1)))
                .stroke(tint.opacity(0.92), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(.linear(duration: 0.9), value: progress)
    }
}

public struct NBSparkline: View {
    var values: [Double]
    var maxValue: Double

    public init(values: [Double], maxValue: Double = 100) {
        self.values = values
        self.maxValue = maxValue
    }

    public var body: some View {
        GeometryReader { geo in
            let pts = points(in: geo.size)
            ZStack {
                if pts.count > 1 {
                    Path { p in
                        p.move(to: CGPoint(x: pts[0].x, y: geo.size.height))
                        for pt in pts { p.addLine(to: pt) }
                        p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: geo.size.height))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom))

                    Path { p in
                        p.move(to: pts[0])
                        for pt in pts.dropFirst() { p.addLine(to: pt) }
                    }
                    .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let step = size.width / CGFloat(values.count - 1)
        return values.enumerated().map { i, v in
            let norm = CGFloat(min(max(v / max(maxValue, 0.0001), 0), 1))
            return CGPoint(x: CGFloat(i) * step, y: size.height - norm * (size.height - 2) - 1)
        }
    }
}

// MARK: - Typography helpers

public struct NBLabel: View {
    let text: String
    var trailing: String?

    public init(_ text: String, trailing: String? = nil) {
        self.text = text
        self.trailing = trailing
    }

    public var body: some View {
        HStack(spacing: 6) {
            Text(text.uppercased())
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(NB.text3)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing).font(NB.font(10)).foregroundStyle(NB.text3)
            }
        }
    }
}

public struct NBKbd: View {
    let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(NB.text2)
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 18)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(NB.hairline, lineWidth: 0.5))
    }
}

public struct NBDivider: View {
    public init() {}
    public var body: some View {
        Rectangle().fill(NB.hairline).frame(height: 0.5)
    }
}

public struct NBEmpty: View {
    let icon: String
    let title: String
    let subtitle: String

    public init(icon: String, title: String, subtitle: String) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
    }

    public var body: some View {
        VStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(NB.text3)
            Text(title)
                .font(NB.font(12, .medium))
                .foregroundStyle(NB.text2)
            Text(subtitle)
                .font(NB.font(10.5))
                .foregroundStyle(NB.text3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

public struct NBStatusDot: View {
    var color: Color
    public init(_ color: Color) { self.color = color }
    public var body: some View {
        Circle().fill(color).frame(width: 6, height: 6)
    }
}

// MARK: - AppKit Material

public struct NBVisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blending: NSVisualEffectView.BlendingMode

    public init(material: NSVisualEffectView.Material = .hudWindow, blending: NSVisualEffectView.BlendingMode = .behindWindow) {
        self.material = material
        self.blending = blending
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blending
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        return v
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blending
    }
}

// MARK: - Transitions & formatting

struct NBBlurFadeModifier: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content
            .blur(radius: active ? 7 : 0)
            .opacity(active ? 0 : 1)
            .scaleEffect(active ? 0.97 : 1, anchor: .top)
    }
}

public extension AnyTransition {
    static var nbBlurFade: AnyTransition {
        .modifier(active: NBBlurFadeModifier(active: true), identity: NBBlurFadeModifier(active: false))
    }

    static var nbTabSwap: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 6)).animation(.easeOut(duration: 0.22).delay(0.04)),
            removal: .opacity.animation(.easeIn(duration: 0.09))
        )
    }
}

public enum NBFormat {
    public static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    public static func relative(_ date: Date) -> String {
        let delta = Date().timeIntervalSince(date)
        if delta < 60 { return "now" }
        if delta < 3600 { return "\(Int(delta / 60))m" }
        if delta < 86400 { return "\(Int(delta / 3600))h" }
        return "\(Int(delta / 86400))d"
    }
}
