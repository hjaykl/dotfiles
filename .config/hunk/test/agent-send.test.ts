// bun test test/agent-send.test.ts (from ~/.dotfiles/.config/hunk) — ordinary review behaviour.
import { describe, expect, test } from "bun:test";
import { execFileSync } from "node:child_process";
import { chmodSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const mod = await import("../extensions/agent-send.ts");
const factory = mod.default as (api: unknown) => void;

function fakeHunk() {
  const commands = new Map<string, { cmd: any; handler: (ctx: any) => Promise<void> }>();
  const events = new Map<string, (e: any) => void>();
  return {
    commands,
    events,
    api: {
      registerCommand: (cmd: any, handler: any) => commands.set(cmd.id, { cmd, handler }),
      on: (name: string, fn: any) => events.set(name, fn),
    },
  };
}

describe("ordinary reviews", () => {
  test("only the send command, with the original title and wording", () => {
    const h = fakeHunk();
    factory(h.api);
    expect([...h.commands.keys()]).toEqual(["send"]);
    expect(h.commands.get("send")!.cmd.title).toBe("Send notes to agent");
    const text = mod.message([{ id: "user:1", path: "a.ts", body: "x" }], "/repo", { id: "s1" });
    expect(text).toContain("Address each note");
  });
});

describe("undelivered notes", () => {
  test("keep the agent they are for in their name", () => {
    const to = { address: "block:01a2-0123456789ab", label: "agent 6789ab" };
    expect(mod.pendingTarget(`/x/${mod.pendingName(to)}`)).toEqual(to);
    expect(mod.pendingTarget(`/x/${mod.pendingName(null)}`)).toBeNull();
  });
});

describe("HUNK_AGENT names the agent of the tab Hunk was opened from", () => {
  test("the extension sends to the block it names, else asks Rex as before", () => {
    expect(mod.namedTarget({ HUNK_AGENT: "block:0123456789ab" })).toEqual({ address: "block:0123456789ab", label: "agent 6789ab" });
    expect(mod.namedTarget({ HUNK_AGENT: " " })).toBeNull();
    expect(mod.namedTarget({})).toBeNull();
  });

  // hunk-open runs Hunk in a new Rex window, which doesn't inherit its environment: HUNK_AGENT
  // must be on that window's command line. A fake rex records what it was asked to run.
  const dotfiles = join(import.meta.dir, "../../..");
  function windowCommand(env: Record<string, string>): string[] {
    const bin = mkdtempSync(join(tmpdir(), "hunk-open-"));
    const log = join(bin, "run.json");
    writeFileSync(
      join(bin, "rex"),
      `#!/bin/sh
case "$1 $2" in
  "window ls") echo '{"windows":[]}' ;;
  "client ls") echo '{"clients":[]}' ;;
  "run "*) shift; while [ "$1" != "--" ]; do shift; done; shift; printf '%s\\n' "$@" > "${log}"; echo '{"window_id":"w1"}' ;;
esac
`,
    );
    chmodSync(join(bin, "rex"), 0o755);
    execFileSync(join(dotfiles, ".bin/hunk-open"), ["diff", "main...issue-7"], {
      env: { PATH: `${bin}:${process.env.PATH}`, HOME: dotfiles, REX_SESSION: "session:test", ...env },
    });
    return readFileSync(log, "utf8").trim().split("\n");
  }

  test("hunk-open puts HUNK_AGENT on the review window's command line", () => {
    expect(windowCommand({ HUNK_AGENT: "block:abc" })).toEqual(["env", "HUNK_AGENT=block:abc", join(dotfiles, ".bin/hunk-open"), "--run", "diff", "main...issue-7"]);
  });

  test("without it, the window runs as before", () => {
    expect(windowCommand({})).toEqual(["env", join(dotfiles, ".bin/hunk-open"), "--run", "diff", "main...issue-7"]);
  });
});
