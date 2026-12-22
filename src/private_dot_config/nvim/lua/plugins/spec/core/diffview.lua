local util = require("r-okm.util")

---zh / zl で開いたビューのタブに、開いた対象を覚えさせるタブ変数の名前
local TAB_VAR = "r_okm_diffview_key"

---@param tab integer
---@return string?
local function tab_key(tab)
  local ok, key = pcall(vim.api.nvim_tabpage_get_var, tab, TAB_VAR)
  return ok and key or nil
end

---ビューの中なら元のタブへ戻り、外なら cmd で開いたビューへ移る。
---DiffviewRefresh はコミットの選択とカーソル位置を失わせるので、移るだけにする。
---対象が違えば cmd で開き直し、開けたときだけ前のビューのタブを閉じる
---@param cmd string 対象を一意に表すよう、パスは展開しておく
local function toggle_view(cmd)
  if tab_key(0) then
    local prev = vim.fn.tabpagenr("#")
    vim.cmd(prev > 0 and ("tabnext " .. prev) or "tabfirst")
    return
  end

  -- DiffviewFileHistory は引数なしだと cwd からリポジトリを決めるので、cwd も対象に含める
  local key = vim.fn.getcwd() .. "\n" .. cmd
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    if tab_key(tab) == key then
      vim.api.nvim_set_current_tabpage(tab)
      return
    end
  end

  local before = vim.api.nvim_get_current_tabpage()
  vim.cmd(cmd)
  local opened = vim.api.nvim_get_current_tabpage()
  if opened == before then
    return
  end
  vim.api.nvim_tabpage_set_var(opened, TAB_VAR, key)

  -- tabclose すると diffview の TabClosed の autocmd がビューを片付ける
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    if tab ~= opened and tab_key(tab) then
      vim.cmd("tabclose " .. vim.api.nvim_tabpage_get_number(tab))
    end
  end
end

---@type LazyPluginSpec
return {
  "https://github.com/sindrets/diffview.nvim",
  dependencies = {
    "https://github.com/nvim-tree/nvim-web-devicons",
  },
  keys = {
    { "zh", mode = { "n" } },
    { "zh", mode = { "x" } },
    { "zl", mode = { "n" } },
  },
  cmd = { "DiffviewFileHistory", "DiffviewOpen" },
  init = function()
    util.command_abbrev("do", "DiffviewOpen")
  end,
  config = function()
    util.keymap({ "n" }, "zh", function()
      toggle_view("DiffviewFileHistory " .. vim.fn.fnameescape(vim.fn.expand("%:p")))
    end)
    util.keymap({ "x" }, "zh", function()
      vim.cmd("normal! " .. vim.keycode("<Esc>"))
      toggle_view(
        ("%d,%dDiffviewFileHistory %s"):format(
          vim.fn.line("'<"),
          vim.fn.line("'>"),
          vim.fn.fnameescape(vim.fn.expand("%:p"))
        )
      )
    end)
    util.keymap({ "n" }, "zl", function()
      toggle_view("DiffviewFileHistory")
    end)

    local actions = require("diffview.config").actions
    require("diffview").setup({
      view = {
        default = {
          layout = "diff2_vertical",
        },
        merge_tool = {
          layout = "diff3_mixed",
        },
      },
      keymaps = {
        view = {
          { "n", "q", ":<C-u>tabc<CR>" },
          ["g."] = actions.next_conflict,
          ["g,"] = actions.prev_conflict,
          ["g1"] = actions.conflict_choose("ours"),
          ["g2"] = actions.conflict_choose("theirs"),
        },
        file_history_panel = {
          { "n", "q", ":<C-u>tabc<CR>" },
        },
        file_panel = {
          { "n", "q", ":<C-u>tabc<CR>" },
        },
      },
    })
  end,
}
