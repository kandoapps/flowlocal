import AppKit
import SwiftUI

// Индикатор записи поверх окон у нижнего края экрана. Не забирает фокус
// (nonactivatingPanel + canBecomeKey=false) и не ловит мышь: ⌘V после него
// должен уйти в то окно, где человек печатал. Панель шире самого индикатора и
// не меняет размер: капсула сама по ширине содержимого и всегда по центру
// панели, а панель - по центру экрана.
final class PillPanel: NSPanel {
    var onPause: () -> Void = {}
    var onCancel: () -> Void = {}
    var onFinish: () -> Void = {}
    private var hoverTimer: Timer?
    static let width: CGFloat = 480
    static let height: CGFloat = 116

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
        let host = NSHostingView(rootView: PillView(pause: { [weak self] in self?.onPause() },
                                                  finish: { [weak self] in self?.onFinish() },
                                                  cancel: { [weak self] in self?.onCancel() }).environmentObject(state))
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
        if hoverTimer == nil {
            // Only the capsule itself intercepts clicks. Leave the rest of the transparent panel pass-through.
            let timer = Timer(timeInterval: 0.055, repeats: true) { [weak self] _ in
                guard let self else { return }
                let mouse = self.mouseLocationOutsideOfEventStream
                let center = self.state.pillPosition == .top ? self.frame.height - 38 : 38
                let inside = abs(mouse.y - center) < 24 && abs(mouse.x - self.frame.width / 2) < 106
                self.ignoresMouseEvents = !inside || !self.state.isBusy
            }
            RunLoop.main.add(timer, forMode: .common)
            hoverTimer = timer
        }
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
            self.hoverTimer?.invalidate()
            self.hoverTimer = nil
            self.ignoresMouseEvents = true
            self.orderOut(nil)
        }
    }
}

// Стеклянная капсула с таймером и уровнем записи.
struct PillView: View {
    let pause: () -> Void
    let finish: () -> Void
    let cancel: () -> Void
    @State private var hovered = false
    @State private var pauseTime: Date?
    @AppStorage("liveCaptions") private var captions = false
    @EnvironmentObject var state: AppState

