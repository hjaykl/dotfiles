// Runs in macOS's sandbox (profile.sb), as the browser does: one browser with fixed options, and Playwright's
// server for it. Its one line says where that is.
import { chromium } from 'playwright-core';

const [program, proxy] = process.argv.slice(2);
const server = await chromium.launchServer({
  host: '127.0.0.1', port: 0, executablePath: program, handleSIGINT: false, handleSIGHUP: false, handleSIGTERM: false,
  // Loopback goes through the proxy too: it is the box's.
  proxy: { server: `socks5://127.0.0.1:${proxy}`, bypass: '<-loopback>' },
  args: ['--use-angle=metal', '--force-webrtc-ip-handling-policy=disable_non_proxied_udp', '--disable-background-networking'],
});
console.log(`ready ${server.wsEndpoint()}`);
server.on('close', () => process.exit());
process.on('SIGTERM', () => server.kill().finally(() => process.exit()));
