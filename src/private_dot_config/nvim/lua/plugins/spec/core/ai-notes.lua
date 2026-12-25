---@type LazyPluginSpec
return {
  dir = vim.fn.stdpath("config") .. "/lua/r-okm/ai_notes",
  name = "ai-notes",
  main = "r-okm.ai_notes",
  cmd = "AiNote",
  keys = {
    { "ga", ":AiNote<CR>", mode = "x", silent = true, desc = "AI Notes: 選択範囲に注釈を付ける" },
    { "ga", "<Cmd>AiNote<CR>", mode = "n", desc = "AI Notes: ファイル全体に注釈を付ける" },
    { "gA", "<Cmd>AiNote review<CR>", mode = "n", desc = "AI Notes: 未送信の注釈を見直す" },
  },
  opts = {
    input_keymaps = {
      { { "n", "i" }, "<C-CR>", "submit" },
      { "n", "q", "close" },
    },
    review_keymaps = {
      { { "n", "i" }, "<C-CR>", "close" },
      { "n", "q", "close" },
    },
  },
}
