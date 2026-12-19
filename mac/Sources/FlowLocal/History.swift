import SwiftUI

// «История» - все диктовки по дням. Заголовок, поиск и фильтры стоят на
// месте, под ними прокручиваются дни карточками. Щелчок копирует, «⋯» и
// правый щелчок - остальное. ⌘F - в поиск.
struct HistoryView: View {
    @EnvironmentObject var state: AppState
    let actions: AppActions
    @State private var filter: Filter = .all
    @State private var calendarOpen = false

    @State private var favorites = false
    @State private var related = [String]()
    @State private var lookup: UUID?
    @State private var notice = ""

    private func expandSearch() {
        let id = UUID()
        lookup = id
        notice = ""
        LocalWriting.run(.keywords, query) { result in
            guard lookup == id else { return }
            lookup = nil
            switch result {
            case .failure(let error): notice = error.localizedDescription
            case .success(let terms):
                let words = terms.lowercased().split { !$0.isLetter }.filter { $0.count >= 4 }.prefix(10)
                related = words.map { String($0.prefix(max(4, $0.count - 2))) }
                notice = "Связанные слова · " + words.joined(separator: ", ")
            }
        }
    }

    enum Filter: String, CaseIterable, Identifiable {
        case all, ru, en, failed
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "Все"
            case .ru: return "Русский"
            case .en: return "English"
            case .failed: return "Не распознаны"
            }
        }
    }

    var body: some View {
        let items = filtered
        VStack(alignment: .leading, spacing: 0) {
            controls(count: items.count)
                .frame(maxWidth: Space.contentMax, alignment: .leading)
                .padding(.horizontal, Space.page)
                .padding(.top, Space.s3)
                .padding(.bottom, Space.s4)
                .frame(maxWidth: .infinity)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if !state.history.isEmpty && query.isEmpty && filter == .all {
                        WeekPicker()
                    }
                    if items.isEmpty { empty(items) }
                    let pins = items.filter { $0.favorite == true }
                    if !pins.isEmpty {
                        SectionHeading("Закреплено").padding(.top, 10)
                        ForEach(pins) { entry in
                            EntryRow(entry: entry, actions: actions, timeline: true).nlCard(padding: 0, radius: 14)
                        }
                    }
                    ForEach(HistoryFormat.days(items.filter { $0.favorite != true })) { day in
                        DayHeading(day: day).padding(.top, 12)
                        ForEach(day.entries) { entry in
                            EntryRow(entry: entry, actions: actions, timeline: true)
                                .nlCard(padding: 0, radius: 14)
                        }
                    }
                }
                .frame(maxWidth: Space.contentMax, alignment: .leading)
                .padding(.horizontal, Space.page)
                .padding(.top, Space.s1)
                .padding(.bottom, Space.s12)
                .frame(maxWidth: .infinity)
                // Анимируем только появление и удаление диктовок: при поиске
                // список меняется на каждую букву, и анимация сотен строк
                // тормозила бы ввод.
                .motion(Motion.moderate, value: query.isEmpty && filter == .all && state.historyDay == nil ? items.map(\.id) : [])
            }
            .entryKeys(items.filter { $0.favorite == true } + items.filter { $0.favorite != true }, actions: actions)
            .onChange(of: query) { _, _ in lookup = nil; related = []; notice = "" }
            .onChange(of: state.historyDay) { _, _ in
                calendarOpen = false
            }
        }
    }

    private func controls(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("История")
                    .nlDisplay(40)
                    .foregroundStyle(NL.textPrimary)
                Spacer()
                Text(!favorites && filter == .all && query.isEmpty && state.historyDay == nil ? summary : "Найдено: \(grouped(count))")
                    .font(NLFont.ui(13))
                    .monospacedDigit()
                    .foregroundStyle(NL.textTertiary)
            }
            if !state.history.isEmpty {
                HStack(spacing: 12) {
                    SearchField(text: $state.historyQuery, focusRequest: state.searchFocusRequest)
                    Button {
                        withMotion { calendarOpen.toggle() }
                    } label: {
                        Label(calendarOpen ? "Свернуть" : "Календарь", systemImage: "calendar")
                    }
                    .nlButton(calendarOpen ? .primary : .secondary, .sm)
                    .popover(isPresented: $calendarOpen, arrowEdge: .bottom) {
                        ActivityCalendar(history: state.history, selected: $state.historyDay)
                            .frame(width: 824)
                            .environmentObject(state)
                    }
                }
                HStack {
                    FilterChips(selection: $filter)
                    Spacer()
                    Button { favorites.toggle() } label: {
                        Image(systemName: favorites ? "star.fill" : "star")
                    }.nlButton(favorites ? .primary : .secondary, .sm).help("Только закреплённые")
                    Button(lookup == nil ? "По смыслу" : "Поиск…", action: expandSearch)
                        .nlButton(.secondary, .sm).disabled(query.isEmpty || lookup != nil)
                }
                if !notice.isEmpty {
                    Text(notice).nlType(.caption).foregroundStyle(NL.textSecondary).lineLimit(2)
                }
                if let day = state.historyDay {
                    DayChip(title: HistoryFormat.sectionTitle(day)) {
                        withMotion(Motion.base) { state.historyDay = nil }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
        }
    }

    private var summary: String {
        let words = state.memo("historyTotalWords") { state.history.reduce(0) { $0 + $1.words } }
        let n = state.history.count
        return "\(grouped(n)) \(plural(n, "диктовка", "диктовки", "диктовок")) · \(wordsLabel(words))"
    }

    private var query: String { state.historyQuery.trimmingCharacters(in: .whitespaces) }

    private var filtered: [Entry] {
        let q = query
        return state.history.filter { entry in
            let lang = entry.lang.lowercased()
            let passes: Bool
            switch filter {
            case .all: passes = true
            case .ru: passes = !entry.failed && lang != "en"
            case .en: passes = !entry.failed && lang == "en"
            case .failed: passes = entry.failed
            }
            let inDay = state.historyDay.map { Calendar.current.isDate(entry.date, inSameDayAs: $0) } ?? true
            guard passes && inDay && (!favorites || entry.favorite == true) else { return false }
            if q.isEmpty || entry.text.localizedCaseInsensitiveContains(q) { return true }
            guard !related.isEmpty else { return false }
            return entry.text.lowercased().split { !$0.isLetter }.contains { word in
                related.contains { word.hasPrefix($0) }
            }
        }
    }

    @ViewBuilder
    private func empty(_ items: [Entry]) -> some View {
        if state.history.isEmpty {
            NLEmptyState(symbol: "text.alignleft", title: "Здесь будут ваши диктовки",
                         message: "Удерживайте \(state.hotkey.label) в любом окне и говорите.")
        } else if items.isEmpty {
            NLEmptyState(symbol: "magnifyingglass", title: "Ничего не нашлось",
                         message: query.isEmpty ? "В этом фильтре пока пусто." : "Нет диктовок со словами «\(query)».") {
                Button("Сбросить") {
                    state.historyQuery = ""
                    withMotion(Motion.base) { filter = .all; state.historyDay = nil }
                }
                .nlButton(.secondary, .sm)
            }
        }
    }
}

