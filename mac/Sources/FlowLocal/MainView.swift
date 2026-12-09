import AppKit
import SwiftUI

/// Что окна умеют попросить у приложения. Замыкания подключает AppDelegate,
/// вью про контроллер не знают.
struct AppActions {
    var toggleDictation: () -> Void = {}
    var cancelDictation: () -> Void = {}
    var paste: (Entry) -> Void = { _ in }
    var rerecognize: (Entry) -> Void = { _ in }
    var play: (Entry) -> Void = { _ in }
    var openLog: () -> Void = {}
    /// Ещё раз завести окружение распознавания (не скачалось - нет сети).
    var retrySetup: () -> Void = {}
    var openRecordings: () -> Void = {}
    /// ⌘, и шестерёнка в сайдбаре: раздел «Настройки».
    var openSettings: () -> Void = {}
    var setLaunchAtLogin: (Bool) -> Void = { _ in }
    /// Пока ждём новое сочетание, свои сочетания не слушаем: иначе они бы и сработали.
    var bindHotkeys: () -> Void = {}
    var unbindHotkeys: () -> Void = {}
    var showMain: () -> Void = {}
    var showTutorial: () -> Void = {}
    var find: () -> Void = {}
}

enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    static let helpURL = URL(string: "https://github.com/kandoapps/flowlocal/tree/main/mac#readme")!
}

// Главное окно - одно на всё: слева сайдбар с разделами, неделей и
// состоянием, справа раздел. Заголовка у окна нет - «светофоры» лежат на
// сайдбаре, а за верхнюю полосу и пустое место сайдбара окно можно тянуть.
// Смена раздела - новый проступает со сдвигом, прежний уходит сразу.
struct MainView: View {
    @EnvironmentObject var state: AppState
    let actions: AppActions

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(actions: actions)
            NL.sidebarBorder.frame(width: 1)
            VStack(spacing: 0) {
                WindowDragArea()
                    .frame(height: Space.s8 + Space.s1)
                // Смена раздела без общей анимации: прежний раздел уходит
                // сразу, новый проступает сам (PageAppear). С переходом в
                // ZStack уходящий держался поверх нового, пока шла пружина.
                Group {
                    switch state.tab {
                    case .home: HomeView(actions: actions)
                    case .history: HistoryView(actions: actions)
                    case .stats: StatsView()
                    case .style: StyleView()
                    case .dictionary: DictionaryView()
                    case .files: FilesView()
                    case .settings: SettingsView(actions: actions)
                    }
                }
                .id(state.tab)
                .modifier(PageAppear())
                .transaction(value: state.tab) { $0.animation = nil }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(NL.canvas)
        }
        .ignoresSafeArea(.container, edges: .top)
        // Кромка окна: на тёмных обоях чёрное окно иначе сливается с фоном.
        // Форма повторяет скругление самого окна.
        .overlay {
            WindowEdge()
        }
        .frame(minWidth: 820, minHeight: 540)
        .background(NL.canvas)
        .tint(NL.accent)
        .sheet(item: $state.editing) { entry in
            EditEntrySheet(entry: entry)
        }
        .modifier(SceneBridgeCapture())
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Новый раздел проступает со сдвигом на 6pt - своей анимацией, не
/// общей со сменой раздела.
private struct PageAppear: ViewModifier {
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 6)
            .onAppear {
                if reduceMotion { shown = true } else { withAnimation(Motion.moderate) { shown = true } }
            }
    }
}

/// Страница раздела: колонка до 760pt по центру, поля 40pt.
struct PageScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28, content: content)
                .frame(maxWidth: Space.contentMax, alignment: .leading)
                .padding(.horizontal, Space.page)
                .padding(.top, Space.s3)
                .padding(.bottom, Space.s12)
                .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.automatic)
    }
}

// MARK: - сайдбар

private struct Sidebar: View {
    @EnvironmentObject var state: AppState
    let actions: AppActions
    @Namespace private var thumb

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Место «светофоров».
            Color.clear.frame(height: 50)
            ForEach(Tab.allCases) { tab in
                NavItem(tab: tab, selected: state.tab == tab, namespace: thumb) {
                    withMotion(Motion.position) { state.tab = tab }
                }
            }
            Spacer(minLength: Space.s4)
            if !state.history.isEmpty {
                WeekCard()
                    .transition(.opacity)
            }
            UpdateBadge(actions: actions)
                .padding(.top, Space.s3)
            WhisperSwitch()
                .padding(.top, Space.s3)
            StatusLine(actions: actions)
                .padding(.top, Space.s2)
        }
        .padding(.horizontal, Space.s3)
        .padding(.bottom, Space.s3 + 2)
        .frame(width: Size.sidebar)
        .frame(maxHeight: .infinity, alignment: .top)
        .background { WindowDragArea() }
        .background(NL.sidebar)
        .motion(Motion.moderate, value: state.history.isEmpty)
    }
}

