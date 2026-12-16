#!/usr/bin/env bats
# tests/bats/functions/gh_host.bats
# Coverage for shell-common/lib/gh_host.sh introduced in issue #703.
#
# T1-T4 cover `_gh_resolve_host`'s mode → host mapping (with `internal`
# being the only one that routes to GHE; everything else stays on
# `github.com` to preserve external/public/missing-file regression-zero).
#
# T5-T8 cover `_gh_parse_owner_repo_url` across both hosts and the
# common URL shapes (https://, git@host:, plus a non-github rejection).
#
# T9-T14 cover `_gh_host_from_url` (issue #1403) — the host read out of a
# remote URL rather than out of the PC's setup-mode.
#
# T15-T17 cover `_gh_match_known_host`'s boundary anchoring (PR #1404
# review) — a substring-only glob also matches near-miss hosts like
# `notgithub.com` or `github.com.evil.net`; these pin the rejection.

load '../test_helper'

setup() {
    setup_isolated_home
    # The real GHES host never appears in this public repo (#1965): every
    # GHE case runs against a fake host. It is re-exported inside each
    # command (after main.bash/main.zsh loaded) so a developer's own
    # env/internal.local.sh cannot override it mid-test.
    export DOTFILES_GHES_HOST="ghes.example.invalid"
    G='export DOTFILES_GHES_HOST=ghes.example.invalid; . "$SHELL_COMMON/lib/gh_host.sh"; '
}

teardown() {
    teardown_isolated_home
}

# ---------------------------------------------------------------------------
# T1-T4: _gh_resolve_host — mode-to-host mapping
# ---------------------------------------------------------------------------

@test "T1: _dotfiles_setup_mode=internal -> ghes.example.invalid" {
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    run_in_bash "$G"'_gh_resolve_host'
    assert_success
    assert_output "ghes.example.invalid"
}

@test "T2: _dotfiles_setup_mode=external -> github.com" {
    echo "external" > "$HOME/.dotfiles-setup-mode"
    run_in_bash "$G"'_gh_resolve_host'
    assert_success
    assert_output "github.com"
}

@test "T3: _dotfiles_setup_mode=public -> github.com" {
    echo "public" > "$HOME/.dotfiles-setup-mode"
    run_in_bash "$G"'_gh_resolve_host'
    assert_success
    assert_output "github.com"
}

@test "T4: setup-mode file missing -> github.com (fallback)" {
    # No setup-mode file in $HOME — fresh install.
    run_in_bash "$G"'_gh_resolve_host'
    assert_success
    assert_output "github.com"
}

# ---------------------------------------------------------------------------
# T5-T8: _gh_parse_owner_repo_url — URL parser
# ---------------------------------------------------------------------------

@test "T5: https github.com URL -> owner/repo" {
    run_in_bash "$G"'_gh_parse_owner_repo_url "https://github.com/dEitY719/dotfiles.git"'
    assert_success
    assert_output "dEitY719/dotfiles"
}

@test "T6: https GHE URL -> owner/repo" {
    run_in_bash "$G"'_gh_parse_owner_repo_url "https://ghes.example.invalid/owner/dotfiles.git"'
    assert_success
    assert_output "owner/dotfiles"
}

@test "T7: git@host: GHE URL -> owner/repo" {
    run_in_bash "$G"'_gh_parse_owner_repo_url "git@ghes.example.invalid:owner/dotfiles.git"'
    assert_success
    assert_output "owner/dotfiles"
}

@test "T8: non-github URL is rejected with exit 1" {
    run_in_bash "$G"'_gh_parse_owner_repo_url "https://gitlab.com/owner/repo" 2>&1'
    assert_failure
    assert_output --partial "not a github remote"
}

# ---------------------------------------------------------------------------
# Extra coverage for url shapes that the issue lists in the design doc
# ---------------------------------------------------------------------------

@test "T5b: ssh:// github.com URL -> owner/repo" {
    run_in_bash "$G"'_gh_parse_owner_repo_url "ssh://git@github.com/dEitY719/dotfiles.git"'
    assert_success
    assert_output "dEitY719/dotfiles"
}