private struct WeekPicker: View {
    @EnvironmentObject var state: AppState
    @State private var hovered: Date?

    var body: some View {
        let days = state.lastDays
        let peak = max(1, days.map(\.words).max() ?? 0)
        HStack(spacing: 8) {
            ForEach(days) { day in
                let chosen = state.historyDay == day.date
                let today = Calendar.current.isDateInToday(day.date)
                Button {
                    withMotion { state.historyDay = chosen ? nil : day.date }
                } label: {
                    VStack(spacing: 8) {
                        Text(day.date.formatted(.dateTime.locale(Locale(identifier: "ru_RU")).weekday(.abbreviated).day()))
                            .font(NLFont.ui(13, .medium)).lineLimit(1).minimumScaleFactor(0.8)
                        GeometryReader { geo in
                            Capsule().fill(NL.border)
                            Capsule().fill(chosen ? NL.canvas : NL.accent)
                                .frame(width: day.words == 0 ? 0 : max(3, geo.size.width * CGFloat(day.words) / CGFloat(peak)))
                        }.frame(height: 4)
                    }
                    .foregroundStyle(chosen ? NL.canvas : today ? NL.accent : NL.textPrimary)
                    .padding(.horizontal, 9).padding(.vertical, 12)
                    .background(chosen ? NL.textPrimary : hovered == day.date ? NL.hover : NL.surface,
                                in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? day.date : nil }
                .help("\(HistoryFormat.sectionTitle(day.date)) · \(wordsLabel(day.words))")
                .accessibilityValue(wordsLabel(day.words))
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .motion(Motion.fast, value: hovered)
    }
}

/// Диктовки одного дня.
private struct DayHeading: View {
    let day: HistoryDay

    var body: some View {
        let count = day.entries.count
        let words = day.entries.reduce(0) { $0 + $1.words }
        HStack(alignment: .firstTextBaseline) {
            Text(HistoryFormat.sectionTitle(day.date))
                .nlDisplay(20, .medium)
                .foregroundStyle(NL.textPrimary)
            Spacer()
            Text("\(count) \(plural(count, "запись", "записи", "записей")) · \(wordsLabel(words))")
                .font(NLFont.ui(12.5))
                .monospacedDigit()
                .foregroundStyle(NL.textTertiary)
        }
    }
}

/// Выбранный в календаре день - капсулой с крестиком.
private struct DayChip: View {
    let title: String
    let clear: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: clear) {
            HStack(spacing: 6) {
                Image(systemName: "calendar")
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(NLFont.ui(12.5, .medium))
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(hover ? NL.textPrimary : NL.textTertiary)
            }
            .foregroundStyle(NL.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .overlay { Capsule().strokeBorder(NL.borderHover, lineWidth: Stroke.line) }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Показать все дни")
        .accessibilityLabel("День \(title), показать все дни")
    }
}

/// Фильтры - сегменты Prisma.
private struct FilterChips: View {
    @Binding var selection: HistoryView.Filter

    var body: some View {
        PrismaSegmented(items: HistoryView.Filter.allCases, selection: $selection) { $0.title }
    }
}
