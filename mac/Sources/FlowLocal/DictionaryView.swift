import SwiftUI

// «Словарь» - как писать имена и термины, и что выучено из правок. Термины
// - капсулами: пишется похоже - ставится как в словаре (Vocabulary).
// Исправления - парами «было → стало»; учатся сами из правок в истории и в
// поле, куда легла диктовка.
struct DictionaryView: View {
    @EnvironmentObject var state: AppState
    private enum Page { case terms, snippets, corrections }
    @State private var page: Page = .terms
    @State private var snippetKey = ""
    @State private var snippetText = ""
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        PageScroll {
            HStack {
                PageTitle("Словарь")
                Spacer()
                Button { state.tab = .style } label: { Label("Стиль", systemImage: "textformat") }
                    .nlButton(.secondary, .sm).help("Стиль для приложений (⌘4)")
            }
            PrismaTabs(items: [(.terms, "Термины · \(state.vocabulary.count)", "character.book.closed"),
                               (.snippets, "Заготовки · \(state.snippets.count)", "text.badge.plus"),
                               (.corrections, "Исправления · \(state.corrections.count)", "pencil.line")],
                       selection: $page)
            Group {
                switch page {
                case .terms:
                    terms.nlCard(padding: 20)
                    screen
                case .snippets:
                    SnippetsSection(trigger: $snippetKey, text: $snippetText).nlCard(padding: 20)
                case .corrections:
                    learned
                }
            }
            .id(page)
            .modifier(PageAppear())
        }
    }

    private var screen: some View {
        VStack(spacing: 0) {
            ToggleRow(title: "Подсказки с экрана",
                      detail: "В начале записи FlowLocal смотрит на поле, куда вы диктуете, и берёт оттуда латинские имена и термины — Kubernetes, FlowLocal, user_id. Сказанное похоже встанет так, как написано на экране. Ничего не сохраняется; пароли не читаются.",
                      isOn: $state.useScreenContext)
        }
        .nlCard(padding: 0)
    }

    private var terms: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading("Имена и термины")
            Text("Пишите так, как слово должно выглядеть в тексте. Несколько слов можно добавить через запятую.")
                .font(NLFont.ui(14)).foregroundStyle(NL.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                TextField("", text: $draft, prompt: Text("Добавить слово или название").foregroundColor(NL.textPlaceholder))
                    .textFieldStyle(.plain)
                    .font(NLFont.ui(14))
                    .foregroundStyle(NL.textPrimary)
                    .focused($fieldFocused)
                    .onSubmit(add)
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .prismaField(fieldFocused)
                    .motion(Motion.base, value: fieldFocused)
                Button("Добавить", action: add)
                    .buttonStyle(InkButtonStyle())
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if state.vocabulary.isEmpty {
                Text("Например, «гитхаб» → GitHub или «клод» → Claude.")
                    .font(NLFont.ui(13))
                    .foregroundStyle(NL.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                WordFlow(spacing: 6, lineSpacing: 6) {
                    ForEach(state.vocabulary, id: \.self) { term in
                        TermChip(term: term) {
                            withMotion(Motion.moderate) { state.vocabulary.removeAll { $0 == term } }
                        }
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }
                }
                .motion(Motion.moderate, value: state.vocabulary)
            }
        }
    }

    private var learned: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading("Исправления")
            VStack(spacing: 0) {
                ToggleRow(title: "Учиться на исправлениях",
                          detail: "Поправили слово в истории («Исправить…») или прямо в поле после вставки — в следующий раз оно напишется правильно.",
                          isOn: $state.learnFromEdits)
                ForEach(state.corrections) { item in
                    CorrectionRow(item: item) {
                        withMotion(Motion.moderate) { state.corrections.removeAll { $0.id == item.id } }
                    }
                    .overlay(alignment: .top) { NL.border.frame(height: Stroke.line) }
                    .transition(.opacity)
                }
                if state.corrections.isEmpty {
                    Text("Выученных исправлений пока нет.")
                        .font(NLFont.ui(13))
                        .foregroundStyle(NL.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .frame(height: 48)
                        .overlay(alignment: .top) { NL.border.frame(height: Stroke.line) }
                }
            }
            .nlCard(padding: 0)
            .motion(Motion.moderate, value: state.corrections.map(\.id))
        }
    }

    private func add() {
        let parts = draft.split(whereSeparator: { $0 == "," || $0 == "\n" })
        withMotion(Motion.moderate) {
            for p in parts { state.addTerm(String(p)) }
        }
        draft = ""
    }
}

/// Термин капсулой; × при наведении.
private struct TermChip: View {
    let term: String
    let remove: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            Text(term)
                .font(NLFont.ui(13.5, .medium))
                .foregroundStyle(NL.textPrimary)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(hover ? NL.textPrimary : NL.textQuaternary)
            }
            .buttonStyle(.plain)
            .help("Убрать из словаря")
            .accessibilityLabel("Убрать \(term)")
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .frame(height: 34)
        .background(NL.accentSubtle, in: Capsule())
        .overlay { Capsule().strokeBorder(hover ? NL.borderHover : NL.border, lineWidth: Stroke.line) }
        .onHover { hover = $0 }
        .motion(Motion.fast, value: hover)
    }
}

