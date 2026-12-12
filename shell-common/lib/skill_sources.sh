#!/bin/sh
# shell-common/lib/skill_sources.sh
# Enumerate the skill sources every harness composes from.
#
# SSOT for the skill-source list (issue #1652, completed by #1680 —
# #1410 F-6/Phase 4). Locally cloned marketplace repos sit side by side
# under a single root:
#
#     ${WORKSPACE_ROOT:-<default>}/<repo>/skills/<skill>/SKILL.md
#
# <default> is ~/para/project/skills/plugins once the work copy is the
# dEitY719/skills monorepo clone (#2533), else ~/para/project/skills (one clone
# per repo, the pre-monorepo layout). Both have the same depth.
#
# Every non-plugin harness links them as entry-level symlinks (Claude
# Code loads the same repos as plugins instead — claude/plugin/plugins.json —
# and does not compose them). This workspace is now the *only* source:
# #1680 deleted the dotfiles `claude/skills/` tree
# after #1410 copied all 73 skills out into 15 marketplace repos.
#
# Two consumers share these helpers so their notion of "what counts as a
# workspace skill" cannot drift apart:
#   - scripts/setup-skills-ssot.sh              (Codex / OpenCode / Gemini / agy / Hermes)
#   - shell-common/tools/custom/lib/claude_accounts_skills.sh (Claude Code accounts — only
#     to recognize and prune stale flat workspace links; plugins load the skills)
#
# No interactive guard — this file only defines functions and prints
# nothing when sourced (same posture as lib/gh_host.sh, PR #704).

# _skill_workspace_default — print the default root (no WORKSPACE_ROOT).
# The one place the two layouts are told apart (#2533 F-3).
_skill_workspace_default() {
    if [ -d "$HOME/para/project/skills/plugins" ]; then
        printf '%s\n' "$HOME/para/project/skills/plugins"
    else
        printf '%s\n' "$HOME/para/project/skills"
    fi
}

# _skill_workspace_root — print the effective workspace root, or nothing.
#
# Returns 1 without printing when the root is missing or set to a value
# too broad to be safe. The breadth guard is load-bearing: callers decide
# what they may delete by asking "does this symlink point under the
# root?", so a root of `/` or `$HOME` would make every unrelated user
# symlink look like ours.
_skill_workspace_root() {
    _sws_root="${WORKSPACE_ROOT:-$(_skill_workspace_default)}"

    # Compare resolved paths, not raw strings: with a symlinked $HOME the two
    # spellings of the same directory would otherwise slip past the guard.
    # Mirrors scripts/setup-skills-ssot.sh's _realpath_or_self handling.
    _sws_real=$(readlink -f "$_sws_root" 2>/dev/null || printf '%s' "$_sws_root")
    _sws_home=$(readlink -f "$HOME" 2>/dev/null || printf '%s' "$HOME")

    case "$_sws_root" in
        "" | "/" | "$HOME" | "$HOME/") return 1 ;;
    esac
    case "$_sws_real" in
        "" | "/" | "$_sws_home") return 1 ;;
    esac

    [ -d "$_sws_root" ] || return 1

    printf '%s\n' "${_sws_root%/}"
}

# _skill_monorepo_dir <root> — print the monorepo clone above a plugins/ root
# (#2533); rc 1 for any other root. `.git` is required so a user's own
# */plugins root never widens to its parent, and $HOME never qualifies.
_skill_monorepo_dir() {
    case "$1" in */plugins) ;; *) return 1 ;; esac
    _smd_dir="${1%/plugins}"
    case "$_smd_dir" in "" | "$HOME") return 1 ;; esac
    [ -e "$_smd_dir/.git" ] || return 1
    printf '%s\n' "$_smd_dir"
}

