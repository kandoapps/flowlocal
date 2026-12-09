import Foundation

// Самопроверка логики без окна: словарь, обучение на правках, стили,
// режим шёпота. Запуск: tools/selftest.sh

var failures = 0
func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
    if ok { print("  ✓ \(name)") } else { failures += 1; print("  ✗ \(name) \(detail())") }
}
func eq(_ a: String, _ b: String, _ name: String) { check(a == b, name, "\n      получили: «\(a)»\n      ждали:    «\(b)»") }

print("Словарь")
eq(Vocabulary.apply("Залей на гитхаб сегодня.", terms: ["GitHub"]), "Залей на GitHub сегодня.", "гитхаб → GitHub")
eq(Vocabulary.apply("Залей на гит хаб сегодня.", terms: ["GitHub"]), "Залей на GitHub сегодня.", "гит хаб → GitHub")
eq(Vocabulary.apply("Спроси у клода.", terms: ["Claude"]), "Спроси у Claude.", "клода → Claude")
eq(Vocabulary.apply("Позвони Кондееву завтра.", terms: ["Кандееву"]), "Позвони Кандееву завтра.", "Кондееву → Кандееву")
eq(Vocabulary.apply("Маша пришла.", terms: ["Саша"]), "Маша пришла.", "Маша не становится Сашей")
eq(Vocabulary.apply("И это всё.", terms: ["Ио"]), "И это всё.", "короткие слова не трогаем")
eq(Vocabulary.apply("Открой фигму, пожалуйста.", terms: ["Figma"]), "Открой Figma, пожалуйста.", "фигму → Figma")
eq(Vocabulary.apply("Visual Studio Code открыт.", terms: ["Visual Studio Code"]), "Visual Studio Code открыт.", "точное совпадение не меняется")
eq(Vocabulary.apply("Текст без терминов.", terms: []), "Текст без терминов.", "пустой словарь")

print("Словарь и уверенность")
func conf(_ pairs: [(String, Double)]) -> [WordConfidence] {
    pairs.map { WordConfidence(word: $0.0, value: $0.1) }
}
// Модель расслышала слово уверенно - словарь его не трогает, даже если звучит похоже.
eq(Vocabulary.apply("Залей на гитхаб сегодня.", terms: ["GitHub"],
                    conf: conf([("залей", -0.02), ("на", -0.01), ("гитхаб", -0.05), ("сегодня", -0.02)])),
   "Залей на гитхаб сегодня.", "уверенное слово не правим")
// Неуверенное - правим, как раньше.
eq(Vocabulary.apply("Залей на гитхаб сегодня.", terms: ["GitHub"],
                    conf: conf([("залей", -0.02), ("на", -0.01), ("гитхаб", -0.85), ("сегодня", -0.02)])),
   "Залей на GitHub сегодня.", "неуверенное слово правим")
// Точное совпадение по звучанию - правим даже уверенное: это просто регистр.
eq(Vocabulary.apply("Залей на github сегодня.", terms: ["GitHub"], conf: conf([("github", -0.01)])),
   "Залей на GitHub сегодня.", "точное звучание правим всегда")
// Без уверенности (старый бэкенд, режим кода) - прежнее поведение.
eq(Vocabulary.apply("Залей на гитхаб сегодня.", terms: ["GitHub"], conf: []),
   "Залей на GitHub сегодня.", "пустая уверенность - по-старому")
// Уверенность по одному слову не переносится на соседнее.
eq(Vocabulary.apply("Скажи клоду привет.", terms: ["Claude"],
                    conf: conf([("скажи", -0.01), ("клоду", -0.9), ("привет", -0.02)])),
   "Скажи Claude привет.", "уверенность выравнивается по словам")

print("Обучение на правках")
func pairs(_ a: String, _ b: String) -> String { Vocabulary.learn(original: a, edited: b).map { "\($0.from)→\($0.to)" }.joined(separator: ", ") }
eq(pairs("Залей на гитхап сегодня", "Залей на GitHub сегодня"), "гитхап→GitHub", "одно слово")
eq(pairs("Встреча с Олегом Кондеевым в пять", "Встреча с Олегом Кандеевым в пять"), "Кондеевым→Кандеевым", "фамилия")
eq(pairs("открой github", "открой GitHub"), "github→GitHub", "смена регистра внутри слова")
eq(pairs("Скинь ссылку вечером", "Скинь ссылку вечером, и ещё фото с прогулки"), "", "дописанный хвост - не правка")
eq(pairs("Скинь ссылку вечером", "Совсем другой текст про погоду на завтра"), "", "переписанное - не правка")
eq(pairs("Пойдём в кино", "Пойдём в кино"), "", "без изменений")
let merged = Vocabulary.merge([("гитхап", "GitHub")], into: Vocabulary.merge([("гитхап", "GitHub")], into: []))
check(merged.count == 1 && merged[0].count == 2, "повтор правки увеличивает счёт")

