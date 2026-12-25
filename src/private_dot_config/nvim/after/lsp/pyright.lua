---@type vim.lsp.Config
return {
  -- uv workspace では、メンバーの pyproject.toml より先に workspace のルート（uv.lock がある）を選ぶ。
  root_markers = {
    "pyrightconfig.json",
    "uv.lock",
    "pyproject.toml",
    "setup.py",
    "setup.cfg",
    "requirements.txt",
    "Pipfile",
    ".git",
  },
  -- pyright はルートの .venv を自動では使わないので、あれば pythonPath に渡す。
  before_init = function(_, config)
    if not config.root_dir then
      return
    end
    local python = vim.fs.joinpath(config.root_dir, ".venv", "bin", "python")
    if vim.fn.executable(python) == 1 then
      -- client.settings は config.settings と同じテーブルなので、差し替えずに書き換える。
      local settings = config.settings --[[@as table]]
      settings.python = vim.tbl_extend("force", settings.python or {}, { pythonPath = python })
    end
  end,
}
