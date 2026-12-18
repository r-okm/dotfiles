#!/usr/bin/env bash
set -euo pipefail

# Language servers, formatters and linters for Neovim. nvim-config enables a
# server only when its command is on PATH, so a tool missing here just stays off.
# Changing a version re-runs this script on the next apply.

PREFIX=${LANGUAGE_TOOLS_PREFIX:-"$HOME/.local"}
OPT_DIR="$PREFIX/opt"
BIN_DIR="$PREFIX/bin"

# Installs a release asset into $OPT_DIR/<name>/<version> and puts <bin> on PATH.
# {version} in the URL and the target is replaced with the version.
#   $1 name     command name put in $BIN_DIR
#   $2 version
#   $3 url      .tar.gz, .tar.xz, .zip, .gz or a bare binary
#   $4 target   path of the executable in the unpacked asset
#   $5 mode     link (default): symlink the target
#               exec: wrapper script that execs the target
#               dotnet: wrapper script that runs the target with dotnet
install_release() {
  local name="$1" version="$2" url="${3//\{version\}/$2}" target="${4//\{version\}/$2}" mode="${5:-link}"
  local tool_dir="$OPT_DIR/$name"
  local dir="$tool_dir/$version"

  if [[ -d $dir ]]; then
    echo "$name $version is already installed."
  else
    echo "Installing $name $version..."
    local tmp file
    tmp=$(mktemp -d)
    file="$tmp/${url##*/}"
    curl -fsSL --proto '=https' --tlsv1.2 -o "$file" "$url"
    mkdir -p "$tmp/out"
    case "$file" in
      *.tar.gz | *.tgz) tar -xzf "$file" -C "$tmp/out" ;;
      *.tar.xz) tar -xJf "$file" -C "$tmp/out" ;;
      *.zip) unzip -q "$file" -d "$tmp/out" ;;
      *.gz) gunzip -c "$file" >"$tmp/out/$(basename "$file" .gz)" ;;
      *) mv "$file" "$tmp/out/" ;;
    esac
    chmod +x "$tmp/out/$target"
    mkdir -p "$tool_dir"
    mv "$tmp/out" "$dir"
    rm -rf "$tmp"
  fi

  mkdir -p "$BIN_DIR"
  rm -f "$BIN_DIR/$name"
  case "$mode" in
    link) ln -s "$dir/$target" "$BIN_DIR/$name" ;;
    exec) printf '#!/usr/bin/env bash\nexec "%s" "$@"\n' "$dir/$target" >"$BIN_DIR/$name" ;;
    dotnet) printf '#!/usr/bin/env bash\nexec dotnet "%s" "$@"\n' "$dir/$target" >"$BIN_DIR/$name" ;;
  esac
  chmod +x "$BIN_DIR/$name"

  find "$tool_dir" -mindepth 1 -maxdepth 1 ! -name "$version" -exec rm -rf {} +
}

main() {
  if [[ $(uname -m) != x86_64 ]]; then
    echo "Unsupported architecture: $(uname -m)" >&2
    exit 1
  fi

  local gh='https://github.com'

  install_release bicep-lsp v0.49.2 "$gh/Azure/bicep/releases/download/{version}/bicep-langserver.zip" Bicep.LangServer.dll dotnet
  install_release buf v1.76.0 "$gh/bufbuild/buf/releases/download/{version}/buf-Linux-x86_64" buf-Linux-x86_64
  install_release hadolint v2.16.1 "$gh/hadolint/hadolint/releases/download/{version}/hadolint-Linux-x86_64" hadolint-Linux-x86_64
  install_release lemminx 0.31.0 "$gh/redhat-developer/vscode-xml/releases/download/{version}/lemminx-linux-x86_64.zip" lemminx-linux-x86_64
  install_release lua-language-server 3.19.2 "$gh/LuaLS/lua-language-server/releases/download/{version}/lua-language-server-{version}-linux-x64.tar.gz" bin/lua-language-server exec
  install_release rust-analyzer 2026-12-07 "$gh/rust-lang/rust-analyzer/releases/download/{version}/rust-analyzer-x86_64-unknown-linux-gnu.gz" rust-analyzer-x86_64-unknown-linux-gnu
  install_release shellcheck v0.11.0 "$gh/vscode-shellcheck/shellcheck-binaries/releases/download/{version}/shellcheck-{version}.linux.x86_64.tar.gz" shellcheck
  install_release shfmt v3.15.0 "$gh/mvdan/sh/releases/download/{version}/shfmt_{version}_linux_amd64" 'shfmt_{version}_linux_amd64'
  install_release stylua v2.6.0 "$gh/JohnnyMorganz/StyLua/releases/download/{version}/stylua-linux-x86_64.zip" stylua
  install_release taplo 0.10.0 "$gh/tamasfe/taplo/releases/download/{version}/taplo-linux-x86_64.gz" taplo-linux-x86_64
  install_release terraform-ls 0.39.1 'https://releases.hashicorp.com/terraform-ls/{version}/terraform-ls_{version}_linux_amd64.zip' terraform-ls

  local uv
  uv=$(command -v uv || echo "$HOME/.local/bin/uv")
  echo 'Installing clang-format...'
  UV_TOOL_BIN_DIR="$BIN_DIR" "$uv" tool install 'clang-format==23.1.5'
  echo 'Installing ruff...'
  UV_TOOL_BIN_DIR="$BIN_DIR" "$uv" tool install 'ruff==0.17.8'
}

main
