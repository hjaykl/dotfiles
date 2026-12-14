/**
 * rex: what Rex needs to know about this pi, told the way Claude Code tells it.
 *
 *   Status (OSC 7501)   working while a prompt runs, then done / error / idle
 *                       (aborted). cmd+j, wt-ui and agent_status read it.
 *   Resume (OSC 7577)   "pi --session <id>", so a Rex server restart brings
 *                       this pane back in this conversation. Rex trusts it
 *                       through the resume.trust.pi rule in ~/.config/rex/init.lua.
 *   Draft               while the editor holds text, a flag file
 *                       ${XDG_RUNTIME_DIR:-/tmp}/rex-agents/draft/<block uuid>,
 *                       so ~/.config/rex/agents/cli.lua (Hunk notes) waits
 *                       instead of pasting into what you are typing.
 *
 * Does nothing outside Rex (no REX_BLOCK) or without a UI (pi -p).
 * Escapes go out in one write() each, between TUI frames.
 */

import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { createHash } from "node:crypto";
import { mkdirSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const b64 = (s: string) => Buffer.from(s, "utf8").toString("base64");

export default function (pi: ExtensionAPI) {
  const block = process.env.REX_BLOCK;
  if (!block) return;
  const token = process.env.OSC7577_TOKEN;
  const draftDir = join(process.env.XDG_RUNTIME_DIR || "/tmp", "rex-agents", "draft");
  const draftFile = join(draftDir, block.replace(/^block:/, ""));

  let ui = false;
  let timer: ReturnType<typeof setInterval> | undefined;
  let hasDraft = false;

  const out = (seq: string) => {
    if (ui && process.stdout.isTTY) process.stdout.write(seq);
  };

  // ---- OSC 7501 program status --------------------------------------------
  const status = (state: string, msg?: string) => {
    let body = `state=${state}`;
    if (state !== "clear") body += ":app=pi";
    // msg: one line, no control characters, <= 2048 bytes decoded.
    if (msg) body += `:msg=${b64(msg.replace(/[\x00-\x1f\x7f]+/g, " ").slice(0, 300))}`;
    out(`\x1b]7501;${body}\x1b\\`);
  };

  // ---- OSC 7577 program resume ---------------------------------------------
  const resume = (fields: string) => {
    if (!token) return;
    const body = `pid=${process.pid}:time=${Math.floor(Date.now() / 1000)}:${fields}`;
    const mac = createHash("sha256").update(`${body}:${token}`).digest("hex");
    out(`\x1b]7577;${body}:mac=${mac}\x1b\\`);
  };
  const reportResume = (ctx: ExtensionContext) => {
    const id = ctx.sessionManager.getSessionId();
    if (!id || !ctx.sessionManager.getSessionFile()) return; // --no-session: nothing to resume
    resume(`argv=${["pi", "--session", id].map(b64).join(",")}:cwd=${b64(ctx.cwd)}`);
  };

  // ---- draft flag ------------------------------------------------------------
  const setDraft = (on: boolean) => {
    if (on === hasDraft) return;
    hasDraft = on;
    try {
      if (on) {
        mkdirSync(draftDir, { recursive: true });
        writeFileSync(draftFile, `${process.pid}\n`);
      } else {
        rmSync(draftFile, { force: true });
      }
    } catch {
      // A missing flag only means Hunk notes are not held back.
    }
  };

  pi.on("session_start", async (_event, ctx) => {
    ui = ctx.hasUI;
    if (!ui) return;
    reportResume(ctx);
    hasDraft = true; // drop a flag a crashed pi in this pane left behind
    setDraft(false);
    clearInterval(timer);
    timer = setInterval(() => setDraft(ctx.ui.getEditorText().trim() !== ""), 300);
    timer.unref?.();
  });

  pi.on("agent_start", async () => status("working"));

  pi.on("agent_end", async (event) => {
    const last = [...event.messages].reverse().find((m: any) => m.role === "assistant") as any;
    if (last?.stopReason === "error") status("error", last.errorMessage || "Request failed");
    else if (last?.stopReason === "aborted") status("idle");
    else status("done");
  });

  pi.on("session_shutdown", async (event) => {
    clearInterval(timer);
    timer = undefined;
    setDraft(false);
    // Only a quit you asked for ends resume; a switch reports the next session
    // from session_start. Signals never reach here, so a killed or hung-up
    // pi keeps its record (as the protocol requires).
    if (event.reason === "quit") {
      status("clear");
      resume("clear=1");
    }
  });
}