print("Правка в поле")
let region = Vocabulary.editedRegion(now: "Привет. Скинь ссылку на GitHub вечером. Пока!", before: "Привет.",
                                     after: "Пока!", inserted: "Скинь ссылку на гитхаб вечером.")
eq(region ?? "nil", " Скинь ссылку на GitHub вечером. ", "нашли вставленный кусок между соседями")
eq(pairs("Скинь ссылку на гитхаб вечером.", (region ?? "").trimmingCharacters(in: .whitespaces)), "гитхаб→GitHub", "и выучили из него")
check(Vocabulary.editedRegion(now: "совсем другое", before: "Привет.", after: "", inserted: "x") == nil, "нет опоры - не учимся")

print("Стиль по приложению")
let base = CleanupOptions()
func styled(_ raw: String, _ style: TextStyle) -> String { style.finish(Vocabulary.apply(TextCleaner.clean(raw, style.adjust(base)), terms: ["GitHub"])) }
eq(styled("Скину ссылку вечером.", .chat), "скину ссылку вечером", "переписка: маленькая буква, без точки")
eq(styled("Я приду вечером.", .chat), "Я приду вечером", "переписка: «Я» остаётся")
eq(styled("Артём, привет", .chat), "Артём, привет", "переписка: имя с заглавной")
eq(styled("Привет, как дела", .chat), "привет, как дела", "переписка: привет с маленькой")
eq(styled("гитхаб упал.", .chat), "GitHub упал", "переписка: термин с заглавной")
eq(styled("скину ссылку вечером", .formal), "Скину ссылку вечером.", "письмо: заглавная и точка")
eq(styled("Ну, короче, скину ссылку", .formal), "Скину ссылку.", "письмо: строгая чистка")
eq(styled("Я, значит, тут получил двойку", .standard), "Я тут получил двойку.", "паразит между запятыми после одного слова")
eq(styled("Я думаю, ну, что надо", .standard), "Я думаю, что надо.", "запятая перед «что» остаётся")
eq(styled("Понял? Угу.", .standard), "Понял?", "после вопроса лишней точки нет")
eq(styled("Скину ссылку вечером.", .standard), "Скину ссылку вечером.", "обычный: как в настройках")
check(!TextStyle.code.addsSpace && TextStyle.chat.addsSpace, "код - без пробела после вставки")
check(AppStyleRule.style(for: "ru.keepcoder.Telegram", in: AppStyleRule.suggestions) == .chat, "Telegram - переписка")
check(AppStyleRule.style(for: "com.unknown", in: AppStyleRule.suggestions) == .standard, "неизвестное - обычный")

print("Диктовка кода")
func code(_ raw: String) -> String { styled(raw, .code) }
eq(code("Let greeting равно привет."), "let greeting = привет", "присваивание, знаки модели убраны")
eq(code("let greeting равно кавычки привет кавычки"), "let greeting = \"привет\"", "строка в кавычках")
eq(code("Return greeting."), "return greeting", "ключевое слово отдельно")
eq(code("func load profile скобки открыть фигурную скобку"), "func loadProfile() {", "функция: имя camelCase, скобки")
eq(code("Fetch user profile."), "fetchUserProfile", "три слова - одно имя")
eq(code("snake case user id равно 42"), "user_id = 42", "snake case")
eq(code("Camel Keys fetch user profile"), "fetchUserProfile", "кривое «camel keys» - тоже команда")
eq(code("паскаль кейс user profile view"), "UserProfileView", "паскаль кейс")
eq(code("капс max retries равно 3"), "MAX_RETRIES = 3", "капс - константа")
eq(code("user точка name"), "user.name", "точка без пробелов")
eq(code("if count больше или равно 10 открыть фигурную"), "if count >= 10 {", "сравнение")
eq(code("a равно равно b"), "a == b", "равно равно - это ==, не повтор")
eq(code("print открыть скобку user точка name закрыть скобку"), "print(user.name)", "вызов с аргументом")
eq(code("items open bracket 0 close bracket"), "items[0]", "индекс по-английски")
eq(code("return a плюс b"), "return a + b", "сложение")
eq(code("let url равно URL"), "let url = URL", "аббревиатура остаётся")
eq(code("Комментарий проверить, что профиль загружается до показа экрана."), "// проверить, что профиль загружается до показа экрана", "комментарий - обычным текстом")
eq(code("ну let x равно 5"), "let x = 5", "паразиты убираются")
eq(code("Сделай, чтобы функция возвращала пустой массив, если пользователя нет."), "сделай, чтобы функция возвращала пустой массив, если пользователя нет", "просьба словами - как сказана")
eq(code("Кавычки. Привет, мир, кавычки."), "\"привет мир\"", "строка по-русски")
eq(code("Let Gritchen равно, привет."), "let gritchen = привет", "вывод склейки двух моделей")


