import Foundation

// Agents you've made are kept on the phone (UserDefaults), on or off in your orbit.
// ponytail: local only, no accounts; cloud sync would replace load/save.
struct SavedAgent: Codable, Identifiable, Equatable {
    var id: String { name.lowercased() }
    var name: String
    var role: String
    var systemPrompt: String
    var voice: String
    var direction: String
    var active: Bool
}

extension SpatialEngine {
    static let storeKey = "orbit.agents.v1"
    static let starterAgents: [SavedAgent] = [
        .init(name: "Research", role: "Finds and summarises information", systemPrompt: "", voice: "rahul", direction: "left", active: true),
        .init(name: "Planning", role: "Plans your day and tasks", systemPrompt: "", voice: "priya", direction: "front", active: true),
        .init(name: "Finance", role: "Tracks your wallet and payments (simulated)", systemPrompt: "", voice: "kavya", direction: "right", active: true),
    ]

    static func loadLibrary() -> [SavedAgent] {
        guard let data = UserDefaults.standard.data(forKey: storeKey),
              let list = try? JSONDecoder().decode([SavedAgent].self, from: data), !list.isEmpty else { return starterAgents }
        return list
    }

    func saveLibrary() {
        if let data = try? JSONEncoder().encode(library) { UserDefaults.standard.set(data, forKey: Self.storeKey) }
    }

    func makeAgent(_ s: SavedAgent) -> Agent {
        let dir = Self.directions.first { $0.name == s.direction } ?? Self.directions[0]
        return Agent(name: s.name, azimuth: dir.az, elevation: dir.el, language: "hi-IN", pitch: 1,
                     line: "Hi, I'm \(s.name), on your \(dir.name). \(s.role).", voice: s.voice,
                     role: s.role, systemPrompt: s.systemPrompt, direction: dir.name)
    }

    /// Active saved agents, one per direction (a clash moves the later one to a free spot).
    func agentsFromLibrary() -> [Agent] {
        var used = Set<String>()
        var out: [Agent] = []
        for i in library.indices where library[i].active && out.count < Self.maxAgents {
            if used.contains(library[i].direction) || !Self.directions.contains(where: { $0.name == library[i].direction }) {
                guard let free = Self.directions.map(\.name).first(where: { !used.contains($0) }) else { break }
                library[i].direction = free
            }
            used.insert(library[i].direction)
            out.append(makeAgent(library[i]))
        }
        return out
    }

    func remember(_ a: Agent) {
        let s = SavedAgent(name: a.name, role: a.role, systemPrompt: a.systemPrompt, voice: a.voice, direction: a.direction, active: true)
        if let i = library.firstIndex(where: { $0.id == s.id }) { library[i] = s } else { library.append(s) }
        saveLibrary()
    }

    /// Put a saved agent back into your orbit. Returns false when all 8 spots are taken.
    @discardableResult
    func activate(_ id: String) -> Bool {
        guard let i = library.firstIndex(where: { $0.id == id }), !library[i].active else { return true }
        guard agents.count < Self.maxAgents, let firstFree = freeDirections.first else { speak(narrator, fullMessage); return false }
        if !freeDirections.contains(library[i].direction) { library[i].direction = firstFree }
        library[i].active = true
        saveLibrary()
        let a = makeAgent(library[i])
        attach(a)
        agents.append(a)
        speak(a, intro(a))
        return true
    }

    /// Take an agent out of your orbit; it stays saved.
    func deactivate(_ id: String, announce: Bool = false) {
        if let i = library.firstIndex(where: { $0.id == id }) { library[i].active = false; saveLibrary() }
        guard let i = agents.firstIndex(where: { $0.name.lowercased() == id }) else { return }
        let a = agents.remove(at: i)
        a.player.stop()
        detach(a)
        if focused == a.id { focused = nil }
        if announce {
            log.append(("Orbit", "Removed \(a.name) from your \(a.direction). It's still saved."))
            speak(narrator, t("Removed \(a.name). Your \(a.direction) is free now.", "\(a.name) हटा दिया। \(place(a.direction)) की जगह अब खाली है।"))
        }
    }

    func deleteSaved(_ id: String) {
        deactivate(id)
        library.removeAll { $0.id == id }
        saveLibrary()
    }
}