@test "T6b: git@github.com: URL -> owner/repo" {
    run_in_bash "$G"'_gh_parse_owner_repo_url "git@github.com:dEitY719/dotfiles.git"'
    assert_success
    assert_output "dEitY719/dotfiles"
}

@test "empty URL is rejected with exit 1" {
    run_in_bash "$G"'_gh_parse_owner_repo_url "" 2>&1'
    assert_failure
    assert_output --partial "empty remote URL"
}

@test "github URL without owner/repo suffix is rejected" {
    run_in_bash "$G"'_gh_parse_owner_repo_url "https://github.com/" 2>&1'
    assert_failure
    assert_output --partial "Could not parse owner/repo"
}

# ---------------------------------------------------------------------------
# T9-T14: _gh_host_from_url — host read out of the remote URL (issue #1403)
#
# `_gh_resolve_host` answers "which host does this PC default to"; this
# function answers "which host does *this remote URL* name". They can
# legitimately disagree (internal PC: origin=GHE, upstream=github.com), so
# a skill that resolved owner/repo from a URL must take GH_HOST from the
# same URL — that pairing is what makes the #1403 wrong-host query
# impossible.
# ---------------------------------------------------------------------------

@test "T9: https github.com URL -> github.com" {
    run_in_bash "$G"'_gh_host_from_url "https://github.com/dEitY719/dotfiles.git"'
    assert_success
    assert_output "github.com"
}

@test "T10: git@ GHE URL -> ghes.example.invalid" {
    run_in_bash "$G"'_gh_host_from_url "git@ghes.example.invalid:owner/dotfiles.git"'
    assert_success
    assert_output "ghes.example.invalid"
}

@test "T11: ssh:// GHE URL -> ghes.example.invalid" {
    run_in_bash "$G"'_gh_host_from_url "ssh://git@ghes.example.invalid/owner/repo.git"'
    assert_success
    assert_output "ghes.example.invalid"
}

@test "T12: non-github URL is rejected with exit 1" {
    run_in_bash "$G"'_gh_host_from_url "https://gitlab.com/owner/repo" 2>&1'
    assert_failure
    assert_output --partial "not a github remote"
}

@test "T13: empty URL is rejected with exit 1" {
    run_in_bash "$G"'_gh_host_from_url "" 2>&1'
    assert_failure
    assert_output --partial "empty remote URL"
}

@test "T14: URL host wins over the PC setup-mode (the #1403 invariant)" {
    # internal PC (setup-mode -> GHE) working on the pull-only github.com
    # upstream: _gh_resolve_host says GHE, but the remote URL says
    # github.com and the URL is what `gh` must be pointed at.
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    run_in_bash "$G"'_gh_resolve_host; _gh_host_from_url "https://github.com/dEitY719/dotfiles.git"'
    assert_success
    assert_line --index 0 "ghes.example.invalid"
    assert_line --index 1 "github.com"
}

# ---------------------------------------------------------------------------
# T15-T17: near-miss hosts (PR #1404 review, codex/agy) — a plain
# `*github.com*` substring glob also matches these; the boundary-anchored
# `_gh_match_known_host` must reject all three.
# ---------------------------------------------------------------------------

@test "T15: notgithub.com (substring near-miss) is rejected, not misread as github.com" {
    run_in_bash "$G"'_gh_host_from_url "https://notgithub.com/owner/repo.git" 2>&1'
    assert_failure
    assert_output --partial "not a github remote"
}

@test "T16: github.com.evil.net (suffix near-miss) is rejected" {
    run_in_bash "$G"'_gh_host_from_url "https://github.com.evil.net/owner/repo.git" 2>&1'
    assert_failure
    assert_output --partial "not a github remote"
}

@test "T17: notgithub.com is also rejected by _gh_parse_owner_repo_url" {
    run_in_bash "$G"'_gh_parse_owner_repo_url "https://notgithub.com/owner/repo.git" 2>&1'
    assert_failure
    assert_output --partial "not a github remote"
}

# ---------------------------------------------------------------------------
# zsh coverage — the helper must work in both shells (POSIX compliance)
# ---------------------------------------------------------------------------

