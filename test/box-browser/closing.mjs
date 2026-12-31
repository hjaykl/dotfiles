// 600 connections whose server closes at once, of many sizes, there and back: is any short?
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
const { chromium } = createRequire(`${process.cwd()}/`)('playwright-core');
const site = createServer((q, r) => {
  let had = 0;
  q.on('data', (d) => { had += d.length; });
  q.on('end', () => {
    r.setHeader('connection', 'close'); r.setHeader('x-had', had);
    for (let left = Number(new URL(q.url, 'http://x').searchParams.get('n') ?? 0); left > 0; left -= 20000) r.write(Buffer.alloc(Math.min(20000, left), 65)); // no length said, so a short one looks whole
    r.end();
  });
}).listen(0, '127.0.0.1');
await new Promise((done) => site.on('listening', done));
const b = await chromium.launch(), p = await b.newPage();
await p.goto(`http://127.0.0.1:${site.address().port}/?n=1`);
console.log(await p.evaluate(async () => {
  let whole = 0, short = 0, failed = 0;
  for (let k = 0; k < 30; k++) await Promise.all(Array.from({ length: 20 }, async (_, i) => {
    const n = 500 + ((k * 20 + i) * 7919) % 400000;
    try {
      const r = await fetch(`/?n=${n}&k=${k}`, { method: 'POST', body: new Uint8Array(n), cache: 'no-store' });
      (await r.arrayBuffer()).byteLength === n && Number(r.headers.get('x-had')) === n ? whole++ : short++;
    } catch { failed++; }
  }));
  return `${whole} whole, ${short} short, ${failed} failed`;
}));
await b.close(); process.exit();
