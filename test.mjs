import assert from 'node:assert/strict';
import { parseIntent, sanitizeSpec, fallbackSpec, fallbackSuggest } from './public/logic.js';

const agents = [{ name: 'Finance', direction: 'left' }, { name: 'Research', direction: 'front' }];
assert.equal(parseIntent('create a research agent for my project').type, 'create');
assert.equal(parseIntent('ek finance agent banao').type, 'create');
assert.equal(parseIntent('haan', { pendingPayment: true }).type, 'confirm');
assert.equal(parseIntent('yes', { pendingPayment: false }).type, 'ask');
assert.equal(parseIntent('nahi', { pendingPayment: true }).type, 'cancel');
assert.equal(parseIntent('create them', { hasSuggestions: true }).type, 'createSuggestions');
assert.equal(parseIntent('left agent, what is my balance', { agents }).target, 'Finance');
assert.equal(parseIntent('research, find news', { agents }).target, 'Research');

const s = sanitizeSpec({ name: '<script>X', direction: 'left', voice: 'evil' }, ['left']);
assert.equal(s.name, 'scriptX'); assert.notEqual(s.direction, 'left'); assert.ok(s.voice !== 'evil');
assert.equal(sanitizeSpec(null).name, 'Helper');
assert.equal(fallbackSpec('create a research agent').name, 'Research');
assert.equal(fallbackSpec('create a cricket agent').name, 'Cricket');
assert.deepEqual(fallbackSuggest('I run a kirana store').map(a => a.name), ['Inventory', 'Finance', 'Supplier']);
console.log('ok');
assert.equal(parseIntent('हाँ', { pendingPayment: true }).type, 'confirm');
assert.equal(parseIntent('नहीं', { pendingPayment: true }).type, 'cancel');
assert.equal(parseIntent('nap time', { pendingPayment: true }).type, 'ask');
assert.equal(parseIntent('एक रिसर्च एजेंट बनाओ').type, 'create');
console.log('hindi ok');
