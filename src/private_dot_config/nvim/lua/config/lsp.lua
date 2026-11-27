local _ENALBED_LANGUAGE_SERVERS = {
  "bashls",
  "bicep",
  "biome",
  "buf_ls",
  "cspell_ls",
  "cssls",
  "docker_compose_language_service",
  "dockerls",
  "eslint",
  "jdtls",
  "jsonls",
  "lemminx",
  "lua_ls",
  "pyright",
  "rust_analyzer",
  "sqls",
  "stylua",
  "taplo",
  "terraformls",
  "vtsls",
  "yamlls",
}

vim.lsp.config("*", {
  capabilities = require("cmp_nvim_lsp").default_capabilities(),
})

--- cmd が関数のサーバーは起動時まで実行ファイルが決まらないので、有効化の対象に残す。
---@param name string
---@return boolean
local function is_cmd_available(name)
  local config = vim.lsp.config[name]
  local cmd = config and config.cmd
  if type(cmd) ~= "table" then
    return true
  end
  return vim.fn.executable(cmd[1]) == 1
end

vim.lsp.enable(vim.tbl_filter(is_cmd_available, _ENALBED_LANGUAGE_SERVERS))
