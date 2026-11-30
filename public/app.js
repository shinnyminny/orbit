import { SLOTS, MAX_AGENTS, FINANCE_PRESET, sanitizeSpec, fallbackSpec, fallbackSuggest, parseIntent } from './logic.js';

const $ = id => document.getElementById(id);
const state = { agents: [], selected: null, balance: 2000, pending: null, suggestions: [], cfg: { llm: false, tts: false } };
let ctx;
const audio = () => (ctx ??= new AudioContext());
const lang = () => $('lang').value;

state.cfg = await fetch('/api/config').then(r => r.json()).catch(() => state.cfg);
$('mode').innerHTML = `LLM: ${state.cfg.llm ? 'on' : '<span class="warn">fallback</span>'} · Spatial TTS: ${state.cfg.tts ? 'on' : '<span class="warn">fallback (browser voice + directional ping)</span>'}`;

function log(who, text) {
  const p = document.createElement('p');
  p.innerHTML = `<b></b> `; p.firstChild.textContent = who + ':'; p.append(text);
  $('log').append(p); $('log').scrollTop = 1e9;
}

function render() {
  document.querySelectorAll('.node.agent').forEach(n => n.remove());
  for (const a of state.agents) {
    const [x, , z] = SLOTS[a.direction];
    const up = a.direction === 'up';
    const n = document.createElement('div');
    n.className = 'node agent' + (state.selected === a ? ' sel' : '');
    n.style.left = `${50 + (up ? 28 : x * 19)}%`; n.style.top = `${50 + (up ? -28 : z * 19)}%`;
    n.innerHTML = `<div class="dot"></div><span></span><small></small>`;
    n.querySelector('.dot').textContent = a.name[0];
    n.querySelector('span').textContent = a.name;
    n.querySelector('small').textContent = a.direction;
    n.onclick = () => { state.selected = a; render(); };
    a.el = n; $('orbit').append(n);
  }
}

function panner(a) {
  const p = new PannerNode(audio(), { panningModel: 'HRTF', distanceModel: 'inverse', refDistance: 1 });
  const [x, y, z] = SLOTS[a.direction];
  p.positionX.value = x; p.positionY.value = y; p.positionZ.value = z;
  p.connect(audio().destination);
  return p;
}

function playBuffer(a, buf) {
  return new Promise(res => {
    const s = audio().createBufferSource(); s.buffer = buf; s.connect(panner(a)); s.onended = res; s.start();
  });
}

function ping(a) { // short tone from the agent's direction, used when no TTS key
  const o = audio().createOscillator(), g = audio().createGain();
  o.frequency.value = 520 + 90 * state.agents.indexOf(a);
  g.gain.setValueAtTime(0.3, audio().currentTime); g.gain.exponentialRampToValueAtTime(0.001, audio().currentTime + 0.35);
  o.connect(g).connect(panner(a)); o.start(); o.stop(audio().currentTime + 0.35);
  return new Promise(r => setTimeout(r, 380));
}

let queue = Promise.resolve();
function speak(a, text) {
  log(a.name, text);
  queue = queue.then(async () => {
    a.el?.classList.add('speaking');
    try {
      if (state.cfg.tts) {
        const r = await fetch('/api/tts', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ text, speaker: a.voice, lang: lang() }) });
        if (!r.ok) throw new Error((await r.json()).error);
        await playBuffer(a, await audio().decodeAudioData(await r.arrayBuffer()));
      } else {
        await ping(a);
        await new Promise(res => {
          const u = new SpeechSynthesisUtterance(text);
          const i = state.agents.indexOf(a);
          u.lang = lang(); u.pitch = 0.8 + 0.15 * i; u.rate = 0.95 + 0.05 * i; u.onend = u.onerror = res;
          speechSynthesis.speak(u);
        });
      }
    } catch (e) { log('Orbit', `Voice error: ${e.message}`); }
    a.el?.classList.remove('speaking');
  });
  return queue;
}

async function llm(messages, json = false) {
  if (!state.cfg.llm) return null;
  const r = await fetch('/api/llm', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ messages, json }) });
  if (!r.ok) { log('Orbit', `LLM error: ${(await r.json()).error}, using fallback`); return null; }
  return (await r.json()).text;
}

const SPEC_PROMPT = `You design voice agents for Orbit, an audio-first assistant for Indian users.
Return JSON only. Directions allowed: front, left, right, behind, up. Voices allowed: rahul, priya, kavya, rohan, neha, amit, shruti.`;

function addAgent(raw) {
  if (state.agents.length >= MAX_AGENTS) { log('Orbit', `Max ${MAX_AGENTS} agents. Tap one to talk to it.`); return null; }
  const a = { ...sanitizeSpec(raw, state.agents.map(x => x.direction)), history: [] };
  if (state.agents.some(x => x.name.toLowerCase() === a.name.toLowerCase())) a.name += ' 2';
  state.agents.push(a); state.selected = a; render();
  speak(a, `Hi, I'm ${a.name}, on your ${a.direction}. ${a.role}.`);
  return a;
}

