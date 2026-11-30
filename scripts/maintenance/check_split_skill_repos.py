#!/usr/bin/env python3
"""
Split-Skill-Repo Contract + Drift Checker (#1671)

Guards the two things the #1410 skill split left unverified.

F-1  Remote contract
    `tests/bats/tools/claude_plugin_scaffold.bats` compares
    `claude/plugin/marketplaces.json` and `plugins.json` against a table
    written by hand in the same file. Nothing compares them against the repos
    they name. `dEitY719/gh-resolve-skills` could rename its plugin from
    `gh-resolve` to anything, or stop existing, and the suite stays green while
    `/plugin install gh-resolve@gh-resolve-skills` fails for everyone.

F-2  Content drift
    #1410 NF-1 kept the dotfiles originals in `claude/skills/` so every split
    skill lived in two places for the whole of Phase 2-3, and a fix landing on
    one side only was invisible.

    DORMANT since #1680 (Phase 4) deleted those originals: with no local side
    left to compare against, every remote skill now reports as unpairable and
    this half finds nothing. It is left in place because the scheduled run
    gates on `--fail-on contract` (F-1 only), so a dormant F-2 cannot turn the
    workflow red. Re-pointing it at a workspace clone, or retiring it, is a
    follow-up decision, not something this checker should guess at.

Why drift is not a file diff
    The split is a re-authoring, not a copy: the `gh:pr-resolve-conflict`
    namespace becomes `gh-resolve:conflict`, the directory prefix is dropped,
    the ai-metrics footer is flattened, and a SKILL.md over the 100-line budget
    is broken out into `references/`. `gh-resolve-skills` did all four at once,
    so `diff -r` reports total disagreement on a faithful port. This checker
    compares the *union* of SKILL.md and references/ as a normalized line set —
    the procedure a skill instructs, not the files it is spread across.

Known limitation: the comparison is order-insensitive
    A skill's fingerprint is a *set* of instruction lines, so reordering its
    procedural steps produces an identical set and reports no drift (PR #1691
    review, agy FOLLOW-UP). That is not an oversight — order-insensitivity is
    exactly what makes a `references/` extraction a non-event, since a block
    moved to another file lands elsewhere in any concatenation. Catching a
    genuine step reorder needs a sequence-aware comparison that still tolerates
    relocation, which is a design change rather than a tweak to this file.
    Tracked as follow-up work; until then a reorder-only change is invisible
    here and has to be caught in review.

Why the pairing has no table (NF-2)
    Split repos are derived from the registration SSOT: an entry in
    `marketplaces.json` owned by --owner whose repo name ends in `-skills`.
    Within a repo, each remote skill is paired to its dotfiles original by
    normalized-content similarity, so a new phase adds nothing to maintain
    here. An unpairable skill is reported, never silently skipped.

Why this is not in the bats/pytest suite (NF-1)
    F-1 and F-2 both need the network; `mise run test` is offline and runs in
    parallel worktrees. The network path lives behind `RemoteSource` and is
    driven by `.github/workflows/split-skill-repo-audit.yml` on a schedule.
    `tests/integration/test_split_skill_repos.py` exercises the pure logic on
    fixtures only.

Usage:
    python3 check_split_skill_repos.py [--check contract|drift|all]
                                       [--fail-on any|contract]
                                       [--repo-root PATH] [--owner NAME]
                                       [--quiet]

What gates the run (--fail-on)
    Findings are always printed; `--fail-on` only decides which half is
    allowed to fail the process. `any` (the default) gates on everything.
    `contract` gates on F-1 alone — the scheduled workflow uses it because
    Phase 2-3 drift is expected and would otherwise pin the job red forever,
    while a broken install id is actionable the moment it appears. It is
    refused with `--check drift`, which never runs the half it gates on.
    Phase 4 retires the flag along with the drift half.

Exit codes:
    0  nothing that `--fail-on` gates on was found
    1  a gating finding: a contract violation, or drift under `--fail-on any`
    2  error (registration SSOT missing or unreadable)
"""

from __future__ import annotations

import argparse
import functools
import json
import os
import re
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Protocol


class Colors:
    RESET = "\033[0m"
    RED = "\033[31m"
    GREEN = "\033[32m"
    YELLOW = "\033[33m"


