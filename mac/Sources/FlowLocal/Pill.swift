import AppKit
import SwiftUI

// Индикатор записи поверх окон у нижнего края экрана. Не забирает фокус
// (nonactivatingPanel + canBecomeKey=false) и не ловит мышь: ⌘V после него
// должен уйти в то окно, где человек печатал. Панель шире самого индикатора и
// не меняет размер: капсула сама по ширине содержимого и всегда по центру
// панели, а панель - по центру экрана.
final class PillPanel: NSPanel {
    static let width: CGFloat = 820
    static let height: CGFloat = 96

    /// Каждое present/dismiss - новое поколение: гашение, начатое раньше,
    /// не уберёт индикатор, который успели показать снова.
    private var generation = 0

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private let state: AppState

    init(state: AppState) {
        self.state = state
        super.init(contentRect: NSRect(x: 0, y: 0, width: PillPanel.width, height: PillPanel.height),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        let host = NSHostingView(rootView: PillView().environmentObject(state))
        // Иначе NSHostingView подгоняет окно под ширину капсулы, окно растёт
        // от левого края - и капсула уезжает вбок.
        host.sizingOptions = []
        contentView = host
    }

    func present() {
        generation += 1
        if let screen = Self.activeScreen() {
            // По горизонтали - центр всего экрана, а не visibleFrame: Dock
            // сбоку сдвинул бы его. По вертикали - над Доком / под меню.
            let vf = screen.visibleFrame
            let y = state.pillPosition == .top ? vf.maxY - PillPanel.height : vf.minY
            setFrame(NSRect(x: (screen.frame.midX - PillPanel.width / 2).rounded(), y: y,
                            width: PillPanel.width, height: PillPanel.height), display: false)
        }
        // Окно не гаснет само: появление и исчезание целиком рисует капсула
        // (PillView). Раньше окно гасло быстрее капсулы и обрезало её уход.
        alphaValue = 1
        if !isVisible { orderFrontRegardless() }
    }

    /// Экран, где человек печатает: окно активного приложения, а не курсор.
    /// С двумя мониторами мышь часто на другом - и капсулу было не видно.
    private static func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        let byMouse = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard NSScreen.screens.count > 1,
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]],
              let info = list.first(where: {
                  ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
              }),
              let dict = info[kCGWindowBounds as String] as? NSDictionary,
              let cg = CGRect(dictionaryRepresentation: dict),
              let primary = NSScreen.screens.first
        else { return byMouse }
        // Координаты окон - от верхнего левого угла главного экрана, у NSScreen - от нижнего.
        let center = NSPoint(x: cg.midX, y: primary.frame.maxY - cg.midY)
        return NSScreen.screens.first { NSMouseInRect(center, $0.frame, false) } ?? byMouse
    }

    func dismiss() {
        generation += 1
        let current = generation
        // Убрать окно, когда капсула уже сжалась в точку и погасла.
        DispatchQueue.main.asyncAfter(deadline: .now() + PillMotion.closeTotal + 0.05) { [weak self] in
            guard let self, self.generation == current else { return }
            self.orderOut(nil)
        }
    }
}

