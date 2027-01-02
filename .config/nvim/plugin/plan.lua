-- Plan notes: one note per branch, popped open over the code, whose links to
-- files can be followed. Plain Markdown files, outside the repos:
--   ~/notes/plans/<repo's path from ~>/<branch>.md
--
--   <leader>n  open or close the note      <leader>N  add this spot (or selection)
--   in it:     <CR> follow a link          <leader>x  a step: add, tick, untick
--
-- Links are in backticks: `src/auth.ts`, `auth.ts:30`, `auth.ts:30-42`,
-- `auth.ts L30`, `auth.ts#verifyToken`. A partial path is enough. A link to a
-- file that doesn't exist yet opens it as a new one, written when you save it.
--
-- A note can change on disk while it is open here (an agent, another nvim). What
-- was typed here and what was written there are merged, and nothing asks. Undo
-- takes back what was typed here only: the undo history is made again with the
-- other side's lines in every state of it.

local notes = vim.fs.normalize("~/notes")
-- With its real capitals: buffers are looked up by path.
local DIR = vim.fs.joinpath(vim.uv.fs_realpath(notes) or notes, "plans")
local STEPS = 200 -- undo steps kept when a note changes on disk; each takes time to make again
local ns = vim.api.nvim_create_namespace("plan")
local group = vim.api.nvim_create_augroup("plan", {})
local roots = {} ---@type table<string, string> note -> the checkout its links are in
local files = {} ---@type table<string, string[]> checkout -> its files, while a note is open
local places = {} ---@type table<string, integer[]> note -> where the cursor was
local synced = {} ---@type table<integer, string[]> note's buffer -> its lines when it last matched the disk
local reread = {} ---@type table<integer, string[]> note's buffer -> `synced` before nvim read it again, until `settle`
local float ---@type integer?
local origin ---@type integer? the window the note was opened from

vim.filetype.add({ pattern = { [vim.pesc(DIR) .. "/.*%.md"] = { "plan", { priority = 100 } } } })

local function git(dir, ...)
  local out = vim.system({ "git", "-C", dir, ... }, { text = true }):wait()
  return out.code == 0 and vim.split(vim.trim(out.stdout), "\n") or nil
end