/// Пункт сайдбара: значок и название. Выбранный - плашкой surface-2,
/// она переезжает под новый пункт.
private struct NavItem: View {
    let tab: Tab
    let selected: Bool
    let namespace: Namespace.ID
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                Text(tab.title)
                    .font(NLFont.ui(13.5, .medium))
                Spacer(minLength: 0)
                if tab == .files { FilesProgress() }
            }
            .foregroundStyle(selected || hover ? NL.textPrimary : NL.textSecondary)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .fill(NL.subtle)
                        .matchedGeometryEffect(id: "thumb", in: namespace)
                } else if hover {
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .fill(NL.subtle)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(Motion.fast, value: hover)
        .help("\(tab.title) (⌘\(String(tab.shortcut.character)))")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Неделя в сайдбаре - единственная живая вещь окна: слова и сэкономленное
/// время белым по кадру кобальтового шёлка.
private struct WeekCard: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("На этой неделе")
                .nlType(.caption)
            Text(grouped(state.wordsWeek))
                .nlDisplay(22, .medium)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
                .padding(.top, 6)
                .padding(.bottom, 4)
            Text(saved)
                .nlType(.caption)
                .lineLimit(2)
        }
        .foregroundStyle(Color.white)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { SilkFill() }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .motion(Motion.slow, value: state.wordsWeek)
    }

    private var saved: String {
        let words = plural(state.wordsWeek, "слово", "слова", "слов")
        let m = state.savedMinutes(days: 7)
        return m > 0 ? "\(words) · ≈ \(grouped(m)) мин сэкономлено" : "\(words) · время начнёт копиться"
    }
}

/// Готовность распознавания - точкой и словом; справа - настройки.
private struct StatusLine: View {
    @EnvironmentObject var state: AppState
    let actions: AppActions
    @State private var hover = false

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(tone).frame(width: 6, height: 6)
            Text(state.statusText)
                .nlType(.caption)
                .foregroundStyle(NL.textTertiary)
                .lineLimit(1)
                .contentTransition(.opacity)
            Spacer(minLength: 0)
            Button(action: actions.openSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 13))
                    .foregroundStyle(hover ? NL.textPrimary : NL.textTertiary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(hover ? NL.hover : .clear))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .animation(Motion.fast, value: hover)
            .help("Настройки (⌘,)")
            .accessibilityLabel("Настройки")
        }
        .padding(.leading, 6)
        .motion(Motion.base, value: state.statusText)
    }

    private var tone: Color {
        if state.isRecording { return NL.danger }
        if !state.micGranted { return NL.warning }
        switch state.backend {
        case .ready: return NL.success
        case .failed: return NL.danger
        case .starting: return NL.warning
        }
    }
}

/// Режим шёпота одним щелчком: капсула-переключатель над состоянием.
private struct WhisperSwitch: View {
    @EnvironmentObject var state: AppState
    @State private var hover = false

