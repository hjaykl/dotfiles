vim.g.mapleader = " "
vim.g.maplocalleader = "\\"

local opt = vim.opt

opt.autowrite = true -- Enable auto write
-- only set clipboard if not in ssh, to make sure the OSC 52
-- integration works automatically.
opt.clipboard = vim.env.SSH_CONNECTION and "" or "unnamedplus" -- Sync with system clipboard
opt.completeopt = "menu,menuone,noinsert,noselect,popup"
opt.confirm = true                                             -- Confirm to save changes before exiting modified buffer
opt.cursorline = true                                          -- Enable highlighting of the current line
opt.expandtab = true                                           -- Use spaces instead of tabs
opt.fillchars = {
  foldopen = "",
  foldclose = "",
  fold = " ",
  foldsep = " ",
  diff = "╱",
  eob = " ",
}
opt.foldlevel = 99
opt.foldmethod = "expr"
opt.foldexpr = "v:lua.vim.treesitter.foldexpr()"
opt.foldtext = ""
-- Set formatoptions via autocmd since ftplugin files override the option
vim.api.nvim_create_autocmd("FileType", {
  callback = function()
    opt.formatoptions = "jcroqlnt"
  end,
})
opt.grepformat = "%f:%l:%c:%m"
opt.grepprg = "rg --vimgrep --hidden"
opt.ignorecase = true      -- Ignore case
opt.inccommand = "nosplit" -- preview incremental substitute
opt.jumpoptions = "view"
opt.laststatus = 3         -- global statusline
opt.list = true
opt.listchars = { tab = "» ", trail = "·", nbsp = "␣" }
opt.mouse = "a"           -- Enable mouse mode
opt.number = true         -- Print line number
opt.pumblend = 10         -- Popup blend
opt.pumheight = 10        -- Maximum number of entries in a popup
opt.relativenumber = true -- Relative line numbers
opt.scrolloff = 4         -- Lines of context
opt.shiftround = true     -- Round indent
opt.shiftwidth = 2        -- Size of an indent
opt.shortmess:append({ W = true, I = true, c = true, C = true })
opt.sidescrolloff = 8     -- Columns of context
opt.signcolumn = "yes"    -- Always show the signcolumn, otherwise it would shift the text each time
opt.smartcase = true      -- Don't ignore case with capitals
opt.smartindent = true    -- Insert indents automatically
opt.smoothscroll = true
opt.spelllang = { "en" }
opt.splitbelow = true -- Put new windows below current
opt.splitkeep = "screen"
opt.splitright = true -- Put new windows right of current
opt.tabstop = 2       -- Number of spaces tabs count for
opt.timeoutlen = 500
opt.undofile = true
opt.undolevels = 10000
opt.updatetime = 200               -- Save swap file and trigger CursorHold
opt.virtualedit = "block"          -- Allow cursor to move where there is no text in visual block mode
opt.wildmode = "longest:full,full" -- Command-line completion mode
opt.winminwidth = 5                -- Minimum window width
opt.wrap = false                   -- Disable line wrap

-- Reload buffers when files change on disk
vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter" }, {
  callback = function()
    if vim.o.buftype ~= "nofile" then
      vim.cmd("checktime")
    end
  end,
})

-- The same while nvim sits idle, so an agent's edits show up as it makes them.
-- Not while typing, and not for a buffer with unsaved changes: that one asks
-- which version to keep, which can wait for the events above.
local reload_timer = assert(vim.uv.new_timer())
reload_timer:start(1000, 1000, vim.schedule_wrap(function()
  if vim.api.nvim_get_mode().mode ~= "n" or vim.fn.getcmdwintype() ~= "" then return end
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" and not vim.bo[buf].modified
      and vim.api.nvim_buf_get_name(buf) ~= "" then
      vim.cmd("silent! checktime " .. buf)
    end
  end
end))

-- Disable markdown ftplugin overriding tabstop/shiftwidth to 4
vim.g.markdown_recommended_style = 0
