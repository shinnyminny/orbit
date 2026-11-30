import Speech
import AVFoundation
import MediaPlayer
import UIKit

// Hold-to-talk speech recognition (on-device Apple Speech, en-IN).
final class VoiceInput: ObservableObject {
    @Published var listening = false
    @Published var transcript = ""
    @Published var status = ""
    var onFinal: ((String) -> Void)?
    var onListening: ((Bool) -> Void)?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-IN"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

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
    /// and a stem press only decides whether the audio goes to the recognizer.
    func startMic() {
        guard !engine.isRunning, AVAudioApplication.shared.recordPermission == .granted else { return }
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        // ponytail: `request` is read on the audio thread without a lock; a dropped buffer at start/stop is harmless.
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { [weak self] buf, _ in self?.request?.append(buf) }
        engine.prepare()
        do { try engine.start(); print("ORBIT mic running") }
        catch { status = "Mic error: \(error.localizedDescription)"; print("ORBIT \(status)") }
    }

    func start() {
        guard !listening else { return }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized, let recognizer, recognizer.isAvailable else {
            status = "Allow Speech Recognition and Microphone in Settings → Orbit"; print("ORBIT start blocked: \(status)"); return
        }
        startMic()
        guard engine.isRunning else { status = "Open Orbit once so the mic can start"; return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        transcript = ""; status = ""; listening = true
        onListening?(true)
        task = recognizer.recognitionTask(with: req) { [weak self] r, _ in
            guard let r else { return }
            DispatchQueue.main.async { self?.transcript = r.bestTranscription.formattedString }
        }
        request = req
    }

    func stop() {
        guard listening else { return }
        listening = false
        onListening?(false)
        let req = request
        request = nil
        req?.endAudio()
        // ponytail: wait 0.6 s for the last words instead of tracking isFinal; enough for short commands.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            self.task?.cancel()
            self.onFinal?(self.transcript)
        }
    }
}
