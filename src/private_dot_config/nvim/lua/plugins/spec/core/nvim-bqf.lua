---@type LazyPluginSpec
return {
  "https://github.com/kevinhwang91/nvim-bqf",
  branch = "main",
  -- 7e04e5a 以降は parser.register_cbs を差し替えて戻り値を返さないため、
  -- nightly の TSHighlighter:destroy() が nil の _unregister_cbs を呼んで落ちる。上流が直したら外す。
  commit = "c282a62bec6c0621a1ef5132aa3f4c9fc4dcc2c7",
  dependencies = {
    { "https://github.com/junegunn/fzf" },
  },
  ft = { "qf" },
  config = function()
    require("bqf").setup({
      func_map = {
        vsplit = "",
      },
    })
  end,
}
