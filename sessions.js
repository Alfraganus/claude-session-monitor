// Claude Code sessiyalarini diskdan o'qiydi. Hech narsa yozmaydi.
//   ~/.claude/sessions/<pid>.json       - ochiq jarayonlar va ularning holati (busy/idle)
//   ~/.claude/projects/*/<id>.jsonl     - suhbat yozuvi: topshiriqlar, tool'lar, reja
//   <desktop>/claude-code-sessions/...  - desktop app'dagi nom, arxiv belgisi va havola id'si
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const DAYS = Number(process.env.MONITOR_DAYS) || 7;
const CLAUDE_DIR = process.env.CLAUDE_CONFIG_DIR || path.join(os.homedir(), '.claude');
const MAX_PROMPTS = 50;

// ---------- Suhbat yozuvini tahlil qilish ----------

function newTranscript() {
  return {
    prompts: [], title: null, cwd: null, entrypoint: null, lastAt: 0,
    activity: null, pending: new Map(), plan: null, planFresh: false,
    wrap: null, error: null, reply: null,
  };
}

const clip = (s, n) => (s.length > n ? s.slice(0, n - 1).trimEnd() + '…' : s);
const base = (p) => String(p || '').split(/[\\/]/).filter(Boolean).pop() || '';

function textOf(content) {
  if (typeof content === 'string') return content;
  if (!Array.isArray(content)) return '';
  return content.filter((b) => b.type === 'text').map((b) => b.text).join('\n');
}

function cleanPrompt(raw) {
  return raw
    .replace(/<system-reminder>[\s\S]*?<\/system-reminder>/g, '')
    .replace(/<\/?pasted_content[^>]*>/g, '')
    .replace(/@"([^"]+)"/g, (_, p) => '@' + base(p))
    .trim();
}

function describeTool(name, input = {}) {
  const file = base(input.file_path || input.notebook_path);
  switch (name) {
    case 'Bash':
    case 'PowerShell': return 'Buyruq: ' + clip(input.description || input.command || '', 140);
    case 'Read': return "O'qiyapti: " + file;
    case 'Edit':
    case 'NotebookEdit': return "O'zgartiryapti: " + file;
    case 'Write': return 'Yozyapti: ' + file;
    case 'Grep':
    case 'Glob': return 'Qidiryapti: ' + clip(input.pattern || '', 80);
    case 'WebSearch': return 'Internetdan qidiryapti: ' + clip(input.query || '', 80);
    case 'WebFetch': return "Sahifa o'qiyapti: " + clip(input.url || '', 80);
    case 'Agent':
    case 'Task': return 'Yordamchi agent: ' + clip(input.description || '', 80);
    case 'Skill': return 'Skill: ' + (input.skill || '');
    default: return name.replace(/^mcp__/, '').replace(/__/g, ' › ').replace(/_/g, ' ');
  }
}

// Foydalanuvchi javobisiz davom etmaydigan tool'lar.
function questionOf(name, input = {}) {
  if (name === 'AskUserQuestion') return input.questions?.[0]?.question || 'Savol berdi';
  if (name === 'ExitPlanMode') return 'Rejani tasdiqlashingizni kutyapti';
  if (name.endsWith('__start_session') && input.initiation === 'offer') {
    return `"${input.title}" uchun yangi sessiya ochilsinmi?`;
  }
  return null;
}

function applyPlan(t, input) {
  if (Array.isArray(input.items)) {
    t.plan = input.items.map((i) => ({ text: i.content, status: i.status }));
  }
  if (!t.plan) return;
  if (input.advance) {
    const cur = t.plan.findIndex((i) => i.status === 'in_progress');
    if (cur >= 0) t.plan[cur].status = 'completed';
    const next = t.plan.find((i) => i.status === 'pending');
    if (next) next.status = 'in_progress';
  }
  for (const n of input.done || []) if (t.plan[n - 1]) t.plan[n - 1].status = 'completed';
  if (input.start && t.plan[input.start - 1]) t.plan[input.start - 1].status = 'in_progress';
  t.planFresh = true;
}

function addPrompt(t, raw, at) {
  const text = cleanPrompt(raw);
  if (!text || /^<[a-z-]+[ >]/.test(text) || text.startsWith('[Request interrupted')) return;
  t.prompts.push({ text: clip(text, 600), at });
  if (t.prompts.length > MAX_PROMPTS) t.prompts.shift();
  t.planFresh = false; // eski topshiriqning rejasi yangisiga tegishli emas
  t.wrap = t.error = t.activity = t.reply = null;
}