    var body: some View {
        Button {
            withMotion(Motion.base) { state.whisperMode.toggle() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: state.whisperMode ? "waveform.badge.mic" : "waveform")
                    .font(.system(size: 12, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 18)
                Text("Шёпот")
                    .font(NLFont.ui(13, .medium))
                Spacer(minLength: 0)
                Capsule()
                    .fill(state.whisperMode ? NL.accent : NL.borderStrong)
                    .frame(width: 28, height: 16)
                    .overlay(alignment: state.whisperMode ? .trailing : .leading) {
                        Circle().fill(NL.textOnAccent).frame(width: 12, height: 12).padding(2)
                    }
            }
            .foregroundStyle(state.whisperMode ? NL.textPrimary : NL.textSecondary)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).fill(hover ? NL.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(Motion.fast, value: hover)
        .help("Режим шёпота: тихая речь усиливается (⌥⌘W)")
        .accessibilityLabel("Режим шёпота")
        .accessibilityValue(state.whisperMode ? "включён" : "выключен")
    }
}

/// «Исправить…»: текст диктовки целиком; сохранили - поправки учатся.
private struct EditEntrySheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    let entry: Entry
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Исправить диктовку")
                    .nlDisplay(18)
                    .foregroundStyle(NL.textPrimary)
                Text(state.learnFromEdits
                     ? "Поправьте слова, которые модель написала неправильно, — в следующий раз они напишутся верно."
                     : "Обучение на исправлениях выключено в «Словаре».")
                    .font(NLFont.ui(13))
                    .foregroundStyle(NL.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextEditor(text: $text)
                .font(NLFont.ui(15))
                .lineSpacing(4)
                .scrollContentBackground(.hidden)
                .padding(10)
                .frame(minHeight: 160)
                .background(NL.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            HStack {
                Spacer()
                Button("Отменить") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .nlButton(.ghost)
                Button("Сохранить") {
                    state.saveEdit(entry, text: text)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(InkButtonStyle())
            }
        }
        .padding(28)
        .frame(width: 540)
        .background(NL.canvas)
        .onAppear { text = entry.text }
    }
}

/// Линия по контуру окна. На macOS 26+ форма берётся у самого окна, раньше -
/// скругление 10pt, как у окон Sonoma/Sequoia. Половина линии уходит за край.
private struct WindowEdge: View {
    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                ConcentricRectangle().stroke(NL.windowEdge, lineWidth: 2)
            } else {
                RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(NL.windowEdge, lineWidth: 2)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - перетаскивание окна

/// Пустое место, за которое тянут окно: у окна без заголовка иначе
/// перетаскивать не за что - SwiftUI забирает щелчки себе.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

// MARK: - поиск

/// Поле поиска «Шёлка»: мягкая surface; в фокусе - белый фон и кобальтовая
/// линия 1.5. ⌘F забирает фокус, Esc очищает.
struct SearchField: View {
    @Binding var text: String
    var focusRequest: Int
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(NL.iconTertiary)
            TextField("", text: $text, prompt: Text("Найти по словам").foregroundColor(NL.textPlaceholder))
                .textFieldStyle(.plain)
                .font(NLFont.ui(14))
                .foregroundStyle(NL.textPrimary)
                .focused($focused)
                .onExitCommand { text = ""; focused = false }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(NL.iconTertiary)
                }
                .buttonStyle(.plain)
                .help("Очистить поиск")
                .transition(.opacity)
            } else {
                Text("⌘F")
                    .font(NLFont.ui(11.5, .semibold))
                    .foregroundStyle(NL.textTertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(NL.borderStrong, lineWidth: Stroke.line)
                    }
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(focused ? NL.canvas : NL.surface,
                    in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(focused ? NL.borderFocus : .clear, lineWidth: Stroke.line)
        }
        .animation(Motion.base, value: focused)
        .animation(Motion.fast, value: text.isEmpty)
        .onChange(of: focusRequest) { _, _ in focused = true }
    }
}

// MARK: - мост AppKit -> сцены

/// Главное окно открывается только действием из окружения SwiftUI, а
/// просят о нём и строка меню, и Док. Окно запоминает его при первом показе.
@MainActor
enum SceneBridge {
    static var openWindow: OpenWindowAction?

    static func showMain() {
        NSApp.activate()
        if let openWindow {
            openWindow(id: "main")
        } else {
            NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        }
    }
}

struct SceneBridgeCapture: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear { SceneBridge.openWindow = openWindow }
    }
}

/// Расшифровка идёт - процент у пункта «Файлы», видно с любого раздела.
private struct FilesProgress: View {
    @ObservedObject private var model = Transcriptions.shared

    var body: some View {
        if let t = model.items.first(where: \.isActive) {
            Text(t.status == .running ? "\(Int(t.progress * 100))%" : "…")
                .font(NLFont.ui(11.5, .semibold))
                .monospacedDigit()
                .foregroundStyle(NL.textAccent)
                .contentTransition(.numericText(value: t.progress))
                .animation(Motion.base, value: t.progress)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }
}

/// Вышла новая версия - плашка над «Шёпотом», ведёт в настройки.
private struct UpdateBadge: View {
    @ObservedObject private var updater = Updater.shared
    let actions: AppActions
    @State private var hover = false

    var body: some View {
        Group {
            if case let .available(version, _) = updater.state {
                Button(action: actions.openSettings) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(NL.textAccent)
                            .symbolEffect(.bounce, value: version)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Доступна версия \(version)")
                                .font(NLFont.ui(12.5, .semibold))
                                .foregroundStyle(NL.textPrimary)
                            Text("Обновить в настройках")
                                .font(NLFont.ui(11.5))
                                .foregroundStyle(NL.textTertiary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .fill(hover ? NL.active : NL.subtle))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hover = $0 }
                .animation(Motion.fast, value: hover)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.slow, value: updater.state)
    }
}