-- The file a buffer shows, with symlinks resolved, or nil.
local function real_file(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  return vim.bo[buf].buftype == "" and name ~= "" and vim.uv.fs_realpath(name) or nil
end

-- The note for a buffer's checkout and branch. Worktrees share a folder.
local function note_for(buf)
  local file = real_file(buf)
  local dir = file and vim.fs.dirname(file) or vim.fn.getcwd()
  local repo = git(dir, "rev-parse", "--path-format=absolute", "--show-toplevel", "--git-common-dir")
  local root, home, name = dir, dir, "notes"
  if repo then
    root, home = repo[1], repo[2]:gsub("/%.git$", "")
    name = (git(dir, "branch", "--show-current") or {})[1]
    name = name and name ~= "" and name or "detached"
  else
    root = vim.fn.getcwd()
    home = root
  end
  local where = vim.fs.relpath(vim.uv.os_homedir(), home) or home:gsub("^/", "")
  local path = vim.fs.joinpath(DIR, where, (name:gsub("/", "-")) .. ".md")
  roots[path] = root
  return path, name
end

-- Links ---------------------------------------------------------------------

---@return { path: string, first?: integer, last?: integer, symbol?: string }?
local function parse(text)
  local path, first, last = text:match("^(.-):(%d+)%-(%d+)$")
  if not path then path, first = text:match("^(.-):(%d+)$") end
  if not path then path, first = text:match("^(%S+) L(%d+)$") end
  if path then return { path = path, first = tonumber(first), last = tonumber(last) } end
  local file, symbol = text:match("^([^#%s]+)#([^#%s]+)$")
  if file then return { path = file, symbol = symbol } end
  if text:match("^%S+$") and (text:find("/", 1, true) or text:match("%.%a[%w]*$")) then return { path = text } end
end

-- The files a link can mean: the exact path, else every file ending in it.
local function resolve(root, path)
  local exact = path:match("^[~/]") and vim.fs.normalize(path) or vim.fs.joinpath(root, path)
  if vim.uv.fs_stat(exact) then return { exact } end
  files[root] = files[root] or git(root, "ls-files", "--cached", "--others", "--exclude-standard") or {}
  local found, ending = {}, "/" .. path
  for _, file in ipairs(files[root]) do
    if vim.endswith("/" .. file, ending) then table.insert(found, vim.fs.joinpath(root, file)) end
  end
  return found
end

-- Whether a path without a file reads as one to create, rather than as code in
-- backticks (`req.cookie`, `application/json`).
local function creatable(path)
  if path:find("[()@*,;=<>\"']") or path:match("/$") then return false end
  if path:find("/", 1, true) and path:match("[^/]%.%w+$") then return true end
  for _, code in ipairs({ "%w%.env$", "%.log$", "%.map$", "^re[qs]%.json$", "^response%.json$" }) do
    if path:match(code) then return false end
  end
  return vim.filetype.match({ filename = path }) ~= nil
end

-- Where a new file can go: its folder can be partial too, if there is one like it.
local function new_paths(root, path)
  if path:match("^[~/]") then return { vim.fs.normalize(path) } end
  local dir, name = path:match("^(.+)/([^/]+)$")
  if not dir or vim.uv.fs_stat(vim.fs.joinpath(root, dir)) then return { vim.fs.joinpath(root, path) } end
  local found, seen = {}, {}
  for _, file in ipairs(files[root] or {}) do
    for parent in vim.fs.parents(file) do
      if not seen[parent] and vim.endswith("/" .. parent, "/" .. dir) then
        table.insert(found, vim.fs.joinpath(root, parent, name))
      end
      seen[parent] = true
    end
  end
  return #found > 0 and found or { vim.fs.joinpath(root, path) }
end

-- The links in a line: columns (0-based, the end exclusive), with the backticks.
local function links_in(line)
  local links, from = {}, 1
  while true do
    local s, e, text = line:find("`([^`]+)`", from)
    if not s then return links end
    local link = parse(text)
    if link then table.insert(links, { from = s - 1, to = e, link = link }) end
    from = e + 1
  end
end

-- Names in code: functions, classes, types and variables, but not the variables
-- inside a function. {name, row}, in order.
local function definitions(buf)
  local ok, parser = pcall(vim.treesitter.get_parser, buf, nil, { error = false })
  if not ok or not parser then return {} end
  local found = {}
  local function walk(node, inside)
    local kind = node:type()
    if inside and kind:find("variable") then
      -- a local
    elseif kind:find("decl") or kind:find("definition") or kind:find("signature") or kind:find("_item$") then
      local name = node:field("name")[1]
      local text = name and vim.treesitter.get_node_text(name, buf)
      if text and text:match("^[%w_$.:]+$") then table.insert(found, { text, (name:start()) }) end
    end
    inside = inside or kind:find("block$") ~= nil or kind:find("body$") ~= nil and not kind:find("class")
    for child in node:iter_children() do
      if child:named() then walk(child, inside) end
    end
  end
  for _, tree in ipairs(parser:parse()) do walk(tree:root(), false) end
  return found
end

local function find_symbol(buf, symbol)
  for _, def in ipairs(definitions(buf)) do
    if def[1] == symbol then return def[2] + 1 end
  end
  -- No parser, or not a definition: the first line with the word.
  for row, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    if (" " .. line .. " "):find("[^%w_$]" .. vim.pesc(symbol) .. "[^%w_$]") then return row end
  end
end

-- The note ------------------------------------------------------------------

local function decorate(buf)
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local root = roots[vim.api.nvim_buf_get_name(buf)] or vim.fn.getcwd()
  local function mark(row, from, to, opts)
    vim.api.nvim_buf_set_extmark(buf, ns, row, from, vim.tbl_extend("force", { end_col = to }, opts))
  end
  for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    local row = i - 1
    local indent, box = line:match("^(%s*)%- %[([ x])%]")
    if line:match("^#+ ") then
      mark(row, 0, #line, { hl_group = "Title" })
      mark(row, 0, #line:match("^#+ "), { conceal = "" })
    elseif line:match("^%s*%?") then
      mark(row, 0, #line, { hl_group = "DiagnosticWarn" })
    elseif box then
      local from = #indent
      mark(row, from, from + 5, { hl_group = box == "x" and "Added" or "Directory" })
      mark(row, from, from + 4, { conceal = "" })
      mark(row, from + 4, from + 5, { conceal = box == "x" and "✓" or "○" })
      if box == "x" then mark(row, from + 5, #line, { hl_group = "Comment", priority = 5000 }) end
    end
    for _, item in ipairs(links_in(line)) do
      local known = #resolve(root, item.link.path) > 0
      -- A line number promises that the file is there.
      local new = not known and not item.link.first and creatable(item.link.path)
      if known or new or item.link.first or item.link.symbol then
        local hl = known and "Underlined" or new and "Added" or "DiagnosticError"
        mark(row, item.from, item.to, { hl_group = hl })
        mark(row, item.from, item.from + 1, { conceal = "" })
        mark(row, item.to - 1, item.to, { conceal = "" })
      end
    end
  end
end

local function lines_of(buf) return vim.api.nvim_buf_get_lines(buf, 0, -1, false) end

-- The note's lines on disk, or nil without a file.
local function on_disk(buf)
  local file = io.open(vim.api.nvim_buf_get_name(buf), "rb")
  if not file then return end
  local text = file:read("*a")
  file:close()
  return text and vim.split((text:gsub("\r\n", "\n"):gsub("\n$", "")), "\n") or nil
end

local function changes(a, b)
  return vim.text.diff(table.concat(a, "\n") .. "\n", table.concat(b, "\n") .. "\n",
    { result_type = "indices" }) --[[@as integer[][] ]]
end

-- Where each line of `a` that is also in `b` is there. The ends count as such lines.
---@return table<integer, integer>
local function matches(a, b)
  local at, row, shift = { [0] = 0, [#a + 1] = #b + 1 }, 1, 0
  for _, h in ipairs(changes(a, b)) do
    local from = h[2] == 0 and h[1] + 1 or h[1]
    for i = row, from - 1 do at[i] = i + shift end
    row, shift = from + h[2], shift + h[4] - h[2]
  end
  for i = row, #a do at[i] = i + shift end
  return at
end

-- All of both, and once what they share. Where they differ, the lines of `a` come
-- first up to its row `late`, and after those of `b` from there.
local function union(a, b, late)
  if #a == 0 or #b == 0 then return #a == 0 and b or a end
  local at, out, from, last = matches(a, b), {}, 1, 0
  for i = 1, #a + 1 do
    if at[i] then
      local cut = math.min(math.max(late, from), i)
      vim.list_extend(out, a, from, cut - 1)
      vim.list_extend(out, b, last + 1, at[i] - 1)
      vim.list_extend(out, a, cut, i)
      from, last = i + 1, at[i]
    end
  end
  return out
end

-- Both sides' changes since `base`. Where they touch the same lines, both are kept.
local function merge(mine, base, theirs)
  local in_mine, in_theirs = matches(base, mine), matches(base, theirs)
  local out, m, t = {}, 0, 0
  -- Rows of `theirs` that were taken out here, and rows of `mine` taken out there.
  local gone_mine, gone_theirs = {}, {}
  for i = 1, #base do
    if in_mine[i] and not in_theirs[i] then gone_theirs[in_mine[i]] = true end
    if in_theirs[i] and not in_mine[i] then gone_mine[in_theirs[i]] = true end
  end
  for i = 1, #base + 1 do
    local to_m, to_t = in_mine[i], in_theirs[i]
    if to_m and to_t then
      local typed, written, late = {}, {}, nil
      for row = m + 1, to_m - 1 do
        if gone_theirs[row] then
          late = #typed + 1 -- what was written in place of a line goes where that was
        else
          table.insert(typed, mine[row])
        end
      end
      for row = t + 1, to_t - 1 do
        if not gone_mine[row] then table.insert(written, theirs[row]) end
      end
      -- Written above a line that was changed here: it stays above.
      if #written > 0 and gone_mine[to_t - 1] and not gone_mine[t + 1] then late = 1 end
      vim.list_extend(out, union(typed, written, late or #typed + 1))
      table.insert(out, base[i])
      m, t = to_m, to_t
    end
  end
  return out
end

-- Change only the lines that differ, from the last, so that undo goes to them.
local function put(buf, lines)
  for _, h in ipairs(vim.iter(changes(lines_of(buf), lines)):rev():totable()) do
    local from = h[2] == 0 and h[1] or h[1] - 1
    vim.api.nvim_buf_set_lines(buf, from, from + h[2], false, vim.list_slice(lines, h[3], h[3] + h[4] - 1))
  end
end

-- Make the undo history these states, and show the one at `at`.
local function set_history(buf, states, at)
  local levels = vim.api.nvim_get_option_value("undolevels", { buf = buf, scope = "local" })
  vim.bo[buf].undolevels = -1 -- a change now drops the history
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, states[1])
  for i = 2, #states do
    vim.bo[buf].undolevels = levels -- setting it ends the undo step
    put(buf, states[i])
  end
  vim.bo[buf].undolevels = levels
  vim.api.nvim_buf_call(buf, function()
    for _ = at, #states - 1 do vim.cmd("silent noautocmd undo") end
  end)
end

-- Bring what was written outside, from `base` to `theirs`, into the buffer and into
-- every state undo and redo can reach, so that none of them takes it away again.
local function rebase(buf, base, theirs)
  local mine, views = lines_of(buf), {}
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    views[win] = vim.api.nvim_win_call(win, vim.fn.winsaveview)
  end
  local states, at = {}, 1
  local ok = pcall(vim.api.nvim_buf_call, buf, function()
    local tree = vim.fn.undotree(buf)
    local steps = { 0 }
    for _, entry in ipairs(tree.entries) do table.insert(steps, entry.seq) end
    local now = vim.iter(ipairs(steps)):find(function(_, seq) return seq == tree.seq_cur end) or 1
    steps = vim.list_slice(steps, math.max(1, now - STEPS), now + STEPS)
    for _, seq in ipairs(steps) do
      vim.cmd("silent noautocmd undo " .. seq)
      local state = merge(lines_of(buf), base, theirs)
      if not vim.deep_equal(state, states[#states]) then table.insert(states, state) end
      if seq == tree.seq_cur then at = #states end
    end
  end)
  local merged = merge(mine, base, theirs)
  -- What is shown matters more than the history.
  if not ok or not vim.deep_equal(states[at], merged) then states, at = { merged }, 1 end
  set_history(buf, states, at)
  -- The cursor stays on its line.
  local now = matches(mine, merged)
  local function moved(row)
    for i = row, 1, -1 do
      if now[i] then return math.min(now[i] + row - i, #merged) end
    end
    return math.min(row, #merged)
  end
  for win, view in pairs(views) do
    view.lnum, view.topline = moved(view.lnum), moved(view.topline)
    vim.api.nvim_win_call(win, function() vim.fn.winrestview(view) end)
  end
  decorate(buf)
end

-- nvim read the note again, which left the text from before in the undo history.
local function settle(buf)
  local base = reread[buf]
  reread[buf] = nil
  if not base or not vim.api.nvim_buf_is_loaded(buf) then return end
  rebase(buf, base, synced[buf])
  vim.bo[buf].modified = not vim.deep_equal(lines_of(buf), synced[buf])
end

-- The buffer holds what is on disk: read for the first time, or again.
local function was_read(buf)
  local lines = lines_of(buf)
  if synced[buf] and not vim.deep_equal(synced[buf], lines) then reread[buf] = reread[buf] or synced[buf] end
  synced[buf] = lines
  if not reread[buf] then return end
  -- The history can't be changed while nvim reads, nor while he types: then the
  -- next save does it.
  vim.schedule(function()
    if not vim.api.nvim_get_mode().mode:match("^[iR]") then settle(buf) end
  end)
end

-- Bring in what was written to the file since it last matched the buffer.
local function absorb(buf)
  settle(buf)
  local base, theirs = synced[buf], on_disk(buf)
  if not base or not theirs or vim.deep_equal(base, theirs) then return end
  rebase(buf, base, theirs)
  synced[buf] = theirs
end

local save ---@type fun(buf: integer)

-- Until the note is saved, or nvim stops to ask when something else makes the file.
local function no_file(buf)
  vim.bo[buf].buftype = "acwrite"
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    group = group, buffer = buf, callback = function(ev)
      -- :w before anything is typed makes the note as it is.
      if ev.match == vim.api.nvim_buf_get_name(buf) then
        vim.bo[buf].modified = true
        return save(buf)
      end
      -- A copy elsewhere (:w other.md).
      vim.bo[buf].buftype = ""
      local ok, err = pcall(vim.cmd, { cmd = "write", args = { ev.file }, bang = vim.v.cmdbang == 1,
        magic = { file = false }, mods = { noautocmd = true } })
      vim.bo[buf].buftype = "acwrite"
      if not ok then vim.notify(err, vim.log.levels.ERROR) end
    end,
  })
end

-- The note has a file now, or is about to.
local function has_file(buf)
  vim.bo[buf].buftype = ""
  vim.api.nvim_clear_autocmds({ group = group, buffer = buf, event = "BufWriteCmd" })
end

function save(buf)
  settle(buf)
  if not vim.bo[buf].modified then return end
  vim.fn.mkdir(vim.fs.dirname(vim.api.nvim_buf_get_name(buf)), "p")
  vim.api.nvim_buf_call(buf, function()
    local ok, err = pcall(function()
      absorb(buf)
      has_file(buf)
      -- With !, as what changed on disk is in the buffer now.
      vim.cmd("silent noautocmd write!")
      synced[buf] = lines_of(buf)
    end)
    if not ok then vim.notify("Note not saved: " .. err, vim.log.levels.ERROR) end
  end)
end

-- Show what is on disk now, and keep what was typed here and isn't saved.
local function refresh(buf)
  if vim.bo[buf].modified then return save(buf) end
  settle(buf)
  local base, disk = synced[buf], on_disk(buf)
  if not disk or vim.deep_equal(disk, base) then return end
  has_file(buf)
  vim.api.nvim_buf_call(buf, function() vim.cmd("silent noautocmd edit!") end)
  synced[buf], reread[buf] = lines_of(buf), base
  settle(buf)
end

local function close()
  local win = float
  float = nil
  if win and vim.api.nvim_win_is_valid(win) then
    local buf = vim.api.nvim_win_get_buf(win)
    places[vim.api.nvim_buf_get_name(buf)] = vim.api.nvim_win_get_cursor(win)
    save(buf)
    vim.api.nvim_win_close(win, true)
  end
end

local function open()
  local path, name = note_for(0)
  files = {}
  origin = vim.api.nvim_get_current_win()
  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  vim.bo[buf].buflisted = false
  vim.bo[buf].swapfile = false
  if vim.bo[buf].filetype ~= "plan" then vim.bo[buf].filetype = "plan" end
  refresh(buf)
  local new = vim.api.nvim_buf_line_count(buf) == 1 and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
  if new then
    set_history(buf, { { "# " .. name, "", "" } }, 1)
    vim.bo[buf].modified = false -- nothing written until there is something to keep
    if not vim.uv.fs_stat(path) then
      synced[buf] = lines_of(buf)
      no_file(buf)
    end
  end
  local width = math.min(90, math.floor(vim.o.columns * 0.85))
  local height = math.floor(vim.o.lines * 0.7)
  float = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    col = math.floor((vim.o.columns - width) / 2),
    row = math.floor((vim.o.lines - height) / 2) - 1,
    style = "minimal",
    border = "rounded",
    title = " " .. name .. " ",
    footer = " enter: open link   space x: step   q: close ",
    footer_pos = "right",
  })
  local wo = vim.wo[float][0]
  wo.wrap, wo.linebreak, wo.breakindent = true, true, true
  wo.conceallevel, wo.concealcursor = 2, "n"
  wo.winfixbuf = true
  local last = vim.api.nvim_buf_line_count(buf)
  local at = places[path] or vim.api.nvim_buf_get_mark(buf, '"')
  if new or at[1] < 1 or at[1] > last then at = { last, 0 } end
  vim.api.nvim_win_set_cursor(float, at)
  decorate(buf)
  return buf
end

local function toggle()
  if float and vim.api.nvim_win_is_valid(float) then close() else open() end
end

-- Follow the link under the cursor, else the next one on the line, else the first.
local function follow()
  local buf, col = vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)[2]
  local items = links_in(vim.api.nvim_get_current_line())
  local item = vim.iter(items):find(function(i) return col < i.to end) or items[1]
  if not item then return vim.notify("No link on this line") end
  local link, root = item.link, roots[vim.api.nvim_buf_get_name(buf)] or vim.fn.getcwd()
  local found = resolve(root, link.path)
  local new = #found == 0
  if new then
    if link.first or not creatable(link.path) then
      return vim.notify("No file " .. link.path, vim.log.levels.WARN)
    end
    found = new_paths(root, link.path)
  end

  local function go(file)
    if not file then return end
    if float then
      close()
      if origin and vim.api.nvim_win_is_valid(origin) then vim.api.nvim_set_current_win(origin) end
    end
    vim.cmd("normal! m'")
    if new or real_file(0) ~= vim.uv.fs_realpath(file) then
      local ok, err = pcall(vim.cmd.edit, vim.fn.fnameescape(vim.fn.fnamemodify(file, ":.")))
      if not ok then return vim.notify(err, vim.log.levels.ERROR) end
    end
    if new then
      vim.api.nvim_create_autocmd("BufWritePre", {
        group = group, buffer = 0, once = true, desc = "Make the new file's folder",
        callback = function() vim.fn.mkdir(vim.fs.dirname(file), "p") end,
      })
      return vim.notify("New file: " .. (vim.fs.relpath(root, file) or file))
    end
    local first = link.first
    if link.symbol then
      first = find_symbol(0, link.symbol)
      if not first then vim.notify(link.symbol .. " isn't in this file any more", vim.log.levels.WARN) end
    end
    if not first then return end
    local count = vim.api.nvim_buf_line_count(0)
    if first > count then vim.notify("Line " .. first .. " is past the end of the file", vim.log.levels.WARN) end
    first = math.max(1, math.min(first, count))
    vim.api.nvim_win_set_cursor(0, { first, 0 })
    vim.cmd("normal! ^zvzz")
    local last = math.max(first, math.min(link.last or first, count))
    vim.hl.range(0, ns, "Visual", { first - 1, 0 }, { last - 1, 0 }, { regtype = "V", timeout = 700 })
  end

  if #found == 1 then return go(found[1]) end
  vim.ui.select(found, {
    prompt = "Which " .. link.path .. "?",
    format_item = function(file) return vim.fs.relpath(root, file) or file end,
  }, go)
end

-- A plain line becomes a step; a step is ticked or unticked.
local function step()
  local line = vim.api.nvim_get_current_line()
  local indent, box, rest = line:match("^(%s*)%- %[([ x])%](.*)$")
  if box then
    line = ("%s- [%s]%s"):format(indent, box == "x" and " " or "x", rest)
  else
    indent, rest = line:match("^(%s*)(.*)$")
    line = indent .. "- [ ] " .. rest:gsub("^[-*] ", "")
  end
  vim.api.nvim_set_current_line(line)
  if line:match("%] $") then vim.cmd("startinsert!") end
end

-- Put a link to this spot in the note, and type on after it. On the line of a
-- definition the link uses its name, which survives edits; else the line.
local function add()
  local buf, file = vim.api.nvim_get_current_buf(), real_file(0)
  if not file or vim.bo[buf].filetype == "plan" then return vim.notify("Not in a file") end
  local first, last = vim.fn.line("v"), vim.fn.line(".")
  local visual = vim.api.nvim_get_mode().mode:match("^[vV\22]") ~= nil
  if first > last then first, last = last, first end
  if visual then vim.cmd("normal! \27") end

  local path = note_for(buf)
  local link = vim.fs.relpath(vim.uv.fs_realpath(roots[path]) or roots[path], file) or vim.fn.fnamemodify(file, ":~")
  if first ~= last then
    link = link .. ":" .. first .. "-" .. last
  else
    local def = vim.iter(definitions(buf)):find(function(d) return d[2] + 1 == first end)
    -- Not if the name would lead to an earlier definition.
    link = link .. (def and find_symbol(buf, def[1]) == first and "#" .. def[1] or ":" .. first)
  end
  link = "`" .. link .. "` "

  local note = open()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_buf_get_lines(note, row - 1, row, false)[1]
  if line:match("^# ") then
    row = vim.api.nvim_buf_line_count(note)
    line = vim.api.nvim_buf_get_lines(note, row - 1, row, false)[1]
  end
  if line:match("%S $") and not line:match("` $") then
    -- A sentence left hanging ("it is imported from "): finish it.
    vim.api.nvim_buf_set_lines(note, row - 1, row, false, { line .. link })
  elseif line:match("^%s*$") then
    vim.api.nvim_buf_set_lines(note, row - 1, row, false, { link })
  else
    vim.api.nvim_buf_set_lines(note, row, row, false, { link })
    row = row + 1
  end
  vim.api.nvim_win_set_cursor(0, { row, 0 })
  vim.cmd("startinsert!")
end

vim.api.nvim_create_autocmd("FileType", {
  group = group,
  pattern = "plan",
  callback = function(ev)
    local buf = ev.buf
    -- Enter after a step starts the next one.
    vim.bo[buf].comments = "b:- [ ]"
    vim.bo[buf].formatoptions = "ro"
    local function map(mode, lhs, rhs, desc, opts)
      vim.keymap.set(mode, lhs, rhs, vim.tbl_extend("force", { buffer = buf, desc = desc }, opts or {}))
    end
    map("n", "<CR>", follow, "Follow the link")
    map("n", "gf", follow, "Follow the link")
    map("n", "<leader>x", step, "Add, tick or untick a step")
    map("n", "q", function() if float then close() else vim.cmd("close") end end, "Close the note")
    -- U puts a line back by its row, and after `rebase` that row can hold a line
    -- written from outside. What nvim remembers for it can't be cleared from here.
    map("n", "U", function() vim.notify("No U in a note: u takes back your last change") end, "Off in a note")
    map("n", "j", "v:count ? 'j' : 'gj'", "Down", { expr = true })
    map("n", "k", "v:count ? 'k' : 'gk'", "Up", { expr = true })
    map("i", "<CR>", function()
      -- On an empty step: no more steps.
      return vim.api.nvim_get_current_line():match("^%s*%- %[ %] ?$") and "<C-o>0<C-o>D" or "<CR>"
    end, "New line, or end the steps", { expr = true })
    vim.api.nvim_clear_autocmds({ group = group, buffer = buf })
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "BufReadPost" }, {
      group = group, buffer = buf, callback = function() decorate(buf) end,
    })
    -- Read again, by nvim or by him.
    vim.api.nvim_create_autocmd("BufReadPost", {
      group = group, buffer = buf, callback = function() was_read(buf) end,
    })
    vim.api.nvim_create_autocmd("BufWritePost", {
      group = group, buffer = buf, callback = function() synced[buf] = lines_of(buf) end,
    })
    vim.api.nvim_create_autocmd("BufWritePre", {
      group = group, buffer = buf, callback = function() absorb(buf) end,
    })
    -- Changed on disk with unsaved words here: nvim would ask which to lose. The
    -- next save merges them.
    vim.api.nvim_create_autocmd("FileChangedShell", {
      group = group, buffer = buf, callback = function() vim.v.fcs_choice = "" end,
    })
    vim.api.nvim_create_autocmd({ "InsertLeave", "TextChanged" }, {
      group = group, buffer = buf, callback = function() save(buf) end,
    })
    vim.api.nvim_create_autocmd("WinLeave", {
      group = group, buffer = buf, callback = function() if float then vim.schedule(close) end end,
    })
    if not vim.bo[buf].modified then was_read(buf) end
    if vim.bo[buf].buftype == "acwrite" then no_file(buf) end
    decorate(buf)
  end,
})

vim.keymap.set("n", "<leader>n", toggle, { desc = "Plan note for this branch" })
vim.keymap.set({ "n", "x" }, "<leader>N", add, { desc = "Add this spot to the plan note" })
