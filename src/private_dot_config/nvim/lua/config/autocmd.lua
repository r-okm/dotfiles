local util = require("r-okm.util")

-- LspAttach
vim.api.nvim_create_autocmd("LspAttach", {
  group = vim.api.nvim_create_augroup("r-okm.LspAttach", {}),
  callback = function(args)
    local bufnr = args.buf
    local client = vim.lsp.get_client_by_id(args.data.client_id)

    if client == nil or client.name == "copilot" then
      return
    end

    -- set keymap to current buffer
    local set_buf_key = function(modes, lhs, rhs)
      util.keymap(modes, lhs, rhs, { buffer = bufnr })
    end

    -- diagnostic
    set_buf_key("n", "g.", function()
      vim.diagnostic.jump({ count = 1 })
    end)
    set_buf_key("n", "g,", function()
      vim.diagnostic.jump({ count = -1 })
    end)
    set_buf_key("n", "gw", function()
      require("telescope.builtin").diagnostics({ bufnr = 0 })
    end)
    set_buf_key({ "n", "v" }, "gW", function()
      require("telescope.builtin").diagnostics()
    end)

    -- peek
    set_buf_key("n", "gd", function()
      require("telescope.builtin").lsp_definitions()
    end)
    set_buf_key("n", "grr", function()
      require("telescope.builtin").lsp_references()
    end)

    set_buf_key({ "n", "v" }, "gra", function()
      vim.lsp.buf.code_action({
        filter = function(action)
          return not action.disabled
        end,
      })
    end)

    -- Checked at keypress: some servers (e.g. bicep) register methods dynamically after LspAttach.
    local function supported(method)
      return #vim.lsp.get_clients({ bufnr = bufnr, method = method }) > 0
    end
    -- Fall back to the built-in key (keywordprg / digraph) when no client supports the method.
    local function feed_builtin(keys)
      vim.api.nvim_feedkeys(vim.keycode(keys), "n", false)
    end

    set_buf_key("n", "K", function()
      if supported("textDocument/hover") then
        vim.lsp.buf.hover({
          border = "single",
        })
      else
        feed_builtin((vim.v.count > 0 and vim.v.count or "") .. "K")
      end
    end)

    set_buf_key("i", "<C-k>", function()
      if supported("textDocument/signatureHelp") then
        vim.lsp.buf.signature_help({
          close_events = { "ModeChanged", "CursorMovedI" },
          border = "single",
          silent = true,
          focusable = false,
        })
      else
        feed_builtin("<C-k>")
      end
    end)
  end,
})

-- FileType format config
-- format_language_server is a server name or a priority list of them; format with the first one attached.
local function format_buffer(bufnr, servers, async)
  servers = type(servers) == "table" and servers or { servers }
  for _, name in ipairs(servers) do
    if #vim.lsp.get_clients({ bufnr = bufnr, name = name, method = "textDocument/formatting" }) > 0 then
      vim.lsp.buf.format({ bufnr = bufnr, async = async, name = name })
      return
    end
  end
end

for ft_str, config in pairs(require("r-okm.ft-config")) do
  local ft_table = util.split_string(ft_str, ",")
  vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("r-okm.FileType" .. ft_str, {}),
    pattern = ft_table,
    callback = function(args)
      local bufnr = args.buf

      -- Set keymap to format
      util.keymap({ "n" }, "gf", function()
        format_buffer(bufnr, config.format_language_server, true)
      end, { buffer = bufnr })

      -- set autocmd BufWritePre to format
      if config.enable_format_on_save then
        vim.api.nvim_create_autocmd("BufWritePre", {
          group = vim.api.nvim_create_augroup("r-okm.BufWritePre" .. bufnr, {}),
          buffer = bufnr,
          callback = function()
            format_buffer(bufnr, config.format_language_server, false)
          end,
        })
      end
    end,
  })
end

-- Switch relativenumber
local number_group = vim.api.nvim_create_augroup("r-okm.Number", {})
vim.api.nvim_create_autocmd({ "WinEnter" }, {
  group = number_group,
  callback = function()
    if vim.wo.number then
      vim.wo.relativenumber = true
    end
  end,
})
vim.api.nvim_create_autocmd({ "WinLeave" }, {
  group = number_group,
  callback = function()
    if vim.wo.number then
      vim.wo.relativenumber = false
    end
  end,
})

-- Treesitter highlight for parsers bundled with Neovim whose ftplugins do not start it
-- (lua, markdown, help and query already do)
vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("r-okm.TreesitterStart", {}),
  pattern = { "c", "diff", "vim" },
  callback = function(ctx)
    if not util.is_large_buffer(ctx.buf) then
      pcall(vim.treesitter.start, ctx.buf)
    end
  end,
})
