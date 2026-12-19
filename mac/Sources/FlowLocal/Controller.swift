import AppKit
import Carbon.HIToolbox
import SwiftUI

// Диктовка целиком: хоткеи -> микрофон -> бэкенд -> вставка -> окно и плашка.
//
// Два сочетания, как в old/ (hotkey_hold / hotkey_toggle):
//   «Зажать» - пишем, пока держат; отпустили - текст на месте;
//   «Нажать» - нажали - говорим, нажали ещё раз - текст на месте.
// Esc во время записи - отмена.
//
// Звук уходит в бэкенд порциями прямо во время речи и разбирается по паузам
// (server.py); после отпускания остаётся только хвост. Уже разобранное
// приходит событиями partial - это живая расшифровка в окне.
final class Controller {
    let state: AppState
    let backend = Backend()
    private let recorder = Recorder()
    private let player = Player()
    private lazy var pill = PillPanel(state: state)

    // Номер текущей диктовки. Ответ с чужим номером - устаревший: пришёл,
    // когда человек уже начал новую запись или отменил эту.
    private var session = 0
    private var meter = SpeechMeter()
    private var pausedAt: Date?
    private var sourcePID: pid_t?
    private var miniSession = false
    private var prefs: UserDefaults { .standard }
    private func enabled(_ key: String) -> Bool { prefs.object(forKey: key) as? Bool ?? true }

    private var pressedAt: Date?
    private var hideWork: DispatchWorkItem?
    private var tick: Timer?
    private var releasedTicks = 0
    private var restarts = 0
    private var lastBackendError: String?
    private var trustPromptShown = false
    // Запись, которую не успели распознать: бэкенд упал посреди работы. Не
    // выбрасываем - распознаем, когда он поднимется.
    private var orphan: (samples: [Float], entry: Entry)?
    // Последнее окончательное из разбора на ходу и оно же почищенное.
    private var liveFinal = (raw: "", clean: "")
    /// Куда диктуем: приложение впереди в начале записи.
    private var target: (id: String?, name: String?) = (nil, nil)
    private let watcher = CorrectionWatcher()
    /// Термины с экрана на эту диктовку (ScreenContext) и её номер.
    private var context: (session: Int, terms: [String]) = (0, [])

    private let holdID: UInt32 = 1
    private let escapeID: UInt32 = 2
    private let toggleID: UInt32 = 3
    private let minRecordSec = 0.3      // old/config.example.json: min_record_sec
    // Предел длины записи. Было 5 минут - и живая диктовка на 780 слов
    // оборвалась ровно на нём. Разбор на ходу держит ожидание в секунде при
    // любой длине, память - 64 КБ на секунду в каждом процессе.
    private let maxRecordSec = 1800.0

    init(state: AppState) {
        self.state = state
        watcher.onLearn = { [weak state] pairs in state?.addCorrections(pairs) }
    }

    func start() {
        MiniEditor.shared.dictate = { [weak self] in self?.toggleDictation() }
        pill.onPause = { [weak self] in self?.togglePause() }
        pill.onCancel = { [weak self] in self?.cancelDictation() }
        pill.onFinish = { [weak self] in self?.finish() }
        recorder.onLevel = { rms in
            DispatchQueue.main.async { LevelStore.shared.push(rms: rms) }
        }
        recorder.onFailure = { [weak self] error in
            Log.write("микрофон пропал посреди записи: \(error.localizedDescription)")
            self?.finish()
        }
        player.onEnd = { [weak self] in self?.state.playing = nil }
        backend.onEvent = { [weak self] in self?.handle($0) }
        Transcriptions.shared.backend = backend
        startBackend()
        bindHotkeys()
    }

    /// Снять свои сочетания - пока обучение ждёт нового: иначе нажатое
    /// сработало бы диктовкой. Вернёт bindHotkeys.
    func unbindHotkeys() {
        HotkeyCenter.shared.unregister(id: holdID)
        HotkeyCenter.shared.unregister(id: toggleID)
    }

