import Foundation

// Talks to the Orbit server (server.js), which holds the API keys.
enum Backend {
    // ponytail: server URL is a setting; default is this Mac's LAN IP when the app was built.
    static var baseURL: String {
        get { UserDefaults.standard.string(forKey: "serverURL") ?? "http://192.168.1.48:3000" }
        set { UserDefaults.standard.set(newValue, forKey: "serverURL") }
    }

    static func post(_ path: String, _ body: [String: Any]) async -> (Data, Int)? {
        guard let url = URL(string: baseURL + path) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, resp) = try? await URLSession.shared.data(for: req) else { return nil }
        return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    static func get(_ path: String) async -> (Data, Int)? {
        guard let url = URL(string: baseURL + path), let (data, resp) = try? await URLSession.shared.data(from: url) else { return nil }
        return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// WAV bytes from Sarvam via the server, or nil (no key, server down) so the caller falls back.
    static func tts(_ text: String, speaker: String, lang: String) async -> Data? {
        guard let (data, code) = await post("/api/tts", ["text": text, "speaker": speaker, "lang": lang]), code == 200 else { return nil }
        return data
    }

    /// LLM reply text, or nil.
    static func llm(_ messages: [[String: String]], json: Bool = false) async -> String? {
        guard let (data, code) = await post("/api/llm", ["messages": messages, "json": json]), code == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj["text"] as? String
    }
}
