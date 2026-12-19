import AppKit
import SwiftUI

// Примитивы Prisma для SwiftUI: кнопки, переключатель, выпадающий
// выбор, алерт, бейдж, пустое состояние, заголовок страницы, строки
// «ключ - значение», полоса показателей. Плюс своё для диктовки: волна,
// сочетания клавиш, действия над диктовками.

// MARK: - кнопки

struct NLButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, ghost, danger }
    enum Scale { case sm, md }

    var kind: Kind = .secondary
    var scale: Scale = .md
    var iconOnly = false

    func makeBody(configuration: Configuration) -> some View {
        NLButtonBody(configuration: configuration, kind: kind, scale: scale, iconOnly: iconOnly)
    }
}

private struct NLButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: NLButtonStyle.Kind
    let scale: NLButtonStyle.Scale
    let iconOnly: Bool
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let height = scale == .sm ? Size.controlSm : Size.controlMd
        let shape = Capsule(style: .continuous)
        configuration.label
            .labelStyle(NLButtonLabelStyle(iconOnly: iconOnly))
            .font(NLFont.ui(scale == .sm ? 14 : 16, .medium))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, iconOnly ? 0 : (scale == .sm ? Space.s3 : Space.s4))
            .frame(minWidth: iconOnly ? height : nil)
            .frame(height: height)
            .background(background, in: shape)
            .overlay { shape.strokeBorder(border, lineWidth: Stroke.line) }
            .contentShape(shape)
            .background {
                if kind != .ghost {
                    shape.stroke(LinearGradient(colors: NL.spectrum, startPoint: .leading, endPoint: .trailing), lineWidth: 4)
                        .opacity(hover && enabled ? 1 : 0)
                }
            }
            .scaleEffect(pressed && !reduceMotion ? 0.96 : 1)
            .onHover { hover = $0 && enabled }
            .motion(Motion.fast, value: hover)
            .motion(Motion.fast, value: configuration.isPressed)
    }

    private var pressed: Bool { configuration.isPressed && enabled }

    private var background: Color {
        guard enabled else { return kind == .ghost ? .clear : NL.disabled }
        switch kind {
        case .primary: return NL.textPrimary.opacity(pressed ? 0.8 : 1)
        case .danger: return pressed ? NL.dangerActive : NL.danger
        case .secondary: return pressed ? NL.subtle : .clear
        case .ghost: return pressed ? NL.active : hover ? NL.hover : .clear
        }
    }

    private var foreground: Color {
        guard enabled else { return NL.textDisabled }
        switch kind {
        case .primary: return NL.canvas
        case .danger: return NL.textOnAccent
        case .secondary: return NL.textPrimary
        case .ghost: return iconOnly ? NL.iconSecondary : NL.textPrimary
        }
    }

    private var border: Color {
        guard kind == .secondary else { return .clear }
        return enabled ? NL.borderHover : NL.border
    }
}

/// Иконка 16pt и подпись через 6pt; у кнопки-иконки подпись уходит в
/// доступность.
private struct NLButtonLabelStyle: LabelStyle {
    let iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        if iconOnly {
            configuration.icon
                .font(.system(size: 13, weight: .regular))
                .frame(width: Size.iconSm, height: Size.iconSm)
        } else {
            HStack(spacing: Space.s1_5) {
                configuration.icon.font(.system(size: 12, weight: .regular))
                configuration.title
            }
        }
    }
}

extension View {
    func nlButton(_ kind: NLButtonStyle.Kind = .secondary, _ scale: NLButtonStyle.Scale = .md) -> some View {
        buttonStyle(NLButtonStyle(kind: kind, scale: scale))
    }

    func nlIconButton(_ scale: NLButtonStyle.Scale = .sm) -> some View {
        buttonStyle(NLButtonStyle(kind: .ghost, scale: scale, iconOnly: true))
    }
}

/// .btn--link: текст-ссылка акцентного цвета.
struct NLLinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        LinkBody(configuration: configuration)
    }

    private struct LinkBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        var body: some View {
            configuration.label
                .nlType(.label)
                .foregroundStyle(NL.textAccent)
                .underline(hover)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// Сегменты: мягкая дорожка surface, выбранный пункт - белой плашкой с
/// кромкой (как клавиша), она переезжает. Для 2-4 вариантов.
struct PrismaSegmented<Item: Hashable & Identifiable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let selected = selection == item
                Button {
                    withMotion(Motion.position) { selection = item }
                } label: {
                    Text(title(item))
                        .font(NLFont.ui(12.5, .medium))
                        .foregroundStyle(selected ? NL.textPrimary : NL.textSecondary)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(NL.key)
                                    .overlay {
                                        Capsule()
                                            .strokeBorder(NL.keyLine, lineWidth: Stroke.line)
                                    }
                                    .matchedGeometryEffect(id: "segment", in: thumb)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(NL.surface, in: Capsule())
    }
}

