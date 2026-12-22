local util = require("r-okm.util")

-- Disable a key's builtin behavior, unless a plugin spec already claims it.
-- Plugins are loaded before this file (see init.lua), so mapping unconditionally
-- here would silently shadow theirs.
local function disable_unless_mapped(lhs)
  if vim.tbl_isempty(vim.fn.maparg(lhs, "n", false, true)) then
    util.keymap({ "n" }, lhs, "")
  end
end

-- gh starts Select mode, where a printable key replaces the selection
disable_unless_mapped("gh")

-- Add newline with Enter in Normal Mode
util.keymap({ "n" }, "<CR>", "o<ESC>")
util.keymap({ "n" }, "<S-CR>", "O<ESC>")
-- Remember cursor position when yanking in Visual Mode
util.keymap({ "x" }, "y", "mzy`z")
-- Maintain Visual Mode after adjusting indentation
util.keymap({ "x" }, "<", "<gv")
util.keymap({ "x" }, ">", ">gv")
-- Black hole register
util.keymap({ "n", "x" }, "<leader>q", '"_')
-- Don't yank to register when using 'c'
util.keymap({ "n", "x" }, "c", '"_c')
util.keymap({ "n", "x" }, "C", '"_C')

-- copy to system clipboard
util.keymap({ "n" }, "gy", '"+y')
util.keymap({ "x" }, "gy", 'mz"+y`z')
-- paste from system clipboard
util.keymap({ "n" }, "gp", '"+p')
util.keymap({ "x" }, "gp", '"+P')
-- copy current file path (and selection as a code block) to system clipboard
util.keymap({ "n" }, "gY", ":<C-u>YankPath<CR>")
util.keymap({ "x" }, "gY", ":YankPath<CR>")

-- Map `a"` to `2i"`
-- Ref: https://zenn.dev/vim_jp/articles/2024-06-05-vim-middle-class-features#%E5%BC%95%E7%94%A8%E7%AC%A6%E3%81%A7%E5%9B%B2%E3%81%BE%E3%82%8C%E3%81%9F%E7%AE%87%E6%89%80%E5%85%A8%E4%BD%93%E3%82%92%E9%81%B8%E6%8A%9E%E3%81%99%E3%82%8B
for _, quote in ipairs({ '"', "'", "`" }) do
  local lhs = "a" .. quote
  local rhs = "2i" .. quote
  util.keymap({ "x", "o" }, lhs, rhs)
end

util.keymap({ "n" }, "<leader>s", ":<C-u>write<CR>")
util.keymap({ "n" }, "<leader>S", ":<C-u>noa write<CR>")

-- Go back to the diffview tab; diffview's own gf jumps from there to the file
util.keymap({ "n" }, "gf", ":<C-u>tabnext<CR>")

-- abbr
util.command_abbrev("H", "vertical help")
