// Opens a browser and stays: node hold.mjs [memory|NAME]. With NAME, its own site says that, on a port both boxes use.
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
const [what = ''] = process.argv.slice(2), { chromium } = createRequire(`${process.cwd()}/`)('playwright-core');
const site = createServer((_, r) => r.end(`<title>${what}</title>`)).listen(8123, '127.0.0.1');
await new Promise((done) => site.on('listening', done));
const b = await chromium.launch(), began = Date.now(), gone = () => { console.log('it went'); process.exit(); }, p = await b.newPage();
b.on('disconnected', gone);
await p.goto('http://localhost:8123/');
console.log(`open ${await p.title()}`);
if (what === 'memory') await p.evaluate(async () => { window.k = []; for (let i = 0; i < 80; i++) { k.push(new Uint8Array(50 << 20).fill(7)); await new Promise((r) => setTimeout(r, 50)); } }).catch(() => {});
else if (what) { while (Date.now() - began < 3000) { if ((await p.reload(), await p.title()) !== what) console.log('ANOTHER SITE'); } b.off('disconnected', gone); await b.close(); process.exit(); }