    var body: some View {
        // Та же бегущая полоса, что и раньше: свежий звук справа, уходит
        // влево, тот же шаг и плавность - только белая на чёрном.
        let top = state.pillPosition == .top
        PillPresence(visible: visible) {
            ZStack {
            PillReadout(processing: state.phase == .processing) {
                if let since = recordingSince ?? lastSince {
                    TimelineView(.periodic(from: since, by: 1)) { context in
                        Text(Self.clock(recordingSince == nil ? frozen : (pauseTime ?? context.date).timeIntervalSince(since)))
                    }
                } else {
                    Text("0:00")
                }
            } bars: {
                LiveWaveform(color: Pill.text, count: 11, barWidth: 2.5,
                             spacing: 2.5, height: 21, floor: 0.12)
            }
            .opacity(hovered || state.paused ? 0 : 1)
            if hovered || state.paused {
                HStack(spacing: 16) {
                    if state.isRecording {
                        Button(action: pause) { Image(systemName: state.paused ? "play.fill" : "pause.fill") }
                            .help(state.paused ? "Продолжить" : "Пауза")
                        Button(action: finish) { Image(systemName: "checkmark.circle.fill").foregroundStyle(NL.spectrum[1]) }
                            .help("Завершить диктовку")
                    }
                    Button(action: cancel) { Image(systemName: "xmark.circle") }.help("Отменить")
                }
                .font(.system(size: 19)).foregroundStyle(.white).buttonStyle(.plain)
            }
            }
            .contentShape(Capsule()).onHover { hovered = $0 }
            .motion(Motion.fast, value: hovered)
        }
        .overlay(alignment: top ? .top : .bottom) {
            Group {
                if captions && visible && !state.paused {
                    CaptionStrip()
                } else if case let .failed(message) = state.phase {
                    Text(message).lineLimit(2).font(NLFont.ui(13)).foregroundStyle(.white)
                        .padding(8).frame(width: 416).background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
                }
            }.offset(y: top ? 53 : -53)
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: top ? .top : .bottom)
        .onChange(of: state.paused) { _, value in pauseTime = value ? Date() : nil }
        .onChange(of: state.phase) { old, new in
            // Запомнить начало и итог записи: на распознавании время стоит.
            if case let .recording(since, _) = new { lastSince = since }
            if case let .recording(since, _) = old, recordingSince == nil {
                frozen = Date().timeIntervalSince(since)
            }
            // Время убрать, когда капсула уже ушла: иначе она теряет его на
            // глазах и дёргается  на сжатии.
            if case .idle = new {
                hovered = false
                DispatchQueue.main.asyncAfter(deadline: .now() + PillMotion.closeTotal) {
                    if case .idle = state.phase { lastSince = nil }
                }
            }
        }
        .accessibilityElement(children: .contain)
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

/// Одинаковые размеры у капсулы и предпросмотра.
struct PillReadout<Clock: View, Bars: View>: View {
    var processing = false
    var preview = false
    @ViewBuilder let clock: () -> Clock
    @ViewBuilder let bars: () -> Bars

    var body: some View {
        let light = processing ? NL.spectrum[2] : NL.spectrum[1]
        HStack(spacing: 0) {
            Circle().fill(light).frame(width: 6, height: 6)
                .shadow(color: light.opacity(0.62), radius: 4)
                .motion(Motion.fast, value: processing)
                .padding(.trailing, 8)
            clock().font(NLFont.ui(14, .semibold).monospacedDigit())
                .foregroundStyle(Pill.text)
                .padding(.trailing, 8)
            bars()
            VoicePrism(processing: processing, preview: preview)
        }
        .padding(.leading, 16)
        .clipShape(Capsule())
    }
}

/// Только этот фрагмент перерисовывается при изменении громкости.
private struct VoicePrism: View {
    let processing: Bool
    let preview: Bool
    @ObservedObject private var meter = LevelStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let level = reduce || preview ? 0.52 : processing ? 0 : Double(meter.levels.last ?? 0)
        PrismFacet(energy: level)
            .motion(.easeOut(duration: 0.14), value: level)
            .frame(width: 73, height: 44)
            .accessibilityHidden(true)
    }
}

private struct PrismFacet: View, Animatable {
    var energy: Double
    var animatableData: Double {
        get { energy }
        set { energy = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let mid = size.height / 2
            let apex = CGPoint(x: 24, y: 6)
            let left = CGPoint(x: 6, y: 37)
            let right = CGPoint(x: 42, y: 37)
            let entry = CGPoint(x: 15, y: mid)
            func facet(_ points: [CGPoint], _ opacity: [Double]) {
                var p = Path()
                p.addLines(points)
                p.closeSubpath()
                let colors = opacity.map { Color(red: 0.78, green: 0.88, blue: 1).opacity($0) }
                ctx.fill(p, with: .linearGradient(Gradient(colors: colors), startPoint: points[0], endPoint: points[1]))
                ctx.stroke(p, with: .color(.white.opacity(0.72)), lineWidth: 0.65)
            }
            facet([apex, left, right], [0.65, 0.08, 0.25, 0.04, 0.56])
            facet([CGPoint(x: 19, y: 5), CGPoint(x: 2, y: 34), left, apex], [0.74, 0.04, 0.48])
            facet([apex, right, CGPoint(x: 38, y: 36)], [0.2, 0.8, 0.1])
            func beam(_ points: [CGPoint], _ color: Color, width: CGFloat) {
                var p = Path()
                p.addLines(points)
                ctx.drawLayer { layer in
                    layer.addFilter(.blur(radius: 3))
                    layer.stroke(p, with: .color(color.opacity(0.78)), lineWidth: 5)
                }
                ctx.stroke(p, with: .color(color), lineWidth: width)
            }
            beam([CGPoint(x: 0, y: mid), entry], .white, width: 1.25)
            for i in 0..<3 {
                let shift = Double(i - 1)
                beam([entry, CGPoint(x: 33, y: mid + shift * 2),
                      CGPoint(x: size.width + 2, y: mid + shift * (10 + energy * 9))],
                     NL.spectrum[i], width: 1.45 + energy * 0.65)
            }
            let shine = Path(ellipseIn: CGRect(x: 5, y: mid - 10, width: 20, height: 20))
            ctx.fill(shine, with: .radialGradient(Gradient(colors: [.white, .white.opacity(0.3), .clear]),
                                                  center: entry, startRadius: 0.6, endRadius: 10))
        }
    }
}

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
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PillCapsule(open: open || reduceMotion, content: content)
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
            dot = true; open = true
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
            dot = false; open = false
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

/// Стекло остаётся резким при раскрытии. Анимируем ширину, без растяжения краёв.
struct PillCapsule<Content: View>: View {
    var open = true
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .opacity(open ? 1 : 0)
            .blur(radius: open ? 0 : 3)
            // Содержимое проступает чуть позже, чем раскрывается капсула.
            .animation(open ? PillMotion.contentIn : PillMotion.contentOut, value: open)
            .frame(height: 44)
            .fixedSize()
            .background {
                GeometryReader { geo in
                    PillGlass()
                        .frame(width: open ? geo.size.width : geo.size.height, height: geo.size.height)
                        .frame(maxWidth: .infinity)
                }
            }
    }
}

private struct PillGlass: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if #available(macOS 26.0, *), !opaque {
                // Блик и кромку рисует система. Второй контур дал бы двойную линию.
                // Собственная подложка сохраняет контраст и при отключённом композитинге.
                Capsule().fill(LinearGradient(stops: [
                    .init(color: Color(white: 0.29).opacity(0.85), location: 0),
                    .init(color: Color(white: 0.085).opacity(0.86), location: 0.14),
                    .init(color: Color(white: 0.035).opacity(0.89), location: 0.82),
                    .init(color: Color(white: 0.15).opacity(0.82), location: 1)
                ], startPoint: .top, endPoint: .bottom))
                .glassEffect(.clear, in: Capsule())
            } else {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay { Capsule().fill(Color.black.opacity(opaque ? 0.92 : 0.48)) }
                    .overlay {
                        Capsule().strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.58), .white.opacity(0.13), .white.opacity(0.28)],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 1 / scale)
                    }
            }
        }
        .environment(\.colorScheme, .dark)
        .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
        .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
    }
}

/// Тайминги появления и ухода капсулы. Кривые Prisma: мягкий старт,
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

private struct CaptionStrip: View {
    @ObservedObject var live = LiveWords.shared
    var body: some View {
        if !live.words.isEmpty {
            LiveWordsTicker(width: 404).font(NLFont.ui(15, .medium))
                .padding(.horizontal, 14).frame(height: 36).background(.black.opacity(0.86), in: Capsule())
        }
    }
}