// Капсула - живой шёлк («Мрамор»), время записи слева и белые полоски; ни точки,
// ни слов, ни надписей. Не настраивается. Полоски - прежняя бегущая
// волна (LiveWaveform): свежий звук справа, уходит влево; после записи
// капсула гаснет. Появляется точкой, раскрывается вширь, содержимое
// проступает следом; уходит в обратном порядке (PillMotion).
struct PillView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        // Та же бегущая полоса, что и раньше: свежий звук справа, уходит
        // влево, тот же шаг и плавность - только белая на чёрном.
        PillPresence(visible: visible) {
            HStack(spacing: 10) {
                // Сколько уже диктуется - слева от полосок. Пока идёт
                // распознавание - застывает на последнем значении.
                if let since = recordingSince ?? lastSince {
                    TimelineView(.periodic(from: since, by: 1)) { context in
                        Text(Self.clock(recordingSince == nil ? frozen : context.date.timeIntervalSince(since)))
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Pill.text)
                    }
                }
                LiveWaveform(color: Pill.text, count: 14, barWidth: 2.5,
                             spacing: 2.5, height: 18, floor: 0.12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: state.phase) { old, new in
            // Запомнить начало и итог записи: на распознавании время стоит.
            if case let .recording(since, _) = new { lastSince = since }
            if case let .recording(since, _) = old, recordingSince == nil {
                frozen = Date().timeIntervalSince(since)
            }
            // Время убрать, когда капсула уже ушла: иначе она теряет его на
            // глазах и дёргается  на сжатии.
            if case .idle = new {
                DispatchQueue.main.asyncAfter(deadline: .now() + PillMotion.closeTotal) {
                    if case .idle = state.phase { lastSince = nil }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.phase == .processing ? "Распознавание" : "Идёт запись")
    }

    @State private var lastSince: Date?
    @State private var frozen: TimeInterval = 0
    private var recordingSince: Date? {
        if case let .recording(since, _) = state.phase { return since }
        return nil
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Только запись и распознавание - остальное капсула не показывает.
    private var visible: Bool {
        switch state.phase {
        case .recording, .processing: return true
        default: return false
        }
    }
}

/// Цвета капсулы: чёрная плашка, белые полоски. Text/secondary - для
/// бегущей строки (LiveWordsTicker), в капсуле её больше нет.
enum Pill {
    static let text = Color.white
    static let secondary = Color.white.opacity(0.55)
}

/// Появление и уход капсулы - одни и те же у настоящей капсулы и у
/// предпросмотра в настройках. Точка проявляется и подрастает из 0.6, следом
/// капсула раскрывается вширь, содержимое проступает уже в раскрытой; уход -
/// в обратном порядке.
struct PillPresence<Content: View>: View {
    var visible: Bool
    /// Живой ли шёлк: предпросмотр в настройках выключает его, когда окно
    /// не впереди, чтобы не жечь процессор в фоне.
    var animate: Bool = true
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PillCapsule(live: visible && animate && !reduceMotion, open: open || reduceMotion, content: content)
            .opacity(dot ? 1 : 0)
            .scaleEffect(dot || reduceMotion ? 1 : 0.6)
            .onAppear { if visible { show() } }
            .onChange(of: visible) { _, now in now ? show() : hide() }
    }

    @State private var dot = false
    @State private var open = false
    /// Каждый show/hide - новое поколение: отложенный шаг старого не сработает.
    @State private var step = 0

    /// Появление: точка проявляется, следом капсула раскрывается вширь,
    /// а время и полоски проступают уже в раскрытой.
    private func show() {
        step += 1
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.15)) { dot = true; open = true }
            return
        }
        withAnimation(PillMotion.dotIn) { dot = true }
        let current = step
        DispatchQueue.main.asyncAfter(deadline: .now() + PillMotion.openDelay) {
            guard step == current else { return }
            withAnimation(PillMotion.widen) { open = true }
        }
    }

    /// Исчезание: содержимое гаснет, капсула сжимается в точку, точка уходит.
    private func hide() {
        step += 1
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.15)) { dot = false; open = false }
            return
        }
        withAnimation(PillMotion.narrow) { open = false }
        let current = step
        DispatchQueue.main.asyncAfter(deadline: .now() + PillMotion.dotOutDelay) {
            guard step == current else { return }
            withAnimation(PillMotion.dotOut) { dot = false }
        }
    }
}

