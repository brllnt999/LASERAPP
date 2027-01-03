import SwiftUI
import AppKit

// Bộ giao diện chung, theo phong cách HeroUI v3 (heroui.com): nền xám nhạt, thẻ trắng bo góc, nút viên thuốc,
// mỗi khu chỉ một nút chính. HeroUI là thư viện React nên ở đây chỉ lấy màu và hình dáng, dựng lại bằng SwiftUI.

enum Hero {
    private static func dyn(_ light: UInt32, _ dark: UInt32, _ la: CGFloat = 1, _ da: CGFloat = 1) -> Color {
        func c(_ h: UInt32, _ a: CGFloat) -> NSColor {
            NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
        }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(dark, da) : c(light, la) })
    }
    static let background = dyn(0xF5F5F5, 0x060607)
    static let surface = dyn(0xFFFFFF, 0x18181B)
    static let fill = dyn(0xEBEBEC, 0x27272A)
    static let fillHover = dyn(0xE1E1E2, 0x2E2E31)
    static let segment = dyn(0xFFFFFF, 0x46464C)
    static let text = dyn(0x18181B, 0xFCFCFC)
    static let muted = dyn(0x66666F, 0x9F9FA9)
    static let line = dyn(0xE4E4E7, 0x2A2A2E)
    static let fieldLine = dyn(0xD4D4D8, 0x3F3F46)
    static let accent = dyn(0x0485F7, 0x0485F7)
    static let accentSoft = dyn(0x0786F8, 0x0084F7, 0.15, 0.2)
    static let accentText = dyn(0x1E63AE, 0x61A8FB)
    static let danger = dyn(0xE5343A, 0xDB3B3E)
    static let dangerSoft = dyn(0xFF363C, 0xDD3C3C, 0.15, 0.2)
    static let dangerText = dyn(0xA43533, 0xEB7872)
    static let success = dyn(0x17C964, 0x17C964)
    static let successText = dyn(0x0F7A3D, 0x4ADE80)
    static let warning = dyn(0xF5A524, 0xF7B750)
    static let warningSoft = dyn(0xF5A524, 0xF7B750, 0.16, 0.16)
    static let warningText = dyn(0x8A5300, 0xF7B750)
    static let ink = Color(red: 0.094, green: 0.094, blue: 0.106)      // chữ trên nền vàng / xanh lá
    static let radius: CGFloat = 14
}

extension Font {
    /// Chữ phụ: to hơn `.caption` một chút cho dễ đọc.
    static let small = Font.system(size: 11)
}

// MARK: - Nút

struct HeroButton: ButtonStyle {
    enum Kind { case primary, neutral, ghost, field, success, warning, danger, dangerSoft }
    var kind: Kind = .neutral
    var icon = false                 // nút chỉ có biểu tượng: tròn

    func makeBody(configuration: Configuration) -> some View { HeroFace(label: configuration.label, pressed: configuration.isPressed, kind: kind, icon: icon) }

}

/// Phần nhìn thấy của nút, dùng chung cho nút và menu.
struct HeroFace<L: View>: View {
        let label: L
        var pressed = false
        var kind: HeroButton.Kind = .neutral, icon = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.controlSize) private var size
        @LState private var hover = false

        private var colors: (bg: Color, fg: Color) {
            switch kind {
            case .primary: return (Hero.accent, .white)
            case .neutral: return (hover ? Hero.fillHover : Hero.fill, Hero.text)
            case .ghost: return (hover ? Hero.fill : .clear, Hero.text)
            case .field: return (hover ? Hero.fill : Hero.surface, Hero.text)
            case .success: return (Hero.success, Hero.ink)
            case .warning: return (Hero.warning, Hero.ink)
            case .danger: return (Hero.danger, .white)
            case .dangerSoft: return (Hero.dangerSoft, Hero.dangerText)
            }
        }
        var body: some View {
            let small = size == .small || size == .mini, h: CGFloat = small ? 24 : 30
            let shape = RoundedRectangle(cornerRadius: kind == .field ? 9 : h / 2, style: .continuous)
            label
                .font(.system(size: small ? 11.5 : 13, weight: kind == .field ? .regular : .medium)).lineLimit(1)
                .foregroundStyle(colors.fg)
                .padding(.horizontal, icon ? 0 : kind == .field ? 9 : small ? 9 : 13)
                .frame(minWidth: h, minHeight: h)
                .background(shape.fill(colors.bg))
                .overlay { if kind == .field { shape.strokeBorder(Hero.fieldLine) } }
                .brightness(hover && enabled && [.primary, .danger, .success, .warning].contains(kind) ? 0.04 : 0)
                .opacity(enabled ? 1 : 0.45)
                .scaleEffect(pressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: pressed)
                .contentShape(shape)
                .onHover { hover = $0 && enabled }
        }
}

