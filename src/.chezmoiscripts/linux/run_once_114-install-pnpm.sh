#!/usr/bin/env bash
set -euxo pipefail

# https://pnpm.io/installation
export PNPM_HOME="${XDG_DATA_HOME:-$HOME/.local/share}/pnpm"
export PATH="$PNPM_HOME/bin:$PATH"

main() {
  if [[ -x "$PNPM_HOME/bin/pnpm" ]]; then
    echo "pnpm is already installed: $("$PNPM_HOME/bin/pnpm" --version)"
  else
    curl -fsSL https://get.pnpm.io/install.sh | env PNPM_NO_MODIFY_PATH=1 sh -
  fi

  if [[ -x "$PNPM_HOME/bin/node" ]]; then
    echo "Node.js is already installed: $("$PNPM_HOME/bin/node" --version)"
  else
    # Outside any project, so no packageManager or devEngines picks the versions.
    (cd "$HOME" && pnpm runtime set node lts -g -y)
  fi

  pnpm --version
  node --version
}

main