@dataclass(frozen=True)
class Target:
    """One registered split-out skills repo."""

    marketplace: str
    repo: str
    # Every `<plugin>@<marketplace>` entry `plugins.json` registers for this
    # marketplace, sorted. A tuple, not a single name: a marketplace may ship
    # several plugins, and the pre-#1691-review code keyed them into a dict by
    # marketplace, so all but the last were silently never contract-checked
    # (codex + agy found this independently). Empty when nothing installs it.
    plugins: tuple[str, ...]


def split_repo_targets(
    marketplaces: dict[str, str],
    plugins: list[str],
    owner: str,
) -> list[Target]:
    """Derive the split-out repo set from the registration SSOT (NF-2).

    A marketplace qualifies when it is owned by `owner` and its repo name ends
    in `-skills` or `-mods` (dEitY719/claudecode-mods, #2502).
    `kepano/obsidian-skills` matches the suffix but not the owner, so it is not
    one of ours; `dEitY719/dotfiles` is ours but is not a split-out repo.

    `plugins` is empty when nothing in `plugins.json` installs the marketplace —
    a registration gap worth reporting rather than skipping.
    """
    by_marketplace: dict[str, set[str]] = {}
    for entry in plugins:
        plugin, _, marketplace = entry.partition("@")
        if marketplace:
            by_marketplace.setdefault(marketplace, set()).add(plugin)

    targets = []
    for marketplace, repo in sorted(marketplaces.items()):
        repo_owner, _, repo_name = repo.partition("/")
        if repo_owner != owner or not repo_name.endswith(("-skills", "-mods")):
            continue
        targets.append(Target(marketplace, repo, tuple(sorted(by_marketplace.get(marketplace, ())))))
    return targets


def check_manifest_contract(target: Target, manifest: dict[str, Any] | None) -> list[str]:
    """F-1: does the remote actually honor `<plugin>@<marketplace>`?

    `manifest` is the remote `.claude-plugin/marketplace.json`, or None when the
    repo or that file could not be fetched — which is itself the loudest kind of
    broken contract, so it is reported rather than skipped.

    Any entry in the manifest's `plugins` array counts: a marketplace is allowed
    to ship several, and which one sits at index 0 is not part of the install id.
    Every registered plugin is checked, not just one — a sibling that matches
    must never vouch for one that does not.
    """
    if not target.plugins:
        return [
            f"{target.marketplace}: registered in marketplaces.json but no "
            f"`<plugin>@{target.marketplace}` entry in plugins.json — nothing installs it"
        ]

    if manifest is None:
        install_ids = ", ".join(f"`{plugin}@{target.marketplace}`" for plugin in target.plugins)
        return [
            f"{target.marketplace}: {target.repo} unreachable, or it has no "
            f".claude-plugin/marketplace.json — {install_ids} cannot be installed"
        ]

    if not isinstance(manifest, dict):
        # Valid JSON, wrong shape (a top-level list, say). `.get` would raise
        # AttributeError out of `run_audit`'s per-target loop and take every
        # remaining repo down with it — the same whole-audit abort the clone
        # timeout and the null `plugins` key each produced (PR #1691 round 2,
        # gh:pr-approve analysis).
        return [
            f"{target.marketplace}: {target.repo}'s .claude-plugin/marketplace.json "
            f"is not a JSON object — nothing can be installed from it"
        ]

    violations = []

    remote_marketplace = manifest.get("name")
    if remote_marketplace != target.marketplace:
        violations.append(
            f"{target.marketplace}: {target.repo} calls itself "
            f"'{remote_marketplace}' — marketplaces.json registers it as "
            f"'{target.marketplace}'"
        )

    # `or []`, not just the `.get` default: a manifest carrying an explicit
    # `"plugins": null` returns None, the default never fires, and iterating it
    # raised — aborting every remaining repo instead of reporting this one's
    # violation (PR #1691 round 2, agy BLOCKER + codex FOLLOW-UP, found
    # independently). The round-1 multi-plugin fix covered several entries
    # being dropped, not a null-valued key.
    remote_plugins = [p.get("name") for p in (manifest.get("plugins") or []) if isinstance(p, dict)]
    for plugin in target.plugins:
        if plugin not in remote_plugins:
            violations.append(
                f"{target.marketplace}: plugins.json installs "
                f"'{plugin}@{target.marketplace}' but {target.repo} ships "
                f"{remote_plugins or 'no plugins'}"
            )

    return violations