function applyEntry(t, d) {
  if (d.type === 'custom-title') { t.title = d.customTitle; return; }
  if (d.isSidechain) return;
  const at = Date.parse(d.timestamp) || 0;

  if (d.type === 'attachment') {
    // Sessiya ishlab turganda yuborilgan xabar
    const a = d.attachment;
    const human = !a?.origin || a.origin.kind === 'human';
    if (a?.type === 'queued_command' && a.commandMode === 'prompt' && human && !a.isMeta) {
      addPrompt(t, textOf(a.prompt), at);
    }
    return;
  }
  if (d.type !== 'user' && d.type !== 'assistant') return;

  if (at > t.lastAt) t.lastAt = at;
  if (d.cwd) t.cwd = d.cwd;
  if (d.entrypoint) t.entrypoint = d.entrypoint;
  const content = d.message?.content;

  if (d.type === 'user') {
    const results = Array.isArray(content) ? content.filter((b) => b.type === 'tool_result') : [];
    for (const r of results) t.pending.delete(r.tool_use_id);
    const human = !d.origin || d.origin.kind === 'human';
    if (!results.length && human && !d.isMeta && !d.isCompactSummary) {
      const raw = textOf(content);
      if (raw.startsWith('[Request interrupted')) t.pending.clear();
      addPrompt(t, raw, at);
    }
    return;
  }

  if (!Array.isArray(content)) return;
  t.error = d.isApiErrorMessage ? clip(textOf(content), 200) : null;
  for (const b of content) {
    if (b.type === 'text' && b.text.trim()) t.reply = clip(b.text.trim(), 300);
    if (b.type !== 'tool_use') continue;
    if (b.name.endsWith('__update_plan')) applyPlan(t, b.input);
    else if (b.name === 'TodoWrite') applyPlan(t, { items: b.input.todos });
    else if (b.name.endsWith('__wrap_up')) {
      t.wrap = { recap: b.input.recap || null, ask: b.input.ask || null };
      for (const i of t.plan || []) i.status = 'completed';
    } else {
      t.activity = { text: describeTool(b.name, b.input), at };
      t.pending.set(b.id, questionOf(b.name, b.input));
    }
  }
}

// ---------- Holat ----------

// proc - ochiq jarayon yozuvi yoki null (sessiya yopiq)
function stateOf(t, proc) {
  const question = [...t.pending.values()].find(Boolean);
  if (question) return { state: 'waiting', reason: question };
  if (proc?.status === 'busy') return { state: 'busy' };
  if (proc?.status && proc.status !== 'idle') {
    return { state: 'waiting', reason: proc.waitingFor || 'Javobingizni kutyapti' };
  }
  if (t.error) return { state: 'waiting', reason: "Xato bilan to'xtadi: " + t.error };
  if (t.wrap?.ask) return { state: 'waiting', reason: t.wrap.ask };
  return { state: 'free' };
}

// ---------- Diskdan o'qish ----------

const list = (dir) => { try { return fs.readdirSync(dir); } catch { return []; } };
const stat = (f) => { try { return fs.statSync(f); } catch { return null; } };

class Store {
  constructor() {
    this.files = new Map();   // sessionId -> { file, offset, rest, t }
    this.desktop = new Map(); // fayl -> { mtime, meta }
    this.desktopDirs = [];
    this.lastDiscover = 0;
  }

  discover(liveIds) {
    const since = Date.now() - DAYS * 864e5;
    const projects = path.join(CLAUDE_DIR, 'projects');
    for (const dir of list(projects)) {
      for (const name of list(path.join(projects, dir))) {
        if (!name.endsWith('.jsonl')) continue;
        const id = name.slice(0, -6);
        if (this.files.has(id)) continue;
        const file = path.join(projects, dir, name);
        const st = stat(file);
        if (st && (st.mtimeMs > since || liveIds.has(id))) {
          this.files.set(id, { file, offset: 0, rest: Buffer.alloc(0), t: newTranscript() });
        }
      }
    }
    const local = process.env.LOCALAPPDATA;
    const roots = [
      process.env.APPDATA && path.join(process.env.APPDATA, 'Claude'),
      path.join(os.homedir(), 'Library', 'Application Support', 'Claude'),
      ...(local ? list(path.join(local, 'Claude-Data')).map((d) => path.join(local, 'Claude-Data', d)) : []),
    ].filter(Boolean).map((r) => path.join(r, 'claude-code-sessions'));
    this.desktopDirs = roots.flatMap((r) =>
      list(r).flatMap((a) => list(path.join(r, a)).map((b) => path.join(r, a, b))));
  }

