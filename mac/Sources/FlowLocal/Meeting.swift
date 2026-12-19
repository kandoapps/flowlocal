import ScreenCaptureKit
import AVFoundation
import SwiftUI

private func meetingError(_ message: String) -> NSError {
    NSError(domain: "FlowLocal.Meeting", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

// Both outputs arrive on the same queue. Keep each on its own 16 kHz timeline.
@available(macOS 15, *)
final class MeetingCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue = DispatchQueue(label: "flow.meeting")
    private let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
    private var converters = [Int: AVAudioConverter]()
    private var tracks = [[Int16](), [Int16]()]
    private var epoch: Double?
    private var failed = false
    var onError: ((Error) -> Void)?

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.onError?(error) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !failed, sample.isValid, sample.numSamples > 0,
              let desc = sample.formatDescription else { return }
        let source = AVAudioFormat(cmAudioFormatDescription: desc)
        guard let pcm = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(sample.numSamples)) else { return }
        let channel = type == .microphone ? 0 : 1
        pcm.frameLength = pcm.frameCapacity
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(sample.numSamples), into: pcm.mutableAudioBufferList) == noErr else { return }
        if converters[channel]?.inputFormat != source {
            converters[channel] = AVAudioConverter(from: source, to: format)
        }
        let capacity = AVAudioFrameCount(Double(sample.numSamples) * 16000 / source.sampleRate + 128)
        guard let converter = converters[channel], let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            status.pointee = fed ? .noDataNow : .haveData
            if fed { return nil }
            fed = true
            return pcm
        }
        guard error == nil, let data = out.floatChannelData?[0] else { return }
        let time = sample.presentationTimeStamp.seconds
        if time.isFinite && epoch == nil { epoch = time }
        let delta = time - (epoch ?? time)
        let count = tracks[channel].count
        if delta.isFinite && delta > 0 && delta < 7200 {
            let gap = Int(delta * 16000) - count
            if gap > 320 { tracks[channel].append(contentsOf: repeatElement(0, count: gap)) }
        }
        for i in 0..<Int(out.frameLength) {
            tracks[channel].append(Int16(max(-1, min(1, data[i])) * 32767))
        }
        if tracks[channel].count >= 7200 * 16000 {
            failed = true
            DispatchQueue.main.async { self.onError?(meetingError("Достигнут предел записи в два часа.")) }
        }
    }

    func save() throws -> (URL, Double) {
        let length = max(tracks[0].count, tracks[1].count)
        guard length > 0 else { throw meetingError("Нет звука. Проверьте разрешения микрофона и записи системного аудио.") }
        let dir = Paths.support.appendingPathComponent("Meetings")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = dir.appendingPathComponent("Встреча " + ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-") + ".wav")
        try Transcriptions.wavHeader(bytes: length * 4, channels: 2).write(to: url, options: .withoutOverwriting)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        for start in stride(from: 0, to: length, by: 16000) {
            var block = [Int16]()
            block.reserveCapacity(32000)
            for i in start..<min(start + 16000, length) {
                for ch in 0...1 { block.append(i < tracks[ch].count ? tracks[ch][i] : 0) }
            }
            try block.withUnsafeBytes { try file.write(contentsOf: Data($0)) }
        }
        return (url, Double(length) / 16000)
    }
}

@available(macOS 15, *)
@MainActor final class Meeting: ObservableObject {
    static let shared = Meeting()
    @Published var started: Date?
    @Published var busy = false
    @Published var message = ""
    private var stream: SCStream?
    private var capture: MeetingCapture?

    func start() {
        guard !busy, started == nil else { return }
        busy = true
        message = ""
        Task {
            defer { busy = false }
            do {
                guard await AVCaptureDevice.requestAccess(for: .audio) else { throw meetingError("Разрешите доступ к микрофону.") }
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first else { throw meetingError("Нет доступного дисплея.") }
                let config = SCStreamConfiguration()
                config.width = 2
                config.height = 2
                config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
                config.capturesAudio = true
                config.excludesCurrentProcessAudio = true
                config.captureMicrophone = true
                config.channelCount = 1
                config.sampleRate = 48000
                let sink = MeetingCapture()
                let source = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: config, delegate: sink)
                try source.addStreamOutput(sink, type: .audio, sampleHandlerQueue: sink.queue)
                try source.addStreamOutput(sink, type: .microphone, sampleHandlerQueue: sink.queue)
                sink.onError = { [weak self] error in self?.stop(error) }
                try await source.startCapture()
                stream = source
                capture = sink
                started = Date()
            } catch { message = error.localizedDescription }
        }
    }

    func stop(_ failure: Error? = nil) {
        guard !busy, let stream, let capture else { return }
        busy = true
        Task {
            try? await stream.stopCapture()
            capture.onError = nil
            capture.queue.async {
                let result = Result { try capture.save() }
                DispatchQueue.main.async {
                    self.stream = nil
                    self.capture = nil
                    self.started = nil
                    self.busy = false
                    switch result {
                    case .success(let pair):
                        Transcriptions.shared.addMeeting(pair.0, duration: pair.1)
                        self.message = failure?.localizedDescription ?? "Запись сохранена на Маке."
                    case .failure(let error): self.message = error.localizedDescription
                    }
                }
            }
        }
    }
}

@available(macOS 15, *)
struct MeetingControls: View {
    @ObservedObject var meeting = Meeting.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Встреча", systemImage: "person.2.wave.2").nlDisplay(22)
                if let date = meeting.started { Text(date, style: .timer).monospacedDigit().foregroundStyle(NL.textDanger) }
                Spacer()
                if meeting.busy { ProgressView().controlSize(.small) }
                Button(meeting.started == nil ? "Записать встречу" : "Остановить") {
                    if meeting.started == nil { meeting.start() } else { meeting.stop() }
                }.nlButton(.primary, .sm).disabled(meeting.busy)
            }
            Text("Микрофон и звук всех приложений · до 2 часов. Получите согласие участников. WAV остаётся на Маке после удаления текста.")
                .nlType(.bodySm).foregroundStyle(NL.textSecondary).fixedSize(horizontal: false, vertical: true)
            if !meeting.message.isEmpty { Text(meeting.message).nlType(.bodySm) }
            Button("Показать записи в Finder") {
                let dir = Paths.support.appendingPathComponent("Meetings")
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                NSWorkspace.shared.open(dir)
            }.buttonStyle(.plain).foregroundStyle(NL.textInfo)
        }.nlCard(padding: 18)
    }
}

@available(macOS 15, *)
struct MeetingIndicator: View {
    @ObservedObject var meeting = Meeting.shared
    var body: some View {
        if meeting.started != nil { Circle().fill(NL.textDanger).frame(width: 9, height: 9).help("Идёт запись встречи") }
    }
}
