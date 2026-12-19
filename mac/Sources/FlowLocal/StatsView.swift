import SwiftUI

struct StatsView: View {
    @EnvironmentObject var state: AppState
    @State private var period: Period = .week

    @State private var recap = false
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
        let active = Set(entries.map { Calendar.current.startOfDay(for: $0.date) }).count
        let speed = Self.wpm(entries)
        let series = speedSeries(entries)
        PageScroll {
            HStack {
                PageTitle("Обзор")
                Spacer()
                PeriodSwitch(selection: $period)
            }
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Слов за \(period.rawValue) \(plural(period.rawValue, "день", "дня", "дней"))")
                                .font(NLFont.ui(13, .medium)).foregroundStyle(.white.opacity(0.72))
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(grouped(words)).nlDisplay(40).monospacedDigit().contentTransition(.numericText())
                                if let delta = delta(words: words) {
                                    Text(delta.text).font(NLFont.ui(14, .semibold))
                                        .foregroundStyle(delta.up ? NL.spectrum[1] : .white.opacity(0.75))
                                        .help("Изменение к предыдущему периоду")
                                }
                            }.lineLimit(1).minimumScaleFactor(0.65)
                        }
                        Spacer()
                        Button { recap = true } label: {
                            Label("Итоги месяца", systemImage: "calendar")
                                .font(NLFont.ui(13, .medium)).padding(.horizontal, 14).padding(.vertical, 9)
                                .background(.white.opacity(0.12), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                    ActivityCurve(days: chartDays, monthly: period == .year) { date in
                        state.historyQuery = ""
                        state.historyDay = date
                        state.tab = .history
                    }.id(period)
                }
                .foregroundStyle(.white).padding(22)
                .background(Color(red: 0.04, green: 0.043, blue: 0.055))
                HStack(spacing: 14) {
                    metric("Диктовки", grouped(entries.count))
                    metric("Дни с записью", grouped(active))
                    metric("Слов в минуту", speed > 0 ? grouped(speed) : "—")
                        .overlay(alignment: .topTrailing) {
                            if Set(series).count > 1 && speed < 1000 {
                                Sparkline(values: series).frame(width: 38, height: 20)
                            }
                        }
                    metric("Сэкономлено", "\(grouped(state.savedMinutes(days: period.rawValue))) мин")
                        .help("При наборе 40 слов в минуту")
                }.padding(20)
            }
            .background(NL.canvas).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(NL.border) }
            .motion(Motion.moderate, value: words)
            RatioRow {
                appsCard(entries)
                allTimeCard
            }
        }.sheet(isPresented: $recap) { MonthlyRecap(entries: state.history) }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(value).nlDisplay(22).monospacedDigit().foregroundStyle(NL.textPrimary)
                .contentTransition(.numericText())
            Text(title).font(NLFont.ui(13)).foregroundStyle(NL.textSecondary)
        }.lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity, alignment: .leading)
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
        return months.keys.sorted().map { DayWords(date: $0, words: months[$0] ?? 0) }
    }

    static func wpm(_ entries: [Entry]) -> Int {
        let words = entries.reduce(0) { $0 + $1.words }
        let minutes = entries.reduce(0) { $0 + $1.seconds } / 60
        return minutes > 0.05 ? Int((Double(words) / minutes).rounded()) : 0
    }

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
            CardTitle("По приложениям")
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
        .motion(Motion.moderate, value: top.map(\.value))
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
            .font(NLFont.ui(14, .medium))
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

/// Ряд из двух карточек с адаптивными пропорциями одной высоты - по высокой.
private struct RatioRow: Layout {
    var spacing: CGFloat = 16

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
        let compact = max(205, free * 0.41)
        return (free - compact, compact)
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
                    guard let first = points.first, let last = points.last else { return }
                    path.addLines(points)
                    path.addLine(to: CGPoint(x: last.x, y: geo.size.height))
                    path.addLine(to: CGPoint(x: first.x, y: geo.size.height))
                    path.closeSubpath()
                }
                .fill(LinearGradient(colors: [NL.textInfo.opacity(0.36), .clear], startPoint: .top, endPoint: .bottom))
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    for point in points.dropFirst() { path.addLine(to: point) }
                }
                .stroke(NL.textInfo, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                if let last = points.last {
                    Circle().fill(NL.textInfo).frame(width: 8, height: 8).position(last)
                }
            }
        }
        .motion(Motion.moderate, value: values)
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

/// «Неделя / Месяц / Год» - сегменты Prisma.
private struct PeriodSwitch: View {
    @Binding var selection: StatsView.Period

    var body: some View {
        PrismaSegmented(items: StatsView.Period.allCases, selection: $selection) { $0.title }
    }
}

