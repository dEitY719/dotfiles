#!/usr/bin/env python3
"""
Codex Skill Description Budget Checker

Reports the total length of skill description metadata across every
installed skill.
Codex truncates skill descriptions when they exceed roughly 2% of the
context window (about 5440 chars on current builds), which silently degrades
trigger accuracy. Run this to detect when the SSOT is approaching that limit.

Scope: Codex only (#1376, G-4/F-6)
    The same sources also compose into OpenCode, Gemini (incl. `agy`), and
    Hermes, but none has shown truncation — it's a Codex-specific loader
    behaviour. Not parameterized by --target until another target shows it.

Source: since #1680 skills live in marketplace repos cloned side by side
    under ${WORKSPACE_ROOT:-~/para/project/skills} (its plugins/ dir once it
    is the monorepo clone, #2533); the default scan walks
    <root>/<repo>/skills/<skill>/SKILL.md. `--skills-dir` overrides it with
    a flat <dir>/<skill>/SKILL.md layout (used by tests and one-off checks).
    The shell-side SSOT for the same rule is
    shell-common/lib/skill_sources.sh.

Usage:
    python3 check_codex_skills_budget.py [--budget N] [--top N] [--all]
                                          [--quiet] [--skills-dir PATH]
                                          [--per-skill-max N]

Exit codes:
    0  total description length is within budget AND every individual
       description is within the per-skill hard limit
    1  total description length exceeds budget, OR at least one
       description exceeds the per-skill hard limit (default 1024 — the
       skill loader will silently refuse to load skills above this cap)
    2  error (skills directory missing, parse failure)
"""

from __future__ import annotations

import argparse
import os
import re
import sys
from collections.abc import Callable
from pathlib import Path


class Colors:
    RESET = "\033[0m"
    DIM = "\033[2m"
    RED = "\033[31m"
    GREEN = "\033[32m"
    YELLOW = "\033[33m"
    BLUE = "\033[34m"


DEFAULT_BUDGET_CHARS = 5440  # observed Codex skill metadata budget
DEFAULT_PER_SKILL_HARD_LIMIT = 1024  # loader hard limit per single description
DEFAULT_TOP_N = 10
LONG_WARN = 400  # per-skill chars that strongly suggest trimming
LONG_HINT = 250  # per-skill chars that hint at being on the long side

NAME_RE = re.compile(r"^name:\s*(.+?)\s*$")
DESC_RE = re.compile(r"^description:\s*(.*)$")
KEY_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_-]*:")
FOLD_INDICATORS = {">", ">-", ">+", "|", "|-", "|+"}


def parse_skill_md(path: Path, fallback_name: str) -> tuple[str, str]:
    """Extract (name, description) from a SKILL.md frontmatter block.

    Supports single-line scalars and folded/literal block scalars
    (``>``, ``>-``, ``|``, ...). Falls back to ``fallback_name`` if no
    ``name:`` is declared in the frontmatter.
    """
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError:
        return (fallback_name, "")

    if not lines or lines[0].strip() != "---":
        return (fallback_name, "")

    name = fallback_name
    desc_parts: list[str] = []
    in_block = False

    for raw in lines[1:]:
        line = raw.rstrip("\r")
        if line.strip() == "---":
            break

        m = NAME_RE.match(line)
        if m:
            name = m.group(1).strip().strip("\"'")
            in_block = False
            continue

        m = DESC_RE.match(line)
        if m:
            value = m.group(1).strip()
            if value in FOLD_INDICATORS:
                in_block = True
                desc_parts = []
            else:
                desc_parts = [value.strip("\"'")]
                in_block = False
            continue

        if in_block:
            # A new top-level YAML key terminates the block scalar.
            if KEY_RE.match(line):
                in_block = False
                continue
            desc_parts.append(line.strip())

    text = " ".join(p for p in desc_parts if p)

    return (name, re.sub(r"\s+", " ", text).strip())


def collect_rows(skill_dirs: list[Path]) -> list[tuple[str, int, Path]]:
    rows: list[tuple[str, int, Path]] = []
    for entry in skill_dirs:
        skill_md = entry / "SKILL.md"
        if not skill_md.is_file():
            continue
        name, desc = parse_skill_md(skill_md, entry.name)
        rows.append((name, len(desc), entry))
    return rows


def flat_skill_dirs(skills_dir: Path) -> list[Path]:
    """<dir>/<skill>/SKILL.md — the `--skills-dir` layout."""
    return sorted(e for e in skills_dir.iterdir() if e.is_dir() and not e.name.startswith("."))


def default_workspace_root() -> Path:
    """~/para/project/skills/plugins when the monorepo clone is there, else
    ~/para/project/skills — mirrors _skill_workspace_default (#2533)."""
    base = Path.home() / "para/project/skills"
    return base / "plugins" if (base / "plugins").is_dir() else base