async function createAgent(request) {
  log('You', request);
  const out = await llm([{ role: 'system', content: `${SPEC_PROMPT}\nShape: {"name","role","system_prompt","voice","direction"}. system_prompt must keep replies under 3 short sentences.` }, { role: 'user', content: request }], true);
  let spec; try { spec = out && JSON.parse(out); } catch {}
  addAgent(spec || fallbackSpec(request));
}

function sharedContext() { // how agents pass context: every agent sees the wallet and its peers
  return `\nShared context: wallet balance is ₹${state.balance} (simulated). Other agents: ${state.agents.map(a => `${a.name} (${a.role})`).join(', ')}. Reply in ${lang() === 'hi-IN' ? 'Hindi' : 'English'}.`;
}

async function ask(a, text) {
  a.history.push({ role: 'user', content: text });
  const reply = await llm([{ role: 'system', content: a.system_prompt + sharedContext() }, ...a.history.slice(-8)])
    || (/balance|paise|money/.test(text.toLowerCase()) ? `Your balance is ${state.balance} rupees, simulated.` : `${a.name} here. Add an LLM key to get real answers; I heard: ${text}`);
  a.history.push({ role: 'assistant', content: reply });
  speak(a, reply);
}

function finance() { return state.agents.find(a => /finance/i.test(a.name)) || addAgent(FINANCE_PRESET); }

function enterShop() {
  const f = finance(); if (!f) return;
  log('Orbit', '📍 Entered Sharma General Store (simulated location)');
  state.pending = { to: 'Sharma General Store', amount: 500, agent: f };
  speak(f, lang() === 'hi-IN' ? 'Sharma General Store ko 500 rupaye pay karun? Haan ya nahi boliye.' : 'Pay 500 rupees to Sharma General Store? Say yes or no.');
}

function confirmPay() {
  const { to, amount, agent } = state.pending; state.pending = null;
  if (state.balance < amount) return speak(agent, 'Not enough balance.');
  state.balance -= amount; $('bal').textContent = state.balance.toLocaleString('en-IN');
  $('receipt').hidden = false;
  $('receipt').innerHTML = `<span class="sim">SIMULATED</span> Paid ₹${amount} to ${to}<br><small>${new Date().toLocaleTimeString('en-IN')} · Ref ORB${Date.now() % 1e6} · Confirmed by voice</small>`;
  speak(agent, `Done. Paid ${amount} rupees to ${to}. This was a simulated payment. Balance is ${state.balance}.`);
}

async function handle(text) {
  text = text.trim(); if (!text) return;
  const intent = parseIntent(text, { agents: state.agents, pendingPayment: !!state.pending, hasSuggestions: state.suggestions.length > 0 });
  if (intent.type === 'create') return createAgent(text);
  log('You', text);
  if (intent.type === 'confirm') return confirmPay();
  if (intent.type === 'cancel') { const a = state.pending.agent; state.pending = null; return speak(a, 'Okay, payment cancelled.'); }
  if (intent.type === 'createSuggestions') return createAll();
  const a = state.agents.find(x => x.name === intent.target) || state.selected;
  if (!a) return log('Orbit', 'No agents yet. Try "create a research agent for my project".');
  state.selected = a; render(); ask(a, text);
}

async function suggest() {
  const job = $('job').value.trim(); if (!job) return;
  const out = await llm([{ role: 'system', content: `${SPEC_PROMPT}\nGiven a user's work, propose exactly 3 helpful agents. Shape: {"agents":[{"name","role","system_prompt","voice"}]}.` }, { role: 'user', content: job }], true);
  let list; try { list = JSON.parse(out).agents.slice(0, 3); } catch {}
  state.suggestions = list || fallbackSuggest(job);
  $('cards').innerHTML = '';
  for (const s of state.suggestions) {
    const c = document.createElement('div'); c.className = 'card';
    c.innerHTML = '<b></b> <span></span>'; c.querySelector('b').textContent = s.name; c.querySelector('span').textContent = s.role || '';
    $('cards').append(c);
  }
  $('createAll').hidden = false;
}

function createAll() {
  state.suggestions.forEach(addAgent); state.suggestions = [];
  $('cards').innerHTML = ''; $('createAll').hidden = true;
}

// Voice in: click to start, click again (or pause) to stop.
const SR = window.SpeechRecognition || window.webkitSpeechRecognition;
let rec;
$('ptt').onclick = () => {
  audio().resume();
  if (!SR) return log('Orbit', 'Speech recognition needs Chrome. Type instead.');
  if (rec) return rec.stop();
  rec = new SR(); rec.lang = lang(); rec.interimResults = false;
  rec.onresult = e => handle(e.results[0][0].transcript);
  rec.onerror = e => log('Orbit', `Mic: ${e.error}`);
  rec.onend = () => { rec = null; $('ptt').classList.remove('on'); };
  rec.start(); $('ptt').classList.add('on');
};
$('say').onsubmit = e => { e.preventDefault(); audio().resume(); handle($('text').value); $('text').value = ''; };
$('shop').onclick = () => { audio().resume(); enterShop(); };
$('suggest').onclick = suggest;
$('createAll').onclick = createAll;
