// The Mac's side of a box's browser: `box` starts one for each box that has --mac-browser, and it ends with box.
//   node gate.mjs --socket PATH --log FILE --store NAME [--throwaway]
// It runs as Jacob and outside the sandbox, so it parses little and trusts nothing that a box sends. What it
// lets through is in rules.mjs; what holds when that fails is profile.sb. README.md has the whole of it.
//
// A connection's first line says what it is for. ID is made up by each run of mac-browser in the box:
//   browser ID    then Playwright's own connection, framed (vm/framed.mjs). One browser at a time for a run
//   idle ID       kept until the browser wants one of the box's ports: then that port, a line, and framed
//   state ID      one line of JSON comes back: the Mac's load, and what the run waits for
import { spawn } from 'node:child_process';
import { appendFileSync, chmodSync, rmSync } from 'node:fs';
import { createServer as http } from 'node:http';
import { createServer } from 'node:net';
import { cpus, loadavg } from 'node:os';
import { createRequire } from 'node:module';
import { duplexPair } from 'node:stream';
import { parseArgs } from 'node:util';
import { WebSocket, WebSocketServer } from 'ws';
import { refusal } from './rules.mjs';
import { command, missing, session, shaders, sweep } from './sandbox.mjs';
import { framed } from './vm/framed.mjs';

const { values } = parseArgs({ options: { socket: { type: 'string' }, log: { type: 'string' }, store: { type: 'string' }, throwaway: { type: 'boolean', default: false } } });
const MINUTES = Number(process.env.BOX_BROWSER_MINUTES || 10), MB = Number(process.env.BOX_BROWSER_MB || 6000);
const VERSION = createRequire(import.meta.url)('playwright-core/package.json').version;
const MESSAGE = 64 << 20, AHEAD = 64 << 20;
const WHY = { 93: `over ${MB} MB`, 94: `after ${MINUTES} minutes`, 96: 'something it had started outlived it, and was ended' };

// ---- the log. A box decides what is in it, so there is an end to it
let lines = 0;
const short = (text) => String(text).slice(0, 200);
function say(what, more = {}) {
  if (++lines > 5000) return;
  if (lines === 5000) what = 'no more is logged', more = {};
  appendFileSync(values.log, `${JSON.stringify({ at: new Date().toISOString(), box: values.store, what, ...more })}\n`);
}
const problem = missing() ?? (MINUTES > 0 && MINUTES <= 14 ? null : 'BOX_BROWSER_MINUTES: above 0, and 14 at most') ?? (MB > 0 ? null : 'BOX_BROWSER_MB: a number of megabytes');
if (problem) { console.error(`box: the browser's gate: ${problem}`); process.exit(1); }
sweep();
const store = shaders(values.store);

// ---- the runs of one box, by their IDs
const runs = new Map();
function runOf(id) {
  if (!runs.has(id)) runs.set(id, { id, idle: [], wanted: [], uses: 0, open: false, waiting: '' });
  return runs.get(id);
}
function lend(run, tunnel) {
  if (run.idle.length >= 64) return tunnel.destroy();
  const next = run.wanted.shift();
  if (next) return next(tunnel);
  run.idle.push(tunnel);
  tunnel.on('close', () => { const at = run.idle.indexOf(tunnel); if (at >= 0) run.idle.splice(at, 1); });
}
function borrow(run) {
  const tunnel = run.idle.shift();
  if (tunnel) return Promise.resolve(tunnel);
  return new Promise((done, fail) => {
    const timer = setTimeout(() => { run.wanted.splice(run.wanted.indexOf(give), 1); fail(new Error('the box gives no connection')); }, 10_000);
    const give = (one) => { clearTimeout(timer); done(one); };
    run.wanted.push(give);
  });
}