def workspace_skill_dirs(root: Path) -> list[Path]:
    """<root>/<repo>/skills/<skill>/SKILL.md — the #1680 default layout.

    A linked git worktree (`.git` is a file, not a directory) is skipped so
    a feature checkout cannot double-count its clone's skills — the same
    rule shell-common/lib/skill_sources.sh applies.
    """
    dirs: list[Path] = []
    for skill_md in sorted(root.glob("*/skills/*/SKILL.md")):
        repo = skill_md.parents[2]
        if (repo / ".git").is_file():
            continue
        dirs.append(skill_md.parent)
    # Monorepo layout (#2533): repos outside it are nested clones beside plugins/.
    mono = root.parent
    if root.name == "plugins" and mono != Path.home() and (mono / ".git").exists():
        dirs += [md.parent for md in sorted(mono.glob("*/skills/*/SKILL.md")) if (md.parents[2] / ".git").is_dir()]
    return dirs


def format_marker(length: int) -> str:
    if length >= LONG_WARN:
        return f"  {Colors.YELLOW}(>= {LONG_WARN} chars — consider trimming){Colors.RESET}"
    if length >= LONG_HINT:
        return f"  {Colors.DIM}(>= {LONG_HINT}){Colors.RESET}"
    return ""


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=("Report Codex skill description length to detect context budget overruns."),
    )
    parser.add_argument(
        "-b",
        "--budget",
        type=int,
        default=DEFAULT_BUDGET_CHARS,
        help=f"budget threshold in chars (default: {DEFAULT_BUDGET_CHARS})",
    )
    parser.add_argument(
        "-n",
        "--top",
        type=int,
        default=DEFAULT_TOP_N,
        help=f"show top N longest descriptions (default: {DEFAULT_TOP_N})",
    )
    parser.add_argument(
        "-a",
        "--all",
        action="store_true",
        help="show all skills, not just the top N longest",
    )
    parser.add_argument(
        "-q",
        "--quiet",
        action="store_true",
        help="print only the final budget verdict",
    )
    parser.add_argument(
        "--skills-dir",
        type=Path,
        default=None,
        help=(
            "flat skills directory (<dir>/<skill>/SKILL.md). Default: scan "
            "${WORKSPACE_ROOT:-~/para/project/skills[/plugins]}/<repo>/skills/"
        ),
    )
    parser.add_argument(
        "--per-skill-max",
        type=int,
        default=DEFAULT_PER_SKILL_HARD_LIMIT,
        help=(
            "hard per-skill description ceiling in chars "
            f"(default: {DEFAULT_PER_SKILL_HARD_LIMIT}). "
            "Any skill above this fails the check even if the total is under budget."
        ),
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)

    lister: Callable[[Path], list[Path]]
    if args.skills_dir is not None:
        skills_dir = args.skills_dir
        lister = flat_skill_dirs
    else:
        skills_dir = Path(os.environ.get("WORKSPACE_ROOT") or default_workspace_root())
        lister = workspace_skill_dirs

    if not skills_dir.is_dir():
        print(
            f"{Colors.RED}Error: skills source not found: {skills_dir}{Colors.RESET}",
            file=sys.stderr,
        )
        return 2

    rows = collect_rows(lister(skills_dir))
    total_chars = sum(r[1] for r in rows)
    skill_count = len(rows)
    avg = total_chars / skill_count if skill_count else 0
    over_budget = total_chars > args.budget
    over_limit = [(name, length, path) for name, length, path in rows if length > args.per_skill_max]

    if not args.quiet:
        print(f"{Colors.BLUE}=== Codex Skill Description Budget ==={Colors.RESET}")
        print(f"  Source dir:     {skills_dir}")
        print(f"  Skills:         {skill_count}")
        print(f"  Total:          {total_chars} chars  (avg {avg:.0f}/skill)")
        print(f"  Budget:         {args.budget} chars")
        print(f"  Per-skill cap:  {args.per_skill_max} chars (loader hard limit)")
        print()

        rows_sorted = sorted(rows, key=lambda r: -r[1])
        view = rows_sorted if args.all else rows_sorted[: args.top]
        header = "All skills" if args.all else (f"Top {min(args.top, len(rows_sorted))} longest")
        print(f"{Colors.BLUE}-- {header} --{Colors.RESET}")
        for name, length, _path in view:
            print(f"  {length:5d}  {name}{format_marker(length)}")

    if over_limit:
        print()
        print(
            f"{Colors.RED}! {len(over_limit)} skill(s) exceed the "
            f"per-skill description hard limit ({args.per_skill_max} chars).{Colors.RESET}"
        )
        for name, length, path in over_limit:
            print(f"{Colors.RED}    {length:5d}  {name}  ({path / 'SKILL.md'}){Colors.RESET}")
        print(
            f"{Colors.YELLOW}  The skill loader will refuse to load these skills. "
            f"Trim each description and move detail into references/help.md.{Colors.RESET}"
        )

    if over_budget:
        print()
        print(f"{Colors.RED}! Total description chars ({total_chars}) exceed budget ({args.budget}).{Colors.RESET}")
        print(
            f"{Colors.YELLOW}  Suggestion: trim long descriptions to "
            f"150-250 chars, or uninstall the marketplace plugins you "
            f"do not actually use.{Colors.RESET}"
        )

    if over_limit or over_budget:
        return 1

    if not args.quiet:
        print(f"{Colors.GREEN}OK Within budget ({total_chars}/{args.budget} chars).{Colors.RESET}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
