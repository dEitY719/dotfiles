# gsd Module

Exposes the GSD ("get-shit-done") install in `~/.claude` to every Claude
account. GSD itself is installed and updated by its own npm installer; this
module only links and merges, it never runs that installer.

## Files

| File | Role |
|------|------|
| `setup.sh` | Idempotent: link `gsd-*` skills/agents into each account, merge gsd hooks into its `settings.local.json` |
| `uninstall.sh` | Remove only the links and hook entries `setup.sh` made; print GSD's own uninstall command |
| `lib.sh` | Shared bootstrap (ux_lib, `_claude_resolve_account`, `GSD_SRC`, `_gsd_hooks` JSON helper) — sourced, not run |

Tests: `tests/bats/setup/gsd_setup.bats`.

## What is shared and how

| Source in `~/.claude` | Per account (`<cdir>`) |
|------|------|
| `skills/gsd-*/` | symlink `<cdir>/skills/gsd-*` |
| `agents/gsd-*.md` | symlink `<cdir>/agents/gsd-*.md` |
| `settings.json` `.hooks` entries whose command contains `/hooks/gsd-` | merged into `<cdir>/settings.local.json` `.hooks` |
| `get-shit-done/`, `hooks/gsd-*` | nothing — referenced by absolute path |

`statusLine` is not copied: the dotfiles statusline stays in charge.

## Why

The GSD installer follows `CLAUDE_CONFIG_DIR`, which a plain terminal does not
export, so everything lands in `~/.claude` only. Install once with
`env -u CLAUDE_CONFIG_DIR npx get-shit-done-cc@latest`, then run
`./gsd/setup.sh`; re-run it after a GSD update that adds skills or agents.

## Rules

- **Manual opt-in**: not called from root `./setup.sh`.
- **Soft-fail**: every problem is a warning, exit status is always 0.
- **Never clobber**: a real file/dir or a foreign link at a target path is
  reported and left alone, by both scripts.
- **settings.local.json, not settings.json**: `claude/setup.sh` rewrites the
  per-account `settings.json` from the SSOT. Hooks are deduped by exact
  command string; the file is written atomically and backed up to
  `settings.local.json.gsd.bak` only when it changes.
- **Internal mode** (`~/.dotfiles-setup-mode` = internal): single account
  `~/.claude`, so the account steps are skipped.
- Account list comes from `_claude_resolve_account --list`; missing account
  dirs are skipped. One summary line per account.
- Not pruned: links left dangling after GSD drops a skill/agent; remove them
  with `uninstall.sh` + `setup.sh`.
