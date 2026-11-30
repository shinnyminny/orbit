import SwiftUI

// MARK: Theme — monochrome; colour only ever means state
enum Theme {
    static let bg = Color.black
    static let card = Color(white: 0.11)            // iOS secondarySystemBackground (dark)
    static let raised = Color(white: 0.17)
    static let stroke = Color.white.opacity(0.08)
    static let text = Color.white
    static let dim = Color(white: 0.56)
    static let listen = Color(red: 1.0, green: 0.27, blue: 0.23)   // system red: recording
    static let sim = Color(red: 1.0, green: 0.80, blue: 0.0)       // system yellow: simulated
    static let ok = Color(red: 0.20, green: 0.78, blue: 0.35)      // system green: done
    // Apple-style springs: critically damped for moves, a little give for presses.
    static let move = Animation.spring(response: 0.4, dampingFraction: 1.0)
    static let press = Animation.spring(response: 0.3, dampingFraction: 0.8)
}

// MARK: Main screen
struct OrbitView: View {
    @EnvironmentObject var s: SpatialEngine
    @EnvironmentObject var v: VoiceInput
    @State private var showSettings = false

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            VStack(spacing: 14) {
                header
                OrbitRing().aspectRatio(1, contentMode: .fit)
                facingLabel
                conversation
                Spacer(minLength: 0)
                wallet
                dock
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 6)
        }
        .foregroundStyle(Theme.text)
        .sensoryFeedback(.selection, trigger: s.focused)
        .sensoryFeedback(.impact(weight: .medium), trigger: v.listening)
        .sensoryFeedback(.success, trigger: s.balance)
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(s) }
    }

    // Wordmark + live status pills
    var header: some View {
        HStack(spacing: 8) {
            Text("Orbit").font(.title2.weight(.semibold))
            Spacer()
            pill(icon: "airpods", text: s.tracking == "Head tracking on" ? "Tracking" : "No tracking", on: s.tracking == "Head tracking on")
            pill(icon: "waveform", text: s.voiceSource == "Sarvam" ? "Voices" : "Basic voice", on: s.voiceSource == "Sarvam")
        }
        .padding(.top, 6)
    }

    func pill(icon: String, text: String, on: Bool) -> some View {
        HStack(spacing: 5) {
            Circle().fill(on ? Theme.ok : Theme.dim).frame(width: 6, height: 6)
            Image(systemName: icon).font(.caption2)
            Text(text).font(.caption2.weight(.medium))
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .foregroundStyle(on ? Theme.text : Theme.dim)
        .background(Theme.card, in: Capsule())
        .accessibilityElement(children: .combine)
    }

    var facingLabel: some View {
        let a = s.agents.first { $0.id == s.focused }
        return HStack(spacing: 6) {
            Image(systemName: "scope").font(.caption)
            if let a {
                Text("Facing ").foregroundStyle(Theme.dim) + Text(a.name).foregroundStyle(Theme.text).bold()
            } else {
                Text("Turn your head to pick an agent").foregroundStyle(Theme.dim)
            }
        }
        .font(.subheadline)
        .animation(Theme.move, value: s.focused)
    }

    // Live transcript or the last exchange
    var conversation: some View {
        VStack(alignment: .leading, spacing: 6) {
            if v.listening {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "waveform").foregroundStyle(Theme.listen).symbolEffect(.variableColor.iterative, isActive: true)
                    Text(v.transcript.isEmpty ? "Listening…" : v.transcript).foregroundStyle(Theme.text)
                }
            } else if s.log.isEmpty {
                Text("Squeeze an AirPod and talk. Try “create a cricket agent” or “I run a kirana store”.")
                    .foregroundStyle(Theme.dim)
            } else {
                ForEach(Array(s.log.suffix(2).enumerated()), id: \.offset) { _, l in
                    let name = l.who
                    let isYou = l.who.hasPrefix("You")
                    (Text(isYou ? "You  " : "\(name)  ").bold().foregroundStyle(isYou ? Theme.dim : Theme.text)
                        + Text(l.text).foregroundStyle(Theme.text.opacity(isYou ? 0.75 : 1)))
                        .lineLimit(2)
                }
            }
            if !v.status.isEmpty { Text(v.status).foregroundStyle(Theme.sim) }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // Simulated wallet + shop trigger (stands in for location)
    var wallet: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.raised).frame(width: 40, height: 40)
                Image(systemName: "indianrupeesign").font(.headline).foregroundStyle(Theme.text)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("₹\(s.balance)").font(.title3.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
                    Text("SIMULATED").font(.system(size: 9, weight: .heavy)).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Theme.sim, in: Capsule()).foregroundStyle(.black)
                }
                Text(s.receipt ?? "Wallet · no real money moves").font(.caption).foregroundStyle(s.receipt == nil ? Theme.dim : Theme.ok).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { s.enterShop() } label: {
                Label("Shop", systemImage: "storefront").font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .background(Theme.raised, in: Capsule())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Enter Sharma General Store, simulated")
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .animation(Theme.move, value: s.balance)
    }

    // Recenter · Mic · Settings
    var dock: some View {
        HStack {
            circleButton("location.north.line", label: "Recenter") { s.recenter() }
            Spacer()
            MicButton()
            Spacer()
            circleButton("slider.horizontal.3", label: "Settings and agents") { showSettings = true }

        }
        .padding(.horizontal, 8)
    }

    func circleButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.title3).frame(width: 52, height: 52)
                .background(Theme.card, in: Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

// MARK: Press feedback on touch-down (not on release)
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(Theme.press, value: configuration.isPressed)
    }
}

