local M = {}

--- Buffers with more lines than this skip treesitter highlight and vim-matchup's treesitter backend
M.large_buffer_line_threshold = 5000

---通常 visual モード時の選択範囲のテキストを取得する
---@return string|nil selected_text 選択範囲のテキスト
function M.get_visual_selection()
  -- Visualモードの確認
  local mode = vim.fn.mode()

  if mode ~= "v" then
    return nil
  else
    -- ヤンク前のテキスト
    local previous_register = vim.fn.getreg("z")
    -- Visualモードで選択された範囲をzレジスタにヤンク
    vim.cmd('noautocmd normal! "zy')
    -- zレジスタからテキストを取得
    local selected_text = vim.fn.getreg("z")
    -- 改行コードを取り除く
    selected_text = string.gsub(selected_text, "\n", "")
    -- zレジストの内容をリセット
    vim.fn.setreg("z", previous_register)

    return selected_text
  end
end

--- Splits a string into a table using the specified delimiter
--- @param str string The string to be split
--- @param delimiter string The delimiter to use for splitting
--- @return table result A table containing the split string parts
function M.split_string(str, delimiter)
  local result = {}
  local pattern = "[^" .. delimiter .. "]+"
  for word in str:gmatch(pattern) do
    table.insert(result, word)
  end
  return result
end

--- Gets the path to the project-specific Neovim configuration directory
--- The project-specific configuration directory is located in the current working directory
--- @return string dir path to the project-specific Neovim configuration directory
function M.get_project_nvim_config_dir()
  local dir_name = ".ignore/nvim"
  return vim.fn.getcwd() .. "/" .. dir_name
end

--- Creates a keymap with default options (noremap=true, silent=true)
--- This is a wrapper around vim.keymap.set that provides sensible defaults
--- @param mode string|string[] Mode "short-name" (see |nvim_set_keymap()|), or a list thereof.
--- @param lhs string           Left-hand side |{lhs}| of the mapping.
--- @param rhs string|function  Right-hand side |{rhs}| of the mapping, can be a Lua function.
--- @param opts? vim.keymap.set.Opts Optional keymap options that will be merged with defaults
function M.keymap(mode, lhs, rhs, opts)
  local default_opts = {
    noremap = true,
    silent = true,
  }
  local merged_opts = vim.tbl_deep_extend("force", default_opts, opts or {})
  vim.keymap.set(mode, lhs, rhs, merged_opts)
end

--- Creates a command-line abbreviation that expands only at the start of a ":" command,
--- so that it does not fire in searches or in command arguments.
--- A leading '<,'> is allowed, since ":" inserts it in visual mode
--- @param lhs string Abbreviation
--- @param rhs string Command to expand to
function M.command_abbrev(lhs, rhs)
  M.keymap("ca", lhs, function()
    local line = vim.fn.getcmdline():gsub("^'<,'>", "")
    return vim.fn.getcmdtype() == ":" and line == lhs and rhs or lhs
  end, { silent = false, expr = true })
end

--- Opens the given URL in the default web browser without blocking
--- @param url string The URL to open
function M.open_in_browser(url)
  local cmd
  if vim.fn.has("mac") == 1 then
    cmd = { "open", url }
  elseif vim.fn.has("unix") == 1 then
    cmd = { "xdg-open", url }
  elseif vim.fn.has("win32") == 1 then
    -- start は cmd.exe の組み込みコマンド。最初の "" はウィンドウタイトル
    cmd = { "cmd.exe", "/c", "start", "", url }
  else
    vim.notify("Unsupported operating system", vim.log.levels.ERROR)
    return
  end

  local ok, err = pcall(vim.system, cmd, { detach = true })
  if not ok then
    vim.notify("ブラウザを開けませんでした: " .. tostring(err), vim.log.levels.ERROR)
  end
end

--- Returns whether the buffer exceeds large_buffer_line_threshold
--- @param bufnr integer The buffer number
--- @return boolean
function M.is_large_buffer(bufnr)
  return vim.api.nvim_buf_line_count(bufnr) > M.large_buffer_line_threshold
end

return M
