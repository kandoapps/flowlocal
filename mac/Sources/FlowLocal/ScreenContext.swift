import AppKit
import ApplicationServices

// Контекст с экрана: имена и термины из поля, куда диктуем, - временным
// словарём на одну диктовку. Пишете письмо с «Kubernetes» и «FlowLocal» в
// тексте - и сказанное «кубернетис» встанет как Kubernetes, без ручного словаря.
//
// Читается через Универсальный доступ в начале записи, в фоне и с коротким
// таймаутом: зависшее чужое приложение не должно задерживать диктовку.
// Пароли (защищённые поля) не читаются никогда. Ничего не сохраняется и
// никуда не уходит: термины живут до конца этой диктовки.
//
// Берутся только латинские термины, похожие на имена: с заглавной внутри
// (GitHub, iPhone), капсом (API), с цифрой или подчёркиванием (user_id, S3),
// с заглавной не в начале предложения (Kubernetes). Обычные английские слова
// и кириллица - нет: русское слово склоняется, и «Ульяне» не должна стать
// «Ульяной», а «банк» - «Bank».
enum ScreenContext {
    /// Сколько терминов берём - самые частые.
    static let maxTerms = 80
    /// Сколько текста поля читаем: хвост, где обычно курсор.
    static let maxChars = 12_000

    /// Прочитать термины в фоне; ответ - на главном потоке.
    static func capture(skip: [String], completion: @escaping ([String]) -> Void) {
        guard AXIsProcessTrusted() else { completion([]); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let text = read()
            let found = terms(in: text, skip: skip)
            DispatchQueue.main.async { completion(found) }
        }
    }

    private static func read() -> String {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return "" }
        let el = ref as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.25)
        if string(el, kAXSubroleAttribute) == (kAXSecureTextFieldSubrole as String) { return "" }
        var parts: [String] = []
        if let v = string(el, kAXValueAttribute) { parts.append(String(v.suffix(maxChars))) }
        // Заголовок окна: тема письма, имя файла, название чата.
        var win: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXWindowAttribute as CFString, &win) == .success, let win,
           CFGetTypeID(win) == AXUIElementGetTypeID(), let title = string(win as! AXUIElement, kAXTitleAttribute) {
            parts.append(title)
        }
        return parts.joined(separator: "\n")
    }

    private static func string(_ el: AXUIElement, _ attr: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    /// Термины из текста - самые частые первыми. Отдельно от чтения, чтобы
    /// проверялось без экрана (tools/selftest).
    static func terms(in text: String, skip: [String] = []) -> [String] {
        guard !text.isEmpty else { return [] }
        let skipped = Set(skip.map { $0.lowercased() })
        var counts: [String: Int] = [:]
        var order: [String] = []
        // Имя с заглавной засчитывается, только если хоть раз стояло не в
        // начале предложения; в начале - просто считается.
        var midSentence: Set<String> = []
        var sentenceStart = true
        var token = ""
        func flush() {
            defer { token = "" }
            var t = token
            while let last = t.last, ".-_+#".contains(last) { t.removeLast() }
            let marked = t.contains(where: \.isNumber) || t.contains("_")
            guard t.count >= (marked ? 2 : 3), t.first?.isASCII == true, t.first?.isLetter == true,
                  t.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-+#.".contains($0)) }) else { return }
            // Адреса, домены и ссылки - не термины.
            guard !t.contains("."), !t.lowercased().hasPrefix("http") else { return }
            let letters = t.filter(\.isLetter)
            let inner = t.dropFirst().contains(where: \.isUppercase)
            let caps = letters.count >= 3 && letters.count <= 8 && letters.allSatisfy(\.isUppercase)
            let name = t.first!.isUppercase && letters.count >= 5
            if name && !sentenceStart { midSentence.insert(t) }
            guard inner || caps || marked || name else { return }
            guard !skipped.contains(t.lowercased()) else { return }
            if counts[t] == nil { order.append(t) }
            counts[t, default: 0] += 1
        }
        for ch in text {
            if ch.isLetter || ch.isNumber || "_-+#.".contains(ch) {
                token.append(ch)
                continue
            }
            let hadToken = !token.isEmpty
            let endsSentence = token.hasSuffix(".")
            flush()
            if ch == "\n" || ch == "!" || ch == "?" || endsSentence {
                sentenceStart = true
            } else if hadToken {
                sentenceStart = false
            }
        }
        flush()
        order.removeAll { t in
            let plainName = !t.dropFirst().contains(where: \.isUppercase) && !t.contains(where: \.isNumber)
                && !t.contains("_") && !(t.count <= 8 && t.filter(\.isLetter).allSatisfy(\.isUppercase))
            return plainName && !midSentence.contains(t)
        }
        let ranked = order.enumerated().sorted { a, b in
            let ca = counts[a.element]!, cb = counts[b.element]!
            return ca != cb ? ca > cb : a.offset < b.offset
        }
        return Array(ranked.prefix(maxTerms).map(\.element))
    }
}
