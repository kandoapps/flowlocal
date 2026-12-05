import AppKit
import SwiftUI

// Тема FlowLocal (2026-12) - дизайн-система «Шёлк» (Материалы/Silk.zip):
// белое, чёрное и кобальт #0033e6. Только сплошные цвета - ни прозрачности,
// ни теней, ни серых плашек; заголовки и числа - Unbounded, текст - Onest.
// Одна живая вещь на окно - кадр кобальтового шёлка на карточке недели. Имена
// токенов прежние (NL), поэтому экраны и компоненты меняются вместе. В коде
// экранов - только эти имена, никаких «сырых» цветов и размеров шрифта.

// MARK: - цвет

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

/// Токены «Шёлка»: bg, surface, surface-2, ink, ink-soft, line-soft, cobalt,
/// cobalt-ink. Светлая тема - белая, тёмная - чистый чёрный. Кобальт - один
/// акцент на экран.
enum NL {
    // Фоны: canvas - страница, surface - карточки, sidebar - левая колонка.
    // Светлая - токены «Шёлка»; тёмная - чистый чёрный и нейтральный графит,
    // без синевы (вариант C, выбран Ромой 05.12).
    static let canvas = dynamic(hex(0xFFFFFF), hex(0x000000))
    static let surface = dynamic(hex(0xF3F5FC), hex(0x151517))
    static let sidebar = dynamic(hex(0xF3F5FC), hex(0x0F0F11))
    /// surface-2: наведение, выбранный пункт, трек переключателя.
    static let subtle = dynamic(hex(0xE6EBFA), hex(0x222226))
    static let hover = subtle
    static let active = dynamic(hex(0xD7DEF2), hex(0x2C2C31))
    static let rowHover = subtle
    static let selected = subtle
    static let disabled = subtle
    static let popover = dynamic(hex(0xFFFFFF), hex(0x151517))
    static let chartBar = dynamic(hex(0xD7DEF2), hex(0x2A2A2F))
    static let chartBarHover = dynamic(hex(0x0033E6), hex(0x6F8FFF))

    /// Ступени календаря активности: сплошной кобальт от светлого к полному.
    static let heat1 = dynamic(hex(0xC2CEF8), hex(0x0D1A4A))
    static let heat2 = dynamic(hex(0x8AA2F3), hex(0x0A2690))
    static let heat3 = dynamic(hex(0x4A6CEC), hex(0x0033E6))

    static let accent = dynamic(hex(0x0033E6), hex(0x0033E6))
    static let accentHover = accent
    static let accentActive = dynamic(hex(0x0029B8), hex(0x0029B8))
    static let accentSubtle = subtle

    // Состояния - только состояния, не декор. Жёлтого в «Шёлке» нет:
    // предупреждение говорит красным, подложки - surface-2.
    static let success = dynamic(hex(0x00995C), hex(0x2FD08A))
    static let successSubtle = subtle
    static let warning = dynamic(hex(0xE5213B), hex(0xFF5468))
    static let warningSubtle = subtle
    static let danger = warning
    static let dangerSubtle = subtle
    static let dangerHover = danger
    static let dangerActive = dynamic(hex(0xC41A30), hex(0xE04458))
    static let infoSubtle = subtle

    // Текст
    static let textPrimary = dynamic(hex(0x000000), hex(0xFFFFFF))
    static let textSecondary = dynamic(hex(0x2A2F45), hex(0xC4C4CA))
    static let textTertiary = dynamic(hex(0x5B6078), hex(0x85858D))
    static let textQuaternary = dynamic(hex(0x777D96), hex(0x6B6B73))
    static let textDisabled = dynamic(hex(0xAFB6CE), hex(0x3E3E44))
    static let textPlaceholder = textQuaternary
    static let textOnAccent = dynamic(hex(0xFFFFFF), hex(0xFFFFFF))
    /// Кобальт текстом: в тёмной теме светлее, чтобы читался на чёрном.
    static let textAccent = dynamic(hex(0x0033E6), hex(0x6F8FFF))
    static let textSuccess = success
    static let textWarning = warning
    static let textDanger = danger
    static let textInfo = textAccent

    // Иконки - те же ступени, что у текста
    static let iconPrimary = textPrimary
    static let iconSecondary = textSecondary
    static let iconTertiary = textTertiary
    static let iconAccent = textAccent

    // Линии - сплошные
    static let border = dynamic(hex(0xE3E7F3), hex(0x232326))
    static let borderSubtle = dynamic(hex(0xEDF0F8), hex(0x1C1C1F))
    static let borderStrong = dynamic(hex(0xC9D0E6), hex(0x3A3A40))
    static let borderHover = textPrimary
    static let borderFocus = textAccent
    static let borderDanger = danger
    static let ringFocus = textAccent
    static let sidebarBorder = sidebar
    /// Кромка окна - видна и на тёмных обоях.
    static let windowEdge = dynamic(hex(0xD7DEF2), hex(0x3A3A40))

    /// Клавиша в подсказке сочетания: плашка и её кромка.
    static let key = dynamic(hex(0xFFFFFF), hex(0x1B1B1E))
    static let keyLine = dynamic(hex(0xD7DEF2), hex(0x333338))