extension View {
    /// Поле Prisma: мягкая surface без рамки; в фокусе (или пока ждёт
    /// ввода) - белый фон и зелёная линия 2.
    func prismaField(_ active: Bool, radius: CGFloat = Radius.md) -> some View {
        background(active ? NL.canvas : NL.surface,
                   in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(active ? NL.borderFocus : NL.border, lineWidth: active ? 2 : 1)
            }
    }
}

// MARK: - текст и структура

/// Шапка страницы: заголовок Manrope, описание ink-soft, справа действия.
/// Без линии под шапкой - её отделяет воздух.
struct PageHeader<Actions: View>: View {
    let title: String
    let description: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(alignment: .top, spacing: Space.s4) {
            VStack(alignment: .leading, spacing: Space.s1) {
                Text(title)
                    .nlType(.display)
                    .foregroundStyle(NL.textPrimary)
                    .padding(.bottom, Space.s1)
                Text(description)
                    .nlType(.body)
                    .foregroundStyle(NL.textSecondary)
                    .frame(maxWidth: Space.contentMax, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            HStack(spacing: Space.s2) { actions() }
        }
        .padding(.bottom, Space.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PageHeader where Actions == EmptyView {
    init(title: String, description: String) {
        self.init(title: title, description: description) { EmptyView() }
    }
}

/// Заголовок группы над карточкой или списком - heading-sm, справа - одно
/// тихое действие.
struct SectionTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .nlType(.headingSm)
                .foregroundStyle(NL.textPrimary)
            Spacer(minLength: Space.s2)
            trailing()
        }
    }
}

extension SectionTitle where Trailing == EmptyView {
    init(_ title: String) { self.init(title: title) { EmptyView() } }
}

/// .kv-row: ключ третичным, значение - основным, цифры моноширинные.
struct KVRow: View {
    let key: String
    let value: String
    var last = false

    var body: some View {
        HStack {
            Text(key)
                .nlType(.bodySm)
                .foregroundStyle(NL.textTertiary)
            Spacer(minLength: Space.s4)
            Text(value)
                .nlType(.bodySm)
                .monospacedDigit()
                .foregroundStyle(NL.textPrimary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, Space.s2)
        .overlay(alignment: .bottom) {
            if !last { NL.border.frame(height: Stroke.line) }
        }
    }
}

/// Пояснение под карточкой: caption третичным, от одного левого края.
struct FormFooter: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .nlType(.caption)
            .foregroundStyle(NL.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - алерт, бейдж, пустое состояние

/// .alert: подложка -subtle, иконка и заголовок цветом состояния, текст
/// вторичным. На экране - не больше одного тонированного блока.
struct NLAlert: View {
    enum Kind { case info, warning, danger }

    let kind: Kind
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: Space.s2) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(tone)
                .frame(width: Size.iconSm, height: 19.5)
            VStack(alignment: .leading, spacing: Space.s0_5) {
                Text(title)
                    .nlType(.label)
                    .foregroundStyle(tone)
                    .padding(.top, 2)
                Text(message)
                    .nlType(.bodySm)
                    .foregroundStyle(NL.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.s3)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .nlButton(.secondary, .sm)
            }
        }
        .padding(.vertical, Space.s3)
        .padding(.horizontal, Space.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay {
            if kind != .info {
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .strokeBorder(tone, lineWidth: Stroke.line)
            }
        }
    }

    private var icon: String {
        switch kind {
        case .info: return "info.circle"
        case .warning: return "exclamationmark.triangle"
        case .danger: return "exclamationmark.octagon"
        }
    }

    private var tone: Color {
        switch kind {
        case .info: return NL.textInfo
        case .warning: return NL.textWarning
        case .danger: return NL.textDanger
        }
    }

    private var fill: Color {
        switch kind {
        case .info: return NL.surface
        case .warning, .danger: return NL.canvas
        }
    }
}

/// Тег-состояние: таблетка с линией 1.5 и точкой цвета состояния.
struct NLBadge: View {
    enum Kind { case neutral, success, warning, danger }
    let title: String
    var kind: Kind = .neutral

    var body: some View {
        HStack(spacing: Space.s1) {
            Circle().fill(foreground).frame(width: 6, height: 6)
            Text(title)
        }
        .nlType(.labelSm)
        .foregroundStyle(foreground)
        .padding(.horizontal, Space.s2 + 2)
        .frame(height: Size.control2xs + 2)
        .overlay { Capsule().strokeBorder(NL.border, lineWidth: Stroke.line) }
    }

