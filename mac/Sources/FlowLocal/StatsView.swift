import SwiftUI

// «Обзор» - сетка карточек 2×2 (вариант B, 05.12): слова за период с
// графиком по дням и ростом к прошлому периоду; скорость речи с линией по
// дням; в каких приложениях диктуете; итог за всё время. У каждой карточки
// одна мысль, и ничего не повторяет карточку недели в боковой панели.
struct StatsView: View {
    @EnvironmentObject var state: AppState
    @State private var period: Period = .week

    enum Period: Int, CaseIterable, Identifiable {
        case week = 7, month = 30, year = 365
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .week: return "Неделя"
            case .month: return "Месяц"
            case .year: return "Год"
            }
        }
    }

    var body: some View {
        let entries = state.recent(days: period.rawValue).filter { !$0.failed }
        let words = entries.reduce(0) { $0 + $1.words }
        PageScroll {
            HStack(alignment: .center, spacing: Space.s4) {
                Text("Обзор")
                    .nlDisplay(24, .medium)
                    .foregroundStyle(NL.textPrimary)
                Spacer(minLength: 0)
                PeriodSwitch(selection: $period)
            }
            VStack(spacing: 14) {
                RatioRow {
                    wordsCard(words: words)
                    speedCard(entries)
                }
                RatioRow {
                    appsCard(entries)
                    allTimeCard
                }
            }
            Text("Сравнение — со скоростью набора 40 слов в минуту.")
                .nlType(.caption)
                .foregroundStyle(NL.textTertiary)
                .padding(.horizontal, 4)
        }
    }

    // MARK: Слова

    private func wordsCard(words: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CardTitle("Слова")
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(grouped(words))
                    .nlDisplay(30, .medium)
                    .monospacedDigit()
                    .foregroundStyle(NL.textPrimary)
                    .contentTransition(.numericText())
                if let delta = delta(words: words) {
                    Text(delta.text)
                        .font(NLFont.ui(13, .semibold))
                        .foregroundStyle(delta.up ? NL.success : NL.textTertiary)
                        .help("К предыдущим \(period.rawValue) \(plural(period.rawValue, "дню", "дням", "дням"))")
                }
            }
            .padding(.top, 4)
            BarChart(days: chartDays, monthly: period == .year) { day in
                // Столбик дня - в историю этого дня.
                state.historyDay = day
                state.tab = .history
            }
            .padding(.top, 14)
        }
        .motion(Motion.slow, value: words)
        .statCard()
    }

    /// Рост к прошлому такому же периоду. Нет прошлого - нечего сравнивать.
    private func delta(words: Int) -> (text: String, up: Bool)? {
        let both = state.recent(days: period.rawValue * 2).filter { !$0.failed }
        let before = both.reduce(0) { $0 + $1.words } - words
        guard before > 0 else { return nil }
        let change = Int((Double(words - before) / Double(before) * 100).rounded())
        return change >= 0 ? ("↑ \(change)%", true) : ("↓ \(-change)%", false)
    }

    /// По дням; за год - по месяцам, иначе 365 столбиков в нитку.
    private var chartDays: [DayWords] {
        let days = state.lastDays(period.rawValue)
        guard period == .year else { return days }
        let cal = Calendar.current
        var months: [Date: Int] = [:]
        for day in days {
            let month = cal.date(from: cal.dateComponents([.year, .month], from: day.date))!
            months[month, default: 0] += day.words
        }
        let now = cal.date(from: cal.dateComponents([.year, .month], from: Date()))!
        return (0..<12).reversed().map { back in
            let month = cal.date(byAdding: .month, value: -back, to: now)!
            return DayWords(date: month, words: months[month] ?? 0)
        }
    }

    // MARK: Скорость

    private func speedCard(_ entries: [Entry]) -> some View {
        let wpm = Self.wpm(entries)
        return VStack(alignment: .leading, spacing: 0) {
            CardTitle("Скорость речи")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(wpm > 0 ? "\(wpm)" : "—")
                    .nlDisplay(30, .medium)
                    .monospacedDigit()
                    .foregroundStyle(NL.textPrimary)
                    .contentTransition(.numericText())
                if wpm > 0 {
                    Text("сл/мин")
                        .font(NLFont.ui(14, .medium))
                        .foregroundStyle(NL.textSecondary)
                }
            }
            .padding(.top, 4)
            Text(ratioLine(wpm))
                .font(NLFont.ui(12.5))
                .foregroundStyle(NL.textTertiary)
                .padding(.top, 2)
            Spacer(minLength: 16)
            Sparkline(values: speedSeries(entries))
                .frame(height: 64)
        }
        .motion(Motion.slow, value: wpm)
        .statCard()
    }

    static func wpm(_ entries: [Entry]) -> Int {
        let words = entries.reduce(0) { $0 + $1.words }
        let minutes = entries.reduce(0) { $0 + $1.seconds } / 60
        return minutes > 0.05 ? Int((Double(words) / minutes).rounded()) : 0
    }

    private func ratioLine(_ wpm: Int) -> String {
        guard wpm > 0 else { return "Надиктуйте пару фраз — и здесь появится скорость." }
        let ratio = Double(wpm) / AppState.typingWPM
        let text = ratio.formatted(.number.precision(.fractionLength(1)))
        return "в \(text) раза быстрее клавиатуры"
    }

    /// Скорость по дням (за год - по месяцам), только где диктовали.
    private func speedSeries(_ entries: [Entry]) -> [Double] {
        let cal = Calendar.current
        var groups: [Date: [Entry]] = [:]
        for entry in entries {
            let key = period == .year
                ? cal.date(from: cal.dateComponents([.year, .month], from: entry.date))!
                : cal.startOfDay(for: entry.date)
            groups[key, default: []].append(entry)
        }
        return groups.keys.sorted().compactMap { key in
            // День с парой слов даёт случайную скорость и пилу на линии.
            let group = groups[key]!
            guard group.reduce(0, { $0 + $1.words }) >= 30 else { return nil }
            let wpm = Self.wpm(group)
            return wpm > 0 ? Double(wpm) : nil
        }
    }

    // MARK: Приложения

    private func appsCard(_ entries: [Entry]) -> some View {
        var byApp: [String: Int] = [:]
        for entry in entries {
            guard let name = entry.appName, !name.isEmpty else { continue }
            byApp[name, default: 0] += entry.words
        }
        let total = max(1, byApp.values.reduce(0, +))
        let top = byApp.sorted { $0.value > $1.value }.prefix(4)
        let peak = max(1, top.first?.value ?? 1)
        return VStack(alignment: .leading, spacing: 12) {
            CardTitle("Где диктую")
            if top.isEmpty {
                Text("Здесь появятся приложения, в которые вы диктуете.")
                    .font(NLFont.ui(13))
                    .foregroundStyle(NL.textTertiary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 11) {
                    ForEach(Array(top.enumerated()), id: \.element.key) { index, app in
                        GridRow {
                            Text(app.key)
                                .font(NLFont.ui(13))
                                .foregroundStyle(NL.textPrimary)
                                .lineLimit(1)
                                .frame(width: 96, alignment: .leading)
                            GeometryReader { geo in
                                Capsule()
                                    .fill(index == 0 ? NL.chartBarHover : NL.chartBar)
                                    .frame(width: max(6, geo.size.width * CGFloat(app.value) / CGFloat(peak)))
                                    .frame(maxHeight: .infinity, alignment: .center)
                            }
                            .frame(height: 8)
                            Text("\(Int((Double(app.value) / Double(total) * 100).rounded()))%")
                                .font(NLFont.ui(12.5))
                                .monospacedDigit()
                                .foregroundStyle(NL.textTertiary)
                                .frame(width: 38, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .animation(Motion.moderate, value: top.map(\.value))
        .statCard()
    }

    // MARK: За всё время

    private var allTimeCard: some View {
        let ok = state.history.filter { !$0.failed }
        let words = ok.reduce(0) { $0 + $1.words }
        let first = state.history.map(\.date).min()
        let daysWith = first.map {
            (Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: $0),
                                             to: Calendar.current.startOfDay(for: Date())).day ?? 0) + 1
        } ?? 0
        let saved = state.savedMinutes
        let savedText = saved >= 120 ? "≈ \(grouped(Int((Double(saved) / 60).rounded()))) ч" : "\(grouped(saved)) мин"
        let cells: [(String, String)] = [
            (grouped(words), plural(words, "слово", "слова", "слов")),
            (grouped(state.history.count), plural(state.history.count, "диктовка", "диктовки", "диктовок")),
            (savedText, "сэкономлено"),
            ("\(grouped(daysWith)) \(plural(daysWith, "день", "дня", "дней"))", "с FlowLocal"),
        ]
        return VStack(alignment: .leading, spacing: 12) {
            CardTitle("За всё время")
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
                GridRow { cell(cells[0]); cell(cells[1]) }
                GridRow { cell(cells[2]); cell(cells[3]) }
            }
        }
        .statCard()
    }

    private func cell(_ item: (String, String)) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.0)
                .nlDisplay(17, .medium)
                .monospacedDigit()
                .foregroundStyle(NL.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(item.1)
                .font(NLFont.ui(12.5))
                .foregroundStyle(NL.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Подпись карточки - мелко и тихо: главное в ней - число.
private struct CardTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(NLFont.ui(12.5, .medium))
            .foregroundStyle(NL.textTertiary)
    }
}

private extension View {
    func statCard() -> some View {
        padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .nlCard(padding: 0)
    }
}

/// Ряд из двух карточек 3:2 одной высоты - по высокой.
private struct RatioRow: Layout {
    var spacing: CGFloat = 14

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 640
        let (a, b) = widths(width)
        let height = rowHeight(subviews, a, b)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let (a, b) = widths(bounds.width)
        let height = bounds.height
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: a, height: height))
        subviews[1].place(at: CGPoint(x: bounds.minX + a + spacing, y: bounds.minY),
                          proposal: ProposedViewSize(width: b, height: height))
    }

    private func widths(_ total: CGFloat) -> (CGFloat, CGFloat) {
        let free = max(0, total - spacing)
        return (free * 0.6, free * 0.4)
    }

    private func rowHeight(_ subviews: Subviews, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
        guard subviews.count == 2 else { return 0 }
        let ha = subviews[0].sizeThatFits(ProposedViewSize(width: a, height: nil)).height
        let hb = subviews[1].sizeThatFits(ProposedViewSize(width: b, height: nil)).height
        return max(ha, hb)
    }
}