    /// В «Шёлке» бликов у поверхностей нет.
    static let raisedHighlight = Color.clear
}

/// Толщина линии - одна на всё: обводки, разделители, иконки.
enum Stroke {
    static let line: CGFloat = 1.5
}

// MARK: - шрифт

/// Шкала «Шёлка» под окно приложения: заголовки и крупные числа - Unbounded
/// с отрицательным трекингом, всё остальное - Onest. Без капса.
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

/// Onest и Unbounded лежат в Resources/Fonts и регистрируются при запуске;
/// нет файла - системный шрифт, вид тот же по размерам.
enum NLFont {
    static let family = "Onest"
    private static var registered = false
    private static var displayRegistered = false

    static func register() {
        if !registered, let url = Bundle.main.url(forResource: "Onest", withExtension: "ttf",
                                                  subdirectory: "Fonts") {
            registered = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
                || NSFont(name: family, size: 12) != nil
        }
        if !displayRegistered {
            var ok = true
            for name in ["Unbounded-Medium", "Unbounded-Bold"] {
                guard let url = Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
                else { ok = false; continue }
                if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil),
                   NSFont(name: name, size: 12) == nil { ok = false }
            }
            displayRegistered = ok
        }
    }

    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        registered ? .custom(family, size: size).weight(weight) : .system(size: size, weight: weight)
    }

    /// Unbounded: 700 - заголовки, 500 - карточки и числа. Широкий - кегль
    /// меньше, чем был бы у Onest на том же месте.
    static func display(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        let bold = weight == .bold || weight == .heavy || weight == .black || weight == .semibold
        guard displayRegistered else { return .system(size: size, weight: bold ? .bold : .medium) }
        return .custom(bold ? "Unbounded-Bold" : "Unbounded-Medium", size: size)
    }
}

extension View {
    /// Стиль текста из шкалы: шрифт, трекинг и межстрочный разом.
    func nlType(_ style: NLType) -> some View {
        font(style.font)
            .tracking(style.size * style.trackingEm)
            .lineSpacing(max(0, style.lineHeight - style.size * 1.2))
    }

    /// Заголовок Unbounded произвольного кегля с трекингом «Шёлка».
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
    static let insetLg: CGFloat = 20
    static let stackXs: CGFloat = 4
    static let stackSm: CGFloat = 8
    static let stackMd: CGFloat = 16
    static let stackLg: CGFloat = 24
    static let inlineSm: CGFloat = 8
    static let inlineMd: CGFloat = 12
    /// Поля страницы в приложении.
    static let page: CGFloat = 40
    static let contentMax: CGFloat = 760
}

/// Squircle-радиусы «Шёлка» в масштабе окна: поля - md, карточки - xl,
/// шёлк - silk. Кнопки, теги и переключатели - всегда таблетка.
enum Radius {
    static let xs: CGFloat = 6
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 14
    static let xl: CGFloat = 20
    static let silk: CGFloat = 28
}

enum Size {
    static let controlSm: CGFloat = 30
    static let controlMd: CGFloat = 36
    static let control2xs: CGFloat = 20
    static let iconSm: CGFloat = 16
    static let iconMd: CGFloat = 20
    static let iconXl: CGFloat = 32
    static let rowHeight: CGFloat = 44
    static let sidebar: CGFloat = 220
}

// MARK: - тени

/// В «Шёлке» теней нет: глубину дают контраст и шёлк. Уровни оставлены,
/// чтобы старые вызовы не ломались, - всплывающее отделяет линия.
enum NLShadow { case xs, md, lg, xl }

extension View {
    func nlShadow(_ level: NLShadow) -> some View { self }
}

// MARK: - поверхности

extension View {
    /// Карточка: сплошная surface, squircle, без рамки и тени.
    func nlCard(padding: CGFloat? = Space.insetLg, radius: CGFloat = Radius.xl) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self.padding(padding ?? 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(shape)
            .background(NL.surface, in: shape)
    }

    /// Всплывающее: popover и линия line-soft 1.5.
    func nlRaised(_ level: NLShadow, radius: CGFloat = Radius.lg) -> some View {
        background(NL.popover, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(NL.border, lineWidth: Stroke.line)
            }
    }
}

// MARK: - движение

/// Движение «Шёлка»: мягко в начале, точно в конце (ease-out), без пружин
/// и перелёта. Наведение и нажатие - самые короткие, блоки - длиннее.
enum Motion {
    private static func out(_ d: Double) -> Animation { .timingCurve(0.2, 0.8, 0.2, 1, duration: d) }

    /// dur-fast 160: наведение, нажатие.
    static let fast = out(0.16)
    /// dur-base 320: переключатель, вкладка, раскрытие.
    static let base = out(0.32)
    static let moderate = out(0.32)
    /// dur-slow 700: появление крупного блока.
    static let slow = out(0.7)
    /// ease-silk: смена положения (выбранный пункт, вкладка).
    static let position = Animation.timingCurve(0.6, 0, 0.2, 1, duration: 0.32)
    /// Появление капсулы записи - без перелёта.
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