print("Заготовки")
let snips = [Snippet(trigger: "моя почта", text: "roma@example.com"),
             Snippet(trigger: "подпись", text: "С уважением,\nРома"),
             Snippet(trigger: "моя рабочая почта", text: "roma@work.ru")]
check(Snippets.apply("Моя почта.", snips) == .init(whole: true, text: "roma@example.com"), "сказали только триггер")
check(Snippets.apply("моя почта", snips)?.whole == true, "без знаков и с маленькой")
eq(Snippets.apply("Напиши мне на моя почта, пожалуйста.", snips)?.text ?? "-",
   "Напиши мне на roma@example.com, пожалуйста.", "триггер посреди фразы")
eq(Snippets.apply("Пиши на моя рабочая почта.", snips)?.text ?? "-",
   "Пиши на roma@work.ru.", "длинный триггер раньше короткого")
check(Snippets.apply("Подпись.", snips)?.text == "С уважением,\nРома", "многострочная заготовка")
check(Snippets.apply("Мою почту проверь.", snips) == nil, "другая форма слова - не заготовка")
check(Snippets.apply("Обычный текст.", snips) == nil, "без триггера - nil")
check(Snippets.apply("Код.", [Snippet(trigger: "кот", text: "🐈")]) == nil, "короткий триггер только точно")

print("Подсказки с экрана")
let screenText = """
Привет! Деплой в Kubernetes упал, смотри логи FlowLocal и user_id в S3.
Это обычный text с английскими words. API отдаёт 500. Kubernetes снова.
Bank of America.
"""
let found = ScreenContext.terms(in: screenText)
check(found.first == "Kubernetes", "частый термин первым", "\(found)")
for t in ["FlowLocal", "user_id", "S3", "API"] { check(found.contains(t), "нашёлся \(t)", "\(found)") }
for t in ["text", "words", "Bank", "Привет"] { check(!found.contains(t), "не термин: \(t)", "\(found)") }
check(ScreenContext.terms(in: "Пиши на roma@example.com и https://GitHub.com").isEmpty, "адреса и ссылки - не термины",
      "\(ScreenContext.terms(in: "Пиши на roma@example.com и https://GitHub.com"))")
eq(Vocabulary.apply("Деплой в кубернетис упал.", terms: ["Kubernetes"],
                    conf: conf([("деплой", -0.02), ("в", -0.01), ("кубернетис", -0.6), ("упал", -0.02)]), contextual: true),
   "Деплой в Kubernetes упал.", "с экрана: неуверенное слово правим")
eq(Vocabulary.apply("Деплой в кубернетис упал.", terms: ["Kubernetes"],
                    conf: conf([("деплой", -0.02), ("в", -0.01), ("кубернетис", -0.05), ("упал", -0.02)]), contextual: true),
   "Деплой в кубернетис упал.", "с экрана: уверенное не трогаем")
eq(Vocabulary.apply("Зайди в банк.", terms: ["Bank"], contextual: true), "Зайди в банк.", "с экрана: банк не Bank")

print("Режим шёпота")
func rms(_ x: ArraySlice<Float>) -> Float { sqrt(x.reduce(0) { $0 + $1 * $1 } / Float(max(1, x.count))) }
func tone(_ amp: Float, seconds: Double) -> [Float] {
    (0..<Int(16000 * seconds)).map { amp * sin(2 * .pi * 220 * Float($0) / 16000) }
}
var g = WhisperGain()
var whisper = tone(0.004, seconds: 2)
let before = rms(whisper[16000...])
for i in stride(from: 0, to: whisper.count, by: 1600) {
    var chunk = Array(whisper[i..<min(i + 1600, whisper.count)])
    g.process(&chunk)
    whisper.replaceSubrange(i..<i + chunk.count, with: chunk)
}
let after = rms(whisper[16000...])
check(after > before * 8, "шёпот усилен", String(format: "%.4f → %.4f", before, after))
check(after < 0.12, "но не громче обычной речи", String(format: "%.4f", after))
var g2 = WhisperGain()
var loud = tone(0.5, seconds: 1)
g2.process(&loud)
check(loud.allSatisfy { abs($0) <= 1 }, "громкое не срезается за 1.0")
check(rms(loud[8000...]) < 0.4, "громкое не раздувается", String(format: "%.3f", rms(loud[8000...])))
var g3 = WhisperGain()
var hiss: [Float] = (0..<32000).map { _ in Float.random(in: -0.0008...0.0008) }
g3.process(&hiss)
check(rms(hiss[16000...]) < 0.004, "тишина не превращается в шум", String(format: "%.4f", rms(hiss[16000...])))

print(failures == 0 ? "\nВсё прошло." : "\nНе прошло: \(failures)")
exit(failures == 0 ? 0 : 1)
