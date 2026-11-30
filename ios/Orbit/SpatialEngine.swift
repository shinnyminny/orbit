import AVFoundation
import CoreMotion

struct Agent: Identifiable {
    let id = UUID()
    let name: String
    let azimuth: Double          // degrees, 0 = front, -90 = left, 90 = right, 180 = back
    let elevation: Double        // degrees, 90 = above
    let language: String
    let pitch: Float
    let line: String
    var voice = "priya"        // Sarvam speaker
    var role = ""
    var systemPrompt = ""
    var direction = ""
    let player = AVAudioPlayerNode()

    var position: AVAudio3DPoint { // AVAudio: -z is forward, +x right, +y up
        let a = azimuth * .pi / 180, e = elevation * .pi / 180, r = 2.0
        return AVAudio3DPoint(x: Float(r * cos(e) * sin(a)), y: Float(r * sin(e)), z: Float(-r * cos(e) * cos(a)))
    }
}

final class SpatialEngine: ObservableObject {
    @Published var agents: [Agent] = []
    @Published var library: [SavedAgent] = []     // every agent you've made (Library.swift)
    @Published var speaking: UUID?
    @Published var headYaw: Double = 0          // heading in degrees, clockwise (turn right = positive)
    @Published var focused: UUID?               // agent you are facing (look to select)
    private var candidate: (id: UUID, since: Date)?
    @Published var tracking = "Starting…"
    @Published var flipYaw = false              // calibration knob: flip if sounds move the wrong way when you turn

    private let engine = AVAudioEngine()
    private let env = AVAudioEnvironmentNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
    private let motion = CMHeadphoneMotionManager()
    private var reference: CMAttitude?
    private var lastAttitude: CMAttitude?
    private var synths: [UUID: AVSpeechSynthesizer] = [:]
    @Published var voiceSource = "iPhone voice"     // shows which TTS played last