/// Сама капсула: шёлк с едва заметной кромкой и мягкой тенью. `open` -
/// раскрыта ли вширь: закрытая - круглая точка по центру, содержимое скрыто.
struct PillCapsule<Content: View>: View {
    /// Ткань переливается только пока капсулу видно: скрытая не тратит кадры.
    var live = true
    var open = true
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .opacity(open ? 1 : 0)
            .blur(radius: open ? 0 : 3)
            // Содержимое проступает чуть позже, чем раскрывается ткань.
            .animation(open ? PillMotion.contentIn : PillMotion.contentOut, value: open)
            .padding(.horizontal, 16)
            .frame(height: 36)
            .fixedSize()
            .background {
                GeometryReader { geo in
                    let width = open ? geo.size.width : geo.size.height
                    PillSilk(live: live)
                        .clipShape(Capsule(style: .continuous))
                        .overlay {
                            // Кромка: светлая сверху, как блик на ткани, и не
                            // пропадает снизу - на тёмном окне край иначе растворялся.
                            Capsule(style: .continuous).strokeBorder(
                                LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.18)],
                                               startPoint: .top, endPoint: .bottom),
                                lineWidth: 1)
                        }
                        .frame(width: width)
                        .frame(maxWidth: .infinity)
                        .shadow(color: .black.opacity(0.25), radius: 12, y: 5)
                }
            }
    }
}

/// Тайминги появления и ухода капсулы. Кривые «Шёлка»: мягкий старт,
/// точная остановка, без пружин и перелёта.
enum PillMotion {
    private static func out(_ d: Double) -> Animation { .timingCurve(0.2, 0.8, 0.2, 1, duration: d) }
    private static func inOut(_ d: Double) -> Animation { .timingCurve(0.6, 0, 0.2, 1, duration: d) }

    static let dotIn = out(0.22)
    static let openDelay = 0.08
    static let widen = out(0.42)
    static let contentIn = out(0.3).delay(0.14)
    static let contentOut = Animation.easeIn(duration: 0.12)
    static let narrow = inOut(0.28).delay(0.06)
    static let dotOutDelay = 0.26
    static let dotOut = Animation.timingCurve(0.4, 0, 1, 1, duration: 0.18)
    /// Сколько длится уход целиком - потом окно капсулы можно убрать.
    static let closeTotal = dotOutDelay + 0.18
}

/// Фон капсулы - шейдер Silk.metal (узор «Мрамор»): ткань медленно течёт,
/// пока идёт запись. Нет Silk.metallib (собирали без Metal) - кадр Silk.jpg.
private struct PillSilk: View {
    var live: Bool
    /// С этой секунды начинается узор - как в макете: красивый кадр с первого показа.
    private static let start = Date().addingTimeInterval(-8)
    private static let library: ShaderLibrary? = Bundle.main
        .url(forResource: "Silk", withExtension: "metallib")
        .map { ShaderLibrary(url: $0) }

    /// Фазу считаем в Double и сворачиваем по модулю 2π: иначе через несколько
    /// часов работы Float в шейдере перестаёт различать соседние пиксели и
    /// шёлк распадается на полосы и квадраты.
    private static func phase(_ value: Double) -> Float {
        Float(value.truncatingRemainder(dividingBy: 2 * .pi))
    }

    var body: some View {
        if let library = Self.library {
            TimelineView(.animation(paused: !live)) { context in
                // ×2.2 - ткань заметно течёт, но не мельтешит.
                let t = context.date.timeIntervalSince(Self.start) * 2.2
                let phase = SIMD4<Float>(Self.phase(t * 0.20), Self.phase(t * 0.17),
                                         Self.phase(t * 0.13), Self.phase(t * 0.11))
                GeometryReader { geo in
                    // Сплошная заливка: у системного цвета текста в светлой
                    // теме прозрачность 0.85 - капсула через неё просвечивала.
                    Rectangle().fill(Color.black)
                        .colorEffect(library.silkMarble(.float2(geo.size),
                                                        .float4(phase.x, phase.y, phase.z, phase.w)))
                }
            }
            .accessibilityHidden(true)
        } else {
            SilkFill()
        }
    }
}