@test "zsh: _gh_resolve_host returns github.com by default" {
    run_in_zsh "$G"'_gh_resolve_host'
    assert_success
    assert_output "github.com"
}

@test "zsh: _gh_resolve_host respects internal mode" {
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    run_in_zsh "$G"'_gh_resolve_host'
    assert_success
    assert_output "ghes.example.invalid"
}

@test "zsh: _gh_parse_owner_repo_url handles GHE https" {
    run_in_zsh "$G"'_gh_parse_owner_repo_url "https://ghes.example.invalid/owner/repo.git"'
    assert_success
    assert_output "owner/repo"
}

@test "zsh: _gh_host_from_url handles GHE https" {
    run_in_zsh "$G"'_gh_host_from_url "https://ghes.example.invalid/owner/repo.git"'
    assert_success
    assert_output "ghes.example.invalid"
}

@test "zsh: _gh_host_from_url handles git@ github.com" {
    run_in_zsh "$G"'_gh_host_from_url "git@github.com:dEitY719/dotfiles.git"'
    assert_success
    assert_output "github.com"
}

# ---------------------------------------------------------------------------
# PR #704 review (gemini-code-assist, critical) — non-interactive sourcing.
# The original gh_host.sh shipped with an interactive guard that returned 0
# before defining the helpers when the file was sourced from a non-interactive
# shell without DOTFILES_FORCE_INIT. Hooks and one-shot scripts hit this and
# saw `_gh_resolve_host: command not found`. The guard was removed because
# gh_host.sh has no file-scope side effects (CLAUDE.md only mandates the
# guard for files that produce output). This test pins the contract — the
# functions MUST be defined after a bare `. gh_host.sh` in `bash -c`.
# ---------------------------------------------------------------------------

@test "non-interactive bash -c without DOTFILES_FORCE_INIT defines the helpers" {
    run bash -c "
        unset DOTFILES_FORCE_INIT
        . '${_BATS_REAL_DOTFILES_ROOT}/shell-common/lib/gh_host.sh'
        command -v _gh_resolve_host >/dev/null && echo resolve_ok
        command -v _gh_parse_owner_repo_url >/dev/null && echo parse_ok
        command -v _gh_host_from_url >/dev/null && echo host_from_url_ok
    "
    assert_success
    assert_output --partial "resolve_ok"
    assert_output --partial "parse_ok"
    assert_output --partial "host_from_url_ok"
}

# ---------------------------------------------------------------------------
# Issue #718 — disk fallback when `_dotfiles_setup_mode` function is absent.
#
# Reproduces the hook context: `claude/hooks/post-gh-pr-create.sh` sources
# only `gh_host.sh` (NOT the integrations layer that defines
# `_dotfiles_setup_mode`). Before #718 this path always returned
# `github.com`, masking `internal` PCs' GHE host and breaking the post-PR
# board-sync regex. gh_host.sh now sources util/setup_mode_read.sh from its
# own shell-common (#1810 F1), tested here with a clean `env -i` bash so neither the function nor any
# parent-shell env can leak in.
# ---------------------------------------------------------------------------

@test "#718: function present -> function result wins over disk (no regression)" {
    echo "external" > "$HOME/.dotfiles-setup-mode"
    # When _dotfiles_setup_mode is in scope and returns 'internal', the
    # function MUST win — even if the disk file disagrees. This pins
    # the "function-first" precedence.
    run bash --noprofile --norc -c "
        export HOME='$HOME'
        _dotfiles_setup_mode() { echo internal; }
        . '${_BATS_REAL_DOTFILES_ROOT}/shell-common/lib/gh_host.sh'
        _gh_resolve_host
    "
    assert_success
    assert_output "ghes.example.invalid"
}

@test "#718: function absent + setup-mode=internal on disk -> GHE (hook context)" {
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    # env -i strips the parent shell so _dotfiles_setup_mode cannot leak in.
    # PATH must be preserved or `bash`/`tr` won't resolve. The isolated $HOME
    # here has no $HOME/dotfiles, so the #1454/#1505 guard's own #724
    # diagnostic (dotfiles_root.sh unreachable) fires on stderr — swallow it
    # with `2>/dev/null` exactly as the real caller does (claude/hooks/
    # post-gh-pr-create.sh:66), so this test only asserts #718 behavior.
    run env -i "HOME=$HOME" "PATH=$PATH" "DOTFILES_GHES_HOST=ghes.example.invalid" \
        bash --noprofile --norc -c "
        . '${_BATS_REAL_DOTFILES_ROOT}/shell-common/lib/gh_host.sh' 2>/dev/null
        _gh_resolve_host
    "
    assert_success
    assert_output "ghes.example.invalid"
}