/// Тонкая линия скорости по дням. Одна точка - короткий штрих.
private struct Sparkline: View {
    let values: [Double]

    var body: some View {
        GeometryReader { geo in
            let points = Self.points(values, in: geo.size)
            ZStack {
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    for point in points.dropFirst() { path.addLine(to: point) }
                }
                .stroke(NL.chartBarHover, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                if let last = points.last {
                    Circle().fill(NL.chartBarHover).frame(width: 7, height: 7).position(last)
                }
            }
        }
        .animation(Motion.moderate, value: values)
        .accessibilityHidden(true)
    }

    static func points(_ values: [Double], in size: CGSize) -> [CGPoint] {
        guard !values.isEmpty else { return [] }
        let series = values.count == 1 ? [values[0], values[0]] : values
        let low = series.min()!, high = series.max()!
        let span = max(high - low, max(1, high * 0.15))
        let mid = (high + low) / 2
        let inset: CGFloat = 4
        return series.enumerated().map { index, value in
            let x = inset + (size.width - inset * 2) * CGFloat(index) / CGFloat(series.count - 1)
            let normalized = (value - (mid - span / 2)) / span
            let y = inset + (size.height - inset * 2) * (1 - CGFloat(normalized))
            return CGPoint(x: x, y: y)
        }
    }
}

