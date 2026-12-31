/**
 * What a run's access level lets pi do (harness.md, "Access"): decide() says which
 * tool calls ../dispatch.ts refuses. Pure, and tested through it.
 * A change here waits for Jacob's own approval (.board/his-paths), so only that is here.
 */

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