  // Faqat fayl oxiriga qo'shilgan qismni o'qiydi.
  tail(rec) {
    const st = stat(rec.file);
    if (!st || st.size === rec.offset) return;
    if (st.size < rec.offset) Object.assign(rec, { offset: 0, rest: Buffer.alloc(0), t: newTranscript() });
    const buf = Buffer.alloc(st.size - rec.offset);
    const fd = fs.openSync(rec.file, 'r');
    let n;
    try { n = fs.readSync(fd, buf, 0, buf.length, rec.offset); } finally { fs.closeSync(fd); }
    rec.offset += n;
    const data = Buffer.concat([rec.rest, buf.subarray(0, n)]);
    const end = data.lastIndexOf(10) + 1; // yarim yozilgan qator keyingi safarga qoladi
    rec.rest = Buffer.from(data.subarray(end));
    for (const line of data.toString('utf8', 0, end).split('\n')) {
      if (!line) continue;
      try { applyEntry(rec.t, JSON.parse(line)); } catch { /* buzilgan qator */ }
    }
  }

  readDesktop() {
    const byCli = new Map();
    for (const dir of this.desktopDirs) {
      for (const name of list(dir)) {
        if (!/^local_.*\.json$/.test(name)) continue;
        const file = path.join(dir, name);
        const st = stat(file);
        if (!st) continue;
        let c = this.desktop.get(file);
        if (!c || c.mtime !== st.mtimeMs) {
          try {
            const { sessionId, cliSessionId, title, isArchived } = JSON.parse(fs.readFileSync(file, 'utf8'));
            c = { mtime: st.mtimeMs, meta: { sessionId, cliSessionId, title, isArchived } };
            this.desktop.set(file, c);
          } catch { if (!c) continue; }
        }
        byCli.set(c.meta.cliSessionId, c.meta);
      }
    }
    return byCli;
  }

  readProcesses() {
    const dir = path.join(CLAUDE_DIR, 'sessions');
    const live = new Map();
    for (const name of list(dir)) {
      if (!/^\d+\.json$/.test(name)) continue;
      try {
        const p = JSON.parse(fs.readFileSync(path.join(dir, name), 'utf8'));
        try { process.kill(p.pid, 0); } catch (e) { if (e.code !== 'EPERM') continue; }
        live.set(p.sessionId, p);
      } catch { /* yozilayotgan fayl */ }
    }
    return live;
  }

  snapshot() {
    const live = this.readProcesses();
    const unknownLive = [...live.keys()].some((id) => !this.files.has(id));
    if (unknownLive || Date.now() - this.lastDiscover > 5000) {
      this.discover(new Set(live.keys()));
      this.lastDiscover = Date.now();
    }
    const desktop = this.readDesktop();
    const since = Date.now() - DAYS * 864e5;
    const out = [];
    for (const [id, rec] of this.files) {
      try { this.tail(rec); } catch { /* fayl band, keyingi safar */ }
      const t = rec.t;
      const proc = live.get(id) || null;
      const meta = desktop.get(id);
      if (meta?.isArchived || !t.prompts.length) continue;
      if (!proc && t.lastAt < since) continue;
      const last = t.prompts[t.prompts.length - 1];
      const { state, reason } = stateOf(t, proc);
      const cwd = proc?.cwd || t.cwd || '';
      out.push({
        id,
        title: meta?.title || proc?.name || t.title || clip(t.prompts[0].text, 60),
        project: base(cwd),
        cwd,
        state,
        reason: reason || null,
        open: Boolean(proc),
        since: state === 'busy' ? last.at : t.lastAt,
        activity: state === 'busy' ? t.activity : null,
        plan: t.planFresh ? t.plan : null,
        result: state === 'busy' ? null : t.wrap?.recap || t.reply,
        prompts: t.prompts,
        link: meta ? 'claude://claude.ai/epitaxy/' + meta.sessionId : null,
      });
    }
    return out.sort((a, b) => b.since - a.since);
  }
}

module.exports = { Store, newTranscript, applyEntry, stateOf };
