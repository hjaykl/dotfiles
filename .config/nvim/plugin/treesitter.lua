-- Parsers and highlight queries (nvim-treesitter, main branch). nvim does the
-- highlighting itself; it brings only Lua, Markdown, C, Vim and query parsers.
--
-- A missing parser is built in the background at startup (needs the
-- tree-sitter CLI, in the Brewfile, and a C compiler). To add a language, add
-- it here, or try one with :TSInstall <name>.

local parsers = {
  "bash", "c", "css", "diff", "dockerfile", "git_config", "gitcommit", "gitignore", "graphql", "html",
  "javascript", "jsdoc", "json", "make", "python", "regex", "rust", "sql", "svelte", "swift", "toml",
  "tsx", "typescript", "vue", "wgsl", "yaml", "zsh",
}

-- Parsers must match the plugin's version, so update them with it.
vim.api.nvim_create_autocmd("PackChanged", {
  callback = function(ev)
    if ev.data.spec.name == "nvim-treesitter" and ev.data.kind == "update" then
      if not ev.data.active then vim.cmd.packadd("nvim-treesitter") end
      vim.cmd("TSUpdate")
    end
  end,
})

vim.pack.add({ { src = "https://github.com/nvim-treesitter/nvim-treesitter", version = "main" } })

local installed = {}
for _, name in ipairs(require("nvim-treesitter").get_installed("parsers")) do
  installed[name] = true
end
local missing = vim.tbl_filter(function(name) return not installed[name] end, parsers)
if #missing > 0 then require("nvim-treesitter").install(missing) end

vim.filetype.add({ extension = { mdx = "mdx", jsonl = "json" } })
vim.treesitter.language.register("markdown", "mdx")

vim.api.nvim_create_autocmd("FileType", {
  callback = function(ev)
    local lang = vim.treesitter.language.get_lang(ev.match)
    if lang and vim.treesitter.language.add(lang) then
      pcall(vim.treesitter.start, ev.buf, lang)
    end
  end,
})
