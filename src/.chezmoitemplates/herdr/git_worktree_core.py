#!/usr/bin/env -S python3 -I -B
"""Create, list, resolve, or remove git worktrees under <repository>/.worktree/.

The git side of git-worktree-herdr, kept free of any terminal multiplexer.
Python with only the standard library, so that it also runs on native Windows;
front-ends import it as git_worktree_core. Progress goes to stderr, results to
stdout.
"""

import json
import os
import shutil
import subprocess
import sys
import time
from functools import cache

# Files and directories to symlink from original repository to worktree
SYMLINK_TARGETS = (
    ".ignore",
    "CLAUDE.local.md",
    ".claude/settings.local.json",
    ".claude/local",
)

# (lock file, command) run in a new worktree when the lock file exists and the
# command is on PATH
INSTALL_COMMANDS = (
    ("uv.lock", ("uv", "sync", "--locked")),
    ("pnpm-lock.yaml", ("pnpm", "install", "--frozen-lockfile")),
)

# Set to a non-empty value to skip installing dependencies, like --no-install
NO_INSTALL_ENV = "GIT_WORKTREE_NO_INSTALL"

PROG = os.path.basename(sys.argv[0])

HELP = f"""\
Usage: {PROG} [OPTIONS] [<branch_name|pr_number|branch_suffix|worktree_name|directory>]

Create, list, resolve, or remove git worktrees under <repository>/.worktree/.
This does the git side only; front-ends such as git-worktree-herdr add a
workspace on top. Progress goes to stderr, results to stdout.

Options:
  -b, --branch        Create worktree from branch name
  -p, --pull-request  Create worktree from pull request number
  -c, --create-branch Create a new branch from the remote HEAD in a new worktree
                      (branch_suffix is optional)
                      These three print the worktree path. An existing
                      worktree is returned as is, without fetching, creating
                      symlinks, initializing submodules or installing
                      dependencies.
      --no-install    With -b and -c, skip installing dependencies in a new
                      worktree, and with -r and -u, in the main worktree (also
                      skipped when GIT_WORKTREE_NO_INSTALL is set to a
                      non-empty value). Otherwise, with uv.lock and
                      uv on PATH, runs `uv sync --locked`, and with
                      pnpm-lock.yaml and pnpm on PATH, runs
                      `pnpm install --frozen-lockfile`. A failure only prints
                      a warning.
      --install       With -p, install dependencies as above. Off by default
                      for -p, because installing runs code from the pull
                      request (package scripts, build backends).
  -l, --list          List worktrees under .worktree/, one per line as
                      <worktree_name> TAB <branch> TAB <worktree_path>
      --resolve       Print the path of an existing worktree
      --root          Print the path of the main worktree of the repository at
                      the given directory (default: the current one)
  -r, --remove        Remove a worktree. Refuses when the worktree has
                      uncommitted changes, untracked files, or a detached
                      HEAD with commits on no branch, unless -f is given. The
                      branch is kept, unless gh shows a merged pull request
                      whose head contains the branch's tip. After removing,
                      fetches with --prune in the main worktree and, when it
                      is on a detached HEAD with no changes to tracked files,
                      no operation in progress and origin/HEAD ahead of it,
                      moves it to origin/HEAD and updates its submodules.
                      When that changes a lock file, installs dependencies
                      there as in a new worktree. Otherwise it prints why it
                      skipped.
  -u, --update        Update the main worktree as -r does after removing,
                      without removing anything. Exits with 1 when it prints a
                      warning.
  -f, --force         With -r, skip the checks on the worktree's contents
  -h, --help          Display this help message

Worktree name: the branch name with '/' replaced by '-'
Worktree path: <repository>/.worktree/<worktree_name>

Examples:
  {PROG} -b feature/new-feature
  {PROG} -p 123
  {PROG} -c new-feature
  {PROG} -c
  {PROG} -l
  {PROG} --resolve feature-new-feature
  {PROG} -r feature-new-feature
  {PROG} -u
  {PROG} --root ~/src/github.com/owner/repo
"""

MODES = {
    "-b": "branch",
    "--branch": "branch",
    "-p": "pr",
    "--pull-request": "pr",
    "-c": "create",
    "--create-branch": "create",
    "-l": "list",
    "--list": "list",
    "--resolve": "resolve",
    "--root": "root",
    "-r": "remove",
    "--remove": "remove",
    "-u": "update",
    "--update": "update",
}