// ---- the browser's one way out: a SOCKS5 proxy that knows one place, the box's own localhost
const isBox = (host) => /^(127\.0\.0\.1|(.+\.)?localhost|0{31}1)$/i.test(host);
function wayOut(run) {
  const server = createServer((c) => {
    c.on('error', () => {});
    let had = Buffer.alloc(0), greeted = false;
    const more = async (data) => {
      had = Buffer.concat([had, data]);
      if (had.length > 600) return c.destroy();
      if (!greeted) {
        if (had.length < 2 || had.length < 2 + had[1]) return;
        greeted = true; had = had.subarray(2 + had[1]); c.write(Buffer.from([5, 0]));
      }
      if (had.length < 5) return;
      const size = had[3] === 1 ? 4 : had[3] === 4 ? 16 : had[4] + 1;
      if (had.length < 4 + size + 2) return;
      c.off('data', more); c.pause();
      const at = had.subarray(4, 4 + size), port = had.readUInt16BE(4 + size);
      const host = had[3] === 1 ? at.join('.') : had[3] === 4 ? at.toString('hex') : at.subarray(1).toString('latin1');
      const no = (why) => { say('refused', { to: short(`${host}:${port}`), why }); c.end(Buffer.from([5, 2, 0, 1, 0, 0, 0, 0, 0, 0])); };
      if (had[1] !== 1 || !isBox(host)) return no('not the box');
      try {
        const tunnel = await borrow(run);
        tunnel.write(`${port}\n`);
        c.write(Buffer.from([5, 0, 0, 1, 0, 0, 0, 0, 0, 0]));
        framed(tunnel, c, { mac: true });
        c.resume();
      } catch (error) { no(error.message); }
    };
    c.on('data', more);
  });
  return new Promise((done) => server.listen(0, '127.0.0.1', () => done(server)));
}

// ---- one browser: its turn for the card, its processes, its folder. All go with it
const sessions = new Set();
let ending = false;
/** Tells `made` of the session at once, and gives it when its browser is there, or has failed. */
async function start(run, made) {
  const proxy = await wayOut(run), folder = session(), began = Date.now();
  const words = command(folder, { store, proxy: proxy.address().port, mb: MB, seconds: MINUTES * 60, name: `the browser of box ${values.store.replace(/^box-/, '').slice(0, 9).replace(/-$/, '')}` });
  // Its stdin is what keeps it: when this process is gone, however it went, keep.c ends the rest.
  const env = Object.fromEntries(['PATH', 'HOME', 'USER', 'TMPDIR', 'DARKROOM_LOCK'].filter((name) => process.env[name]).map((name) => [name, process.env[name]]));
  const child = spawn(words[0], words.slice(1), { cwd: folder.own, stdio: ['pipe', 'pipe', 'pipe'], env, detached: true });
  child.stdin.on('error', () => {});
  const it = { opened: 0, counts: {}, refused: 0 };
  let said = '', out = '';
  // Until its turn nobody reads its stdin: then it is a place in the line, which a signal gives up.
  it.end = () => { child.stdin.end(); if (!it.began) child.kill('SIGTERM'); };
  it.gone = new Promise((done) => {
    const over = (code) => {
      sessions.delete(it); proxy.close(); folder.remove();
      const peak = /^keep: peak (\d+) MB, left behind (\d+), still there (\d+)$/m.exec(said);
      if (WHY[code]) say('stopped', { why: WHY[code] });
      else if (!it.opened && !it.asked) say('failed', { code, said: said.slice(-1500) });
      if (peak?.[3] > 0) say('STILL THERE', { processes: Number(peak[3]), mark: folder.mark });
      say('closed', { seconds: it.opened ? (Date.now() - it.opened) / 1000 : 0, waited: ((it.opened || Date.now()) - began) / 1000, mb: Number(peak?.[1] ?? 0), refused: it.refused, counts: it.counts });
      done(WHY[code]);
    };
    child.once('error', (error) => { said += error.message; over(-1); });
    child.once('close', over);
  });
  sessions.add(it);
  made(it);
  child.stderr.on('data', (data) => {
    said = (said + data).slice(-4000);
    if (/^keep: began$/m.test(said)) it.began = true;
    const line = data.toString().trim().split('\n').findLast((one) => /^waiting for the GPU|has the GPU of/.test(one));
    if (!line) return;
    // Whose job it is stays here: the box is told only until when.
    const until = [...line.matchAll(/until (\d\d:\d\d):\d\d/g)].map((m) => m[1]).sort().at(-1);
    run.waiting = !line.startsWith('waiting') ? '' : /held by Jacob,/.test(line) ? 'Jacob is using it' : /held by the battery,/.test(line) ? "the Mac's battery is low" : `another job has it${until ? `, until ${until} at the latest` : ''}`;
  });
  it.address = await new Promise((done) => {
    child.stdout.on('data', (data) => {
      if (out === null) return;
      out = (out + data).slice(-4000);
      const at = /^ready (ws:\/\/127\.0\.0\.1:\d+\/[0-9a-f]+)$/m.exec(out)?.[1];
      if (at) { out = null; it.opened = Date.now(); say('opened', { waited: (it.opened - began) / 1000 }); done(at); }
    });
    it.gone.then(() => done(null));
  });
  run.waiting = '';
  return it;
}

