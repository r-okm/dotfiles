#!/usr/bin/env bash
set -euxo pipefail

export PNPM_HOME="${XDG_DATA_HOME:-$HOME/.local/share}/pnpm"
export PATH="$PNPM_HOME/bin:$PATH"

packages=(
  'sfw'
  # claude code mcp server (run_onchange_after_205-register-claude-mcp-servers.sh.tmpl)
  'chrome-devtools-mcp'
  # language servers and formatters for Neovim (the rest are in run_onchange_after_206-install-language-tools.sh)
  'bash-language-server@5.8.1'
  '@biomejs/biome@2.6.10'
  '@fsouza/prettierd@0.29.0'
  '@microsoft/compose-language-service@1.0.0'
  '@vtsls/language-server@0.3.0'
  'dockerfile-language-server-nodejs@0.15.0'
  'pyright@1.1.414'
  'vscode-langservers-extracted@4.10.0'
  'yaml-language-server@1.25.0'
)

main() {
  echo 'Installing pnpm global packages...'

  cd "$HOME"
  pnpm add -g "${packages[@]}"

  # .zprofile puts only existing directories on PATH, so create it before the first `npm install -g`
  mkdir -p "${XDG_DATA_HOME:-$HOME/.local/share}/npm/bin"
}

main
