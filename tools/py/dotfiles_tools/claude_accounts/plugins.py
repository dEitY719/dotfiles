"""Skill/agent names provided by installed Claude Code plugins (#2525).

`claude-accounts sync` must not fan a ~/.claude skill out as an un-namespaced
duplicate of a plugin skill (superpowers:brainstorming vs a flat brainstorming).

Usage: python3 -E -s -m dotfiles_tools.claude_accounts.plugins <skills|agents> <plugins dir>

Prints one name per line: skills/<name>/SKILL.md (or agents/<name>.md) under
every installPath listed in <plugins dir>/installed_plugins.json. When that
file is missing or unreadable, scans <plugins dir>/cache/*/*/*/ instead. No
<plugins dir>: prints nothing. Exit 0 answered, 2 bad usage.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path


def install_paths(plugins: Path) -> list[Path] | None:
    """installPath of every installed_plugins.json record; None when unreadable."""
    try:
        data = json.loads((plugins / "installed_plugins.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    entries = data.get("plugins") if isinstance(data, dict) else None
    if not isinstance(entries, dict):
        return None
    return [
        Path(r["installPath"])
        for records in entries.values()
        if isinstance(records, list)
        for r in records
        if isinstance(r, dict) and isinstance(r.get("installPath"), str)
    ]


def names(kind: str, plugins: Path) -> set[str]:
    if not plugins.is_dir():
        return set()
    roots = install_paths(plugins)
    if roots is None:
        roots = sorted(plugins.glob("cache/*/*/*"))
    found: set[str] = set()
    for root in roots:
        if kind == "skills":
            found.update(c.name for c in (root / "skills").glob("*") if (c / "SKILL.md").is_file())
        else:
            found.update(c.name for c in (root / "agents").glob("*.md") if c.is_file())
    return found


def main(argv: list[str]) -> int:
    if len(argv) != 2 or argv[0] not in ("skills", "agents"):
        print(__doc__, file=sys.stderr)
        return 2
    for name in sorted(names(argv[0], Path(argv[1]))):
        print(name)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
