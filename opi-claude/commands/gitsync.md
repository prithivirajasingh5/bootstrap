Double-check that this device's repos match GitHub, and sync them now. Installed on every device (laptop and home server) by `gitsync --install` from bootstrap; the same `gitsync` also runs automatically every 2 minutes (systemd user timer), so normally there is nothing left to do.

1. Run `gitsync --verbose` (if it is not on PATH: `~/.local/bin/gitsync --verbose`; if not installed at all, say so and offer `~/claude/bootstrap/gitsync.sh --install`). It fetches every repo in `~/claude` (and `~/claude-backup`), pulls what GitHub has new, pushes local commits, clones (and git-crypt unlocks) any GitHub repo missing on this device except `claude-backup` and the names in `~/claude/.gitsync-ignore`, and leaves alone anything unsafe.
2. Also check the timer is alive: `systemctl --user is-active gitsync.timer` and the last few lines of `journalctl --user -u gitsync -n 20 --no-pager`.
3. Show the result as a short table: repo | result (in sync / pulled N / pushed N / problem). Mention uncommitted local changes, since those are the only thing gitsync cannot move to the other device.
4. For each problem (diverged branch, local edits overlapping incoming commits, fetch/pull/push failure), explain in plain words what happened and propose a fix as a numbered list, for example:
   1. `docker`: rebase 1 local commit on top of 3 GitHub commits, then push
   2. `docker`: your uncommitted edit to `.env` conflicts with GitHub's: show both diffs and ask which to keep

Do not merge, rebase, discard, stash-drop or commit anything without the user confirming by number. Never resolve a `.env` (git-crypt) conflict by picking a side without showing the user both versions first.
