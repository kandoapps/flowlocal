import SwiftUI
import AppKit

final class MiniEditor: ObservableObject {
    static let shared = MiniEditor()
    private var panel: NSPanel?
    @Published var text = ""
    @Published var pending = false
    @Published var message = ""
    @Published var previous: String?
    var isKey: Bool { panel?.isKeyWindow == true }
    var dictate: () -> Void = {}

    func append(_ content: String) {
        text += (text.isEmpty ? "" : "\n") + content
    }

    func show(_ state: AppState, text content: String? = nil) {
        if let content, !content.isEmpty, content != text { append(content) }
        if panel == nil {
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 450, height: 305),
                                 styleMask: [.titled, .resizable, .closable, .utilityWindow], backing: .buffered, defer: false)
            window.title = "FlowLocal · Мини-редактор"
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.hidesOnDeactivate = false
            window.contentView = NSHostingView(rootView: MiniView(model: self).environmentObject(state))
            window.center()
            panel = window
        }
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }

    func rewrite(_ job: LocalWriting.Job) {
        let source = text
        pending = true
        message = "Обработка на этом Маке…"
        LocalWriting.run(job, source) { [weak self] result in
            guard let self else { return }
            pending = false
            switch result {
            case .failure(let error): message = error.localizedDescription
            case .success(let answer):
                guard text == source else { message = "Текст изменился. Повторите обработку."; return }
                previous = source
                text = answer
                message = ""
            }
        }
    }
}

private struct MiniView: View {
    @ObservedObject var model: MiniEditor
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Channels()
                Text("Черновик").nlDisplay(19)
                Spacer()
                Menu("Обработать") {
                    ForEach(LocalWriting.Job.allCases.filter { $0 != .keywords }) { job in
                        Button(job.rawValue) { model.rewrite(job) }
                    }
                }.fixedSize().disabled(model.pending || model.text.isEmpty)
            }
            TextEditor(text: $model.text).font(NLFont.ui(15)).scrollContentBackground(.hidden)
                .padding(10).frame(minHeight: 94).background(NL.surface, in: RoundedRectangle(cornerRadius: 12))
            if !model.message.isEmpty { Text(model.message).nlType(.caption).foregroundStyle(NL.textSecondary) }
            HStack {
                Button(state.isRecording ? "Завершить" : "Диктовать") { model.dictate() }
                    .nlButton(.primary, .sm).disabled(state.phase == .processing)
                if let previous = model.previous {
                    Button("Вернуть") { model.text = previous; model.previous = nil }.nlButton(.ghost, .sm)
                }
                Spacer()
                Button("Копировать") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.text, forType: .string)
                    model.message = "Скопировано"
                }.nlButton(.secondary, .sm).disabled(model.text.isEmpty)
            }
        }.foregroundStyle(NL.textPrimary).padding(16).frame(minWidth: 420, minHeight: 240).background(NL.canvas)
    }
}
