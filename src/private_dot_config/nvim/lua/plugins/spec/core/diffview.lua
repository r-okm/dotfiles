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

    ---@param lhs string|string[]
    ---@param rhs string|function
    ---@param desc string g? のヘルプに出る説明
    ---@return table[]
    local function map(lhs, rhs, desc)
      return vim.tbl_map(function(key)
        return { "n", key, rhs, { desc = desc } }
      end, type(lhs) == "table" and lhs or { lhs })
    end

    ---@param ... table[]
    ---@return table[]
    local function join(...)
      return vim.iter({ ... }):flatten(1):totable()
    end

    ---@param groups string|string[]
    local function help(groups)
      return map("g?", actions.help(groups), "ヘルプを開く")
    end

    local common = join(
      map("<tab>", actions.select_next_entry, "次のファイルの差分を開く"),
      map("<s-tab>", actions.select_prev_entry, "前のファイルの差分を開く"),
      map("gf", actions.goto_file_edit, "前のタブでファイルを開く"),
      map("<leader>b", actions.toggle_files, "パネルの表示を切り替える"),
      map("g<C-x>", actions.cycle_layout, "レイアウトを切り替える"),
      map("q", ":<C-u>tabc<CR>", "ビューを閉じる")
    )
    local conflict_move = join(
      map("]x", actions.next_conflict, "次のコンフリクトへ移動"),
      map("[x", actions.prev_conflict, "前のコンフリクトへ移動")
    )
    local panel_common = join(
      common,
      map({ "j", "<down>" }, actions.next_entry, "次の項目へ移動"),
      map({ "k", "<up>" }, actions.prev_entry, "前の項目へ移動"),
      map({ "<cr>", "o", "l", "<2-LeftMouse>" }, actions.select_entry, "選択した項目の差分を開く"),
      map("<c-b>", actions.scroll_view(-0.25), "差分を上へスクロール"),
      map("<c-f>", actions.scroll_view(0.25), "差分を下へスクロール"),
      map("L", actions.open_commit_log, "コミットの詳細を表示")
    )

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
        disable_defaults = true,
        -- view のキーは実ファイルのバッファにも張られ、ビューを閉じるときに消される。
        -- 同じキーのバッファローカルなマップ (gitsigns や LSP) も失われるので、重ならないキーを選ぶ
        view = join(
          common,
          conflict_move,
          map("g1", actions.conflict_choose("ours"), "コンフリクトで OURS を採用"),
          map("g2", actions.conflict_choose("theirs"), "コンフリクトで THEIRS を採用")
        ),
        diff1 = help({ "view", "diff1" }),
        diff2 = help({ "view", "diff2" }),
        diff3 = help({ "view", "diff3" }),
        diff4 = help({ "view", "diff4" }),
        file_panel = join(
          panel_common,
          conflict_move,
          map({ "-", "s" }, actions.toggle_stage_entry, "選択した項目をステージ / 解除"),
          map("S", actions.stage_all, "すべてステージ"),
          map("U", actions.unstage_all, "すべてのステージを解除"),
          map("i", actions.listing_style, "一覧とツリーの表示を切り替える"),
          map("f", actions.toggle_flatten_dirs, "ツリー表示で空の階層をまとめる"),
          map("R", actions.refresh_files, "ファイル一覧を更新"),
          help("file_panel")
        ),
        file_history_panel = join(
          panel_common,
          map("g!", actions.options, "オプションパネルを開く"),
          map("<C-A-d>", actions.open_in_diffview, "カーソル下の項目を diffview で開く"),
          map("y", actions.copy_hash, "カーソル下の項目のコミットハッシュをコピー"),
          help("file_history_panel")
        ),
        option_panel = join(
          map("<tab>", actions.select_entry, "オプションの値を変更"),
          map("q", actions.close, "パネルを閉じる"),
          help("option_panel")
        ),
        help_panel = map({ "q", "<esc>" }, actions.close, "ヘルプを閉じる"),
      },
    })
  end,
}
