# CLAUDE.md

## プロジェクト概要

[chezmoi](https://www.chezmoi.io/) で管理する dotfiles。ソースディレクトリは `src/`(`.chezmoiroot` で指定)。管理するファイルはすべて `src/` に置き、`$HOME` に適用する。

## chezmoi での作業

- `chezmoi apply` がターゲットを上書きするので、ファイルは `src/` で編集し、ターゲットのパス(`~/.config/` など)では編集しない。
- ファイルを追加するときは chezmoi のプレフィックス `dot_`(→ `.`)、`private_`(権限を絞る)、`executable_`(→ +x)、`symlink_`(→ シンボリックリンク)を使う。
- Go の text/template を使うファイルには `.tmpl` を付ける。データ源は `.chezmoi.os`、`.chezmoi.homeDir`、`.chezmoi.toml.tmpl` のカスタムデータ。
- `chezmoi apply` と `chezmoi init` は**実行しない**。ユーザーが手で実行する。差分の確認に `chezmoi diff` を実行するのはよい。
- `src/` からファイルを消しても(`.chezmoiexternal.toml.tmpl` からエントリーを消しても)、`chezmoi apply` は管理から外れたターゲットを削除しないので、配置済みのファイルは残る。代わりにターゲットのパスを `src/.chezmoiremove` に追加する。ただし、一度もコミットしていないファイルは追加しない。配置されているのはコミット前に apply したマシンだけなので、そのマシンでターゲットを手で削除する。すべてのマシンで削除が適用済みかどうかは git から分からないので、`.chezmoiremove` のエントリーは消さない。書くのは単一のターゲットだけにする。`.config` や `*` のようなパターンは管理中のディレクトリにもマッチし、apply が中断する。

## ターゲット側が正のファイル

管理しているファイルの中には、アプリケーションが直接書き込むものがある。これらは `src/` ではなく配置先のファイルが正になる。現在は次のとおり。

- `~/.claude/settings.json`: Claude Code が直接書き込む(`/model`、`/config`、権限確認のプロンプト)。
- `~/AppData/Local/Packages/Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe/LocalState/settings.json`: Windows Terminal の設定 UI が直接書き込む。Linux の chezmoi は `AppData` を無視するので、このファイルを扱うのは Windows の chezmoi だけ。

これらのファイルは次のように扱う。

- ターゲット側で起きた変更(アプリケーションの書き込みやユーザーの編集)は、変更が起きたマシンで `chezmoi re-add <target>` を実行してソースに戻す。同じ変更を `src/` に手で作り直さない。
- `chezmoi re-add` はバイト単位でコピーし、git を見ずにソース側を上書きするので、先にソース側の未コミットの編集をコミットするか破棄しておく。re-add はコミットまではしない。diff を確認し、コミットメッセージは自分で書く。メッセージには、ターゲット側で何が変わったかと、整形し直されて戻ってきた場合はその理由を書く。
- ユーザーが `chezmoi apply` を実行する前に、`chezmoi status` を実行してもらう。これらのファイルが出てきたら、先に re-add してコミットする。そうしないと apply がアプリケーションの書き込んだ変更を上書きする。
- Claude がこれらのファイルを変更するときは、ターゲットではなく `src/` 側を編集する。まず `chezmoi status` でそのファイルに drift(ずれ)がないことを確かめ、drift があれば re-add する。次に `src/` を編集し、最後にユーザーが `chezmoi apply` を実行する。`src/` で編集すれば、変更が反映される前に diff を確認できる。
- テンプレートにしない。`chezmoi re-add` はテンプレートを対象にしないので、同期できなくなる。`{{ .chezmoi.homeDir }}` ではなく `~/` 形式のパスを使う。
- 両側が変わったとき(別のマシンでのソース側の変更を pull したあとなど)は、re-add ではなく `chezmoi merge <file>` で解決する。

## Neovim の設定

`src/private_dot_config/nvim/` を `~/.config/nvim` に配置する。Windows では `%LOCALAPPDATA%\nvim` をそこへの symlink にする。

- `~/.config/nvim/lazy-lock.json` はソースの `.lazy-lock.json` への symlink で、lazy.nvim の書き込みは直接ソースに入る。`chezmoi re-add` は要らない。`git diff` で確認してコミットする。`git pull` の前には、lock の変更をコミットするか破棄する。
- pull したあとは、`chezmoi apply` を済ませてから `:Lazy` を操作する。先に操作すると、まだ配置していないプラグインが lock から消えることがある。
- lock の更新は `init.lua` で起動した nvim で行う。`init.git_editor.lua` などの軽量な init で更新すると、その init が使わないプラグインが lock から消える。
- `XDG_CONFIG_HOME` でソースのディレクトリを直接 nvim に読ませない。lock が書かれると `lazy-lock.json` ができ、chezmoi が `inconsistent state` で止まる。できてしまったら、そのファイルを消す。apply せずに試すときは、ディレクトリを別の場所にコピーし、`.lazy-lock.json` を `lazy-lock.json` に改名して使う。
- worktree を `--source` に指定して本物のホームに apply しない。lock のリンク先が worktree に変わる。
- ソースから消したファイルは、`src/.chezmoiremove` のテンプレートが git の履歴から見つけて配置先からも消す。手で追加しなくてよい。消えるのは削除をコミットしたあとの apply から。
- lock の symlink 以外では、`dot_` や `.tmpl` など、ソースと配置先で名前が変わるプレフィックスやサフィックスを使わない。上のテンプレートは同じ名前でソースを探すので、管理中のファイルを削除対象と見なすことがある。

## Windows

- `src/AppData` の下にあるファイルのうち、上記のターゲット側が正のファイル以外は、`src/` のほかのファイルと同じくソース側が正で、通常の chezmoi のプレフィックスを使う。たとえば Windows Terminal の `settings.json` の隣にある `dot_editorconfig` や、`src/AppData/Local/r-okm/ghub-tools/`(タスクスケジューラーが実行する G HUB の補助スクリプト。README を参照)がこれに当たる。
- herdr の設定とスクリプトのうち Windows と Linux で共有するものは、本体が `src/.chezmoitemplates/herdr/` にある。`src/AppData/...`、`src/private_dot_config/herdr/`、`src/dot_local/share/r-okm/` にある配置先のファイルは `{{ template }}` で本体を読み込むだけなので、本体を編集する。
- `src/.chezmoiscripts/windows` にある Windows 専用のスクリプト(`src/.chezmoidata/windows.toml` を適用するものなど)は、ターゲットを引数に取らない apply でしか実行されない。これらのスクリプトや、スクリプトが読むデータを変えたときは、ディレクトリを指定した apply ではなく、引数なしの `chezmoi apply` を実行するようユーザーに伝える。

## リポジトリのツール

`tools/` には単体で動く保守用スクリプトを置いている。`src/` の外にあるので chezmoi は配置しない。リポジトリのルートから実行する。

各スクリプトの説明はモジュールの docstring と `--help` にあるので、ここには一覧を載せない。使い捨てのスクリプトを新しく書く前に、そちらを確認する。

## コマンド

- **diff の確認**: `chezmoi diff`
