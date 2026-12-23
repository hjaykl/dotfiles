vim.pack.add({ "https://github.com/stevearc/conform.nvim" })

-- Prettier runs only in projects with a Prettier config (require_cwd below).
-- Without one, nothing formats in its place: no language server either.
local prettier = { "prettierd", "prettier", stop_after_first = true, lsp_format = "never" }

-- JS/TS: Prettier, then ESLint's fixes from its language server. vtsls can
-- format too, but never does.
local js = {
  "prettierd",
  lsp_format = "last",
  filter = function(client) return client.name == "eslint" end,
}

require("conform").setup({
  formatters_by_ft = {
    lua             = { "stylua" },
    javascript      = js,
    javascriptreact = js,
    typescript      = js,
    typescriptreact = js,
    swift           = { "swift_format" },
    graphql         = prettier,
    json            = prettier,
    yaml            = prettier,
    markdown        = prettier,
    css             = prettier,
    html            = prettier,
  },
  formatters = {
    prettierd = { require_cwd = true },
    prettier = { require_cwd = true },
  },
  -- Not in format_on_save: options there win over the filetype's own.
  default_format_opts = { lsp_format = "fallback" },
  format_on_save = { timeout_ms = 3000 },
  notify_no_formatters = false, -- no Prettier config is normal, not a warning
})
