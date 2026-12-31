#!/usr/bin/env node
// In a box: mac-browser COMMAND...
// Runs a command whose Playwright gets its Chromium from the Mac, drawn on the Mac's real graphics card.
import { spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { mkdtempSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { connect, createServer } from 'node:net';
import { constants, tmpdir } from 'node:os';
import { join } from 'node:path';
import { framed } from './framed.mjs';

const HELP = `mac-browser COMMAND...   such as: mac-browser npm run browser

Runs it with the Mac's real graphics card. In it, Playwright's chromium.launch() gives a browser that runs
on the Mac and reaches this box's localhost, and nothing else: no web, no other machine.
- A script needs no change. Its launch options are left out: that browser's are fixed (Metal, WebGPU, no window).
- One browser at a time, and it waits for its turn on the card, so launch before you start a clock.
- It ends after some minutes, 10 unless the Mac says otherwise, or when it takes too much memory.
- os.loadavg() gives the Mac's load, not this box's: what is measured depends on that one.
- WebKit, Firefox and launchPersistentContext aren't there. Files go in and out as bytes: setInputFiles,
  screenshots and download.saveAs() work with this box's own files.
- Without a launch(): chromium.connect(process.env.MAC_BROWSER).`;
const words = process.argv.slice(2);
if (!words.length || /^(-h|--help|help)$/.test(words[0])) { console.log(HELP); process.exit(words.length ? 0 : 2); }

const SOCKET = process.env.MAC_BROWSER_SOCKET || '/run/browser.sock', ID = randomBytes(8).toString('hex');
const tell = (text) => console.error(`mac-browser: ${text}`);
let playwright = 0;

// The Mac's load, and what this run waits for.
const state = () => new Promise((done, fail) => {
  const c = connect(SOCKET, () => c.write(`state ${ID}\n`));
  let had = '';
  c.setTimeout(5000, () => c.destroy());
  c.on('data', (data) => { had += data; if (had.endsWith('\n')) { done(JSON.parse(had)); c.destroy(); } });
  c.on('error', fail); c.on('close', () => fail(new Error('no answer')));
});
const now = await state().catch((error) => {
  tell(error.code === 'ENOENT' ? "this box has no browser on the Mac: it is made with one by `box … --mac-browser`"
    : `the Mac's side doesn't answer (${error.message}). It is there while box runs in its terminal`);
  process.exit(1);
});
const folder = mkdtempSync(join(tmpdir(), 'mac-browser-')), load = join(folder, 'load');
const keep = ({ load: numbers }) => { writeFileSync(`${load}.new`, JSON.stringify(numbers)); renameSync(`${load}.new`, load); };
keep(now);
let said = '', next;
const look = async () => {
  try {
    const it = await state();
    keep(it);
    if (it.waiting && it.waiting !== said) tell(`waiting for the Mac's graphics card: ${it.waiting}`);
    said = it.waiting;
  } catch {}
  soon(playwright ? 1000 : 5000);
};
const soon = (ms) => { clearTimeout(next); next = setTimeout(look, ms); };
soon(5000);

// Playwright connects here, and is passed on.
const server = createServer({ pauseOnConnect: true }, (c) => {
  c.setNoDelay(true); playwright++; soon(1000);
  c.on('close', () => playwright--); c.on('error', () => {});
  const tunnel = connect(SOCKET);
  tunnel.write(`browser ${ID}\n`);
  framed(tunnel, c, { mac: false });
  c.resume();
});
await new Promise((done) => server.listen(0, '127.0.0.1', done));

// The browser comes back through these, to this box's own ports. Each is used once, and some are always ready.
function wait() {
  const tunnel = connect(SOCKET);
  let used = false, had = Buffer.alloc(0);
  tunnel.write(`idle ${ID}\n`);
  tunnel.on('error', () => {});
  tunnel.on('close', () => { if (!used) setTimeout(wait, 500); });
  const first = (data) => {
    had = Buffer.concat([had, data]);
    const end = had.indexOf(10);
    if (end < 0) return;
    used = true; wait();
    tunnel.off('data', first); tunnel.pause();
    const c = connect({ port: Number(had.subarray(0, end)), host: 'localhost' }); // both 127.0.0.1 and ::1
    c.setNoDelay(true);
    framed(tunnel, c, { mac: false, had: had.subarray(end + 1) });
    tunnel.resume();
  };
  tunnel.on('data', first);
}
for (let i = 0; i < 16; i++) wait();

const child = spawn(words[0], words.slice(1), { stdio: 'inherit', env: {
  ...process.env, MAC_BROWSER: `ws://127.0.0.1:${server.address().port}/`, MAC_LOAD: load,
  NODE_OPTIONS: `${process.env.NODE_OPTIONS ?? ''} --import=${new URL('./launch.mjs', import.meta.url)}`.trim(),
} });
const over = (code) => { rmSync(folder, { recursive: true, force: true }); process.exit(code); };
child.on('error', (error) => { tell(error.code === 'ENOENT' ? `no command ${words[0]}` : error.message); over(127); });
child.on('exit', (code, signal) => over(code ?? 128 + constants.signals[signal]));
for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(signal, () => child.kill(signal));
