local util = require("r-okm.util")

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
    util.keymap({ "n" }, "zh", ":<C-u>DiffviewFileHistory %<CR>")
    util.keymap({ "x" }, "zh", ":DiffviewFileHistory %<CR>")
    util.keymap({ "n" }, "zl", ":<C-u>DiffviewFileHistory<CR>")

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
      map("gs", actions.goto_file_edit, "前のタブでファイルを開く"),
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
      map({ "<cr>", "o", "<2-LeftMouse>" }, actions.select_entry, "選択した項目の差分を開く"),
      map("l", actions.focus_entry, "選択した項目の差分を開いて移動"),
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
      hooks = {
        -- 履歴のレイアウトは default と違うので、最初の差分を開くときにウィンドウが作り直され、
        -- フォーカスが差分側へ移ってしまう。開き終えたところで履歴パネルに戻す
        view_opened = function(view)
          if view.class == require("diffview.scene.views.file_history.file_history_view").FileHistoryView then
            view.emitter:once("file_open_post", function()
              view.panel:focus()
            end)
          end
        end,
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

    -- 差分で開いただけの実ファイルはバッファ一覧に載せず、編集したら載せる。
    -- 公開 hook が呼ばれるのは diffview が一覧に載せたあとで、もともと載っていたかが分からない。
    -- そのため、実ファイルを開く内部関数を包んで前後を比べる
    local File = require("diffview.vcs.file").File
    local create_local_buffer = File._create_local_buffer
    ---@diagnostic disable-next-line: duplicate-set-field
    File._create_local_buffer = function(self)
      -- シンボリックリンク経由で開いたバッファは名前では見つからないので、番号で控える
      local listed = {} ---@type table<integer, boolean>
      for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        listed[buf] = vim.bo[buf].buflisted
      end
      create_local_buffer(self)
      local bufnr = self.bufnr
      if listed[bufnr] or vim.bo[bufnr].modified then
        return
      end

      -- 一覧から外すと BufDelete が発火し、バッファが消えたとみなす処理 (md_preview など) が動いてしまう
      vim.cmd(("noautocmd call setbufvar(%d, '&buflisted', 0)"):format(bufnr))
      vim.api.nvim_buf_attach(bufnr, false, {
        on_lines = function()
          vim.bo[bufnr].buflisted = true
          return true
        end,
      })
    end
  end,
}
