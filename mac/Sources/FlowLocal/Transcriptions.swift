import AVFoundation
import AppKit

// Расшифровка файлов: аудио или видео любого формата, который понимает
// AVFoundation (m4a, mp3, wav, aiff, caf, mp4, mov…), - в текст с отметками
// времени. Звук приводится к wav 16 кГц моно во временной папке, бэкенд
// разбирает его кусками в паузах между диктовками (server.py, cmd "file").
//
// Готовые расшифровки хранятся в данных приложения (transcripts.json) - без
// звука, только текст и отметки: файл человек держит у себя сам.

struct Transcript: Codable, Identifiable, Equatable {
    struct Segment: Codable, Equatable {
        var start: Double
        var end: Double
        var text: String
        var speaker: Int?
        var display: String { speaker.map { "Собеседник \($0) · \(text)" } ?? text }
    }

    enum Status: Codable, Equatable {
        case converting
        case queued
        case running
        case done
        case failed(String)
    }

    var id = UUID()
    var name: String
    var date = Date()
    var duration: Double = 0
    var done: Double = 0
    var segments: [Segment] = []
    var text = ""
    var lang = "ru"
    var status: Status = .converting
    /// Секунды работы - для подписи «за 1 мин 12 с».
    var spent: Double = 0
    var notes: String?
    var meeting: Bool?

    var progress: Double { duration > 0 ? min(1, done / duration) : 0 }
    var isActive: Bool {
        switch status {
        case .converting, .queued, .running: return true
        default: return false
        }
    }
}

final class Transcriptions: ObservableObject {
    static let shared = Transcriptions()

    @Published private(set) var items: [Transcript] = []
    /// Подключает Controller: тот же процесс распознавания, что у диктовки.
    weak var backend: Backend?

    /// Номер задания бэкенда → расшифровка.
    private var running: [Int: UUID] = [:]
    private var temp: [UUID: URL] = [:]
    private let saveQueue = DispatchQueue(label: "flowlocal.transcripts", qos: .utility)

    static let fileTypes = ["wav", "m4a", "mp3", "aac", "aif", "aiff", "caf", "flac", "mp4", "mov", "m4v", "3gp", "ogg", "opus", "webm"]

    private static var store: URL { Paths.support.appendingPathComponent("transcripts.json") }

    private init() {
        if let data = try? Data(contentsOf: Self.store),
           var saved = try? JSONDecoder().decode([Transcript].self, from: data) {
            // Прервались на выходе - честно помечаем.
            for i in saved.indices where saved[i].isActive {
                saved[i].status = .failed("Прервано: приложение закрылось")
            }
            items = saved
        }
    }

    // MARK: - добавить

    @Published var summarizing = Set<UUID>()
    @Published var noteErrors = [UUID: String]()

    func summarize(_ t: Transcript) {
        guard !t.text.isEmpty, summarizing.insert(t.id).inserted else { return }
        noteErrors[t.id] = nil
        LocalWriting.run(.notes, t.text) { [weak self] result in
            guard let self else { return }
            self.summarizing.remove(t.id)
            guard self.items.contains(where: { $0.id == t.id }) else { return }
            switch result {
            case .success(let notes):
                self.update(t.id) { $0.notes = notes }
                self.save()
            case .failure(let error): self.noteErrors[t.id] = error.localizedDescription
            }
        }
    }

    func addMeeting(_ url: URL, duration: Double) {
        var t = Transcript(name: url.lastPathComponent)
        t.meeting = true
        t.status = .queued
        t.duration = duration
        items.insert(t, at: 0)
        start(t.id, path: url, speakers: 0)
    }

    func add(_ urls: [URL]) {
        for url in urls { add(url) }
    }

