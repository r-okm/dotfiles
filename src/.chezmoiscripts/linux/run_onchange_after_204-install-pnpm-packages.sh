#!/usr/bin/env bash
set -euxo pipefail

export PNPM_HOME="${XDG_DATA_HOME:-$HOME/.local/share}/pnpm"
export PATH="$PNPM_HOME/bin:$PATH"

packages=(
  # Mason in Neovim installs language servers with npm, and pnpm's Node.js has no npm of its own
  'npm'
  'sfw'
  # claude code mcp server (run_onchange_after_205-register-claude-mcp-servers.sh.tmpl)
  'chrome-devtools-mcp'
)

main() {
  echo 'Installing pnpm global packages...'

  cd "$HOME"
  pnpm add -g "${packages[@]}"

  # .profile puts only existing directories on PATH, so create it before the first `npm install -g`
  mkdir -p "${XDG_DATA_HOME:-$HOME/.local/share}/npm/bin"
}

main
