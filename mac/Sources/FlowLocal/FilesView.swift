import AppKit
import SwiftUI
import UniformTypeIdentifiers

// «Файлы»: перетащили запись созвона, лекции или голосового - получили текст
// с отметками времени. Разбор идёт тем же распознаванием, что диктовка, и
// уступает ей: можно диктовать, пока файл расшифровывается.
struct FilesView: View {
    @ObservedObject private var model = Transcriptions.shared
    @AppStorage("splitSpeakers") private var splitSpeakers = false
    @State private var targeted = false
    @State private var open: UUID?

    var body: some View {
        PageScroll {
            PrismaHeading(title: "Файлы", detail: "Аудио и видео превращаются в текст с отметками времени. Обработка идёт на этом Маке.")
            if #available(macOS 15, *) { MeetingControls() }
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Подписывать реплики").font(NLFont.ui(15, .semibold)).foregroundStyle(NL.textPrimary)
                    Text(splitSpeakers ? "В новых файлах подпишем реплики «Собеседник 1», «Собеседник 2»." : "Включите, чтобы подписывать реплики в новых файлах — «Собеседник 1», «Собеседник 2».")
                        .font(NLFont.ui(13)).foregroundStyle(NL.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text(splitSpeakers ? "Вкл." : "Выкл.").font(NLFont.ui(13, .medium))
                    .foregroundStyle(splitSpeakers ? NL.success : NL.textSecondary)
                Toggle("Подписывать реплики собеседников", isOn: $splitSpeakers)
                    .labelsHidden().toggleStyle(.switch).tint(NL.accent)
            }.nlCard(padding: 16)
            dropZone
            if !model.items.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeading("Расшифровки")
                    VStack(spacing: 0) {
                        ForEach(Array(model.items.enumerated()), id: \.element.id) { i, item in
                            TranscriptRow(item: item, expanded: open == item.id) {
                                withMotion(Motion.base) { open = open == item.id ? nil : item.id }
                            }
                            .overlay(alignment: .top) {
                                if i > 0 { NL.border.frame(height: Stroke.line) }
                            }
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .nlCard(padding: 0)
                    .motion(Motion.moderate, value: model.items.map(\.id))
                }
            }
        }
    }

    private var dropZone: some View {
        VStack(spacing: Space.s3) {
            PrismSignal(live: targeted).frame(width: 300, height: 116)
                .scaleEffect(targeted ? 1.12 : 1)
            Text(targeted ? "Отпустите для расшифровки" : "Перетащите сюда аудио или видео")
                .nlDisplay(21).foregroundStyle(.white)
            Button("Выбрать файл…", action: choose)
                .nlButton(.primary)
        }
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.s8)
        .background(
            RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                .fill(Color(red: 0.06, green: 0.06, blue: 0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                .strokeBorder(targeted ? NL.spectrum[1] : Color.white.opacity(0.35),
                              style: StrokeStyle(lineWidth: Stroke.line, dash: targeted ? [] : [6, 5]))
        )
        .motion(Motion.fast, value: targeted)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            load(providers)
            return true
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.audio, .movie, .audiovisualContent]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        withMotion(Motion.moderate) { model.add(panel.urls) }
    }

    private func load(_ providers: [NSItemProvider]) {
        for p in providers {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                DispatchQueue.main.async { withMotion(Motion.moderate) { model.add([url]) } }
            }
        }
    }
}

