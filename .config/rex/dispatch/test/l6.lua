-- The fx adapter, with no fx running: what it starts, what it reads off the screen, and what it
-- makes of fx's own files (lines as fx 0.0.21 wrote them). The live checks are in l6-live.sh.
--   rex do test/run.lua only=l6

---@diagnostic disable: undefined-global

local CODE = TEST.here .. "/.."
local made = rex.exec({ "mktemp", "-d", "/tmp/dispatch-l6.XXXXXX" })
local TMP = made.stdout:gsub("%s+$", "")
local function sh(...) return rex.exec({ "/bin/sh", "-c", ... }) end

-- fx's home is the test's, whatever the one running it has.
local getenv = os.getenv
os.getenv = function(name) if name == "FX_HOME" then return TMP .. "/fx" end return getenv(name) end
local fx = dofile(CODE .. "/adapters/fx.lua")
local reduce, store = dofile(CODE .. "/reduce.lua"), dofile(CODE .. "/store.lua")

local count = check -- run.lua's
local function check(name, got, want) return count("l6: " .. name, got, want) end
local function write(path, text, mode)
  sh('mkdir -p "$(dirname "$1")"', "sh", path)
  local f = assert(io.open(path, mode or "w"))
  f:write(text)
  f:close()
end
local function read(path) local f = io.open(path) if not f then return nil end local s = f:read("*a") f:close() return s end

-- ---- starting and resuming -----------------------------------------------------------

local DIR, RUN = TMP .. "/run", "0101-0900-aaaa"
local function spec(t)
  local s = { run = RUN, kind = "session", access = "write", cwd = "/tmp", allow = {} }
  for k, v in pairs(t or {}) do s[k] = v end
  return s
end
local ENV = { DISPATCH_RUN = RUN, DISPATCH_STATE = getenv("DISPATCH_STATE"), FX_HOME = TMP .. "/fx", OSC7577_TOKEN = "", ARGV0 = "fx-dispatched",
  FX_AUTO_UPGRADE = "0", FX_DISABLE_KEYCHAIN = "1", FX_TRACE_LOG = DIR .. "/fx-trace.log", FX_TRACE_SCOPES = "wiring" }
local G = "\226\128\139"

write(DIR .. "/prompt.md", "Do it")
check("command", fx.command(spec{ model = "m", effort = "low" }, DIR).argv,
  { "fx", "--permission-mode", "ask", "--model", "m", "--effort", "low", "--", "{prompt}" })
check("command with fx's own model", fx.command(spec(), DIR).argv, { "fx", "--permission-mode", "ask", "--", "{prompt}" })
check("env: no way back for Rex, no update, no keychain", fx.command(spec(), DIR).env, ENV)
write(DIR .. "/prompt.md", "/status of the work")
check("a brief is never a command", fx.command(spec(), DIR).argv[5], G .. "{prompt}")

local ID = "cdf5v1LLukjX"
local LOG = TMP .. "/fx/sessions/v2/" .. ID .. "/log.jsonl"
check("resume, a conversation that has no log", { select(2, fx.resume(spec(), { conversation = ID }, DIR)) }, { "no_conversation" })
check("resume, no conversation", { select(2, fx.resume(spec(), {}, DIR)) }, { "no_conversation" })
write(LOG, "")
write(DIR .. "/message.md", "More")
local back = fx.resume(spec{ model = "m" }, { conversation = ID }, DIR, DIR .. "/message.md")
check("resume with a message", back.argv, { "fx", "--permission-mode", "ask", "--model", "m", "--resume", ID, "--", "{prompt}" })
check("resume has the same env", back.env, ENV)
check("resume with nothing to say, of what an adopted pane told Rex",
  fx.resume(spec(), { conversation = TMP .. "/fx/sessions/v2/" .. ID }, DIR).argv, { "fx", "--permission-mode", "ask", "--resume", ID })

