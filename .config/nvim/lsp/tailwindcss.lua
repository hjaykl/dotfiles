-- The nearest folder that uses Tailwind: a config file (v3), or a package.json
-- that names it (v4 needs no config file).
local function uses_tailwind(name, path)
  if name:match("^tailwind%.config%.[cm]?[jt]s$") then return true end
  if name ~= "package.json" then return false end
  local file = io.open(vim.fs.joinpath(path, name))
  if not file then return false end
  local text = file:read("*a")
  file:close()
  return text:find('"tailwindcss"', 1, true) ~= nil or text:find('"@tailwindcss/', 1, true) ~= nil
end

---@type vim.lsp.Config
return {
  cmd = { "tailwindcss-language-server", "--stdio" },
  filetypes = {
    "html",
    "css",
    "scss",
    "javascript",
    "javascriptreact",
    "typescript",
    "typescriptreact",
    "mdx",
    "astro",
    "svelte",
    "vue",
  },
  -- It watches the project's CSS and config for changes to the theme.
  capabilities = {
    workspace = { didChangeWatchedFiles = { dynamicRegistration = true } },
  },
  settings = {
    tailwindCSS = {
      validate = true,
      classAttributes = { "class", "className", "class:list", "classList" },
      classFunctions = { "cn", "clsx", "cva", "tw" },
    },
  },
  -- Not started in other projects.
  root_dir = function(bufnr, on_dir)
    local root = vim.fs.root(bufnr, uses_tailwind)
    if root then on_dir(root) end
  end,
}
