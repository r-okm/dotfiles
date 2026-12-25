---@type vim.lsp.Config
return {
  settings = {
    Lua = {
      workspace = {
        -- lazydev が後から library を足す。lua_ls は前の設定にあったキーの変化でしか読み直さないので、
        -- 最初の設定にキーが無いと library が読まれず「Undefined global `vim`」になる。
        library = {},
      },
    },
  },
}