private struct TranscriptRow: View {
    let item: Transcript
    let expanded: Bool
    let toggle: () -> Void
    @State private var hover = false
    @ObservedObject private var summaries = Transcriptions.shared
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if item.isActive {
                ProgressBar(value: item.progress, indeterminate: item.status == .converting || item.status == .queued)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 14)
            }
            if expanded && item.status == .done && !item.text.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        if summaries.summarizing.contains(item.id) {
                            ProgressView().controlSize(.small)
                            Text("Готовим итоги…")
                        } else {
                            Button(item.notes == nil ? "Итоги и задачи" : "Обновить итоги") { summaries.summarize(item) }
                                .nlButton(.secondary, .sm)
                        }
                        if let notes = item.notes {
                            Button("Копировать итоги") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(notes, forType: .string)
                            }.nlButton(.ghost, .sm)
                        }
                    }
                    if let error = summaries.noteErrors[item.id] { Text(error).foregroundStyle(NL.textDanger) }
                    if let notes = item.notes { Text(notes).textSelection(.enabled).lineSpacing(4) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            }
            if expanded && !item.segments.isEmpty {
                segments
                    .transition(.opacity)
            }
        }
        .background(hover && !expanded ? NL.rowHover : .clear)
        .onHover { hover = $0 }
        .motion(Motion.fast, value: hover)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(iconColor)
                .frame(width: 30, height: 30)
                .background(Circle().fill(NL.subtle))
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(NLFont.ui(14, .semibold))
                    .foregroundStyle(NL.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle)
                    .font(NLFont.ui(12.5))
                    .monospacedDigit()
                    .foregroundStyle(NL.textTertiary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 8)
            actions
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture { if !item.segments.isEmpty { toggle() } }
    }

    @ViewBuilder private var actions: some View {
        let model = Transcriptions.shared
        HStack(spacing: 4) {
            if item.isActive {
                Button("Остановить") { model.cancel(item.id) }
                    .nlButton(.ghost, .sm)
            } else if item.status == .done {
                Button(copied ? "Скопировано" : "Копировать") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.text, forType: .string)
                    withMotion(Motion.fast) { copied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withMotion(Motion.fast) { copied = false } }
                }
                .nlButton(.secondary, .sm)
                Menu {
                    Button("Текст с отметками времени (.txt)") { model.export(item, srt: false) }
                    Button("Субтитры (.srt)") { model.export(item, srt: true) }
                    Button("Скопировать с отметками времени") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Transcriptions.timestamped(item), forType: .string)
                    }
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Сохранить")
            }
            Button {
                withMotion(Motion.moderate) { model.remove(item.id) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NL.textTertiary)
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(hover || !item.isActive ? 1 : 0)
            .help("Убрать из списка")
        }
    }

    private var segments: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(item.segments.enumerated()), id: \.offset) { _, s in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(Transcriptions.clock(s.start))
                        .font(NLFont.ui(12, .medium))
                        .monospacedDigit()
                        .foregroundStyle(NL.textAccent)
                        .frame(width: 52, alignment: .leading)
                    Text(s.display)
                        .font(NLFont.ui(14))
                        .lineSpacing(2)
                        .foregroundStyle(NL.textSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
    }

    private var icon: String {
        switch item.status {
        case .converting, .queued: return "hourglass"
        case .running: return "waveform"
        case .done: return expanded ? "chevron.down" : "doc.text"
        case .failed: return "exclamationmark.triangle"
        }
    }

    private var iconColor: Color {
        switch item.status {
        case .failed: return NL.textDanger
        case .done: return NL.textAccent
        default: return NL.textSecondary
        }
    }

    private var subtitle: String {
        switch item.status {
        case .converting: return "Готовлю звук…"
        case .queued: return "В очереди · \(Transcriptions.clock(item.duration))"
        case .running: return "Расшифровка \(Int(item.progress * 100))% · \(Transcriptions.clock(item.done)) из \(Transcriptions.clock(item.duration))"
        case .done:
            let words = item.text.split(whereSeparator: \.isWhitespace).count
            return "\(Transcriptions.clock(item.duration)) · \(words) слов · за \(Self.spent(item.spent))"
        case let .failed(why): return why
        }
    }

    private static func spent(_ s: Double) -> String {
        s < 60 ? "\(Int(s.rounded())) с" : "\(Int(s) / 60) мин \(Int(s) % 60) с"
    }
}

/// Тонкая полоска прогресса; без значения - бегущий блик.
private struct ProgressBar: View {
    let value: Double
    let indeterminate: Bool
    @State private var phase: CGFloat = -0.4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(NL.subtle)
                if indeterminate {
                    Capsule()
                        .fill(NL.accent.opacity(0.55))
                        .frame(width: geo.size.width * 0.3)
                        .offset(x: geo.size.width * phase)
                        .onAppear {
                            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { phase = 0.7 }
                        }
                } else {
                    Capsule()
                        .fill(NL.accent)
                        .frame(width: max(4, geo.size.width * value))
                        .motion(Motion.base, value: value)
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 4)
    }
}
