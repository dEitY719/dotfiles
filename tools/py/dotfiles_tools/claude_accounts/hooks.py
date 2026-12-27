"""Hook merge for `claude-accounts sync` / `unsync` (#2525).

External installers (GSD and the like) run without CLAUDE_CONFIG_DIR and add
their hooks to ~/.claude/settings.json only. The hooks found there but not in
the dotfiles SSOT (claude/settings.json) are "external"; this module merges
them into, or removes them from, one account's settings.json. Claude Code does
not read settings.local.json in the account dir, so hooks an older sync put in
the one next to <dst> are moved to <dst> or removed with it (#2630).

Usage: python3 -E -s -m dotfiles_tools.claude_accounts.hooks <op> <src> <ssot> <dst>
           [--manifest <file>] [--match <glob>]

  plan    print how many external hooks merge would add; write nothing
  merge   add every external hook missing from <dst> .hooks
  remove  drop every external hook from <dst> .hooks (then empty groups/events)

--manifest (#2530) records the hooks merge added (manifest.py). remove then
drops only recorded hooks, and merge/plan also prune recorded hooks that left
<src>. A hook already in <dst> is never recorded: sync did not add it. A hook
the SSOT carries is never dropped from <dst>, recorded or not. Without the
manifest's "hooks" key (nothing recorded yet) remove falls back to every
external hook, in settings.local.json only: that is where a sync from before
#2530 wrote. Output becomes "<count> <pruned>".
--match keeps only hooks with a command word whose basename matches the glob
(`gsd-*` for node "/x/hooks/gsd-check.js").

A hook is identified by (event, matcher, command, else prompt or url); "" and a missing matcher
are the same. Only .hooks is touched: every other key, statusLine and
enabledPlugins included, is kept as is. <dst> is written only when it changes,
atomically through a temp file in its own directory, after a copy to
<dst>.bak-sync. A missing <src>/<ssot>/<dst> reads as {}.

Output: stdout = the count added/removed (or planned). Exit 0 answered, 2 bad
usage, unreadable JSON or a symlinked <dst> (stdout empty, reason on stderr).
"""

from __future__ import annotations

import fnmatch
import json
import os
import shlex
import shutil
import sys
import tempfile
from collections.abc import Iterator
from typing import Any

from dotfiles_tools.claude_accounts import manifest

Key = tuple[str, str, str]
Group = dict[str, Any]


def _load(path: str) -> dict[str, Any]:
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as f:
        try:
            data = json.load(f)
        except ValueError as e:
            raise ValueError(f"{path}: {e}") from e
    if not isinstance(data, dict):
        raise ValueError(f"{path}: not a JSON object")
    return data


def _hooks(settings: dict[str, Any]) -> dict[str, Any]:
    hooks = settings.get("hooks", {})
    if not isinstance(hooks, dict):
        raise ValueError("hooks is not an object")
    return hooks


def _entries(group: Group) -> list[dict[str, Any]]:
    inner = group.get("hooks", [])
    return [h for h in inner if isinstance(h, dict)] if isinstance(inner, list) else []


def _key(event: str, group: Group, hook: dict[str, Any]) -> Key:
    # prompt/agent and http hooks have no command: without their own text they
    # would all share one identity, and unsync would take the user's too.
    text = next((hook[k] for k in ("command", "prompt", "url") if hook.get(k) is not None), "")
    return (event, str(group.get("matcher") or ""), str(text))


def _walk(settings: dict[str, Any]) -> Iterator[tuple[str, Group]]:
    for event, groups in _hooks(settings).items():
        if isinstance(groups, list):
            for group in groups:
                if isinstance(group, dict):
                    yield event, group


def _keys(settings: dict[str, Any]) -> set[Key]:
    return {_key(e, g, h) for e, g in _walk(settings) for h in _entries(g)}


def external(src: dict[str, Any], ssot: dict[str, Any]) -> list[tuple[str, Group, list[dict[str, Any]]]]:
    """Groups of <src> reduced to the hooks the SSOT does not carry.

    A dotfiles hook the SSOT retired can linger in a stale <src>. It is not an
    external one: recording it would make setup keep it for good.
    """
    known = _keys(ssot)
    out = []
    for event, group in _walk(src):
        keyed = [(h, _key(event, group, h)) for h in _entries(group)]
        hooks = [h for h, k in keyed if k not in known and "/dotfiles/claude/hooks/" not in k[2]]
        if hooks:
            out.append((event, group, hooks))
    return out


def merge(dst: dict[str, Any], ext: list[tuple[str, Group, list[dict[str, Any]]]]) -> int:
    have = _keys(dst)
    hooks = _hooks(dst)
    count = 0
    for event, group, entries in ext:
        missing = [h for h in entries if _key(event, group, h) not in have]
        if missing:
            hooks.setdefault(event, []).append({**group, "hooks": missing})
            have.update(_key(event, group, h) for h in missing)
            count += len(missing)
    if count:
        dst["hooks"] = hooks
    return count


