import SwiftUI

@main
struct OrbitApp: App {
    @StateObject private var spatial = SpatialEngine()
    @StateObject private var voice = VoiceInput()
    @Environment(\.scenePhase) private var phase
    @State private var launched = false
    var body: some Scene {
        WindowGroup {
            ZStack {
                OrbitView()
                    .scaleEffect(launched ? 1 : 0.94)
                    .opacity(launched ? 1 : 0)
                    .blur(radius: launched ? 0 : 8)
                if !launched { SplashView().transition(.opacity) }
            }
            .environmentObject(spatial).environmentObject(voice).preferredColorScheme(.dark)
            .task {
                try? await Task.sleep(for: .milliseconds(1300))
                withAnimation(.spring(response: 0.55, dampingFraction: 1)) { launched = true }
            }
                .onAppear {
                    voice.onFinal = { print("ORBIT heard: '\($0)'"); spatial.handle($0) }
                    voice.onListening = { spatial.listenTone(start: $0) }
                    voice.startMic()
                }
                .onChange(of: phase) { _, p in if p == .active { spatial.openUPIIfActive() } }
        }
    }
}

