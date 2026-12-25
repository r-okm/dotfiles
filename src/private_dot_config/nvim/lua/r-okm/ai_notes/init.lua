-- コードに付けた注釈を worktree ごとのファイルに貯める。
-- 貯めた注釈は Claude Code のスキル /notes が取り込む(~/.claude/r-okm/scripts/nvim-notes-take.sh)。
-- ファイルの場所と名前の規則(root と note_paths)は、そのスクリプトと揃える。
local util = require("r-okm.util")

local M = {}

-- これより長い選択は、先頭と末尾の EDGE_LINES 行だけを残す
local MAX_SNIPPET_LINES = 30
local EDGE_LINES = 10

-- ファイル名の上限 255 バイトから、".md.tmp" などの分を引いた長さ
local MAX_KEY_BYTES = 240

-- io.open が返す、ファイルがないときのエラー番号
local ENOENT = 2

-- 行を指定しない注釈の見出しに付ける印
local WHOLE_FILE = "(ファイル全体)"

---@alias r-okm.ai_notes.Keymap { [1]: string|string[], [2]: string, [3]: string } mode, lhs, 操作の名前

---@alias r-okm.ai_notes.Actions table<string, { rhs: string|function, label: string }>

---@class r-okm.ai_notes.Opts
---@field input_keymaps? r-okm.ai_notes.Keymap[] 入力欄のキー。操作は submit と close
---@field review_keymaps? r-okm.ai_notes.Keymap[] 見直しのキー。操作は close

---@type r-okm.ai_notes.Opts
local config = {}

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "AI Notes" })
end

---@return string
local function get_root()
  local cwd = vim.fn.getcwd()
  local ok, result = pcall(function()
    return vim.system({ "git", "rev-parse", "--show-toplevel" }, { cwd = cwd, text = true }):wait()
  end)
  if ok and result.code == 0 then
    return (result.stdout:gsub("\n$", ""))
  end
  return vim.uv.fs_realpath(cwd) or cwd
end

---@param root string
---@return string pending 未送信の注釈のファイル
---@return string sent_dir 取り込み済みの注釈のディレクトリ
local function note_paths(root)
  local key = root:gsub("[/\\:]", "%%")
  if #key > MAX_KEY_BYTES then
    key = vim.fn.sha256(root)
  end
  local dir = vim.fs.joinpath(vim.fn.stdpath("state"), "ai-notes")
  return vim.fs.joinpath(dir, key .. ".md"), vim.fs.joinpath(dir, "sent", key)
end

---@param sent_dir string
---@return string? path いちばん新しい取り込み済みのファイル
local function latest_sent(sent_dir)
  local latest = nil
  for name, type in vim.fs.dir(sent_dir) do
    if type == "file" and vim.endswith(name, ".md") and (not latest or name > latest) then
      latest = name
    end
  end
  return latest and vim.fs.joinpath(sent_dir, latest)
end

---@param path string
---@return string? content ファイルがないか、読めなければ nil
---@return string? err ファイルはあるのに読めなかった理由
local function read_file(path)
  local file, open_err, code = io.open(path, "rb")
  if not file then
    return nil, code ~= ENOENT and open_err or nil
  end
  local content, read_err = file:read("*a")
  file:close()
  return content, read_err
end

---@param err string
local function notify_unreadable(err)
  notify("注釈のファイルを読めませんでした: " .. err, vim.log.levels.ERROR)
end

