/**
 * dispatch: tells the dispatcher (~/.config/rex/dispatch) what this pi is doing,
 * when this pi is one of its runs, and applies the run's access level.
 *
 *   Reports     one JSON line per event in the run's journal (events.jsonl), and
 *               the final answer of each turn in answer.md.
 *   Access      pi-access.json in the run's folder (written by the adapter,
 *               adapters/pi.lua) says which tool calls to refuse. A rule for the
 *               agent's own tools, not a sandbox.
 *   Messages    a file dropped in the run's handoff/ folder is handed to pi as a
 *               user message, with no typing into the pane.
 *
 * It is loaded for every pi session on the machine. In one that is not a run it
 * registers nothing after session_start and does nothing more.
 *
 * Two halves: pure functions (report, decide and the text rules), tested without
 * pi by ~/.config/rex/dispatch/test/l3.lua, and the thin layer at the end that
 * turns pi's events into their arguments. The contracts are in the dispatch repo:
 * harness.md, files.md, journal.md.
 */

import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { createHash } from "node:crypto";
import {
  appendFileSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

// ---- text rules (files.md) ---------------------------------------------------

export const norm = (s: string) => s.replace(/\r\n?/g, "\n").replace(/^[ \t\n]+|[ \t\n]+$/g, "");
export const hash = (s: string) => createHash("sha256").update(norm(s), "utf8").digest("hex").slice(0, 16);
export const preview = (s: string, n = 120) =>
  [...s.replace(/[ \t\r\n]+/g, " ").replace(/^ | $/g, "")].slice(0, n).join("");
export const bytes = (s: string) => Buffer.byteLength(s, "utf8");

// ---- what an event writes (harness.md, "pi") -----------------------------------

type Line = { type: string; [field: string]: unknown };
type Report = { lines: Line[]; files: Record<string, string> };

/** The facts in hand at each event; contracts/fixtures/reporters/pi.json has recorded ones. */
export type Digest = {
  ev: string;
  reason?: string;
  id?: string;
  file?: string;
  cwd?: string;
  model?: string;
  provider?: string;
  text?: string;
  stopReason?: string;
  error?: string;
  usage?: Usage;
};
type Usage = { input?: number; output?: number; cacheRead?: number; cacheWrite?: number; cost?: { total?: number } };

export function report(e: Digest): Report {
  const out = (lines: Line[], files: Record<string, string> = {}): Report => ({
    lines: lines.map((l) => Object.fromEntries(Object.entries(l).filter(([, v]) => v != null)) as Line),
    files,
  });
  const text = e.text ?? "";
  switch (e.ev) {
    case "session_start":
      return out([
        {
          type: "harness",
          conversation: e.id,
          transcript: e.file,
          model: e.model,
          provider: e.provider,
          source: e.reason ?? "startup",
          cwd: e.cwd,
        },
      ]);
    case "input":
      return out([{ type: "prompt", hash: hash(text), bytes: bytes(text), preview: preview(text) }]);
    case "agent_start":
      return out([{ type: "working" }]);
    case "agent_end": {
      const u = e.usage;
      const usage: Line[] = u
        ? [
            {
              type: "usage",
              scope: "turn",
              input: u.input ?? 0,
              output: u.output ?? 0,
              cache_read: u.cacheRead ?? 0,
              cache_write: u.cacheWrite ?? 0,
              usd: u.cost?.total,
              basis: "harness",
            },
          ]
        : [];
      // Escape. Not a turn that ended: a task would settle as done on it.
      if (e.stopReason === "aborted") return out([{ type: "interrupted", by: "user", reason: "aborted" }, ...usage]);
      // pi may be about to retry, and does not say so here. When it does, the
      // next `working` clears this; when it does not, the dispatcher's clock
      // fails the run after 30 s.
      if (e.stopReason === "error" || e.error)
        return out([{ type: "error", message: preview(e.error || "Request failed", 300), final: false }]);
      const ended: Line = {
        type: "turn_ended",
        answer: "answer.md",
        bytes: bytes(text),
        preview: preview(text),
        stop: e.stopReason,
        background: 0,
      };
      return out([ended, ...usage], { "answer.md": text });
    }
    case "session_shutdown":
      // new, resume, fork and reload shut a session down too, but pi stays.
      return out(e.reason === "quit" ? [{ type: "harness_exited", reason: e.reason }] : []);
    default:
      return out([]);
  }
}

// ---- access (harness.md, "Access") ---------------------------------------------

export type Access = { level: string; allow?: string[]; kind?: string };

// A variable or braces that the shell could turn into one of the options below.
const hidden = (arg: string) => /\$[\w{]|^-.*\{.*,|\{(.*,)?-/s.test(arg);

/**
 * What a read-only run may run in bash, besides `dispatch done …` and the run's
 * own `allow` patterns. One simple command each; the value says which arguments
 * would make it more than reading.
 */
const READ_ONLY: Record<string, (args: string[]) => boolean> = {
  ls: () => true,
  cat: () => true,
  head: () => true,
  tail: () => true,
  wc: () => true,
  pwd: () => true,
  grep: () => true,
  date: (args) => args.every((a) => /^(\+.*|-u|-R)$/s.test(a)), // a bare argument sets the clock
  rg: (args) => !args.some((a) => hidden(a) || /^--(pre|hostname-bin)(=|$)/.test(a)),
  find: (args) => !args.some((a) => hidden(a) || /^-(exec|execdir|ok|okdir|delete|fls|fprint|fprint0|fprintf)$/.test(a)),
  git: (args) => {
    let i = 0;
    while (args[i] === "--no-pager" || args[i] === "-C") i += args[i] === "-C" ? 2 : 1;
    if (!["status", "log", "diff", "show"].includes(args[i])) return false;
    return !args.slice(i + 1).some((a) => hidden(a) || /^--(ou|ext)/.test(a)); // --output=<file>, --ext-diff
  },
};

// Each character the shell would act on (a separator, pipe, redirect,
// substitution, subshell or comment) is moved into a private range, so that it
// can't be mistaken for the same character inside quotes.
const SHELL_BASE = 0xe000;
const SHELL_CHARS = /[\ue000-\ue07f]/;
const marked = (c: string) => String.fromCharCode(SHELL_BASE + c.charCodeAt(0));

/** The command with the shell's own characters marked, and its words (quotes removed). */
export function scan(command: string): { text: string; words: string[]; simple: boolean } {
  let text = "";
  let quote = "";
  let word: string | undefined;
  const words: string[] = [];
  const add = (c: string) => (word = (word ?? "") + c);
  const end = () => {
    if (word !== undefined) words.push(word);
    word = undefined;
  };
  const src = command.trim().replace(/[\ue000-\ue07f]/g, "\ufffd");
  for (let i = 0; i < src.length; i++) {
    const c = src[i];
    const next = src[i + 1];
    if (quote === "'") {
      text += c;
      if (c === "'") quote = "";
      else add(c);
    } else if (c === "\\" && next !== undefined && (!quote || '$`"\\\n'.includes(next))) {
      text += c + next;
      if (next !== "\n") add(next);
      i++;
    } else if (c === "`" || (c === "$" && (next === "(" || (!quote && next === "'")))) {
      text += marked(c); // runs inside double quotes too. $'…' has escapes this does not read
      end();
      words.push(marked(c));
      if (c === "$" && next === "(") {
        text += marked(next);
        i++;
      }
    } else if (quote) {
      text += c;
      if (c === '"') quote = "";
      else add(c);
    } else if (c === "'" || c === '"') {
      quote = c;
      text += c;
      add("");
    } else if (";&|<>()\n\r".includes(c) || (c === "#" && word === undefined)) {
      text += marked(c);
      end();
      words.push(marked(c));
    } else if (c === " " || c === "\t") {
      text += " ";
      end();
    } else {
      text += c;
      add(c);
    }
  }
  end();
  return { text, words, simple: !quote && !SHELL_CHARS.test(text) };
}

/**
 * Does the whole command match the pattern? `*` is any text, but never one of
 * the shell's own characters: `docker ps *` does not let `docker ps; rm x` by,
 * and a pattern with a pipe in it allows just that pipe. `x *` matches `x` too.
 */
export function matches(command: string, pattern: string): boolean {
  const cmd = scan(command).text;
  const pat = scan(pattern).text;
  const any = "[^\\ue000-\\ue07f]*";
  const open = pat.endsWith(" *");
  const body = (open ? pat.slice(0, -2) : pat)
    .split("*")
    .map((s) => s.replace(/[.+?^${}()|[\]\\]/g, "\\$&"))
    .join(any);
  return new RegExp(`^${body}${open ? `(?: ${any})?` : ""}$`).test(cmd);
}

/** Does any command in it push, or merge a pull request? */
export function pushes(command: string, depth = 0): boolean {
  const { words } = scan(command);
  // A quoted word is looked into when the shell runs it: a script given to a
  // shell, or a substitution inside double quotes.
  const shell = words.some((w) => /^(.*\/)?(sh|bash|zsh|dash|eval)$/.test(w));
  for (const [i, w] of words.entries())
    if (depth < 4 && /\s/.test(w) && (shell || SHELL_CHARS.test(words[i - 1] ?? "")) && pushes(w, depth + 1)) return true;
  for (let i = 0; i < words.length; i++) {
    const name = words[i].split("/").pop();
    const before = words[i - 1];
    const starts = i === 0 || SHELL_CHARS.test(before) || /^(\w+=.*|sudo|env|command|exec|time|nohup|xargs|then|do|else|if|while|!|\{|-\S*)$/s.test(before);
    if (!starts) continue;
    const rest = words.slice(i + 1);
    const stop = rest.findIndex((w) => SHELL_CHARS.test(w));
    const args = stop < 0 ? rest : rest.slice(0, stop);
    if (name === "git") {
      let k = 0;
      while (args[k]?.startsWith("-")) k += /^(-C|-c|--git-dir|--work-tree|--namespace|--exec-path)$/.test(args[k]) ? 2 : 1;
      if (args[k] === "push" || args[k] === "send-pack") return true;
    }
    if (name === "gh") {
      const plain = args.filter((a) => !a.startsWith("-"));
      if (plain.includes("pr") && plain[plain.indexOf("pr") + 1] === "merge") return true;
    }
  }
  return false;
}

/** Why this tool call is refused, or nothing when it may run. */
export function decide(access: Access, tool: string, input: { command?: unknown } = {}): string | undefined {
  if (access.level === "write+push") return undefined;
  const command = String(input.command ?? "");
  if (access.level === "write") {
    if (tool === "bash" && pushes(command))
      return "This run may not push or merge. Leave the work committed and say in your report that it is ready to push.";
    return undefined;
  }
  // read-only, and anything this does not know.
  if (tool === "write" || tool === "edit") return `This run is read-only: the ${tool} tool is not allowed.`;
  if (tool !== "bash") return undefined;
  const { words, simple } = scan(command);
  if (simple) {
    if (words[0] === "dispatch" && words[1] === "done") return undefined;
    if (Object.hasOwn(READ_ONLY, words[0] ?? "") && READ_ONLY[words[0]](words.slice(1))) return undefined;
  }
  const allow = access.allow ?? [];
  if (allow.some((p) => matches(command, p))) return undefined;
  const list = [...Object.keys(READ_ONLY).filter((c) => c !== "git"), "git status|log|diff|show", ...allow];
  return (
    `This run is read-only: that command is not allowed. Run one command at a time, with no ; && | > \` or $( ), ` +
    `from: ${list.join(", ")}. To report, run: dispatch done --ok '<one line>' (single quotes).`
  );
}

// ---- which run this is (harness.md, "Which run a reporter writes to") -------------

export type Run = { run: string; dir: string; state: string };

const readLine = (path: string) => {
  try {
    return readFileSync(path, "utf8").trim();
  } catch {
    return "";
  }
};
const RUN_ID = /^[\w-]+$/;

export function findRun(env: Record<string, string | undefined>, conversation: () => string): Run | undefined {
  if (!env.DISPATCH_RUN && !env.REX_BLOCK) return undefined;
  const state = env.DISPATCH_STATE || join(homedir(), ".local", "state", "dispatch");
  const at = (run: string): Run => ({ run, dir: join(state, "runs", run), state });
  const named = env.DISPATCH_RUN;
  if (named && RUN_ID.test(named) && existsSync(at(named).dir)) return at(named);
  if (!env.REX_BLOCK) return undefined;
  const run = readLine(join(state, "index", "block", env.REX_BLOCK.replace(/^block:/, "")));
  if (!RUN_ID.test(run)) return undefined;
  const known = readLine(join(at(run).dir, "conversation"));
  return known && known === conversation() ? at(run) : undefined;
}

// ---- the files ------------------------------------------------------------------

const writeWhole = (path: string, text: string) => {
  writeFileSync(`${path}.tmp`, text);
  renameSync(`${path}.tmp`, path);
};

/** The files first, then each line in one append: a file a line names exists already. */
export function save(r: Run, { lines, files }: Report) {
  for (const [name, text] of Object.entries(files)) writeWhole(join(r.dir, name), text);
  if (lines.length === 0) return;
  for (const line of lines)
    appendFileSync(
      join(r.dir, "events.jsonl"),
      `${JSON.stringify({ t: new Date().toISOString(), run: r.run, src: "ext", ...line })}\n`,
    );
  const open = join(r.state, "index", "open");
  mkdirSync(open, { recursive: true });
  appendFileSync(join(open, r.run), "");
}

// ---- pi's events -----------------------------------------------------------------

const quiet = (f: () => void) => {
  try {
    f();
  } catch {
    // A report that can't be written must not break the session.
  }
};

export default function (pi: ExtensionAPI) {
  pi.on("session_start", (event, ctx) => {
    quiet(() => {
      // `pi -p` started by a run's own agent inherits DISPATCH_RUN; only the pi
      // in the pane is the run.
      if (ctx.mode !== "tui") return;
      const run = findRun(process.env, () => ctx.sessionManager.getSessionId());
      if (run) attach(pi, ctx, run, event.reason);
    });
  });
}

function attach(pi: ExtensionAPI, ctx: ExtensionContext, run: Run, reason: string) {
  const tell = (e: Digest) => quiet(() => save(run, report(e)));

  // Access first, so nothing that fails below can leave it out. No file, or one
  // that can't be read: read-only.
  let access: Access = { level: "read-only" };
  quiet(() => {
    access = JSON.parse(readFileSync(join(run.dir, "pi-access.json"), "utf8"));
  });
  pi.on("tool_call", (event) => {
    let why: string | undefined;
    try {
      why = decide(access, event.toolName, event.input as { command?: unknown });
    } catch {
      why = "The dispatcher could not check this tool call against the run's access level.";
    }
    return why ? { block: true, reason: why } : undefined;
  });

  const handoff = handOver(pi, ctx, run, reason);

  const id = ctx.sessionManager.getSessionId();
  quiet(() => writeWhole(join(run.dir, "conversation"), `${id}\n`));
  // pi says "startup" for `pi --session <id>` too.
  const resumed = reason === "startup" && ctx.sessionManager.getEntries().some((e) => e.type === "message");
  tell({
    ev: "session_start",
    reason: resumed ? "resume" : reason,
    id,
    file: ctx.sessionManager.getSessionFile(),
    cwd: ctx.cwd,
    model: ctx.model?.id,
    provider: ctx.model?.provider,
  });

  pi.on("input", (event) => {
    if (!event.streamingBehavior) handoff.hold(10); // a turn is about to start
    tell({ ev: "input", text: event.text });
  });
  pi.on("agent_start", () => {
    handoff.hold(0);
    tell({ ev: "agent_start" });
  });

  // One agent_end covers every request of the turn, and a turn that failed still
  // cost something: count them all, and carry what a failed one cost to the next.
  const spent = { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, cost: { total: 0 } };
  const clear = () => Object.assign(spent, { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, cost: { total: 0 } });
  pi.on("agent_end", (event) => {
    const replies = event.messages.filter((m) => m.role === "assistant");
    const last = replies.at(-1);
    for (const { usage: u } of replies) {
      if (!u) continue;
      spent.input += u.input ?? 0;
      spent.output += u.output ?? 0;
      spent.cacheRead += u.cacheRead ?? 0;
      spent.cacheWrite += u.cacheWrite ?? 0;
      spent.cost.total += u.cost?.total ?? 0;
    }
    const text = (last?.content ?? []).flatMap((c) => (c.type === "text" ? [c.text] : [])).join("\n");
    const digest = report({
      ev: "agent_end",
      stopReason: last?.stopReason,
      error: last?.errorMessage,
      text,
      usage: { ...spent, cost: { ...spent.cost } },
    });
    if (digest.lines.some((l) => l.type === "usage")) clear();
    handoff.hold(digest.lines[0].type === "error" ? 30 : 1); // a retry, or a compaction, may follow
    quiet(() => save(run, digest));
  });

  pi.on("session_before_compact", (event) => {
    handoff.hold(300);
    event.signal?.addEventListener("abort", () => handoff.hold(1), { once: true });
  });
  pi.on("session_compact", () => handoff.hold(1));

  pi.on("session_shutdown", (event) => {
    handoff.stop();
    tell({ ev: "session_shutdown", reason: event.reason });
  });
}

/**
 * Messages without typing. The adapter's `deliver` writes handoff/<msg>.md; it
 * looks for handoff/.watching first, which says somebody will pick it up. Each is
 * moved to handoff/handed/ before pi gets it, so none is handed over twice.
 *
 * pi.sendUserMessage fires `input` like typing does, which is what writes the
 * `prompt` line. While a turn runs it steers, as typing does: pi gives it to the
 * model after the tool calls in hand. Between turns there are moments when pi
 * looks idle and is not (the first message on its way in, a retry's pause, a
 * compaction); pi's own editor waits those out, and `hold` is how this does.
 */
function handOver(pi: ExtensionAPI, ctx: ExtensionContext, run: Run, reason: string) {
  const dir = join(run.dir, "handoff");
  const handed = join(dir, "handed");
  const watching = join(dir, ".watching");
  let until = Date.now() + 2000;
  const waiting = () => {
    const at = (f: string) => statSync(join(dir, f)).mtimeMs;
    return readdirSync(dir)
      .filter((f) => f.endsWith(".md"))
      .sort((a, b) => at(a) - at(b));
  };
  const look = () => {
    if (ctx.isIdle() && Date.now() < until) return;
    const file = waiting()[0];
    if (!file) return;
    const text = readFileSync(join(dir, file), "utf8");
    renameSync(join(dir, file), join(handed, file));
    save(run, { lines: [{ type: "msg_typed", msg: file.slice(0, -3), how: "handed" }], files: {} });
    pi.sendUserMessage(text, { deliverAs: "steer" }); // deliverAs is ignored when idle
  };
  let timer: ReturnType<typeof setInterval> | undefined;
  quiet(() => {
    mkdirSync(handed, { recursive: true });
    // Left from a pi that died before it looked: the dispatcher has given up on
    // these, and may have given the message to this pi as its first.
    if (reason === "startup") for (const f of waiting()) renameSync(join(dir, f), join(handed, `${f}.stale`));
    writeFileSync(watching, `${process.pid}\n`);
    timer = setInterval(() => quiet(look), 250);
    timer.unref?.();
  });
  return {
    hold: (seconds: number) => {
      until = Date.now() + seconds * 1000;
    },
    stop: () => {
      clearInterval(timer);
      quiet(() => rmSync(watching, { force: true }));
    },
  };
}
