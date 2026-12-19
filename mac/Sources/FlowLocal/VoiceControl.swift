import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Keep a reference to the original control. Never edit another field after a slow inference.
struct FocusedText {
    let element: AXUIElement
    let selection: String
    let range: CFRange
    let pid: pid_t

    static func read() -> Self? {
        guard Inserter.trusted, let el = CorrectionWatcher.focused(), !CorrectionWatcher.isSecure(el) else { return nil }
        AXUIElementSetMessagingTimeout(el, 0.15)
        var pid: pid_t = 0
        guard AXUIElementGetPid(el, &pid) == .success else { return nil }
        var text: CFTypeRef?, location: CFTypeRef?
        var range = CFRange()
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &location) == .success,
              let location, CFGetTypeID(location) == AXValueGetTypeID(),
              AXValueGetValue(location as! AXValue, .cfRange, &range) else { return nil }
        if range.length > 0 {
            guard AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &text) == .success,
                  text is String else { return nil }
        }
        return Self(element: el, selection: text as? String ?? "", range: range, pid: pid)
    }

    var unchanged: Bool {
        guard let now = Self.read() else { return false }
        return CFEqual(element, now.element) && selection == now.selection &&
            range.location == now.range.location && range.length == now.range.length
    }

    func replace(_ text: String) -> Bool {
        guard unchanged else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success
    }

    func removeSentence() -> Bool {
        guard unchanged, range.length == 0, let value = CorrectionWatcher.value(element) else { return false }
        let ns = value as NSString
        guard range.location > 0, range.location <= ns.length else { return false }
        let prefix = ns.substring(to: range.location)
        guard let r = prefix.range(of: #"[^.!?…\n]+[.!?…]*\s*$"#, options: .regularExpression) else { return false }
        var target = CFRange(location: prefix[..<r.lowerBound].utf16.count, length: prefix[r].utf16.count)
        guard let v = AXValueCreate(.cfRange, &target),
              AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, v) == .success else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, "" as CFString) == .success
    }
}

struct VoiceOptions: View {
    @AppStorage("writingMode") var mode = "plain"
    @AppStorage("voiceCommands") var commands = true
    @AppStorage("contextMemory") var memory = false
    @AppStorage("mixedSpeech") var mixed = false
    @AppStorage("endOnSilence") var automatic = false
    @AppStorage("adaptVoice") var adaptive = true
    @AppStorage("liveCaptions") var captions = false
    @AppStorage("flagWords") var flagWords = true
    @AppStorage("voiceAmplitude") var amplitude = 0.06

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeading("Обработка на этом Маке")
            VStack(spacing: 0) {
                SettingRow(title: "Результат диктовки", detail: "Обычный режим работает без языковой модели. Перевод и редактура добавляют время обработки.") {
                    Picker("", selection: $mode) {
                        Text("Обычный").tag("plain")
                        ForEach([LocalWriting.Job.clean, .english, .russian]) { job in
                            Text(job.rawValue).tag(job.rawValue)
                        }
                    }.labelsHidden().frame(width: 166)
                }
                RowDivider()
                ToggleRow(title: "Голосовые команды", detail: "Отдельная фраза «Флоу, новый абзац», «Флоу, начать список», «Флоу, удали последнее предложение» или «Флоу, отправить». Для отправки и удаления нужно подтверждение.", isOn: $commands)
                RowDivider()
                ToggleRow(title: "Помнить термины приложения", detail: "Использовать названия и аббревиатуры из последних 12 диктовок в этом же приложении.", isOn: $memory)
            }.nlCard(padding: 0)
            Text(LocalWriting.available ? "Qwen 2.5 3B готова. Выделите текст и скажите «Флоу, сделай короче», «Флоу, перепиши по-деловому», «Флоу, исправь текст» или «Флоу, переведи на английский». Поддерживается и перевод на русский." : "Для редактуры нужен llama-completion и файл qwen2.5-3b-instruct-q4_k_m.gguf в папке Models.")
                .nlType(.bodySm).foregroundStyle(NL.textSecondary).fixedSize(horizontal: false, vertical: true)
            SectionHeading("Голос и паузы")
            VStack(spacing: 0) {
                ToggleRow(title: "Русский и English в одной фразе", detail: "В режиме «Авто» сопоставлять слова двух моделей. Требует больше времени.", isOn: $mixed)
                RowDivider()
                ToggleRow(title: "Завершать по тишине", detail: "После 1,6 секунды тишины, только для записи по нажатию.", isOn: $automatic)
                RowDivider()
                ToggleRow(title: "Адаптация к голосу", detail: "Запоминается средняя громкость речи для следующей записи. Шум комнаты оценивается заново.", isOn: $adaptive)
                if adaptive {
                    Button("Сбросить уровень голоса") { amplitude = 0.06 }.nlButton(.ghost, .sm).padding(.bottom, 8)
                }
                RowDivider()
                ToggleRow(title: "Субтитры у капсулы", detail: "Последние слова будут видны поверх других окон во время диктовки.", isOn: $captions)
                RowDivider()
                ToggleRow(title: "Отмечать неуверенные слова", detail: "Подчёркивать их в истории, если модель передала оценку.", isOn: $flagWords)
            }.nlCard(padding: 0)
        }
    }
}
