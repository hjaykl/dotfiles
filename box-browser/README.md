# A browser on this Mac's graphics card, for a box

An agent in a box (`.bin/box`) has no graphics card. `box claude --mac-browser` (or `box pi`, `box run`) gives its box
a Chromium that runs on the Mac, draws with the Mac's real card, and reaches that box and nothing else. In the box:

```sh
mac-browser npm run browser        # any command whose script uses Playwright. mac-browser --help has the rest
```

The script needs no change: `chromium.launch()` gives the Mac's browser, and `os.loadavg()` the Mac's load, as a
box sees only its own. Its launch options are left out, since the browser's are fixed. The project's Playwright has to be of the version
in `package.json` here (1.66).

For pages without 3D it is the wrong tool. It takes one's turn on the card.

## How it works

```
in the box                      │ on the Mac, as you                     │ in macOS's sandbox
the script → mac-browser ───────┼→ gate.mjs: the list, the log ──────────┼→ Playwright's server → the browser
the box's own site ← mac-browser┼← gate.mjs: the box's localhost only ←──┼─ its one way out ←─────────┘
```

| | |
|---|---|
| `gate.mjs` | One for each box, started by `box` and gone with it. Behind `/run/browser.sock` in the box |
| `rules.mjs` | What a box may ask of Playwright's server, and the few DevTools commands. All else is refused |
| `profile.sb`, `sandbox.mjs` | macOS's sandbox: the session's own folder, the card, and one port, the gate's. Nothing of other processes, whose environment can hold logins. The browser's environment holds nothing of yours |
| `keep.c` | Ends a session at its limits, and when the gate is gone, however it went. Then it looks for what is left of it, and ends that |
| `vm/` | What goes into the box, at each start of its agent. `framed.mjs` is used by both sides |

- **Neither wall is there because the other is.** Raw Playwright can write to any path on its server's machine
  (`Artifact.saveAs`), which the list leaves out and the sandbox refuses. Never leave one out.
- **Its turn:** Darkroom's line (`~/Dev/darkroom`, or `BOX_DARKROOM`), as a job that measures, so nothing draws beside it.
  On a Mac without Darkroom the boxes have a line of their own. A box has one place in it, however many runs it starts,
  and goes to the end for the next browser. A run that is stopped while it waits gives its place up at once.
- **Its limits:** 10 minutes and 6000 MB for a session: `BOX_BROWSER_MINUTES` (14 at most) and `BOX_BROWSER_MB`, set where `box` is started.
- **Its log:** `~/.local/state/box/ID/browser.log`, or `~/.local/state/box/browser.log` for `box run`: each session with
  its time, memory and what was asked, and each refusal. `STILL THERE` in it is a process that couldn't be ended.
- **Finished shaders** are kept for each box apart, until `box rm`. Without them a page of 3D can take 9 s to open, and
  not 0.3. A `box run` starts with none.
- **The end of a connection is said in words** (`vm/framed.mjs`). Over msb 0.8.7's socket, one that closed straight after
  sending lost data in 64 of 200.

## What it can't stop

- **A box that uses its turns.** It can open one browser after another and hold each to its limit; others get theirs in between.
- **A hung graphics card.** A page can make it hang, or slow the whole Mac, screen included, until the time limit.
- **A hole in Apple's graphics driver**, which the browser talks to. That would get past everything here.
- **A process that outlives its session, for certain.** One that a taken-over browser starts is found by its sandbox and
  ended, also when it hides its parent and its name. But one that copies itself faster than it is ended could stay: locked in,
  reaching nothing, and busy. A Mac account of its own would end those for certain.
- Chromium's own inner sandbox is off, as macOS allows none inside another: one bug in Chromium reaches the outer one.
- The gate runs as you, outside the sandbox, and reads what a box sends. Keep it small.
- Any program of yours on this Mac can use the gate's port, and so reach the box's localhost.

## What it must not become

- **No WebKit on the Mac:** macOS starts its helpers itself, outside our sandbox. Nor the full Chromium: it needs
  LaunchServices, which can start programs outside it, and without that it crashes, with a popup.
- **No general remote browser, and no browsing of the web.**
- **If msb gets `--gpu`** (microsandbox #1194), look at that first: it could take the place of all this.

## Tests

`test/box-browser.sh`: attacks with the list on and off, a taken-over browser (with native code too), the line for the card, 600 closing connections, both limits, a killed
gate and box, two boxes at once. Real VMs, about a minute. `test/box.sh` has what `box` does with `--mac-browser`.
