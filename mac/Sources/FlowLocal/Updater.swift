import AppKit
import Foundation

// Обновление из GitHub Releases: раз в сутки (и по кнопке) смотрим последний
// релиз kandoapps/flowlocal, и если версия новее - предлагаем обновиться.
// «Обновить» скачивает FlowLocal-<версия>.dmg, монтирует его, кладёт новое
// приложение на место нынешнего и перезапускает.
//
// Без Sparkle: тот же результат без чужого фреймворка, ключей подписи и
// appcast - источник правды и так GitHub Releases. Приложение подписано тем
// же постоянным сертификатом («FlowLocal Dev»), поэтому «Универсальный
// доступ» после обновления не слетает.
//
// Из сети уходит только обычный запрос к api.github.com - без данных о
// человеке. Выключается в «Настройки → Система».
final class Updater: ObservableObject {
    static let shared = Updater()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, notes: String)
        case downloading(Double?)
        case installing
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published var automatic: Bool {
        didSet { UserDefaults.standard.set(automatic, forKey: "autoUpdateCheck") }
    }
    @Published private(set) var lastCheck: Date?

    static let repo = "kandoapps/flowlocal"
    private var asset: URL?
    private var timer: Timer?
    private var download: URLSessionDownloadTask?
    private var progressObservation: NSKeyValueObservation?

    private init() {
        automatic = UserDefaults.standard.object(forKey: "autoUpdateCheck") as? Bool ?? true
        lastCheck = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date
    }

    /// Проверка по расписанию: при запуске (если с прошлой прошли сутки) и
    /// потом раз в 6 часов спросить, не пора ли.
    func startSchedule() {
        // Сборка из исходников (build.sh run) - не из релиза: не предлагаем.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.checkIfDue() }
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.checkIfDue() }
        t.tolerance = 600
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func checkIfDue() {
        guard automatic else { return }
        if let last = lastCheck, Date().timeIntervalSince(last) < 23 * 3600 { return }
        check(silent: true)
    }

    func check(silent: Bool = false) {
        switch state {
        case .checking, .downloading, .installing: return
        default: break
        }
        if !silent { state = .checking }
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("FlowLocal/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async { self?.handle(data, response, error, silent: silent) }
        }.resume()
    }

    private func handle(_ data: Data?, _ response: URLResponse?, _ error: Error?, silent: Bool) {
        lastCheck = Date()
        UserDefaults.standard.set(lastCheck, forKey: "lastUpdateCheck")
        guard let data, (response as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String else {
            Log.write("обновление: проверка не удалась \(error?.localizedDescription ?? "")")
            state = silent ? .idle : .failed("Не удалось связаться с GitHub")
            return
        }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let assets = obj["assets"] as? [[String: Any]] ?? []
        let dmg = assets.first { ($0["name"] as? String)?.hasSuffix(".dmg") == true }
        asset = (dmg?["browser_download_url"] as? String).flatMap(URL.init(string:))
        guard Self.isNewer(version, than: AppInfo.version), asset != nil else {
            state = silent ? .idle : .upToDate
            return
        }
        let notes = (obj["name"] as? String) ?? "FlowLocal \(version)"
        Log.write("обновление: доступна версия \(version)")
        state = .available(version: version, notes: notes)
    }

    /// «3.10» новее «3.9»: сравнение по числам, а не строкам.
    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Можно ли заменить приложение на месте: папка доступна на запись.
    var canInstallInPlace: Bool {
        let dir = Bundle.main.bundleURL.deletingLastPathComponent()
        return FileManager.default.isWritableFile(atPath: dir.path)
    }

    func install() {
        guard case .available = state, let asset else { return }
        guard canInstallInPlace else {
            NSWorkspace.shared.open(URL(string: "https://github.com/\(Self.repo)/releases/latest")!)
            return
        }
        state = .downloading(nil)
        let task = URLSession.shared.downloadTask(with: asset) { [weak self] tmp, response, error in
            guard let self else { return }
            guard let tmp, error == nil, (response as? HTTPURLResponse)?.statusCode == 200 else {
                DispatchQueue.main.async { self.state = .failed("Не скачалось: \(error?.localizedDescription ?? "ошибка сети")") }
                return
            }
            // Файл загрузки удаляется после возврата из обработчика - забираем.
            let dmg = FileManager.default.temporaryDirectory.appendingPathComponent("FlowLocal-update.dmg")
            try? FileManager.default.removeItem(at: dmg)
            do {
                try FileManager.default.moveItem(at: tmp, to: dmg)
            } catch {
                DispatchQueue.main.async { self.state = .failed("Не сохранилось: \(error.localizedDescription)") }
                return
            }
            DispatchQueue.main.async { self.apply(dmg) }
        }
        progressObservation = task.progress.observe(\.fractionCompleted) { [weak self] p, _ in
            DispatchQueue.main.async {
                if case .downloading = self?.state { self?.state = .downloading(p.fractionCompleted) }
            }
        }
        download = task
        task.resume()
    }

    /// Смонтировать, проверить и подменить приложение скриптом, который
    /// дождётся нашего выхода: работающий бинарник себя не перезапишет.
    private func apply(_ dmg: URL) {
        state = .installing
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let mount = FileManager.default.temporaryDirectory.appendingPathComponent("flowlocal-update-mnt")
            try? FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
            let attach = Self.run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen",
                                                       "-mountpoint", mount.path])
            let newApp = mount.appendingPathComponent("FlowLocal.app")
            guard attach == 0, FileManager.default.fileExists(atPath: newApp.path) else {
                _ = Self.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
                DispatchQueue.main.async { self.state = .failed("Образ не открылся") }
                return
            }
            // Подпись нового приложения цела - иначе не ставим.
            guard Self.run("/usr/bin/codesign", ["--verify", "--deep", newApp.path]) == 0 else {
                _ = Self.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
                DispatchQueue.main.async { self.state = .failed("Подпись обновления не сошлась") }
                return
            }
            let staged = FileManager.default.temporaryDirectory.appendingPathComponent("FlowLocal-staged.app")
            try? FileManager.default.removeItem(at: staged)
            let copied = Self.run("/usr/bin/ditto", [newApp.path, staged.path])
            _ = Self.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
            try? FileManager.default.removeItem(at: dmg)
            guard copied == 0 else {
                DispatchQueue.main.async { self.state = .failed("Не скопировалось") }
                return
            }
            _ = Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staged.path])
            DispatchQueue.main.async { self.relaunch(with: staged) }
        }
    }

    private func relaunch(with staged: URL) {
        let target = Bundle.main.bundleURL.path
        let pid = ProcessInfo.processInfo.processIdentifier
        // Ждём выхода, меняем папку целиком (старая - в корзину через
        // временное имя, чтобы при сбое было что вернуть), запускаем.
        // Пути - только приложения FlowLocal: пустой или чужой путь - выход,
        // ничего не трогаем.
        guard target.hasSuffix("/FlowLocal.app"), staged.path.hasSuffix(".app") else {
            state = .failed("Не та папка приложения: \(target)")
            return
        }
        let script = """
        case "$TARGET" in */FlowLocal.app) ;; *) exit 1 ;; esac
        [ -d "$STAGED" ] || exit 1
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        OLD="$TARGET.old-$$"
        mv "$TARGET" "$OLD" || exit 1
        if mv "$STAGED" "$TARGET"; then rm -rf "$OLD"; else mv "$OLD" "$TARGET"; fi
        open "$TARGET"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        p.environment = ["TARGET": target, "STAGED": staged.path, "PATH": "/usr/bin:/bin"]
        do {
            try p.run()
        } catch {
            state = .failed("Не запустилась установка: \(error.localizedDescription)")
            return
        }
        Log.write("обновление: ставлю и перезапускаюсь")
        NSApp.terminate(nil)
    }

    @discardableResult
    private static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