    /// Сочетания задаются в Hub Settings. Занятое, системное или совпадающее с другим сочетание не
    /// регистрируется - причина пишется в журнал.
    func bindHotkeys() {
        HotkeyCenter.shared.unregister(id: holdID)
        HotkeyCenter.shared.unregister(id: toggleID)
        var issues: [HotkeyRole: String] = [:]
        let hold = state.hotkey
        if hold.isEnabled && HotkeyPreset.isSystemCombo(keyCode: Int(hold.keyCode), mods: hold.modifiers) {
            issues[.hold] = "\(hold.label) занято macOS — выберите другое"
        }
        if usable(hold, .hold),
           !HotkeyCenter.shared.register(id: holdID, keyCode: hold.keyCode, modifiers: hold.modifiers,
                                         pressed: { [weak self] in self?.holdPressed() },
                                         released: { [weak self] in self?.holdReleased() }) {
            Log.write("сочетание «\(HotkeyRole.hold.title)» \(hold.label) занято другим приложением")
            issues[.hold] = "\(hold.label) уже занято другим приложением — выберите другое"
        }
        let toggle = state.toggleHotkey
        if hold.isEnabled, toggle.same(as: hold) {
            Log.write("сочетание «\(HotkeyRole.toggle.title)» совпадает с «\(HotkeyRole.hold.title)» - не регистрирую")
            issues[.toggle] = "Совпадает с «Удерживать» — выберите другое или «Не нужно»"
        } else {
            if toggle.isEnabled && HotkeyPreset.isSystemCombo(keyCode: Int(toggle.keyCode), mods: toggle.modifiers) {
                issues[.toggle] = "\(toggle.label) занято macOS — выберите другое"
            }
            if usable(toggle, .toggle),
               !HotkeyCenter.shared.register(id: toggleID, keyCode: toggle.keyCode, modifiers: toggle.modifiers,
                                             pressed: { [weak self] in self?.togglePressed() }) {
                Log.write("сочетание «\(HotkeyRole.toggle.title)» \(toggle.label) занято другим приложением")
                issues[.toggle] = "\(toggle.label) уже занято другим приложением — выберите другое"
            }
        }
        if issues != state.hotkeyIssues { state.hotkeyIssues = issues }
    }

    private func usable(_ preset: HotkeyPreset, _ role: HotkeyRole) -> Bool {
        guard preset.isEnabled else { return false }
        if HotkeyPreset.isSystemCombo(keyCode: Int(preset.keyCode), mods: preset.modifiers) {
            Log.write("сочетание «\(role.title)» \(preset.label) - системное, его перехват сломал бы macOS")
            return false
        }
        return true
    }

    // MARK: - бэкенд

    /// Окружения нет (FlowLocal из .dmg, первый запуск) - сначала заводим его,
    /// потом бэкенд. Собранному build.sh окружение уже готово.
    func startBackend() {
        guard PythonSetup.needed else { backend.start(); return }
        state.backend = .starting
        state.setupStep = .downloading(nil)
        PythonSetup.run(progress: { [weak self] step in
            self?.state.setupStep = step
        }, done: { [weak self] error in
            guard let self else { return }
            self.state.setupStep = nil
            if let error {
                self.state.backend = .failed(error.localizedDescription)
            } else {
                self.backend.start()
            }
        })
    }