# ---------------------------------------------------------------------------
# #1965 — GHES host comes from DOTFILES_GHES_HOST, never a tracked literal.
# Hooks source gh_host.sh without env/internal.sh, so an unexported
# variable falls back to parsing (not sourcing) internal.local.sh.
# ---------------------------------------------------------------------------

@test "#1965: hook context, var unset -> host parsed from internal.local.sh" {
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    mkdir -p "$HOME/sc/env"
    printf '%s\n' '# comment' 'export DOTFILES_GHES_HOST="ghes-other.example.invalid"' \
        'echo SOURCED' > "$HOME/sc/env/internal.local.sh"
    run env -i "HOME=$HOME" "PATH=$PATH" "SHELL_COMMON=$HOME/sc" bash --noprofile --norc -c "
        . '${_BATS_REAL_DOTFILES_ROOT}/shell-common/lib/gh_host.sh' 2>/dev/null
        _gh_resolve_host
        _gh_parse_owner_repo_url 'git@ghes-other.example.invalid:o/r.git'
    "
    assert_success
    assert_line --index 0 "ghes-other.example.invalid"
    assert_line --index 1 "o/r"
    refute_output --partial "SOURCED"
}

@test "#1965: internal mode, host unknown -> stderr warning + github.com (no hard-fail)" {
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    mkdir -p "$HOME/sc"
    run env -i "HOME=$HOME" "PATH=$PATH" "SHELL_COMMON=$HOME/sc" bash --noprofile --norc -c "
        . '${_BATS_REAL_DOTFILES_ROOT}/shell-common/lib/gh_host.sh' 2>/dev/null
        _gh_resolve_host 2>'$HOME/err'
    "
    assert_success
    assert_output "github.com"
    run cat "$HOME/err"
    assert_output --partial "DOTFILES_GHES_HOST is unset"
}

@test "#1965: public mode ignores DOTFILES_GHES_HOST and stays silent" {
    echo "public" > "$HOME/.dotfiles-setup-mode"
    run env -i "HOME=$HOME" "PATH=$PATH" "DOTFILES_GHES_HOST=ghes.example.invalid" \
        bash --noprofile --norc -c "
        . '${_BATS_REAL_DOTFILES_ROOT}/shell-common/lib/gh_host.sh' 2>/dev/null
        _gh_resolve_host 2>&1
    "
    assert_success
    assert_output "github.com"
}

@test "#1965: GHE host is matched literally (dots are not wildcards)" {
    run_in_bash "$G"'_gh_host_from_url "https://ghesXexample.invalid/o/r.git" 2>&1'
    assert_failure
    assert_output --partial "not a github remote"
}

@test "#718: function absent + setup-mode file absent -> github.com" {
    rm -f "$HOME/.dotfiles-setup-mode"
    # See the #724 note in the previous test — same 2>/dev/null reasoning.
    run env -i "HOME=$HOME" "PATH=$PATH" bash --noprofile --norc -c "
        . '${_BATS_REAL_DOTFILES_ROOT}/shell-common/lib/gh_host.sh' 2>/dev/null
        _gh_resolve_host
    "
    assert_success
    assert_output "github.com"
}

# ---------------------------------------------------------------------------
# #1454 foreign-checkout guard, propagated to this file by issue #1505.
#
# Mirrors tests/bats/functions/gh_pr_review.bats — zsh is the case that
# matters: the guard reads ${BASH_SOURCE[0]}, which bash always populated but
# zsh never does, so before #1454 the zsh path self-disabled on its first
# line. The file is re-sourced explicitly rather than read off the loader's
# own pass because both loaders source with `2>/dev/null` (safe_source /
# load_category), which would swallow the very stderr under test.
# ---------------------------------------------------------------------------