---書き込みに失敗したときは、開いたときの長さに戻す
---@param path string
---@param flags "a"|"w"
---@param content string
local function write_file(path, flags, content)
  vim.fn.mkdir(vim.fs.dirname(path), "p", tonumber("700", 8))
  local fd = assert(vim.uv.fs_open(path, flags, tonumber("600", 8)))
  local size = assert(vim.uv.fs_fstat(fd)).size
  local written, err = vim.uv.fs_write(fd, content)
  if written ~= #content then
    vim.uv.fs_ftruncate(fd, size)
  end
  vim.uv.fs_close(fd)
  assert(written == #content, err or "書き込みが途中で終わりました")
end

---書き込みに失敗しても元のファイルが残るように、一時ファイルと置き換える
---@param path string
---@param content string
local function replace_file(path, content)
  local tmp = path .. ".tmp"
  write_file(tmp, "w", content)
  assert(vim.uv.fs_rename(tmp, path))
end

---コードのフェンスの外にある、注釈の見出しを数え、閉じていないフェンスを探す
---@param content string
---@return integer count
---@return string? open_fence 閉じていないフェンスのバッククォート
local function scan(content)
  local count = 0
  local fence = nil
  for line in vim.gsplit(content, "\n", { plain = true }) do
    local ticks, rest = line:match("^ ? ? ?(```+)(.*)$")
    if fence then
      if ticks and #ticks >= #fence and rest:match("^%s*$") then
        fence = nil
      end
    elseif ticks and not rest:find("`", 1, true) then
      fence = ticks
    elseif
      line:match("^## .+:%d+$")
      or line:match("^## .+:%d+%-%d+$")
      or (line:match("^## .") and vim.endswith(line, " " .. WHOLE_FILE))
    then
      count = count + 1
    end
  end
  return count, fence
end

---@param content string
---@return integer
local function count_notes(content)
  return (scan(content))
end

---閉じていないフェンスがあれば、後ろの注釈を巻き込まないように閉じる
---@param text string
---@return string
local function close_fence(text)
  local _, open_fence = scan(text)
  return open_fence and text .. "\n" .. open_fence or text
end

---後ろに注釈を続けられるように、空行で終える
---@param text string
---@return string
local function terminated(text)
  return text == "" and "" or text .. "\n\n"
end

---@param lines string[]
---@param filetype string
---@return string
local function fenced(lines, filetype)
  local code = table.concat(lines, "\n")
  local longest = 2
  for ticks in code:gmatch("`+") do
    longest = math.max(longest, #ticks)
  end
  local fence = ("`"):rep(longest + 1)
  return fence .. filetype .. "\n" .. code .. "\n" .. fence
end

---@param name string バッファのファイルの絶対パス
---@param root string
---@return string
local function display_path(name, root)
  -- vim.fs.relpath はパスの中の `$名前` を環境変数として展開するので使わない
  local function normalize(path)
    return vim.fs.normalize(path, { expand_env = false })
  end
  local prefix = normalize(root):gsub("/$", "") .. "/"
  for _, path in ipairs({ name, vim.uv.fs_realpath(name) }) do
    path = normalize(path)
    if vim.startswith(path, prefix) then
      return path:sub(#prefix + 1)
    end
  end
  return name
end

---注釈のうち、コメントの本文より前の部分を作る
---@param bufnr integer
---@param line1 integer? nil ならファイル全体への注釈
---@param line2 integer?
---@param root string
---@return string
local function build_header(bufnr, line1, line2, root)
  local path = display_path(vim.api.nvim_buf_get_name(bufnr), root)
  if not line1 or not line2 then
    return ("## %s %s"):format(path, WHOLE_FILE)
  end
  local range = line1 == line2 and tostring(line1) or ("%d-%d"):format(line1, line2)
  local lines = vim.api.nvim_buf_get_lines(bufnr, line1 - 1, line2, false)
  local filetype = vim.bo[bufnr].filetype

  local parts = { ("## %s:%s"):format(path, range) }
  if vim.bo[bufnr].modified then
    table.insert(
      parts,
      "(未保存の変更があるときに付けた注釈。ディスク上のファイルとは行が合わないことがある)"
    )
  end
  if #lines > MAX_SNIPPET_LINES then
    table.insert(parts, fenced(vim.list_slice(lines, 1, EDGE_LINES), filetype))
    table.insert(parts, ("(%d 行を省略)"):format(#lines - EDGE_LINES * 2))
    table.insert(parts, fenced(vim.list_slice(lines, #lines - EDGE_LINES + 1), filetype))
  else
    table.insert(parts, fenced(lines, filetype))
  end
  return table.concat(parts, "\n\n")
end

---@param bufnr integer
---@param keymaps r-okm.ai_notes.Keymap[]?
---@param actions r-okm.ai_notes.Actions
---@return string[] help ウィンドウの下端に出すキーの説明
local function set_keymaps(bufnr, keymaps, actions)
  local help = {}
  for _, keymap in ipairs(keymaps or {}) do
    local mode, lhs, name = unpack(keymap)
    local action = assert(actions[name], "ai_notes: 知らない操作です: " .. tostring(name))
    util.keymap(mode, lhs, action.rhs, { buffer = bufnr, desc = "AI Notes: " .. action.label })
    table.insert(help, ("%s: %s"):format(lhs, action.label))
  end
  return help
end

---undo で戻せない形で、バッファの中身を入れ替える
---@param bufnr integer
---@param text string
local function set_text(bufnr, text)
  local undolevels = vim.bo[bufnr].undolevels
  vim.bo[bufnr].undolevels = -1
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, vim.split(text, "\n", { plain = true }))
  vim.bo[bufnr].undolevels = undolevels
  vim.bo[bufnr].modified = false
end

---保存の操作を on_write で受け取る浮動ウィンドウを開く
---@param opts { name: string, title: string, quit_label: string, keymaps?: r-okm.ai_notes.Keymap[], actions: r-okm.ai_notes.Actions, width: number, height: number }
---@param on_write fun()
---@return integer bufnr
---@return integer winid
local function open_float(opts, on_write)
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(bufnr, ("ai-notes://%s/%d"):format(opts.name, bufnr))
  vim.bo[bufnr].buftype = "acwrite"
  vim.bo[bufnr].bufhidden = "wipe"
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    buffer = bufnr,
    callback = function(args)
      if args.match ~= vim.api.nvim_buf_get_name(bufnr) then
        notify(
          "このウィンドウの内容は、別のファイルには書き出せません",
          vim.log.levels.ERROR
        )
        return
      end
      on_write()
    end,
  })

  local help = set_keymaps(bufnr, opts.keymaps, opts.actions)
  table.insert(help, ":q!: " .. opts.quit_label)

  local width = math.max(20, math.floor(vim.o.columns * opts.width))
  local height = math.max(3, math.floor(vim.o.lines * opts.height))
  local winid = vim.api.nvim_open_win(bufnr, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    style = "minimal",
    border = "single",
    title = (" %s "):format(opts.title),
    footer = (" %s "):format(table.concat(help, "  ")),
  })
  vim.wo[winid].wrap = true
  vim.wo[winid].winfixbuf = true

  local has_cmp, cmp = pcall(require, "cmp")
  if has_cmp then
    cmp.setup.buffer({ enabled = false })
  end
  return bufnr, winid
end

---@param winid integer
local function close(winid)
  if vim.api.nvim_win_is_valid(winid) then
    vim.api.nvim_win_close(winid, true)
  end
end

---@param bufnr integer
---@return string
local function buf_text(bufnr)
  return table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
end

---@param line1 integer? nil ならファイル全体に付ける
---@param line2 integer?
function M.add(line1, line2)
  local source = vim.api.nvim_get_current_buf()
  local name = vim.api.nvim_buf_get_name(source)
  if name:match("^diffview://") then
    notify(
      "diff の上では注釈を付けられません。実ファイルを開いて付けてください",
      vim.log.levels.WARN
    )
    return
  end
  if name == "" or vim.bo[source].buftype ~= "" or name:match("^%a[%w+.-]+://") then
    notify("ファイルではないバッファには注釈を付けられません", vim.log.levels.WARN)
    return
  end

  local root = get_root()
  local path = note_paths(root)
  local header = build_header(source, line1, line2, root)
  local submitted = false
  local focused = true
  local bufnr, winid
  bufnr, winid = open_float({
    name = "input",
    title = header:match("^## ([^\n]*)"),
    quit_label = "取り消し",
    keymaps = config.input_keymaps,
    actions = {
      submit = { rhs = "<Cmd>write<CR>", label = "確定" },
      close = {
        rhs = function()
          if vim.trim(buf_text(bufnr)) == "" then
            close(winid)
          else
            notify(
              "コメントを書きかけです。捨てるときは :q! で閉じてください",
              vim.log.levels.WARN
            )
          end
        end,
        label = "空なら閉じる",
      },
    },
    width = 0.6,
    height = 0.25,
  }, function()
    if submitted then
      return
    end
    if not focused then
      notify(
        "書きかけの注釈は確定していません。入力欄に戻って確定してください",
        vim.log.levels.WARN
      )
      return
    end
    local body = vim.trim(buf_text(bufnr))
    if body == "" then
      notify("コメントが空です", vim.log.levels.WARN)
      return
    end
    local ok, err = pcall(write_file, path, "a", terminated(header .. "\n\n" .. close_fence(body)))
    if not ok then
      notify("注釈を保存できませんでした: " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    submitted = true
    vim.bo[bufnr].modified = false
    notify(("注釈を追加しました(未送信 %d 件)"):format(count_notes(read_file(path) or "")))
    -- ここで閉じると、:wq の q が元のウィンドウを閉じてしまう
    vim.schedule(function()
      if vim.api.nvim_get_current_win() == winid then
        vim.cmd.stopinsert()
      end
      close(winid)
    end)
  end)

  -- ほかのウィンドウでの :wa でも BufWriteCmd が起き、そのあいだは入力欄が現在のウィンドウになる
  vim.api.nvim_create_autocmd({ "WinEnter", "WinLeave" }, {
    buffer = bufnr,
    callback = function(args)
      focused = args.event == "WinEnter"
    end,
  })
  vim.cmd.startinsert()
end

---@type integer?
local review_winid

function M.review()
  if review_winid and vim.api.nvim_win_is_valid(review_winid) then
    vim.api.nvim_set_current_win(review_winid)
    return
  end

  local path, sent_dir = note_paths(get_root())
  local on_disk, err = read_file(path)
  if err then
    notify_unreadable(err)
    return
  end
  if not on_disk or vim.trim(on_disk) == "" then
    notify(
      "未送信の注釈はありません"
        .. (latest_sent(sent_dir) and "。直前に取り込まれた注釈は :AiNote restore で戻せます" or "")
    )
    return
  end

  local bufnr, winid
  local function keep_in_register(text, reason, level)
    vim.fn.setreg('"', text .. "\n")
    notify(reason .. "。編集した内容は無名レジスタにあります", level)
  end

  local function save()
    local text = close_fence(vim.trim(buf_text(bufnr)))
    local current, read_err = read_file(path)
    if read_err then
      keep_in_register(text, "注釈を保存できませんでした: " .. read_err, vim.log.levels.ERROR)
      return
    end
    if current ~= on_disk then
      vim.bo[bufnr].modified = false
      local reason = current and "開いているあいだに注釈のファイルが変わった"
        or "注釈はすでに取り込まれた"
      keep_in_register(text, reason .. "ので、保存しませんでした", vim.log.levels.WARN)
      return
    end
    local content = terminated(text)
    local ok, write_err = pcall(replace_file, path, content)
    if not ok then
      keep_in_register(text, "注釈を保存できませんでした: " .. tostring(write_err), vim.log.levels.ERROR)
      return
    end
    on_disk = content
    vim.bo[bufnr].modified = false
  end

  local function show()
    set_text(bufnr, vim.trim(on_disk))
    pcall(vim.treesitter.start, bufnr, "markdown")
  end

  local function save_and_close()
    if vim.bo[bufnr].modified then
      save()
    end
    if not vim.bo[bufnr].modified then
      close(winid)
    end
  end

  bufnr, winid = open_float({
    name = "review",
    title = ("未送信の注釈(%d 件)"):format(count_notes(on_disk)),
    quit_label = "編集を捨てて閉じる",
    keymaps = config.review_keymaps,
    actions = {
      close = {
        rhs = function()
          vim.cmd.stopinsert()
          save_and_close()
        end,
        label = "保存して閉じる",
      },
    },
    width = 0.8,
    height = 0.8,
  }, save)
  review_winid = winid
  show()

  -- :e! で編集を取り消したときに、ディスクの内容を表示し直す
  vim.api.nvim_create_autocmd("BufReadCmd", {
    buffer = bufnr,
    callback = function()
      local current, read_err = read_file(path)
      if read_err then
        notify_unreadable(read_err)
      elseif not current then
        notify("注釈はすでに取り込まれました", vim.log.levels.WARN)
      else
        on_disk = current
      end
      show()
    end,
  })

  -- 開いたままにすると、ほかで追記した注釈と食い違う。
  -- :q! などで閉じるときにも WinLeave が起きるので、離れたあとにまだ残っているときだけ保存する
  vim.api.nvim_create_autocmd("WinLeave", {
    buffer = bufnr,
    callback = function()
      vim.schedule(function()
        if vim.api.nvim_win_is_valid(winid) and vim.api.nvim_get_current_win() ~= winid then
          save_and_close()
        end
      end)
    end,
  })
end

function M.copy()
  local root = get_root()
  local on_disk, err = read_file((note_paths(root)))
  if err then
    notify_unreadable(err)
    return
  end
  local content = vim.trim(on_disk or "")
  if content == "" then
    notify("未送信の注釈はありません")
    return
  end
  vim.fn.setreg("+", ("パスは %s からの相対。\n\n%s\n"):format(root, content))
  notify(
    ("注釈 %d 件をクリップボードにコピーしました(未送信のまま残っています)"):format(
      count_notes(content)
    )
  )
end

---いちばん新しい取り込み済みの注釈を、未送信の先頭に戻す
function M.restore()
  if review_winid and vim.api.nvim_win_is_valid(review_winid) then
    notify("見直しのウィンドウを閉じてから戻してください", vim.log.levels.WARN)
    return
  end

  local path, sent_dir = note_paths(get_root())
  local sent = latest_sent(sent_dir)
  if not sent then
    notify("取り込み済みの注釈はありません")
    return
  end

  local restored, sent_err = read_file(sent)
  local pending, pending_err = read_file(path)
  local read_err = sent_err or pending_err
  if not restored or read_err then
    notify_unreadable(read_err or sent)
    return
  end
  local content = terminated(vim.trim(restored)) .. terminated(vim.trim(pending or ""))
  local ok, err = pcall(function()
    replace_file(path, content)
    assert(vim.uv.fs_unlink(sent))
  end)
  if not ok then
    notify("注釈を戻せませんでした: " .. tostring(err), vim.log.levels.ERROR)
    return
  end
  local month, day, hour, min = vim.fs.basename(sent):match("^%d%d%d%d(%d%d)(%d%d)%-(%d%d)(%d%d)")
  notify(
    ("%s に取り込まれた注釈 %d 件を未送信に戻しました(未送信 %d 件)"):format(
      month and ("%s/%s %s:%s"):format(month, day, hour, min) or "以前",
      count_notes(restored),
      count_notes(content)
    )
  )
end

local SUBCOMMANDS = { "add", "copy", "restore", "review" }

---@param args vim.api.keyset.create_user_command.command_args
local function run_command(args)
  local name = args.args == "" and "add" or args.args
  if not vim.list_contains(SUBCOMMANDS, name) then
    notify("知らないサブコマンドです: " .. name, vim.log.levels.ERROR)
  elseif name == "add" then
    if args.range == 0 then
      M.add()
    else
      M.add(args.line1, args.line2)
    end
  elseif args.range > 0 then
    notify(("%s には範囲を付けられません"):format(name), vim.log.levels.ERROR)
  else
    M[name]()
  end
end

---@param opts? r-okm.ai_notes.Opts
function M.setup(opts)
  config = opts or {}
  vim.api.nvim_create_user_command("AiNote", run_command, {
    nargs = "?",
    range = true,
    complete = function(arg_lead)
      return vim.tbl_filter(function(name)
        return vim.startswith(name, arg_lead)
      end, SUBCOMMANDS)
    end,
    desc = "AI Notes: add (default; the whole file without a range), review, copy or restore",
  })
end

return M