    private func add(_ url: URL) {
        var t = Transcript(name: url.lastPathComponent)
        let id = t.id
        let speakers: Int? = UserDefaults.standard.bool(forKey: "splitSpeakers") ? 0 : nil
        t.status = .converting
        items.insert(t, at: 0)
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("flowlocal-\(id.uuidString).wav")
        temp[id] = out
        let access = url.startAccessingSecurityScopedResource()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try Self.convert(url, to: out) }
            if access { url.stopAccessingSecurityScopedResource() }
            DispatchQueue.main.async {
                guard let self, self.temp[id] != nil else { try? FileManager.default.removeItem(at: out); return }
                switch result {
                case let .success(seconds):
                    self.update(id) { $0.duration = seconds; $0.status = .queued }
                    self.start(id, path: out, speakers: speakers)
                case let .failure(error):
                    Log.write("расшифровка: \(url.lastPathComponent) не открылся: \(error.localizedDescription)")
                    self.update(id) { $0.status = .failed("Не открылся: \(error.localizedDescription)") }
                    self.cleanup(id)
                }
            }
        }
    }

    private func start(_ id: UUID, path: URL, speakers: Int?) {
        guard let backend else {
            update(id) { $0.status = .failed("Распознавание не запущено") }
            return
        }
        let job = backend.newID()
        running[job] = id
        backend.file(job, path: path.path, lang: "auto", speakers: speakers)
        Log.write("расшифровка: начата, \(Int(items.first { $0.id == id }?.duration ?? 0)) с звука")
    }

    // MARK: - события бэкенда

    func segment(job: Int, start: Double, end: Double, text: String, speaker: Int? = nil) {
        guard let id = running[job] else { return }
        update(id) {
            $0.status = .running
            $0.segments.append(.init(start: start, end: end, text: text, speaker: speaker))
        }
    }

    func progress(job: Int, done: Double, total: Double) {
        guard let id = running[job] else { return }
        update(id) {
            $0.status = .running
            $0.done = done
            if total > 0 { $0.duration = total }
        }
    }

    func finished(job: Int, text: String?, lang: String?, spent: Double, error: String?) {
        guard let id = running.removeValue(forKey: job) else { return }
        update(id) {
            if let error {
                $0.status = .failed(error)
            } else {
                $0.status = .done
                $0.text = text ?? $0.segments.map(\.text).joined(separator: " ")
                $0.lang = lang ?? "ru"
                $0.done = $0.duration
                $0.spent = spent
            }
        }
        if let error { Log.write("расшифровка: ошибка \(error)") } else { Log.write(String(format: "расшифровка: готово за %.1f с", spent)) }
        cleanup(id)
        save()
        if error == nil, let t = items.first(where: { $0.id == id }), t.meeting == true { summarize(t) }
    }

    /// Процесс распознавания перезапустился - начатые задания потеряны.
    func backendRestarted() {
        for (_, id) in running {
            update(id) { $0.status = .failed("Распознавание перезапустилось — добавьте файл ещё раз") }
            cleanup(id)
        }
        running.removeAll()
        save()
    }

    // MARK: - действия

    func cancel(_ id: UUID) {
        if let job = running.first(where: { $0.value == id })?.key {
            backend?.cancelFile(job)
            running[job] = nil
        }
        update(id) { $0.status = .failed("Остановлено") }
        cleanup(id)
        save()
    }

    func remove(_ id: UUID) {
        if items.first(where: { $0.id == id })?.isActive == true { cancel(id) }
        items.removeAll { $0.id == id }
        save()
    }

    private func update(_ id: UUID, _ change: (inout Transcript) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
    }

    private func cleanup(_ id: UUID) {
        if let url = temp.removeValue(forKey: id) { try? FileManager.default.removeItem(at: url) }
    }

    private func save() {
        let snapshot = items.filter { !$0.isActive }
        saveQueue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
            try? data.write(to: Self.store, options: .atomic)
        }
    }

    // MARK: - вывод

    /// Текст с отметками времени: «[01:12] …» по куску на абзац.
    static func timestamped(_ t: Transcript) -> String {
        t.segments.map { "[\(clock($0.start))] \($0.display)" }.joined(separator: "\n\n")
    }

    /// Субтитры SRT.
    static func srt(_ t: Transcript) -> String {
        t.segments.enumerated().map { i, s in
            "\(i + 1)\n\(srtTime(s.start)) --> \(srtTime(s.end))\n\(s.display)\n"
        }.joined(separator: "\n")
    }

    static func clock(_ sec: Double) -> String {
        let s = Int(sec.rounded(.down))
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }

    private static func srtTime(_ sec: Double) -> String {
        let ms = Int((sec * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }

    func export(_ t: Transcript, srt: Bool) {
        let panel = NSSavePanel()
        let base = (t.name as NSString).deletingPathExtension
        panel.nameFieldStringValue = base + (srt ? ".srt" : ".txt")
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let body = srt ? Self.srt(t) : Self.timestamped(t)
        do {
            try body.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            Log.write("расшифровка: не сохранилась: \(error.localizedDescription)")
        }
    }

    // MARK: - звук в wav 16 кГц

    /// Первая звуковая дорожка файла - в wav 16 кГц 16 бит моно. Возвращает
    /// длину в секундах. Пишется потоком: час звука не держится в памяти.
    static func convert(_ url: URL, to out: URL) throws -> Double {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first else {
            throw NSError(domain: "FlowLocal", code: 10, userInfo: [NSLocalizedDescriptionKey: "в файле нет звука"])
        }
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? NSError(domain: "FlowLocal", code: 11, userInfo: [NSLocalizedDescriptionKey: "формат не читается"])
        }
        FileManager.default.createFile(atPath: out.path, contents: nil)
        let h = try FileHandle(forWritingTo: out)
        defer { try? h.close() }
        try h.write(contentsOf: wavHeader(bytes: 0))
        var bytes = 0
        // Файл бэкенд читает сам, а не через трубу, поэтому предел трубы
        // (35 минут) тут не действует; свой - 6 часов.
        let limit = 6 * 3600 * 16000 * 2
        while let buf = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buf) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<CChar>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length,
                                              dataPointerOut: &ptr) == kCMBlockBufferNoErr, let ptr else { continue }
            let n = min(length, limit - bytes)
            if n <= 0 { break }
            try h.write(contentsOf: Data(bytes: ptr, count: n))
            bytes += n
        }
        if reader.status == .failed {
            throw reader.error ?? NSError(domain: "FlowLocal", code: 12, userInfo: [NSLocalizedDescriptionKey: "чтение оборвалось"])
        }
        guard bytes > 0 else {
            throw NSError(domain: "FlowLocal", code: 13, userInfo: [NSLocalizedDescriptionKey: "звук пустой"])
        }
        try h.seek(toOffset: 0)
        try h.write(contentsOf: wavHeader(bytes: bytes))
        return Double(bytes) / 2 / 16000
    }

    static func wavHeader(bytes: Int, channels: Int = 1) -> Data {
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(channels); u32(16000); u32(32000 * channels); u16(2 * channels); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        return d
    }
}
