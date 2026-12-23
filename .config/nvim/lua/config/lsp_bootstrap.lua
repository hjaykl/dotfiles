vim.diagnostic.config({
  virtual_text = false,
  severity_sort = true,
  float = { border = "rounded", source = true },
})

-- The server's completions, but only while typing a word: without this, the
-- menu also opens after every ";", ")" or space. (-3: no completion here.)
function _G.LspWordComplete(findstart, base)
  if findstart == 1 then
    local before = vim.api.nvim_get_current_line():sub(1, vim.api.nvim_win_get_cursor(0)[2])
    if vim.fn.match(before, "\\k$") == -1 then return -3 end
  end
  return vim.lsp.omnifunc(findstart, base)
end

vim.api.nvim_create_autocmd("LspAttach", {
  callback = function(ev)
    local client = vim.lsp.get_client_by_id(ev.data.client_id)
    if client then
      -- kill semantic tokens; treesitter covers highlighting
      client.server_capabilities.semanticTokensProvider = nil

      if client:supports_method("textDocument/completion") then
        vim.lsp.completion.enable(true, client.id, ev.buf, { autotrigger = true })
        -- Complete as you type, from the server and then open buffers. Only
        -- here, so prompts, pickers and plain text stay quiet.
        vim.bo[ev.buf].complete = "Fv:lua.LspWordComplete,.,b"
        vim.bo[ev.buf].autocomplete = true
        -- With the menu open and nothing picked, Enter would only close it.
        vim.keymap.set("i", "<CR>", function()
          local idle = vim.fn.pumvisible() == 1 and vim.fn.complete_info({ "selected" }).selected == -1
          return idle and "<C-e><CR>" or "<CR>"
        end, { buffer = ev.buf, expr = true, desc = "New line, or accept the picked completion" })
      end
    end
    vim.keymap.set("n", "gd", vim.lsp.buf.definition, { buffer = ev.buf, desc = "Goto Definition" })
  end,
})

vim.lsp.enable({ "lua_ls", "vtsls", "sourcekit", "jsonls", "tailwindcss" })