/// «Неделя / Месяц / Год» - сегменты «Шёлка».
private struct PeriodSwitch: View {
    @Binding var selection: StatsView.Period

    var body: some View {
        SilkSegmented(items: StatsView.Period.allCases, selection: $selection) { $0.title }
    }
}

/// Слова по дням столбиками. Сегодня - цветом ink, остальные - line-soft,
/// наведённый - кобальтом; над ним - число. Столбики вырастают при
/// появлении один за другим.
private struct BarChart: View {
    let days: [DayWords]
    /// Столбик = месяц (за год): подписи месяцами, щелчок никуда не ведёт.
    var monthly = false
    var open: (Date) -> Void = { _ in }
    @State private var hovered: Date?
    @State private var grown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let plot: CGFloat = 104

    var body: some View {
        let peak = max(1, days.map(\.words).max() ?? 1)
        let dense = days.count > 12
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: dense ? 4 : monthly ? 6 : 14) {
                ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                    let today = isCurrent(day.date)
                    let isHovered = hovered == day.date
                    let showValue = isHovered || (hovered == nil && today && day.words > 0)
                    let height = day.words == 0 ? 3 : max(4, CGFloat(day.words) / CGFloat(peak) * plot)
                    RoundedRectangle(cornerRadius: dense ? 3 : 7, style: .continuous)
                        .fill(today ? NL.chartBarHover : isHovered ? NL.chartBarHover.opacity(0.45) : NL.chartBar)
                        .frame(maxWidth: 44)
                        .frame(height: grown ? height : 0)
                        .overlay(alignment: .top) {
                            Text(grouped(day.words))
                                .font(NLFont.ui(12, .semibold))
                                .monospacedDigit()
                                .foregroundStyle(NL.textPrimary)
                                .fixedSize()
                                .offset(y: -20)
                                .opacity(showValue ? 1 : 0)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .contentShape(Rectangle())
                        .onHover { inside in
                            if inside { hovered = day.date } else if hovered == day.date { hovered = nil }
                        }
                        .onTapGesture { if day.words > 0 && !monthly { open(day.date) } }
                        .help(day.words > 0 && !monthly ? "Открыть диктовки этого дня" : "")
                        .animation(reduceMotion ? nil : Motion.slow.delay(Double(index) * (dense ? 0.01 : 0.04)),
                                   value: grown)
                        .accessibilityElement()
                        .accessibilityLabel("\(label(day.date, today: today)): \(wordsLabel(day.words))")
                }
            }
            .frame(height: plot + 24)
            .animation(Motion.moderate, value: days.map(\.words))
            .animation(Motion.fast, value: hovered)
            NL.border.frame(height: Stroke.line)
            HStack(spacing: dense ? 4 : monthly ? 6 : 14) {
                ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                    let today = isCurrent(day.date)
                    Text(dense ? (index % 5 == 4 || today ? Self.dayNumber.string(from: day.date) : "")
                               : label(day.date, today: today))
                        .font(NLFont.ui(12, today ? .semibold : .medium))
                        .foregroundStyle(today ? NL.textAccent : NL.textTertiary)
                        .lineLimit(1)
                        .fixedSize(horizontal: !monthly, vertical: false)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 10)
        }
        .onAppear { grown = true }
    }

    private static let weekday: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "EE"
        return f
    }()

    private static let dayNumber: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d"
        return f
    }()

    private static let month: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "LLL"
        return f
    }()

    private func isCurrent(_ date: Date) -> Bool {
        monthly ? Calendar.current.isDate(date, equalTo: Date(), toGranularity: .month)
                : Calendar.current.isDateInToday(date)
    }

    private func label(_ date: Date, today: Bool) -> String {
        if monthly { return String(Self.month.string(from: date).replacingOccurrences(of: ".", with: "").prefix(3)).capitalized }
        return today ? "Сегодня" : Self.weekday.string(from: date).capitalized
    }
}
