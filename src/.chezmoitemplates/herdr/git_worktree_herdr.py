#!/usr/bin/env -S python3 -I -B
"""Create, list, open, or remove git worktrees, each opened as a herdr workspace.

The herdr front-end of git_worktree_core, which does the git side and keeps the
worktrees under <repository>/.worktree/. herdr-ghq.py, the ghq picker,
imports this. Python with only the standard library, so that it also runs on native
Windows. Progress goes to stderr, results to stdout.

The repository's own workspace is the base: `herdr worktree open` opens it next
to every linked worktree, and a worktree is removed from there. Removing the
worktree of the workspace this runs in is refused, because closing that
workspace would kill the caller (herdr has nothing like tmux's
destroy-unattached to defer it).
"""

import json
import os
import shlex
import shutil
import socket
import subprocess
import sys
import time

# python -I leaves the script's directory off sys.path; core sits next to this file
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import git_worktree_core as core

PROG = os.path.basename(sys.argv[0])

CLAUDE_START_TIMEOUT = 30  # seconds
# Claude can show as idle for a moment before it starts on the prompt
CLAUDE_IDLE_GRACE = 5  # seconds
# The prompt is passed as one command argument, which Linux caps at 128 KiB
CLAUDE_PROMPT_MAX_BYTES = 120_000

HELP = f"""\
Usage: {PROG} [OPTIONS] [<branch_name|pr_number|branch_suffix|worktree_name>]

Create, list, open, or remove git worktrees under <repository>/.worktree/, each
opened as a herdr workspace. The git side is done by git_worktree_core.

Options:
  -b, --branch        Create worktree from branch name
  -p, --pull-request  Create worktree from pull request number
  -c, --create-branch Create a new branch from the remote HEAD in a new worktree
                      (branch_suffix is optional)
  -o, --open          Open the workspace of an existing worktree
                      These four print the worktree path on the last line of
                      stdout. An existing worktree is returned as is, without
                      fetching, creating symlinks, initializing submodules
                      or installing dependencies.
      --no-install    With -b and -c, skip installing dependencies in a new
                      worktree, and with -r and -u, in the main worktree (also
                      skipped when GIT_WORKTREE_NO_INSTALL is set to a
                      non-empty value). Otherwise, with uv.lock and
                      uv on PATH, runs `uv sync --locked`, and with
                      pnpm-lock.yaml and pnpm on PATH, runs
                      `pnpm install --frozen-lockfile`, before printing the
                      path. A failure only prints a warning.
      --install       With -p, install dependencies as above. Off by default
                      for -p, because installing runs code from the pull
                      request (package scripts, build backends).
      --focus         With the four above, switch to the workspace. Without
                      it, the workspace opens in the background.
      --claude <file> With -b, -c and -o, start Claude in the workspace with
                      the file's content as its first prompt, and wait until
                      Claude is working on it. Arguments after `--` are
                      passed to claude. Not with -p: Claude would load the
                      settings and hooks that the pull request carries. With
                      -c, refuses a branch_suffix whose worktree already
                      exists. Claude starts in the pane of a workspace this
                      opens; in a workspace that was already open, in the one
                      pane without an agent whose cwd is the worktree and
                      whose shell is at its prompt. Exits with 1, still
                      printing the path, when there is no such single pane,
                      when Claude stops at a dialog (such as the folder trust
                      check), when it stays idle without working on the
                      prompt (as with an unknown model), or when it is not
                      seen starting within {CLAUDE_START_TIMEOUT} seconds.
                      Not supported on Windows.
  -l, --list          List worktrees under .worktree/, one per line as
                      <worktree_name> TAB <branch> TAB <workspace_id|-> TAB
                      <worktree_path>
  -r, --remove        Remove a worktree and close its workspace. Refuses when
                      the worktree has uncommitted changes, untracked files,
                      or a detached HEAD with commits on no branch, unless -f
                      is given. Always refuses when the worktree's workspace
                      is the one this runs in: run it from the repository's
                      workspace instead. The branch is kept, unless gh shows a
                      merged pull request whose head contains the branch's tip.
                      After removing, fetches with --prune in the main worktree
                      and, when it is on a detached HEAD with no changes to
                      tracked files, no operation in progress and
                      origin/HEAD ahead of it, moves it to origin/HEAD and
                      updates its submodules. When that changes a lock file,
                      installs dependencies there as in a new worktree.
                      Otherwise it prints why it skipped.
  -u, --update        Update the main worktree as -r does after removing,
                      without removing anything. Exits with 1 when it prints a
                      warning.
  -f, --force         With -r, skip the checks on the worktree's contents
  -h, --help          Display this help message

Without herdr (not installed or its server not running), the worktree is still
created and its path printed; only the workspace is skipped.

Worktree name: the branch name with '/' replaced by '-'
Worktree path: <repository>/.worktree/<worktree_name>

Examples:
  {PROG} -b feature/new-feature
  {PROG} -p 123
  {PROG} -c new-feature --focus
  {PROG} -c new-feature --claude request.md -- --model opus
  {PROG} -l
  {PROG} -o feature-new-feature
  {PROG} -r feature-new-feature
  {PROG} -u
"""