# --------------------------------------------------------------------------
# F-2 — drift detection
#
# Every regex below cancels one transformation a #1410 split legitimately
# applies. Anything a split does NOT do must survive them, or the checker
# reports nothing and F-2 is theatre.
# --------------------------------------------------------------------------

# `gh:pr-resolve-conflict` -> `gh-resolve:conflict`, and the `/`-prefixed
# forms of both. Requires a hyphen on one side so plain prose colons
# ("Usage:", "Note: see") and URLs are left alone.
_NAMESPACED = re.compile(r"/?\b[a-z][a-z0-9]*(?:-[a-z0-9]+)*:[a-z0-9]+(?:-[a-z0-9]+)*\b(?!//)")
# `/gh-pr-resolve-conflict` — the dash-form alias of the same skill.
_SLASH_DASH = re.compile(r"/[a-z][a-z0-9]*(?:-[a-z0-9]+)+\b")
# `references/rebase-flow.md` — the seam a progressive-disclosure split adds.
# The prefix is deliberately greedy: the same file is `claude/skills/
# gh-issue-implement/references/flow.md` here and `skills/implement/references/
# flow.md` there, and the differing prefix is the rename, not a content change.
_REF_PATH = re.compile(r"`?(?:[\w.@/-]*/)?references/[a-z0-9._-]+\.[a-z0-9]+`?")
# The ai-metrics footer is flattened during a split: HTML wrapper and glyphs go.
# `<summary>` is the disclosure widget's own label — part of the wrapper, not an
# instruction — so the element goes with its text, before bare tags are stripped.
_SUMMARY = re.compile(r"<summary>.*?</summary>", re.DOTALL)
_HTML_TAG = re.compile(r"</?[a-z][a-z0-9]*(?:\s[^>]*)?>")
_EMOJI = re.compile(r"[\U0001F300-\U0001FAFF←-⇿☀-➿️]")
# Markdown scaffolding that a re-layout renumbers or re-levels.
_LEADING_MARKUP = re.compile(r"^\s*(?:#{1,6}\s+|[-*+]\s+|\d+\.\s+|>\s+)+")
# A run of skill placeholders left by listing the same skill's several aliases.
_PLACEHOLDER_RUN = re.compile(r"<skill>(?:[,/·\s]+<skill>)+")
# `/devx-session-close` and `devx:session-close` are the same invocation; only
# the colon-form carries its slash into the placeholder, so level them.
_PLACEHOLDER_SLASH = re.compile(r"/+<skill>")
# dotfiles cross-links a sibling skill as `[[name]]`; a split writes it plain,
# so the wikilink brackets travel with the name they wrap.
_PLACEHOLDER_WIKILINK = re.compile(r"\[\[<skill>\]\]")
# A line that only points at an extracted reference file, with an optional
# short lead-in ("detail", "see", "full procedure"). This is exactly what a
# 100-line-cap extraction leaves behind in SKILL.md, so it is structural.
_PURE_POINTER = re.compile(r"^(?:[a-z ]{0,24}[:\-]?\s*)?<ref>[.:]?$")
# Re-wrapping is not a content change, so runs of whitespace collapse last.
_WHITESPACE = re.compile(r"\s+")

# Frontmatter keys that a split re-authors by design: the skill's own name and
# the trigger surface that names it. Everything else in the frontmatter
# (allowed-tools, metadata.model_recommendation) is contract and is compared.
_TRIGGER_KEYS = ("name", "description")


def _strip_frontmatter(text: str) -> str:
    """Drop `name:` / `description:` from a leading YAML block, keep the rest.

    Blanket-ignoring the frontmatter would hide an `allowed-tools` divergence,
    which is a real capability change; keeping the trigger surface would flag
    every split, since re-namespacing the description is the point of one.
    """
    lines = text.splitlines()
    if not lines or lines[0].strip() != "---":
        return text
    try:
        end = lines.index("---", 1)
    except ValueError:
        return text

    kept, skipping = [], False
    for line in lines[1:end]:
        if re.match(r"^\S", line):
            skipping = line.split(":", 1)[0].strip() in _TRIGGER_KEYS
        if not skipping:
            kept.append(line)
    return "\n".join(kept + lines[end + 1 :])


