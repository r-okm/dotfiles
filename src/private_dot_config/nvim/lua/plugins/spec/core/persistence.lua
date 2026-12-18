local util = require("r-okm.util")

---@type LazyPluginSpec
return {
  "https://github.com/folke/persistence.nvim",
  event = "BufReadPre",
  init = function()
    vim.api.nvim_create_user_command("LoadSession", function()
      require("persistence").load()
    end, { desc = "Persistence: Restore previous session" })
    util.keymap("ca", "ls", "LoadSession", { silent = false })

    -- mksession は arglist を無条件に保存し、復元時の $argadd が :Bdelete 済み
    -- バッファを listed として復活させてしまうため、保存前に arglist を空にする
    vim.api.nvim_create_autocmd("User", {
      pattern = "PersistenceSavePre",
      callback = function()
        vim.cmd("silent! %argdelete")
      end,
    })
  end,
  opts = {},
  config = function(_, opts)
    local persistence = require("persistence")
    -- diffview のタブは復元しても使えないので、ビューが開いたまま終了するときは保存しない。
    -- setup が登録する保存の autocmd より先に動いて stop() で消せるよう、setup の前に登録する
    vim.api.nvim_create_autocmd("VimLeavePre", {
      callback = function()
        local diffview_lib = package.loaded["diffview.lib"]
        if diffview_lib and #diffview_lib.views > 0 then
          persistence.stop()
        end
      end,
    })
    persistence.setup(opts)
  end,
}
