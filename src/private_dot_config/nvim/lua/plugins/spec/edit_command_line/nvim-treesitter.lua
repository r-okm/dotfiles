local util = require("r-okm.util")

-- Every parser is built from a third-party repository, so install only the ones listed here
-- to keep the supply-chain surface small. Dependencies (`requires`) are installed automatically.
-- These are treesitter language names, not filetypes; one language can serve several filetypes
-- (see `vim.treesitter.language.register` below and nvim-treesitter's plugin/filetypes.lua).
-- Valid names: SUPPORTED_LANGUAGES.md in the nvim-treesitter repository (main branch),
-- or `:lua print(table.concat(require("nvim-treesitter").get_available(), " "))`.
local languages = {
  "bash",
  "bicep",
  "css",
  "diff",
  "dockerfile",
  "gitattributes",
  "html",
  "java",
  "javascript",
  "jsdoc",
  "json",
  "lua",
  "luadoc",
  "markdown",
  "markdown_inline",
  "proto",
  "python",
  "regex",
  "rust",
  "terraform",
  "toml",
  "tsx",
  "typescript",
  "vim",
  "vimdoc",
  "yaml",
  "zsh",
}

-- Without CC, `tree-sitter build` on Windows looks for MSVC's cl.exe. Use gcc from
-- `scoop install mingw` instead; zig cc rejects the `--target=x86_64-pc-windows-msvc`
-- that tree-sitter passes. Set at module load so `build`, `:TSInstall` and a headless
-- install all see it (vim.system inherits nvim's environment).
if vim.fn.has("win32") == 1 and not vim.env.CC then
  vim.env.CC = "gcc"
end

-- Parsers are fetched only from `build` (Lazy install/update), never on startup, so that
-- external repositories are pulled at a moment the user chooses. `wait` keeps a headless
-- `Lazy! sync` from exiting mid-install and leaving a parser without its queries.
---@param plugin LazyPlugin
local function build(plugin)
  vim.opt.rtp:prepend(plugin.dir)
  local ts = require("nvim-treesitter")
  ts.install(languages):wait(10 * 60 * 1000)
  ts.update():wait(10 * 60 * 1000)
end

-- The queries directory is linked last during installation, so its absence also catches
-- a parser whose installation was interrupted.
local function notify_missing()
  local query_dir = require("nvim-treesitter.config").get_install_dir("queries")
  local missing = vim.tbl_filter(function(lang)
    return not vim.uv.fs_stat(vim.fs.joinpath(query_dir, lang))
  end, require("nvim-treesitter.config").norm_languages(languages))
  if #missing > 0 then
    vim.notify(
      ("Missing treesitter parsers. Run `:TSInstall! %s`"):format(table.concat(missing, " ")),
      vim.log.levels.WARN
    )
  end
end

---@type LazyPluginSpec
return {
  "https://github.com/nvim-treesitter/nvim-treesitter",
  branch = "main",
  build = build,
  lazy = false,
  config = function()
    vim.treesitter.language.register("bicep", { "bicep-params" })

    notify_missing()

    -- Must run after nvim-treesitter's plugin/ registers its filetype mappings (e.g. json -> jsonc)
    local filetypes = vim.iter(languages):map(vim.treesitter.language.get_filetypes):flatten():totable()

    vim.api.nvim_create_autocmd("FileType", {
      group = vim.api.nvim_create_augroup("vim-treesitter-start", {}),
      pattern = filetypes,
      callback = function(ctx)
        if util.is_large_buffer(ctx.buf) then
          return
        end

        if not pcall(vim.treesitter.start, ctx.buf) then
          return
        end

        -- Without an indents query nvim-treesitter's indentexpr returns 0,
        -- so keep the filetype's own indent script for such languages (e.g. gitconfig, vim)
        local lang = vim.treesitter.language.get_lang(vim.bo[ctx.buf].filetype)
        if lang and vim.treesitter.query.get(lang, "indents") then
          vim.bo[ctx.buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
        end
      end,
    })
  end,
}