def name_vocabulary(*trees: dict[str, dict[str, str]]) -> frozenset[str]:
    """The bare skill names worth treating as renames, taken from the trees.

    A split rewrites skill names in prose as well as in slash commands:
    `[[gh-discussion-create]]` becomes `[[gh-issue:discussion-create]]`, and a
    `## gh-pr-resolve-ci-fail: Constraints` heading becomes
    `## gh-resolve:ci-fail: Constraints`. Only the colon-forms are structural
    enough for a regex; the bare forms need to be recognized by name.

    Single-word names are excluded on purpose. `read`, `create`, `implement`
    and `conflict` are all shipped skill names in the split repos and all
    ordinary English besides — normalizing them away would erase most of the
    prose being compared. They still normalize in their namespaced form
    (`gh-issue:read`), which is how a split actually writes them.
    """
    return frozenset(name for tree in trees for name in tree if "-" in name)


@functools.cache
def _vocabulary_pattern(vocabulary: frozenset[str]) -> re.Pattern[str] | None:
    """One alternation matching any vocabulary name, or None when there are none.

    Longest-first ordering reproduces what a per-name pass did: at a given
    position Python tries alternatives left to right, so `gh-issue-read` is
    offered before `gh-issue`. The same `(?<![\\w-])`/`(?![\\w-])` guards apply
    to the whole group, and the `<skill>` they insert can never form a new
    match (no vocabulary name contains `<` or `>`), so one pass over the line
    is equivalent to N sequential ones — and is the only form that does not
    rebuild N patterns for every line of every skill.
    """
    if not vocabulary:
        return None
    alternatives = "|".join(re.escape(name) for name in sorted(vocabulary, key=len, reverse=True))
    return re.compile(rf"(?<![\w-])(?:{alternatives})(?![\w-])")


def normalize_line(line: str, vocabulary: frozenset[str] = frozenset()) -> str:
    """Reduce one line to the instruction it carries, or "" if it carries none."""
    line = _SUMMARY.sub(" ", line)
    line = _HTML_TAG.sub(" ", line)
    line = _EMOJI.sub(" ", line)
    line = _LEADING_MARKUP.sub("", line)
    line = _REF_PATH.sub("<ref>", line)
    line = _NAMESPACED.sub("<skill>", line)
    names = _vocabulary_pattern(vocabulary)
    if names is not None:
        line = names.sub("<skill>", line)
    line = _SLASH_DASH.sub("<skill>", line)
    line = _PLACEHOLDER_SLASH.sub("<skill>", line)
    line = _PLACEHOLDER_WIKILINK.sub("<skill>", line)
    line = _PLACEHOLDER_RUN.sub("<skill>", line)
    return _WHITESPACE.sub(" ", line).strip().lower()


def is_structural(line: str) -> bool:
    """True for a normalized line that only points at an extracted reference."""
    return bool(_PURE_POINTER.match(line))


def skill_fingerprint(files: dict[str, str], vocabulary: frozenset[str] = frozenset()) -> set[str]:
    """The set of instruction lines a skill carries, across all its files.

    The union is what makes a `references/` extraction invisible: a block moved
    out of SKILL.md is still in the set, just sourced from a different file.
    """
    lines = set()
    for text in files.values():
        for raw in _strip_frontmatter(text).splitlines():
            normalized = normalize_line(raw, vocabulary)
            if normalized and not is_structural(normalized):
                lines.add(normalized)
    return lines


@dataclass
class DriftReport:
    only_local: list[str] = field(default_factory=list)
    only_remote: list[str] = field(default_factory=list)
    similarity: float = 1.0

    @property
    def content_drift(self) -> list[str]:
        return self.only_local + self.only_remote


def _similarity(local: set[str], remote: set[str], empty: float) -> float:
    """Jaccard overlap of two fingerprints, in one place so the two callers agree.

    `empty` is what two empty skills score: 1.0 when reporting drift (nothing
    differs) but 0.0 when ranking pairing candidates (nothing matched). The
    union is sized arithmetically rather than built, since only its cardinality
    is ever wanted.
    """
    shared = len(local & remote)
    union = len(local) + len(remote) - shared
    return shared / union if union else empty


def _drift_report(local: set[str], remote: set[str]) -> DriftReport:
    """Build a DriftReport from two fingerprints already in hand."""
    return DriftReport(
        only_local=sorted(local - remote),
        only_remote=sorted(remote - local),
        similarity=_similarity(local, remote, empty=1.0),
    )