private struct ActivityCurve: View {
    let days: [DayWords]
    let monthly: Bool
    let open: (Date) -> Void
    @State private var hovered: Int?
    @State private var grown = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - 48)
            let step = width / CGFloat(max(1, days.count - 1))
            let peak = CGFloat(max(1, days.map(\.words).max() ?? 1))
            let points = days.indices.map { i in
                CGPoint(x: 24 + CGFloat(i) * step, y: 116 - CGFloat(days[i].words) / peak * 88)
            }
            let line = Self.curve(points)
            let gradient = LinearGradient(colors: NL.spectrum, startPoint: .leading, endPoint: .trailing)
            ZStack(alignment: .topLeading) {
                ForEach([28, 72, 116], id: \.self) { y in
                    Rectangle().fill(.white.opacity(0.09)).frame(height: 1).offset(y: CGFloat(y))
                }
                if let first = points.first, let last = points.last {
                    Path { area in
                        area.addPath(line)
                        area.addLine(to: CGPoint(x: last.x, y: 117))
                        area.addLine(to: CGPoint(x: first.x, y: 117))
                        area.closeSubpath()
                    }.fill(gradient).mask(LinearGradient(colors: [.white.opacity(0.32), .clear], startPoint: .top, endPoint: .bottom))
                    line.stroke(gradient, lineWidth: 6).blur(radius: 6).opacity(0.7)
                    line.stroke(gradient, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
                ForEach(days.indices, id: \.self) { i in
                    let day = days[i]
                    let pt = points[i]
                    let selected = (hovered ?? days.count - 1) == i
                    if days.count == 7 || selected {
                        Circle().fill(.white).frame(width: selected ? 9 : 5, height: selected ? 9 : 5).position(pt)
                    }
                    if selected {
                        Text(grouped(day.words)).font(NLFont.ui(12, .semibold))
                            .fixedSize().position(x: pt.x, y: pt.y - 16)
                    }
                    if days.count == 7 || i == days.count - 1 || (i % (monthly ? 2 : 5) == 0 && i < days.count - 1) {
                        Text(label(day.date)).font(NLFont.ui(12, .medium))
                            .foregroundStyle(.white.opacity(selected ? 1 : 0.66))
                            .fixedSize().position(x: pt.x, y: 139)
                    }
                    Color.clear.frame(width: min(step, 48), height: 148).contentShape(Rectangle())
                        .onHover { on in
                            if on { hovered = i } else if hovered == i { hovered = nil }
                        }
                        .onTapGesture { if !monthly && day.words > 0 { open(day.date) } }
                        .help("\(label(day.date, full: true)) · \(wordsLabel(day.words))")
                        .accessibilityElement().accessibilityLabel("\(label(day.date, full: true)), \(wordsLabel(day.words))")
                        .position(x: pt.x, y: 74)
                }
            }.scaleEffect(x: 1, y: grown ? 1 : 0.85, anchor: .bottom).opacity(grown ? 1 : 0)
        }.frame(height: 150)
        .onAppear { withAnimation(reduce ? nil : Motion.moderate) { grown = true } }
    }

    private static func curve(_ points: [CGPoint]) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            for (a, b) in zip(points, points.dropFirst()) {
                let x = (a.x + b.x) / 2
                path.addCurve(to: b, control1: CGPoint(x: x, y: a.y), control2: CGPoint(x: x, y: b.y))
            }
        }
    }

    private func label(_ date: Date, full: Bool = false) -> String {
        let ru = Locale(identifier: "ru_RU")
        if monthly {
            if full { return date.formatted(.dateTime.month(.wide).year().locale(ru)) }
            return String(date.formatted(.dateTime.month(.abbreviated).locale(ru)).prefix(3)).capitalized
        }
        if full || days.count != 7 { return date.formatted(.dateTime.day().month(.abbreviated).locale(ru)) }
        return Calendar.current.isDateInToday(date) ? "Сегодня" : date.formatted(.dateTime.weekday(.abbreviated).locale(ru)).capitalized
    }
}

private struct MonthlyRecap: View {
    let entries: [Entry]
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var grown = false
    @State private var offset = 0

    var body: some View {
        let calendar = Calendar.current
        let month = calendar.date(byAdding: .month, value: offset, to: Date()) ?? Date()
        let records = entries.filter { !$0.failed && calendar.isDate($0.date, equalTo: month, toGranularity: .month) }
        let daily = Dictionary(grouping: records) { calendar.component(.day, from: $0.date) }
            .mapValues { $0.reduce(0) { $0 + $1.words } }
        let days = calendar.range(of: .day, in: .month, for: month) ?? 1..<31
        let top = daily.max { $0.value < $1.value }
        let apps = Dictionary(grouping: records.compactMap(\.appName), by: { $0 })
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Button { offset -= 1 } label: { Image(systemName: "chevron.left") }
                Text(month.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "ru_RU"))))
                    .nlDisplay(24)
                Button { offset += 1 } label: { Image(systemName: "chevron.right") }.disabled(offset == 0)
                Spacer()
                Button("Готово") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text(wordsLabel(daily.values.reduce(0, +))).nlDisplay(40).foregroundStyle(NL.textAccent)
                .contentTransition(.numericText())
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(days, id: \.self) { day in
                    let count = daily[day, default: 0]
                    Capsule().fill(count > 0 ? NL.accent : NL.border)
                        .frame(height: grown ? 4 + 106 * CGFloat(count) / CGFloat(max(1, top?.value ?? 1)) : 4)
                        .help("\(day) · \(wordsLabel(count))")
                }
            }.frame(height: 110, alignment: .bottom)
            Text("Диктовок — \(records.count)   ·   Активных дней — \(daily.count)")
            if let top { Text("Рекорд месяца — \(top.key)-го числа, \(wordsLabel(top.value))") }
            if let app = apps.max(by: { $0.value.count < $1.value.count }) {
                Label("Чаще всего — \(app.key)", systemImage: "star.fill").foregroundStyle(NL.textInfo)
            }
        }
        .foregroundStyle(NL.textPrimary).padding(30).frame(width: 520)
        .animation(reduced ? nil : .easeOut(duration: 0.45), value: offset)
        .onAppear { withAnimation(reduced ? nil : .easeOut(duration: 0.6)) { grown = true } }
    }
}