@test "zsh: #1505 foreign-checkout guard warns when gh_host.sh is sourced under zsh" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not available"
    command -v git >/dev/null 2>&1 || skip "git not available"

    _setup_foreign_home_1505
    run_in_zsh "$G"'. "$SHELL_COMMON/lib/gh_host.sh"'
    assert_success
    assert_output --partial "[WARN] dotfiles: loaded from a foreign checkout"
    assert_output --partial "shell-common/lib/gh_host.sh"
}

@test "bash: #1505 foreign-checkout guard warns when gh_host.sh is sourced under bash" {
    command -v git >/dev/null 2>&1 || skip "git not available"

    _setup_foreign_home_1505
    run_in_bash "$G"'. "$SHELL_COMMON/lib/gh_host.sh"'
    assert_success
    assert_output --partial "[WARN] dotfiles: loaded from a foreign checkout"
    assert_output --partial "shell-common/lib/gh_host.sh"
}

# ---------------------------------------------------------------------------
# T18-T25: the guard predicates (Class A+B of the /correct audit) —
# `_gh_host_is_github_com` and `_gh_push_github_com_forbidden`.
#
# PR #98 shipped an exact-match push guard that missed
# `ssh://git@SSH.GitHub.com:443/...` (case + subdomain), and PR #76/#1689-era
# guards read "reader missing" as "not internal". The predicates in
# gh_host.sh are the single copy of both behaviors; T25 scans the tree so
# no second copy of the github.com glob can drift back in.
# ---------------------------------------------------------------------------

@test "T18: _gh_host_is_github_com: ssh://git@SSH.GitHub.com:443 (the PR #98 missed shape) is github.com" {
    run_in_bash "$G"'_gh_host_is_github_com "ssh://git@SSH.GitHub.com:443/test/repo.git"'
    assert_success
}

@test "T19: _gh_host_is_github_com: bare host, mixed case" {
    run_in_bash "$G"'_gh_host_is_github_com "GITHUB.COM"'
    assert_success
    run_in_bash "$G"'_gh_host_is_github_com "github.com"'
    assert_success
}

@test "T20: _gh_host_is_github_com: near-miss hosts are not github.com (#1403)" {
    run_in_bash "$G"'_gh_host_is_github_com "https://notgithub.com/owner/repo.git"'
    assert_failure
    run_in_bash "$G"'_gh_host_is_github_com "https://github.com.evil.net/owner/repo.git"'
    assert_failure
}

@test "T21: internal mode + github.com URL -> push forbidden (exit 0)" {
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    run_in_bash "$G"'_gh_push_github_com_forbidden "ssh://git@github.com/test/repo.git"'
    assert_success
}

@test "T22: external mode + github.com URL -> allowed (exit 1)" {
    echo "external" > "$HOME/.dotfiles-setup-mode"
    run_in_bash "$G"'_gh_push_github_com_forbidden "github.com"'
    assert_failure
}

@test "T23: internal mode + GHES URL -> allowed (not github.com)" {
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    run_in_bash "$G"'_gh_push_github_com_forbidden "https://ghes.example.invalid/owner/repo.git"'
    assert_failure
}

@test "T24: fail-closed — missing policy reader reads as forbidden, never allowed" {
    run_in_bash "$G"'unset -f _dotfiles_setup_mode _dotfiles_setup_mode_is _dotfiles_setup_mode_gh_host; _gh_push_github_com_forbidden github.com'
    assert_success
}

@test "T25: the github.com guard glob lives only in lib/gh_host.sh (single copy)" {
    offenders="$(git -C "$_BATS_REAL_DOTFILES_ROOT" ls-files '*.sh' |
        while IFS= read -r f; do
            grep -lE '\*github\.com|\[@\./\]github\.com' "$_BATS_REAL_DOTFILES_ROOT/$f" 2>/dev/null
        done | grep -v 'shell-common/lib/gh_host\.sh' || true)"
    [ -z "$offenders" ] || {
        echo "second copy of the github.com glob in: $offenders" >&2
        return 1
    }
    # The SSOT copy itself must still exist — guards against the predicate
    # being renamed away while the scan above passes vacuously.
    grep -q '_gh_host_is_github_com' "$_BATS_REAL_DOTFILES_ROOT/shell-common/lib/gh_host.sh"
}