extension ButtonStyle where Self == HeroButton {
    static func hero(_ kind: HeroButton.Kind = .neutral, icon: Bool = false) -> HeroButton { HeroButton(kind: kind, icon: icon) }
}

extension View {
    /// Menu vẽ như nút cùng bộ.
    /// Nhãn phải bọc trong `HeroFace`: menu trên macOS không nhận kiểu nút tự vẽ.
    func heroMenu() -> some View {
        menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
    }
    /// Đặt kiểu nút, ô nhập, ô đánh dấu cho cả một cửa sổ hoặc hộp thoại.
    func heroStyle() -> some View {
        buttonStyle(HeroButton()).textFieldStyle(HeroField()).toggleStyle(HeroCheck()).tint(Hero.accent)
            .foregroundStyle(Hero.text, Hero.muted).background(Hero.background)
    }
    /// Thẻ nền trắng bo góc.
    func card(_ padding: CGFloat = 14) -> some View {
        let s = RoundedRectangle(cornerRadius: Hero.radius, style: .continuous)
        return self.padding(padding).background(s.fill(Hero.surface).shadow(color: .black.opacity(0.05), radius: 2, y: 1))
            .overlay(s.strokeBorder(Hero.line.opacity(0.8)))
    }
}

// MARK: - Ô nhập, ô đánh dấu, công tắc

struct HeroField: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View { Box { configuration } }

    private struct Box<F: View>: View {
        @ViewBuilder let field: F
        @FocusState private var focus: Bool
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            let s = RoundedRectangle(cornerRadius: 7, style: .continuous)
            field.textFieldStyle(.plain).focused($focus)
                .padding(.horizontal, 6).frame(minHeight: 24)
                .background(s.fill(Hero.surface))
                .overlay(s.strokeBorder(focus ? Hero.accent : Hero.fieldLine, lineWidth: focus ? 2 : 1))
                .opacity(enabled ? 1 : 0.5)
        }
    }
}

struct HeroCheck: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View { Row(c: c) }
    private struct Row: View {
        let c: Configuration
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            Button { c.isOn.toggle() } label: {
                HStack(spacing: 7) {
                    let s = RoundedRectangle(cornerRadius: 5, style: .continuous)
                    s.fill(c.isOn ? Hero.accent : Hero.surface)
                        .overlay { if !c.isOn { s.strokeBorder(Hero.fieldLine, lineWidth: 1.2) } }
                        .overlay { if c.isOn { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) } }
                        .frame(width: 16, height: 16)
                    c.label.multilineTextAlignment(.leading)
                }
                .contentShape(Rectangle()).opacity(enabled ? 1 : 0.5)
            }
            .buttonStyle(.plain)
            .accessibilityValue(c.isOn ? "Bật" : "Tắt").accessibilityAddTraits(c.isOn ? .isSelected : [])
        }
    }
}

struct HeroSwitch: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            Group {
                Capsule().fill(c.isOn ? Hero.accent : Hero.fieldLine).frame(width: 32, height: 18)
                    .overlay(alignment: c.isOn ? .trailing : .leading) { Capsule().fill(.white).frame(width: 18, height: 14).padding(2).shadow(color: .black.opacity(0.15), radius: 1, y: 0.5) }
                    .animation(.easeOut(duration: 0.15), value: c.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityValue(c.isOn ? "Bật" : "Tắt")
    }
}

// MARK: - Chọn một trong nhiều