def compare_skills(
    local_files: dict[str, str],
    remote_files: dict[str, str],
    vocabulary: frozenset[str] = frozenset(),
) -> DriftReport:
    """Compare two copies of one skill as procedures, not as file trees."""
    return _drift_report(
        skill_fingerprint(local_files, vocabulary),
        skill_fingerprint(remote_files, vocabulary),
    )


# A pairing needs both a floor and a lead over the runner-up. The floor keeps a
# brand-new skill from being force-matched to the least-unlike original; the
# lead keeps two sibling skills (`gh-pr-resolve-conflict` / `-outdated` share
# their preflight and push steps almost verbatim) from being coin-flipped.
PAIR_MIN_SIMILARITY = 0.35
PAIR_MIN_MARGIN = 0.05
# Below the pairing floor, this separates "an original exists and the copy
# drifted badly" from "there is no original" (Phase 4 deleted it, or the skill
# is genuinely new). Measured against the real `claude/skills/` tree: an
# unrelated skill scores 0.000-0.010 against every original, while the same
# skill heavily reworded still scores 0.106. 0.05 sits in that gap.
#
# What it does NOT separate: a skill re-authored until almost no line survives
# is, by content alone, indistinguishable from a new one — the assumption codex
# named in its round-1 review. That limit is inherent to content-based pairing,
# not to this constant.
PAIR_ORPHAN_FLOOR = 0.05


@dataclass
class Pairing:
    remote_name: str
    local_name: str | None
    similarity: float = 0.0
    note: str = ""
    report: DriftReport | None = None


def pair_skills(
    remote_skills: dict[str, dict[str, str]],
    local_skills: dict[str, dict[str, str]],
    min_similarity: float = PAIR_MIN_SIMILARITY,
    min_margin: float = PAIR_MIN_MARGIN,
) -> list[Pairing]:
    """Match each remote skill to its dotfiles original by content (NF-2).

    A split renames the skill (`gh-pr-resolve-conflict` -> `conflict`) and its
    namespace, so nothing in the name survives to key on. What does survive is
    the procedure, which is what `skill_fingerprint` measures.

    Pairing is greedy by descending confidence and each original is claimed at
    most once: two remote skills matching the same original means one of them
    is a copy nobody meant to keep, and reporting it as unpaired surfaces that
    rather than double-counting the drift.
    """
    vocabulary = name_vocabulary(local_skills, remote_skills)
    local_prints = {name: skill_fingerprint(files, vocabulary) for name, files in local_skills.items()}

    # Fingerprint each remote once and keep it: the winning pair's drift report
    # is built from these same sets rather than re-read from the raw files.
    remote_prints = {name: skill_fingerprint(files, vocabulary) for name, files in remote_skills.items()}
    ranked_by_remote: dict[str, list[tuple[float, str | None]]] = {
        remote_name: sorted(
            ((_similarity(remote_print, lp, empty=0.0), local_name) for local_name, lp in local_prints.items()),
            reverse=True,
        )
        # A repo with no dotfiles originals left to pair against ranks nothing;
        # the sentinel keeps `best_name is None` the single empty-case path.
        or [(0.0, None)]
        for remote_name, remote_print in remote_prints.items()
    }

    claimed: set[str] = set()
    pairings = []
    # Most confident first, so a contested original goes to its best claimant.
    for remote_name in sorted(ranked_by_remote, key=lambda name: ranked_by_remote[name][0][0], reverse=True):
        ranked = ranked_by_remote[remote_name]
        # The best candidate nobody has claimed yet, not simply `ranked[0]`.
        # Reporting "unpaired" the moment the top match was taken discarded a
        # perfectly good runner-up and contradicted this function's own stated
        # intent (PR #1691, agy round 1 / codex round 2).
        unclaimed = [(score, name) for score, name in ranked if name not in claimed]
        best_score, best_name = unclaimed[0] if unclaimed else (0.0, None)
        runner_up = unclaimed[1][0] if len(unclaimed) > 1 else 0.0

        note = ""
        if best_name is None or best_score < min_similarity:
            note = f"no dotfiles original above {min_similarity:.0%} similarity"
        elif best_score - runner_up < min_margin:
            note = f"ambiguous — '{best_name}' and the runner-up score within {min_margin:.0%}"

        # `best_name is None` already produced a note above; restating it here
        # is what lets a type checker see that the paired path below has a name.
        if note or best_name is None:
            pairings.append(Pairing(remote_name=remote_name, local_name=None, similarity=best_score, note=note))
            continue

        claimed.add(best_name)
        pairings.append(
            Pairing(
                remote_name=remote_name,
                local_name=best_name,
                similarity=best_score,
                report=_drift_report(local_prints[best_name], remote_prints[remote_name]),
            )
        )

    return sorted(pairings, key=lambda p: p.remote_name)


