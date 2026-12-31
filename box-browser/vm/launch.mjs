// Loaded by mac-browser into each node of its command: chromium.launch() gives the Mac's browser, and
// os.loadavg() the Mac's load.
import { readFileSync } from 'node:fs';
import { createRequire, syncBuiltinESMExports } from 'node:module';
import os from 'node:os';
import { basename, join } from 'node:path';
import { isMainThread } from 'node:worker_threads';

const { MAC_BROWSER, MAC_LOAD } = process.env, inBox = os.loadavg;
os.loadavg = () => { try { return JSON.parse(readFileSync(MAC_LOAD, 'utf8')); } catch { return inBox(); } };
syncBuiltinESMExports();

function use(chromium) {
  if (!chromium || chromium.launch.isMac) return;
  chromium.launch = async (options = {}) => {
    const odd = (options.args ?? []).filter((arg) => arg !== '--use-angle=metal');
    if (odd.length) console.error(`mac-browser: left out, as the Mac's browser has fixed options: ${odd.join(' ')}`);
    try { return await chromium.connect(MAC_BROWSER, { timeout: 0, slowMo: options.slowMo }); } catch (error) {
      const why = /\d{3} No\s+([^]*?)(\n\s*Call log|$)/.exec(error.message)?.[1]?.trim();
      throw why ? new Error(`mac-browser: ${why}`) : error;
    }
  };
  chromium.launch.isMac = true;
  for (const name of ['launchPersistentContext', 'launchServer', 'connectOverCDP']) {
    chromium[name] = async () => { throw new Error(`mac-browser: no ${name} on the Mac's browser: use launch()`); };
  }
}
if (isMainThread && MAC_BROWSER && !['npm', 'npx', 'npm-cli.js', 'npx-cli.js'].includes(basename(process.argv[1] ?? 'npm'))) {
  // The project's own, whether it is the command's folder or the script's.
  for (const from of new Set([join(process.cwd(), '/'), process.argv[1]])) {
    for (const name of ['playwright', 'playwright-core']) {
      try { use(createRequire(from)(name).chromium); } catch (error) { if (error.code !== 'MODULE_NOT_FOUND') throw error; }
    }
  }
}
