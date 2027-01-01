-- What an action and the listening script both do to a run: start it, type to
-- it, ask it to leave, close it, resume it. Each operation appends its own line
-- to the run's journal and returns what it did, or nil, code, message (the
-- codes are contracts/actions.json's).
--
--   local ops = dofile(HERE .. "/ops.lua")
--
-- An operation's own lines are written as `ops.src`: "daemon" unless the
-- caller says otherwise. init.lua sets it to "action".

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local HOME = os.getenv("HOME") or ""

local store = dofile(HERE .. "/store.lua")
local reduce = dofile(HERE .. "/reduce.lua")
local rexapi = dofile(HERE .. "/rexapi.lua")
local lib = dofile(HERE .. "/../agents/lib.lua")

local M = { src = "daemon", store = store, reduce = reduce, rexapi = rexapi }

local quote = lib.shell_quote
local ACTIVE = { starting = true, working = true, waiting = true }
M.ACTIVE = ACTIVE

local function append(run, line)
  line.src = line.src or M.src
  return store.append(run, line)
end

local function expand(path) return (path:gsub("^~", HOME, 1)) end

-- The run's spec. An empty list or object can't be written by rex.json (both
-- become {}), so they are left out of run.json and put back here.
local function spec_of(run)
  local spec = store.read_json(store.path(run, "run.json"))
  if spec then
    spec.allow = spec.allow or {}
    spec.extra = spec.extra or {}
  end
  return spec
end
M.spec = spec_of

local function no_such_run(run) return nil, "no_such_run", "no run called " .. tostring(run) end

-- A run id names a folder, so nothing else may be passed on as one.
function M.snapshot(run)
  if type(run) ~= "string" or not run:match("^%d%d%d%d%-%d%d%d%d%-[a-z0-9]+$") then return no_such_run(run) end
  local snap = store.snapshot(run)
  if not snap then return no_such_run(run) end
  return snap
end

-- ---- harnesses -------------------------------------------------------------