def read_skill_tree(skills_dir: Path) -> dict[str, dict[str, str]]:
    """Load `<skills_dir>/<skill>/{SKILL.md,references/*.md}` keyed by relative path.

    Used for both sides of the comparison: the dotfiles originals, and a split
    repo's `skills/` after it has been cloned. `evals/` and everything else is
    left out — a trigger-eval fixture is not part of the procedure, and its
    absence on one side is not drift.
    """
    if not skills_dir.is_dir():
        return {}

    tree: dict[str, dict[str, str]] = {}
    for skill_dir in sorted(p for p in skills_dir.iterdir() if p.is_dir()):
        skill_md = skill_dir / "SKILL.md"
        if not skill_md.is_file():
            continue
        files = {"SKILL.md": skill_md.read_text(encoding="utf-8", errors="replace")}
        for ref in sorted((skill_dir / "references").glob("*.md")):
            files[f"references/{ref.name}"] = ref.read_text(encoding="utf-8", errors="replace")
        tree[skill_dir.name] = files
    return tree


class GitCloneRemoteSource:
    """The network half of the audit — the only part `mise run test` never runs.

    A shallow clone beats walking the contents API: one request instead of one
    per file, and the clone is then read back through the same `read_skill_tree`
    the local side uses, so neither side can drift in how it is parsed.
    """

    # Per-clone ceiling. Kept well under the workflow's own `timeout-minutes`
    # so that even an all-repos-unreachable run finishes and still reaches the
    # "Publish findings to the job summary" step: a job killed by GitHub's
    # timeout skips it, and a degraded network would report nothing at all
    # (PR #1691 /simplify). A healthy shallow clone of a skills repo is ~1s.
    CLONE_TIMEOUT_SECONDS = 60

    # The git invocation, overridable so a test can point at a binary that
    # does not exist and prove the OSError path is absorbed per-repo.
    _git = ["git"]

    def __init__(self, workdir: Path, host: str = "https://github.com") -> None:
        self._workdir = workdir
        self._host = host.rstrip("/")
        self._clones: dict[str, Path | None] = {}

    def _clone(self, repo: str) -> Path | None:
        if repo not in self._clones:
            dest = self._workdir / repo.replace("/", "__")
            # A renamed or newly-private repo otherwise blocks on a credential
            # prompt until the timeout. Git has three such channels and closing
            # one leaves the other two open: `credential.helper=` disables any
            # configured helper (a GCM on the WSL box this repo targets), while
            # the two env vars cover the terminal and askpass paths.
            command = [*self._git, "-c", "credential.helper=", "clone", "--depth", "1", "--quiet"]
            no_prompt = {"GIT_TERMINAL_PROMPT": "0", "GIT_ASKPASS": "/bin/false"}
            try:
                completed = subprocess.run(
                    [*command, f"{self._host}/{repo}.git", str(dest)],
                    capture_output=True,
                    text=True,
                    timeout=self.CLONE_TIMEOUT_SECONDS,
                    env={**os.environ, **no_prompt},
                    stdin=subprocess.DEVNULL,
                )
            except (subprocess.TimeoutExpired, OSError):
                # One slow clone must not abort the others — it is this repo's
                # own "unreachable" F-1 finding (PR #1691 review, both
                # reviewers). `OSError` joined it in round 2 (gh:pr-approve
                # analysis): a missing or unexecutable `git` propagated instead
                # of being absorbed the same way, which is the identical
                # whole-audit abort by a different door.
                self._clones[repo] = None
            else:
                self._clones[repo] = dest if completed.returncode == 0 else None
        return self._clones[repo]

    def marketplace_manifest(self, repo: str) -> dict[str, Any] | None:
        clone = self._clone(repo)
        if clone is None:
            return None
        manifest = clone / ".claude-plugin" / "marketplace.json"
        if not manifest.is_file():
            return None
        try:
            parsed: dict[str, Any] = json.loads(manifest.read_text(encoding="utf-8"))
        except json.JSONDecodeError:
            return None
        return parsed

    def skill_tree(self, repo: str) -> dict[str, dict[str, str]]:
        clone = self._clone(repo)
        return read_skill_tree(clone / "skills") if clone is not None else {}