    private func handle(_ event: Backend.Event) {
        switch event {
        case let .ready(model):
            if model == "ru" {
                state.backend = .ready
                recoverOrphan()
            } else {
                state.englishReady = true
            }
        case let .failed(msg):
            Log.write("распознавание: \(msg)")
            lastBackendError = msg
            if state.backend != .ready { state.backend = .failed(msg) }
        case let .fileSegment(id, start, end, text, speaker):
            Transcriptions.shared.segment(job: id, start: start, end: end, text: text, speaker: speaker)
        case let .fileProgress(id, done, total):
            Transcriptions.shared.progress(job: id, done: done, total: total)
        case let .fileDone(id, text, lang, sec, error):
            Transcriptions.shared.finished(job: id, text: text, lang: lang, spent: sec, error: error)
        case let .exited(code):
            Log.write("распознавание завершилось с кодом \(code)")
            Transcriptions.shared.backendRestarted()
            state.englishReady = false
            guard restarts < 3 else {
                state.backend = .failed(lastBackendError
                    ?? "Распознавание падает при запуске. Журнал: ~/Library/Logs/FlowLocal.log")
                return
            }
            restarts += 1
            state.backend = .starting
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.backend.start() }
        case let .partial(id, text, interim, words):
            guard id == session else { return }
            switch state.phase {
            case .recording, .processing:
                // Окончательное только дописывается, черновик хвоста
                // перерисовывается целиком - так слова видны сразу.
                LiveWords.shared.setCount(words)
                pushLive(final: text, interim: interim)
            default:
                break
            }
        }
    }

    // MARK: - хоткеи

    private func holdPressed() {
        switch state.phase {
        case .recording(_, true): finish()
        // Автоповтор зажатой клавиши. И пока идёт распознавание, новое нажатие
        // запись не начинает: иначе ответ прошлой диктовки перебил бы новую.
        case .recording, .processing: break
        default: begin(locked: false)
        }
    }

    private func holdReleased() {
        guard case .recording(_, false) = state.phase else { return }
        finish()
    }

    private func togglePressed() {
        switch state.phase {
        case .recording: finish()
        case .processing: break
        default: begin(locked: true)
        }
    }

    // MARK: - запись

    private func begin(locked: Bool) {
        guard Recorder.permission == .authorized else {
            Recorder.requestPermission { [weak self] ok in
                self?.state.refreshPermissions()
                if !ok { self?.flash(.failed("Нет доступа к микрофону")) }
            }
            return
        }
        switch state.backend {
        case .starting:
            flash(.loading, hideAfter: 1.5)
            return
        case .failed:
            flash(.failed("Распознавание не запустилось"), hideAfter: 3)
            return
        case .ready:
            break
        }
        hideWork?.cancel()
        watcher.finish()
        // Своё окно впереди - стиль «Обычный»: диктуем в историю.
        let front = NSWorkspace.shared.frontmostApplication
        target = front?.bundleIdentifier == Bundle.main.bundleIdentifier
            ? (nil, nil) : (front?.bundleIdentifier, front?.localizedName)
        // Сначала - что запись идёт: капсула показывается сразу по нажатию,
        // а не после того, как поднимется микрофон (на Bluetooth это заметно).
        sourcePID = front?.processIdentifier
        miniSession = MiniEditor.shared.isKey
        session = backend.newID()
        let id = session
        meter = SpeechMeter()
        if enabled("adaptVoice"), let previous = prefs.object(forKey: "voiceAmplitude") as? Double {
            meter.voice = Float(previous)
        }
        state.paused = false
        pausedAt = nil
        pressedAt = Date()
        releasedTicks = 0
        liveFinal = ("", "")
        LiveWords.shared.reset()
        LevelStore.shared.reset()
        var remembered: [String] = []
        if prefs.bool(forKey: "contextMemory"), let app = target.id, !state.tutorialPractice {
            let recent = state.history.lazy.filter { $0.appID == app && !$0.failed }.prefix(12)
            remembered = ScreenContext.terms(in: recent.map(\.text).joined(separator: " "), skip: state.vocabulary)
        }
        context = (id, remembered)
        // Своё окно и обучение - читать нечего.
        if state.useScreenContext, target.id != nil, !state.tutorialPractice {
            ScreenContext.capture(skip: state.vocabulary) { [weak self] terms in
                guard let self, self.context.session == id, !terms.isEmpty else { return }
                self.context.terms = Array((terms + self.context.terms).prefix(ScreenContext.maxTerms))
                Log.write("контекст с экрана: \(terms.count) терминов")
            }
        }
        state.phase = .recording(since: Date(), locked: locked)
        if state.showPill { pill.present() }
        HotkeyCenter.shared.register(id: escapeID, keyCode: UInt32(kVK_Escape), modifiers: 0,
                                     pressed: { [weak self] in self?.cancel() })
        // Микрофон - следующим оборотом цикла, чтобы капсула успела
        // нарисоваться. Отпустили или отменили раньше - открывать уже нечего.
        DispatchQueue.main.async { [weak self] in
            guard let self, id == self.session, case .recording = self.state.phase else { return }
            self.openMicrophone(id)
        }
        // .common, а не .default: в режиме по умолчанию таймер стоит, пока
        // открыто любое меню, и звук перестал бы уходить на разбор.
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.onTick() }
        t.tolerance = 0.03
        RunLoop.main.add(t, forMode: .common)
        tick = t
    }

    private func openMicrophone(_ id: Int) {
        recorder.deviceUID = state.micUID
        let t0 = Date()
        do {
            try recorder.start()
        } catch {
            HotkeyCenter.shared.unregister(id: escapeID)
            tick?.invalidate()
            tick = nil
            state.phase = .idle
            pill.dismiss()
            flash(.failed("Не удалось открыть микрофон"))
            Log.write("микрофон не открылся: \(error.localizedDescription)")
            return
        }
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        if ms > 150 { Log.write("микрофон открывался \(ms) мс") }
        // Медиа - на паузу до своего «динь»: MediaPause судит об игре по
        // занятому звуковому выходу, и наш звук сбил бы проверку.
        // Выключается: defaults write com.flowlocal.mac pauseMedia -bool false
        if UserDefaults.standard.object(forKey: "pauseMedia") as? Bool ?? true { MediaPause.begin() }
        if state.sounds { Sounds.start?.play() }
        backend.begin(id, lang: recognitionLang(for: target.id))

    }

    private func onTick() {
        guard case let .recording(since, locked) = state.phase else { return }
        guard !state.paused else { return }
        recorder.checkAlive()
        guard state.isRecording else { return }
        let chunk = recorder.drain()
        meter.feed(chunk)
        backend.audio(session, chunk)
        if locked && prefs.bool(forKey: "endOnSilence") && meter.ended { finish(); return }
        if Date().timeIntervalSince(since) > maxRecordSec {
            Log.write("запись упёрлась в предел \(Int(maxRecordSec)) с")
            finish()
            return
        }
        // Отпускание «Зажать» может потеряться (сменился фокус, защищённый
        // ввод пароля) - тогда запись шла бы вечно. Страховка: модификаторы
        // сочетания отпущены два тика подряд - значит, отпустили.
        guard !locked, let t = pressedAt, Date().timeIntervalSince(t) > 0.35 else { return }
        let need = requiredFlags(state.hotkey)
        if CGEventSource.flagsState(.combinedSessionState).intersection(need) != need {
            releasedTicks += 1
            if releasedTicks >= 2 {
                Log.write("отпускание хоткея потерялось - завершаю по модификаторам")
                finish()
            }
        } else {
            releasedTicks = 0
        }
    }

    private func requiredFlags(_ hk: HotkeyPreset) -> CGEventFlags {
        var f: CGEventFlags = []
        if hk.modifiers & UInt32(controlKey) != 0 { f.insert(.maskControl) }
        if hk.modifiers & UInt32(shiftKey) != 0 { f.insert(.maskShift) }
        if hk.modifiers & UInt32(optionKey) != 0 { f.insert(.maskAlternate) }
        if hk.modifiers & UInt32(cmdKey) != 0 { f.insert(.maskCommand) }
        return f
    }

    private func togglePause() {
        guard case let .recording(since, locked) = state.phase else { return }
        if let pausedAt {
            state.phase = .recording(since: since.addingTimeInterval(Date().timeIntervalSince(pausedAt)), locked: locked)
            self.pausedAt = nil
            state.paused = false
        } else {
            pausedAt = Date()
            state.paused = true
            LevelStore.shared.reset()
        }
        recorder.setPaused(state.paused)
    }

    private func stopRecording() -> (all: [Float], rest: [Float]) {
        HotkeyCenter.shared.unregister(id: escapeID)
        tick?.invalidate()
        tick = nil
        state.paused = false
        pausedAt = nil
        return recorder.stop()
    }

    private func cancel() {
        guard case .recording = state.phase else { return }
        _ = stopRecording()
        backend.cancel(session)
        state.phase = .idle
        LiveWords.shared.reset()
        pill.dismiss()
        MediaPause.end()
    }

    /// «Отменить» на экране распознавания: ответ, если придёт, уже чужой.
    func cancelProcessing() {
        guard case .processing = state.phase else { return }
        backend.cancel(session)
        session = backend.newID()
        state.phase = .idle
        LiveWords.shared.reset()
        pill.dismiss()
        MediaPause.end()
        Log.write("распознавание отменено")
    }

    /// «Начать / Закончить диктовку» из меню - как сочетание «По нажатию».
    func toggleDictation() {
        togglePressed()
    }

    /// «Отменить» в окне и в меню: и запись, и распознавание.
    func cancelDictation() {
        switch state.phase {
        case .recording: cancel()
        case .processing: cancelProcessing()
        default: break
        }
    }

    /// В приложениях со стилем «Код» - две модели вперемешку (backend
    /// codemerge.py): английские имена и русские слова-знаки в одной фразе.
    private func recognitionLang(for appID: String?) -> String {
        if state.style(for: appID) == .code || (state.langMode == .auto && prefs.bool(forKey: "mixedSpeech")) { return "code" }
        return state.langMode.rawValue
    }

    private func finish() {
        guard case .recording = state.phase else { return }
        let (all, rest) = stopRecording()
        if state.sounds { Sounds.stop?.play() }
        let id = session
        backend.audio(id, rest)
        let seconds = Double(all.count) / Recorder.sampleRate
        guard seconds >= minRecordSec else {
            backend.cancel(id)
            Log.write(String(format: "запись короче %.1fс - отпустили сразу, без разбора", minRecordSec))
            state.phase = .idle
            pill.dismiss()
            flash(.failed("Слишком короткая запись"), hideAfter: 1.5)
            return
        }
        if meter.spoken && enabled("adaptVoice") {
            let old = prefs.object(forKey: "voiceAmplitude") as? Double ?? 0.06
            prefs.set(0.75 * old + 0.25 * Double(min(0.16, max(0.01, meter.voice))), forKey: "voiceAmplitude")
        }
        state.recordSeconds = seconds
        state.phase = .processing
        // Запись - на диск в фоне, чтобы окно не ждало: получаса звука - 57 МБ.
        let entryID = UUID()
        let audio = state.saveAudio ? "\(entryID.uuidString).wav" : nil
        if state.saveAudio {
            DispatchQueue.global(qos: .utility).async { _ = AudioStore.save(all, id: entryID) }
        }
        var draft = Entry(id: entryID, text: "", lang: state.langMode.rawValue, seconds: seconds, audio: audio)
        draft.appID = target.id
        draft.appName = target.name
        let quiet = Self.isQuiet(all)
        backend.finish(id, timeout: 15 + seconds * 0.3) { [weak self] result in
            guard let self, id == self.session else { return }
            switch result {
            case let .success(r):
                self.deliver(r, draft: draft, quiet: quiet)
            case let .failure(error):
                Log.write("разбор на ходу не удался: \(error.localizedDescription) - распознаю целиком")
                self.fallback(all, draft: draft)
            }
        }
    }

    private func fallback(_ audio: [Float], draft: Entry) {
        let id = backend.newID()
        session = id
        backend.transcribe(id, audio, lang: recognitionLang(for: draft.appID), timeout: 20 + draft.seconds * 0.5) { [weak self] result in
            guard let self, id == self.session else { return }
            switch result {
            case let .success(r):
                self.deliver(r, draft: draft, quiet: Self.isQuiet(audio))
            case let .failure(error):
                Log.write("распознавание не удалось: \(error.localizedDescription) - запись сохранена до перезапуска")
                self.orphan = (audio, draft)
                self.flash(.failed("Распознавание перезапускается"), hideAfter: 3)
            }
        }
    }

    private func recoverOrphan() {
        guard let (audio, draft) = orphan else { return }
        // Не трогаем буфер и историю посреди активной диктовки:
        // рестарт бэкенда мог совпасть с новой записью.
        guard case .idle = state.phase else { return }
        orphan = nil
        backend.transcribe(backend.newID(), audio, lang: recognitionLang(for: draft.appID),
                           timeout: 30 + draft.seconds) { [weak self] result in
            guard let self else { return }
            var entry = draft
            if case let .success(r) = result {
                self.apply(r.text, to: &entry, conf: r.conf)
                entry.lang = r.lang
            }
            entry.words = Entry.count(entry.text)
            entry.failed = entry.text.isEmpty
            self.state.add(entry)
            // Вставлять не будем: фокус за это время мог уйти куда угодно.
            guard !entry.failed else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(entry.text, forType: .string)
            self.flash(.copied("Диктовка восстановлена. Нажмите ⌘V"), hideAfter: 3)
        }
    }

    /// Тишина ли в записи: самое громкое окно в 0,1 с тише -40 дБ. Речь,
    /// даже вполголоса и с режимом шёпота, громче в разы; тише - шум
    /// микрофона, нажали и промолчали.
    static func isQuiet(_ samples: [Float]) -> Bool {
        let win = Int(Recorder.sampleRate / 10)
        guard win > 0, !samples.isEmpty else { return true }
        var loudest: Float = 0
        var i = 0
        while i < samples.count {
            let end = min(samples.count, i + win)
            var sum: Float = 0
            for k in i..<end { sum += samples[k] * samples[k] }
            loudest = max(loudest, (sum / Float(end - i)).squareRoot())
            i = end
        }
        return loudest < 0.01
    }

    private func deliver(_ r: Backend.Result, draft: Entry, quiet: Bool = false) {
        // Счётчик перезапусков - после настоящей работы, а не на «модель
        // загружена»: процесс, падающий позже загрузки, иначе крутился бы вечно.
        restarts = 0
        // Подписи по единицам, урок из TREE.md: «звук/на_ходу/хвост» - секунды
        // записи, «ожидание» - секунды работы после отпускания. Не путать.
        Log.write(String(format: "диктовка: звук=%.1fс на_ходу=%.1fс хвост=%.1fс заранее=%@ | ожидание=%.2fс язык=%@",
                         draft.seconds, r.streamedSec, r.tailSec, r.specHit ? "да" : "нет", r.wait, r.lang))
        var entry = draft
        apply(r.text, to: &entry, conf: r.conf, context: context.terms)
        entry.lang = r.lang
        let text = entry.text
        LiveWords.shared.update(final: text, interim: "")
        if let raw = entry.raw {
            Log.write("чистка: \(Entry.count(raw)) → \(entry.words) слов")
        }
        guard !text.isEmpty else {
            // Распознавание отработало, слов нет, и в записи тихо - нажали и
            // промолчали. Такой записи в истории не место: её звук уберётся
            // при следующем запуске (AudioStore.purge).
            if quiet {
                Log.write("диктовка: тишина - в историю не пишу")
                flash(.failed("Тишина — ничего не записано"), hideAfter: 1.5)
                return
            }
            // Голос был, а слов нет - запись в истории: её можно перераспознать.
            if entry.audio != nil { state.add(entry) }
            flash(.failed(entry.audio != nil ? "Речь не распознана. Запись в истории" : "Речь не распознана"))
            return
        }
        if !state.tutorialPractice && !miniSession {
            if enabled("voiceCommands"), let cmd = VoiceIntent.parse(r.text) {
                execute(cmd)
                return
            }
            if let job = LocalWriting.Job(rawValue: prefs.string(forKey: "writingMode") ?? ""),
               [.clean, .english, .russian].contains(job), state.style(for: entry.appID) != .code {
                let id = session
                let original = entry
                let focus = FocusedText.read()
                MediaPause.end()
                LocalWriting.run(job, text) { [weak self] result in
                    guard let self, id == self.session, self.state.phase == .processing else { return }
                    switch result {
                    case .failure(let error):
                        self.state.add(original)
                        self.flash(.failed(error.localizedDescription), hideAfter: 5)
                    case .success(let output):
                        var updated = original
                        updated.raw = original.raw ?? original.text
                        updated.text = output
                        updated.words = Entry.count(output)
                        updated.uncertain = nil
                        if job == .english { updated.lang = "en" }
                        if job == .russian { updated.lang = "ru" }
                        let same = self.sameTarget && (focus?.unchanged ?? true)
                        self.commit(updated, mayInsert: same, learn: false)
                    }
                }
                return
            }
        }
        commit(entry, mayInsert: true, learn: true)
    }

    private func commit(_ entry: Entry, mayInsert: Bool, learn: Bool) {
        let text = entry.text
        state.add(entry)
        if miniSession {
            MiniEditor.shared.append(text)
            flash(.done("Добавлено в редактор"))
            return
        }
        // Проба в обучении: текст показывает само окно обучения, вставлять некуда.
        guard !state.tutorialPractice else {
            flash(.done("\(wordsLabel(entry.words))"), hideAfter: 1)
            return
        }
        guard state.insertAutomatically && mayInsert else {
            flash(.done("\(wordsLabel(entry.words)) в истории"), hideAfter: 1.5)
            return
        }
        insert(text, words: wordsLabel(entry.words), style: state.style(for: entry.appID), learn: learn)
    }

    /// «Вставить» из истории: прячем окно - фокус возвращается туда, где
    /// человек был, - и вставляем туда.
    func paste(_ entry: Entry) {
        NSApp.hide(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            // Вставляем туда, где сейчас курсор, - стиль того приложения.
            let style = self.state.style(for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
            self.insert(entry.text, words: wordsLabel(entry.words), style: style, learn: false)
        }
    }

    /// Перераспознать сохранённую запись - текущим языком из настроек.
    func rerecognize(_ entry: Entry) {
        guard let name = entry.audio, !state.rerecognizing.contains(entry.id) else { return }
        state.rerecognizing.insert(entry.id)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let samples = AudioStore.load(name)
            DispatchQueue.main.async {
                guard let self else { return }
                guard let samples, !samples.isEmpty else {
                    self.state.rerecognizing.remove(entry.id)
                    self.state.note(entry.id, "Записи нет")
                    Log.write("перераспознать: нет файла \(name)")
                    return
                }
                self.backend.transcribe(self.backend.newID(), samples, lang: self.recognitionLang(for: entry.appID),
                                        timeout: 30 + entry.seconds) { result in
                    self.state.rerecognizing.remove(entry.id)
                    guard case let .success(r) = result else {
                        self.state.note(entry.id, "Не вышло — ещё раз")
                        Log.write("перераспознать: ошибка распознавания")
                        return
                    }
                    var e = entry
                    self.apply(r.text, to: &e, conf: r.conf)
                    // Пусто - текст не затираем: в записи просто тишина.
                    guard !e.text.isEmpty else {
                        // Нераспознанная и снова пусто - в ней тишина: из
                        // истории прочь. Распознанную не трогаем.
                        if entry.failed {
                            withMotion(Motion.moderate) { self.state.delete([entry.id], undo: nil) }
                            Log.write("перераспознано: тишина - убрано из истории")
                        } else {
                            self.state.note(entry.id, "В записи тишина")
                        }
                        return
                    }
                    e.lang = r.lang
                    e.silent = nil
                    let same = e.text == entry.text
                    withMotion(Motion.moderate) { self.state.update(e) }
                    self.state.note(entry.id, same ? "Без изменений" : "Распознано заново")
                    Log.write("перераспознано: \(e.words) слов, \(r.lang)")
                }
            }
        }
    }

    /// Живая расшифровка по словам - уже почищенная. Точку в конце не
    /// дописываем: фраза ещё идёт.
    private func pushLive(final: String, interim: String) {
        var o = state.cleanup(for: state.style(for: target.id))
        o.trailingPeriod = false
        // Окончательное меняется раз в несколько секунд, черновик - несколько
        // раз в секунду. Чистить весь растущий текст на каждый черновик -
        // лишняя работа главного потока на длинной диктовке.
        let f: String
        if final == liveFinal.raw {
            f = liveFinal.clean
        } else {
            f = final.isEmpty ? "" : TextCleaner.clean(final, o)
            liveFinal = (final, f)
        }
        var t = o
        let ended = f.isEmpty || f.hasSuffix(".") || f.hasSuffix("?") || f.hasSuffix("!")
        t.capitalize = o.capitalize && ended
        let i = interim.isEmpty ? "" : TextCleaner.clean(interim, t)
        LiveWords.shared.update(final: f, interim: i)
    }

    /// Распознанный текст - в диктовку: чистка по настройкам, исходный
    /// сохраняется, только если чистка что-то поменяла.
    private func apply(_ recognized: String, to entry: inout Entry,
                       conf: [WordConfidence] = [], context: [String] = []) {
        let raw = recognized.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = state.process(raw, style: state.style(for: entry.appID), conf: conf, context: context)
        entry.uncertain = conf.filter { $0.value < -0.42 && $0.word.count > 1 }.map(\.word)
        entry.text = clean
        entry.raw = clean == raw ? nil : raw
        entry.words = Entry.count(clean)
        entry.failed = clean.isEmpty
    }

    func play(_ entry: Entry) {
        if state.playing == entry.id {
            player.stop()
            state.playing = nil
            return
        }
        guard let name = entry.audio, AudioStore.exists(name) else { return }
        state.playing = player.play(AudioStore.url(name)) ? entry.id : nil
    }

    private func insert(_ text: String, words: String, style: TextStyle, learn: Bool) {
        // Пробел в конце - old/ append_space: следующая диктовка не прилипнет.
        // В коде - без него.
        let spaced = state.addSpace && style.addsSpace ? text + " " : text
        Inserter.insert(spaced, keep: state.keepInClipboard) { outcome in
            Log.write(outcome == .pasted ? "вставка: ⌘V" : "вставка: в буфер - нет права «Универсальный доступ»")
            self.state.refreshPermissions()
            switch outcome {
            case .pasted:
                // Поправит человек слово прямо в поле - запомним.
                if learn && self.state.learnFromEdits { self.watcher.watch(inserted: text) }
                self.flash(.done("\(words) вставлено"), hideAfter: 1.2)
            case .copied where !self.trustPromptShown:
                // Системный запрос при запуске легко закрыть не глядя. Здесь
                // человек как раз ждал вставку - самое время показать, где
                // включить. Один раз за сеанс.
                self.trustPromptShown = true
                Inserter.requestTrust()
                Inserter.openAccessibilitySettings()
                self.flash(.copied("Включите «Универсальный доступ»"), hideAfter: 5)
            case .copied:
                self.flash(.copied("Текст скопирован. Нажмите ⌘V"), hideAfter: 2.5)
            }
        }
    }

    // MARK: - плашка

    private func flash(_ phase: Phase, hideAfter: Double = 2) {
        // Идёт запись - её плашка важнее любого сообщения.
        if case .recording = state.phase { return }
        // Каждая диктовка кончается сообщением - тут и возвращаем звук.
        MediaPause.end()
        hideWork?.cancel()
        state.phase = phase
        if state.showPill { pill.present() }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if case .recording = self.state.phase { return }
            self.state.phase = .idle
            self.pill.dismiss()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + hideAfter, execute: work)
    }
}