// ---- Playwright's messages, each looked at
let place = Promise.resolve(); // the one place in the card's line that a box has, however many runs it makes up
const server = http((_, response) => response.writeHead(404).end());
const sockets = new WebSocketServer({ noServer: true, maxPayload: MESSAGE });
server.on('upgrade', async (request, socket, head) => {
  const { run, tunnel } = socket;
  socket.on('error', () => {});
  const no = (status, why) => {
    say('refused', { asked: 'a browser', why });
    socket.end(`HTTP/1.1 ${status} No\r\nConnection: close\r\nContent-Type: text/plain\r\nContent-Length: ${Buffer.byteLength(why)}\r\n\r\n${why}`);
  };
  const theirs = /Playwright\/(\d+\.\d+)[\d.]*/.exec(request.headers['user-agent'])?.[1];
  if (theirs !== VERSION.split('.').slice(0, 2).join('.')) return no(428, `the Mac's browser needs Playwright ${VERSION}, and this is ${theirs ?? 'something else'}`);
  // From here on its script can leave at any moment, whatever is waited for.
  let it, left = tunnel.destroyed || socket.left === true;
  const leave = () => { left = true; if (it) { it.asked = true; it.end(); } };
  socket.leave = leave;
  tunnel.on('close', leave);
  // One that is closing goes first.
  for (let i = 0; run.open && !left && i < 60; i++) await new Promise((done) => setTimeout(done, 50));
  if (left) return socket.destroy();
  if (run.open) return no(409, 'this run has a browser open already, and gets one at a time: close it first, or use more contexts in it (for Playwright Test: --workers=1)');
  run.open = true;
  const before = place;
  let free;
  place = new Promise((done) => { free = done; });
  run.waiting = 'another run in this box has it, or is in line for it';
  await before;
  run.waiting = '';
  if (left || ending) { run.open = false; free(); return socket.destroy(); }
  try { await start(run, (one) => { it = one; it.gone.then(free); if (left) leave(); }); } catch (error) { run.open = false; if (!it) free(); say('failed', { said: short(error.message) }); return no(500, 'the browser did not start: its reason is in the log on the Mac'); }
  it.gone.then(() => { run.open = false; run.waiting = ''; });
  if (!it.address) return left ? socket.destroy() : no(503, 'no turn on the graphics card, or the browser did not start: its reason is in the log on the Mac');
  if (left) { it.asked = true; it.end(); return socket.destroy(); }
  sockets.handleUpgrade(request, socket, head, (box) => relay(box, it));
});