# _skill_find_dirs <root> — <root>/<repo>/skills/<skill> holding a SKILL.md.
# `find` rather than a shell glob: zsh aborts the enclosing function on an
# unmatched glob (`nomatch`), and "workspace exists but holds no skills yet"
# is the ordinary first-run state — the same reason functions/devops_help.sh
# reaches for find. `sort` makes the order explicit so a name collision between
# two repos resolves the same way on every run.
_skill_find_dirs() {
    find "$1" -mindepth 4 -maxdepth 4 ! -type d -name SKILL.md \
        -path "$1/*/skills/*/SKILL.md" 2>/dev/null \
        | sed 's|/SKILL\.md$||' \
        | LC_ALL=C sort
}

# _skill_workspace_dirs [root] — print one workspace skill directory per
# line (no trailing slash), in glob order.
#
# Resolves the root itself when the argument is omitted, and prints
# nothing when there is none. A repo with no `skills/` subdirectory and a
# `skills/` entry with no `SKILL.md` are both silent skips: a workspace
# holds ordinary clones, not a curated tree, so neither is an error.
_skill_workspace_dirs() {
    _swd_root="${1:-}"
    if [ -z "$_swd_root" ]; then
        # Unquoted on purpose: an assignment RHS is not word-split, and the
        # pre-commit naming check flags a locally-defined function name that
        # appears inside double quotes.
        _swd_root=$(_skill_workspace_root) || return 0
    fi

    _swd_mono=$(_skill_monorepo_dir "$_swd_root") || _swd_mono=""

    {
        _skill_find_dirs "$_swd_root"
        # Repos outside the monorepo (overlay, third-party) are cloned beside
        # plugins/ (#2533). Only nested clones count; listed after the
        # monorepo members so those keep the bare name on a collision.
        if [ -n "$_swd_mono" ]; then
            _skill_find_dirs "$_swd_mono" | while IFS= read -r _swd_dir; do
                if [ -d "${_swd_dir%/skills/*}/.git" ]; then
                    printf '%s\n' "$_swd_dir"
                fi
            done
        fi
    } | while IFS= read -r _swd_dir; do
            _swd_repo="${_swd_dir%/skills/*}"
            # A linked git worktree keeps `.git` as a regular *file*
            # pointing back at the main clone; a normal clone has a `.git`
            # directory. Worktrees are skipped: they are a transient
            # checkout of a repo that is usually already in the workspace,
            # and `<repo>-<branch>` sorts ahead of `<repo>` under LC_ALL=C
            # (`-` < `/`), so a feature worktree would silently shadow the
            # canonical clone's skills.
            [ -f "${_swd_repo}/.git" ] && continue
            printf '%s\n' "$_swd_dir"
        done
}

# _skill_under_workspace <path> [root [real_root]] — rc 0 when <path> lies
# strictly inside the workspace root, under its raw or resolved spelling.
#
# The one "is this link ours?" rule both consumers delete by (#2147):
# setup-skills-ssot.sh's skill_source_is_managed passes the root pair it
# resolved once (no fork per call); the Claude Code account lib omits them
# and gets _skill_workspace_root, so a missing / too-broad root means "not
# ours" and nothing is deleted.
_skill_under_workspace() {
    [ -n "${1:-}" ] || return 1
    _suw_root="${2:-}"
    if [ -z "$_suw_root" ]; then
        _suw_root=$(_skill_workspace_root) || return 1
    fi
    _suw_real="${3:-}"
    [ -n "$_suw_real" ] ||
        _suw_real=$(readlink -f "$_suw_root" 2>/dev/null || printf '%s' "$_suw_root")
    case "$1" in
        "$_suw_root"/* | "$_suw_real"/*) return 0 ;;
    esac
    # Monorepo root (#2533 F-4): links made before the switch point at
    # <clone>/<repo>/skills/<skill>, one level above <clone>/plugins. They
    # break on the switch and must be ours to replace.
    _suw_mono=$(_skill_monorepo_dir "$_suw_root") || return 1
    _suw_mono_real="${_suw_real%/plugins}"
    case "$_suw_mono_real" in "" | "$HOME") _suw_mono_real="$_suw_mono" ;; esac
    case "$1" in
        "$_suw_mono"/* | "$_suw_mono_real"/*) return 0 ;;
    esac
    return 1
}