for _, kind in ipairs{ "task", "session" } do
  for _, level in ipairs{ "write", "write+push" } do
    check("access " .. level .. " " .. kind, { fx.access_for(spec{ access = level, kind = kind }) }, { true })
    check("always asks: " .. level .. " " .. kind, fx.command(spec{ access = level, kind = kind }, DIR).argv[3], "ask")
  end
  local can, why = fx.access_for(spec{ access = "read-only", kind = kind })
  check("read-only is refused, and why", { can, why:find("no read-only mode", 1, true) ~= nil }, { false, true })
end
check("detect", { fx.detect{ name = "fx" }, fx.detect{ name = "fx", argv0 = "fx-dispatched" }, fx.detect{ name = "zsh" }, fx.detect(nil) },
  { true, true, false, false })

-- ---- messages and the screen ---------------------------------------------------------

for _, text in ipairs{ "hello", "a /status", "!ls", "/compact", "/compact\n" } do
  check("as it is: " .. text, fx.as_message(text), text)
end
for _, text in ipairs{ "/Users/x/file is wrong", "/nonsense", " /statuses", "/compact\nand go on", "/compact the names", "/model big", "/permissions yolo" } do
  check("not a command: " .. text, fx.as_message(text), G .. text)
end

local FOOT = "\r\n\r\n\27[0m\27[38;5;245mask · m\27[0m\r\n\r\n"
local function screen(box) return "┃ \27[1man earlier message\27[0m\r\n\r\n  Hello.\r\n\r\n\27[38;5;255m┃\27[0m " .. box .. FOOT end
check("an empty box", fx.draft(screen("")), "")
check("a draft", fx.draft(screen("half typed\r\n┃ two")), "halftypedtwo")
check("a question: nobody can tell", fx.draft("┃ do it\r\n\r\n──────\r\n  Permission needed\r\n  ❯ 1. Yes\r\n──────\r\n1–3 choose now\r\n"), nil)
check("at the shell", fx.draft("┃ do it\r\n\r\n  Hello.\r\n\r\n┃\r\n\r\nask · m\r\n$ ls\r\na\r\n$ \r\n"), nil)
check("no screen", fx.draft(nil), nil)
check("unsent", fx.unsent(screen("go on\r\n┃ now"), "go on\nnow"), true)
check("unsent, guarded", fx.unsent(screen(G .. "/x y"), "/x y"), true)
check("unsent, and something else", fx.unsent(screen("go on now please"), "go on now"), false)
check("sent", fx.unsent(screen(""), "go on"), false)
check("a long one", fx.unsent(screen("[Pasted text #1, 3 lines]"), "a\nb\nc"), true)
check("another long one", fx.unsent(screen("[Pasted text #1, 4 lines]"), "a\nb\nc"), false)

-- A message taller than the box, which scrolls: an arrow right after the first line's bar, then its end.
local function scrolled(...) return (screen("\r\n┃ " .. table.concat({ ... }, "\r\n┃ ")):gsub("┃\27%[0m \r\n┃ ", "┃↑\27[0m", 1)) end
local LIST = "- no 1\n- no 2\n\n- no 3\n- no 4"
check("the arrow is where fx has it", scrolled("- no 3", "- no 4"):find("┃↑\27[0m- no 3\r\n┃ - no 4", 1, true) ~= nil, true)
check("scrolled: unsent", fx.unsent(scrolled("- no 3", "- no 4"), LIST), true)
check("scrolled, a blank line first: the arrow is alone", fx.unsent(scrolled("", "- no 3", "- no 4"), LIST), true)
check("scrolled, in the middle of a line", fx.unsent(scrolled("o 2", "", "- no 3", "- no 4"), LIST), true)
local LONG = ("a finding of some length, "):rep(30)
check("scrolled, a long one", fx.unsent(scrolled(LONG:sub(-400, -201), LONG:sub(-200)), LONG), true)
check("scrolled, and more typed after it", fx.unsent(scrolled("- no 3", "- no 4 and"), LIST), false)
check("scrolled, and another text", fx.unsent(scrolled("- no 8", "- no 9"), LIST), false)
check("scrolled, something in front of the whole", fx.unsent(scrolled("- no 3", "- no 4"), "- no 3\n- no 4"), false)
check("the end of it, not scrolled, is someone's own", fx.unsent(screen("- no 4"), LIST), false)
check("scrolled, blank lines only: still a draft", fx.draft(scrolled("", "")) ~= "", true)

