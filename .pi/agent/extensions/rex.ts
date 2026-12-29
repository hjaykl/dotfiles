/**
 * rex: what Rex needs to know about this pi, told the way Claude Code tells it.
 *
 *   Status (OSC 7501)   working while a prompt runs, then done / error / idle
 *                       (aborted). wt-ui and agent_status read it. pi wraps
 *                       each message it draws in OSC 133 A/B/C marks, and a
 *                       terminal drops `working` at a 133;A (a new prompt), so
 *                       while a prompt runs `working` is said again right
 *                       after any write that carries one.
 *   Resume (OSC 7577)   "pi --session <id>", so a Rex server restart brings
 *                       this pane back in this conversation. Rex trusts it
 *                       through the resume.trust.pi rule in ~/.config/rex/init.lua.
 *   Pane (session file) a "rex-pane" entry, { block }, when the session starts
 *                       in a pane other than the last one it noted, so the
 *                       board can tell whose spend it is. Never sent to the
 *                       model. Written for pi -p too.
 *   agent_wait (tool)   wait in the background for a teammate agent's answer
 *                       (~/.bin/rex-agent wait); it arrives as a message after
 *                       the current turn, waking this pi if idle. The lead
 *                       skill (.agents/skills/lead) says when to use it.
 *   Draft               while the editor holds text, a flag file
 *                       ${XDG_RUNTIME_DIR:-/tmp}/rex-agents/draft/<block uuid>,
 *                       so ~/.config/rex/agents/cli.lua (Hunk notes) waits
 *                       instead of pasting into what you are typing.
 *
 * Does nothing outside Rex (no REX_BLOCK), and only notes the pane without a
 * UI (pi -p).
 * Escapes go out in one write() each, between TUI frames.
 */

import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { type ChildProcess, spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdirSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { Type } from "typebox";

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
  let running = false; // between agent_start and agent_end

  // Our own escapes go through the unwrapped write, so they are never scanned.
  const write = process.stdout.write.bind(process.stdout) as (s: string) => boolean;
  const out = (seq: string) => {
    if (ui && process.stdout.isTTY) write(seq);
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

  // ---- pane, in the session file ---------------------------------------------
  const notePane = (ctx: ExtensionContext) => {
    if (!ctx.sessionManager.getSessionFile()) return; // --no-session
    const last = ctx.sessionManager.getEntries().findLast((e) => e.type === "custom" && e.customType === "rex-pane") as any;
    if (last?.data?.block !== block) pi.appendEntry("rex-pane", { block });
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

  // ---- agent_wait: a teammate's answer, delivered as a message -----------------
  const waits = new Set<ChildProcess>();
  pi.registerTool({
    name: "agent_wait",
    label: "Wait for agent",
    description:
      "Wait in the background for another coding agent in this Rex session (one you started with agent_spawn or messaged with agent_send) to answer. Returns at once; when that agent ends its turn, its final answer (or that it is blocked or failed) arrives as a message.",
    promptSnippet: "Wait in the background for a teammate agent's answer (by Rex block id)",
    promptGuidelines: [
      "Use agent_wait after starting or messaging a teammate agent in Rex, then end your turn; do not sleep or poll its pane, since the answer arrives as a message.",
    ],
    parameters: Type.Object({
      block: Type.String({ description: "The teammate's Rex block id (block:…), from agent_spawn or agent_send" }),
      timeout: Type.Optional(Type.Number({ description: "Seconds to wait before giving up (default 3600)" })),
    }),
    async execute(_id, params) {
      const child = spawn(join(homedir(), ".bin", "rex-agent"), ["wait", params.block, String(params.timeout ?? 3600)], {
        stdio: ["ignore", "pipe", "pipe"],
      });
      waits.add(child);
      let out = "";
      let err = "";
      child.stdout?.on("data", (d) => (out += d));
      child.stderr?.on("data", (d) => (err += d));
      child.on("close", (code, signal) => {
        waits.delete(child);
        if (signal) return; // stopped at shutdown
        const text = code === 0 ? out.trim() : `agent_wait ${params.block}: ${err.trim() || "failed"}`;
        pi.sendMessage(
          { customType: "rex-agent-reply", content: text, display: true },
          { deliverAs: "followUp", triggerTurn: true },
        );
      });
      return {
        content: [
          {
            type: "text",
            text: `Waiting for ${params.block} in the background. Its answer will arrive as a message; end your turn now rather than polling.`,
          },
        ],
        details: {},
      };
    },
  });

  // ---- keep `working` through pi's OSC 133 marks ------------------------------
  // pi's user and assistant messages start with 133;A, drawn when they first
  // appear and again on every full redraw (resize, scrolled-off changes), so
  // events can't say when one lands: watch what pi writes instead.
  const PROMPT_START = "\x1b]133;A";
  let wrapped = false;
  const watchPromptMarks = () => {
    if (wrapped) return;
    wrapped = true;
    const original = process.stdout.write;
    process.stdout.write = function (this: typeof process.stdout, chunk: any, ...rest: any[]) {
      const ok = (original as any).call(this, chunk, ...rest);
      if (running && carriesPromptStart(chunk)) status("working");
      return ok;
    } as typeof process.stdout.write;
  };
  const carriesPromptStart = (chunk: unknown) =>
    typeof chunk === "string"
      ? chunk.includes(PROMPT_START)
      : chunk instanceof Uint8Array && Buffer.from(chunk.buffer, chunk.byteOffset, chunk.byteLength).includes(PROMPT_START);

  pi.on("session_start", async (_event, ctx) => {
    notePane(ctx);
    ui = ctx.hasUI;
    if (!ui) return;
    watchPromptMarks();
    reportResume(ctx);
    hasDraft = true; // drop a flag a crashed pi in this pane left behind
    setDraft(false);
    clearInterval(timer);
    timer = setInterval(() => setDraft(ctx.ui.getEditorText().trim() !== ""), 300);
    timer.unref?.();
  });

  pi.on("agent_start", async () => {
    running = true;
    status("working");
  });

  pi.on("agent_end", async (event) => {
    running = false;
    const last = [...event.messages].reverse().find((m: any) => m.role === "assistant") as any;
    if (last?.stopReason === "error") status("error", last.errorMessage || "Request failed");
    else if (last?.stopReason === "aborted") status("idle");
    else status("done");
  });

  pi.on("session_shutdown", async (event) => {
    running = false;
    for (const w of waits) w.kill();
    waits.clear();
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
