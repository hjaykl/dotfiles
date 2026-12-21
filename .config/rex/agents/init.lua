-- Coding agents in Rex, the same for Claude Code and pi: Rex actions over
-- agents/lib.lua. Loaded by ~/.config/rex/init.lua, so each is a palette
-- entry and `rex do <name> key=value --json`, for you and for agents.
--
--   agent_ls                    the agent panes (session, or all=true)
--   agent_target                the block Hunk notes go to
--   agent_draft block=…         what is typed in an agent's prompt
--   agent_spawn …               start claude / pi in a new tab or a split
--   agent_send block=… text=…   message an agent (waits for you to finish typing in it)
--   (rex-agent wait BLOCK: a script, not an action: wait for an agent's answer)
--   agent_status                agents × branch × PR × CI × review, most urgent first
--   agent_pick     (cmd+shift+f) the same, in the palette; Enter goes there
--   agent_name_tabs             tab labels → "#123 branch (agent)"
--   agent_rebase                ask agents behind the base branch to rebase
--
-- They are what a lead agent (the one you talk to, which relays to the
-- others; .agents/skills/lead) works with, and you can use them directly.
--
-- Only agent_pick asks anything (rex.ui.pick). Everything else is safe for
-- an agent to run under `rex do`, where a picker would pop up on every
-- connected Rex app and wait. Waiting work (send after a draft) is in
-- cli.lua, a script, since actions can't sleep.
--
-- Try a change before reloading: rex do ~/.config/rex/init.lua --action <name> …
-- Tests: rex do ~/.config/rex/agents/test/run.lua

---@diagnostic disable: undefined-global

local HERE = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")
local lib = dofile(HERE .. "/lib.lua")
local app_select = dofile(HERE .. "/../app_select.lua")
local HOME = os.getenv("HOME") or ""
-- The `rex` command. Rex's server may not have it on its PATH, so name the file.
local REX = HOME .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
local HUNK_MARK = " ◉ hunk"

-- `session=<id>` names a session, `all=true` means every one; else the
-- action's own.
local function scope(ctx, args)
  if args.all then return nil end
  return args.session or ctx.session_id
end

-- The app is told to show the tab by the server holding the session when
-- that is another machine's (app_select.lua, DEV-19366), else as before.
local function focus_block(ctx, row)
  rex.call("session.focus_block", { session_id = row.session_id, block_id = row.block_id })
  if app_select.select(row.session_id, row.window_id) then return end
  if ctx.client_id then
    rex.client.queue("session.select", { session_id = row.session_id, window_id = row.window_id })
  end
end

-- ---- agents ----------------------------------------------------------------

rex.action{
  name = "agent_ls",
  title = "Agents: List",
  description = "The coding agent panes (Claude Code, pi, …) with status, folder and whether a Rex restart would resume them.",
  category = "Agents",
  args = { session = "string?", all = "boolean?" },
  run = function(ctx, args)
    local out = lib.agents(scope(ctx, args), { resume = true })
    for _, a in ipairs(out) do
      local g = lib.git_info(a.cwd)
      a.branch = g and g.branch or nil
    end
    return out
  end,
}

rex.action{
  name = "agent_target",
  title = "Agents: Hunk Target",
  description = "The block Hunk review notes go to: the session's listener, else its only agent.",
  category = "Agents",
  args = { session = "string?" },
  run = function(ctx, args)
    local target, why = lib.target(args.session or ctx.session_id)
    if not target then error(why, 0) end
    return target
  end,
}

rex.action{
  name = "agent_draft",
  title = "Agents: Draft",
  description = "What is typed into an agent's prompt (\"\" when nothing).",
  category = "Agents",
  args = { block = "string" },
  run = function(ctx, args)
    local block = args.block:find(":", 1, true) and args.block or ("block:" .. args.block)
    return lib.draft(lib.session_of(block) or ctx.session_id, block)
  end,
}

-- A line for the end of a message from one agent to another: who it is from,
-- and that the final answer goes back (the sender collects it with
-- `rex-agent wait`). Empty when the sender (the pane that ran the action)
-- is not an agent.
local function reply_line(ctx)
  if not ctx.block_id then return "" end
  for _, a in ipairs(lib.agents(ctx.session_id)) do
    if a.block_id == ctx.block_id then
      return string.format('\n\n(from %s in tab "%s", the lead. Do just this and end your turn with a short summary, which goes back to it)',
        a.agent, a.tab)
    end
  end
  return ""
end

rex.action{
  name = "agent_spawn",
  title = "Agents: Start an Agent",
  description = "Start Claude Code or pi in a new tab of this session (session=<label or id> for another, new_session=<label> for a new one), or beside the focused pane with split=right|left|below|above. Started by an agent with a prompt, the prompt says who it is from (reply=false leaves it off); collect the answer with `rex-agent wait <block>`.",
  category = "Agents",
  keywords = "claude pi new spawn",
  args = {
    agent = "string?", cwd = "string?", label = "string?", split = "string?", anchor = "string?",
    ratio = "number?", prompt = "string?", prompt_file = "string?", model = "string?",
    effort = "string?", focus = "boolean?", session = "string?", new_session = "string?", reply = "boolean?",
  },
  run = function(ctx, args)
    local o = {}
    for k, v in pairs(args) do o[k] = v end
    if not o.cwd and ctx.block_id then
      local fg = lib.foreground(ctx.session_id, ctx.block_id)
      o.cwd = fg and fg.cwd
    end
    if o.split and not o.anchor then o.anchor = ctx.block_id end
    -- Started by an agent with a first task: say who it is from (as
    -- agent_send does).
    if (o.prompt or o.prompt_file) and args.reply ~= false then
      local line = reply_line(ctx)
      if line ~= "" then
        if o.prompt_file then
          o.prompt = lib.read_file(o.prompt_file) or error("cannot read " .. o.prompt_file, 0)
          o.prompt_file = nil
        end
        o.prompt = o.prompt .. line
      end
    end
    local target = ctx.session_id
    if args.session then
      target = lib.find_session(args.session) or error("no session called " .. args.session .. " (new_session= makes one)", 0)
      if target ~= ctx.session_id then o.anchor = args.anchor end -- don't split beside a pane elsewhere
    end
    local r = lib.spawn(target, o)
    if r.block_id and o.prompt then r.wait = "rex-agent wait " .. r.block_id end
    return r
  end,
}

-- ---- status across agents --------------------------------------------------

-- One row per agent: its pane, git state and PR. `notes` collects what could
-- not be found out (no gh, a repo not on GitHub).
local function status_rows(session_id, fresh)
  local rows, notes = {}, {}
  local git, prs = {}, {}
  for _, a in ipairs(lib.agents(session_id)) do
    local g = git[a.cwd or ""]
    if g == nil then
      g = lib.git_info(a.cwd) or false
      git[a.cwd or ""] = g
    end
    local pr
    if g and g.branch then
      if not prs[g.common] then
        local map, why = lib.pr_map(g.top, g.common, fresh)
        prs[g.common] = map
        if why then notes[#notes + 1] = (g.top:match("([^/]+)$") or g.top) .. ": " .. why end
      end
      pr = prs[g.common][g.branch]
    end
    rows[#rows + 1] = {
      session_id = a.session_id, session = a.session, window_id = a.window_id, block_id = a.block_id,
      tab = a.tab, agent = a.agent, state = a.state, cwd = a.cwd,
      repo = g and g.top and g.top:match("([^/]+)$") or nil,
      branch = g and g.branch or nil, dirty = g and g.dirty or nil,
      base = g and g.base or nil, behind = g and g.base_behind or nil, ahead = g and g.base_ahead or nil,
      pr = pr and pr.number or nil, pr_draft = pr and pr.draft or nil, ci = pr and pr.ci or nil,
      review = pr and pr.review or nil, url = pr and pr.url or nil,
    }
  end
  table.sort(rows, function(x, y)
    local ux, uy = lib.urgency(x.state), lib.urgency(y.state)
    if ux ~= uy then return ux > uy end
    if (x.session or "") ~= (y.session or "") then return (x.session or "") < (y.session or "") end
    return x.tab < y.tab
  end)
  return rows, notes
end

local function cell(v) return v == nil and "-" or tostring(v) end

local function table_text(rows, notes)
  local head = { "TAB", "AGENT", "STATE", "BRANCH", "PR", "CI", "REVIEW", "BEHIND" }
  local data = { head }
  for _, r in ipairs(rows) do
    data[#data + 1] = {
      r.tab, r.agent, cell(r.state), cell(r.branch),
      r.pr and ("#" .. r.pr .. (r.pr_draft and " draft" or "")) or "-",
      cell(r.ci), cell(r.review), r.behind and r.behind > 0 and tostring(r.behind) or "-",
    }
  end
  local width = {}
  for _, row in ipairs(data) do
    for i, v in ipairs(row) do width[i] = math.max(width[i] or 0, #v) end
  end
  local out = {}
  for _, row in ipairs(data) do
    local cells = {}
    for i, v in ipairs(row) do cells[i] = v .. string.rep(" ", width[i] - #v) end
    out[#out + 1] = (table.concat(cells, "  "):gsub("%s+$", ""))
  end
  for _, n in ipairs(notes) do out[#out + 1] = "note: " .. n end
  return table.concat(out, "\n")
end

rex.action{
  name = "agent_status",
  title = "Agents: Status",
  description = "Every agent with its branch, PR, CI, review and how far behind the base branch, most urgent first. format=table for text.",
  category = "Agents",
  keywords = "pr ci review branches",
  args = { session = "string?", all = "boolean?", fresh = "boolean?", format = "string?" },
  run = function(ctx, args)
    local rows, notes = status_rows(scope(ctx, args), args.fresh)
    if args.format == "table" then return table_text(rows, notes) end
    return { rows = rows, notes = notes }
  end,
}

rex.action{
  name = "agent_pick",
  title = "Agents: Go to Agent…",
  description = "Pick an agent from every session, most urgent first, with its branch and PR, and go to it.",
  category = "Agents",
  keywords = "pr ci review jump",
  run = function(ctx)
    local rows = status_rows(nil)
    if #rows == 0 then error("No agents", 0) end
    local items, by_id = {}, {}
    for _, r in ipairs(rows) do
      local bits = { r.agent .. " " .. (r.state or "-") }
      if r.pr then bits[#bits + 1] = "#" .. r.pr .. (r.ci and (" ci " .. r.ci) or "") .. (r.review and (" " .. r.review) or "") end
      if r.behind and r.behind > 0 then bits[#bits + 1] = r.behind .. " behind " .. r.base end
      items[#items + 1] = {
        id = r.block_id,
        title = (r.session and r.session ~= "" and (r.session .. " › ") or "") .. r.tab .. (r.branch and ("  " .. r.branch) or ""),
        subtitle = table.concat(bits, " · "),
        icon = (r.state == "blocked" or r.state == "error") and "star" or "terminal",
      }
      by_id[r.block_id] = r
    end
    local id = rex.ui.pick{ title = "Agents", placeholder = "Go to agent", items = items }
    if id == nil then return end
    focus_block(ctx, by_id[id])
  end,
}
rex.bind("cmd+shift+f", "agent_pick")

-- hunk-listen keeps the label a listener's tab had before " ◉ hunk" (line 2
-- of its state file) to put back later. Keep that in step with a rename.
local function update_listener_label(session_id, block_id, label)
  local path = lib.LISTENER_DIR .. "/rex-" .. lib.uuid(session_id) .. ".listener"
  local text = lib.read_file(path)
  if not text then return end
  local first = text:match("^[^\n]*")
  if first == block_id then lib.write_file(path, first .. "\n" .. label .. "\n") end
end

rex.action{
  name = "agent_name_tabs",
  title = "Agents: Name Tabs after PRs",
  description = "Rename each agent's tab to \"#<PR> <branch> (<agent>)\" (or \"<branch> (<agent>)\" with no PR), keeping a ◉ hunk mark. dry_run=true only lists.",
  category = "Agents",
  args = { session = "string?", all = "boolean?", dry_run = "boolean?" },
  run = function(ctx, args)
    local sid = scope(ctx, args)
    local current = {}
    local list = rex.call("session.list", {})
    for _, s in ipairs(list and list.sessions or {}) do
      if not sid or s.session_id == sid then
        local view = rex.call("session.view", { session_id = s.session_id })
        for _, w in ipairs(view and view.windows or {}) do current[w.window_id] = w.label or "" end
      end
    end
    local done, changes = {}, {}
    for _, r in ipairs(status_rows(sid)) do
      if r.branch and not done[r.window_id] then
        done[r.window_id] = true
        local base = (r.pr and ("#" .. r.pr .. " ") or "") .. r.branch .. " (" .. r.agent .. ")"
        local old = current[r.window_id] or ""
        local marked = old:sub(-#HUNK_MARK) == HUNK_MARK
        local label = base .. (marked and HUNK_MARK or "")
        if label ~= old then
          changes[#changes + 1] = { window_id = r.window_id, from = old, to = label }
          if not args.dry_run then
            rex.call("session.set_window_label", { session_id = r.session_id, window_id = r.window_id, label = label })
            if marked then update_listener_label(r.session_id, r.block_id, base) end
          end
        end
      end
    end
    return { renamed = changes, dry_run = args.dry_run or nil }
  end,
}

-- Send `text` to an agent without waiting here: a detached cli.lua waits for
-- any draft, then pastes it.
local function send_later(session_id, block_id, text, wait)
  -- Now, not when it lands: a wait started right after this must not take
  -- the agent's previous "done" for the answer.
  lib.mark_sent(block_id)
  local rex_bin = lib.read_file(REX) and REX or "rex"
  local h, err = rex.exec.start({ rex_bin, "do", "-s", session_id, HERE .. "/cli.lua",
    "cmd=send", "block=" .. block_id, "text=" .. text, "wait=" .. tostring(wait or 600) },
    { detach = true, stdout = false, stderr = false })
  if not h then error("could not start the send: " .. tostring(err), 0) end
end

rex.action{
  name = "agent_send",
  title = "Agents: Send a Message",
  description = "Paste a message (text= or file=) into an agent's prompt and submit it. Returns at once; delivery waits in the background while someone is typing in that prompt (up to wait= seconds, default 600). Sent from an agent, it ends with a line saying who it is from (reply=false leaves it off). Collect the answer with `rex-agent wait <block>` (in the background).",
  category = "Agents",
  keywords = "relay message paste prompt",
  args = { block = "string", text = "string?", file = "string?", wait = "number?", reply = "boolean?" },
  run = function(ctx, args)
    local block = args.block:find(":", 1, true) and args.block or ("block:" .. args.block)
    local sid = lib.session_of(block) or error("no block " .. block .. " in any session", 0)
    if block == ctx.block_id then error("not sending to the pane that asked", 0) end
    local text = args.text
    if args.file then
      text = lib.read_file(args.file)
      if not text then error("cannot read " .. args.file, 0) end
    end
    if not text or text == "" then error("text= or file= is required", 0) end
    local agent = lib.detect_agent(sid, block)
    if not agent then error("no coding agent in " .. block, 0) end
    if args.reply ~= false then text = text .. reply_line(ctx) end
    send_later(sid, block, text, args.wait)
    return { queued = true, block_id = block, agent = agent, typing = lib.draft(sid, block, agent) ~= "",
      wait = "rex-agent wait " .. block }
  end,
}

rex.action{
  name = "agent_rebase",
  title = "Agents: Rebase Behind Agents",
  description = "Fetch, then ask each agent whose branch is behind the base branch (or, with base=<branch>, was built on that branch) to rebase. dry_run=true only lists.",
  category = "Agents",
  keywords = "rebase merged base pr stack",
  args = { base = "string?", session = "string?", all = "boolean?", dry_run = "boolean?" },
  run = function(ctx, args)
    local sid = scope(ctx, args)
    -- Fetch each repo once, so "behind" is measured against what is on origin now.
    local fetched = {}
    for _, a in ipairs(lib.agents(sid)) do
      local g = lib.git_info(a.cwd)
      if g and not fetched[g.common] then
        fetched[g.common] = true
        rex.exec({ "git", "-C", g.top, "fetch", "--quiet", "--prune", "origin" }, { timeout = 60 })
      end
    end
    local asked = {}
    local reply = reply_line(ctx)
    for _, r in ipairs(status_rows(sid)) do
      local built_on = false
      -- base= is the branch that landed, not the default branch itself
      -- (everything is "built on" that; plain behind covers it).
      local is_default = r.base and ("origin/" .. (args.base or "")) == r.base
      if args.base and not is_default and r.branch and r.branch ~= args.base and r.cwd then
        -- Built on base: base's tip (local, or the remote's if it is gone
        -- locally) is in this branch's history.
        local probe = rex.exec({ "/bin/sh", "-c",
          'cd "$1" && for ref in "$2" "origin/$2"; do git merge-base --is-ancestor "$ref" HEAD 2>/dev/null && exit 0; done; exit 1',
          "sh", r.cwd, args.base }, { timeout = 10 })
        built_on = probe and probe.ok or false
      end
      local behind = (r.behind or 0) > 0
      if r.branch and r.base and (built_on or behind) then
        local onto = r.base
        local how = built_on
          and ("`" .. args.base .. "` (which this branch was built on) has landed. Rebase this branch onto `" .. onto .. "`, dropping `" .. args.base .. "`'s own commits: `git rebase --onto " .. onto .. " " .. args.base .. "` (use `origin/" .. args.base .. "` if the local branch is gone).")
          or ("This branch is " .. r.behind .. " commit(s) behind `" .. onto .. "`. Rebase it: `git rebase " .. onto .. "`.")
        local text = "[lead] " .. how .. " I have already fetched. Resolve any conflicts, run the checks, then `git push --force-with-lease` if the branch is on the remote. Reply briefly with what changed."
        asked[#asked + 1] = { tab = r.tab, branch = r.branch, block_id = r.block_id, built_on = built_on or nil, behind = r.behind }
        if not args.dry_run then send_later(r.session_id, r.block_id, text .. reply) end
      end
    end
    return { asked = asked, dry_run = args.dry_run or nil }
  end,
}