class RemoteSource(Protocol):
    """The one seam the offline suite substitutes (NF-1)."""

    def marketplace_manifest(self, repo: str) -> dict[str, Any] | None: ...

    def skill_tree(self, repo: str) -> dict[str, dict[str, str]]: ...


@dataclass
class AuditResult:
    """The findings of one audit, kept in two halves the gate can tell apart.

    The halves are separate lists rather than one list plus a count, so there
    is no hand-maintained invariant tying a counter to the list it counts.
    `findings` recomposes them for every caller that just wants the report.

    The split exists because `--fail-on contract` gates on the F-1 half alone
    (PR #1691 review, agy BLOCKER): a broken install id is always actionable,
    while drift is expected until #1410 Phase 4 retires the dotfiles originals.
    """

    contract_findings: list[str] = field(default_factory=list)
    drift_findings: list[str] = field(default_factory=list)
    notes: list[str] = field(default_factory=list)

    @property
    def findings(self) -> list[str]:
        """Everything worth printing, F-1 before F-2 — the gating half first."""
        return self.contract_findings + self.drift_findings

    def exit_code(self, fail_on: str = "any") -> int:
        """Apply a gate policy. Not stored on the result: the audit runs the
        same either way, and `fail_on` is the caller's presentation choice."""
        return 1 if (self.contract_findings if fail_on == "contract" else self.findings) else 0


def run_audit(
    targets: list[Target],
    local_skills: dict[str, dict[str, str]],
    source: RemoteSource,
    checks: str = "all",
) -> AuditResult:
    """Run F-1 and/or F-2 over every derived target.

    `source` is anything with `marketplace_manifest(repo)` and `skill_tree(repo)`
    — the seam that keeps the network out of the offline suite (NF-1).

    What fails the run is not decided here — see `AuditResult.exit_code`.
    """
    result = AuditResult()
    do_contract = checks in ("all", "contract")
    do_drift = checks in ("all", "drift")

    for target in targets:
        manifest = source.marketplace_manifest(target.repo)

        if do_contract:
            result.contract_findings.extend(check_manifest_contract(target, manifest))

        if not do_drift:
            continue

        remote_skills = source.skill_tree(target.repo)
        if not remote_skills:
            # Silent when the contract half already said the repo is
            # unreachable; a reachable repo with no skills/ is worth a note.
            if manifest is not None:
                result.notes.append(f"{target.marketplace}: no skills/ directory in {target.repo}")
            continue

        pairings = pair_skills(remote_skills, local_skills)
        # An unpaired skill is a finding only while a sibling in the same repo
        # still pairs (PR #1691 review, codex BLOCKER). Routing every unpaired
        # skill to a note made the *worst* drift the quiet kind: a skill falls
        # out of similarity range precisely because it diverged badly, and the
        # audit then exited 0 on the very thing it exists to catch. The sibling
        # test is what keeps Phase 4 quiet without a flag to remember — once
        # the originals are deleted nothing in the repo pairs, and "all
        # unpaired" reads as "the originals are gone", not as drift.
        any_paired = any(p.local_name is not None for p in pairings)

        for pairing in pairings:
            if pairing.local_name is None:
                line = f"{target.marketplace}: '{pairing.remote_name}' unpaired — {pairing.note}"
                # Two independent reasons to treat an unpaired skill as drift.
                # The sibling test alone had a hole the /simplify lane
                # reproduced (PR #1691 round 2): a repo whose skills ALL drift
                # past the floor pairs nothing, so nothing vouched for the
                # originals still existing and the audit went silent on exactly
                # the worst case. `PAIR_ORPHAN_FLOOR` closes it from the other
                # side — a skill that still recognizably overlaps some original
                # has one to have drifted from, sibling or not.
                if any_paired or pairing.similarity >= PAIR_ORPHAN_FLOOR:
                    result.drift_findings.append(
                        f"{line} (best match {pairing.similarity:.0%}); a dotfiles "
                        f"original still exists to have drifted from — treat as drift "
                        f"severe enough to break pairing"
                    )
                else:
                    result.notes.append(line)
                continue

            report = pairing.report
            if report is None or not report.content_drift:
                continue

            result.drift_findings.append(
                f"{target.marketplace}: '{pairing.remote_name}' has drifted from "
                f"claude/skills/{pairing.local_name} "
                f"({report.similarity:.0%} similar, "
                f"{len(report.only_local)} line(s) only in dotfiles, "
                f"{len(report.only_remote)} only in the split repo)"
            )
            for line in report.only_local[:5]:
                result.drift_findings.append(f"    only in dotfiles: {line}")
            for line in report.only_remote[:5]:
                result.drift_findings.append(f"    only in {target.repo}: {line}")

    return result


