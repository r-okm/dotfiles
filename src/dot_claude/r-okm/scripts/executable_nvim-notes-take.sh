#!/usr/bin/env bash
# No `set -e`/`-u`: the /notes skill embeds this output, and a non-zero exit
# aborts the skill after the notes have already been moved to sent/.

# The skill output is cut at about 30,000 characters.
MAX_CHARS=25000
MAX_KEY_BYTES=240

usage() {
  cat <<'EOF'
Usage: nvim-notes-take.sh [<project_dir> [<session_id>]]

Print the notes the user wrote in nvim (:AiNote) for the worktree containing
<project_dir> (default: the current directory), and move them to
  ${XDG_STATE_HOME:-~/.local/state}/nvim/ai-notes/sent/

Always exits 0; failures are reported on stdout.
EOF
}

# Keep in sync with get_root() and note_paths() in nvim's r-okm/ai_notes.
root_of() {
  git -C "$1" rev-parse --show-toplevel 2>/dev/null || (cd "$1" 2>/dev/null && pwd -P)
}

key_of() {
  local LC_ALL=C key=${1//[\/\\:]/%}
  if ((${#key} > MAX_KEY_BYTES)); then
    key=$(printf '%s' "$1" | sha256sum)
    key=${key%% *}
  fi
  printf '%s' "$key"
}

report_empty() {
  local root=$1 sent_dir=$2 latest worktree
  echo "未送信の注釈はない(対象: $root)。"

  latest=$(find "$sent_dir" -maxdepth 1 -name '*.md' 2>/dev/null | sort | tail -n 1)
  [[ -n "$latest" ]] && echo "直近に取り込んだ注釈: $latest(nvim の :AiNote restore で未送信に戻せる)"

  git -C "$root" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p' |
    while IFS= read -r worktree; do
      [[ "$worktree" != "$root" && -s "$notes_dir/$(key_of "$worktree").md" ]] &&
        echo "別の worktree に未送信の注釈がある: $worktree"
    done
}

main() {
  local dir=${1:-$PWD} session=${2:-${CLAUDE_CODE_SESSION_ID:-unknown}}
  local root key pending sent_dir sent

  root=$(root_of "$dir")
  if [[ -z "$root" ]]; then
    echo "注釈を取り込めなかった: ディレクトリがない: $dir"
    return
  fi
  key=$(key_of "$root")
  pending=$notes_dir/$key.md
  sent_dir=$notes_dir/sent/$key

  if [[ ! -s "$pending" ]]; then
    report_empty "$root" "$sent_dir"
    return
  fi

  sent=$sent_dir/$(date +%Y%m%d-%H%M%S)-${session:0:8}.md
  if ! mkdir -p "$sent_dir" || [[ -e "$sent" ]] || ! mv "$pending" "$sent"; then
    echo "注釈を取り込めなかった。未送信のまま残っている: $pending"
    return
  fi

  echo "取り込み済みのファイル: $sent"
  echo "パスの基準: $root"
  echo
  if (($(wc -m <"$sent") > MAX_CHARS)); then
    echo "注釈が長いので、ここには示さない。取り込み済みのファイルを最後まで読むこと。"
  else
    cat "$sent"
  fi
}

case "${1:-}" in
  -h | --help)
    usage
    exit 0
    ;;
esac

notes_dir=${XDG_STATE_HOME:-$HOME/.local/state}/nvim/ai-notes
umask 077
main "$@" 2>&1
exit 0
