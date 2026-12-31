// Starts evil.mjs in the very sandbox a browser gets: node evil-start.mjs JSON
import { spawn } from 'node:child_process';
import { copyFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from '../../box-browser/node_modules/playwright-core/index.mjs';
import { command, session, shaders } from '../../box-browser/sandbox.mjs';
const folder = session(), store = shaders(`test-${process.pid}`), script = join(folder.own, 'evil.mjs');
copyFileSync(join(dirname(fileURLToPath(import.meta.url)), 'evil.mjs'), script);
copyFileSync(JSON.parse(process.argv[2]).probe, join(folder.own, 'probe.node'));
const args = [JSON.stringify({ ...JSON.parse(process.argv[2]), browser: dirname(chromium.executablePath()), program: dirname(fileURLToPath(new URL('../../box-browser/gate.mjs', import.meta.url))) })];
const words = command(folder, { store, proxy: 1, mb: 2000, seconds: 40, name: 'test', script, args });
const child = spawn(words[0], words.slice(1), { cwd: folder.own, stdio: ['pipe', 'pipe', 'pipe'] }); // as the gate has it: node doesn't start in there with a file of the Mac as its output
child.stdout.pipe(process.stdout); child.stderr.pipe(process.stderr);
child.on('close', (code) => { console.log(`code ${code}`); console.log(`mark ${folder.mark}`); folder.remove(); store.remove(); });