/// Звуки начала и конца записи: загружаются один раз, а не на каждой диктовке.
private enum Sounds {
    static let start = tone([587.33, 880, 1174.66])
    static let stop = tone([880, 659.25, 440])
    private static func tone(_ notes: [Double]) -> NSSound? {
        var data = Transcriptions.wavHeader(bytes: 8000)
        for i in 0..<4000 {
            var x = 0.0
            for (index, note) in notes.enumerated() {
                let t = Double(i) / 16000 - Double(index) * 0.037
                if t > 0 {
                    x += sin(2 * .pi * note * t) * exp(-32 * t) * min(1, 220 * t)
                }
            }
            var sample = Int16(x * 4200).littleEndian
            data.append(Data(bytes: &sample, count: 2))
        }
        return NSSound(data: data)
    }
}

/// Прослушать запись из истории. NSSound хватает: WAV свой, короткий путь.
final class Player: NSObject, NSSoundDelegate {
    private var sound: NSSound?
    var onEnd: (() -> Void)?

    func play(_ url: URL) -> Bool {
        stop()
        guard let s = NSSound(contentsOf: url, byReference: true) else { return false }
        s.delegate = self
        sound = s
        return s.play()
    }

    func stop() {
        sound?.stop()
        sound = nil
    }

    func sound(_ sound: NSSound, didFinishPlaying flag: Bool) {
        self.sound = nil
        DispatchQueue.main.async { self.onEnd?() }
    }
}

