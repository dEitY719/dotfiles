"""Per-account manifest of what `claude-accounts sync` created (#2530).

<account dir>/.claude-accounts-sync.json holds {"links": {...}, "hooks": [...]}:
links map "<skills|agents|rules>/<name>" (relative to the account dir) to the target
sync linked it to, hooks are [event, matcher, command] keys. unsync removes
only these, and sync --apply prunes the ones whose source left ~/.claude. A
missing key means nothing was recorded yet (an account synced before the
manifest existed); callers fall back for it.

Usage: python3 -E -s -m dotfiles_tools.claude_accounts.manifest <op> <manifest>

  links      print the recorded links as "<rel>\t<target>" lines; exit 1 when
             unrecorded
  set-links  replace the recorded links with the "<rel>\t<target>" lines of stdin

A <rel> outside skills/, agents/ and rules/ (a path the shell would rm) is dropped on
both read and write.

Exit 0 answered, 1 no links recorded, 2 bad usage or unreadable JSON.
"""

from __future__ import annotations

import json
import os
import re
import sys
import tempfile
from typing import Any

# One entry directly under skills/, agents/ or rules/: no "/", never "." or "..".
_REL = re.compile(r"(skills|agents|rules)/(?!\.\.?$)[^/\t\n]+")


def valid_links(raw: object) -> dict[str, str]:
    """The well-formed entries of a links record; anything else is dropped."""
    if not isinstance(raw, dict):
        return {}
    return {r: t for r, t in raw.items() if isinstance(t, str) and t and _REL.fullmatch(r)}


def load(path: str) -> dict[str, Any]:
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
    if not isinstance(data, dict):
        raise ValueError(f"{path}: not a JSON object")
    return data


def save(path: str, data: dict[str, Any]) -> None:
    """Atomic write; skipped when the content would not change."""
    if os.path.exists(path) and load(path) == data:
        return
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path) or ".", prefix=".claude-accounts-sync.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2, ensure_ascii=False)
            f.write("\n")
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise


def main(argv: list[str]) -> int:
    if len(argv) != 2 or argv[0] not in ("links", "set-links"):
        print(__doc__, file=sys.stderr)
        return 2
    op, path = argv
    try:
        data = load(path)
        if op == "links":
            if "links" not in data:
                return 1
            for rel, target in sorted(valid_links(data["links"]).items()):
                print(f"{rel}\t{target}")
            return 0
        pairs = (line.split("\t", 1) for line in sys.stdin.read().splitlines() if "\t" in line)
        data["links"] = valid_links(dict(pairs))
        save(path, data)
    except (OSError, ValueError) as e:
        print(f"cannot read manifest: {e}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
