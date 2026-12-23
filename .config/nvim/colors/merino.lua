-- Merino, the Rex theme (Merino Dark and Merino Light), for nvim.
--
-- Interface colours are the ones Rex derives for its own panels, borders and
-- text: themes.json in Rex.app's SuperUI_SuperDesignTokens.bundle. Merino's
-- palette is GitHub's, so syntax colours are GitHub's too. Follows
-- 'background', which nvim sets from the terminal.

vim.cmd("highlight clear")
vim.g.colors_name = "merino"

local dark = {
  bg = "#0d1117", fg = "#e6edf3", muted = "#8b949e", faint = "#666a6f",
  panel = "#131519", raised = "#1e2023", border = "#2e3135", border_strong = "#424549",
  line = "#161a20", selected = "#1d2127", visual = "#1b3659", match = "#2a4a75",
  accent = "#2f81f7", on_accent = "#0d1117", accent_bg = "#142134",
  red = "#ff7b72", green = "#3fb950", yellow = "#d29922", blue = "#58a6ff", purple = "#bc8cff", cyan = "#39c5cf",
  red_bg = "#2e2125", green_bg = "#162822", yellow_bg = "#27241f", blue_bg = "#182536", yellow_strong = "#5a4619",
  keyword = "#ff7b72", func = "#d2a8ff", string = "#a5d6ff", const = "#79c0ff", type = "#ffa657", tag = "#7ee787",
  ansi = { "#484f58", "#ff7b72", "#3fb950", "#d29922", "#58a6ff", "#bc8cff", "#39c5cf", "#b1bac4",
    "#6e7681", "#ffa198", "#56d364", "#e3b341", "#79c0ff", "#d2a8ff", "#56d4dd", "#ffffff" },
}

local light = {
  bg = "#ffffff", fg = "#1f2328", muted = "#59636e", faint = "#878a8e",
  panel = "#f6f7f9", raised = "#fafbfc", border = "#e7e9eb", border_strong = "#d1d2d5",
  line = "#f6f6f6", selected = "#eeeeee", visual = "#cfe1f7", match = "#b6d3f5",
  accent = "#0969da", on_accent = "#ffffff", accent_bg = "#e6effc",
  red = "#cf222e", green = "#116329", yellow = "#9d5c00", blue = "#0969da", purple = "#8250df", cyan = "#1b7c83",
  red_bg = "#fee9e7", green_bg = "#e5ede6", yellow_bg = "#f5ede5", blue_bg = "#e6effc", yellow_strong = "#ecd3b4",
  keyword = "#cf222e", func = "#6639ba", string = "#0a3069", const = "#0550ae", type = "#953800", tag = "#116329",
  ansi = { "#24292f", "#cf222e", "#116329", "#9d5c00", "#0969da", "#8250df", "#1b7c83", "#6e7781",
    "#57606a", "#a40e26", "#1a7f37", "#c47a00", "#218bff", "#a475f9", "#3192aa", "#8c959f" },
}

local c = vim.o.background == "light" and light or dark