private extension Controller {
    var sameTarget: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == sourcePID }

    func execute(_ intent: VoiceIntent) {
        MediaPause.end()
        guard sameTarget, let field = FocusedText.read(), field.pid == sourcePID else {
            flash(.failed("Нужно доступное текстовое поле в исходном окне"))
            return
        }
        switch intent {
        case .paragraph, .list:
            let text = intent == .paragraph ? "\n\n" : "\n• "
            flash(field.replace(text) ? .done("Вставлено") : .failed("Это поле не поддерживает замену"))
        case .edit(let job):
            guard !field.selection.isEmpty else { flash(.failed("Сначала выделите текст")); return }
            let id = session
            LocalWriting.run(job, field.selection) { [weak self] result in
                guard let self, self.session == id, self.state.phase == .processing else { return }
                switch result {
                case .failure(let error): self.flash(.failed(error.localizedDescription), hideAfter: 5)
                case .success(let text):
                    if self.sameTarget && field.replace(text) { self.flash(.done("Готово")) }
                    else {
                        self.flash(.failed("Поле изменилось. Результат в мини-редакторе"), hideAfter: 4)
                        MiniEditor.shared.show(self.state, text: text)
                    }
                }
            }
        case .removeSentence, .send:
            let alert = NSAlert()
            let send = intent == .send
            alert.messageText = send ? "Отправить текст в приложении «\(target.name ?? "текущее окно")»?" : "Удалить последнее предложение перед курсором?"
            alert.informativeText = send ? "FlowLocal нажмёт Return в исходном поле." : "Это изменит текст в исходном поле."
            alert.addButton(withTitle: "Отмена")
            alert.addButton(withTitle: send ? "Отправить" : "Удалить")
            let original = NSRunningApplication(processIdentifier: field.pid)
            NSApp.activate(ignoringOtherApps: true)
            let ok = alert.runModal() == .alertSecondButtonReturn
            original?.activate()
            guard ok else { cancelProcessing(); return }
            let id = session
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.session == id else { return }
                guard self.sameTarget, field.unchanged else { self.flash(.failed("Поле изменилось")); return }
                if send {
                    for down in [true, false] {
                        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Return), keyDown: down)
                        event?.flags = []
                        event?.postToPid(field.pid)
                    }
                    self.flash(.done("Нажата клавиша Return"))
                } else {
                    self.flash(field.removeSentence() ? .done("Предложение удалено") : .failed("Поставьте курсор после предложения"))
                }
            }
        }
    }
}
