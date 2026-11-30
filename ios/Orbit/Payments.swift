import UIKit

// Finance hero scene. Shop "recognised by location" is simulated by a button; the shop's UPI ID comes from
// the server (.env DEMO_SHOP_UPI_ID). Without it, every payment is SIMULATED against a mock wallet.
struct Shop { let name: String; let upi: String? }

enum PaymentStep { case askAmount(Shop), confirm(Shop, Int) }

extension SpatialEngine {
    var finance: Agent? { agents.first { $0.name.lowercased().contains("finance") } }

    func enterShop() {
        print("ORBIT enterShop tapped, finance=\(finance?.name ?? "nil")")
        Task {
            var shop = Shop(name: "Sharma General Store", upi: nil)
            if let (data, code) = await Backend.get("/api/shop"), code == 200,
               let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                shop = Shop(name: o["name"] as? String ?? shop.name, upi: o["upi"] as? String)
            }
            await MainActor.run {
                guard let f = self.finance else { self.log.append(("Orbit", "Create a Finance agent first.")); return }
                self.pending = .askAmount(shop)
                print("ORBIT pending=askAmount shop=\(shop.name)")
                self.log.append(("Orbit", "📍 You're at \(shop.name) (simulated location)"))
                self.speak(f, self.t("You're at \(shop.name). How much should I pay?", "आप \(shop.name) पर हैं। कितना भुगतान करूँ?"))
            }
        }
    }

    static func amount(in text: String) -> Int? {
        // Devanagari digits (५००) → 500
        let devanagari = Dictionary(uniqueKeysWithValues: zip("०१२३४५६७८९", "0123456789"))
        let digits = String(text.map { devanagari[$0] ?? $0 }).replacingOccurrences(of: ",", with: "")
        if let r = digits.range(of: #"\d+"#, options: .regularExpression) { return Int(digits[r]) }
        // ponytail: only a few spoken numbers; Apple Speech usually returns digits anyway.
        let words = ["hundred": 100, "two hundred": 200, "five hundred": 500, "thousand": 1000, "one thousand": 1000]
        return words.filter { text.lowercased().contains($0.key) }.max { $0.key.count < $1.key.count }?.value
    }
    static func isYes(_ t: String) -> Bool { t.range(of: #"^\W*(yes|yeah|yep|sure|ok|okay|confirm|pay|haan|haa|han|ha|ji|theek|हाँ|हां)(?=[\s.,!?]|$)"#, options: [.regularExpression, .caseInsensitive]) != nil }
    static func isNo(_ t: String) -> Bool { t.range(of: #"^\W*(no|nope|cancel|stop|nahi|nahin|na|mat|नहीं)(?=[\s.,!?]|$)"#, options: [.regularExpression, .caseInsensitive]) != nil }

    /// Returns true if the utterance was part of a payment conversation.
    func handlePayment(_ text: String) -> Bool {
        print("ORBIT handlePayment text='\(text)' pending=\(String(describing: pending))")
        guard let step = pending, let f = finance else { return false }
        log.append(("You → \(f.name)", text))
        switch step {
        case .askAmount(let shop):
            if Self.isNo(text) { pending = nil; speak(f, t("Okay, no payment.", "ठीक है, कोई भुगतान नहीं।")); return true }
            guard let amt = Self.amount(in: text), amt > 0, amt <= 100_000 else { speak(f, t("Sorry, how much? Say a number, like 500.", "माफ़ कीजिए, कितना? एक संख्या बोलिए, जैसे 500।")); return true }
            pending = .confirm(shop, amt)
            speak(f, t("Pay \(amt) rupees to \(shop.name)? Say yes or no.", "\(shop.name) को \(amt) रुपये भेजूँ? हाँ या ना बोलिए।"))
        case .confirm(let shop, let amt):
            if Self.isYes(text) { pay(shop, amt, f) }
            else if Self.isNo(text) { pending = nil; speak(f, t("Cancelled. Nothing was paid.", "रद्द कर दिया। कोई भुगतान नहीं हुआ।")) }
            else { speak(f, t("Please say yes or no. Pay \(amt) rupees to \(shop.name)?", "हाँ या ना बोलिए। \(shop.name) को \(amt) रुपये भेजूँ?")) }
        }
        return true
    }

    func pay(_ shop: Shop, _ amt: Int, _ f: Agent) {
        pending = nil
        if let upi = shop.upi, var c = URLComponents(string: "upi://pay") {
            c.queryItems = [.init(name: "pa", value: upi), .init(name: "pn", value: shop.name),
                            .init(name: "am", value: "\(amt).00"), .init(name: "cu", value: "INR"), .init(name: "tn", value: "Orbit")]
            upiLink = c.url
            receipt = "Handed off ₹\(amt) to \(shop.name) → your UPI app (enter PIN there)"
            speak(f, t("Opening your UPI app with \(amt) rupees for \(shop.name). Enter your PIN there.", "आपका UPI ऐप खोल रही हूँ, \(shop.name) के लिए \(amt) रुपये। पिन वहीं डालिए।"))
            openUPIIfActive()
        } else {
            guard balance >= amt else { speak(f, t("Not enough balance. You have \(balance) rupees.", "बैलेंस कम है। आपके पास \(balance) रुपये हैं।")); return }
            balance -= amt
            receipt = "SIMULATED · Paid ₹\(amt) to \(shop.name) · \(Date().formatted(date: .omitted, time: .shortened)) · confirmed by voice"
            payments.append("₹\(amt) to \(shop.name)")
            speak(f, t("Done. Paid \(amt) rupees to \(shop.name). This was a simulated payment. Your balance is \(balance) rupees.", "हो गया। \(shop.name) को \(amt) रुपये भेज दिए। यह सिम्युलेटेड भुगतान था। अब आपका बैलेंस \(balance) रुपये है।"))
        }
    }

    /// iOS only opens another app from the foreground; if locked, it opens when you unlock Orbit.
    func openUPIIfActive() {
        guard let url = upiLink, UIApplication.shared.applicationState == .active else { return }
        upiLink = nil
        UIApplication.shared.open(url) { ok in
            if !ok { DispatchQueue.main.async { self.log.append(("Orbit", "No UPI app could open the payment.")) } }
        }
    }
}