    private var foreground: Color {
        switch kind {
        case .neutral: return NL.textSecondary
        case .success: return NL.textSuccess
        case .warning: return NL.textWarning
        case .danger: return NL.textDanger
        }
    }

}

/// .empty-state: иконка 32 третичным, заголовок 16/600, одно предложение и
/// одно действие. По центру - единственное место, где текст центрируется.
struct NLEmptyState<Action: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder var action: () -> Action

    var body: some View {
        VStack(spacing: Space.s2) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(NL.iconTertiary)
                .frame(width: Size.iconXl, height: Size.iconXl)
                .padding(.bottom, Space.s2)
            Text(title)
                .nlType(.headingSm)
                .foregroundStyle(NL.textPrimary)
            Text(message)
                .nlType(.bodySm)
                .foregroundStyle(NL.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
                .fixedSize(horizontal: false, vertical: true)
            action().padding(.top, Space.s2)
        }
        .padding(.vertical, Space.s12)
        .padding(.horizontal, Space.s6)
        .frame(maxWidth: .infinity)
    }
}

extension NLEmptyState where Action == EmptyView {
    init(symbol: String, title: String, message: String) {
        self.init(symbol: symbol, title: title, message: message) { EmptyView() }
    }
}

// MARK: - показатели

/// Показатели одной полосой: один регион с границей, внутри - деление
/// линиями, а не карточка на каждое число.
struct StatStrip: View {
    struct Item: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    let items: [Item]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                VStack(alignment: .leading, spacing: Space.s1) {
                    Text(item.label)
                        .nlType(.caption)
                        .foregroundStyle(NL.textTertiary)
                    Text(item.value)
                        .nlDisplay(22, .medium)
                        .monospacedDigit()
                        .foregroundStyle(NL.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Space.insetLg)
                .padding(.vertical, Space.insetMd)
                .overlay(alignment: .leading) {
                    if index > 0 { NL.canvas.frame(width: 3) }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .nlCard(padding: 0)
    }
}

// MARK: - волна

/// Волна уровня: капсулы от центра, свежий звук справа, старый гаснет к
/// левому краю. Цвет - нейтральный: волна - данные, а не украшение.
struct Waveform: View {
    let levels: [Float]
    var color: Color = NL.iconSecondary
    var count = 48
    var barWidth: CGFloat = 3
    var spacing: CGFloat = 3
    var height: CGFloat = 64
    var floor: CGFloat = 0.06
    var fade = true

    var body: some View {
        let tail = Array(levels.suffix(count))
        let values = Array(repeating: Float(0), count: max(0, count - tail.count)) + tail
        HStack(alignment: .center, spacing: spacing) {
            ForEach(values.indices, id: \.self) { i in
                Capsule()
                    .fill(color)
                    .frame(width: barWidth, height: max(barWidth, height * max(floor, CGFloat(values[i]))))
            }
        }
        .frame(height: height)
        .mask {
            if fade {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.25)],
                               startPoint: .leading, endPoint: .trailing)
            } else {
                Color.black
            }
        }
        // Без анимации высоты: волна - бегущая лента, каждый кадр столбики
        // сдвигаются на место соседа. Анимация тянула каждый от чужой высоты
        // к новой - и волна прыгала вверх-вниз вразнобой вместо того, чтобы течь.
        .accessibilityHidden(true)
    }
}

/// Живая волна записи - бегущая полоса: новые столбики появляются справа и
/// уезжают влево. Плавная: полоса едет непрерывно, на доли пикселя за кадр,
/// а самый свежий столбик справа растёт вместе с голосом (быстро вверх, мягко
/// вниз) и только потом уезжает. Левый край растворяется.
struct LiveWaveform: View {
    var color: Color = NL.iconSecondary
    var count = 48
    var barWidth: CGFloat = 3
    var spacing: CGFloat = 3
    var height: CGFloat = 64
    var floor: CGFloat = 0.1
    /// Сколько секунд столбик проходит один шаг влево.
    var step: Double = 0.075
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var strip = SmoothStrip()

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.2 : 1.0 / 60)) { context in
            Canvas { ctx, size in
                let t = context.date.timeIntervalSinceReferenceDate
                let (values, phase) = strip.step(count: count, level: Double(LevelStore.shared.levels.last ?? 0),
                                                 at: t, step: step)
                let pitch = barWidth + spacing
                for (i, v) in values.enumerated() {
                    let h = max(barWidth, size.height * max(floor, CGFloat(v)))
                    let x = (CGFloat(i) - CGFloat(phase)) * pitch
                    let rect = CGRect(x: x, y: (size.height - h) / 2, width: barWidth, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(color))
                }
            }
        }
        .frame(width: CGFloat(count) * barWidth + CGFloat(max(0, count - 1)) * spacing, height: height)
        .clipped()
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.3)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .accessibilityHidden(true)
    }
}

