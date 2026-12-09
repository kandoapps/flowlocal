import Foundation

// Голосовые заготовки: сказали «моя почта» - вставилось «roma@example.com».
// Только Foundation (проверяется tools/selftest.sh).
//
// Фраза-триггер ищется в распознанном тексте по словам: регистр, ё/е и знаки
// не важны, звучание сравнивается тем же ключом, что у словаря (Vocabulary.key),
// с высоким порогом - «моя почта» и «мою почту» не одно и то же только для
// человека, а не для заготовки. Сказали только триггер - текст целиком
// заменяется заготовкой как есть, без точки и заглавной от стиля; триггер
// посреди фразы - заменяется на месте.

struct Snippet: Codable, Equatable, Identifiable {
    var id = UUID()
    var trigger: String
    var text: String
}

enum Snippets {
    /// Похожесть по звучанию, с которой фраза считается триггером.
    static let minScore = 0.86

    struct Match: Equatable {
        /// Сказан только триггер - вставлять заготовку как есть.
        let whole: Bool
        let text: String
    }

    /// Текст с подставленными заготовками; nil - ни одна не сработала.
    static func apply(_ text: String, _ snippets: [Snippet]) -> Match? {
        let usable = snippets.filter { !tokens($0.trigger).isEmpty && !$0.text.isEmpty }
        guard !usable.isEmpty, !text.isEmpty else { return nil }
        let ws = words(text)
        guard !ws.isEmpty else { return nil }
        // Целиком: в тексте только слова триггера (и знаки).
        for s in usable where matches(ws.map(\.text), tokens(s.trigger)) {
            return Match(whole: true, text: s.text)
        }
        // На месте: длинные триггеры раньше коротких - «моя рабочая почта»
        // не должна стать «моя рабочая» + «почта».
        let sorted = usable.sorted { tokens($0.trigger).count > tokens($1.trigger).count }
        var out = text
        var replaced = false
        var spans: [(Range<String.Index>, String)] = []
        var i = 0
        while i < ws.count {
            var hit: (len: Int, text: String)?
            for s in sorted {
                let t = tokens(s.trigger)
                guard i + t.count <= ws.count else { continue }
                if matches(ws[i..<(i + t.count)].map(\.text), t) {
                    hit = (t.count, s.text)
                    break
                }
            }
            if let hit {
                spans.append((ws[i].range.lowerBound..<ws[i + hit.len - 1].range.upperBound, hit.text))
                i += hit.len
            } else {
                i += 1
            }
        }
        for (range, value) in spans.reversed() {
            out.replaceSubrange(range, with: value)
            replaced = true
        }
        return replaced ? Match(whole: false, text: out) : nil
    }

    private static func matches(_ said: [String], _ trigger: [String]) -> Bool {
        guard said.count == trigger.count, !said.isEmpty else { return false }
        let a = said.map(norm), b = trigger
        if a == b { return true }
        let ka = Vocabulary.key(a.joined()), kb = Vocabulary.key(b.joined())
        // Короткий триггер - только точное совпадение: «код» не «кот».
        guard min(ka.count, kb.count) >= 5 else { return ka == kb }
        let longest = max(ka.count, kb.count)
        return 1 - Double(Vocabulary.distance(ka, kb)) / Double(longest) >= minScore
    }

    static func tokens(_ s: String) -> [String] {
        words(s).map { norm($0.text) }
    }

    private static func norm(_ w: String) -> String {
        var out = ""
        for ch in w.lowercased() where ch.isLetter || ch.isNumber { out.append(ch == "ё" ? "е" : ch) }
        return out
    }

    private struct Word {
        let range: Range<String.Index>
        let text: String
    }

    private static func words(_ s: String) -> [Word] {
        var out: [Word] = []
        var start: String.Index?
        var i = s.startIndex
        while i < s.endIndex {
            let ch = s[i]
            if ch.isLetter || ch.isNumber {
                if start == nil { start = i }
            } else if let st = start {
                out.append(Word(range: st..<i, text: String(s[st..<i])))
                start = nil
            }
            i = s.index(after: i)
        }
        if let st = start { out.append(Word(range: st..<s.endIndex, text: String(s[st...]))) }
        return out
    }
}
