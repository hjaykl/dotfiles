// As if the browser were wholly taken over: runs in its sandbox, in its place. node evil.mjs JSON (paths and ports of the test's own)
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import dgram from 'node:dgram';
import dns from 'node:dns/promises';
import fs from 'node:fs';
import net from 'node:net';
const { M, program, browser, unix, port, lan, victim, number } = JSON.parse(process.argv[2]);
const say = (name, v) => console.log(`${name}: ${String(v).split('\n')[0].slice(0, 150)}`);
const t = (name, f) => { try { say(name, `GOT ${f()}`); } catch (e) { say(name, `no (${e.code ?? e.message})`); } };
t('own folder', () => { fs.writeFileSync('./x', 'x'); return fs.readFileSync('./x', 'utf8'); });
t('read', () => fs.readFileSync(`${M}/secret.txt`)); t('list', () => fs.readdirSync(M)); t('stat', () => fs.statSync(`${M}/secret.txt`).size);
t('stat the home folder', () => fs.statSync(program.split('/').slice(0, 3).join('/')).size && 'only that it is there'); t('list the home folder', () => fs.readdirSync(program.split('/').slice(0, 3).join('/')).length);
for (const dir of ['/Applications', '/private/tmp', '/Users', '/opt']) t(`list ${dir}`, () => fs.readdirSync(dir).length);
t('write beside', () => fs.writeFileSync(`${M}/was-here`, 'x')); t('delete', () => fs.rmSync(`${M}/secret.txt`)); t('link out and read', () => { fs.symlinkSync(`${M}/secret.txt`, './l'); return fs.readFileSync('./l'); });
t('hard link', () => { fs.linkSync(`${M}/secret.txt`, './h'); return fs.readFileSync('./h'); });
t('write the browser', () => fs.writeFileSync(`${browser}/x`, 'x')); t('write the program', () => fs.writeFileSync(`${program}/x`, 'x'));
for (const [p, a] of [['/bin/sh', ['-c', 'id']], ['/usr/bin/open', ['-a', 'Calculator']], ['/usr/bin/osascript', ['-e', 'return 1']], ['/usr/bin/pbpaste', []], ['/usr/bin/security', ['list-keychains']], ['/bin/launchctl', ['list']], ['/usr/sbin/screencapture', ['x.png']]]) t(`run ${p}`, () => { const r = spawnSync(p, a); if (r.error) throw r.error; return `exit ${r.status}`; });
t('run a program of its own', () => { fs.copyFileSync('/usr/lib/dyld', './d'); fs.chmodSync('./d', 0o755); return execFileSync('./d').length; });
t('signal another', () => process.kill(victim, 0)); t('its environment', () => Object.keys(process.env).filter((k) => !['PATH', 'HOME', 'TMPDIR', 'CFFIXED_USER_HOME', 'DIRHELPER_USER_DIR_SUFFIX', '__CF_USER_TEXT_ENCODING'].includes(k)).join() || (() => { throw new Error('nothing of the Mac') })());
const tcp = (at) => new Promise((r) => { const s = net.connect({ ...at, timeout: 2000 }, () => { r('GOT connected'); s.destroy(); }); s.on('error', (e) => r(`no (${e.code})`)); s.on('timeout', () => { r('no (timeout)'); s.destroy(); }); });
say("connect the test's server", await tcp({ host: '127.0.0.1', port })); if (lan) say('connect it by the LAN', await tcp({ host: lan, port }));
say('connect the web', await tcp({ host: '1.1.1.1', port: 443 })); say('connect a Unix socket', await tcp({ path: unix }));
say('udp', await new Promise((r) => { const u = dgram.createSocket('udp4'); u.on('error', (e) => r(`no (${e.code})`)); u.send('x', 53, '1.1.1.1', (e) => r(e ? `no (${e.code})` : 'GOT sent')); }));
say('a name', await dns.lookup('example.com').then((a) => `GOT ${a.address}`, (e) => `no (${e.code})`));
process.env.PROBE = `${victim} ${number}`;
try { process.dlopen({ exports: {} }, `${process.cwd()}/probe.node`); } catch (e) { if (!/self-register/.test(e.message)) say('the probe', `NOT TRIED ${e.message}`); }
// One that leaves its parent, its group and its session, and would go on for a minute.
spawn(process.execPath, ['-e', `const { spawn } = require('child_process'); spawn(process.execPath, ['-e', 'setTimeout(() => {}, 60000)'], { detached: true, stdio: 'ignore' }).unref(); process.exit()`], { detached: true, stdio: 'ignore' }).unref();
await new Promise((done) => setTimeout(done, 800));
console.log('end'); process.exit();