def load_registration(repo_root: Path) -> tuple[dict[str, str], list[str]]:
    """Read the registration SSOT: `claude/plugin/{marketplaces,plugins}.json`.

    One reader so the audit and its offline guard in
    `tests/integration/test_split_skill_repos.py` cannot end up looking at
    different files if `claude/plugin/` ever moves.
    """
    plugin_dir = repo_root / "claude" / "plugin"
    marketplaces: dict[str, str] = json.loads((plugin_dir / "marketplaces.json").read_text(encoding="utf-8"))
    plugins: list[str] = json.loads((plugin_dir / "plugins.json").read_text(encoding="utf-8"))["plugins"]
    return marketplaces, plugins


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Verify #1410 split-out skill repos against their registration (#1671).",
    )
    parser.add_argument("--check", choices=("all", "contract", "drift"), default="all")
    parser.add_argument(
        "--fail-on",
        choices=("any", "contract"),
        default="any",
        help="what the exit code gates on; findings are printed either way "
        "(contract: only F-1 install-id breakage fails — for the scheduled "
        "workflow while #1410 Phase 2-3 drift is expected)",
    )
    parser.add_argument("--repo-root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--owner", default="dEitY719")
    parser.add_argument("--quiet", action="store_true")
    args = parser.parse_args(argv)

    # `--fail-on contract` gates on the F-1 half, which `--check drift` never
    # runs — the combination can only ever exit 0. Refusing it beats shipping a
    # flag pair with a silently green cell (PR #1691 /simplify).
    if args.fail_on == "contract" and args.check == "drift":
        parser.error("--fail-on contract never fails under --check drift: the contract half does not run")

    try:
        marketplaces, plugins = load_registration(args.repo_root)
    except (OSError, json.JSONDecodeError, KeyError) as exc:
        plugin_dir = args.repo_root / "claude" / "plugin"
        print(f"{Colors.RED}[FAIL]{Colors.RESET} cannot read the registration SSOT in {plugin_dir}: {exc}")
        return 2

    targets = split_repo_targets(marketplaces, plugins, owner=args.owner)
    if not args.quiet:
        print(f"Auditing {len(targets)} split-out repo(s) owned by {args.owner} (--check {args.check})")

    local_skills = read_skill_tree(args.repo_root / "claude" / "skills")

    with tempfile.TemporaryDirectory(prefix="split-skill-audit-") as workdir:
        result = run_audit(targets, local_skills, GitCloneRemoteSource(Path(workdir)), checks=args.check)

    if not args.quiet:
        for note in result.notes:
            print(f"{Colors.YELLOW}[NOTE]{Colors.RESET} {note}")

    for finding in result.findings:
        print(finding if finding.startswith("    ") else f"{Colors.RED}[FAIL]{Colors.RESET} {finding}")

    if not result.findings and not args.quiet:
        print(f"{Colors.GREEN}[OK]{Colors.RESET} every registered split repo matches its manifest and shows no drift")

    exit_code = result.exit_code(args.fail_on)
    # Say so when findings were printed but deliberately not gated, so nobody
    # reads a green exit beside a wall of [FAIL] lines as "the gate is broken".
    if not args.quiet and exit_code == 0 and result.drift_findings and args.fail_on == "contract":
        print(
            f"{Colors.YELLOW}[NOTE]{Colors.RESET} {len(result.drift_findings)} drift line(s) reported but "
            f"not gated (--fail-on contract); only F-1 contract breakage fails this run"
        )

    return exit_code


if __name__ == "__main__":
    sys.exit(main())