local function adapter_dirs()
  local dirs, test = {}, os.getenv("DISPATCH_TEST_ADAPTERS")
  if test and test ~= "" then dirs[1] = test end
  dirs[#dirs + 1] = HERE .. "/adapters"
  return dirs
end

function M.adapter(name)
  if type(name) ~= "string" or not name:match("^[a-z][a-z0-9-]*$") then return nil end
  for _, dir in ipairs(adapter_dirs()) do
    local path = dir .. "/" .. name .. ".lua"
    if store.exists(path) then return dofile(path) end
  end
  return nil
end

local function adapter_names()
  local names, seen = {}, {}
  for _, dir in ipairs(adapter_dirs()) do
    local r = rex.exec({ "/bin/ls", dir }, { timeout = 5 })
    for file in (r and r.ok and r.stdout or ""):gmatch("[^\n]+") do
      local name = file:match("^([a-z][a-z0-9-]*)%.lua$")
      if name and not seen[name] then
        seen[name] = true
        names[#names + 1] = name
      end
    end
  end
  table.sort(names)
  return names
end

-- Is the command there? The pane runs in a login shell, whose PATH can have
-- more on it than the server's, so ask that shell before saying no.
local function installed(bin)
  local probe = 'command -v -- "$1" >/dev/null 2>&1'
  local r = rex.exec({ "/bin/sh", "-c", probe, "sh", bin }, { timeout = 5 })
  if r and r.ok then return true end
  r = rex.exec({ os.getenv("SHELL") or "/bin/zsh", "-lic", "command -v -- " .. quote(bin) .. " >/dev/null 2>&1" },
    { timeout = 5, stdin = "" })
  return r ~= nil and r.ok
end

function M.harnesses()
  local out = {}
  for _, name in ipairs(adapter_names()) do
    local a = M.adapter(name)
    out[#out + 1] = {
      name = a.name, app = a.app, tier = a.tier, installed = installed(a.bin),
      models = a.models or {}, efforts = a.efforts or {},
      access = { ["read-only"] = a.access["read-only"] == true, write = a.access.write == true,
        ["write+push"] = a.access["write+push"] == true },
    }
  end
  return out
end

-- ---- arguments to a spec ---------------------------------------------------

local STRINGS = { "cwd", "prompt", "prompt_file", "profile", "harness", "model", "effort", "kind", "label", "session",
  "new_session", "split", "anchor", "access", "keep_tab", "owner", "ref", "key", "report" }
local NUMBERS = { "ratio", "budget" }
local BOOLEANS = { "focus", "from", "queue" }
local JSON = { "allow", "extra" }
local DURATIONS = { "timeout", "wait_limit" }
-- What a finished run.json calls some of them, so one can be given as a spec_file.
local ALSO = { timeout_s = "timeout", wait_limit_s = "wait_limit", budget_usd = "budget" }
-- Fields of a run.json that say nothing about a new start.
local IGNORED = { run = true, created = true }

local KINDS = { task = true, session = true }
local LEVELS = { ["read-only"] = true, write = true, ["write+push"] = true }
local KEEP = { never = true, ["on-failure"] = true, always = true }
local REPORTS = { none = true, expected = true }

local KNOWN = {}
for _, list in ipairs{ STRINGS, NUMBERS, BOOLEANS, JSON, DURATIONS } do
  for _, name in ipairs(list) do KNOWN[name] = true end
end

local function bad(message) return nil, "bad_args", message end

-- The arguments and the spec_file as one table; the arguments win.
local function merge(args)
  local out = {}
  if args.spec_file and args.spec_file ~= "" then
    local path = expand(args.spec_file)
    local text = store.read(path)
    if not text then return bad("spec_file: cannot read " .. path) end
    local file = rex.json.decode(text)
    if type(file) ~= "table" then return bad("spec_file: " .. path .. " is not a JSON object") end
    for k, v in pairs(file) do
      local name = ALSO[k] or k
      if KNOWN[name] then out[name] = v
      elseif not IGNORED[k] then return bad("spec_file: no argument called " .. tostring(k)) end
    end
    if type(out.from) == "string" then out.from = nil end -- a run.json's: the line itself
    -- A prompt file beside the spec file.
    local pf = out.prompt_file
    if type(pf) == "string" and not pf:match("^[/~]") then out.prompt_file = path:match("^(.*)/[^/]*$") .. "/" .. pf end
    -- One of a pair given as an argument replaces the other from the file.
    if args.profile then out.harness, out.model, out.effort = nil, nil, nil end
    if args.harness then out.profile, out.model, out.effort = nil, nil, nil end
    if args.prompt then out.prompt_file = nil end
    if args.prompt_file then out.prompt = nil end
    if args.session then out.new_session = nil end
    if args.new_session then out.session = nil end
  end
  for k in pairs(KNOWN) do
    if args[k] ~= nil then out[k] = args[k] end
  end
  return out
end
M.merge = merge

-- Every argument as its own type. `rex do` already makes them so from a
-- command line, but --args and a spec_file can hold anything.
local function typed(a)
  for _, k in ipairs(STRINGS) do
    local v = a[k]
    if type(v) == "number" or type(v) == "boolean" then v = tostring(v) end
    if v ~= nil and type(v) ~= "string" then return bad(k .. " must be text") end
    a[k] = v ~= "" and v or nil
  end
  for _, k in ipairs(NUMBERS) do
    if a[k] ~= nil then
      local n = tonumber(a[k])
      if not n then return bad(k .. " must be a number") end
      a[k] = n
    end
  end
  for _, k in ipairs(BOOLEANS) do
    local v = a[k]
    if v == "true" then v = true elseif v == "false" then v = false end
    if v ~= nil and type(v) ~= "boolean" then return bad(k .. " must be true or false") end
    a[k] = v
  end
  for _, k in ipairs(JSON) do
    local v = a[k]
    if type(v) == "string" then
      if v == "" then v = nil else
        v = rex.json.decode(v)
        if v == nil then return bad(k .. " must be JSON") end
      end
    end
    if v ~= nil and type(v) ~= "table" then return bad(k .. " must be JSON: " .. (k == "allow" and "a list" or "an object")) end
    a[k] = v
  end
  for _, k in ipairs(DURATIONS) do
    local v = a[k]
    if v == "" then v = nil end
    if v ~= nil and v ~= "none" then
      local s = store.duration(v)
      if not s or s <= 0 then return bad(k .. " must be like 90s, 20m, 2h, 1d, a number of seconds, or none") end
      v = s
    end
    a[k] = v
  end
  return a
end

-- A folder as an absolute path with no "..", and its real path; nil if there
-- is no such folder.
local function folder(path)
  local r = rex.exec({ "/bin/sh", "-c", 'cd -- "$1" 2>/dev/null && pwd && pwd -P', "sh", path },
    { timeout = 5, env = { CDPATH = false } })
  if not r or not r.ok then return nil end
  return r.stdout:match("^([^\n]+)\n([^\n]+)")
end

local function rooted(cwd, real)
  local list = lib.read_file((os.getenv("XDG_CONFIG_HOME") or (HOME .. "/.config")) .. "/agents/trusted-roots")
  return lib.under_root(cwd, list, HOME) or lib.under_root(real, list, HOME)
end

local function keys_of(t)
  local out = {}
  for k in pairs(t or {}) do out[#out + 1] = k end
  table.sort(out)
  return table.concat(out, ", ")
end

-- The line that ends a message from another agent (agents/init.lua writes the
-- same one): who it is from, and that the answer goes back. nil when the
-- caller's pane is not an agent.
function M.from_line(block)
  local who = block and rexapi.agent_in(block)
  if not who then return nil end
  return string.format('(from %s in tab "%s", the lead. Do just this and end your turn with a short summary, which goes back to it)',
    who.agent, who.tab)
end

-- A harness must get exactly the text that was saved, so anything a terminal
-- would act on instead of passing on (an escape that ends the paste early,
-- say) is dropped before it is saved.
local function clean(text)
  return (text:gsub("\r\n?", "\n"):gsub("[%z\1-\8\11-\31\127]", ""))
end

-- Arguments to a full spec. `args` also takes what the action knows of its
-- caller: caller_session, caller_block. Returns the spec and the first
-- message's text, or nil, code, message.
function M.resolve(args)
  local a, code, why = merge(args)
  if not a then return nil, code, why end
  a, code, why = typed(a)
  if not a then return nil, code, why end

  local kind = a.kind or "task"
  if not KINDS[kind] then return bad("kind is task or session, not " .. kind) end
  if a.report and not REPORTS[a.report] then return bad("report is none or expected, not " .. a.report) end
  if a.keep_tab and not KEEP[a.keep_tab] then return bad("keep_tab is never, on-failure or always, not " .. a.keep_tab) end
  if a.access and not LEVELS[a.access] then return bad("access is read-only, write or write+push, not " .. a.access) end
  if a.budget and a.budget <= 0 then return bad("budget is an amount in dollars, more than 0") end

  -- The prompt.
  if a.prompt and a.prompt_file then return bad("give prompt or prompt_file, not both") end
  local prompt = a.prompt
  if a.prompt_file then
    local path = expand(a.prompt_file)
    if path:sub(1, 1) ~= "/" then return bad("prompt_file must be an absolute path (or start with ~)") end
    prompt = store.read(path)
    if not prompt then return bad("prompt_file: cannot read " .. path) end
  end
  if not prompt or not prompt:find("%S") then return bad("a first message is needed: prompt or prompt_file") end
  prompt = clean(prompt)

  -- Where it goes.
  if a.session and a.new_session then return bad("give session or new_session, not both") end
  local anchor
  if a.split then
    if not rexapi.SPLITS[a.split] then return bad("split is right, left, below or above, not " .. a.split) end
    if a.new_session then return bad("a new session starts with a tab: split does not go with new_session") end
    anchor = rexapi.block_id(a.anchor or args.caller_block)
    if not anchor then return bad("split needs a pane to split beside: anchor") end
    if not rexapi.exists(anchor) then return bad("anchor: no such pane: " .. anchor) end
  end
  if a.ratio and (a.ratio <= 0 or a.ratio >= 1) then return bad("ratio is between 0 and 1") end

  -- Who does it.
  if a.profile and a.harness then return bad("give profile or harness, not both") end
  local harness, model, effort, profile = a.harness, a.model, a.effort, nil
  if not harness then
    local all = store.profiles()
    profile = a.profile or all.default
    local p = all.profiles[profile]
    if not p then
      return nil, "unknown_profile", "no profile called " .. tostring(profile) .. "; there are: " .. keys_of(all.profiles)
    end
    harness, model, effort = p.harness or p.agent, model or p.model, effort or p.effort
  end
  local adapter = M.adapter(harness)
  if not adapter then
    return nil, "unknown_harness", "no harness called " .. tostring(harness) .. "; there are: " .. table.concat(adapter_names(), ", ")
  end

  local config = store.config()
  local defaults = config.defaults[kind]
  local function limit(name)
    local v = a[name]
    if v == nil then v = defaults[name] end
    if v == nil or v == "none" then return nil end
    return store.duration(v)
  end

  for _, pattern in ipairs(a.allow or {}) do
    if type(pattern) ~= "string" or pattern == "" then return bad("allow is a list of command patterns, as text") end
  end
  if a.allow and next(a.allow) ~= nil and #a.allow == 0 then return bad("allow must be a JSON list") end
  if a.extra and #a.extra > 0 then return bad("extra must be a JSON object") end

  if not a.cwd then return bad("cwd is needed: where the agent works") end
  local cwd = expand(a.cwd)
  if cwd:sub(1, 1) ~= "/" then return bad("cwd must be an absolute path (or start with ~)") end
  local path, real = folder(cwd)
  if not path then return nil, "cwd_missing", "no such folder: " .. cwd end

  local label = a.label
  if not label and a.prompt_file then
    label = lib.basename(a.prompt_file)
    label = label:match("^(.+)%.[^.]*$") or label
  end

  local spec = {
    kind = kind, profile = profile, harness = harness, model = model, effort = effort,
    cwd = path, prompt_file = "prompt.md", label = label or harness,
    session = a.session or (not a.new_session and args.caller_session) or nil, new_session = a.new_session,
    split = a.split, anchor = anchor, ratio = a.ratio, focus = a.focus == true,
    access = a.access or defaults.access,
    allow = a.allow and #a.allow > 0 and a.allow or nil,
    timeout_s = limit("timeout"), wait_limit_s = limit("wait_limit"), budget_usd = a.budget,
    keep_tab = a.keep_tab or defaults.keep_tab,
    owner = a.owner or "cli", ref = a.ref, key = a.key, queue = a.queue == true,
    report = a.report or "none",
    extra = a.extra and next(a.extra) ~= nil and a.extra or nil,
  }

  local can, unfit = adapter.access[spec.access], nil
  if adapter.access_for then can, unfit = adapter.access_for(spec) end
  if not can then
    return nil, "access_unsupported", unfit or harness .. " cannot enforce access " .. spec.access .. " for a " .. kind
  end
  if kind == "task" and not rooted(path, real) then
    return nil, "cwd_untrusted", path .. " is not under a trusted root (~/.config/agents/trusted-roots), so "
      .. harness .. " would stop at its trust prompt"
  end
  if not installed(adapter.bin) then
    return nil, "harness_missing", adapter.bin .. " is not installed on this machine"
  end

  if a.from then
    spec.from = M.from_line(rexapi.block_id(args.caller_block))
    if spec.from then prompt = prompt .. "\n\n" .. spec.from end
  end
  return spec, prompt
end

-- ---- limits ----------------------------------------------------------------

-- Does `text` match a pattern where * is any run of characters?
function M.matches(pattern, text)
  local lua = pattern:gsub("[%^%$%(%)%%%.%[%]%+%-%?]", "%%%0"):gsub("%*", ".*")
  return text:match("^" .. lua .. "$") ~= nil
end

-- The session a spec's tab would open in; nil when it does not exist yet.
local function session_for(spec)
  if spec.split then return rexapi.session_of(spec.anchor) end
  if spec.new_session then return rexapi.find_session(spec.new_session) end
  if spec.session then return rexapi.find_session(spec.session) end
  return rexapi.first_session()
end

-- The dispatcher's open panes in a session, from Rex: a run that has ended can
-- still have its tab, and is in no index of open runs.
local function ours_in(session)
  local n = 0
  for _, block in ipairs(rexapi.blocks(session)) do
    local run = store.block_run(block)
    local snap = run and store.snapshot(run)
    if snap and snap.tab_ours and snap.block == block then n = n + 1 end
  end
  return n
end

-- Is there a place for this spec? true, or false, which limit, how many are
-- there now. A run whose tab is being opened this moment has only its `created`
-- line, and has taken its place already. Ask under store.lock.
function M.room(spec)
  local limits = store.config().limits
  local active, owners, opening = 0, {}, {}
  for _, run in ipairs(store.open()) do
    local snap = store.snapshot(run)
    local opens = snap and run ~= spec.run and snap.state == "queued" and not snap._.queued
    if opens then opening[#opening + 1] = run end
    if opens or (snap and ACTIVE[snap.state]) then
      active = active + 1
      owners[#owners + 1] = snap.owner
    end
  end
  if active >= limits.active then return false, "active", active end
  for pattern, most in pairs(limits.per_owner) do
    if M.matches(pattern, spec.owner) then
      local n = 0
      for _, owner in ipairs(owners) do
        if M.matches(pattern, owner) then n = n + 1 end
      end
      if n >= most then return false, "per_owner " .. pattern, n end
    end
  end
  local session = session_for(spec)
  if session then
    local n = ours_in(session)
    for _, run in ipairs(opening) do
      local other = spec_of(run)
      if other and session_for(other) == session then n = n + 1 end
    end
    if n >= limits.per_session then return false, "per_session", n end
  end
  return true
end

-- ---- starting --------------------------------------------------------------

-- The shell command line for what an adapter answered. The message is read
-- from its file by the shell that runs it: its text is never on a command
-- line that is typed, or in the shell's history.
local function command_line(c, message_file)
  local words, names = {}, {}
  for k in pairs(c.env or {}) do names[#names + 1] = k end
  table.sort(names)
  for _, k in ipairs(names) do words[#words + 1] = k .. "=" .. quote(c.env[k]) end
  for _, arg in ipairs(c.argv) do
    local before, after = arg:match("^(.-){prompt}(.*)$")
    if before and message_file then
      words[#words + 1] = (before ~= "" and quote(before) or "") .. '"$(cat ' .. quote(message_file) .. ')"'
        .. (after ~= "" and quote(after) or "")
    else
      words[#words + 1] = quote(arg)
    end
  end
  return table.concat(words, " ")
end

-- A run whose pane could not be opened has ended. Left `queued`, the listening
-- script would start it later, after the caller was told it had failed.
local function give_up(run, why)
  if M.src == "action" then
    append(run, { type = "stop_requested", reason = reduce.preview("could not start: " .. why, 200) })
  else
    local snap = store.snapshot(run)
    append(run, { type = "verdict", to = "failed", reason = "start", rule = "start", seen = snap and snap.lines or 0 })
  end
end

-- Open a created run's pane and type the harness's command into it.
function M.launch(run)
  local spec = spec_of(run)
  if not spec then return no_such_run(run) end
  local function fail(code, message)
    give_up(run, message)
    return nil, code, message
  end
  local adapter = M.adapter(spec.harness)
  if not adapter then return fail("unknown_harness", "no harness called " .. spec.harness) end
  local dir = store.dir(run)
  if adapter.prepare then
    local _, err = adapter.prepare(spec, dir)
    if err then return fail("bad_args", err) end
  end
  local file = store.path(run, "prompt.md")
  -- Before the pane opens: `started` must reach the journal before the
  -- harness's own report that it took the message.
  local hash = store.hash(store.read(file) or "")
  local command = command_line(adapter.command(spec, dir), file)
  local warning, retry = lib.trust_if_rooted(spec.cwd)
  local place, code, why = rexapi.open{
    session = spec.session, new_session = spec.new_session, label = spec.label, cwd = spec.cwd,
    input = (retry or "") .. command, focus = spec.focus, split = spec.split, anchor = spec.anchor, ratio = spec.ratio,
  }
  if not place then return fail(code, why) end
  store.set_block(place.block, run)
  append(run, { type = "started", block = place.block, session = place.session, window = place.window,
    prompt_hash = hash, command = reduce.preview(command, 600) })
  place.warning = warning
  return place
end

-- What a repeated start answers: the run the first one made.
local function again(run, snap)
  return { run = run, state = snap.state, block = snap.block, session = snap.session, window = snap.window,
    dir = store.dir(run), existing = true }
end

-- dispatch_start: everything from arguments to an open tab. Returns the
-- action's answer, or nil, code, message, and (at_limit) the limit's details.
function M.start(args)
  -- The key first: a repeated start answers the first run whatever else it says.
  local a, code, why = merge(args)
  if not a then return nil, code, why end
  local key = a.key ~= nil and a.key ~= "" and tostring(a.key) or nil
  local first = key and store.key_run(key)
  local snap = first and store.snapshot(first)
  if snap then return again(first, snap) end

  local spec, prompt, message = M.resolve(args)
  if not spec then return nil, prompt, message end
  if spec.new_session == nil and not session_for(spec) then
    return nil, "no_session", spec.session and ("no Rex session called " .. spec.session .. " (new_session= makes one)")
      or "Rex has no sessions (new_session= makes one)"
  end
  -- From here to the `created` line one start at a time: two with the same key,
  -- or for the last place, must not both go on.
  if not store.lock(20) then return nil, "rex_failed", "other starts have held the lock for 20 s; try again" end
  first = key and store.key_run(key)
  snap = first and store.snapshot(first)
  if snap then
    store.unlock()
    return again(first, snap)
  end
  local room, limit, active = M.room(spec)
  if not room and not spec.queue then
    store.unlock()
    return nil, "at_limit", "the limit is reached (" .. limit .. ": " .. active .. "); queue=true waits for a place",
      { limit = limit, active = active }
  end

  spec.run, spec.created = store.new_id(), store.now()
  local run = store.create(spec)
  store.write(store.path(run, "prompt.md"), prompt)
  append(run, {
    type = "created", src = "action", kind = spec.kind, owner = spec.owner, ref = spec.ref, label = spec.label,
    harness = spec.harness, model = spec.model, effort = spec.effort, profile = spec.profile, cwd = spec.cwd,
    access = spec.access, report = spec.report, keep_tab = spec.keep_tab, timeout_s = spec.timeout_s,
    wait_limit_s = spec.wait_limit_s, budget_usd = spec.budget_usd, key = spec.key, queued = not room or nil,
  })
  store.unlock()
  if not room then return { run = run, state = "queued", dir = store.dir(run) } end

  local place
  place, code, why = M.launch(run)
  if not place then return nil, code, why, { run = run } end
  return { run = run, state = "starting", block = place.block, session = place.session, window = place.window,
    dir = store.dir(run), warning = place.warning }
end

-- ---- messages --------------------------------------------------------------

local function message_of(snap, msg)
  for _, m in ipairs(snap.messages or {}) do
    if m.msg == msg then return m end
  end
  return nil
end
M.message_of = message_of

local KEY_MAX = 400 -- a journal line holds 4095, and a control character takes six

-- The message a key has sent to this run already; nil when there is none, or it was taken back
-- before it was typed. Read from the journal and not the snapshot: after a config reload the
-- listening script still has the code it started with, whose state.json may know no keys.
local function keyed(run, snap, key)
  for _, l in ipairs((store.lines(run))) do
    if l.type == "msg_queued" and l.key == key then
      local m = message_of(snap, l.msg)
      if m and m.status ~= "cancelled" then return l.msg end
    end
  end
  return nil
end

-- Queue a message. opts = { from = <caller's block>, resume, nudge, carry_on, key }.
-- Returns its id, and true when the key had sent it already: nothing is queued then,
-- whatever the text. One that failed counts as sent, as it may have arrived unheard.
function M.send(run, text, opts)
  opts = opts or {}
  local key = opts.key ~= nil and opts.key ~= "" and tostring(opts.key) or nil
  if key and #key > KEY_MAX then return bad("key is at most " .. KEY_MAX .. " bytes") end
  local snap, code, why = M.snapshot(run)
  if not snap then return nil, code, why end
  text = clean(text or "")
  if not text:find("%S") then return bad("there is nothing to send") end
  local line = opts.from and M.from_line(opts.from)
  if line then text = text .. "\n\n" .. line end
  -- A harness it is typed to gets four spaces for each tab: Claude Code (2.1.357)
  -- makes that of a pasted one, and the hash must be of what it reports. One that
  -- is handed its messages keeps them, as every first message (an argument) does.
  local adapter = M.adapter(snap.harness)
  if not (adapter and adapter.deliver) then text = text:gsub("\t", "    ") end
  local hash = store.hash(text)
  -- Two with one key at the same moment must not both find it unused.
  if key then
    if not store.lock(20) then return nil, "rex_failed", "others have held the lock for 20 s; try again" end
    local sent = keyed(run, store.snapshot(run), key)
    if sent then
      store.unlock()
      return sent, true
    end
  end
  local msg = store.new_msg_id(run)
  store.write(store.path(run, "queue/" .. msg .. ".md"), text)
  append(run, { type = "msg_queued", msg = msg, hash = hash, bytes = #text,
    resume = opts.resume or nil, nudge = opts.nudge or nil,
    carry_on = opts.carry_on or nil, from = line and opts.from or nil, key = key })
  if key then store.unlock() end
  return msg
end

-- Give a queued message to the harness: "typed", "draft" (someone is typing in
-- its box: nothing was typed), or nil, code, message; "unreadable" when nobody
-- can tell what is in the box, so nothing was typed either.
function M.deliver(run, msg)
  local snap, code, why = M.snapshot(run)
  if not snap then return nil, code, why end
  local m = message_of(snap, msg)
  if not m or m.status ~= "queued" then
    return nil, "no_such_msg", "message " .. tostring(msg) .. " is " .. (m and m.status or "not this run's")
  end
  local adapter = M.adapter(snap.harness)
  if not adapter then return nil, "unknown_harness", "no harness called " .. tostring(snap.harness) end
  if adapter.deliver then
    local ok, err = adapter.deliver(snap, store.dir(run), msg)
    -- Handing over again does nothing (the adapter's promise), so the line can
    -- come after: killed in between, the next pass writes it.
    if ok then
      append(run, { type = "msg_typed", msg = msg, how = "handed" })
      return "typed"
    end
    -- Nothing in there to take it (an adopted pane): type it.
    if err ~= "not_watching" then return nil, "rex_failed", tostring(err) end
  end
  local text = store.read(store.path(run, "queue/" .. msg .. ".md"))
  if not text then return nil, "no_such_msg", "message " .. msg .. " has no file" end
  if adapter.holds and adapter.holds(text, snap) then return "held" end -- not while it is at work
  local vt, unread = rexapi.screen(snap.block)
  if not vt then return nil, "unreadable", "cannot read pane " .. tostring(snap.block) .. ": " .. tostring(unread) end
  local draft = adapter.draft(vt, snap)
  if not draft then return nil, "unreadable", "no input box on the screen of pane " .. tostring(snap.block) end
  if draft ~= "" then return "draft" end
  -- The line before the keys. Killed in between, the message is never typed and
  -- ends `failed(unconfirmed)`; the other way round it would be typed twice.
  append(run, { type = "msg_typed", msg = msg, how = "typed" })
  local ok, err = rexapi.type(snap.block, adapter.as_message and adapter.as_message(text) or lib.as_message(adapter.name, text))
  if not ok then return nil, "rex_failed", err end
  return "typed"
end

-- A message that was typed and is not confirmed: if it is still in the box, whole
-- and alone, only its Enter was lost, so press Enter. The text is never typed
-- again. The screen is kept as unconfirmed-<msg>.vt, to say why it did not arrive.
-- "pressed", "taken" (a command, run), "not_there" (sent after all, or nobody can tell), or nil, code, message.
function M.press_enter(run, msg)
  local snap, code, why = M.snapshot(run)
  if not snap then return nil, code, why end
  local m = message_of(snap, msg)
  if not m or m.status ~= "typed" or m.how ~= "typed" then return "not_there" end
  local vt, unread = rexapi.screen(snap.block)
  if not vt then return nil, "unreadable", "cannot read pane " .. tostring(snap.block) .. ": " .. tostring(unread) end
  store.write(store.path(run, "unconfirmed-" .. msg .. ".vt"), vt)
  local adapter = M.adapter(snap.harness)
  local text = store.read(store.path(run, "queue/" .. msg .. ".md"))
  if not adapter or not adapter.unsent or not text then return "not_there" end
  if not adapter.unsent(vt, text) then
    -- A command the harness reports nowhere: its adapter can tell that it was taken.
    local lines = adapter.taken and adapter.taken(vt, text, snap)
    for _, line in ipairs(lines or {}) do
      line.src = "ext"
      append(run, line)
    end
    return lines and "taken" or "not_there"
  end
  local ok, err = rexapi.keys(snap.block, { { key = "enter" } })
  if not ok then return nil, "rex_failed", err end
  append(run, { type = "note", text = "message " .. msg .. " was typed but not sent: pressed Enter again" })
  return "pressed"
end

-- ---- ending ----------------------------------------------------------------

-- Send the keys that make the harness leave, unless the pane is already back
-- at its shell: the same keys there would be a command, or close the pane.
local function ask_to_leave(snap)
  local adapter = M.adapter(snap.harness)
  if not adapter then return nil, "unknown_harness", "no harness called " .. tostring(snap.harness) end
  if not rexapi.exists(snap.block) then return nil, "no_tab", "the run's pane is gone" end
  if rexapi.at_shell(snap.block) then return true end
  local ok, err = rexapi.keys(snap.block, adapter.exit_keys(snap))
  if not ok then return nil, "rex_failed", err end
  return true
end

-- `force`: it was asked and is still there, so its process is ended. The pane
-- stays, with its shell.
function M.exit(run, force)
  local snap, code, why = M.snapshot(run)
  if not snap then return nil, code, why end
  if force then
    rexapi.kill(snap.block) -- if even that fails, `due` has the pane closed next
  else
    local ok
    ok, code, why = ask_to_leave(snap)
    if not ok then return nil, code, why end
  end
  append(run, { type = "exit_requested", force = force or nil })
  return true
end

-- Returns the state the run is in afterwards.
function M.stop(run, reason, close)
  local snap, code, why = M.snapshot(run)
  if not snap then return nil, code, why end
  local alive = snap.alive == true and snap.tab == "open"
  if reduce.TERMINAL[snap.state] and not alive and not (close and snap.tab == "open") then return snap.state end
  append(run, { type = "stop_requested", reason = reason and reduce.preview(reason, 200) or nil, close = close or nil })
  -- Not being able to send the keys is not a failure to stop: the listening
  -- script closes the pane if the harness is still there after 10 s.
  if alive then ask_to_leave(snap) end
  return store.snapshot(run).state
end

-- Close the run's tab: true, or false when it was closed already.
function M.close(run)
  local snap, code, why = M.snapshot(run)
  if not snap then return nil, code, why end
  if snap.tab ~= "open" then return false end
  if not snap.tab_ours then return nil, "not_ours", "the dispatcher did not open that tab" end
  local there = rexapi.exists(snap.block)
  append(run, { type = "closed" })
  if not there then return false end
  local ok, err = rexapi.close(snap.block)
  if not ok then return nil, "rex_failed", err end
  return true
end

-- ---- resuming --------------------------------------------------------------

-- Is the harness still in the run's pane? Rex is asked rather than the
-- snapshot: with the listening script down, the snapshot can be behind.
local function still_there(snap, adapter)
  if not snap.block or snap.tab ~= "open" or not rexapi.exists(snap.block) then return false end
  -- Just typed: the shell is still in front until the harness comes up.
  if snap.state == "starting" and snap.alive == nil then return true end
  if rexapi.at_shell(snap.block) then return false end
  local fg = rexapi.foreground(snap.block)
  return snap.alive ~= false or (fg ~= nil and adapter.detect(fg))
end

-- Carry a conversation on. opts = { msg (queued already) or text, session }.
function M.resume(run, opts)
  opts = opts or {}
  local snap, code, why = M.snapshot(run)
  if not snap then return nil, code, why end
  local adapter = M.adapter(snap.harness)
  if not adapter or not installed(adapter.bin) then
    return nil, "harness_missing", (adapter and adapter.bin or tostring(snap.harness)) .. " is not installed on this machine"
  end
  if still_there(snap, adapter) then
    return nil, "still_alive", adapter.name .. " is still running: send to it instead"
  end
  snap.conversation = snap.conversation or (store.read(store.path(run, "conversation")) or ""):match("^[^\n]+")
  if not snap.conversation then
    return nil, "no_conversation", "the harness never had a conversation to resume"
  end

  local spec, dir = spec_of(run), store.dir(run)
  local own = snap.tab == "open" and rexapi.exists(snap.block) and rexapi.at_shell(snap.block)
  local session, new_session
  if not own then
    session = opts.session and rexapi.find_session(opts.session)
    if opts.session and not session then return nil, "no_session", "no Rex session called " .. opts.session end
    session = session or rexapi.find_session(snap.session) or rexapi.find_session(spec.session or spec.new_session)
    -- One made for the run went with its last tab: make it again.
    if not session then new_session = spec.new_session end
    if not session and not new_session then return nil, "no_session", "the session the run was in is gone (session= names another)" end
  end

  -- The message is queued like any other, so it is confirmed like any other.
  -- Not with `resume`: that would have the listening script resume the run too.
  local msg, mine = opts.msg, false
  if not msg and opts.text then
    msg, code, why = M.send(run, opts.text, { from = opts.from })
    if not msg then return nil, code, why end
    mine = true
  end
  local function fail(c, w)
    if mine then append(run, { type = "msg_cancelled", src = "action", msg = msg }) end
    return nil, c, w
  end

  local file = msg and store.path(run, "queue/" .. msg .. ".md")
  local c, err = adapter.resume(spec, snap, dir, file)
  if not c then return fail(err or "no_conversation", "the harness has no conversation to resume") end
  local command = command_line(c, file)
  local place
  if own then
    -- The shell may have been moved since.
    local ok
    ok, err = rexapi.line(snap.block, "cd " .. quote(spec.cwd) .. " && " .. command)
    if not ok then return fail("rex_failed", err) end
    place = { block = snap.block, session = rexapi.session_of(snap.block), window = rexapi.window_of(snap.block) }
  else
    local warning, retry = lib.trust_if_rooted(spec.cwd)
    place, code, why = rexapi.open{ session = session, new_session = new_session, label = spec.label, cwd = spec.cwd, input = (retry or "") .. command }
    if not place then return fail(code, why) end
    store.set_block(place.block, run)
    place.warning = warning
  end
  append(run, { type = "resumed", block = place.block, session = place.session, window = place.window,
    command = reduce.preview(command, 600), msg = msg, tab_ours = not own or nil })
  return place
end

-- ---- adopting --------------------------------------------------------------

-- Which harness is in a pane: its adapter and the foreground process.
local function harness_in(block)
  local fg = rexapi.foreground(block)
  if not fg then return nil end
  local status = not rexapi.at_shell(block) and rexapi.status(block) or nil
  local app = status and (status.effective_app or status.app)
  for _, name in ipairs(adapter_names()) do
    local a = M.adapter(name)
    if a.detect(fg) or (app and app == a.app) then return a, fg end
  end
  return nil
end

-- Make a run of an agent someone started by hand. o = { block, kind, owner,
-- ref, label }. Returns the run id, and true if the pane was a run already.
function M.adopt(o)
  local block = rexapi.block_id(o.block)
  local kind = o.kind or "session"
  if not KINDS[kind] then return bad("kind is task or session, not " .. tostring(kind)) end
  local adapter, fg = harness_in(block or "")
  if not adapter then return nil, "no_agent", "no known harness is running in " .. tostring(block) end
  -- A pane whose run's harness has left can hold a new agent since.
  local before = store.block_run(block)
  local snap = before and store.snapshot(before)
  if snap and snap.block == block and snap.alive ~= false then return before, true end

  local spec = {
    run = store.new_id(), created = store.now(), kind = kind, harness = adapter.name, cwd = fg.cwd or HOME,
    prompt_file = "prompt.md", label = o.label, focus = false, access = "write", keep_tab = "always",
    owner = o.owner or "cli", ref = o.ref, queue = false, report = "none",
  }
  local run = store.create(spec)
  -- A hook in a pane that was not started by the dispatcher reports only when
  -- its conversation is the run's (harness.md, "Which run"), so say which it is.
  local conversation = rexapi.conversation(block)
  if conversation then store.write(store.path(run, "conversation"), conversation .. "\n") end
  store.set_block(block, run)
  append(run, { type = "created", src = "action", kind = kind, owner = spec.owner, ref = spec.ref, label = spec.label,
    harness = spec.harness, cwd = spec.cwd, access = spec.access, report = "none", keep_tab = "always" })
  append(run, { type = "adopted", src = "action", block = block, session = rexapi.session_of(block),
    window = rexapi.window_of(block) })
  local record = rexapi.status(block)
  local line = record and reduce.from_rex(store.snapshot(run),
    { name = "terminal.program_status_changed", payload = { record = record } })
  if line then
    line.src = "rex"
    append(run, line)
  end
  return run, false
end

return M