function relay(box, it) {
  const far = new WebSocket(it.address, { maxPayload: 256 << 20, perMessageDeflate: false });
  const types = new Map([['', 'Root']]), early = [];
  const over = () => { it.asked = true; it.end(); far.terminate(); box.terminate(); };
  // A side that doesn't read makes the other wait, and not this process grow.
  const pass = (to, from, text) => {
    if (to.readyState !== WebSocket.OPEN) return;
    to.send(text);
    if (to.bufferedAmount < AHEAD || from.isPaused) return;
    from.pause();
    const timer = setInterval(() => { if (to.bufferedAmount < AHEAD || to.readyState !== WebSocket.OPEN) { clearInterval(timer); from.resume(); } }, 20);
  };
  far.on('message', (data) => {
    const text = data.toString();
    if (text.includes('"__create__"')) { const m = JSON.parse(text); if (m.method === '__create__') types.set(m.params.guid, m.params.type); }
    else if (text.includes('"__dispose__"')) { const m = JSON.parse(text); if (m.method === '__dispose__') types.delete(m.guid); }
    pass(box, far, text);
  });
  const ask = (data) => {
    let m;
    try { m = JSON.parse(data.toString()); } catch { return over(); }
    if (m === null || typeof m !== 'object' || typeof m.guid !== 'string' || typeof m.method !== 'string') return over();
    if (m.method === '__waitInfo__') return; // for Playwright's own log only
    const { id, guid, method, params, metadata } = m, type = types.get(guid) ?? 'unknown', why = refusal(type, method, params);
    if (why) {
      it.refused++;
      say('refused', { asked: short(why) });
      return void box.send(JSON.stringify({ id, error: { error: { name: 'Error', message: `the Mac's browser doesn't allow ${short(why)}` } } }));
    }
    it.counts[`${type}.${method}`] = (it.counts[`${type}.${method}`] ?? 0) + 1;
    pass(far, box, JSON.stringify({ id, guid, method, params, metadata })); // what was looked at is what is sent
  };
  box.on('message', (data) => (far.readyState === WebSocket.OPEN ? ask(data) : early.push(data)));
  far.on('open', () => early.splice(0).forEach(ask));
  for (const one of [far, box]) { one.on('error', () => {}); one.on('close', over); }
  it.gone.then((why) => {
    if (why && box.readyState === WebSocket.OPEN) box.close(1011, `the Mac ended this browser: ${why}`);
    over();
  });
}

// ---- the box's one socket
const door = createServer((tunnel) => {
  tunnel.on('error', () => {});
  let had = Buffer.alloc(0);
  const timer = setTimeout(() => tunnel.destroy(), 10_000);
  const first = (data) => {
    had = Buffer.concat([had, data]);
    const end = had.indexOf(10);
    if (end < 0 && had.length < 100) return;
    clearTimeout(timer); tunnel.off('data', first); tunnel.pause();
    const [, what, id] = /^(browser|idle|state) ([0-9a-f]{16})$/.exec(had.subarray(0, Math.max(end, 0)).toString('latin1')) ?? [];
    if (!what) return tunnel.destroy();
    const run = runOf(id), rest = had.subarray(end + 1);
    run.uses++;
    tunnel.on('close', () => { if (!--run.uses) runs.delete(id); });
    if (what === 'state') { tunnel.write(`${JSON.stringify({ load: loadavg(), cores: cpus().length, waiting: run.waiting })}\n`); tunnel.resume(); return; }
    if (what === 'idle') { if (rest.length) return tunnel.destroy(); tunnel.resume(); return lend(run, tunnel); }
    const [near, far] = duplexPair();
    Object.assign(near, { run, tunnel });
    server.emit('connection', near);
    framed(tunnel, far, { mac: true, had: rest, ended: () => { near.left = true; near.leave?.(); } });
    tunnel.resume();
  };
  tunnel.on('data', first);
});
door.maxConnections = 256;
rmSync(values.socket, { force: true });
door.listen(values.socket, () => { chmodSync(values.socket, 0o600); console.log('ready'); });

process.on('uncaughtException', (error) => { say('failed', { said: String(error.stack).slice(0, 1500) }); end(); });
async function end() {
  if (ending) return;
  ending = true;
  door.close();
  for (const it of sessions) { it.asked = true; it.end(); }
  await Promise.race([Promise.all([...sessions].map((it) => it.gone)), new Promise((done) => setTimeout(done, 12_000))]);
  if (values.throwaway) store.remove();
  process.exit();
}
for (const signal of ['SIGTERM', 'SIGHUP', 'SIGINT']) process.on(signal, end);
const parent = process.ppid;
setInterval(() => { if (process.ppid !== parent) end(); }, 500); // box is gone
process.stdout.on('error', () => {});
