// Pure logic shared by the browser and test.mjs. No DOM here.
export const SLOTS = {
  front: [0, 0, -2], left: [-2, 0, 0], right: [2, 0, 0], behind: [0, 0, 2], up: [0, 2, -0.5],
};
export const SPEAKERS = ['rahul', 'priya', 'kavya', 'rohan', 'neha', 'amit', 'shruti'];
export const MAX_AGENTS = 5;

const TEMPLATES = {
  research: { name: 'Research', role: 'Finds and summarises information', system_prompt: 'You are Research, a concise research agent. Answer with key facts in 2 sentences.' },
  finance: { name: 'Finance', role: 'Tracks wallet and payments (simulated)', system_prompt: 'You are Finance, a careful money agent. Payments are simulated. Always ask for spoken confirmation before paying. Keep replies to 2 sentences.' },
  planning: { name: 'Planning', role: 'Plans the day and tasks', system_prompt: 'You are Planning, a calm planner. Give short step lists. Ask Finance about money when needed.' },
  study: { name: 'Study', role: 'Explains topics and quizzes', system_prompt: 'You are Study, a patient tutor for a college student. Explain simply in 2 sentences.' },
  inventory: { name: 'Inventory', role: 'Tracks shop stock', system_prompt: 'You are Inventory for a kirana store. Track stock and warn when items run low. 2 sentences.' },
  supplier: { name: 'Supplier', role: 'Talks to wholesalers and orders stock', system_prompt: 'You are Supplier for a kirana store. Draft orders to wholesalers. 2 sentences.' },
  health: { name: 'Health', role: 'Medicine reminders and wellbeing', system_prompt: 'You are Health, a gentle reminder agent. You do not diagnose. 2 sentences.' },
};

// Turn whatever the LLM (or a user) produced into a safe spec. Trust boundary.
export function sanitizeSpec(raw, taken = [], i = 0) {
  const s = raw && typeof raw === 'object' ? raw : {};
  const name = String(s.name || 'Helper').replace(/[^\p{L}\p{N} ]/gu, '').trim().slice(0, 20) || 'Helper';
  const free = Object.keys(SLOTS).filter(d => !taken.includes(d));
  const direction = free.includes(s.direction) ? s.direction : free[0];
  return {
    name,
    role: String(s.role || '').slice(0, 80),
    system_prompt: String(s.system_prompt || `You are ${name}, a helpful agent. Reply in 2 short sentences.`).slice(0, 1000),
    voice: SPEAKERS.includes(s.voice) ? s.voice : SPEAKERS[(taken.length + i) % SPEAKERS.length],
    direction,
  };
}

export function fallbackSpec(text) {
  const t = text.toLowerCase();
  const key = Object.keys(TEMPLATES).find(k => t.includes(k))
    || (/paisa|pay|money|wallet/.test(t) && 'finance')
    || (/padhai|exam|college/.test(t) && 'study');
  if (key) return { ...TEMPLATES[key] };
  const m = t.match(/(?:create|make|add|banao)\s+(?:an?\s+)?(\w+)\s+agent/);
  const name = m ? m[1][0].toUpperCase() + m[1].slice(1) : 'Helper';
  return { name, role: `${name} helper`, system_prompt: `You are ${name}. Reply in 2 short sentences.` };
}

export function fallbackSuggest(job) {
  const t = job.toLowerCase();
  const keys = /kirana|shop|store|dukaan|business/.test(t) ? ['inventory', 'finance', 'supplier']
    : /student|college|school|exam/.test(t) ? ['study', 'planning', 'finance']
    : ['planning', 'research', 'finance'];
  return keys.map(k => ({ ...TEMPLATES[k] }));
}

export const FINANCE_PRESET = TEMPLATES.finance;

// Decide what a user utterance means. agents: [{name, direction}]
export function parseIntent(text, { agents = [], pendingPayment = false, hasSuggestions = false } = {}) {
  const t = text.toLowerCase().trim();
  if (pendingPayment && /^(yes|yeah|haan|haa|ha|han|ji|ok|okay|confirm|pay|kar do|हाँ|हां|हा|जी|ठीक)(?![a-z])/.test(t)) return { type: 'confirm' };
  if (pendingPayment && /^(no|nahi|nahin|na|cancel|mat|नहीं|नही|ना|मत)(?![a-z])/.test(t)) return { type: 'cancel' };
  if (hasSuggestions && /(create|banao|make).*(them|all|sab)|sab banao/.test(t)) return { type: 'createSuggestions' };
  if (/(create|make|add|spawn|banao|bana do).*(agent|एजेंट)|(agent|एजेंट).*(banao|bana do|बनाओ|बना दो)/.test(t)) return { type: 'create', text };
  const byName = agents.find(a => t.includes(a.name.toLowerCase()));
  const byDir = agents.find(a => new RegExp(`\\b${a.direction}\\b`).test(t));
  const target = byName || byDir;
  return { type: 'ask', target: target?.name, text };
}