/// Состояние полосы между кадрами. Живёт в @State: на перерисовку не влияет.
final class SmoothStrip {
    private var values: [Double] = []
    private var live: Double = 0
    private var phase: Double = 0
    private var last: Double?

    /// Столбики слева направо и сдвиг полосы влево в долях шага.
    func step(count: Int, level: Double, at time: Double, step: Double) -> ([Double], Double) {
        if values.count != count + 1 { values = Array(repeating: 0, count: count + 1) }
        let dt = min(max(time - (last ?? time), 0), 0.1)
        last = time
        let speed = level > live ? 18.0 : 7.0
        live += (level - live) * (1 - exp(-speed * dt))
        phase += dt / step
        while phase >= 1 {
            values.removeFirst()
            values.append(live)
            phase -= 1
        }
        // Самый правый столбик ещё растёт вместе с голосом.
        values[values.count - 1] = live
        return (values, phase)
    }
}

// MARK: - сочетания клавиш

/// Сочетание знаками macOS: ⌃⇧Пробел.
struct ShortcutText: View {
    let preset: HotkeyPreset

    var body: some View {
        Text(preset.label)
            .accessibilityLabel(preset.keys.map(KeyGlyph.word).joined(separator: " "))
    }
}

/// Сочетание моноширинным в тихой подложке - как значение, а не кнопка.
struct ShortcutValue: View {
    let preset: HotkeyPreset

    var body: some View {
        ShortcutText(preset: preset)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .foregroundStyle(NL.textPrimary)
            .padding(.horizontal, Space.s2 + 2)
            .frame(height: 24)
            .overlay { Capsule().strokeBorder(NL.border, lineWidth: Stroke.line) }
    }
}

// MARK: - состояние

/// Состояние словом и знаком: цвет не единственный носитель смысла.
struct StatusLabel: View {
    enum Kind { case ready, busy, caution, failure }

    let title: String
    let kind: Kind

    var body: some View {
        switch kind {
        case .ready: NLBadge(title: title, kind: .success)
        case .caution: NLBadge(title: title, kind: .warning)
        case .failure: NLBadge(title: title, kind: .danger)
        case .busy:
            HStack(spacing: Space.s1_5) {
                ProgressView().controlSize(.mini)
                Text(title)
            }
            .nlType(.labelSm)
            .foregroundStyle(NL.textSecondary)
        }
    }
}

// MARK: - диктовки

/// Текст диктовки; нераспознанная - предупреждением.
struct EntryText: View {
    let entry: Entry
    var lines: Int?

    var body: some View {
        if entry.failed {
            HStack(spacing: Space.s1_5) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(NL.textWarning)
                Text("Речь не распознана").foregroundStyle(NL.textSecondary)
            }
        } else {
            Text(entry.text)
                .foregroundStyle(NL.textPrimary)
                .lineLimit(lines)
        }
    }
}

/// Действия над диктовками - одни и те же в контекстном меню и в меню
/// «Диктовка». В строке меню «Скопировать» и «Удалить» живут в «Правке»
/// (⌘C, ⌫), поэтому там их второй раз нет.
struct EntryCommands: View {
    @ObservedObject var state: AppState
    let entries: [Entry]
    let actions: AppActions
    var undo: UndoManager?
    var editing = true

    var body: some View {
        let one = entries.count == 1 ? entries.first : nil
        if let one {
            Button(one.favorite == true ? "Убрать из избранного" : "В избранное") { state.toggleFavorite(one.id) }
            Button("В мини-редактор") { MiniEditor.shared.show(state, text: one.text) }.disabled(one.failed)
        }
        let playable = one.map { AudioStore.exists($0.audio) } ?? false
        let recorded = entries.filter { AudioStore.exists($0.audio) }
        Button("Вставить в активное окно") { if let one { actions.paste(one) } }
            .disabled(one == nil || one?.failed == true)
        if editing {
            Button("Скопировать") { Clipboard.copy(entries) }
                .disabled(!entries.contains { !$0.failed })
        }
        Divider()
        Button(one != nil && state.playing == one?.id ? "Остановить воспроизведение" : "Прослушать") {
            if let one { actions.play(one) }
        }
        .disabled(!playable)
        Button("Распознать заново") { recorded.forEach(actions.rerecognize) }
            .disabled(recorded.isEmpty)
        Button("Исправить…") { state.editing = one }
            .disabled(one == nil || one?.failed == true)
        if editing {
            Divider()
            Button("Удалить") { state.delete(Set(entries.map(\.id)), undo: undo) }
                .disabled(entries.isEmpty)
        }
    }
}

enum Clipboard {
    /// Текст диктовок в буфер обмена; несколько - через пустую строку.
    static func copy(_ entries: [Entry]) {
        let text = entries.filter { !$0.failed }.map(\.text).joined(separator: "\n\n")
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
