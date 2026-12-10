# nvim-config

Personal Neovim configuration files.

## Installation

```bash
git clone https://github.com/r-okm/nvim-config ~/.config/nvim
```

### Tree-sitter Parsers

[nvim-treesitter](https://github.com/nvim-treesitter/nvim-treesitter) (main branch) builds parsers locally, so the following tools are required:

- [tree-sitter CLI](https://github.com/tree-sitter/tree-sitter/tree/master/crates/cli)
- A C compiler
  - Windows: gcc from `scoop install mingw` (`scoop install tree-sitter` installs the CLI)

On Windows, this config sets `CC=gcc` inside Neovim unless `CC` is already set.
Without `CC`, `tree-sitter build` looks for MSVC (`cl.exe`).
`zig cc` cannot be used because it rejects the `--target=x86_64-pc-windows-msvc` option that tree-sitter passes.

Parsers are installed by `:Lazy build nvim-treesitter`, or headlessly:

```bash
nvim --headless "+Lazy! build nvim-treesitter" +qa
```

## Directory Structure

```text
.
├── init.lua                       # Neovim configuration entry point
├── edit_command_line.lua          # Entry point for EDIT_COMMAND_LINE mode
├── after/
│   ├── ftdetect/                  # File type detection settings
│   ├── ftplugin/                  # File type specific configurations
│   └── lsp/                       # LSP specific settings
├── lua/
│   ├── config/                    # Config modules activated just by `require`
│   │   ├── options.lua            # Neovim options
│   │   ├── keymaps.lua            # Key mappings
│   │   ├── autocmd.lua            # Autocommands
│   │   ├── lsp.lua                # LSP configurations
│   │   └── usercommand.lua        # User commands
│   ├── plugins/
│   │   ├── init.lua               # Plugin entry point
│   │   └── spec/
│   │       ├── core/              # Core plugins
│   │       ├── edit_command_line/ # Plugins enabled in EDIT_COMMAND_LINE mode
│   │       └── theme/             # Theme plugins
│   └── r-okm/
│       ├── types/                 # Type definitions
│       ├── ft-config.lua          # File type specific configurations
│       └── util.lua               # Utility functions
├── snippets/                      # Custom snippet definitions
├── lazy-lock.json                 # Plugin version lock file
└── mason-lock.json                # Mason package lock file
```
