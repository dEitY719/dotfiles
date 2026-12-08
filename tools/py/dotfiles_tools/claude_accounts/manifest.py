"""Per-account manifest of what `claude-accounts sync` created (#2530).

<account dir>/.claude-accounts-sync.json holds {"links": [...], "hooks": [...]}:
links as "<kind>/<name>" paths relative to the account dir, hooks as
[event, matcher, command] keys. unsync removes only these, and sync --apply
prunes the ones whose source left ~/.claude. A missing key means the account
was synced before the manifest existed (legacy); callers fall back for it.

Usage: python3 -E -s -m dotfiles_tools.claude_accounts.manifest <op> <manifest>

  links      print the recorded links, one per line; exit 1 when unrecorded
  set-links  replace the recorded links with the lines of stdin

Exit 0 answered, 1 no links recorded, 2 bad usage or unreadable JSON.
"""

from __future__ import annotations

import json
import os
import sys
import tempfile
from typing import Any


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
            links = data.get("links")
            if not isinstance(links, list):
                return 1
            for link in links:
                print(link)
            return 0
        data["links"] = sorted({line for line in sys.stdin.read().splitlines() if line})
        save(path, data)
    except (OSError, ValueError) as e:
        print(f"cannot read manifest: {e}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
