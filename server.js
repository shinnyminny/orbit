import express from 'express';

const { LLM_API_KEY, SARVAM_API_KEY, PORT = 3000 } = process.env;
const LLM_BASE_URL = process.env.LLM_BASE_URL || 'https://api.groq.com/openai/v1';
const LLM_MODEL = process.env.LLM_MODEL || 'openai/gpt-oss-120b';
const SPEAKERS = ['rahul', 'priya', 'kavya', 'rohan', 'neha', 'amit', 'shruti'];

const app = express();
app.use(express.json({ limit: '20kb' }));
app.use(express.static('public'));

// ponytail: in-memory per-IP limit, resets on restart; use a shared store if run on many instances.
const hits = new Map();
app.use('/api', (req, res, next) => {
  const now = Date.now(), ip = req.ip;
  const h = hits.get(ip)?.filter(t => now - t < 60_000) || [];
  if (h.length >= 40) return res.status(429).json({ error: 'Too many requests, wait a minute.' });
  h.push(now); hits.set(ip, h); next();
});

app.get('/api/config', (req, res) => res.json({ llm: !!LLM_API_KEY, tts: !!SARVAM_API_KEY }));

// Demo shop the user has "scanned once". Without DEMO_SHOP_UPI_ID, payments stay fully simulated.
app.get('/api/shop', (req, res) => res.json({ name: 'Sharma General Store', upi: process.env.DEMO_SHOP_UPI_ID || null }));

app.post('/api/llm', async (req, res) => {
  if (!LLM_API_KEY) return res.status(501).json({ error: 'No LLM key' });
  const { messages, json } = req.body || {};
  if (!Array.isArray(messages) || messages.length > 30) return res.status(400).json({ error: 'Bad messages' });
  const clean = messages.map(m => ({ role: ['system', 'user', 'assistant'].includes(m.role) ? m.role : 'user', content: String(m.content).slice(0, 4000) }));
  try {
    const r = await fetch(`${LLM_BASE_URL}/chat/completions`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${LLM_API_KEY}` },
      body: JSON.stringify({ model: LLM_MODEL, messages: clean, max_tokens: 600, temperature: 0.7, ...(json && { response_format: { type: 'json_object' } }) }),
    });
    const data = await r.json();
    if (!r.ok) return res.status(502).json({ error: data.error?.message || 'LLM error' });
    res.json({ text: data.choices[0].message.content });
  } catch (e) { res.status(502).json({ error: e.message }); }
});

app.post('/api/tts', async (req, res) => {
  if (!SARVAM_API_KEY) return res.status(501).json({ error: 'No TTS key' });
  const text = String(req.body?.text || '').slice(0, 500);
  const speaker = SPEAKERS.includes(req.body?.speaker) ? req.body.speaker : 'priya';
  const lang = req.body?.lang === 'hi-IN' ? 'hi-IN' : 'en-IN';
  if (!text) return res.status(400).json({ error: 'No text' });
  try {
    const r = await fetch('https://api.sarvam.ai/text-to-speech', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'api-subscription-key': SARVAM_API_KEY },
      body: JSON.stringify({ inputs: [text], target_language_code: lang, speaker, model: 'bulbul:v3' }),
    });
    const data = await r.json();
    if (!r.ok) return res.status(502).json({ error: data.error?.message || 'TTS error' });
    res.type('audio/wav').send(Buffer.from(data.audios[0], 'base64'));
  } catch (e) { res.status(502).json({ error: e.message }); }
});

app.listen(PORT, () => console.log(`Orbit on http://localhost:${PORT}  llm:${!!LLM_API_KEY} tts:${!!SARVAM_API_KEY}`));