/// Dải chọn: nền xám, mục đang chọn là viên trắng nổi.
struct HeroTabs<T: Hashable>: View {
    let title: String
    @Binding var selection: T
    let options: [(T, String)]
    @Environment(\.isEnabled) private var enabled
    init(_ title: String, selection: Binding<T>, options: [(T, String)]) { self.title = title; _selection = selection; self.options = options }
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { v, name in
                let on = v == selection
                Button { selection = v } label: {
                    Text(name).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                        .foregroundStyle(on ? Hero.text : Hero.muted)
                        .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 24)
                        .background { if on { Capsule().fill(Hero.segment).shadow(color: .black.opacity(0.1), radius: 1.5, y: 1) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3).background(Capsule().fill(Hero.fill)).opacity(enabled ? 1 : 0.5)
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

/// Ô bấm xổ danh sách.
struct HeroSelect<T: Hashable>: View {
    let title: String
    @Binding var selection: T
    let options: [(T, String)]
    init(_ title: String, selection: Binding<T>, options: [(T, String)]) { self.title = title; _selection = selection; self.options = options }
    var body: some View {
        Menu {
            ForEach(options, id: \.0) { v, name in
                Toggle(name, isOn: Binding(get: { selection == v }, set: { _ in selection = v })).toggleStyle(.automatic)     // dấu ✓ ở mục đang chọn
            }
        } label: {
            HeroFace(label: HStack(spacing: 6) {
                Text(options.first { $0.0 == selection }?.1 ?? "–").truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Hero.muted)
            }, kind: .field)
        }
        .heroMenu().accessibilityLabel(title)
    }
}

/// Nhãn + nút − / +. Nhãn đã có sẵn con số.
struct HeroStepper: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    init(_ title: String, value: Binding<Int>, in range: ClosedRange<Int>) { self.title = title; _value = value; self.range = range }
    private func button(_ icon: String, _ d: Int) -> some View {
        Button { value = min(range.upperBound, max(range.lowerBound, value + d)) } label: {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold)).frame(width: 24, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!range.contains(value + d))
    }
    var body: some View {
        HStack(spacing: 6) {
            Text(title).monospacedDigit().lineLimit(1).fixedSize()
            HStack(spacing: 0) { button("minus", -1); Rectangle().fill(Hero.fieldLine).frame(width: 1, height: 12); button("plus", 1) }
                .background(Capsule().fill(Hero.fill))
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(title)
        .accessibilityAdjustableAction { value = min(range.upperBound, max(range.lowerBound, value + ($0 == .increment ? 1 : -1))) }
    }
}

/// Nhãn nhỏ hình viên thuốc.
struct Chip: View {
    enum Tone { case neutral, accent, success, warning, danger }
    let text: String
    var icon: String? = nil
    var tone: Tone = .neutral
    var body: some View {
        let c: (Color, Color) = {
            switch tone {
            case .neutral: return (Hero.fill, Hero.muted)
            case .accent: return (Hero.accentSoft, Hero.accentText)
            case .success: return (Hero.success.opacity(0.16), Hero.successText)
            case .warning: return (Hero.warningSoft, Hero.warningText)
            case .danger: return (Hero.dangerSoft, Hero.dangerText)
            }
        }()
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.system(size: 9, weight: .semibold)) }
            Text(text).font(.system(size: 11, weight: .medium)).monospacedDigit().lineLimit(1)
        }
        .foregroundStyle(c.1).padding(.horizontal, 8).frame(height: 20).background(Capsule().fill(c.0))
    }
}

/// Đường kẻ mảnh.
struct Line: View {
    var vertical = false
    var body: some View { Rectangle().fill(Hero.line).frame(width: vertical ? 1 : nil, height: vertical ? 16 : 1) }
}

/// Thanh trượt gốc của macOS nhưng không hiện vạch chia: làm tròn theo bước ở đây thay vì dùng `step:`.
struct HeroSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0
    init(value: Binding<Double>, in range: ClosedRange<Double>, step: Double = 0) { _value = value; self.range = range; self.step = step }
    var body: some View {
        Slider(value: Binding(get: { value }, set: { v in
            let r = step > 0 ? min(range.upperBound, max(range.lowerBound, (v / step).rounded() * step)) : v
            if r != value { value = r }
        }), in: range).tint(Hero.accent)
    }
}