@test "guard matches SCP host without user and ignores github.com in a URL path" {
    run_in_bash "$G"'_gh_host_is_github_com "github.com:owner/repo.git"'
    assert_success
    run_in_bash "$G"'_gh_host_is_github_com "https://ghes.example.com/mirrors/github.com/x.git"'
    assert_failure
    run_in_zsh "$G"'_gh_host_is_github_com "github.com:owner/repo.git"'
    assert_success
    run_in_zsh "$G"'_gh_host_is_github_com "https://ghes.example.com/mirrors/github.com/x.git"'
    assert_failure
}

# ---------------------------------------------------------------------------
# #2554: _gh_ref_url — the single manifest-reference -> URL normalizer.
# A two-component value is always owner/repo (no dot heuristic); the
# shorthand host is the caller's declaration, never the setup-mode guess.
# ---------------------------------------------------------------------------

@test "#2554: _gh_ref_url normalizes the four reference forms (bash + zsh)" {
    local sh
    for sh in run_in_bash run_in_zsh; do
        $sh "$G"'_gh_ref_url dEitY719/packaging-skills github.com'
        assert_success
        assert_output "https://github.com/dEitY719/packaging-skills.git"
        $sh "$G"'_gh_ref_url mirror.example.invalid/aiagent/r-skills github.com'
        assert_success
        assert_output "https://mirror.example.invalid/aiagent/r-skills"
        $sh "$G"'_gh_ref_url https://github.com/dev-team-404/r-skills github.com'
        assert_success
        assert_output "https://github.com/dev-team-404/r-skills"
        $sh "$G"'_gh_ref_url git@github.com:dEitY719/git-skills.git mirror.example.invalid'
        assert_success
        assert_output "https://github.com/dEitY719/git-skills.git"
    done
}

@test "#2554: _gh_ref_url uses the caller's shorthand host; my.org/repo is still a shorthand" {
    run_in_bash "$G"'_gh_ref_url o/r mirror.example.invalid'
    assert_success
    assert_output "https://mirror.example.invalid/o/r.git"
    run_in_bash "$G"'_gh_ref_url my.org/repo github.com'
    assert_success
    assert_output "https://github.com/my.org/repo.git"
    # A .git suffix is not doubled; an absolute scp path is not doubled into //.
    run_in_bash "$G"'_gh_ref_url o/r.git github.com'
    assert_output "https://github.com/o/r.git"
    run_in_bash "$G"'_gh_ref_url git@github.com:/o/r.git github.com'
    assert_output "https://github.com/o/r.git"
}

@test "#2554: _gh_ref_url prints nothing and fails on an unrecognized form or no host" {
    local ref
    for ref in single "a b/c" -x/y "o//r" /o/r o/r/ "git@:x" "git@h:/" "://x" "https://" "https://a b/c" "o/.git" ""; do
        run_in_bash "$G""_gh_ref_url '$ref' github.com"
        assert_failure
        assert_output ""
    done
    run_in_bash "$G"'_gh_ref_url o/r ""'
    assert_failure
    assert_output ""
}

@test "#2554: manifest URL composition and git@ rewrite live only in lib/gh_host.sh" {
    offenders="$(git -C "$_BATS_REAL_DOTFILES_ROOT" ls-files '*.sh' |
        while IFS= read -r f; do
            grep -lE 'https://\$\{?[A-Za-z_][A-Za-z0-9_]*\}?/\$\{?[A-Za-z_][A-Za-z0-9_]*\}?\.git|https://\$\{[A-Za-z_][A-Za-z0-9_]*%%:\*\}' \
                "$_BATS_REAL_DOTFILES_ROOT/$f" 2>/dev/null
        done | grep -v 'shell-common/lib/gh_host\.sh' || true)"
    [ -z "$offenders" ] || {
        echo "second copy of the manifest URL composition in: $offenders" >&2
        return 1
    }
    grep -q '^_gh_ref_url()' "$_BATS_REAL_DOTFILES_ROOT/shell-common/lib/gh_host.sh"
}