-- Groups not listed keep nvim's defaults, most of which link to these.
local groups = {
  -- Interface
  Normal = { fg = c.fg, bg = c.bg },
  NormalFloat = { fg = c.fg, bg = c.panel },
  FloatBorder = { fg = c.border_strong, bg = c.panel },
  FloatTitle = { fg = c.fg, bg = c.panel, bold = true },
  Cursor = { fg = c.on_accent, bg = c.accent },
  lCursor = { link = "Cursor" },
  CursorLine = { bg = c.line },
  CursorColumn = { bg = c.line },
  ColorColumn = { bg = c.line },
  LineNr = { fg = c.faint },
  CursorLineNr = { fg = c.fg, bold = true },
  SignColumn = { fg = c.faint },
  FoldColumn = { fg = c.faint },
  Folded = { fg = c.muted, bg = c.line },
  WinSeparator = { fg = c.border },
  EndOfBuffer = { fg = c.faint },
  NonText = { fg = c.faint },
  Whitespace = { fg = c.border_strong },
  SpecialKey = { fg = c.faint },
  Conceal = { fg = c.muted },
  Visual = { bg = c.visual },
  Search = { bg = c.match },
  CurSearch = { fg = c.on_accent, bg = c.accent },
  IncSearch = { link = "CurSearch" },
  Substitute = { link = "CurSearch" },
  MatchParen = { bg = c.match, bold = true },
  StatusLine = { fg = c.fg, bg = c.panel },
  StatusLineNC = { fg = c.muted, bg = c.panel },
  WinBar = { fg = c.fg, bg = c.bg, bold = true },
  WinBarNC = { fg = c.muted, bg = c.bg },
  TabLine = { fg = c.muted, bg = c.panel },
  TabLineFill = { bg = c.panel },
  TabLineSel = { fg = c.fg, bg = c.bg, bold = true },
  Pmenu = { fg = c.fg, bg = c.raised },
  PmenuSel = { bg = c.visual },
  PmenuKind = { fg = c.muted, bg = c.raised },
  PmenuExtra = { fg = c.muted, bg = c.raised },
  PmenuMatch = { fg = c.accent, bold = true },
  PmenuMatchSel = { fg = c.accent, bold = true },
  PmenuSbar = { bg = c.raised },
  PmenuThumb = { bg = c.border_strong },
  PmenuBorder = { fg = c.border_strong, bg = c.raised },
  WildMenu = { link = "PmenuSel" },
  QuickFixLine = { bg = c.selected, bold = true },
  Directory = { fg = c.blue },
  Title = { fg = c.blue, bold = true },
  Question = { fg = c.blue },
  MoreMsg = { fg = c.blue },
  ModeMsg = { fg = c.muted },
  ErrorMsg = { fg = c.red },
  WarningMsg = { fg = c.yellow },
  OkMsg = { fg = c.green },
  -- Notes agents leave on a line (virtual lines).
  Annotation = { fg = c.blue, bg = c.accent_bg, italic = true },

  -- Syntax
  Comment = { fg = c.muted, italic = true },
  Constant = { fg = c.const },
  String = { fg = c.string },
  Character = { fg = c.string },
  Identifier = { fg = c.fg },
  Function = { fg = c.func },
  Statement = { fg = c.keyword },
  Keyword = { fg = c.keyword },
  Operator = { fg = c.keyword },
  PreProc = { fg = c.keyword },
  Type = { fg = c.type },
  Special = { fg = c.const },
  Delimiter = { fg = c.fg },
  Tag = { fg = c.tag },
  Underlined = { fg = c.blue, underline = true },
  Error = { fg = c.red },
  Todo = { fg = c.yellow, bg = c.yellow_bg, bold = true },
  ["@variable"] = { fg = c.fg },
  ["@variable.builtin"] = { fg = c.const },
  ["@variable.parameter"] = { fg = c.type },
  ["@variable.member"] = { fg = c.fg },
  ["@property"] = { fg = c.fg },
  ["@property.json"] = { fg = c.tag },
  ["@property.yaml"] = { fg = c.tag },
  ["@property.toml"] = { fg = c.tag },
  ["@property.css"] = { fg = c.const },
  ["@constructor"] = { fg = c.type },
  ["@constructor.lua"] = { fg = c.fg },
  ["@function.builtin"] = { fg = c.func },
  ["@module"] = { fg = c.type },
  ["@type.builtin"] = { fg = c.const },
  ["@attribute"] = { fg = c.func },
  ["@string.regexp"] = { fg = c.tag },
  ["@string.escape"] = { fg = c.tag, bold = true },
  ["@string.special.url"] = { fg = c.blue, underline = true },
  ["@punctuation.special"] = { fg = c.keyword },
  ["@tag"] = { fg = c.tag },
  ["@tag.builtin"] = { fg = c.tag },
  ["@tag.attribute"] = { fg = c.const },
  ["@tag.delimiter"] = { fg = c.fg },
  ["@markup.heading"] = { fg = c.blue, bold = true },
  ["@markup.link"] = { fg = c.blue },
  ["@markup.link.url"] = { fg = c.string, underline = true },
  ["@markup.raw"] = { fg = c.const },
  ["@markup.list"] = { fg = c.keyword },
  ["@markup.quote"] = { fg = c.muted, italic = true },
  ["@lsp.type.variable"] = {}, -- leave it to treesitter
  ["@lsp.type.property"] = {},
  ["@lsp.type.parameter"] = { fg = c.type },

  -- TypeScript and JavaScript without a treesitter parser: nvim's syntax files
  -- colour the punctuation as functions and keywords.
  typescriptBraces = { link = "Delimiter" },
  typescriptParens = { link = "Delimiter" },
  typescriptEndColons = { link = "Delimiter" },
  typescriptFuncComma = { link = "Delimiter" },
  typescriptTypeBrackets = { link = "Delimiter" },
  typescriptMember = { link = "@property" },
  typescriptProp = { link = "@property" },
  typescriptFuncName = { link = "Function" },
  javaScriptBraces = { link = "Delimiter" },

  -- Diffs
  DiffAdd = { bg = c.green_bg },
  DiffChange = { bg = c.yellow_bg },
  DiffDelete = { fg = c.faint, bg = c.red_bg },
  DiffText = { bg = c.yellow_strong },
  Added = { fg = c.green },
  Changed = { fg = c.yellow },
  Removed = { fg = c.red },

  -- LSP and spelling
  LspReferenceText = { bg = c.selected },
  LspReferenceRead = { bg = c.selected },
  LspReferenceWrite = { bg = c.selected, underline = true },
  LspInlayHint = { fg = c.faint, bg = c.line },
  LspCodeLens = { fg = c.faint },
  LspSignatureActiveParameter = { fg = c.accent, bold = true },
  SpellBad = { sp = c.red, undercurl = true },
  SpellCap = { sp = c.yellow, undercurl = true },
  SpellLocal = { sp = c.blue, undercurl = true },
  SpellRare = { sp = c.purple, undercurl = true },
  DiagnosticUnnecessary = { fg = c.muted },
  DiagnosticDeprecated = { sp = c.red, strikethrough = true },
}

for name, colours in pairs({
  Error = { c.red, c.red_bg }, Warn = { c.yellow, c.yellow_bg }, Info = { c.blue, c.blue_bg },
  Hint = { c.cyan, c.line }, Ok = { c.green, c.green_bg },
}) do
  groups["Diagnostic" .. name] = { fg = colours[1] }
  groups["DiagnosticVirtualText" .. name] = { fg = colours[1], bg = colours[2] }
  groups["DiagnosticUnderline" .. name] = { sp = colours[1], undercurl = true }
end

for name, spec in pairs(groups) do
  vim.api.nvim_set_hl(0, name, spec)
end

for i, colour in ipairs(c.ansi) do
  vim.g["terminal_color_" .. (i - 1)] = colour
end
