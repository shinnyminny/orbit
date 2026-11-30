# Orbit

**AI agents around you, in spatial audio. Built for AirPods.**

Orbit places your AI agents in the space around you: Research on your left, Planning in front, Finance on your right. Each one speaks from its own direction in its own voice, so you always know who is talking. Turn your head to pick an agent, squeeze your AirPod, and talk. No screen needed.

Built for the Wispr Flow x Scaler "India Runs on Voice" hackathon. Theme: **Everyday access**.

## What works in the prototype

| | |
|---|---|
| **Spatial agents** | Up to 8 agents, one per direction (front, back, left, right and the four diagonals), each with its own Sarvam voice placed in 3D (HRTF). |
| **Head tracking** | The iOS app reads AirPods head movement (`CMHeadphoneMotionManager`), so agents stay fixed in the room as you turn. |
| **Look to select** | Face an agent for half a second; it chimes from its direction and hears your next sentence. |
| **Hands-free talk** | Squeeze an AirPod stem to start and stop talking, even with the phone locked. |
| **Agents made by voice** | "Create a cricket agent behind me" builds a new agent (name, role, behaviour, voice, direction) and it introduces itself from that spot. |
| **Agents from your work** | "I run a kirana store" makes Orbit suggest three agents; "create them" adds them. |
| **Agents share context** | Every agent knows the wallet balance and recent payments from Finance. |
| **Finance at the shop** | "Enter shop" stands in for location. Finance asks how much, repeats it, you say "haan", and the **simulated** wallet pays. Optionally hands off to your UPI app with the amount filled in, for your PIN. |
| **Hinglish** | Agents speak and reply in Hinglish. |
| **Saved agents** | Agents are kept on the phone; switch them in and out of your orbit in Settings. |

**Honest limits:** payments are simulated, shop location is a button (no real geofencing), there is no voice biometrics, and there are no accounts. Head tracking works only in the iOS app, not the web demo.

## Repository layout

```
server.js            Node/Express proxy: LLM + Sarvam TTS, keys stay here, rate-limited
public/              Web demo (browser, spatial audio without head tracking)
ios/                 Native iOS app (SwiftUI): head tracking, AirPods controls, the full experience
Dockerfile, docker-compose.yml
```

## Run the server (and web demo) with Docker

```bash
cp .env.example .env      # optional: add keys, see below
docker compose up --build
```

Open http://localhost:3000 in Chrome with headphones. **It starts without any keys**: without them the web demo uses rule-based agents and the browser voice.

Without Docker: `npm install && npm start`.

## Run the iOS app

Needs a Mac with Xcode 16+, an iPhone (iOS 17+) and AirPods with head tracking (AirPods Pro, Max, 3rd gen, 4).

1. Start the server (above) on the same Wi-Fi as the iPhone.
2. In `ios/Orbit/Backend.swift`, set the server address to your Mac's IP (`ipconfig getifaddr en0`), port 3000.
3. Open `ios/Orbit.xcodeproj`, choose your Apple ID team under *Signing & Capabilities*, select your iPhone, and Run.
4. On the iPhone, allow Motion, Microphone, Speech Recognition and Local Network.

`ios/project.yml` regenerates the Xcode project with [XcodeGen](https://github.com/yonaskolb/XcodeGen) if needed.

## Environment variables

Copy `.env.example` to `.env`. **Every variable is optional.** Never commit `.env`.

| Variable | What it does | Where to get it |
|---|---|---|
| `LLM_API_KEY` | Agent builder, suggestions and replies | Free at https://console.groq.com/keys |
| `LLM_BASE_URL` | Any OpenAI-compatible endpoint (default Groq) | |
| `LLM_MODEL` | Default `openai/gpt-oss-120b` | |
| `SARVAM_API_KEY` | Natural Indian voices (Sarvam `bulbul:v3`), returned as audio so they can be placed in 3D | Free credits at https://dashboard.sarvam.ai |
| `DEMO_SHOP_UPI_ID` | Optional. UPI ID that receives the demo shop payment; Orbit opens your UPI app with it filled in, for your PIN. Empty = fully simulated | A UPI ID you control |
| `PORT` | Default 3000 | |

Keys stay on the server. The `/api` routes are rate-limited (40 requests per minute per IP).

## Tests

`npm test` checks intent parsing (English and Hindi), agent-spec sanitising and the no-key fallbacks.

## Future work

Real geofencing (learn each shop from one QR scan, then recognise it by GPS), UPI handoff by default (Orbit never holds your PIN), accounts and cloud sync for agents, on-device speech for Hindi, Android.