class Fail(Exception):
    """Abort with the given exit status; the message is already printed."""

    def __init__(self, status=1):
        super().__init__(status)
        self.status = status


def log(message):
    print(message, file=sys.stderr, flush=True)


def fail(message):
    log(message)
    raise Fail()


def git(*args, cwd=None, check=True):
    """Run git and return its stdout."""
    proc = subprocess.run(
        ["git", *args],
        check=False,
        cwd=cwd,
        stdout=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    if check and proc.returncode != 0:
        raise Fail(proc.returncode)
    return proc.stdout


def git_to_stderr(*args, cwd=None):
    """Run git with its stdout sent to stderr, keeping stdout for results."""
    sys.stdout.flush()
    sys.stderr.flush()
    return subprocess.run(
        ["git", *args], check=False, cwd=cwd, stdout=sys.stderr
    ).returncode


@cache
def worktree_list():
    """`git worktree list --porcelain`, read once: the main worktree's path never
    changes, and the listing is only consulted before worktrees are added or removed."""
    return git("worktree", "list", "--porcelain")


def get_repo_root():
    """Path of the main worktree, so that running this from a linked worktree
    does not nest worktrees under it. The first entry of `worktree list` is the
    main one."""
    first = worktree_list().partition("\n")[0]
    return first.removeprefix("worktree ")


def worktree_dir_for(worktree_name):
    # `git worktree list` prints forward slashes on Windows too
    return f"{get_repo_root()}/.worktree/{worktree_name}"


def resolve_worktree_dir(worktree_name):
    """Return the path of a worktree registered under .worktree/, or fail."""
    if not worktree_name or "/" in worktree_name or worktree_name in (".", ".."):
        fail(f"Error: Invalid worktree name: '{worktree_name}'")

    worktree_dir = worktree_dir_for(worktree_name)
    lines = worktree_list().splitlines()
    if f"worktree {worktree_dir}" not in lines:
        fail(f"Error: No such worktree: {worktree_name} (see -l/--list)")
    return worktree_dir


def list_worktrees():
    """Return (worktree_name, branch, worktree_path) for each worktree under .worktree/."""
    prefix = f"{get_repo_root()}/.worktree/"
    path, branch = None, None
    result = []

    def flush():
        if path is not None and path.startswith(prefix):
            name = path[len(prefix) :]
            if "/" not in name:
                result.append((name, branch, path))

    for line in worktree_list().splitlines():
        if line.startswith("worktree "):
            path, branch = line[len("worktree ") :], "(detached)"
        elif line.startswith("branch "):
            branch = line[len("branch ") :].removeprefix("refs/heads/")
        elif not line:
            flush()
            path = None
    flush()
    return result


def check_removable(worktree_dir):
    """Fail when removing the worktree would lose work: changes, untracked files,
    or commits only its detached HEAD reaches."""
    changes = git(
        "-C",
        worktree_dir,
        "status",
        "--porcelain",
        "--ignore-submodules=none",
        "--untracked-files=normal",
    )
    if changes:
        log(f"Error: {worktree_dir} has uncommitted changes or untracked files")
        fail("Commit or discard them, or pass -f/--force to remove anyway")

    # A detached HEAD is the only ref to its commits, and it goes with the worktree
    on_branch = (
        subprocess.run(
            ["git", "-C", worktree_dir, "symbolic-ref", "-q", "HEAD"],
            check=False,
            stdout=subprocess.DEVNULL,
        ).returncode
        == 0
    )
    if not on_branch:
        unreachable = git(
            "-C",
            worktree_dir,
            "rev-list",
            "-n",
            "1",
            "HEAD",
            "--not",
            "--branches",
            "--tags",
            "--remotes",
        )
        if unreachable:
            log(f"Error: {worktree_dir} has a detached HEAD with commits on no branch")
            fail("Create a branch for them, or pass -f/--force to remove anyway")


def remove_worktree(worktree_name, force, install=True):
    """Remove the worktree, then update the main worktree and delete the branch
    if its pull request is merged. Return False when either printed a warning."""
    worktree_dir = resolve_worktree_dir(worktree_name)
    branch = next((b for _, b, p in list_worktrees() if p == worktree_dir), None)
    if not force:
        check_removable(worktree_dir)

    # git refuses a worktree with initialized submodules unless forced, even when
    # it is clean. check_removable already covers their changes.
    # -f skips the lookup as well, so that a worktree whose directory is gone can
    # still be unregistered.
    remove_args = []
    if force or os.path.isdir(
        os.path.join(
            git("-C", worktree_dir, "rev-parse", "--absolute-git-dir").strip(),
            "modules",
        )
    ):
        remove_args.append("--force")

    log(f"Removing worktree: {worktree_dir}")
    status = git_to_stderr("worktree", "remove", *remove_args, worktree_dir)
    if status != 0:
        raise Fail(status)
    updated = update_main_worktree(install)
    return delete_merged_branch(branch) and updated


def pr_head_contains(root, pr, tip):
    """Whether tip is the head of pr or behind it, as when the branch was updated
    on GitHub. Fetches the head when it is not here."""
    head = pr.get("headRefOid")
    if not head:
        return False
    if (
        subprocess.run(
            ["git", "-C", root, "cat-file", "-e", head + "^{commit}"],
            check=False,
            stderr=subprocess.DEVNULL,
        ).returncode
        != 0
        and git_to_stderr(
            "-C", root, "fetch", "-q", "origin", f"refs/pull/{pr['number']}/head"
        )
        != 0
    ):
        return False
    return (
        subprocess.run(
            ["git", "-C", root, "merge-base", "--is-ancestor", tip, head], check=False
        ).returncode
        == 0
    )


def delete_merged_branch(branch):
    """Delete the local branch when gh shows a merged pull request whose head
    contains the branch's tip. Squash merges leave the branch unmerged for git, so -D.
    Without gh, its login or such a pull request, do nothing. Return False when
    this printed a warning."""
    gh = shutil.which("gh")
    if not branch or branch == "(detached)" or gh is None:
        return True
    root = get_repo_root()
    try:
        proc = subprocess.run(
            [
                gh,
                "pr",
                "list",
                "--state",
                "merged",
                "--head",
                branch,
                "--json",
                "number,headRefOid",
            ],
            check=False,
            cwd=root,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
        prs = json.loads(proc.stdout) if proc.returncode == 0 else []
    except (OSError, ValueError):
        return True
    tip = git(
        "-C", root, "rev-parse", "--verify", "-q", f"refs/heads/{branch}", check=False
    ).strip()
    if not prs or not tip:
        return True
    merged = next((pr for pr in prs if pr.get("headRefOid") == tip), None) or next(
        (pr for pr in prs if pr_head_contains(root, pr, tip)), None
    )
    if merged is None:
        log(
            f"Keeping branch {branch}: merged PR #{prs[0]['number']} does not contain its tip"
        )
        return True
    log(f"Deleting branch {branch}: PR #{merged['number']} is merged")
    if git_to_stderr("-C", root, "branch", "-D", branch) != 0:
        log(f"Warning: could not delete branch {branch}")
        return False
    return True


def operation_in_progress(root):
    """Return the name of a rebase, merge or similar in progress in root, or None."""
    markers = {
        "rebase-merge": "rebase",
        "rebase-apply": "rebase or am",
        "MERGE_HEAD": "merge",
        "CHERRY_PICK_HEAD": "cherry-pick",
        "REVERT_HEAD": "revert",
        "BISECT_LOG": "bisect",
    }
    for marker, name in markers.items():
        path = git("-C", root, "rev-parse", "--git-path", marker, check=False).strip()
        if path and os.path.exists(os.path.join(root, path)):
            return name
    return None


def update_main_worktree(install=True):
    """Fetch in the main worktree and fast-forward its detached HEAD to
    origin/HEAD. Return False when this printed a warning."""
    root = get_repo_root()
    log(f"Updating the main worktree: {root}")
    if git_to_stderr("-C", root, "fetch", "--prune") != 0:
        log("Warning: git fetch failed; the main worktree was not updated")
        return False

    def skip(reason):
        log(f"Warning: the main worktree was not moved to origin/HEAD: {reason}")
        return False

    if (
        subprocess.run(
            ["git", "-C", root, "symbolic-ref", "-q", "HEAD"],
            check=False,
            stdout=subprocess.DEVNULL,
        ).returncode
        == 0
    ):
        # Not a problem to report: repositories worked on in place keep their branch
        log("The main worktree has a branch checked out; it was not moved")
        return True
    if git("-C", root, "status", "--porcelain", "--untracked-files=no", check=False):
        return skip("it has changes to tracked files")
    operation = operation_in_progress(root)
    if operation:
        return skip(f"a {operation} is in progress")
    target = git(
        "-C", root, "rev-parse", "--verify", "-q", "origin/HEAD^{commit}", check=False
    ).strip()
    if not target:
        return skip("origin/HEAD is not set (git remote set-head origin -a)")
    head = git("-C", root, "rev-parse", "HEAD", check=False).strip()
    if head == target:
        log("The main worktree is already at origin/HEAD")
        return True
    if (
        subprocess.run(
            ["git", "-C", root, "merge-base", "--is-ancestor", head, target],
            check=False,
        ).returncode
        != 0
    ):
        return skip("origin/HEAD is not ahead of its HEAD")

    lock_files = [lock for lock, _ in INSTALL_COMMANDS]
    changed = git(
        "-C", root, "diff", "--name-only", head, target, "--", *lock_files, check=False
    ).split()
    if git_to_stderr("-C", root, "switch", "--detach", target) != 0:
        return skip("git switch failed")
    ok = init_submodules(root)
    if changed and install:
        ok = install_dependencies(root, changed) and ok
    return ok


def create_symlinks(worktree_dir):
    original_repo = get_repo_root()

    for target_name in SYMLINK_TARGETS:
        source_path = f"{original_repo}/{target_name}"
        target_link = f"{worktree_dir}/{target_name}"

        if os.path.exists(source_path) and not os.path.lexists(target_link):
            parent_dir = os.path.dirname(target_link)
            if not os.path.isdir(parent_dir):
                log(f"Creating directory: {parent_dir}")
                os.makedirs(parent_dir)

            log(f"Creating symlink: {target_link} -> {source_path}")
            try:
                os.symlink(
                    source_path,
                    target_link,
                    target_is_directory=os.path.isdir(source_path),
                )
            except OSError as e:
                # Windows refuses symlinks without Developer Mode or admin rights
                log(f"Warning: could not create symlink: {e}")


def init_submodules(worktree_dir):
    """Blobless instead of shallow: a submodule is usually pinned to a commit
    behind the branch tip, and a shallow fetch of an unadvertised object is
    refused by some servers. Servers without partial clone support just fall
    back to a full fetch, which is slow but not broken. Return False when this
    printed a warning."""
    if not os.path.isfile(os.path.join(worktree_dir, ".gitmodules")):
        return True

    log("Initializing submodules...")
    status = git_to_stderr(
        "-C",
        worktree_dir,
        "submodule",
        "update",
        "--init",
        "--recursive",
        "--filter=blob:none",
    )
    if status != 0:
        log("Warning: submodule update failed")
        return False
    return True


def install_dependencies(worktree_dir, lock_files=None):
    """Run INSTALL_COMMANDS in the worktree, with their output on stderr; with
    lock_files, only those for them. Return False when this printed a warning."""
    if os.environ.get(NO_INSTALL_ENV):
        return True
    ok = True
    for lock_file, (command, *args) in INSTALL_COMMANDS:
        if lock_files is not None and lock_file not in lock_files:
            continue
        if not os.path.isfile(os.path.join(worktree_dir, lock_file)):
            continue
        # The full path, so that pnpm.cmd is found on Windows
        executable = shutil.which(command)
        if executable is None:
            log(f"Warning: {lock_file} found but {command} is not on PATH; skipped")
            ok = False
            continue
        log(f"Installing dependencies: {' '.join((command, *args))}")
        sys.stdout.flush()
        sys.stderr.flush()
        try:
            status = subprocess.run(
                [executable, *args],
                check=False,
                cwd=worktree_dir,
                stdin=subprocess.DEVNULL,
                stdout=sys.stderr,
            ).returncode
        except OSError as e:
            log(f"Warning: {command} failed: {e}")
            ok = False
            continue
        if status != 0:
            log(f"Warning: {command} exited with status {status}")
            ok = False
    return ok


def create_worktree(branch, start_point=None, install=True):
    """Return the worktree path. With start_point, the branch is created there
    instead of checked out."""
    worktree_name = branch.replace("/", "-")
    worktree_dir = worktree_dir_for(worktree_name)

    if os.path.isdir(worktree_dir):
        log(f"Worktree directory already exists: {worktree_dir}")
    else:
        log("Fetching...")
        if git_to_stderr("fetch") != 0:
            log("Warning: git fetch failed, continuing with local refs")

        log(f"Creating worktree: {worktree_dir}")
        if start_point:
            args = ["--no-track", "-b", branch, worktree_dir, start_point]
        else:
            args = [worktree_dir, branch]
        status = git_to_stderr("worktree", "add", *args)
        if status != 0:
            raise Fail(status)
        create_symlinks(worktree_dir)
        init_submodules(worktree_dir)
        if install:
            install_dependencies(worktree_dir)

    return worktree_dir


def resolve_branch_from_pr(pr_number):
    try:
        proc = subprocess.run(
            [
                "gh",
                "pr",
                "view",
                pr_number,
                "--json",
                "headRefName",
                "--jq",
                ".headRefName",
            ],
            check=False,
            stdout=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
    except OSError as e:
        fail(f"Error: {e}")
    branch = proc.stdout.strip()
    if proc.returncode != 0 or not branch:
        raise Fail(proc.returncode or 1)
    return branch


def resolve_new_branch_name(suffix):
    suffix = suffix or f"wip-{int(time.time())}"
    user_name = git("config", "user.name", check=False).strip()
    if not user_name:
        fail("Error: git config user.name is not set")
    return f"{user_name}/{suffix}"


def create_from_pr(pr_number, install=True):
    log(f"Fetching PR #{pr_number} info...")
    return create_worktree(resolve_branch_from_pr(pr_number), install=install)


def create_new_branch(suffix, install=True):
    """Create <user.name>/<suffix> from the remote HEAD; suffix may be empty."""
    new_branch = resolve_new_branch_name(suffix)
    base_ref = git("symbolic-ref", "refs/remotes/origin/HEAD").strip()
    return create_worktree(new_branch, base_ref, install=install)


def check_install_option(mode, install):
    """Return whether to install dependencies for mode, given --install (True),
    --no-install (False) or neither (None)."""
    if install is False and mode not in ("branch", "create", "remove", "update"):
        fail("Error: --no-install only applies to -b, -c, -r and -u")
    if install is True and mode != "pr":
        fail("Error: --install only applies to -p")
    return install if install is not None else mode != "pr"


def run(argv):
    mode = None
    target = ""
    force = False
    install = None

    for arg in argv:
        if arg in MODES:
            mode = MODES[arg]
        elif arg in ("-f", "--force"):
            force = True
        elif arg == "--no-install":
            install = False
        elif arg == "--install":
            install = True
        elif arg in ("-h", "--help"):
            print(HELP, end="")
            return
        elif arg.startswith("-"):
            log(f"Unknown option: {arg}")
            log(HELP.rstrip("\n"))
            raise Fail()
        else:
            target = arg

    if mode is None:
        log("Error: Please specify one of -b, -p, -c, -l, --resolve, --root, -r or -u")
        log(HELP.rstrip("\n"))
        raise Fail()

    if force and mode != "remove":
        fail("Error: -f/--force only applies to -r/--remove")
    install = check_install_option(mode, install)

    # -c, -l and --root may omit the target
    if not target and mode not in ("create", "list", "root", "update"):
        log(
            "Error: Please specify a branch name, PR number, worktree name or directory"
        )
        log(HELP.rstrip("\n"))
        raise Fail()

    # The repository is the one at the given directory, not the current one
    if mode == "root" and target:
        try:
            os.chdir(os.path.expanduser(target))
        except OSError as e:
            fail(f"Error: {target}: {e.strerror}")

    if (
        subprocess.run(
            ["git", "rev-parse", "--git-dir"],
            check=False,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        ).returncode
        != 0
    ):
        fail("Error: Not in a git repository")

    if mode == "branch":
        print(create_worktree(target, install=install), flush=True)
    elif mode == "pr":
        print(create_from_pr(target, install=install), flush=True)
    elif mode == "create":
        print(create_new_branch(target, install=install), flush=True)
    elif mode == "list":
        for row in list_worktrees():
            print("\t".join(row))
    elif mode == "resolve":
        print(resolve_worktree_dir(target))
    elif mode == "remove":
        remove_worktree(target, force, install)
    elif mode == "root":
        print(get_repo_root())
    elif mode == "update" and not update_main_worktree(install):
        raise Fail()


def main():
    try:
        run(sys.argv[1:])
    except Fail as e:
        sys.exit(e.status)
    except BrokenPipeError:
        sys.exit(1)


if __name__ == "__main__":
    main()
