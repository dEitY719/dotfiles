"""Hook merge for `claude-accounts sync` / `unsync` (#2525).

External installers (GSD and the like) run without CLAUDE_CONFIG_DIR and add
their hooks to ~/.claude/settings.json only. The hooks found there but not in
the dotfiles SSOT (claude/settings.json) are "external"; this module merges
them into, or removes them from, one account's settings.local.json.

Usage: python3 -E -s -m dotfiles_tools.claude_accounts.hooks <op> <src> <ssot> <dst>

  plan    print how many external hooks merge would add; write nothing
  merge   add every external hook missing from <dst> .hooks
  remove  drop every external hook from <dst> .hooks (then empty groups/events)

A hook is identified by (event, matcher, command); "" and a missing matcher
are the same. Only .hooks is touched: every other key, statusLine and
enabledPlugins included, is kept as is. <dst> is written only when it changes,
atomically through a temp file in its own directory, after a copy to
<dst>.bak-sync. A missing <src>/<ssot>/<dst> reads as {}.

Output: stdout = the count added/removed (or planned). Exit 0 answered, 2 bad
usage, unreadable JSON or a symlinked <dst> (stdout empty, reason on stderr).
"""

from __future__ import annotations

import json
import os
import shutil
import sys
import tempfile
from collections.abc import Iterator
from typing import Any

Key = tuple[str, str, str]
Group = dict[str, Any]


def _load(path: str) -> dict[str, Any]:
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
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
    return (event, str(group.get("matcher") or ""), str(hook.get("command", "")))


def _walk(settings: dict[str, Any]) -> Iterator[tuple[str, Group]]:
    for event, groups in _hooks(settings).items():
        if isinstance(groups, list):
            for group in groups:
                if isinstance(group, dict):
                    yield event, group


def _keys(settings: dict[str, Any]) -> set[Key]:
    return {_key(e, g, h) for e, g in _walk(settings) for h in _entries(g)}


def external(src: dict[str, Any], ssot: dict[str, Any]) -> list[tuple[str, Group, list[dict[str, Any]]]]:
    """Groups of <src> reduced to the hooks the SSOT does not carry."""
    known = _keys(ssot)
    out = []
    for event, group in _walk(src):
        hooks = [h for h in _entries(group) if _key(event, group, h) not in known]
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
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path) or ".", prefix=".settings.local.")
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


def main(argv: list[str]) -> int:
    if len(argv) != 4 or argv[0] not in ("plan", "merge", "remove"):
        print(__doc__, file=sys.stderr)
        return 2
    op, src_path, ssot_path, dst_path = argv
    if os.path.islink(dst_path):
        print(f"refusing to write a symlink: {dst_path}", file=sys.stderr)
        return 2
    try:
        ext = external(_load(src_path), _load(ssot_path))
        dst = _load(dst_path)
        if op == "remove":
            count = remove(dst, {_key(e, g, h) for e, g, hooks in ext for h in hooks})
        else:
            count = merge(dst, ext)
    except (OSError, ValueError) as e:
        print(f"cannot read JSON: {e}", file=sys.stderr)
        return 2
    if count and op != "plan":
        _write(dst_path, dst)
    print(count)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
