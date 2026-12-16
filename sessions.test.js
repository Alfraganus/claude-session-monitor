const test = require('node:test');
const assert = require('node:assert/strict');
const { newTranscript, applyEntry, stateOf } = require('./sessions');

const ts = '2026-01-01T00:00:00.000Z';
const user = (content, extra) => ({ type: 'user', timestamp: ts, message: { content }, ...extra });
const tool = (id, name, input = {}) => ({
  type: 'assistant', timestamp: ts, message: { content: [{ type: 'tool_use', id, name, input }] },
});
const result = (id) => user([{ type: 'tool_result', tool_use_id: id, content: 'ok' }]);
const run = (...entries) => {
  const t = newTranscript();
  for (const e of entries) applyEntry(t, e);
  return t;
};
const busy = { status: 'busy' };
const idle = { status: 'idle' };

test("faqat odam yozgan xabar topshiriq bo'ladi", () => {
  const t = run(
    user('birinchi ish'),
    user('ichki', { isMeta: true }),
    user('<command-name>/clear</command-name>'),
    user('boshqa sessiyadan', { origin: { kind: 'peer' } }),
    user('[Request interrupted by user]'),
    user('yordamchi', { isSidechain: true }),
    user([{ type: 'text', text: 'ikkinchi ish' }], { origin: { kind: 'human' } }),
  );
  assert.deepEqual(t.prompts.map((p) => p.text), ['birinchi ish', 'ikkinchi ish']);
});

test('band / bo\'sh / yopiq', () => {
  const t = run(user('ish'), tool('a', 'Bash', { description: 'Run tests' }));
  assert.equal(stateOf(t, busy).state, 'busy');
  assert.equal(t.activity.text, 'Buyruq: Run tests');
  assert.equal(stateOf(t, idle).state, 'free');
  assert.equal(stateOf(t, null).state, 'free');
});

test('javobsiz savol kutish holatini beradi, javobdan keyin davom etadi', () => {
  const t = run(user('ish'), tool('q', 'AskUserQuestion', { questions: [{ question: 'Qaysi biri?' }] }));
  assert.deepEqual(stateOf(t, busy), { state: 'waiting', reason: 'Qaysi biri?' });
  applyEntry(t, result('q'));
  assert.equal(stateOf(t, busy).state, 'busy');
});

test('wrap_up savoli yangi topshiriqqacha turadi', () => {
  const t = run(user('ish'), tool('w', 'mcp__ccd_turn__wrap_up', { recap: 'Tayyor', ask: 'Commit qilaymi?' }));
  assert.deepEqual(stateOf(t, idle), { state: 'waiting', reason: 'Commit qilaymi?' });
  applyEntry(t, user('ha'));
  assert.equal(stateOf(t, idle).state, 'free');
});

test('reja qadamlari', () => {
  const plan = 'mcp__ccd_turn__update_plan';
  const items = ['in_progress', 'pending', 'pending'].map((status, i) => ({ content: 's' + i, status }));
  const t = run(user('ish'), tool('1', plan, { items }), tool('2', plan, { advance: true }));
  assert.deepEqual(t.plan.map((i) => i.status), ['completed', 'in_progress', 'pending']);
  applyEntry(t, tool('3', plan, { done: [2], start: 3 }));
  assert.deepEqual(t.plan.map((i) => i.status), ['completed', 'completed', 'in_progress']);
  applyEntry(t, user('yangi ish'));
  assert.equal(t.planFresh, false);
});