/// «было → стало» и сколько раз так поправили.
private struct CorrectionRow: View {
    let item: Vocabulary.Correction
    let remove: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            Text(item.from)
                .font(NLFont.ui(14))
                .strikethrough(color: NL.textQuaternary)
                .foregroundStyle(NL.textTertiary)
            Image(systemName: "arrow.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(NL.textQuaternary)
            Text(item.to)
                .font(NLFont.ui(14, .semibold))
                .foregroundStyle(NL.textPrimary)
            Spacer()
            if item.count > 1 {
                Text("×\(item.count)")
                    .font(NLFont.ui(12, .medium))
                    .monospacedDigit()
                    .foregroundStyle(NL.textQuaternary)
            }
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NL.textTertiary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(hover ? NL.hover : .clear))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(hover ? 1 : 0)
            .help("Забыть это исправление")
            .accessibilityLabel("Забыть \(item.from)")
        }
        .padding(.horizontal, 18)
        .frame(height: 48)
        .background(hover ? NL.rowHover : .clear)
        .onHover { hover = $0 }
        .motion(Motion.fast, value: hover)
    }
}

/// «Заготовки»: сказали фразу - вставился готовый текст (Snippets.swift).
private struct SnippetsSection: View {
    @EnvironmentObject var state: AppState
    @Binding var trigger: String
    @Binding var text: String
    @FocusState private var focus: Field?

    private enum Field { case trigger, text }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading("Заготовки")
            Text("Скажите фразу — вставится готовый текст: «моя почта» → адрес, «мой телефон» → номер, «подпись» → подпись письма. Работает и целиком, и посреди фразы.")
                .font(NLFont.ui(13))
                .lineSpacing(2)
                .foregroundStyle(NL.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 8) {
                TextField("", text: $trigger, prompt: Text("Что сказать").foregroundColor(NL.textPlaceholder))
                    .textFieldStyle(.plain)
                    .font(NLFont.ui(14))
                    .foregroundStyle(NL.textPrimary)
                    .focused($focus, equals: .trigger)
                    .onSubmit { focus = .text }
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .prismaField(focus == .trigger)
                    .frame(minWidth: 116, maxWidth: 200)
                Image(systemName: "arrow.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(NL.textQuaternary)
                    .frame(height: 48)
                TextField("", text: $text, prompt: Text("Что вставить").foregroundColor(NL.textPlaceholder), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(NLFont.ui(14))
                    .foregroundStyle(NL.textPrimary)
                    .lineLimit(1...6)
                    .focused($focus, equals: .text)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .frame(minHeight: 40)
                    .prismaField(focus == .text)
                Button("Добавить", action: add)
                    .buttonStyle(InkButtonStyle())
                    .disabled(!canAdd)
            }
            .motion(Motion.base, value: focus)
            VStack(spacing: 0) {
                ForEach(state.snippets) { item in
                    SnippetRow(item: item) {
                        withMotion(Motion.moderate) { state.snippets.removeAll { $0.id == item.id } }
                    }
                    .overlay(alignment: .top) { NL.border.frame(height: Stroke.line) }
                    .transition(.opacity)
                }
                if state.snippets.isEmpty {
                    Text("Заготовок пока нет.")
                        .font(NLFont.ui(13))
                        .foregroundStyle(NL.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .frame(height: 48)
                }
            }
            .nlCard(padding: 0)
            .motion(Motion.moderate, value: state.snippets.map(\.id))
        }
    }

    private var canAdd: Bool {
        !Snippets.tokens(trigger).isEmpty && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func add() {
        guard canAdd else { return }
        let t = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = Snippets.tokens(t)
        withMotion(Motion.moderate) {
            // Тот же триггер - заменяем текст, а не заводим второй.
            state.snippets.removeAll { Snippets.tokens($0.trigger) == key }
            state.snippets.append(Snippet(trigger: t, text: text.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        trigger = ""
        text = ""
        focus = .trigger
    }
}

private struct SnippetRow: View {
    let item: Snippet
    let remove: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("«\(item.trigger)»")
                .font(NLFont.ui(14, .semibold))
                .foregroundStyle(NL.textPrimary)
            Image(systemName: "arrow.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(NL.textQuaternary)
            Text(item.text)
                .font(NLFont.ui(14))
                .foregroundStyle(NL.textSecondary)
                .lineLimit(2)
                .truncationMode(.tail)
            Spacer()
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NL.textTertiary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(hover ? NL.hover : .clear))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(hover ? 1 : 0)
            .help("Удалить заготовку")
            .accessibilityLabel("Удалить заготовку \(item.trigger)")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(hover ? NL.rowHover : .clear)
        .onHover { hover = $0 }
        .motion(Motion.fast, value: hover)
    }
}
