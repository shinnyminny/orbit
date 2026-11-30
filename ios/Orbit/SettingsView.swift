import SwiftUI

// Settings: switch saved agents in/out of your orbit, delete them, head-tracking controls.
struct SettingsView: View {
    @EnvironmentObject var s: SpatialEngine
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(s.library) { a in row(a) }
                        .onDelete { idx in idx.map { s.library[$0].id }.forEach(s.deleteSaved) }
                } header: {
                    Text("Agents · \(s.agents.count) of \(SpatialEngine.maxAgents) in your orbit")
                } footer: {
                    Text("Agents you create are saved on this iPhone. Switch one off to free its spot; it stays saved. Swipe left to delete.")
                }

                Section("Head tracking") {
                    Button("Recenter (look straight ahead first)") { s.recenter() }
                    Toggle("Flip head direction", isOn: $s.flipYaw)
                }

                Section {
                    LabeledContent("Payments", value: "Simulated")
                    LabeledContent("Voices", value: s.voiceSource == "Sarvam" ? "Sarvam (English / Hindi)" : "iPhone (server off)")
                } header: { Text("About") } footer: {
                    Text("Orbit is a prototype. No real money moves; your UPI PIN always stays with your UPI app.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }

    func row(_ a: SavedAgent) -> some View {
        let full = !a.active && s.agents.count >= SpatialEngine.maxAgents
        return Toggle(isOn: Binding(get: { a.active }, set: { on in on ? _ = s.activate(a.id) : s.deactivate(a.id) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(a.name).font(.body.weight(.medium))
                Text(a.active ? "\(a.direction.capitalized) · \(a.role)" : a.role).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .disabled(full)
        .accessibilityHint(full ? "All 8 spots are taken. Switch another agent off first." : "")
    }
}

// Opening animation: the orbit mark draws in, then the dashboard settles forward.
struct SplashView: View {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var drawn = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 18) {
                ZStack {
                    ForEach(0..<3) { i in
                        Circle().stroke(Color.white.opacity(0.18 - Double(i) * 0.04), lineWidth: 1)
                            .frame(width: 40 + CGFloat(i) * 34, height: 40 + CGFloat(i) * 34)
                            .scaleEffect(drawn || reduceMotion ? 1 : 0.4)
                            .opacity(drawn || reduceMotion ? 1 : 0)
                            .animation(.spring(response: 0.6, dampingFraction: 1).delay(Double(i) * 0.08), value: drawn)
                    }
                    Circle().fill(.white).frame(width: 12, height: 12)
                    // three agents settling into their spots
                    ForEach([-90.0, 0, 90], id: \.self) { deg in
                        Circle().fill(.white.opacity(0.85)).frame(width: 9, height: 9)
                            .offset(x: (drawn || reduceMotion ? 57 : 0) * sin(deg * .pi / 180), y: -(drawn || reduceMotion ? 57 : 0) * cos(deg * .pi / 180))
                            .animation(.spring(response: 0.7, dampingFraction: 0.9).delay(0.2), value: drawn)
                    }
                }
                .frame(width: 140, height: 140)
                Text("Orbit").font(.title2.weight(.semibold)).foregroundStyle(.white)
                    .opacity(drawn || reduceMotion ? 1 : 0)
                    .animation(.easeOut(duration: 0.4).delay(0.3), value: drawn)
            }
        }
        .onAppear { drawn = true }
    }
}