-- A command, under its menu, and after.
local RULE = ("─"):rep(40)
local MENU = "┃ hi\r\n\r\n  Hello.\r\n\r\n┃ /compact\r\n" .. RULE .. "\r\ncommands\r\n  /compact      summarize\r\n" .. RULE .. "\r\n↑↓ navigate     enter use\r\n"
check("a command under its menu is unsent", fx.unsent(MENU, "/compact"), true)
check("another one isn't ours", fx.unsent(MENU:gsub("┃ /compact", "┃ /comp"), "/compact"), false)
check("nor a question's Enter", fx.unsent("┃ /compact\r\n\r\n" .. RULE .. "\r\n  Permission needed\r\n" .. RULE .. "\r\n", "/compact"), false)
check("not taken yet", fx.taken(MENU, "/compact", { state = "idle" }), nil)
local gone = fx.taken(screen(""), "/compact", { state = "idle" })
check("taken: it arrived, and no turn comes of it", { #gone, gone[1].type, gone[1].hash, gone[2].type }, { 2, "prompt", store.hash("/compact"), "turn_ended" })
check("a message is never taken on an empty box's word", fx.taken(screen(""), "go on", { state = "idle" }), nil)
check("held while it works", { fx.holds("/compact", { state = "working" }), fx.holds("/compact", { state = "idle" }), fx.holds("go", { state = "working" }) }, { true, false, false })

-- ---- what its files say --------------------------------------------------------------

local seq, clock = 0, 1798827166000
local function log(line, id)
  seq, clock = seq + 1, clock + 10
  write(TMP .. "/fx/sessions/v2/" .. (id or ID) .. "/log.jsonl", '{"v":1,"seq":' .. seq .. ',"ts":' .. clock .. "," .. line .. ',"crc":"0"}\n', "a")
end
local function item(kind, data) log('"kind":"item","turn":1,"type":"' .. kind .. '","data":' .. data) end
local function trace(action, id, pid)
  write(DIR .. "/fx-trace.log", clock .. " [wiring] action=" .. action .. " session=" .. id .. " pid=" .. pid .. "\n", "a")
end
local snap = { tab_ours = true }
-- What report says, its lines by type; told = false: the script is ended before it is remembered.
local function report(told, later)
  local lines, written = fx.report(snap, DIR, clock / 1000 + (later or 0))
  if written and told ~= false then written() end
  local types = {}
  for _, l in ipairs(lines) do types[#types + 1] = l.type end
  return table.concat(types, " "), lines
end
local function prompt(text)
  log('"kind":"input_accepted","id":1,"text":' .. rex.json.encode(text))
  log('"kind":"turn_started","turn":1')
  item("user", '{"text":"x"}')
  log('"kind":"input_delivered","id":1')
end
local function finish(text)
  log('"kind":"set","key":"usage","value":{"input_tokens":900,"output_tokens":20,"cache_read_tokens":null}')
  item("assistant", '{"text":' .. rex.json.encode(text) .. "}")
  log('"kind":"turn_committed","turn":1')
end
local function retry(state, more) item("model_recovery", '{"state":"' .. state .. '","attempt":1' .. (more or "") .. "}") end

os.remove(LOG)
check("nothing yet", { report() }, { "", {} })
trace("StoreOpen", "-", 7) trace("Open", ID, 7)
check("open, and no log yet", { report() }, { "", {} })
log('"kind":"session_created","id":"' .. ID .. '","workspace":"/w","role":"root","host":"app"')
prompt(G .. "/status of the work")
item("assistant", '{"text":"Let me look."}')
item("tool_result", '{"preview":"' .. ("x"):rep(500) .. '"}')
local types, lines = report(false)
check("its start and the prompt", types, "harness prompt")
check("which conversation", { lines[1].conversation, lines[1].transcript }, { ID, LOG })
check("the prompt's hash is the message's", lines[2].hash, store.hash("/status of the work"))
check("ended before it was remembered: said again", (report()), "harness prompt")
check("and once", (report()), "")
finish("All is well.")
types, lines = report()
check("a turn's end", types, "turn_ended usage")
check("its answer is what was said last", { read(DIR .. "/answer.md"), lines[1].preview, lines[1].queued }, { "All is well.", "All is well.", 0 })
check("its tokens", { lines[2].scope, lines[2].input, lines[2].output, lines[2].cache_read }, { "total", 900, 20, nil })
check("answer", fx.answer{ transcript = LOG }, "All is well.")
check("answer, no transcript", fx.answer{}, nil)

-- A half-written line waits for its end.
write(LOG, '{"v":1,"seq":99,"ts":' .. clock + 1 .. ',"kind":"input_acc', "a")
check("half a line", (report()), "")
write(LOG, 'epted","id":2,"text":"go"}\n', "a")
check("the rest of it", (report()), "prompt")
log('"kind":"input_accepted","id":3,"text":"and this"')
check("a message into the running turn", (report()), "prompt")
finish("Done both.")
types, lines = report()
check("two messages, one of them not delivered", { types, lines[1].queued }, { "turn_ended usage", 2 })
log('"kind":"input_delivered","id":2') log('"kind":"input_delivered","id":3')

-- The model away.
prompt("again")
retry("waiting", ',"cause":"offline"') retry("retrying")
check("a short wait says nothing", (report(nil, 119)), "prompt")
types, lines = report(nil, 121)
check("two minutes of it", { types, lines[1].final, lines[1].message:find("offline", 1, true) ~= nil }, { "error", false, true })
check("said once", (report(nil, 300)), "")
retry("recovered")
check("it is back", (report()), "working")
finish("Here.") report()
prompt("blip") retry("waiting") retry("recovered") finish("Here.")
check("a short one that ended", (report(nil, 500)), "prompt turn_ended usage")

-- Refused, and not let in.
prompt("bad") item("model_call", '{"outcome":"failed","failure":"invalid_request","failure_detail":"HTTP 400"}')
retry("need_user", ',"need":"rejected","message":"The provider rejected this request"')
types, lines = report()
check("a refused request, at once", { types, lines[2].final, lines[2].message }, { "prompt error", true, "The provider rejected this request" })
log('"kind":"turn_interrupted","turn":1,"reason":"cancel"') report()
prompt("who") item("model_call", '{"outcome":"failed","failure":"unauthorized","failure_detail":"HTTP 401 · no"}')
log('"kind":"turn_interrupted","turn":1,"reason":"failed"')
types, lines = report()
check("401", { types, lines[2].final, lines[2].message }, { "prompt error", true, "HTTP 401 · no" })
prompt("long error") item("model_call", '{"outcome":"failed","failure_detail":"' .. ("é"):rep(400) .. '"}')
log('"kind":"turn_interrupted","turn":1,"reason":"failed"')
types, lines = report()
check("an error's text is 300 bytes at most, no character halved", { #lines[2].message <= 300, lines[2].message:sub(-2) }, { true, "é" })
prompt("stop me") log('"kind":"turn_interrupted","turn":1,"reason":"cancel"')
types, lines = report()
check("Escape", { types, lines[2].by }, { "prompt interrupted", "user" })

-- Stopped within the second after a prompt: the log is read after the stop, and doesn't undo it.
prompt("just before")
snap.ended = os.date("!%Y-%m-%dT%H:%M:%SZ", math.floor(clock / 1000))
log('"kind":"turn_interrupted","turn":1,"reason":"cancel"')
check("a prompt from before the end", (report()), "interrupted")
clock = clock + 2000
prompt("and on")
check("one from after it", (report()), "prompt")
log('"kind":"turn_interrupted","turn":1,"reason":"cancel"') report()
snap.ended = nil

-- What is not the run: an fx its agent starts, which has the same trace, and a subagent's session.
for id, who in pairs{ askaskaskask = '"role":"root","host":"ask"', subsubsubsub = '"role":"subagent","host":"app"' } do
  trace("Open", id, 8)
  log('"kind":"session_created","id":"' .. id .. '",' .. who, id)
  log('"kind":"input_accepted","id":1,"text":"no"', id)
  check("not the run: " .. who, (report()), "")
  trace("StoreClose", "-", 8)
  check("nor is its end", (report()), "")
end

-- The same between two reads: several of them, in and out.
for n = 1, 3 do
  local id = "quickquick0" .. n
  trace("StoreOpen", "-", 20 + n) trace("Open", id, 20 + n)
  log('"kind":"session_created","id":"' .. id .. '","role":"root","host":"ask"', id)
  trace("Close", id, 20 + n) trace("StoreClose", "-", 20 + n)
end
trace("Open", "nologatall00", 30) trace("StoreClose", "-", 30)
check("another fx that came and went in one read", (report()), "")
-- And a whole fx of the agent's own, in a terminal of its own, while the run's is there.
trace("Open", ID, 1) report() -- pid 1 is always there
trace("Open", "otherotherot", 31)
log('"kind":"session_created","id":"otherotherot","role":"root","host":"app"', "otherotherot")
trace("StoreClose", "-", 31)
check("another fx like it, while ours is there", (report()), "")
check("the run is still followed", read(DIR .. "/conversation"), ID .. "\n")

-- It leaves, and comes back in the same conversation, its turn cut off.
prompt("long") report()
trace("Open", ID, 7) report()
trace("Close", ID, 7) trace("StoreClose", "-", 7)
check("it left", (report()), "harness_exited")
trace("Open", ID, 9)
log('"kind":"turn_interrupted","turn":1,"reason":"crash"') log('"kind":"turn_started","turn":2')
check("back, and at it again", (report()), "harness working")

-- An adopted pane: from when it was adopted on.
DIR = TMP .. "/adopted"
write(DIR .. "/conversation", TMP .. "/fx/sessions/v2/" .. ID .. "\n")
snap = { tab_ours = false, started = os.date("!%Y-%m-%dT%H:%M:%SZ", math.floor(clock / 1000) + 2) }
clock = clock + 5000
finish("After.")
types, lines = report()
check("adopted", { types, lines[2].preview }, { "harness turn_ended usage", "After." })

-- Each line folds as the other agents' do.
local s = reduce.fold(nil, { type = "created", t = "2027-01-01T10:00:00Z", run = RUN, kind = "session", harness = "fx", cwd = "/", access = "write" })
local n = 0
for _, l in ipairs{ { type = "started", block = "b", session = "s", prompt_hash = "h" }, { type = "status", state = "working" },
  { type = "harness", conversation = ID }, { type = "prompt", hash = "h" }, { type = "error", message = "m", final = false },
  { type = "working" }, { type = "turn_ended", queued = 0, background = 0, answer = "answer.md", bytes = 1, preview = "x" }, { type = "status", state = "done" } } do
  n = n + 1
  l.t = "2027-01-01T10:00:" .. string.format("%02d", n) .. "Z"
  s = reduce.fold(s, l)
end
check("one turn, no error left, nobody typed", { s.state, s.turns, s.error, s.attended, s.conversation }, { "idle", 1, nil, false, ID })

-- The other two report for themselves: the script reads nothing for them.
for _, name in ipairs{ "claude", "pi" } do check(name .. " has no report", dofile(CODE .. "/adapters/" .. name .. ".lua").report, nil) end

os.getenv = getenv
if TMP:match("^/tmp/dispatch%-l6%.%w+$") then rex.exec({ "rm", "-rf", TMP }) end