    init() {
        // playAndRecord + A2DP only: AirPods keep stereo/spatial output, the mic comes from the iPhone (no HFP downgrade).
        try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothA2DP, .defaultToSpeaker])
        try? AVAudioSession.sharedInstance().setActive(true)
        engine.attach(env)
        engine.connect(env, to: engine.mainMixerNode, format: nil)
        env.outputType = .headphones
        env.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
        library = Self.loadLibrary()
        agents = agentsFromLibrary()
        saveLibrary()
        for a in agents { attach(a) }
        attach(narrator)
        narrator.player.position = AVAudio3DPoint(x: 0, y: 0, z: -0.6)
        engine.attach(uiPlayer)
        engine.connect(uiPlayer, to: engine.mainMixerNode, format: format)
        do { try engine.start() } catch { tracking = "Audio error: \(error.localizedDescription)" }
        // Starting the mic can reconfigure audio and stop this engine; restart it when that happens.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.ensureRunning()
        }
        // AirPods connect/disconnect, cable audio (e.g. QuickTime) etc.
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.ensureRunning()
        }
        startHeadTracking()
    }

    // MARK: Wallet (simulated) — see Payments.swift
    @Published var balance = 2000
    @Published var receipt: String?
    @Published var pending: PaymentStep?
    var payments: [String] = []
    var upiLink: URL?

    // MARK: Language — English by default, Hindi only when you speak Hindi
    enum Lang { case english, hindi }
    /// The language of the last thing you said; every line Orbit speaks follows it.
    @Published var lastLang: Lang = .english
    /// Roman-script words that only appear when someone is speaking Hindi (used to spot Hindi speech in the English transcript).
    static let hindiWords: Set<String> = ["hai", "hain", "kya", "kaise", "kaisa", "kaisi", "mera", "meri", "mere", "mujhe", "aap", "aapka", "tum", "karo", "karna", "karu", "karun", "kar", "nahi", "nahin", "haan", "acha", "accha", "achha", "theek", "kitna", "kitne", "bhi", "aaj", "kal", "batao", "bata", "ka", "ki", "ko", "hoon", "hu", "raha", "rahi", "chahiye", "kuch", "yaar", "bhai", "kyun", "kab", "kahan", "abhi", "paise", "wala", "wali", "sab", "bahut", "kaam", "liye"]

    static func language(of text: String) -> Lang {
        text.unicodeScalars.contains(where: { (0x0900...0x097F).contains($0.value) }) ? .hindi : .english
    }
    static func soundsHindi(_ romanText: String) -> Bool {
        let words = romanText.lowercased().split { !$0.isLetter }.map(String.init)
        let n = words.filter { hindiWords.contains($0) }.count
        return n >= 2 || (n == 1 && words.count <= 2)
    }

    /// Pick the English or Hindi version of a fixed line, following the language you last spoke.
    func t(_ en: String, _ hi: String) -> String { lastLang == .hindi ? hi : en }
    var ttsLang: String { lastLang == .hindi ? "hi-IN" : "en-IN" }
    static let hindiDirections = ["front": "सामने", "back": "पीछे", "left": "बाईं ओर", "right": "दाईं ओर",
                                  "front-left": "आगे बाईं ओर", "front-right": "आगे दाईं ओर", "back-left": "पीछे बाईं ओर", "back-right": "पीछे दाईं ओर"]
    func place(_ dir: String) -> String { t("on your \(dir)", "आपके \(Self.hindiDirections[dir] ?? dir)") }
    func intro(_ a: Agent) -> String {
        t("Hi, I'm \(a.name), \(place(a.direction)). \(a.role).", "नमस्ते, मैं \(a.name) हूँ, \(place(a.direction)).")
    }

    static func replyRule(_ l: Lang) -> String {
        switch l {
        case .english: return "The user spoke English: reply in plain English only. Never use Hindi or Hinglish words."
        case .hindi: return "The user spoke Hindi: reply in pure Hindi only, written in Devanagari script. Do not mix in English or Roman-script words."
        }
    }

    // MARK: Conversation
    @Published var log: [(who: String, text: String)] = []
    private var history: [UUID: [[String: String]]] = [:]

    /// Speech splits and spells names loosely ("Stockmate" is heard as "stock mate"), so compare letters only,
    /// and accept a clear start of the name (5+ letters and at least half of it, e.g. "stock").
    static func letters(_ s: String) -> String { s.lowercased().filter { $0.isLetter } }
    static func mentions(_ text: String, _ name: String) -> Bool {
        let said = letters(text), n = letters(name)
        guard !n.isEmpty else { return false }
        if said.contains(n) { return true }
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        return words.contains { $0.count >= 5 && $0.count * 2 >= n.count && n.hasPrefix($0) }
    }
    func agentMentioned(in text: String) -> Agent? {
        // Longest name first, so "Research" isn't taken for a shorter name it contains.
        agents.sorted { $0.name.count > $1.name.count }.first { Self.mentions(text, $0.name) }
    }

    /// Who hears you: an agent you name, else the one you're facing, else the one in front.
    func target(for text: String) -> Agent? {
        agentMentioned(in: text)
            ?? agents.first { $0.id == focused }
            ?? agents.min { abs($0.azimuth) < abs($1.azimuth) }
    }

    func handle(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            if let a = (pending != nil ? finance : nil) ?? target(for: "") { speak(a, t("Sorry, I didn't catch that. Please say it again.", "माफ़ कीजिए, मैं समझ नहीं पाई। फिर से बोलिए।")) }
            return
        }
        lastLang = Self.language(of: text)
        if handlePayment(text) { return }
        if Self.isRemoveRequest(text) { log.append(("You", text)); removeAgent(named: text); return }
        if !suggestions.isEmpty, Self.isCreateSuggestions(text) {
            log.append(("You", text)); createSuggestions(); return
        }
        if !Self.isCreateRequest(text), Self.isWorkDescription(text) {
            log.append(("You", text))
            Task { await suggestAgents(for: text) }
            return
        }
        if Self.isCreateRequest(text) {
            log.append(("You", text))
            Task { await buildAgent(from: text) }
            return
        }
        guard let a = target(for: text) else { return }
        log.append(("You → \(a.name)", text))
        var h = history[a.id, default: []]
        h.append(["role": "user", "content": text])
        let rule = Self.replyRule(lastLang)
        let others = agents.filter { $0.id != a.id }.map { "\($0.name) (\($0.role)) on the \($0.direction)" }.joined(separator: ", ")
        let base = a.systemPrompt.isEmpty ? "You are \(a.name). \(a.role)." : a.systemPrompt
        let system = base + " You live in Orbit, a voice app where agents sit around the user in spatial audio; you are on the user's \(a.direction). Other agents: \(others). Shared context from Finance: wallet balance is \(balance) rupees (simulated)\(payments.isEmpty ? "" : ", recent payments: " + payments.suffix(3).joined(separator: "; ")). \(rule) Keep it to 1-2 short spoken sentences, no lists, no markdown, no emojis."
        Task {
            let reply = await Backend.llm([["role": "system", "content": system]] + h.suffix(8))
                ?? "I heard: \(text). Add the Groq key so I can really answer."
            await MainActor.run {
                h.append(["role": "assistant", "content": reply])
                self.history[a.id] = h
                self.log.append((a.name, reply))
                self.speak(a, reply)
            }
        }
    }

    // MARK: Agent builder
    static let directions: [(name: String, az: Double, el: Double)] = [
        ("front", 0, 0), ("right", 90, 0), ("left", -90, 0), ("back", 180, 0),
        ("front-right", 45, 0), ("front-left", -45, 0), ("back-right", 135, 0), ("back-left", -135, 0),
    ]
    static let voices = ["rahul", "priya", "kavya", "rohan", "neha", "amit", "shruti"]
    static let maxAgents = 8   // one per spot: the 8 directions above, never overlapping
    var fullMessage: String { t("You have 8 agents around you, one in every direction. To make room, say remove and an agent's name.", "आपके पास 8 एजेंट हैं, हर दिशा में एक। जगह बनाने के लिए, रिमूव और एजेंट का नाम बोलिए।") }

    static func isCreateRequest(_ t: String) -> Bool {
        t.range(of: #"\b(create|make|add|spawn|build|set up|banao|bana do)\b.*\bagent"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    var freeDirections: [String] {
        Self.directions.filter { d in !agents.contains { $0.direction == d.name } }.map(\.name)
    }

    func buildAgent(from request: String) async {
        guard agents.count < Self.maxAgents, !freeDirections.isEmpty else {
            await MainActor.run { log.append(("Orbit", fullMessage)); speak(narrator, fullMessage) }
            return
        }
        let free = freeDirections
        let unusedVoices = Self.voices.filter { v in !agents.contains { $0.voice == v } }
        let prompt = """
        You design one voice agent for Orbit, an audio-first assistant for Indian users. Agents sit around the user in spatial audio.
        Return JSON only: {"name": one short word, "role": under 8 words, "system_prompt": how it behaves (it must speak in 1-2 short sentences), "voice": one of \(unusedVoices.isEmpty ? Self.voices : unusedVoices), "direction": one of \(free) (use the one the user asked for if any)}
        """
        var spec: [String: Any] = [:]
        if let out = await Backend.llm([["role": "system", "content": prompt], ["role": "user", "content": request]], json: true),
           let obj = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] { spec = obj }

        let fallbackName = request.range(of: #"(\w+)\s+agent"#, options: .regularExpression).map { String(request[$0]).components(separatedBy: " ")[0] } ?? "Helper"
        await MainActor.run { addAgent(spec, fallbackName: fallbackName) }
    }

    /// Trust boundary: clean whatever the LLM returned, place the agent in a free direction, and let it introduce itself.
    @discardableResult
    func addAgent(_ spec: [String: Any], fallbackName: String = "Helper") -> Agent? {
        let free = freeDirections
        guard agents.count < Self.maxAgents, !free.isEmpty else { return nil }
        let unusedVoices = Self.voices.filter { v in v != narrator.voice && !agents.contains { $0.voice == v } }
        var name = ((spec["name"] as? String) ?? fallbackName).filter { $0.isLetter }.prefix(16).capitalized
        if name.isEmpty || agents.contains(where: { $0.name.lowercased() == name.lowercased() }) { name = fallbackName.capitalized + "\(agents.count + 1)" }
        let asked = (spec["direction"] as? String ?? "").lowercased().replacingOccurrences(of: "behind", with: "back").replacingOccurrences(of: " ", with: "-")
        let dirName = free.contains(asked) ? asked : free[0]
        let dir = Self.directions.first { $0.name == dirName }!
        let voice = (spec["voice"] as? String).flatMap { unusedVoices.contains($0) ? $0 : nil } ?? unusedVoices.first ?? "priya"
        let role = String(((spec["role"] as? String) ?? "\(name) helper").prefix(80))
        let sys = String(((spec["system_prompt"] as? String) ?? "You are \(name). \(role).").prefix(1200))
        let a = Agent(name: name, azimuth: dir.az, elevation: dir.el, language: "hi-IN", pitch: 1,
                      line: "Hi, I'm \(name), on your \(dirName). \(role).", voice: voice, role: role, systemPrompt: sys, direction: dirName)
        attach(a)
        agents.append(a)
        remember(a)
        log.append((a.name, intro(a)))
        speak(a, intro(a))
        return a
    }

    // MARK: Remove an agent
    static func isRemoveRequest(_ t: String) -> Bool {
        t.range(of: #"\b(remove|delete|dismiss|get rid of|hata do|hatao)\b|हटाओ|हटा दो|रिमूव"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    func removeAgent(named text: String) {
        // A named agent, else the one you're facing ("remove this").
        guard let a = agentMentioned(in: text) ?? agents.first(where: { $0.id == focused }) else {
            speak(narrator, t("Which agent should I remove? Say remove and its name.", "कौन सा एजेंट हटाऊँ? रिमूव और उसका नाम बोलिए।")); return
        }
        history[a.id] = nil
        deactivate(a.name.lowercased(), announce: true)
    }

    // MARK: Agents from your work
    // Orbit's own narrator: a voice straight ahead, close, with no orb on the ring.
    let narrator = Agent(name: "Orbit", azimuth: 0, elevation: 0, language: "hi-IN", pitch: 1, line: "", voice: "neha", direction: "front")
    @Published var suggestions: [[String: Any]] = []

    static func isWorkDescription(_ t: String) -> Bool {
        t.range(of: #"\b(i run|i own|i have a (shop|store|business)|i work (as|at|in)|my job|my work|my business|i study|i'm studying|suggest agents|which agents)\b|\b(i am|i'm|im) an? (student|teacher|doctor|shopkeeper|shop owner|driver|developer|farmer|nurse|engineer|designer|tailor|vendor|freelancer|lawyer|chef|homemaker|retired)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    static func isCreateSuggestions(_ t: String) -> Bool {
        t.range(of: #"\b(create|make|add|yes|haan|ok|okay|sure)\b.*\b(them|all|those|these|it)\b|^\W*(yes|haan|ok|okay|sure|create them)\W*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    func suggestAgents(for work: String) async {
        let room = min(3, Self.maxAgents - agents.count)
        guard room > 0 else { await MainActor.run { log.append(("Orbit", fullMessage)); speak(narrator, fullMessage) }; return }
        let existing = agents.map(\.name).joined(separator: ", ")
        let prompt = """
        You design voice agents for Orbit, an audio-first assistant for Indian users. From the user's description of their work, propose exactly \(room) agents that would help them every day. Do not repeat these existing agents: \(existing).
        Return JSON only: {"intro": one short spoken sentence naming the agents, \(lastLang == .hindi ? "in pure Hindi (Devanagari)" : "in plain English"), "agents": [{"name": one short word, "role": under 8 words, "system_prompt": how it behaves (speaks in 1-2 short sentences), "voice": one of \(Self.voices)}]}
        """
        var list: [[String: Any]] = []
        var intro = ""
        if let out = await Backend.llm([["role": "system", "content": prompt], ["role": "user", "content": work]], json: true),
           let obj = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] {
            list = Array(((obj["agents"] as? [[String: Any]]) ?? []).prefix(room))
            intro = (obj["intro"] as? String) ?? ""
        }
        await MainActor.run {
            guard !list.isEmpty else { speak(narrator, t("Sorry, I couldn't come up with agents for that. Please try again.", "माफ़ कीजिए, इसके लिए एजेंट नहीं सोच पाई। फिर से कोशिश कीजिए।")); return }
            suggestions = list
            let names = list.compactMap { $0["name"] as? String }.joined(separator: ", ")
            let line = (intro.isEmpty ? t("For your work I suggest \(names).", "आपके काम के लिए मेरे सुझाव: \(names)।") : intro) + t(" Say create them to add them.", " इन्हें जोड़ने के लिए बोलिए, क्रिएट देम।")
            log.append(("Orbit", line))
            speak(narrator, line)
        }
    }

    func createSuggestions() {
        let list = suggestions
        suggestions = []
        // Stagger so each agent introduces itself from its own direction, one after another.
        for (i, spec) in list.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.4) { self.addAgent(spec) }
        }
    }

    // Short non-spatial tone so you know when Orbit starts/stops listening (no screen needed).
    private let uiPlayer = AVAudioPlayerNode()
    func listenTone(start: Bool) {
        let n = AVAudioFrameCount(format.sampleRate * 0.25)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n) else { return }
        buf.frameLength = n
        let f = start ? 1320.0 : 660.0
        for i in 0..<Int(n) { let t = Double(i) / format.sampleRate; buf.floatChannelData![0][i] = Float(sin(2 * .pi * f * t) * exp(-t * 10) * 0.9) }
        uiPlayer.scheduleBuffer(buf)
        uiPlayer.play()
    }

    func detach(_ a: Agent) { engine.detach(a.player) }

    /// Restart audio if a route change stopped it, so agents never go silent.
    func ensureRunning() {
        guard !engine.isRunning else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        do { try engine.start(); print("ORBIT audio engine restarted") } catch { print("ORBIT audio restart failed: \(error)") }
    }

    func attach(_ a: Agent) {
        engine.attach(a.player)
        engine.connect(a.player, to: env, format: format)   // mono input is required for 3D placement
        a.player.renderingAlgorithm = .HRTFHQ
        a.player.position = a.position
    }

    // MARK: Head tracking
    func startHeadTracking() {
        guard motion.isDeviceMotionAvailable else { tracking = "Head tracking unavailable"; return }
        tracking = "Waiting for AirPods…"
        motion.startDeviceMotionUpdates(to: .main) { [weak self] m, err in
            guard let self else { return }
            guard let m else { self.tracking = "No AirPods motion: \(err?.localizedDescription ?? "connect AirPods")"; return }
            let att = m.attitude.copy() as! CMAttitude
            self.lastAttitude = m.attitude.copy() as? CMAttitude
            if self.reference == nil { self.reference = self.lastAttitude }
            if let ref = self.reference { att.multiply(byInverseOf: ref) }
            // CoreMotion yaw is counter-clockwise; convert to a clockwise heading. flipYaw is the calibration knob.
            let yaw = -att.yaw * 180 / .pi * (self.flipYaw ? -1 : 1)
            let pitch = att.pitch * 180 / .pi
            self.env.listenerAngularOrientation = AVAudio3DAngularOrientation(yaw: Float(yaw), pitch: Float(pitch), roll: 0)
            self.headYaw = yaw
            self.updateFocus(heading: yaw)
            self.tracking = "Head tracking on"
        }
    }

    func recenter() { reference = lastAttitude }

    // MARK: Look to select
    static func angleDiff(_ a: Double, _ b: Double) -> Double { abs((a - b + 540).truncatingRemainder(dividingBy: 360) - 180) }

    // ponytail: fixed 25° cone + 0.5 s dwell; tune here if selection feels twitchy or slow.
    func updateFocus(heading: Double) {
        let near = agents.min { Self.angleDiff($0.azimuth, heading) < Self.angleDiff($1.azimuth, heading) }
        guard let a = near, Self.angleDiff(a.azimuth, heading) < 25 else { candidate = nil; return }
        if candidate?.id != a.id { candidate = (a.id, Date()); return }
        if focused != a.id, let c = candidate, Date().timeIntervalSince(c.since) > 0.5 {
            focused = a.id
            chime(a)
        }
    }

    func chime(_ a: Agent) {
        let n = AVAudioFrameCount(format.sampleRate * 0.18)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n) else { return }
        buf.frameLength = n
        let f = 880.0 + Double(agents.firstIndex { $0.id == a.id } ?? 0) * 220
        for i in 0..<Int(n) {
            let t = Double(i) / format.sampleRate
            buf.floatChannelData![0][i] = Float(sin(2 * .pi * f * t) * exp(-t * 18) * 0.5)
        }
        a.player.scheduleBuffer(buf)
        a.player.play()
    }

    // MARK: Speech -> 3D
    // AVSpeechSynthesizer.write gives us PCM buffers, so on-device speech can go through the HRTF panner (no API key needed).
    // One voice at a time, everywhere: every line joins one queue and plays after the previous one ends.
    // Audio for queued lines is fetched straight away, so waiting in line costs no extra time.
    private struct Utterance { let id = UUID(); let agent: Agent; let line: String; let lang: String; let audio: Task<AVAudioPCMBuffer?, Never> }
    private var speechQueue: [Utterance] = []
    private var current: UUID?

    func speak(_ a: Agent, _ text: String? = nil, lang: String? = nil) {
        guard Thread.isMainThread else { DispatchQueue.main.async { self.speak(a, text, lang: lang) }; return }
        let line = text ?? a.line
        let lang = lang ?? ttsLang
        print("ORBIT queue \(a.name): \(line)")
        let audio = Task { await Backend.tts(line, speaker: a.voice, lang: lang).flatMap(self.decodeWAV) }
        speechQueue.append(Utterance(agent: a, line: line, lang: lang, audio: audio))
        playNext()
    }

    private func playNext() {
        guard current == nil, !speechQueue.isEmpty else { return }
        let u = speechQueue.removeFirst()
        current = u.id
        ensureRunning()
        speaking = u.agent.id
        Task { @MainActor in
            // The agent was removed while its line waited: skip it.
            guard u.agent.player.engine != nil else { finished(u.id); return }
            if let buf = await u.audio.value {
                voiceSource = "Sarvam"
                u.agent.player.scheduleBuffer(buf) { DispatchQueue.main.async { self.finished(u.id) } }
                u.agent.player.play()
                // Watchdog: if audio is interrupted (route change), don't let the queue stall.
                let secs = Double(buf.frameLength) / format.sampleRate + 2
                DispatchQueue.main.asyncAfter(deadline: .now() + secs) { self.finished(u.id) }
            } else {
                print("ORBIT TTS failed, falling back to on-device")
                voiceSource = "iPhone voice (server off)"
                speakOnDevice(u.agent, u.line, lang: u.lang) { DispatchQueue.main.async { self.finished(u.id) } }
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) { self.finished(u.id) }
            }
        }
    }

    private func finished(_ id: UUID) {
        guard current == id else { return }
        current = nil
        speaking = nil
        // A short breath between speakers so turns are easy to tell apart.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.playNext() }
    }

    private func decodeWAV(_ data: Data) -> AVAudioPCMBuffer? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        guard (try? data.write(to: url)) != nil, let file = try? AVAudioFile(forReading: url),
              let raw = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: raw)) != nil,
              let conv = AVAudioConverter(from: raw.format, to: format) else { return nil }
        return convert(raw, conv)
    }

    func speakOnDevice(_ a: Agent, _ text: String, lang: String, done: @escaping () -> Void) {
        let utt = AVSpeechUtterance(string: text)
        utt.voice = AVSpeechSynthesisVoice(language: lang) ?? AVSpeechSynthesisVoice(language: "en-US")
        utt.pitchMultiplier = a.pitch
        let synth = AVSpeechSynthesizer()
        synths[a.id] = synth
        var converter: AVAudioConverter?
        a.player.play()
        synth.write(utt) { [weak self] buf in
            guard let self, let pcm = buf as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 { // end of utterance
                a.player.scheduleBuffer(AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: 1)!) { done() }
                return
            }
            if converter == nil { converter = AVAudioConverter(from: pcm.format, to: self.format) }
            if let conv = converter, let out = self.convert(pcm, conv) { a.player.scheduleBuffer(out) }
        }
    }

    private func convert(_ input: AVAudioPCMBuffer, _ conv: AVAudioConverter) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / input.format.sampleRate
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(input.frameLength) * ratio) + 1024) else { return nil }
        var fed = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true; status.pointee = .haveData; return input
        }
        return err == nil ? out : nil
    }
}
