import AppKit
import SwiftUI

// Prisma v3 · нативная тёмная палитра и светлый вариант для macOS.
private func dynamic(_ light: NSColor, _ dark: NSColor) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
        (appearance.bestMatch(from: [.aqua, .darkAqua]) ?? .aqua) == .darkAqua ? dark : light
    })
}

private func hex(_ value: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1)
}

enum NL {
    static let spectrum = [Color(nsColor: hex(0xFF364D)), Color(nsColor: hex(0x28ED85)), Color(nsColor: hex(0x387AFF))]
    static let canvas = dynamic(hex(0xF6F6F7), hex(0x080809))
    static let surface = dynamic(hex(0xFFFFFF), hex(0x141416))
    static let sidebar = dynamic(hex(0xEEEEF1), hex(0x101012))
    static let subtle = dynamic(hex(0xE4E4E9), hex(0x232326))
    static let active = dynamic(hex(0xDADAE1), hex(0x303034))
    static let textPrimary = dynamic(hex(0x080809), hex(0xF6F6F7))
    static let textSecondary = dynamic(hex(0x52525B), hex(0xBCBCC4))
    static let textTertiary = dynamic(hex(0x60606A), hex(0xA4A4AC))
    static let textQuaternary = textTertiary
    static let textDisabled = textSecondary.opacity(0.6)
    static let textPlaceholder = textTertiary
    static let textOnAccent = dynamic(hex(0xFFFFFF), hex(0x080809))
    static let success = dynamic(hex(0x006C39), hex(0x28ED85))
    static let danger = dynamic(hex(0xB31A36), hex(0xFF7584))
    static let textInfo = dynamic(hex(0x2354BE), hex(0x83ADFF))
    static let accent = success
    static let accentActive = accent.opacity(0.8)
    static let accentSubtle = accent.opacity(0.11)
    static let dangerActive = danger.opacity(0.85)
    static let warning = danger
    static let warningSubtle = danger.opacity(0.11)
    static let dangerSubtle = warningSubtle
    static let infoSubtle = textInfo.opacity(0.12)
    static let successSubtle = accentSubtle
    static let textAccent = accent
    static let textSuccess = success
    static let textWarning = warning
    static let textDanger = danger
    static let iconPrimary = textPrimary
    static let iconSecondary = textSecondary
    static let iconTertiary = textTertiary
    static let iconAccent = accent
    static let hover = subtle
    static let rowHover = subtle
    static let selected = active
    static let disabled = subtle
    static let popover = surface
    static let chartBar = active
    static let chartBarHover = success
    static let heat1 = dynamic(hex(0xA6ECCA), hex(0x10442A))
    static let heat2 = dynamic(hex(0x52C78A), hex(0x127546))
    static let heat3 = dynamic(hex(0x189B59), hex(0x1BBB69))
    static let border = textPrimary.opacity(0.14)
    static let borderSubtle = textPrimary.opacity(0.08)
    static let borderStrong = textPrimary.opacity(0.28)
    static let borderHover = textPrimary
    static let borderFocus = accent
    static let borderDanger = danger
    static let ringFocus = accent
    static let sidebarBorder = borderSubtle
    static let windowEdge = borderStrong
    static let key = dynamic(hex(0xFFFFFF), hex(0x252529))
    static let keyLine = border
    static let raisedHighlight = borderSubtle
}

enum Stroke { static let line: CGFloat = 1 }

enum NLType {
    case display, headingLg, heading, headingSm, headingXs
    case bodyLg, body, bodySm, label, labelSm, caption, labelXs, overline, numeric

    var size: CGFloat {
        switch self {
        case .display: return 32
        case .headingLg: return 22
        case .heading: return 18
        case .headingSm: return 14
        case .bodyLg: return 16
        case .headingXs, .body, .numeric: return 14
        case .bodySm, .label: return 13
        case .labelSm, .caption: return 12
        case .labelXs, .overline: return 11
        }
    }

    var lineHeight: CGFloat {
        switch self {
        case .display: return 34
        case .headingLg: return 26
        case .heading: return 22
        case .headingSm: return 18
        case .bodyLg: return 24.8
        case .headingXs: return 19.6
        case .body, .numeric: return 21.7
        case .bodySm: return 19.5
        case .label: return 15.6
        case .labelSm: return 14.4
        case .caption: return 16.8
        case .labelXs, .overline: return 13.2
        }
    }

    /// Трекинг в em.
    var trackingEm: CGFloat {
        switch self {
        case .display: return -0.035
        case .headingLg: return -0.03
        case .heading: return -0.025
        case .headingSm: return -0.015
        default: return 0
        }
    }