MODES = {
    "-b": "branch",
    "--branch": "branch",
    "-p": "pr",
    "--pull-request": "pr",
    "-c": "create",
    "--create-branch": "create",
    "-o": "open",
    "--open": "open",
    "-l": "list",
    "--list": "list",
    "-r": "remove",
    "--remove": "remove",
    "-u": "update",
    "--update": "update",
}


def herdr(*args):
    """Run herdr and return the CompletedProcess, or None when it is not installed."""
    try:
        return subprocess.run(
            ["herdr", *args],
            check=False,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
    except OSError:
        return None


def key(path):
    return os.path.normcase(os.path.normpath(path))


def result_of(proc):
    """Return the result in herdr's JSON response, or an empty dict when there is none."""
    try:
        result = json.loads(proc.stdout)["result"]
    except (AttributeError, ValueError, KeyError, TypeError):
        return {}
    return result if isinstance(result, dict) else {}


def herdr_result(*args):
    """Run herdr and return the result in its JSON response, or an empty dict when it failed."""
    return result_of(herdr(*args))


def error_suffix(proc):
    """Return what a failed herdr printed, as ': <text>' to end a message with, or ''."""
    text = proc and (proc.stderr or proc.stdout).strip()
    return f": {text}" if text else ""


def list_workspaces():
    """Return herdr's workspaces in sidebar order, or [] without herdr."""
    return herdr_result("workspace", "list").get("workspaces") or []


def workspaces_by_checkout():
    """Map each checkout open in herdr to its workspace ID."""
    return {
        key(w["worktree"]["checkout_path"]): w["workspace_id"]
        for w in list_workspaces()
        if (w.get("worktree") or {}).get("checkout_path")
    }


def api_request(method, params):
    """Send one request to the herdr socket API, for methods the CLI does not expose.

    The socket is a Unix domain socket on Unix and a named pipe on Windows.
    """
    path = os.environ.get("HERDR_SOCKET_PATH")
    if not path:
        if os.name == "nt":
            return  # the default pipe name is not documented
        path = os.path.expanduser("~/.config/herdr/herdr.sock")
    line = (
        json.dumps({"id": "git-worktree-herdr", "method": method, "params": params})
        + "\n"
    ).encode()
    if os.name == "nt":
        with open(path, "r+b", buffering=0) as pipe:
            pipe.write(line)
            pipe.readline()
    else:
        with socket.socket(socket.AF_UNIX) as sock:
            sock.connect(path)
            sock.sendall(line)
            sock.makefile("rb").readline()


def group_with_repository(path):
    """Move the workspace for path next to the other workspaces of its repository.

    herdr appends a new workspace to the end. The sidebar still shows it under its
    repository, but goto lists workspaces in their actual order, so this moves the
    repository's workspaces together, the main checkout first, at the position of
    the first of them.
    """
    workspaces = list_workspaces()
    ids = [w["workspace_id"] for w in workspaces]
    trees = {w["workspace_id"]: w.get("worktree") or {} for w in workspaces}
    target = next(
        (
            i
            for i in ids
            if trees[i].get("checkout_path")
            and key(trees[i]["checkout_path"]) == key(path)
        ),
        None,
    )
    repo_key = target and trees[target].get("repo_key")
    if not repo_key:
        return
    group = [i for i in ids if trees[i].get("repo_key") == repo_key]
    if len(group) < 2:
        return
    start = ids.index(group[0])
    before = next((i for i in ids[start:] if i not in group), None)
    group.sort(key=lambda i: bool(trees[i].get("is_linked_worktree")))
    try:
        api_request(
            "workspace.move_block",
            {"workspace_ids": group, "before_workspace_id": before},
        )
    except OSError:
        pass  # the order is cosmetic


def short_label(path):
    """The checkout's branch without the <user.name>/ prefix that -c gives it, or
    None when the branch has no such prefix."""
    try:
        branch = core.git("branch", "--show-current", cwd=path, check=False).strip()
        user_name = core.git("config", "user.name", cwd=path, check=False).strip()
    except OSError:  # a registered worktree whose directory is gone
        return None
    suffix = branch.removeprefix(f"{user_name}/")
    return suffix if user_name and suffix not in ("", branch) else None


def open_worktree(path, repo, focus):
    """Open (or focus) the workspace of a checkout. Return an error message or
    None, and herdr's description of what it opened (empty when it gave none).

    herdr also opens the repository's workspace when it is closed; it is left
    open as the place to remove worktrees from.

    The sidebar shows a linked worktree's branch until the workspace has a label,
    so a new workspace on a branch of the user's own gets its suffix as the label.
    An open workspace keeps its label, which herdr would otherwise replace, and the
    label does not follow a later branch switch.
    """
    opened = workspaces_by_checkout()
    label = None if key(path) in opened or key(path) == key(repo) else short_label(path)
    proc = herdr(
        "worktree",
        "open",
        "--cwd",
        repo,
        "--path",
        path,
        *(("--label", label) if label else ()),
        "--focus" if focus else "--no-focus",
    )
    if proc is None:
        return "herdr is not installed", {}
    if proc.returncode != 0:
        return (proc.stderr or proc.stdout).strip(), {}
    if key(path) not in opened:
        group_with_repository(path)
    return None, result_of(proc)


def open_workspace(path, repo, focus):
    """Open (or focus) the workspace of a checkout. Return an error message, or None."""
    return open_worktree(path, repo, focus)[0]


def at_shell_prompt(pane):
    """Whether the pane's shell is in the foreground, with no command, editor or agent running."""
    info = (
        herdr_result("pane", "process-info", "--pane", pane).get("process_info") or {}
    )
    shell = info.get("shell_pid")
    return bool(shell) and info.get("foreground_process_group_id") == shell


def pane_for_claude(opened, path):
    """Return the pane to start Claude in, or fail when the choice is not obvious."""
    try:
        if not opened["already_open"]:
            return opened["root_pane"]["pane_id"]
        workspace = opened["workspace"]["workspace_id"]
    except (KeyError, TypeError):
        core.fail(
            "Error: herdr did not report the workspace it opened; Claude not started"
        )
    panes = herdr_result("pane", "list", "--workspace", workspace).get("panes") or []
    # A suspended agent leaves the shell in the foreground and keeps its state on the pane
    free = [
        p["pane_id"]
        for p in panes
        if not p.get("agent")
        and p.get("cwd")
        and key(p["cwd"]) == key(path)
        and at_shell_prompt(p["pane_id"])
    ]
    if len(free) != 1:
        core.log(
            f"Error: workspace {workspace} has {len(free)} panes without an agent at a shell"
            f" prompt in {path}; Claude not started"
        )
        core.fail(
            "Start Claude there by hand, or free exactly one such pane and run this again with -o"
        )
    return free[0]


def start_claude(opened, path, prompt_file, claude_args):
    """Start Claude in the workspace of the worktree at path, with the content of
    prompt_file as its first prompt, and wait until it is working on it. Fail otherwise.

    The command is typed into the pane's shell (POSIX quoting), with the prompt
    read from the file there: herdr's `agent start` refuses arguments that
    contain newlines.
    """
    pane = pane_for_claude(opened, path)
    command = " ".join(
        [
            "claude",
            *map(shlex.quote, claude_args),
            "--",
            '"$(cat ' + shlex.quote(prompt_file) + ')"',
        ]
    )
    core.log(f"Starting Claude in pane {pane}")
    # A half-typed line would run joined to the command
    herdr("pane", "send-keys", pane, "ctrl+u")
    proc = herdr("pane", "run", pane, command)
    if proc is None or proc.returncode != 0:
        core.fail(f"Error: could not run claude in pane {pane}{error_suffix(proc)}")

    # herdr reports Claude as unknown while it starts up, both before it works
    # on the prompt and before it stops at a dialog. A turn that fails at once,
    # as with an unknown model, leaves it idle without ever working.
    deadline = time.monotonic() + CLAUDE_START_TIMEOUT
    idle_since = None
    while (now := time.monotonic()) < deadline:
        state = herdr_result("pane", "get", pane).get("pane") or {}
        status = state.get("agent_status") if state.get("agent") == "claude" else None
        if status == "working":
            core.log(f"Claude is working in pane {pane}")
            return
        if status == "blocked":
            core.fail(
                f"Error: Claude is waiting at a dialog in pane {pane}; answer it there"
            )
        if status not in ("idle", "done"):
            idle_since = None
        elif idle_since is None:
            idle_since = now
        elif now - idle_since >= CLAUDE_IDLE_GRACE:
            core.log(f"Error: Claude is not working on the prompt in pane {pane}")
            core.fail(
                "It stopped on an error (such as an unknown model) or has already finished; look at the pane"
            )
        time.sleep(0.3)
    core.fail(
        f"Error: Claude was not seen starting in pane {pane} within"
        f" {CLAUDE_START_TIMEOUT} seconds; look at the pane"
    )


def remove_worktree(worktree_name, force, install=True):
    """Remove a worktree of the repository at the current directory and close its
    workspace, as git_worktree_core.remove_worktree does the rest. Return False
    when that printed a warning."""
    path = core.resolve_worktree_dir(worktree_name)
    workspace = workspaces_by_checkout().get(key(path))
    if workspace and workspace == os.environ.get("HERDR_WORKSPACE_ID"):
        core.log(f"Error: {path} is open in the workspace this runs in ({workspace})")
        core.fail(
            "Run this from the repository's workspace, which herdr opens next to it"
        )

    closed = True
    if workspace:
        # Closed before the removal: on Windows a shell whose cwd is in the
        # worktree keeps git from deleting the directory
        if not force:
            core.check_removable(path)
        core.log(f"Closing herdr workspace: {workspace}")
        proc = herdr("workspace", "close", workspace)
        if proc is None or proc.returncode != 0:
            core.log(
                f"Warning: could not close workspace {workspace}{error_suffix(proc)}"
            )
            closed = False

    return core.remove_worktree(worktree_name, force, install) and closed


def list_rows():
    opened = workspaces_by_checkout()
    for name, branch, path in core.list_worktrees():
        yield name, branch, opened.get(key(path), "-"), path


def run(argv):
    mode = None
    target = ""
    force = False
    focus = False
    install = None
    prompt_file = None
    claude_args = []

    args = iter(argv)
    for arg in args:
        if arg == "--":
            claude_args = list(args)
        elif arg == "--claude":
            prompt_file = next(args, None)
            if prompt_file is None:
                core.fail("Error: --claude needs the file that holds the prompt")
        elif arg in MODES:
            mode = MODES[arg]
        elif arg in ("-f", "--force"):
            force = True
        elif arg == "--focus":
            focus = True
        elif arg == "--no-install":
            install = False
        elif arg == "--install":
            install = True
        elif arg in ("-h", "--help"):
            print(HELP, end="")
            return
        elif arg.startswith("-"):
            core.log(f"Unknown option: {arg}")
            core.log(HELP.rstrip("\n"))
            raise core.Fail()
        else:
            target = arg

    if mode is None:
        core.log("Error: Please specify one of -b, -p, -c, -o, -l, -r or -u")
        core.log(HELP.rstrip("\n"))
        raise core.Fail()
    if force and mode != "remove":
        core.fail("Error: -f/--force only applies to -r/--remove")
    if focus and mode in ("list", "remove", "update"):
        core.fail("Error: --focus only applies to -b, -p, -c and -o")
    if claude_args and prompt_file is None:
        core.fail("Error: arguments after -- only apply with --claude")
    if prompt_file is not None:
        if mode not in ("branch", "create", "open"):
            core.fail("Error: --claude only applies to -b, -c and -o")
        if os.name == "nt":
            core.fail("Error: --claude is not supported on Windows")
        if shutil.which("herdr") is None:
            core.fail("Error: --claude needs herdr")
        prompt_file = os.path.abspath(prompt_file)
        try:
            with open(prompt_file, encoding="utf-8") as f:
                prompt = f.read()
        except (OSError, ValueError) as e:
            core.fail(f"Error: cannot read the prompt for --claude: {e}")
        if not prompt.strip():
            core.fail(f"Error: the prompt for --claude is empty: {prompt_file}")
        if len(prompt.encode()) > CLAUDE_PROMPT_MAX_BYTES:
            core.fail(
                f"Error: the prompt for --claude is over {CLAUDE_PROMPT_MAX_BYTES} bytes,"
                f" more than a command argument holds: {prompt_file}"
            )
    install = core.check_install_option(mode, install)
    if not target and mode not in ("create", "list", "update"):
        core.log("Error: Please specify a branch name, PR number or worktree name")
        core.log(HELP.rstrip("\n"))
        raise core.Fail()

    if (
        subprocess.run(
            ["git", "rev-parse", "--git-dir"],
            check=False,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        ).returncode
        != 0
    ):
        core.fail("Error: Not in a git repository")

    if mode == "list":
        for row in list_rows():
            print("\t".join(row))
        return
    if mode == "remove":
        remove_worktree(target, force, install)
        return
    if mode == "update":
        if not core.update_main_worktree(install):
            raise core.Fail()
        return

    if mode == "create" and prompt_file is not None and target:
        # -c returns an existing worktree as it is, with whatever work it holds
        existing = core.worktree_dir_for(
            core.resolve_new_branch_name(target).replace("/", "-")
        )
        if os.path.isdir(existing):
            core.log(
                f"Error: {existing} already exists; Claude not started in a worktree -c did not create"
            )
            core.fail(
                "To start Claude in it, use -o with the worktree name; otherwise pick another branch_suffix"
            )

    if mode == "branch":
        path = core.create_worktree(target, install=install)
    elif mode == "pr":
        path = core.create_from_pr(target, install=install)
    elif mode == "create":
        path = core.create_new_branch(target, install=install)
    else:  # open
        path = core.resolve_worktree_dir(target)

    opened = {}
    if shutil.which("herdr") is None:
        core.log("Warning: herdr is not installed; no workspace opened")
    else:
        error, opened = open_worktree(path, core.get_repo_root(), focus)
        if error:
            core.log(
                f"Warning: herdr worktree open failed; no workspace opened: {error}"
            )

    try:
        if prompt_file is not None:
            start_claude(opened, path, prompt_file, claude_args)
    finally:
        print(path, flush=True)


def main():
    try:
        run(sys.argv[1:])
    except core.Fail as e:
        sys.exit(e.status)
    except BrokenPipeError:
        sys.exit(1)


if __name__ == "__main__":
    main()