// MARK: Mic (hold to talk; AirPods squeeze does the same)
struct MicButton: View {
    @EnvironmentObject var v: VoiceInput
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @GestureState private var pressed = false

    var body: some View {
        ZStack {
            if v.listening && !reduceMotion {
                // One quiet ring: shows Orbit is listening without shouting.
                TimelineView(.animation) { t in
                    let p = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                    Circle().stroke(Theme.listen.opacity(0.5 * (1 - p)), lineWidth: 1.5).frame(width: 76 + p * 30, height: 76 + p * 30)
                }
            }
            Circle()
                .fill(v.listening ? Theme.listen : Color.white)
                .frame(width: 76, height: 76)
                .overlay(Image(systemName: v.listening ? "waveform" : "mic.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(v.listening ? .white : .black)
                    .contentTransition(.symbolEffect(.replace)))
                .scaleEffect(pressed ? 0.92 : 1)
        }
        .frame(width: 112, height: 112)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($pressed) { _, st, _ in st = true }
            .onChanged { _ in v.start() }
            .onEnded { _ in v.stop() })
        .animation(Theme.press, value: pressed)
        .animation(Theme.move, value: v.listening)
        .accessibilityLabel(v.listening ? "Listening. Release to send" : "Hold to talk")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: The orbit — you in the centre, agents fixed in the room around you
struct OrbitRing: View {
    @EnvironmentObject var s: SpatialEngine
    @EnvironmentObject var v: VoiceInput
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let size = geo.size.width
            let r = size / 2 - 42
            ZStack {
                // Rings
                ForEach([1.0, 0.66, 0.33], id: \.self) { k in
                    Circle().stroke(Color.white.opacity(k == 1 ? 0.10 : 0.05), lineWidth: 1).frame(width: r * 2 * k, height: r * 2 * k)
                }
                // Where you're looking: a soft cone pointing up (the world turns, you stay facing up)
                ViewCone().fill(Color.white.opacity(0.05))
                    .frame(width: r * 2, height: r * 2)
                    .accessibilityHidden(true)
                // You
                ZStack {
                    Circle().fill(v.listening ? Theme.listen.opacity(0.18) : Theme.card).frame(width: 48, height: 48)
                    Circle().fill(v.listening ? Theme.listen : .white).frame(width: 12, height: 12)
                }
                .animation(Theme.move, value: v.listening)
                .accessibilityLabel("You")

                ForEach(s.agents) { a in
                    let angle = (a.azimuth - s.headYaw) * .pi / 180
                    AgentOrb(agent: a, speaking: s.speaking == a.id, focused: s.focused == a.id, reduceMotion: reduceMotion)
                        .offset(x: r * sin(angle), y: -r * cos(angle))
                        .animation(.easeOut(duration: 0.12), value: s.headYaw)
                        .onTapGesture { s.speak(a) }
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: size, height: size)
            .animation(Theme.move, value: s.agents.count)
        }
    }
}

struct ViewCone: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        p.move(to: c)
        p.addArc(center: c, radius: rect.width / 2, startAngle: .degrees(-90 - 25), endAngle: .degrees(-90 + 25), clockwise: false)
        p.closeSubpath()
        return p
    }
}

struct AgentOrb: View {
    let agent: Agent
    let speaking: Bool
    let focused: Bool
    let reduceMotion: Bool

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                if speaking && !reduceMotion {
                    TimelineView(.animation) { t in
                        let p = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
                        Circle().stroke(Color.white.opacity(0.45 * (1 - p)), lineWidth: 1.5).frame(width: 48 + p * 26, height: 48 + p * 26)
                    }
                }
                Circle()
                    .fill(speaking ? Color.white : focused ? Theme.raised : Theme.card)
                    .frame(width: 48, height: 48)
                    .overlay(Circle().stroke(focused || speaking ? Color.white : Color.white.opacity(0.14), lineWidth: focused ? 2 : 1))
                    .overlay(Text(String(agent.name.prefix(1)))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(speaking ? .black : .white))
                    .scaleEffect(speaking ? 1.08 : 1)
            }
            .frame(width: 80, height: 54)
            Text(agent.name).font(.caption.weight(focused ? .semibold : .regular)).foregroundStyle(focused ? .white : Theme.dim).lineLimit(1).fixedSize()
        }
        .animation(Theme.move, value: speaking)
        .animation(Theme.move, value: focused)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(agent.name), on your \(agent.direction). \(agent.role)")
        .accessibilityAddTraits(.isButton)
    }
}
