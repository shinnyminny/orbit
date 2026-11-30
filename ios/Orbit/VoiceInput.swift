import Speech
import AVFoundation
import MediaPlayer
import UIKit

// Tap-to-talk speech recognition: Apple Speech in English (India) and Hindi at once.
final class VoiceInput: ObservableObject {
    @Published var listening = false
    @Published var transcript = ""
    @Published var status = ""
    var onFinal: ((String) -> Void)?
    var onListening: ((Bool) -> Void)?

    private let engine = AVAudioEngine()

    init() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVAudioApplication.requestRecordPermission { ok in if ok { DispatchQueue.main.async { self.startMic() } } }
        // AirPods stem press = play/pause, delivered to the app that is playing audio. Use it as the talk button.
        let cc = MPRemoteCommandCenter.shared()
        for cmd in [cc.togglePlayPauseCommand, cc.playCommand, cc.pauseCommand] {
            cmd.isEnabled = true
            cmd.addTarget { [weak self] e in
                print("ORBIT remote command: \(e.command)")
                DispatchQueue.main.async { self?.toggle() }
                return .success
            }
        }
        DispatchQueue.main.async { UIApplication.shared.beginReceivingRemoteControlEvents() }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: "Orbit", MPMediaItemPropertyArtist: "Squeeze AirPods to talk",
            MPNowPlayingInfoPropertyPlaybackRate: 1.0, MPMediaItemPropertyPlaybackDuration: 3600, MPNowPlayingInfoPropertyElapsedPlaybackTime: 0,
        ]
        print("ORBIT remote commands registered")
    }

    func toggle() { print("ORBIT toggle, listening was \(listening)"); listening ? stop() : start() }

    /// iOS refuses to turn the mic ON from the background ('!rec'), so the mic runs from the moment Orbit is opened
    /// and a stem press only decides whether the audio goes to the recognizers.
    func startMic() {
        guard !engine.isRunning, AVAudioApplication.shared.recordPermission == .granted else { return }
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        // ponytail: `requests` is read on the audio thread without a lock; a dropped buffer at start/stop is harmless.
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { [weak self] buf, _ in
            self?.requests.forEach { $0.append(buf) }
        }
        engine.prepare()
        do { try engine.start(); print("ORBIT mic running") }
        catch { status = "Mic error: \(error.localizedDescription)"; print("ORBIT \(status)") }
    }

    // Two listeners on the same audio: English (India) and Hindi. We keep whichever iOS is surer of.
    private struct Pass { var text = ""; var confidence: Float = 0; var done = false }
    private let recognizers: [String: SFSpeechRecognizer] = [
        "en": SFSpeechRecognizer(locale: Locale(identifier: "en-IN")),
        "hi": SFSpeechRecognizer(locale: Locale(identifier: "hi-IN")),
    ].compactMapValues { $0 }
    private var requests: [SFSpeechAudioBufferRecognitionRequest] = []
    private var tasks: [SFSpeechRecognitionTask] = []
    private var passes: [String: Pass] = [:]
    private var finishing = false

    func start() {
        guard !listening, !finishing else { return }
        let ready = recognizers.filter { $0.value.isAvailable }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized, !ready.isEmpty else {
            status = "Allow Speech Recognition and Microphone in Settings → Orbit"; print("ORBIT start blocked: \(status)"); return
        }
        startMic()
        guard engine.isRunning else { status = "Open Orbit once so the mic can start"; return }
        transcript = ""; status = ""; listening = true
        onListening?(true)
        passes = [:]
        var reqs: [SFSpeechAudioBufferRecognitionRequest] = []
        for (key, rec) in ready {
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            passes[key] = Pass()
            tasks.append(rec.recognitionTask(with: req) { [weak self] r, err in
                DispatchQueue.main.async { self?.update(key, r, err) }
            })
            reqs.append(req)
        }
        requests = reqs
    }

    private func update(_ key: String, _ r: SFSpeechRecognitionResult?, _ err: Error?) {
        var p = passes[key] ?? Pass()
        if let r {
            p.text = r.bestTranscription.formattedString
            if r.isFinal {
                let segs = r.bestTranscription.segments
                p.confidence = segs.isEmpty ? 0 : segs.map(\.confidence).reduce(0, +) / Float(segs.count)
                p.done = true
            }
        }
        if err != nil { p.done = true }
        passes[key] = p
        if listening { transcript = (passes["en"]?.text).flatMap { $0.isEmpty ? nil : $0 } ?? passes["hi"]?.text ?? "" }
        if finishing, passes.values.allSatisfy(\.done) { finish() }
    }

    func stop() {
        guard listening else { return }
        listening = false
        onListening?(false)
        let reqs = requests
        requests = []
        reqs.forEach { $0.endAudio() }
        finishing = true
        // ponytail: wait at most 1.5 s for both final results; enough for short commands.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.finish() }
    }

    private func finish() {
        guard finishing else { return }
        finishing = false
        tasks.forEach { $0.cancel() }
        tasks = []
        let text = Self.pick(en: passes["en"]?.text ?? "", enConf: passes["en"]?.confidence ?? 0,
                             hi: passes["hi"]?.text ?? "", hiConf: passes["hi"]?.confidence ?? 0)
        print("ORBIT en='\(passes["en"]?.text ?? "")' (\(passes["en"]?.confidence ?? 0)) hi='\(passes["hi"]?.text ?? "")' (\(passes["hi"]?.confidence ?? 0)) -> '\(text)'")
        transcript = text
        onFinal?(text)
    }

    /// English unless you spoke Hindi: Hindi wins when the English transcript is clearly Hindi words in Roman letters,
    /// or when the Hindi transcript is in Hindi script and iOS is at least as sure of it.
    static func pick(en: String, enConf: Float, hi: String, hiConf: Float) -> String {
        if en.isEmpty { return hi }
        let hiOK = !hi.isEmpty && SpatialEngine.language(of: hi) == .hindi
        if hiOK && (SpatialEngine.soundsHindi(en) || hiConf >= enConf) { return hi }
        return en
    }
}
