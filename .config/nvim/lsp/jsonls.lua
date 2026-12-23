-- Schemas (from schemastore.org) for files that don't name their own "$schema".
local function schema(url, files) return { url = url, fileMatch = files } end

---@type vim.lsp.Config
return {
  cmd = { "vscode-json-language-server", "--stdio" },
  filetypes = { "json", "jsonc" },
  -- Prettier formats JSON, where a project has it (plugin/conform.lua).
  init_options = { provideFormatter = false },
  root_markers = { ".git" },
  settings = {
    json = {
      validate = { enable = true },
      schemas = {
        schema("https://www.schemastore.org/package.json", { "package.json" }),
        schema("https://www.schemastore.org/tsconfig.json", { "tsconfig.json", "tsconfig.*.json" }),
        schema("https://www.schemastore.org/prettierrc.json", { ".prettierrc", ".prettierrc.json" }),
        schema("https://openapi.vercel.sh/vercel.json", { "vercel.json" }),
      },
    },
  },
}