    var weight: Font.Weight {
        switch self {
        case .display, .headingLg, .heading: return .bold
        case .headingSm: return .medium
        case .headingXs: return .semibold
        case .label, .labelSm, .labelXs, .overline: return .medium
        default: return .regular
        }
    }

    var isDisplay: Bool {
        switch self {
        case .display, .headingLg, .heading, .headingSm: return true
        default: return false
        }
    }

    var font: Font {
        if self == .numeric { return NLFont.ui(size, weight).monospacedDigit() }
        return isDisplay ? NLFont.display(size, weight) : NLFont.ui(size, weight)
    }
}

enum NLFont {
    static func register() {
        for name in ["Onest", "Manrope"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Onest", size: size).weight(weight)
    }

    static func display(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .custom("Manrope", size: size).weight(weight == .medium ? .semibold : weight)
    }
}

extension View {
    /// Стиль текста из шкалы: шрифт, трекинг и межстрочный разом.
    func nlType(_ style: NLType) -> some View {
        font(style.font)
            .tracking(style.size * style.trackingEm)
            .lineSpacing(max(0, style.lineHeight - style.size * 1.2))
    }

    func nlDisplay(_ size: CGFloat, _ weight: Font.Weight = .bold) -> some View {
        font(NLFont.display(size, weight))
            .tracking(-size * (size >= 24 ? 0.035 : 0.02))
    }
}

// MARK: - отступы, радиусы, размеры

/// Шаг 4pt. На экран - два ритма: плотный внутри группы (stackSm) и
/// свободный между группами (stackLg).
enum Space {
    static let s0_5: CGFloat = 2
    static let s1: CGFloat = 4
    static let s1_5: CGFloat = 6
    static let s2: CGFloat = 8
    static let s3: CGFloat = 12
    static let s4: CGFloat = 16
    static let s5: CGFloat = 20
    static let s6: CGFloat = 24
    static let s8: CGFloat = 32
    static let s12: CGFloat = 48

    static let insetSm: CGFloat = 12
    static let insetMd: CGFloat = 16
    static let insetLg: CGFloat = 24
    static let stackXs: CGFloat = 4
    static let stackSm: CGFloat = 8
    static let stackMd: CGFloat = 16
    static let stackLg: CGFloat = 24
    static let inlineSm: CGFloat = 8
    static let inlineMd: CGFloat = 12
    /// Поля страницы в приложении.
    static let page: CGFloat = 32
    static let contentMax: CGFloat = 1040
}

enum Radius {
    static let xs: CGFloat = 6
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 14
    static let xl: CGFloat = 18
}

enum Size {
    static let controlSm: CGFloat = 40
    static let controlMd: CGFloat = 48
    static let control2xs: CGFloat = 20
    static let iconSm: CGFloat = 16
    static let iconMd: CGFloat = 20
    static let iconXl: CGFloat = 32
    static let rowHeight: CGFloat = 44
    static let sidebar: CGFloat = 244
}

// MARK: - тени

enum NLShadow { case xs, md, lg, xl }

extension View {
    func nlShadow(_ level: NLShadow) -> some View { self }
}

// MARK: - поверхности

extension View {
    func nlCard(padding: CGFloat? = Space.insetLg, radius: CGFloat = Radius.xl) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self.padding(padding ?? 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(shape)
            .background(NL.surface, in: shape)
            .overlay { shape.strokeBorder(NL.border, lineWidth: 1).allowsHitTesting(false) }
    }

    /// Всплывающее: popover и линия line-soft 1.
    func nlRaised(_ level: NLShadow, radius: CGFloat = Radius.lg) -> some View {
        background(NL.popover, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(NL.border, lineWidth: Stroke.line)
            }
    }
}

// MARK: - движение

enum Motion {
    private static func out(_ d: Double) -> Animation { .timingCurve(0.2, 0.8, 0.2, 1, duration: d) }

    static let fast = out(0.22)
    /// dur-base 320: переключатель, вкладка, раскрытие.
    static let base = out(0.32)
    static let moderate = out(0.32)
    /// dur-slow 700: появление крупного блока.
    static let slow = out(0.7)
    static let position = Animation.timingCurve(0.6, 0, 0.2, 1, duration: 0.32)
    static let pop = out(0.32)
}

extension View {
    func motion<V: Equatable>(_ animation: Animation = Motion.moderate, value: V) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }
}

private struct MotionModifier<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

/// withAnimation с оглядкой на «Уменьшить движение».
func withMotion<Result>(_ animation: Animation = Motion.moderate, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : animation, body)
}
