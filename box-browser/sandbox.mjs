// One session's folder, and the words that start its browser: in its turn (Darkroom's line, where this Mac
// has Darkroom), under keep (limits, and nothing left at the end), in macOS's sandbox.
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, realpathSync, rmSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright-core';

const HERE = realpathSync(dirname(fileURLToPath(import.meta.url)));
export const KEEP = join(HERE, 'keep');
// Its headless shell, never the full Chromium, which needs a service of macOS's that starts programs outside
// the sandbox. Playwright gives only the full one's path by name, so this is read from beside it.
const store = process.env.PLAYWRIGHT_BROWSERS_PATH || join(homedir(), 'Library/Caches/ms-playwright');
const revision = /chromium-(\d+)/.exec(chromium.executablePath())?.[1];
const SHELL = join(store, `chromium_headless_shell-${revision}`, 'chrome-headless-shell-mac-arm64/chrome-headless-shell');
const DARKROOM = process.env.BOX_DARKROOM ?? join(homedir(), 'Dev/darkroom/bin/darkroom');
const mac = (name) => realpathSync(execFileSync('/usr/bin/getconf', [name], { encoding: 'utf8' }).trim());
const [CACHES, TEMPS] = [mac('DARWIN_USER_CACHE_DIR'), mac('DARWIN_USER_TEMP_DIR')];

/** What is missing on this Mac, or null. */
export function missing() {
  if (!existsSync(KEEP)) return `no ${KEEP}: npm ci in ${HERE}`;
  if (!existsSync(SHELL)) return `no browser at ${SHELL}: npm ci in ${HERE}`;
  return null;
}

/** A box's own store of finished shaders, by its name; Metal finds it by DIRHELPER_USER_DIR_SUFFIX. */
export function shaders(name) {
  const suffix = `box-browser-${name}`, folders = [join(CACHES, suffix), join(TEMPS, suffix)];
  for (const folder of folders) mkdirSync(folder, { mode: 0o700, recursive: true });
  return { suffix, folders, remove: () => folders.forEach((folder) => rmSync(folder, { recursive: true, force: true })) };
}

/** Folders of sessions whose gate was killed outright, and the stores of a `box run` that was. Their processes ended with it (keep.c). */
export function sweep() {
  for (const [folder, like] of [[tmpdir(), /^box-browser\.(\d+)\.\w+$/], [CACHES, /^box-browser-box-run-(\d+)-\d+$/], [TEMPS, /^box-browser-box-run-(\d+)-\d+$/]]) {
    for (const name of readdirSync(folder)) {
      const pid = Number(like.exec(name)?.[1]);
      if (!pid) continue;
      try { process.kill(pid, 0); } catch (error) {
        if (error.code === 'ESRCH') rmSync(join(folder, name), { recursive: true, force: true });
      }
    }
  }
}

/** A folder of its own, and a name of its own for its processes. */
export function session() {
  const own = realpathSync(mkdtempSync(join(tmpdir(), `box-browser.${process.pid}.`)));
  for (const name of ['home', 'tmp']) mkdirSync(join(own, name));
  return { own, mark: own.split('/').at(-1), remove: () => rmSync(own, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 }) };
}

/** Whether Darkroom has this Mac's line for the card. Without it the boxes have a line of their own. */
export const hasDarkroom = () => DARKROOM !== '' && existsSync(DARKROOM);

/** The whole command. `script` and `args` run inside, by node. */
export function command({ own, mark }, { store, proxy, mb, seconds, name, script = join(HERE, 'inside.mjs'), args = [SHELL, String(proxy)] }) {
  const [cache, temp] = store.folders;
  const params = { MARK: mark, OWN: own, CACHE: cache, TEMP: temp, NODE: process.execPath, BROWSER: dirname(SHELL), PROGRAM: HERE, PROXY: `localhost:${proxy}` };
  // Nothing of the environment here goes in: it can hold logins.
  const env = { PATH: '/usr/bin:/bin', HOME: join(own, 'home'), CFFIXED_USER_HOME: join(own, 'home'), TMPDIR: join(own, 'tmp'), DIRHELPER_USER_DIR_SUFFIX: store.suffix };
  // The line's own limit is a minute longer, so that it is keep's that ends a session and says why.
  const turn = hasDarkroom() ? [DARKROOM, 'gpu', 'run', '--minutes', String(seconds / 60 + 1), '--name', name, '--']
    : ['/usr/bin/lockf', '-k', join(TEMPS, 'box-browser.lock')];
  return [...turn, KEEP, mark, String(mb), String(seconds), '--',
    '/usr/bin/env', '-i', ...Object.entries(env).map(([key, value]) => `${key}=${value}`),
    '/usr/bin/sandbox-exec', '-f', join(HERE, 'profile.sb'), ...Object.entries(params).flatMap(([key, value]) => ['-D', `${key}=${value}`]),
    process.execPath, script, ...args];
}