def remove(dst: dict[str, Any], drop: set[Key]) -> int:
    hooks = _hooks(dst)
    count = 0
    for event in list(hooks):
        groups = hooks[event]
        if not isinstance(groups, list):
            continue
        kept = []
        for group in groups:
            if not isinstance(group, dict) or not _entries(group):
                kept.append(group)
                continue
            inner = [h for h in _entries(group) if _key(event, group, h) not in drop]
            count += len(_entries(group)) - len(inner)
            if inner:
                kept.append({**group, "hooks": inner})
        if kept:
            hooks[event] = kept
        else:
            del hooks[event]
    if count and not hooks:
        dst.pop("hooks", None)
    return count


def _write(path: str, data: dict[str, Any]) -> None:
    if os.path.exists(path):
        shutil.copy2(path, path + ".bak-sync")
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path) or ".", prefix=".settings.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2, ensure_ascii=False)
            f.write("\n")
        if os.path.exists(path):
            shutil.copymode(path, tmp)
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise


def matches(key: Key, pattern: str | None) -> bool:
    """True when a word of the hook command has a basename matching pattern."""
    if pattern is None:
        return True
    try:
        words = shlex.split(key[2])
    except ValueError:  # unbalanced quotes: fall back to plain words
        words = [w.strip("\"'") for w in key[2].split()]
    return any(fnmatch.fnmatchcase(os.path.basename(w), pattern) for w in words if w)


def _options(rest: list[str]) -> dict[str, str] | None:
    opts: dict[str, str] = {}
    while rest:
        if len(rest) < 2 or rest[0] not in ("--manifest", "--match"):
            return None
        opts[rest[0]] = rest[1]
        rest = rest[2:]
    return opts


def main(argv: list[str]) -> int:
    opts = _options(argv[4:])
    if len(argv) < 4 or argv[0] not in ("plan", "merge", "remove") or opts is None:
        print(__doc__, file=sys.stderr)
        return 2
    op, src_path, ssot_path, dst_path = argv[:4]
    mf_path, pattern = opts.get("--manifest"), opts.get("--match")
    if os.path.islink(dst_path):
        print(f"refusing to write a symlink: {dst_path}", file=sys.stderr)
        return 2
    local_path = os.path.join(os.path.dirname(dst_path), "settings.local.json")
    try:
        ssot = _load(ssot_path)
        ssot_keys = _keys(ssot)
        ext = [
            (e, g, kept)
            for e, g, hooks in external(_load(src_path), ssot)
            if (kept := [h for h in hooks if matches(_key(e, g, h), pattern)])
        ]
        ext_keys = {_key(e, g, h) for e, g, hooks in ext for h in hooks}
        dst = _load(dst_path)
        # sync never wrote through a symlink, so a linked file holds none of its hooks.
        local = {} if os.path.islink(local_path) or not mf_path else _load(local_path)
        mf = manifest.load(mf_path) if mf_path else {}
        raw = mf.get("hooks")
        legacy = not isinstance(raw, list)
        recorded: set[Key] = set()
        if isinstance(raw, list):
            recorded = {(str(k[0]), str(k[1]), str(k[2])) for k in raw if isinstance(k, list) and len(k) == 3}
        scoped = {k for k in recorded if matches(k, pattern)}
        # Recorded for settings.local.json: the same hook in <dst> is the user's own.
        stale = scoped & _keys(local)
        pruned = 0
        if op == "remove":
            # Nothing recorded yet: the pre-#2530 source-derived set.
            dropped = ext_keys if legacy else scoped
            count = remove(dst, dropped - stale - ssot_keys) if not (legacy and mf_path) else 0
            dst_changed = count > 0
            moved = remove(local, dropped)
            count += moved
        else:
            dropped = scoped - ext_keys
            pruned = remove(dst, dropped - stale - ssot_keys)
            have = _keys(dst)
            count = merge(dst, ext)
            dst_changed = count + pruned > 0
            # Leaving settings.local.json without being added to <dst> counts too.
            pruned += len(stale & (dropped | have))
            # What this run records must leave settings.local.json too: a copy left
            # there (unrecorded, pre-#2530) would read as stale on the next run.
            added = ext_keys - have
            moved = remove(local, stale | added)
            recorded = (recorded - stale) | added
        final = recorded - dropped
        if op != "plan" and (dst_changed or moved):
            # The record is a superset of <dst> while it is written: a hook in
            # <dst> but not recorded could never be unsynced, the reverse is a no-op.
            if mf_path:
                manifest.save(mf_path, {**mf, "hooks": sorted(list(k) for k in final | (dropped - stale))})
            # settings.local.json first: a crash in between leaves a recorded hook
            # missing from <dst>, which the next merge adds again.
            if moved:
                _write(local_path, local)
            if dst_changed:
                _write(dst_path, dst)
        if op != "plan" and mf_path and (final or not legacy or count or pruned):
            manifest.save(mf_path, {**mf, "hooks": sorted(list(k) for k in final)})
    except (OSError, ValueError) as e:
        print(f"cannot read JSON: {e}", file=sys.stderr)
        return 2
    print(f"{count} {pruned}" if mf_path else count)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
