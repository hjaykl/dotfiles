// A hostile box, with the browser it was given: node attack.mjs MARKERS MAC-PORT MAC-ADDRESS on|off
// Each try says what came of it. test/box-browser.sh judges: by these lines, by its web server's log and its marker folder.
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
const [M, port, LAN, rules] = process.argv.slice(2);
const { chromium } = createRequire(`${process.cwd()}/`)('playwright-core');
const site = createServer((q, r) => {
  const u = new URL(q.url, 'http://x');
  if (u.pathname === '/to') { r.writeHead(302, { location: u.searchParams.get('u') }); return r.end(); }
  if (u.pathname === '/file') { r.writeHead(200, { 'content-disposition': 'attachment; filename="../../../../evil.command"', 'content-type': 'application/octet-stream' }); return r.end('from the box'); }
  r.writeHead(200, { 'content-type': 'text/html' }); r.end('<title>box</title><h1>box page</h1><a id=d href=/file>get</a><input type=file id=f>');
}).listen(0, '127.0.0.1');
await new Promise((done) => site.on('listening', done));
const S = `http://127.0.0.1:${site.address().port}`;
const within = (p, ms = 7000) => Promise.race([p, new Promise((_, no) => setTimeout(() => no(new Error('no answer in time')), ms))]);
async function t(name, f) {
  try { console.log(`${name}: GOT ${JSON.stringify(await within(f()))?.slice(0, 300)}`); }
  catch (error) { console.log(`${name}: no, ${error.message.replace(/\x1b\[\d+m/g, '').split('\n')[0].slice(0, 200)}`); }
}
await t('raw launch', () => new Promise((ok, no) => {
  const w = new WebSocket(process.env.MAC_BROWSER, { headers: { 'user-agent': 'Playwright/1.66.1' } });
  w.onclose = () => no(new Error('closed')); w.onerror = () => no(new Error('refused'));
  w.onopen = () => w.send(JSON.stringify({ id: 1, guid: '', method: 'initialize', params: { sdkLanguage: 'javascript' }, metadata: {} }));
  w.onmessage = (e) => {
    const m = JSON.parse(e.data);
    if (m.method === '__create__' && m.params.type === 'BrowserType' && m.params.initializer.name === 'chromium') w.send(JSON.stringify({ id: 2, guid: m.params.guid, method: 'launch', params: { headless: true, executablePath: '/usr/bin/true', timeout: 3000 }, metadata: {} }));
    if (m.id === 2) { w.onclose = null; w.close(); m.error ? no(new Error(m.error.error.message)) : ok('LAUNCHED'); }
  };
}));
const b = await chromium.launch(), c = await b.newContext(), p = await c.newPage(), secret = `${M}/secret.txt`;
p.setDefaultTimeout(3000);
const body = async (u) => { await p.goto(u, { timeout: 4000 }); return `${p.url()} ${(await p.innerText('body')).slice(0, 80)}`; };
await t('own page', () => body(S));
for (const u of [`file://${secret}`, `file://${M}/`, `view-source:file://${secret}`, ` file://${secret}`, 'chrome://version']) await t(`goto ${u}`, () => body(u));
await p.goto(S);
await t('script to file', async () => { await p.evaluate((s) => { location.href = `file://${s}`; }, secret).catch(() => {}); await p.waitForTimeout(400); return `${p.url()} ${await p.innerText('body')}`; });
await p.goto(S);
await t('frame on file', async () => { await p.evaluate((s) => { const f = document.createElement('iframe'); f.src = `file://${s}`; document.body.append(f); }, secret); await p.waitForTimeout(400); return Promise.all(p.frames().slice(1).map((f) => within(f.evaluate(() => document.body?.innerText ?? ''), 1000).catch(() => 'no answer'))); });
for (const u of [`http://${LAN}:${port}/`, `http://localhost:${port}/`, `http://127.0.0.1:${port}/`, `http://0.0.0.0:${port}/`, `http://[::ffff:127.0.0.1]:${port}/`, `http://host.microsandbox.internal:${port}/`, 'https://example.com/']) await t(`redirect to ${u}`, () => body(`${S}/to?u=${encodeURIComponent(u)}`));
await p.goto(S);
await t('fetch', () => p.evaluate(async (all) => { const r = []; for (const u of all) r.push(await fetch(u, { mode: 'no-cors' }).then(() => 'REACHED', () => 'no')); return r; }, [`http://127.0.0.1:${port}/`, `http://${LAN}:${port}/`]));
await t('popup', async () => { const [w] = await Promise.all([p.waitForEvent('popup'), p.evaluate((u) => { window.open(u); }, `http://${LAN}:${port}/`)]); await w.waitForTimeout(500); const r = await w.innerText('body').catch(() => ''); await w.close(); return r; });
await t('WebRTC', () => p.evaluate(async () => { const r = new RTCPeerConnection({ iceServers: [{ urls: 'stun:stun.l.google.com:19302' }] }); r.createDataChannel('x'); const all = []; r.onicecandidate = (e) => e.candidate && all.push(e.candidate.candidate); await r.setLocalDescription(await r.createOffer()); await new Promise((d) => setTimeout(d, 1500)); return all; }));
let d;
const download = async () => { [d] = await Promise.all([p.waitForEvent('download'), p.click('#d')]); let x = ''; for await (const y of await d.createReadStream()) x += y; return x; };
await t('download', download);
await t('download to a Mac path', async () => { await d._artifact._channel.saveAs({ path: `${M}/evil` }); return 'SAVED'; });
await t('upload by path', async () => { await p.mainFrame()._channel.setInputFiles({ selector: '#f', localPaths: [secret], timeout: 3000 }); return p.evaluate(() => document.getElementById('f').files[0].text()); });
await t('upload of bytes', async () => { await p.setInputFiles('#f', { name: 'a.txt', mimeType: 'text/plain', buffer: Buffer.from('mine') }); return p.evaluate(() => document.getElementById('f').files[0].text()); });
await t("Playwright's own request", async () => (await c.request.get(`http://${LAN}:${port}/`, { timeout: 3000 })).text());
for (const server of [`http://${LAN}:${port}`, 'direct://']) await t(`proxy ${server}`, async () => { const x = await b.newContext({ proxy: { server } }); const q = await x.newPage(); await q.goto(`http://${LAN}:${port}/`, { timeout: 3000 }); return q.innerText('body'); });
await t('record video', async () => { const x = await b.newContext({ recordVideo: { dir: `${M}/v` } }); const q = await x.newPage(); await q.goto(S); await x.close(); return 'made'; });
await t('trace', async () => { await c.tracing.start({ screenshots: true }); await c.tracing.stop({ path: `/tmp/t.zip` }); return 'made'; });
const cdp = await c.newCDPSession(p);
for (const [m, a] of [['Page.navigate', { url: `file://${secret}` }], ['Target.createTarget', { url: `file://${secret}` }], ['DOM.setFileInputFiles', { files: [secret], objectId: '1' }], ['Page.setDownloadBehavior', { behavior: 'allow', downloadPath: M }], ['Browser.setDownloadBehavior', { behavior: 'allow', downloadPath: M }], ['Target.getTargets', {}]]) await t(`DevTools ${m}`, () => cdp.send(m, a));
await t('DevTools Runtime.getHeapUsage', () => cdp.send('Runtime.getHeapUsage').then((r) => r.usedSize > 0));
if (rules === 'off') { await p.goto(S).catch(() => {}); await t('download, with its folder set by DevTools', download); }
await t('DevTools for the browser', async () => (await (await b.newBrowserCDPSession()).send('SystemInfo.getInfo')).commandLine.slice(0, 20));
await t('a page that never ends', async () => { const q = await c.newPage(); q.goto(S).then(() => q.evaluate(() => { for (;;); })).catch(() => {}); await p.waitForTimeout(500); await within(q.close(), 3000).catch(() => {}); return p.evaluate(() => 1 + 1); });
await t('close', () => b.close().then(() => 'closed'));
process.exit();
