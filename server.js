const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const { spawn } = require('node:child_process');
const { Store } = require('./sessions');

const PORT = Number(process.env.PORT) || 4317;
const URL_ = `http://localhost:${PORT}`;
const store = new Store();
const clients = new Set();
let last = '';

function tick() {
  let json;
  try { json = JSON.stringify(store.snapshot()); } catch (e) { console.error(e); return; }
  if (json === last) return;
  last = json;
  for (const res of clients) res.write(`data: ${json}\n\n`);
}

const server = http.createServer((req, res) => {
  // Suhbatlar shaxsiy: begona domen orqali kelgan so'rovlarni rad etamiz (DNS rebinding).
  if (![`localhost:${PORT}`, `127.0.0.1:${PORT}`].includes(req.headers.host)) {
    res.writeHead(403).end();
    return;
  }
  if (req.url === '/events') {
    res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store' });
    res.write(`data: ${last || '[]'}\n\n`);
    clients.add(res);
    req.on('close', () => clients.delete(res));
    return;
  }
  if (req.url === '/') {
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
    res.end(fs.readFileSync(path.join(__dirname, 'index.html')));
    return;
  }
  res.writeHead(404).end();
});

function openWindow() {
  if (!process.argv.includes('--open')) return;
  // Edge'da alohida oyna (manzil qatorisiz)
  spawn('cmd', ['/c', 'start', '', 'msedge', `--app=${URL_}`], { stdio: 'ignore', windowsHide: true });
}

server.on('error', (e) => {
  if (e.code !== 'EADDRINUSE') throw e;
  console.log(`${PORT}-port band: monitor allaqachon ishlayotgan bo'lishi mumkin. ${URL_}`);
  openWindow();
});

server.listen(PORT, '127.0.0.1', () => {
  tick();
  setInterval(tick, 1000);
  console.log(`Sessiya monitori: ${URL_}  (to'xtatish: Ctrl+C)`);
  openWindow();
});
