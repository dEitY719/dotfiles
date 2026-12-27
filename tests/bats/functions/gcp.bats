#!/usr/bin/env bats
# tests/bats/functions/gcp.bats
# Tests for issue #697 — gcp_* family unified under the 'gcp <verb>' Type 2A
# dispatcher (docs/.ssot/command-design-pattern.md §4).
#
# Behavior under test:
#   - 'gcp' is a function (dispatcher), not the bash-only integrations version.
#   - Private sub-functions _gcp_scan/_gcp_theirs/_gcp_ours/_gcp_author/_gcp_pick
#     exist and are wired through the dispatcher.
#   - Help is reachable as 'gcp', 'gcp -h', 'gcp --help', 'gcp help',
#     'gcp help <section>', 'gcp help --list', 'gcp help --all'.
#   - The deprecated forms 'gcp_scan', 'gcp-scan', 'gcp_theirs', 'gcp_ours',
#     'gcp_author' still work as aliases routing through 'gcp <verb>'.
#   - 'gcp <unknown-verb>' returns 1 with 'Run: gcp help' hint (Type 2A §6).
#   - 'gcp <committish>' is bridged to 'gcp pick' with a deprecation warning.

load '../test_helper'

# #2155: `gcp scan` is the executable tools/custom/gcp_scan.sh; its private
# helpers (tools/custom/lib/gcp_scan_*.sh) reach a test shell by sourcing it —
# the direct-exec guard keeps the scan itself from running. A test that stubs a
# helper calls _gcp_scan_run in-process: the _gcp_scan wrapper forks the script.
GCP_SCAN_SRC=". '${DOTFILES_ROOT}/shell-common/tools/custom/gcp_scan.sh'
"

setup() {
    setup_isolated_home
}

teardown() {
    teardown_isolated_home
}

# ---------------------------------------------------------------------------
# Function / alias existence
# ---------------------------------------------------------------------------

@test "bash: gcp dispatcher function exists" {
    run_in_bash 'declare -f gcp >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: _gcp_scan private function exists" {
    run_in_bash 'declare -f _gcp_scan >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: _gcp_theirs private function exists" {
    run_in_bash 'declare -f _gcp_theirs >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: _gcp_ours private function exists" {
    run_in_bash 'declare -f _gcp_ours >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: _gcp_author private function exists" {
    run_in_bash 'declare -f _gcp_author >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: _gcp_pick private function exists" {
    run_in_bash 'declare -f _gcp_pick >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: gcp_help standalone help exists" {
    run_in_bash 'declare -f gcp_help >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: gcp_scan alias maps to 'gcp scan'" {
    run_in_bash 'alias gcp_scan'
    assert_success
    assert_output --partial "gcp scan"
}

@test "bash: gcp-scan alias maps to 'gcp scan'" {
    run_in_bash 'alias gcp-scan'
    assert_success
    assert_output --partial "gcp scan"
}

@test "bash: gcp_theirs alias maps to 'gcp theirs'" {
    run_in_bash 'alias gcp_theirs'
    assert_success
    assert_output --partial "gcp theirs"
}

@test "bash: gcp_ours alias maps to 'gcp ours'" {
    run_in_bash 'alias gcp_ours'
    assert_success
    assert_output --partial "gcp ours"
}

@test "bash: gcp_author alias maps to 'gcp author'" {
    run_in_bash 'alias gcp_author'
    assert_success
    assert_output --partial "gcp author"
}

@test "bash: gcp-help alias maps to gcp_help" {
    run_in_bash 'alias gcp-help'
    assert_success
    assert_output --partial "gcp_help"
}

# ---------------------------------------------------------------------------
# Help entry points
# ---------------------------------------------------------------------------

@test "help: bare 'gcp' invocation shows help (no error)" {
    run_in_bash 'gcp'
    assert_success
    assert_output --partial "Usage: gcp help"
}

@test "help: 'gcp -h' shows help" {
    run_in_bash 'gcp -h'
    assert_success
    assert_output --partial "Usage: gcp help"
}

@test "help: 'gcp --help' shows help" {
    run_in_bash 'gcp --help'
    assert_success
    assert_output --partial "Usage: gcp help"
}

@test "help: 'gcp help' shows help" {
    run_in_bash 'gcp help'
    assert_success
    assert_output --partial "Usage: gcp help"
}

@test "help: 'gcp help scan' shows section detail" {
    run_in_bash 'gcp help scan'
    assert_success
    assert_output --partial "scan"
}

@test "help: 'gcp help --list' lists sections" {
    run_in_bash 'gcp help --list'
    assert_success
    assert_output --partial "scan"
    assert_output --partial "theirs"
    assert_output --partial "ours"
    assert_output --partial "author"
    assert_output --partial "pick"
}

@test "help: summary lists all 5 verbs" {
    run_in_bash 'gcp help'
    assert_output --partial "scan"
    assert_output --partial "theirs"
    assert_output --partial "ours"
    assert_output --partial "author"
    assert_output --partial "pick"
}

# ---------------------------------------------------------------------------
# Dispatcher behavior
# ---------------------------------------------------------------------------

@test "dispatch: unknown sub-command returns error + 'Run: gcp help' hint" {
    run_in_bash 'gcp definitely-not-a-verb'
    assert_failure
    assert_output --partial "Unknown command"
    assert_output --partial "Run: gcp help"
}

@test "dispatch: 'gcp pick' (no args) prints usage and returns 1" {
    run_in_bash 'gcp pick'
    assert_failure
    assert_output --partial "gcp pick"
}

@test "dispatch: 'gcp theirs' (no args) prints usage and returns 1" {
    run_in_bash 'gcp theirs'
    assert_failure
    assert_output --partial "gcp theirs"
}

@test "dispatch: 'gcp author' (no args) prints usage and returns 1" {
    run_in_bash 'gcp author'
    assert_failure
    assert_output --partial "gcp author"
}

# ---------------------------------------------------------------------------
# Bare-form deprecation bridge: 'gcp <committish>' -> '_gcp_pick' + warning
# ---------------------------------------------------------------------------

@test "dispatch: bare committish triggers deprecation bridge" {
    # Stub `git cherry-pick` so the deprecation warning fires inside the
    # dispatcher but the actual cherry-pick is a no-op — keeps the working
    # tree clean across test runs (no leftover CHERRY_PICK_HEAD state).
    # `git rev-parse` (used by _gcp_committish_p) must still pass through to
    # the real git so the heuristic correctly classifies HEAD as commit-ish.
    run_in_bash '
        cd "$DOTFILES_ROOT"
        git() {
            if [ "$1" = "cherry-pick" ]; then
                echo "stubbed: git cherry-pick $*" >&2
                return 1
            fi
            command git "$@"
        }
        # gcp is a PATH executable (#2195): an unexported stub never reaches it.
        export -f git
        gcp "$(command git rev-parse HEAD)"
    '
    assert_output --partial "stubbed: git cherry-pick"
    assert_output --partial "Deprecated: bare 'gcp <commit>'"
    assert_output --partial "Use: gcp pick"
}

@test "preflight: _gcp_assert_no_cherry_pick aborts when CHERRY_PICK_HEAD exists (PR #698)" {
    # Stub git so rev-parse --verify CHERRY_PICK_HEAD returns 0 (i.e. a
    # cherry-pick is in progress). The helper must emit the recovery hint
    # AND return 1 — used by _gcp_strategy_pick / _gcp_author / _gcp_pick.
    run_in_bash '
        cd "$DOTFILES_ROOT"
        git() {
            case " $* " in
                *" CHERRY_PICK_HEAD "*) return 0 ;;
            esac
            command git "$@"
        }
        _gcp_assert_no_cherry_pick
        echo "rc=$?"
    '
    assert_output --partial "Cherry-pick currently in progress"
    assert_output --partial "git cherry-pick --continue"
    assert_output --partial "git cherry-pick --abort"
    assert_output --partial "rc=1"
}

@test "preflight: _gcp_strategy_pick refuses to start when cherry-pick in progress (PR #698)" {
    run_in_bash '
        cd "$DOTFILES_ROOT"
        git() {
            case " $* " in
                *" CHERRY_PICK_HEAD "*) return 0 ;;
            esac
            command git "$@"
        }
        _gcp_strategy_pick "" abc1234
        echo "rc=$?"
    '
    assert_output --partial "Cherry-pick currently in progress"
    assert_output --partial "rc=1"
}

@test "preflight: _gcp_author refuses to start when cherry-pick in progress (PR #698)" {
    run_in_bash '
        cd "$DOTFILES_ROOT"
        git() {
            case " $* " in
                *" CHERRY_PICK_HEAD "*) return 0 ;;
            esac
            command git "$@"
        }
        _gcp_author "abc..def" someone
        echo "rc=$?"
    '
    assert_output --partial "Cherry-pick currently in progress"
    assert_output --partial "rc=1"
}

@test "preflight: _gcp_strategy_pick emits recovery hint on conflict (PR #698)" {
    # Stub git so cherry-pick returns 1 (conflict). rev-parse must still
    # pass through (the helper uses it for the pre-flight check, which
    # should NOT trip for the stubbed CHERRY_PICK_HEAD case).
    run_in_bash '
        cd "$DOTFILES_ROOT"
        git() {
            case "$1" in
                cherry-pick) return 1 ;;
                rev-parse)
                    case " $* " in
                        *" CHERRY_PICK_HEAD "*) return 1 ;;
                    esac
                    command git "$@" ;;
                *) command git "$@" ;;
            esac
        }
        _gcp_pick abc1234
        echo "rc=$?"
    '
    assert_output --partial "Cherry-pick failed"
    assert_output --partial "Resolve with: git cherry-pick --continue"
    assert_output --partial "rc=1"
}

@test "dispatch: non-committish unknown arg does NOT bridge to pick" {
    run_in_bash 'cd "$DOTFILES_ROOT" && gcp not-a-real-commit-or-verb'
    assert_failure
    assert_output --partial "Unknown command"
    refute_output --partial "Deprecated:"
}

# ---------------------------------------------------------------------------
# Loader sanity: tools/integrations/git.sh no longer defines gcp
# (would shadow the dispatcher since integrations/ loads after functions/)
# ---------------------------------------------------------------------------

@test "loader: 'gcp' resolves to the dispatcher in shell-common/functions/gcp.sh" {
    run_in_bash 'declare -f gcp | head -1'
    assert_success
    assert_output --partial "gcp"
}

@test "loader: tools/integrations/git.sh no longer declares the gcp family" {
    run grep -E '^(gcp|gcp_theirs|gcp_ours|gcp_author|_git_cherry_pick) *\(\)' \
        "${DOTFILES_ROOT}/shell-common/tools/integrations/git.sh"
    assert_failure
}

# ---------------------------------------------------------------------------
# Issue #700 regression — OMZ alias shadowing (mirrors #692 pattern in
# tests/bats/functions/git_worktree_alias_shadow.bats).
#
# Without `unalias gcp` at the top of gcp.sh, OMZ git plugin's
# `alias gcp='git cherry-pick'` is still active when zsh/main.zsh sources
# gcp.sh — zsh expands aliases at parse time, turning `gcp() {` into
# `git cherry-pick () {` and producing a parse error. The dispatcher is
# never defined and bare `gcp` silently degrades to the OMZ alias.
#
# These tests pre-declare the conflicting alias, source dotfiles' zsh
# loader, then assert (a) `whence -w gcp` reports a function (existence)
# and (b) `eval 'gcp -h'` invokes the dispatcher rather than the
# shadowed `git cherry-pick` (dispatch). `eval` in (b) is load-bearing —
# in `zsh -fc "..."` the whole script string is parsed before runtime
# `alias` commands take effect, so a plain `gcp -h` is never
# alias-expanded (false positive). `eval` forces a runtime re-parse at
# the point where the alias *is* registered, exactly mirroring #692
# (PR #693 review).
# ---------------------------------------------------------------------------

@test "alias-shadow: pre-existing 'alias gcp=git cherry-pick' removed when dotfiles loads (zsh) (#700)" {
    run zsh -f -c "
        export DOTFILES_ROOT='${DOTFILES_ROOT}'
        export SHELL_COMMON='${SHELL_COMMON}'
        export DOTFILES_FORCE_INIT=1
        export DOTFILES_TEST_MODE=1
        export DOTFILES_ROOT_NO_CANONICALIZE=1
        export HOME='${HOME}'
        export ZDOTDIR='${HOME}'
        export TERM=dumb
        alias gcp='git cherry-pick'
        source '${DOTFILES_ROOT}/zsh/main.zsh'
        whence -w gcp
    "
    assert_success
    assert_output --partial "gcp: function"
    refute_output --partial "gcp: alias"
}

# ---------------------------------------------------------------------------
# Issue #811 / #1136 — Stage-1 subject matching is a CANDIDATE filter only; a
# skip is confirmed by patch-id (content), never by subject alone.
#
# Fixture commit tree (author = all, so author filter is a no-op):
#   main:   C0 "init"  ->  M1 "shared dup subject"
#   source: C0 "init"  ->  S1 "feat one" -> S2 "shared dup subject" -> S3 "feat three"
# S2 shares M1's subject but carries a DIFFERENT patch (dupsrc/f2.txt vs
# dupbase/onbase.txt), so `git cherry` lists it as missing. Under #811 this was
# wrongly skipped as a "duplicate subject"; issue #1136 proved that silently
# dropped S2's content (data loss). With the patch-id gate S2 is a genuinely new
# commit — final_selected_list = {S1,S2,S3} and all three are applied.
# ---------------------------------------------------------------------------

_gcp811_make_repo() {
    # Emits shell that builds the dup fixture in a fresh temp repo and cds in.
    cat <<'FIXTURE'
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        echo init > a.txt && git add a.txt && git commit -qm "init"
        git checkout -q -b source
        echo one > f1.txt && git add f1.txt && git commit -qm "feat one"
        echo dupsrc > f2.txt && git add f2.txt && git commit -qm "shared dup subject"
        echo three > f3.txt && git add f3.txt && git commit -qm "feat three"
        git checkout -q main
        echo dupbase > onbase.txt && git add onbase.txt && git commit -qm "shared dup subject"
FIXTURE
}

@test "scan #1136: same-subject different-content commit is NOT skipped as a dup" {
    run_in_bash "
        $(_gcp811_make_repo)
        printf 'y\n' | _gcp_scan main source
    "
    assert_success
    # #1136: subject alone must not confirm a skip — S2 carries a distinct patch
    # so it is a real commit, never reported as a "duplicate subject".
    refute_output --partial "(duplicate subject)"
    # All three source commits are applied; nothing skipped as a dup.
    assert_output --partial "3 applied, 0 skipped (dup), 0 deferred (conflict)"
    refute_output --partial "CONFLICT"
}

@test "scan #1136: same-subject different-content commit's payload IS applied" {
    run_in_bash "
        $(_gcp811_make_repo)
        printf 'y\n' | _gcp_scan main source >/dev/null 2>&1
        git cat-file -e HEAD:f1.txt && echo HAS_F1
        git cat-file -e HEAD:f3.txt && echo HAS_F3
        # The same-subject commit (f2.txt) must NOT be dropped -> present on main.
        git cat-file -e HEAD:f2.txt 2>/dev/null && echo HAS_F2 || echo NO_F2
    "
    assert_success
    assert_output --partial "HAS_F1"
    assert_output --partial "HAS_F3"
    assert_output --partial "HAS_F2"
}

# ---------------------------------------------------------------------------
# Issue #1136 — 1:many subject collision. Two DISTINCT source commits share the
# same subject as a single base commit ("sync manifest"). The old subject-only
# match bound both to that one base SHA and silently skipped both, dropping
# their (different) content. With the patch-id gate neither is a dup and both
# are applied.
#   main:   C0 "init" -> M1 "sync manifest" (onbase.txt)
#   source: C0 "init" -> S1 "sync manifest" (fa.txt) -> S2 "sync manifest" (fb.txt)
# ---------------------------------------------------------------------------
@test "scan #1136: two distinct commits sharing one base subject are both applied" {
    run_in_bash '
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        echo init > a.txt && git add a.txt && git commit -qm "init"
        git checkout -q -b source
        echo a > fa.txt && git add fa.txt && git commit -qm "sync manifest"
        echo b > fb.txt && git add fb.txt && git commit -qm "sync manifest"
        git checkout -q main
        echo x > onbase.txt && git add onbase.txt && git commit -qm "sync manifest"
        printf "y\n" | _gcp_scan main source
        git cat-file -e HEAD:fa.txt && echo HAS_FA
        git cat-file -e HEAD:fb.txt && echo HAS_FB
    '
    assert_success
    refute_output --partial "(duplicate subject)"
    assert_output --partial "2 applied, 0 skipped (dup), 0 deferred (conflict)"
    assert_output --partial "HAS_FA"
    assert_output --partial "HAS_FB"
}

@test "scan #811/#913: no-dup path applies every commit (individual iteration)" {
    # The contiguous range shortcut was removed in #913 — commits are always
    # iterated individually so the no-op pre-flight can never be bypassed.
    run_in_bash '
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        echo init > a.txt && git add a.txt && git commit -qm "init"
        git checkout -q -b source
        echo one > f1.txt && git add f1.txt && git commit -qm "feat one"
        echo two > f2.txt && git add f2.txt && git commit -qm "feat two"
        git checkout -q main
        printf "y\n" | _gcp_scan main source
        git cat-file -e HEAD:f1.txt && echo HAS_F1
        git cat-file -e HEAD:f2.txt && echo HAS_F2
    '
    assert_success
    assert_output --partial "2 applied, 0 skipped (dup), 0 deferred (conflict)"
    assert_output --partial "HAS_F1"
    assert_output --partial "HAS_F2"
    refute_output --partial "no-op pre-flight"
}

# ---------------------------------------------------------------------------
# Issue #913 — merge-probe no-op pre-flight (supersedes #903/#907/#908/#910).
# `_gcp_scan_preflight_is_noop` runs `git cherry-pick -n` on a candidate and
# decides, from git's own merge result, whether the commit would add anything
# to HEAD. A clean apply with empty staged diff, or a conflict that resolves
# to HEAD with empty staged diff, is a no-op (skip). Anything leaving a
# non-empty staged diff is real work (keep). It absorbs the cases the earlier
# subject-based / file-compare / reverse-patch heuristics each missed, because
# it reuses the very engine the real cherry-pick would use. Reuses the #903
# bare-repo emitter `_gcp903_make_repo` for the shared git-init preamble.
# ---------------------------------------------------------------------------

_gcp903_make_repo() {
    # Emits shell that builds a fresh temp repo (main @ a.txt=v1) and cds in,
    # with EXIT cleanup. Mirrors _gcp811_make_repo; shared by the #903 unit
    # tests below so the mktemp/trap/git-init boilerplate lives in one place.
    cat <<'FIXTURE'
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        echo v1 > a.txt && git add a.txt && git commit -qm "init"
FIXTURE
}

@test "bash: _gcp_scan_preflight_is_noop private function exists" {
    run_in_bash "$GCP_SCAN_SRC"'declare -f _gcp_scan_preflight_is_noop >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "preflight #913: empty commit (no file changes) -> no-op (0)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        git checkout -q -b side
        git commit -q --allow-empty -m empty
        empty_sha=\$(git rev-parse HEAD)
        git checkout -q main
        _gcp_scan_preflight_is_noop \"\$empty_sha\"
        echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=0"
}

@test "preflight #913: content already in HEAD via another path -> no-op (0)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        git checkout -q -b side
        echo v2 > a.txt && git add a.txt && git commit -qm 'side: bump to v2'
        side_sha=\$(git rev-parse HEAD)
        git checkout -q main
        # HEAD reaches the SAME content for a.txt via a different commit.
        echo v2 > a.txt && git add a.txt && git commit -qm 'main: bump to v2 (other path)'
        _gcp_scan_preflight_is_noop \"\$side_sha\"
        echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=0"
}

@test "preflight #913: commit bringing a genuinely new file -> real work (1)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        git checkout -q -b side
        echo only-on-side > b.txt && echo shared > c.txt && git add b.txt c.txt && git commit -qm 'side: add b and c'
        side_sha=\$(git rev-parse HEAD)
        git checkout -q main
        # HEAD matches c.txt but never gets b.txt -> real work remains.
        echo shared > c.txt && git add c.txt && git commit -qm 'main: add c only'
        _gcp_scan_preflight_is_noop \"\$side_sha\"
        echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=1"
}

@test "preflight #913: probe is non-destructive — dirty working tree survives" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        git checkout -q -b side
        echo v2 > a.txt && git add a.txt && git commit -qm 'side: bump to v2'
        side_sha=\$(git rev-parse HEAD)
        git checkout -q main
        echo v2 > a.txt && git add a.txt && git commit -qm 'main: bump to v2 (other path)'
        orig=\$(git rev-parse HEAD)
        # Uncommitted edits (tracked + untracked) MUST survive the probe.
        echo localedit >> a.txt
        echo scratch > untracked.txt
        _gcp_scan_preflight_is_noop \"\$side_sha\"; echo \"rc=\$?\"
        grep -q localedit a.txt && echo EDIT_KEPT || echo EDIT_LOST
        [ -f untracked.txt ] && echo UNTRACKED_KEPT || echo UNTRACKED_LOST
        [ \"\$(git rev-parse HEAD)\" = \"\$orig\" ] && echo HEAD_SAME || echo HEAD_MOVED
        git rev-parse -q --verify CHERRY_PICK_HEAD >/dev/null 2>&1 && echo PICK_ACTIVE || echo PICK_CLEAR
    "
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "EDIT_KEPT"
    assert_output --partial "UNTRACKED_KEPT"
    assert_output --partial "HEAD_SAME"
    assert_output --partial "PICK_CLEAR"
}

@test "preflight #913/#916: fatal cherry-pick error (bad SHA) is NOT a no-op (1)" {
    # PR #916 review: a fatal `cherry-pick -n` error (invalid object, lock)
    # leaves an empty conflict list on a clean index — it must NOT be mistaken
    # for an absorbed commit and silently skipped.
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        _gcp_scan_preflight_is_noop deadbeefdeadbeefdeadbeefdeadbeefdeadbeef
        echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=1"
}

@test "preflight #913/#916: untracked-only dirty tree does not break the no-op verdict" {
    # PR #916 review: `git add -A` used to stage untracked files (which the
    # initial `git diff` dirty-check never stashed), wrongly flipping a real
    # no-op to rc=1. The untracked file must survive AND the verdict stay 0.
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        git checkout -q -b side
        echo v2 > a.txt && git add a.txt && git commit -qm 'side: bump to v2'
        side_sha=\$(git rev-parse HEAD)
        git checkout -q main
        echo v2 > a.txt && git add a.txt && git commit -qm 'main: bump to v2 (other path)'
        # Only an untracked file is dirty — git diff does not see it, so it is
        # never stashed; the probe must still report the commit as a no-op.
        echo scratch > untracked.txt
        _gcp_scan_preflight_is_noop \"\$side_sha\"; echo \"rc=\$?\"
        [ -f untracked.txt ] && echo UNTRACKED_KEPT || echo UNTRACKED_LOST
    "
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "UNTRACKED_KEPT"
}

# ---------------------------------------------------------------------------
# Config-poisoning self-protection (issues #1016 / #1018 / #1149)
#
# A probed commit that edits the tracked `git/.gitconfig` makes `cherry-pick -n`
# write `<<<<<<<` markers into the active git config, after which EVERY
# subsequent git command — including the probe's own `git reset --hard HEAD`
# recovery — dies with `fatal: bad config line N`, leaving the markers stuck.
# #1016/#1018 defended the SYMLINK topology (~/.gitconfig -> git/.gitconfig);
# #1149 is the [include] topology (~/.gitconfig is a regular file that pulls in
# git/.gitconfig) where the old fix backed up the wrong file. Both must survive
# the probe with config intact.
# ---------------------------------------------------------------------------

_gcp1149_make_repo() {
    # Emits shell building a repo whose tracked git/.gitconfig conflicts between
    # main and a side branch, so `cherry-pick -n side` writes conflict markers
    # into git/.gitconfig. Leaves $repo + $side_sha set, cd'd into the repo on
    # main. Identity comes from GIT_* env so the (deliberately mutated) config
    # user.name never blocks commits.
    cat <<'FIXTURE'
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp1149.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        mkdir -p git
        printf '[user]\n\tname = base\n' > git/.gitconfig
        git add git/.gitconfig && git commit -qm "init: tracked gitconfig"
        git checkout -q -b side
        printf '[user]\n\tname = sidevalue\n' > git/.gitconfig
        git add git/.gitconfig && git commit -qm "side: gitconfig name=sidevalue"
        side_sha=$(git rev-parse HEAD)
        git checkout -q main
        printf '[user]\n\tname = mainvalue\n' > git/.gitconfig
        git add git/.gitconfig && git commit -qm "main: gitconfig name=mainvalue"
FIXTURE
}

@test "preflight #1149: symlink topology — probe leaves ~/.gitconfig -> git/.gitconfig uncorrupted (#1016/#1018 regression guard)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp1149_make_repo)
        rm -f \"\$HOME/.gitconfig\"
        ln -s \"\$repo/git/.gitconfig\" \"\$HOME/.gitconfig\"
        _gcp_scan_preflight_is_noop \"\$side_sha\"; echo \"rc=\$?\"
        git rev-parse HEAD >/dev/null 2>&1 && echo GIT_OK || echo GIT_BROKEN
        grep -q '<<<<<<<' git/.gitconfig && echo MARKERS || echo NO_MARKERS
        [ \"\$(git config --get user.name)\" = mainvalue ] && echo NAME_OK || echo NAME_BAD
    "
    assert_success
    assert_output --partial "GIT_OK"
    assert_output --partial "NO_MARKERS"
    assert_output --partial "NAME_OK"
}

@test "preflight #1149: [include] topology — probe leaves the tracked git/.gitconfig uncorrupted" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp1149_make_repo)
        rm -f \"\$HOME/.gitconfig\"
        printf '[include]\n\tpath = %s/git/.gitconfig\n' \"\$repo\" > \"\$HOME/.gitconfig\"
        # Sanity: the [include] is live before the probe.
        [ \"\$(git config --get user.name)\" = mainvalue ] && echo PRE_OK || echo PRE_BAD
        _gcp_scan_preflight_is_noop \"\$side_sha\"; echo \"rc=\$?\"
        git rev-parse HEAD >/dev/null 2>&1 && echo GIT_OK || echo GIT_BROKEN
        grep -q '<<<<<<<' git/.gitconfig && echo MARKERS || echo NO_MARKERS
        [ \"\$(git config --get user.name)\" = mainvalue ] && echo NAME_OK || echo NAME_BAD
    "
    assert_success
    assert_output --partial "PRE_OK"
    assert_output --partial "GIT_OK"
    assert_output --partial "NO_MARKERS"
    assert_output --partial "NAME_OK"
}

@test "scan #1213: real conflict in [include]-d git/.gitconfig reaches execution loop — surfaced, not silently skipped" {
    # The config-poisoning class (#1016/#1149) only defended the non-destructive
    # preflight probe. Here a REAL cherry-pick conflict lands in the tracked
    # git/.gitconfig that ~/.gitconfig [include]s, poisoning config so every
    # later git call dies with "bad config line". The old
    # `git rev-parse --verify CHERRY_PICK_HEAD` check misread that death as
    # "no conflict" and `continue`d, silently skipping it and reporting
    # "0 conflicts". Two source commits both touch git/.gitconfig so Stage-1.6's
    # precedent guard defers the conflict to the execution loop (where the fix
    # lives) instead of pre-flagging it into conflict_list.
    run_in_bash '
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp1213.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        mkdir -p git
        printf "[user]\n\tname = base\n" > git/.gitconfig
        git add git/.gitconfig && git commit -qm "init: tracked gitconfig"
        git checkout -q -b source
        # A — precedent: also touches git/.gitconfig (adds a section, keeps name)
        # so Stage-1.6 defers B rather than pre-flagging the conflict.
        printf "[user]\n\tname = base\n[core]\n\teditor = vim\n" > git/.gitconfig
        git add git/.gitconfig && git commit -qm "source: add core section"
        # B — changes name; conflicts against mainvalue at the real cherry-pick.
        printf "[user]\n\tname = sidevalue\n[core]\n\teditor = vim\n" > git/.gitconfig
        git add git/.gitconfig && git commit -qm "source: gitconfig name=sidevalue"
        git checkout -q main
        printf "[user]\n\tname = mainvalue\n" > git/.gitconfig
        git add git/.gitconfig && git commit -qm "main: gitconfig name=mainvalue"
        # [include] topology: ~/.gitconfig pulls in the tracked file the conflict
        # will corrupt.
        rm -f "$HOME/.gitconfig"
        printf "[include]\n\tpath = %s/git/.gitconfig\n" "$repo" > "$HOME/.gitconfig"
        # --stop-on-conflict (issue #1647): pins the legacy immediate-stop
        # behavior this test exercises. The DEFAULT behavior since #1647 is to
        # roll the commit back and continue the batch instead (covered by the
        # "scan #1647" tests below) — orthogonal to what this test actually
        # guards: that the CHERRY_PICK_HEAD check survives config poisoning.
        printf "y\n" | _gcp_scan main source --stop-on-conflict
        echo "scan_rc=$?"
        # PR #1228 review (codex): assert the sequencer state itself, not just
        # the message text — guards against a future regression that clears
        # CHERRY_PICK_HEAD (e.g. an accidental --skip/--abort) while still
        # coincidentally printing "Resolve and run".
        [ -f "$repo/.git/CHERRY_PICK_HEAD" ] && echo "CPH_PRESENT" || echo "CPH_MISSING"
    '
    # New code: the real conflict is surfaced and the scan stops with rc=1.
    assert_output --partial "Resolve and run"
    assert_output --partial "scan_rc=1"
    assert_output --partial "CPH_PRESENT"
    # Old code silently skipped it and lied "0 conflicts" — regression guard.
    refute_output --partial "0 conflicts"
}

@test "scan #913: content-dup commit (unique subject, different patch-id) skipped via no-op pre-flight, no conflict" {
    # The content-dup commit must reach the individual loop, so its patch-id
    # has to DIFFER from how HEAD acquired the same final content (else
    # `git cherry` filters it out up front). HEAD reaches shared.txt=TARGET via
    # MIDDLE (two-step), source reaches it in one step from a different parent
    # -> distinct patch-ids, unique subject. A separate subject-dup commit
    # creates the gap that forces the non-contiguous (individual) path.
    run_in_bash '
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        echo init > a.txt && git add a.txt && git commit -qm "init"
        git checkout -q -b source
        echo one > f1.txt && git add f1.txt && git commit -qm "feat one"
        echo dupsrc > f2.txt && git add f2.txt && git commit -qm "shared dup subject"
        # Unique subject; creates shared.txt=TARGET in one step.
        echo TARGET > shared.txt && git add shared.txt && git commit -qm "feat: bring shared payload"
        echo four > f4.txt && git add f4.txt && git commit -qm "feat four"
        git checkout -q main
        echo dupbase > onbase.txt && git add onbase.txt && git commit -qm "shared dup subject"
        # HEAD reaches shared.txt=TARGET via a DIFFERENT path (MIDDLE -> TARGET)
        # so the patch-id differs from source -> git cherry still lists it.
        echo MIDDLE > shared.txt && git add shared.txt && git commit -qm "wip shared"
        echo TARGET > shared.txt && git add shared.txt && git commit -qm "finalize shared"
        printf "y\n" | _gcp_scan main source
        git cat-file -e HEAD:f2.txt 2>/dev/null && echo HAS_F2 || echo NO_F2
    '
    assert_success
    # The same-subject/different-content commit (f2.txt) is a real commit, so it
    # is applied — NOT skipped as a "duplicate subject" (issue #1136).
    refute_output --partial "(duplicate subject)"
    assert_output --partial "HAS_F2"
    # Content-dup caught by Stage-2 pre-flight; shown in Analysis Result, not execution loop.
    assert_output --partial "Already in HEAD (no-op):"
    refute_output --partial "CONFLICT"
    refute_output --partial "Resolve and run"
}

@test "alias-shadow: 'gcp -h' invokes dispatcher (not shadowed git cherry-pick) in zsh (#700)" {
    run zsh -f -c "
        export DOTFILES_ROOT='${DOTFILES_ROOT}'
        export SHELL_COMMON='${SHELL_COMMON}'
        export DOTFILES_FORCE_INIT=1
        export DOTFILES_TEST_MODE=1
        export DOTFILES_ROOT_NO_CANONICALIZE=1
        export HOME='${HOME}'
        export ZDOTDIR='${HOME}'
        export TERM=dumb
        alias gcp='git cherry-pick'
        source '${DOTFILES_ROOT}/zsh/main.zsh'
        eval 'gcp -h'
    "
    assert_success
    assert_output --partial "Usage: gcp help"
}

# ---------------------------------------------------------------------------
# Issue #913 (context-drift case, formerly #907) — a commit whose file content
# differs textually from HEAD so it cherry-picks to a CONFLICT, yet the
# conflict is pure context drift (e.g. a comment block an unrelated upstream
# commit expanded later) and resolves to HEAD with nothing added. The merge
# probe `_gcp_scan_preflight_is_noop` catches this BEFORE any real cherry-pick:
# the conflicted file is reset to HEAD and the empty staged diff marks it a
# no-op. A commit carrying genuinely new content (a non-conflicting added file)
# leaves a non-empty staged diff and is always kept.
#
# The two scan tests share the full partial-apply fixture via
# `_gcp907_make_partial_repo` (mirrors the `_gcp811`/`_gcp903` emitter
# convention) instead of re-inlining it.
# ---------------------------------------------------------------------------

_gcp907_make_partial_repo() {
    # Emits shell that builds the #907 partial-apply fixture in a fresh temp
    # repo (EXIT-trap cleaned) and cds in. The "feat: set CONFIG=new" commit
    # changes ONLY the CONFIG line; main reaches the same CONFIG=new value via
    # a different commit that ALSO expanded the adjacent comment, so cherry-
    # picking conflicts (adjacent-line coupling) yet the commit's patch is
    # already applied. A "shared dup subject" pair forces the non-contiguous
    # individual path.
    cat <<'FIXTURE'
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        echo init > a.txt && git add a.txt && git commit -qm "init"
        printf '# comment v1\nCONFIG=old\n' > conf.txt && git add conf.txt && git commit -qm "add conf"
        git checkout -q -b source
        echo one > f1.txt && git add f1.txt && git commit -qm "feat one"
        echo dupsrc > f2.txt && git add f2.txt && git commit -qm "shared dup subject"
        # Partial-apply: changes ONLY the CONFIG line (comment stays v1).
        printf '# comment v1\nCONFIG=new\n' > conf.txt && git add conf.txt && git commit -qm "feat: set CONFIG=new"
        echo four > f4.txt && git add f4.txt && git commit -qm "feat four"
        git checkout -q main
        echo dupbase > onbase.txt && git add onbase.txt && git commit -qm "shared dup subject"
        # HEAD already has CONFIG=new AND an unrelated comment expansion -> conf
        # differs textually (bypasses pre-flight) but the commit's patch is
        # already applied; the cherry-pick conflict is context-only.
        printf '# comment v2 expanded much longer\nCONFIG=new\n' > conf.txt && git add conf.txt && git commit -qm "main: config + comment drift"
FIXTURE
}

@test "preflight #913: context-drift conflict that resolves to HEAD -> no-op (0), non-destructive" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf '# comment v1\nCONFIG=old\n' > conf.txt && git add conf.txt && git commit -qm 'add conf'
        git checkout -q -b side
        # commit changes ONLY the CONFIG line (comment stays v1).
        printf '# comment v1\nCONFIG=new\n' > conf.txt && git add conf.txt && git commit -qm 'feat: set CONFIG=new'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        # HEAD already has CONFIG=new plus an unrelated comment expansion -> the
        # cherry-pick conflicts on adjacent lines, but resolves to HEAD empty.
        printf '# comment v2 expanded much longer\nCONFIG=new\n' > conf.txt && git add conf.txt && git commit -qm 'main: config + comment drift'
        orig=\$(git rev-parse HEAD)
        # An unrelated uncommitted edit MUST survive the non-destructive probe.
        echo localedit >> a.txt
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"rc=\$?\"
        grep -q localedit a.txt && echo EDIT_KEPT || echo EDIT_LOST
        [ \"\$(git rev-parse HEAD)\" = \"\$orig\" ] && echo HEAD_SAME || echo HEAD_MOVED
        git rev-parse -q --verify CHERRY_PICK_HEAD >/dev/null 2>&1 && echo PICK_ACTIVE || echo PICK_CLEAR
    "
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "EDIT_KEPT"
    assert_output --partial "HEAD_SAME"
    assert_output --partial "PICK_CLEAR"
}

@test "preflight #913: conflicting commit that ALSO adds new content -> real work (1)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf '# comment v1\nCONFIG=old\n' > conf.txt && git add conf.txt && git commit -qm 'add conf'
        git checkout -q -b side
        # Conflicts on conf.txt (context drift) AND brings a genuinely new file.
        printf '# comment v1\nCONFIG=new\n' > conf.txt && echo brandnew > g.txt
        git add conf.txt g.txt && git commit -qm 'feat: config + new file'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf '# comment v2 expanded much longer\nCONFIG=new\n' > conf.txt && git add conf.txt && git commit -qm 'main: config + comment drift'
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"rc=\$?\"
        git rev-parse -q --verify CHERRY_PICK_HEAD >/dev/null 2>&1 && echo PICK_ACTIVE || echo PICK_CLEAR
    "
    assert_success
    # g.txt is genuinely new -> non-empty staged diff -> never auto-skipped.
    assert_output --partial "rc=1"
    assert_output --partial "PICK_CLEAR"
}

@test "preflight #1177: single conflicted file with real new content is NOT dropped as no-op" {
    # Regression: a child commit touching the same lone file as its parent can
    # be deferred by Stage-1.6 when the parent is also in the pick list, but
    # Stage-2 must still keep it once the file carries genuine new content.
    run_in_bash "$GCP_SCAN_SRC
        repo=\"\$(mktemp -d \"\${TMPDIR:-/tmp}/gcp1177.XXXXXX\")\"
        trap \"rm -rf \$repo\" EXIT
        cd \"\$repo\" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME=\"Test\" GIT_AUTHOR_EMAIL=\"t@t\" \
               GIT_COMMITTER_NAME=\"Test\" GIT_COMMITTER_EMAIL=\"t@t\"
        git init -q -b main
        printf 'line 1\nbase\n' > setup.sh && git add setup.sh && git commit -qm 'init'
        git checkout -q -b source
        printf 'line 1\nparent\n' > setup.sh && git add setup.sh && git commit -qm 'parent change'
        printf 'line 1\nchild\n' > setup.sh && git add setup.sh && git commit -qm 'child change'
        child_sha=\$(git rev-parse HEAD)
        git checkout -q main
        printf 'line 1\nmain\n' > setup.sh && git add setup.sh && git commit -qm 'main diverges'
        _gcp_scan_preflight_is_noop \"\$child_sha\"; echo \"rc=\$?\"
        git rev-parse -q --verify CHERRY_PICK_HEAD >/dev/null 2>&1 && echo PICK_ACTIVE || echo PICK_CLEAR
    "
    assert_success
    assert_output --partial "rc=1"
    assert_output --partial "PICK_CLEAR"
}

# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# Issue #1688 — the context-drift discriminator compared WHOLE LINES as set
# keys, so a line whose only difference was syntactic noise (a JSON trailing
# comma gained when a later entry was appended after it) read as "content HEAD
# lacks" and the already-absorbed commit was reported as real work forever.
#
# Stripping that comma textually was tried and REJECTED across three PR #1690
# review rounds — every round found another place the stripped character
# carries meaning, each measured flipping a real commit to "drift" (silently
# dropped, the #1177 data-loss direction). So the discriminator now reads the
# STRUCTURE: `_gcp_scan_json_leaves` renders each side as one `[path, value]`
# record per node via `jq -Sc`, and the original byte-exact set comparison runs
# over those records.
#
# Two properties make that correct where line-stripping was not:
#   * commas and indentation do not survive parsing -> #1688 drift is absorbed;
#   * an array index lives IN the path -> element ORDER stays visible.
#
# The structural path is taken only when jq is present AND all three sides
# parse. Otherwise the pre-#1688 byte-exact line comparison runs unchanged,
# which is what keeps non-JSON files (and invalid JSON) behaving as before —
# with no extension list to maintain.
# ---------------------------------------------------------------------------

_gcp1688_make_json_repo() {
    # marketplaces.json-shaped fixture: `main` gains entry "b" AND "c",
    # `source` gains only "b". The source commit's payload is fully absorbed by
    # HEAD, but its last line reads `  "b": "2"` while HEAD's reads
    # `  "b": "2",` — the trailing comma "c" forced onto it.
    cat <<'FIXTURE'
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp1688.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        printf '{\n  "a": "1"\n}\n' > m.json && git add m.json && git commit -qm "init registry"
        git checkout -q -b source
        printf '{\n  "a": "1",\n  "b": "2"\n}\n' > m.json && git add m.json && git commit -qm "register b"
        src=$(git rev-parse HEAD)
        git checkout -q main
        printf '{\n  "a": "1",\n  "b": "2",\n  "c": "3"\n}\n' > m.json && git add m.json && git commit -qm "register b and c"
FIXTURE
}

@test "bash: _gcp_scan_json_leaves private function exists" {
    run_in_bash "$GCP_SCAN_SRC"'declare -f _gcp_scan_json_leaves >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "leaves #1688: array index lives in the path, so order is preserved" {
    run_in_bash "$GCP_SCAN_SRC
        f=\$(mktemp); printf '[\"a\",\"b\"]' > \"\$f\"
        _gcp_scan_json_leaves \"\$f\"; rm -f \"\$f\"
    "
    assert_success
    assert_output --partial '[[0],"a"]'
    assert_output --partial '[[1],"b"]'
}

@test "leaves #1688: invalid JSON fails to parse (caller falls back to exact)" {
    run_in_bash "$GCP_SCAN_SRC
        f=\$(mktemp); printf '{\n  \"a\": \"1\",\n}\n' > \"\$f\"
        _gcp_scan_json_leaves \"\$f\" >/dev/null 2>&1; echo \"rc=\$?\"; rm -f \"\$f\"
    "
    assert_success
    refute_output --partial "rc=0"
}

@test "leaves #1690: a real empty object is NOT the same record as a string leaf spelled '{}' (codex BLOCKER)" {
    # An earlier version stringified empty containers to the STRINGS "{}"/"[]",
    # which collide byte-for-byte with a real JSON string leaf holding those
    # same characters. The fix keeps the literal (unquoted) container value —
    # `jq -c` never renders any other JSON type as bare `{}`/`[]` — so the two
    # records must differ by more than just their path.
    run_in_bash "$GCP_SCAN_SRC
        f=\$(mktemp)
        printf '{\"note\": \"{}\", \"empty\": {}, \"arr\": [], \"strarr\": \"[]\"}' > \"\$f\"
        _gcp_scan_json_leaves \"\$f\"; rm -f \"\$f\"
    "
    assert_success
    # The string leaf keeps its quotes; the real container does not.
    assert_output --partial '["note"],"{}"]'
    assert_output --partial '["empty"],{}]'
    assert_output --partial '["arr"],[]]'
    assert_output --partial '["strarr"],"[]"]'
}

@test "drift #1690: a string leaf changed TO the bytes '{}' is real content, not absorbed as an empty-container no-op (codex BLOCKER)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf '{\"note\": \"pending\"}' > obj.json && git add obj.json && git commit -qm 'add obj'
        git checkout -q -b source
        printf '{\"note\": \"{}\"}' > obj.json && git add obj.json && git commit -qm 'note becomes literally {}'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf '{\"note\": \"pending\", \"unrelated\": 1}' > obj.json && git add obj.json && git commit -qm 'unrelated addition'
        _gcp_scan_conflict_adds_new_content \"\$src\" obj.json; echo \"rc=\$?\"
    "
    assert_success
    # HEAD never held the string "{}" at .note — a collision with the empty-
    # object sentinel would wrongly read this as already-present (rc=1).
    assert_output --partial "rc=0"
}

# --- the reported case: still absorbed -------------------------------------

@test "drift #1688: trailing-comma-only difference is drift, not new content (1)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp1688_make_json_repo)
        _gcp_scan_conflict_adds_new_content \"\$src\" m.json; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=1"
}

@test "drift #1688: JSON whitespace noise is drift (1)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf '{\n  \"a\": \"1\"\n}\n' > w.json && git add w.json && git commit -qm 'add w'
        git checkout -q -b source
        printf '{\n  \"a\": \"1\",\n  \"b\": \"2\"   \n}\n' > w.json && git add w.json && git commit -qm 'add b with trailing ws'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf '{\n  \"a\": \"1\",\n  \"b\": \"2\",\n  \"c\": \"3\"\n}\n' > w.json && git add w.json && git commit -qm 'add b and c'
        _gcp_scan_conflict_adds_new_content \"\$src\" w.json; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=1"
}

@test "drift #1688: an extensionless JSON config is covered, no extension list (1)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf '{\n  \"a\": \"1\"\n}\n' > .eslintrc && git add .eslintrc && git commit -qm 'add rc'
        git checkout -q -b source
        printf '{\n  \"a\": \"1\",\n  \"b\": \"2\"\n}\n' > .eslintrc && git add .eslintrc && git commit -qm 'add b'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf '{\n  \"a\": \"1\",\n  \"b\": \"2\",\n  \"c\": \"3\"\n}\n' > .eslintrc && git add .eslintrc && git commit -qm 'add b and c'
        _gcp_scan_conflict_adds_new_content \"\$src\" .eslintrc; echo \"rc=\$?\"
    "
    assert_success
    # An extension whitelist could never have reached this file (agy FOLLOW-UP).
    assert_output --partial "rc=1"
}

# --- round 3 (codex BLOCKER): JSON array order is content -------------------

@test "drift #1688: a JSON array reorder is real content, not drift (0)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf '[\n  \"a\"\n]\n' > arr.json && git add arr.json && git commit -qm 'add arr'
        git checkout -q -b source
        printf '[\n  \"b\",\n  \"a\"\n]\n' > arr.json && git add arr.json && git commit -qm 'insert b BEFORE a'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf '[\n  \"a\",\n  \"b\"\n]\n' > arr.json && git add arr.json && git commit -qm 'append b AFTER a'
        _gcp_scan_conflict_adds_new_content \"\$src\" arr.json; echo \"rc=\$?\"
    "
    assert_success
    # Same elements, different order -> different array. The comma was the only
    # positional signal, so stripping it textually absorbed this commit.
    assert_output --partial "rc=0"
}

@test "drift #1688: a JSON array append HEAD already has is still drift (1)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf '[\n  \"a\"\n]\n' > arr.json && git add arr.json && git commit -qm 'add arr'
        git checkout -q -b source
        printf '[\n  \"a\",\n  \"b\"\n]\n' > arr.json && git add arr.json && git commit -qm 'append b'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf '[\n  \"a\",\n  \"b\",\n  \"c\"\n]\n' > arr.json && git add arr.json && git commit -qm 'append b and c'
        _gcp_scan_conflict_adds_new_content \"\$src\" arr.json; echo \"rc=\$?\"
    "
    assert_success
    # Order-compatible prefix -> genuinely absorbed. Guards the reorder test
    # above from being satisfied by a blanket "arrays are always real".
    assert_output --partial "rc=1"
}

# --- issue #1775 PR #1776 review (agy/codex FOLLOW-UP): coverage gaps ------

@test "drift #1775: a nested (non-root) scalar array absorbs index shift too (1)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf '{\n  \"plugins\": [\n    \"a\"\n  ]\n}\n' > reg.json && git add reg.json && git commit -qm 'add reg'
        git checkout -q -b source
        printf '{\n  \"plugins\": [\n    \"a\",\n    \"c\"\n  ]\n}\n' > reg.json && git add reg.json && git commit -qm 'register c'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf '{\n  \"plugins\": [\n    \"a\",\n    \"b\",\n    \"c\"\n  ]\n}\n' > reg.json && git add reg.json && git commit -qm 'register b; c already present'
        _gcp_scan_conflict_adds_new_content \"\$src\" reg.json; echo \"adds=\$?\"
    "
    assert_success
    # Same index-shift shape as the root-array #1775 test, one level deeper —
    # _gcp_scan_json_absorbed_array_paths must not be root-path-only.
    assert_output --partial "adds=1"
}

@test "drift #1775: duplicate-valued array elements still absorb an index shift (1)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf '[\n  \"a\",\n  \"a\"\n]\n' > reg.json && git add reg.json && git commit -qm 'add reg'
        git checkout -q -b source
        printf '[\n  \"a\",\n  \"a\",\n  \"b\"\n]\n' > reg.json && git add reg.json && git commit -qm 'register b'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf '[\n  \"z\",\n  \"a\",\n  \"a\",\n  \"b\"\n]\n' > reg.json && git add reg.json && git commit -qm 'register z before the duplicate pair; b already present'
        _gcp_scan_conflict_adds_new_content \"\$src\" reg.json; echo \"adds=\$?\"
    "
    assert_success
    # The greedy subseq check must not misfire on duplicate values — each
    # occurrence of \"a\" consumes independently in order, so the shift past
    # the duplicate pair still reads as pure index drift, not new content.
    assert_output --partial "adds=1"
}

# --- issue #1775: an unrelated insertion shifts the absolute indices --------

@test "drift #1775: 배열에 값 삽입으로 인덱스가 밀려도 이미 존재하는 값은 no-op (1)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf '[\n  \"a\"\n]\n' > reg.json && git add reg.json && git commit -qm 'add reg'
        git checkout -q -b source
        printf '[\n  \"a\",\n  \"c\"\n]\n' > reg.json && git add reg.json && git commit -qm 'register c'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        # HEAD already carries \"c\", but an unrelated later commit inserted the
        # alphabetically-earlier \"b\" before it, so \"c\" sits at index 2 here and
        # at index 1 in the commit being picked.
        printf '[\n  \"a\",\n  \"b\",\n  \"c\"\n]\n' > reg.json && git add reg.json && git commit -qm 'register b; c already present'
        _gcp_scan_conflict_adds_new_content \"\$src\" reg.json; echo \"adds=\$?\"
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"noop=\$?\"
    "
    assert_success
    # Relative order of every shared value is unchanged between theirs and ours
    # -> pure index shift, not content. Contrast with the reorder test above.
    assert_output --partial "adds=1"
    assert_output --partial "noop=0"
}

@test "drift #1775: an element the commit REMOVES from an array is still real content (0)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf '[\n  \"a\",\n  \"b\"\n]\n' > reg.json && git add reg.json && git commit -qm 'add reg'
        git checkout -q -b source
        printf '[\n  \"a\"\n]\n' > reg.json && git add reg.json && git commit -qm 'unregister b'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf '[\n  \"a\",\n  \"b\",\n  \"c\"\n]\n' > reg.json && git add reg.json && git commit -qm 'HEAD keeps b, adds c'
        _gcp_scan_conflict_adds_new_content \"\$src\" reg.json; echo \"rc=\$?\"
    "
    assert_success
    # theirs is a subsequence of ours, but base is NOT a subsequence of theirs
    # -> the removal must stay visible (#1177 data-loss direction).
    assert_output --partial "rc=0"
}

# --- round 2 (agy + codex BLOCKER): the commit's own delta ------------------

@test "drift #1688: a JSON commit whose only work is deleting a stray comma is NOT dropped (0)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf '{\n  \"a\": \"1\",\n}\n' > s.json && git add s.json && git commit -qm 'add s with stray comma'
        git checkout -q -b source
        printf '{\n  \"a\": \"1\"\n}\n' > s.json && git add s.json && git commit -qm 'drop the stray trailing comma'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf '{\n  \"a\": \"1\",\n  \"b\": \"2\",\n}\n' > s.json && git add s.json && git commit -qm 'HEAD never applied the fix'
        _gcp_scan_conflict_adds_new_content \"\$src\" s.json; echo \"adds=\$?\"
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"noop=\$?\"
    "
    assert_success
    # The base is invalid JSON, so this falls back to exact comparison and the
    # commit that makes the file parseable stays visible.
    assert_output --partial "adds=0"
    assert_output --partial "noop=1"
}

# --- round 1 (agy + codex BLOCKER): non-JSON stays byte-exact ---------------
# Each case below is a commit whose ENTIRE work is the character a textual
# strip would have removed. All three were measured as silently dropped.

@test "drift #1688: trailing whitespace is significant outside JSON (0)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf 'alpha   \nkeep\n' > w.txt && git add w.txt && git commit -qm 'add w'
        git checkout -q -b source
        printf 'alpha\nkeep\n' > w.txt && git add w.txt && git commit -qm 'strip trailing ws'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf 'beta\nkeep\n' > w.txt && git add w.txt && git commit -qm 'HEAD rewrote the line'
        _gcp_scan_conflict_adds_new_content \"\$src\" w.txt; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=0"
}

@test "drift #1688: a Python trailing comma is significant, not noise (0)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf 'x = 1,\nkeep\n' > t.py && git add t.py && git commit -qm 'add t'
        git checkout -q -b source
        printf 'x = 1\nkeep\n' > t.py && git add t.py && git commit -qm 'tuple -> scalar'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf 'x = 1,\nother\n' > t.py && git add t.py && git commit -qm 'HEAD keeps the tuple'
        _gcp_scan_conflict_adds_new_content \"\$src\" t.py; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=0"
}

@test "drift #1688: a CSV empty trailing field is significant, not noise (0)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf 'a,b,\nkeep\n' > d.csv && git add d.csv && git commit -qm 'add d'
        git checkout -q -b source
        printf 'a,b\nkeep\n' > d.csv && git add d.csv && git commit -qm 'drop empty field'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf 'a,b,\nother\n' > d.csv && git add d.csv && git commit -qm 'HEAD keeps the field'
        _gcp_scan_conflict_adds_new_content \"\$src\" d.csv; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=0"
}

# --- degradation + the #1177 contract ---------------------------------------

@test "drift #1688: without jq the discriminator degrades to exact lines (0)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp1688_make_json_repo)
        # Shadow jq so the structural guard fails; the pre-#1688 byte-exact
        # comparison must run, which reads this same fixture as real work.
        jq() { return 127; }
        _gcp_scan_conflict_adds_new_content \"\$src\" m.json; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=0"
}

@test "drift #1688: genuinely new entry still counts as real content (0)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp1688_make_json_repo)
        git checkout -q source
        printf '{\n  \"a\": \"1\",\n  \"b\": \"2\",\n  \"z\": \"9\"\n}\n' > m.json
        git add m.json && git commit -qm 'register z'
        zsrc=\$(git rev-parse HEAD)
        git checkout -q main
        _gcp_scan_conflict_adds_new_content \"\$zsrc\" m.json; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=0"
}

@test "drift #1688: a real deletion is still detected (0)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf '{\n  \"a\": \"1\",\n  \"drop\": \"0\"\n}\n' > d.json && git add d.json && git commit -qm 'add d'
        git checkout -q -b source
        printf '{\n  \"a\": \"1\"\n}\n' > d.json && git add d.json && git commit -qm 'remove drop'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf '{\n  \"a\": \"1\",\n  \"drop\": \"0\",\n  \"c\": \"3\"\n}\n' > d.json && git add d.json && git commit -qm 'add c, keep drop'
        _gcp_scan_conflict_adds_new_content \"\$src\" d.json; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=0"
}

@test "preflight #1688: comma-drift commit is absorbed as a no-op (0), non-destructive" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp1688_make_json_repo)
        orig=\$(git rev-parse HEAD)
        echo localedit > untracked_note.txt
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"rc=\$?\"
        grep -q localedit untracked_note.txt 2>/dev/null && echo EDIT_KEPT || echo EDIT_LOST
        [ \"\$(git rev-parse HEAD)\" = \"\$orig\" ] && echo HEAD_SAME || echo HEAD_MOVED
        git rev-parse -q --verify CHERRY_PICK_HEAD >/dev/null 2>&1 && echo PICK_ACTIVE || echo PICK_CLEAR
    "
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "EDIT_KEPT"
    assert_output --partial "HEAD_SAME"
    assert_output --partial "PICK_CLEAR"
}

@test "scan #913: context-drift commit auto-skipped by pre-flight (no conflict surfaced)" {
    run_in_bash "
        $(_gcp907_make_partial_repo)
        printf 'y\n' | _gcp_scan main source
    "
    assert_success
    # Stage-2 pre-flight catches the context-drift commit in Analysis phase;
    # shown as "Already in HEAD (no-op)" there, no conflict ever surfaced.
    assert_output --partial "Already in HEAD (no-op):"
    assert_output --partial "0 deferred (conflict)"
    refute_output --partial "CONFLICT"
    refute_output --partial "Resolve and run"
}

@test "scan #961: noop commit absent from Commit List display (phantom removed in Analysis phase)" {
    # Source has a real commit AND a context-drift noop (unique subject, content
    # already in main via a different two-step path). Stage-2 pre-flight must
    # remove the noop from the Commit List BEFORE the user sees it.
    run_in_bash '
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        echo init > a.txt && git add a.txt && git commit -qm "init"
        echo shared > b.txt && git add b.txt && git commit -qm "base: add b.txt"
        git checkout -q -b source
        echo real > real.txt && git add real.txt && git commit -qm "feat: real work"
        # Unique subject; patches b.txt from shared to target in one step.
        echo target > b.txt && git add b.txt && git commit -qm "feat: phantom noop"
        git checkout -q main
        # Main reaches b.txt=target via two-step path -> different patch-id,
        # so git cherry lists the source commit as "+" even though the final
        # state is identical. The context-drift conflict resolves to HEAD empty.
        echo middle > b.txt && git add b.txt && git commit -qm "main: b.txt middle"
        echo target > b.txt && git add b.txt && git commit -qm "main: b.txt target"
        printf "n\n" | _gcp_scan main source
    '
    assert_success
    # Noop commit must NOT appear in Commit List (phantom removed in Stage-2).
    refute_output --partial "feat: phantom noop"
    # Analysis Result must show the noop count.
    assert_output --partial "Already in HEAD (no-op):"
    # Real commit must still appear.
    assert_output --partial "feat: real work"
}

@test "scan #961: all-noop scan exits cleanly without prompt (nothing to do)" {
    # Source has only a context-drift noop; Stage-2 eliminates it so count=0
    # triggers the early-return path with "Nothing to do" — no cherry-pick prompt.
    run_in_bash '
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        echo init > a.txt && git add a.txt && git commit -qm "init"
        echo shared > b.txt && git add b.txt && git commit -qm "base: add b.txt"
        git checkout -q -b source
        echo target > b.txt && git add b.txt && git commit -qm "feat: all noop"
        git checkout -q main
        echo middle > b.txt && git add b.txt && git commit -qm "main: b.txt middle"
        echo target > b.txt && git add b.txt && git commit -qm "main: b.txt target"
        _gcp_scan main source
    '
    assert_success
    assert_output --partial "Already in HEAD (no-op):"
    assert_output --partial "Nothing to do"
    refute_output --partial "Do you want to cherry-pick"
}

@test "scan #907: partial-apply skipped while real commits still applied; HEAD drift intact" {
    run_in_bash "
        $(_gcp907_make_partial_repo)
        printf 'y\n' | _gcp_scan main source >/dev/null 2>&1
        git cat-file -e HEAD:f1.txt && echo HAS_F1
        git cat-file -e HEAD:f4.txt && echo HAS_F4
        # conf.txt retains HEAD's drifted version (partial-apply did not touch it).
        git show HEAD:conf.txt
        # No stray cherry-pick left behind.
        git rev-parse -q --verify CHERRY_PICK_HEAD >/dev/null 2>&1 && echo PICK_ACTIVE || echo PICK_CLEAR
    "
    assert_success
    assert_output --partial "HAS_F1"
    assert_output --partial "HAS_F4"
    assert_output --partial "comment v2 expanded much longer"
    assert_output --partial "PICK_CLEAR"
}

# ---------------------------------------------------------------------------
# Issue #1033 — Stage-1.5 file-dependency pre-check. When the author filter
# drops the upstream commit that CREATES a file, a later author commit that
# MODIFIES (or DELETES) that file would hit a modify/delete conflict because
# the file is absent from base. Stage-1.5 detects this before any cherry-pick,
# skips the dependent commit with a warning, and reports it as
# "Dep-missing (skipped): N". Under --author=all the creating commit is in the
# pick set, so the check must NOT false-positive.
#
# Fixture: creator commit creates dep.txt (which can be skipped via
# GCP_SCAN_SKIP_FILE); author modifies dep.txt (the dependent candidate)
# and independently adds other.txt (a clean, dependency-free candidate).
# ---------------------------------------------------------------------------

_gcp1033_make_repo() {
    cat <<'FIXTURE'
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Me" GIT_AUTHOR_EMAIL="me@me" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        echo init > a.txt && git add a.txt && git commit -qm "init"
        git checkout -q -b source
        # Creator commit creates dep.txt
        echo created > dep.txt && git add dep.txt \
            && git commit -q --author="Upstream Bot <bot@up>" -m "create dep.txt"
        creator_sha=$(git rev-parse HEAD)
        # Author modifies dep.txt -> depends on the create above.
        echo modified > dep.txt && git add dep.txt && git commit -qm "modify dep.txt"
        # Author adds an independent file -> no dependency.
        echo standalone > other.txt && git add other.txt && git commit -qm "add other.txt"
        git checkout -q main
FIXTURE
}

@test "bash: _gcp_scan_check_file_deps private function exists" {
    run_in_bash "$GCP_SCAN_SRC"'declare -f _gcp_scan_check_file_deps >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "scan #1033: create-then-modify dependency detected, dependent commit skipped (no conflict)" {
    run_in_bash "
        $(_gcp1033_make_repo)
        skipf=\$(mktemp \"\${TMPDIR:-/tmp}/gcp_skip.XXXXXX\")
        printf '%s\n' \"\$creator_sha\" > \"\$skipf\"
        export GCP_SCAN_SKIP_FILE=\"\$skipf\"
        printf 'y\n' | _gcp_scan main source
    "
    assert_success
    # Warning naming the dependent file + the absent precedent.
    assert_output --partial "Skipping"
    assert_output --partial "dep.txt"
    refute_output --partial "--author=all"
    # Analysis Result counter.
    assert_output --partial "Dep-missing (skipped): 1"
    # The independent commit still applied; no conflict ever surfaced.
    assert_output --partial "0 deferred (conflict)"
    refute_output --partial "CONFLICT"
    refute_output --partial "Resolve and run"
}

@test "scan #1033: dependent commit's file is absent, independent commit applied" {
    run_in_bash "
        $(_gcp1033_make_repo)
        skipf=\$(mktemp \"\${TMPDIR:-/tmp}/gcp_skip.XXXXXX\")
        printf '%s\n' \"\$creator_sha\" > \"\$skipf\"
        export GCP_SCAN_SKIP_FILE=\"\$skipf\"
        printf 'y\n' | _gcp_scan main source >/dev/null 2>&1
        git cat-file -e HEAD:other.txt && echo HAS_OTHER
        git cat-file -e HEAD:dep.txt 2>/dev/null && echo HAS_DEP || echo NO_DEP
        git rev-parse -q --verify CHERRY_PICK_HEAD >/dev/null 2>&1 && echo PICK_ACTIVE || echo PICK_CLEAR
    "
    assert_success
    assert_output --partial "HAS_OTHER"
    assert_output --partial "NO_DEP"
    assert_output --partial "PICK_CLEAR"
}

@test "scan #1033: creator in pick set -> no false-positive, dep applied cleanly" {
    run_in_bash "
        $(_gcp1033_make_repo)
        printf 'y\n' | _gcp_scan main source
        git show HEAD:dep.txt 2>/dev/null
    "
    assert_success
    # Creator is in the pick set, so the modify is NOT flagged as dep-missing.
    refute_output --partial "Dep-missing (skipped)"
    refute_output --partial "CONFLICT"
    # dep.txt ends at the modified content (create + modify both applied).
    assert_output --partial "modified"
}

@test "scan #1033: delete of a file whose creator was filtered out is detected" {
    run_in_bash "
        repo=\"\$(mktemp -d \"\${TMPDIR:-/tmp}/gcp_test.XXXXXX\")\"
        trap \"rm -rf \$repo\" EXIT
        cd \"\$repo\" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME=\"Me\" GIT_AUTHOR_EMAIL=\"me@me\" \
               GIT_COMMITTER_NAME=\"Test\" GIT_COMMITTER_EMAIL=\"t@t\"
        git init -q -b main
        echo init > a.txt && git add a.txt && git commit -qm 'init'
        git checkout -q -b source
        # Creator creates del.txt; skipped via skip list -> delete depends
        # on a create absent from main and absent from pick set.
        echo gone > del.txt && git add del.txt \
            && git commit -q --author='Upstream Bot <bot@up>' -m 'create del.txt'
        c_sha=\$(git rev-parse HEAD)
        git rm -q del.txt && git commit -qm 'delete del.txt'
        git checkout -q main
        skipf=\$(mktemp \"\${TMPDIR:-/tmp}/gcp_skip.XXXXXX\")
        printf '%s\n' \"\$c_sha\" > \"\$skipf\"
        export GCP_SCAN_SKIP_FILE=\"\$skipf\"
        printf 'y\n' | _gcp_scan main source
    "
    assert_success
    assert_output --partial "Dep-missing (skipped): 1"
    assert_output --partial "del.txt"
    refute_output --partial "CONFLICT"
}

# ---------------------------------------------------------------------------
# Issue #1037 — Stage-1.6 content-conflict pre-check. Extends Stage-1.5: when a
# candidate and HEAD both change the same region of a file present on BOTH
# sides, a real cherry-pick hits a 3-way *content* conflict (Stage-1.5 only
# covers modify/delete of a file absent from base). Stage-1.6 probes each
# survivor with `git merge-tree` (non-destructive dry-run, cherry-pick merge
# base = candidate's parent), skips the ones predicted to conflict, and reports
# "Content-conflict (skipped): N". Under --author=all an earlier pick_list
# commit touching the same file means the conflict is an unapplied-precedent
# artifact, so the check must NOT false-positive.
#
# Fixture: author "Me" edits foo.txt (same line main later edits -> conflict)
# and independently adds bar.txt (clean, different file). main diverges on the
# same foo.txt line.
# ---------------------------------------------------------------------------

_gcp1037_make_repo() {
    cat <<'FIXTURE'
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Me" GIT_AUTHOR_EMAIL="me@me" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        printf 'orig\n' > foo.txt && echo init > a.txt \
            && git add foo.txt a.txt && git commit -qm "init"
        git checkout -q -b source
        # Author edits foo.txt -> will collide with main's edit to the same line.
        printf 'upstream\n' > foo.txt && git add foo.txt && git commit -qm "edit foo"
        # Author adds an independent file -> clean, conflict-free candidate.
        echo standalone > bar.txt && git add bar.txt && git commit -qm "add bar.txt"
        git checkout -q main
        # main diverges on the SAME line of foo.txt.
        printf 'mainline\n' > foo.txt && git add foo.txt && git commit -qm "main edits foo"
FIXTURE
}

@test "bash: _gcp_scan_predict_content_conflict private function exists" {
    run_in_bash "$GCP_SCAN_SRC"'declare -f _gcp_scan_predict_content_conflict >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "scan #1037: same-line edit on both sides predicted, candidate skipped (no conflict surfaced)" {
    run_in_bash "
        $(_gcp1037_make_repo)
        printf 'y\n' | _gcp_scan main source
    "
    assert_success
    # Warning naming the conflicting file.
    assert_output --partial "Skipping"
    assert_output --partial "foo.txt"
    assert_output --partial "content conflict"
    # Analysis Result counter.
    assert_output --partial "Content-conflict (skipped): 1"
    # The independent commit still applied; no real conflict ever surfaced.
    assert_output --partial "0 deferred (conflict)"
    refute_output --partial "CONFLICT"
    refute_output --partial "Resolve and run"
}

@test "scan #1037: conflicting commit skipped, independent commit applied, foo untouched" {
    run_in_bash "
        $(_gcp1037_make_repo)
        printf 'y\n' | _gcp_scan main source >/dev/null 2>&1
        git cat-file -e HEAD:bar.txt && echo HAS_BAR
        git show HEAD:foo.txt
        git rev-parse -q --verify CHERRY_PICK_HEAD >/dev/null 2>&1 && echo PICK_ACTIVE || echo PICK_CLEAR
    "
    assert_success
    assert_output --partial "HAS_BAR"
    # foo.txt keeps main's content — the conflicting edit was never applied.
    assert_output --partial "mainline"
    refute_output --partial "upstream"
    assert_output --partial "PICK_CLEAR"
}

@test "scan #1037: non-conflicting candidate (different file) is NOT flagged" {
    run_in_bash "
        $(_gcp1037_make_repo)
        printf 'y\n' | _gcp_scan main source
    "
    assert_success
    # Only foo.txt's edit conflicts; bar.txt is applied, never counted.
    assert_output --partial "Content-conflict (skipped): 1"
    refute_output --partial "Content-conflict (skipped): 2"
}

@test "scan #1037: earlier precedent in pick set defers conflict prediction, no false-positive" {
    # When the precedent that the dependent edit builds on is itself in the pick
    # set, Stage-1.6 must NOT flag the dependent as a content conflict — the
    # real loop applies the precedent first. (The dependent is then absorbed by
    # the pre-existing Stage-2 no-op pre-flight, which probes against bare
    # main; that is out of Stage-1.6's scope. The point under test is solely
    # the absence of a false content-conflict skip / surfaced conflict.)
    run_in_bash "
        repo=\"\$(mktemp -d \"\${TMPDIR:-/tmp}/gcp_test.XXXXXX\")\"
        trap \"rm -rf \$repo\" EXIT
        cd \"\$repo\" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME=\"Me\" GIT_AUTHOR_EMAIL=\"me@me\" \
               GIT_COMMITTER_NAME=\"Test\" GIT_COMMITTER_EMAIL=\"t@t\"
        git init -q -b main
        printf 'orig\n' > foo.txt && git add foo.txt && git commit -qm 'init'
        git checkout -q -b source
        # Non-author appends a line; author then modifies that same appended line
        # -> a static probe of the author commit alone (vs main, which lacks the
        # appended line) predicts a conflict, but the precedent is in the pick set.
        printf 'orig\nlineC1\n' > foo.txt && git add foo.txt \
            && git commit -q --author='Upstream Bot <bot@up>' -m 'append lineC1'
        printf 'orig\nlineC1-modified\n' > foo.txt && git add foo.txt \
            && git commit -qm 'modify lineC1'
        git checkout -q main
        printf 'y\n' | _gcp_scan main source
    "
    assert_success
    # Precedent is in the pick set -> conflict prediction deferred, not skipped.
    refute_output --partial "Content-conflict (skipped)"
    refute_output --partial "CONFLICT"
    refute_output --partial "Resolve and run"
}

@test "scan #1037: guard flips verdict on pick_list membership (unit)" {
    # Directly exercise _gcp_scan_predict_content_conflict: the SAME commit that
    # is flagged a conflict with an empty pick_list must be DEFERRED once a
    # precedent touching the conflicting file is present in the pick_list.
    run_in_bash "$GCP_SCAN_SRC
        repo=\"\$(mktemp -d \"\${TMPDIR:-/tmp}/gcp_test.XXXXXX\")\"
        trap \"rm -rf \$repo\" EXIT
        cd \"\$repo\" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME=\"Me\" GIT_AUTHOR_EMAIL=\"me@me\" \
               GIT_COMMITTER_NAME=\"Test\" GIT_COMMITTER_EMAIL=\"t@t\"
        git init -q -b main
        printf 'A\nB\nC\n' > foo.txt && git add foo.txt && git commit -qm 'init'
        git checkout -q -b source
        printf 'A\nB1\nC\n' > foo.txt && git add foo.txt \
            && git commit -q --author='Upstream Bot <bot@up>' -m 'B->B1'
        c1=\$(git rev-parse HEAD)
        printf 'A\nB2\nC\n' > foo.txt && git add foo.txt && git commit -qm 'B1->B2'
        c2=\$(git rev-parse HEAD)
        git checkout -q main
        # No precedent in pick_list -> conflict predicted (return 1, prints file).
        if _gcp_scan_predict_content_conflict \"\$c2\" \"\$c2\"; then echo NO_FLAG; else echo FLAGGED; fi
        # Precedent c1 present in pick_list -> deferred (return 0, prints nothing).
        if _gcp_scan_predict_content_conflict \"\$c2\" \"\$c1
\$c2\"; then echo DEFERRED; else echo STILL_FLAGGED; fi
    "
    assert_success
    assert_output --partial "FLAGGED"
    assert_output --partial "DEFERRED"
    refute_output --partial "STILL_FLAGGED"
}

@test "scan #1037: one uncovered conflicting file flags the commit despite a covered one (unit)" {
    # gemini PR #1038 review: the guard is per-file. A commit that conflicts in
    # TWO files — one also touched by a precedent (covered), one touched by no
    # other pick commit (uncovered) — is still GUARANTEED to conflict on the
    # uncovered file, so it must be FLAGGED (return 1) naming that file, NOT
    # deferred just because the other file is covered.
    run_in_bash "$GCP_SCAN_SRC
        repo=\"\$(mktemp -d \"\${TMPDIR:-/tmp}/gcp_test.XXXXXX\")\"
        trap \"rm -rf \$repo\" EXIT
        cd \"\$repo\" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME=\"Me\" GIT_AUTHOR_EMAIL=\"me@me\" \
               GIT_COMMITTER_NAME=\"Test\" GIT_COMMITTER_EMAIL=\"t@t\"
        git init -q -b main
        printf 'Foo0\n' > foo.txt && printf 'Bar0\n' > bar.txt \
            && git add foo.txt bar.txt && git commit -qm 'init'
        git checkout -q -b source
        # Precedent touches bar.txt only.
        printf 'Bar1\n' > bar.txt && git add bar.txt \
            && git commit -q --author='Upstream Bot <bot@up>' -m 'bar->Bar1'
        c1=\$(git rev-parse HEAD)
        # Candidate touches BOTH foo.txt (uncovered) and bar.txt (covered by c1).
        printf 'Foo2\n' > foo.txt && printf 'Bar2\n' > bar.txt \
            && git add foo.txt bar.txt && git commit -qm 'foo+bar'
        c2=\$(git rev-parse HEAD)
        git checkout -q main
        # main diverges on BOTH files so each conflicts in the 3-way merge.
        printf 'FooMain\n' > foo.txt && printf 'BarMain\n' > bar.txt \
            && git add foo.txt bar.txt && git commit -qm 'main diverges'
        out=\$(_gcp_scan_predict_content_conflict \"\$c2\" \"\$c1
\$c2\"); rc=\$?
        echo \"rc=\$rc out=\$out\"
    "
    assert_success
    # Flagged (rc=1) despite bar.txt being covered, naming the uncovered foo.txt.
    assert_output --partial "rc=1"
    assert_output --partial "foo.txt"
    refute_output --partial "rc=0"
}

# ---------------------------------------------------------------------------
# Issue #1039 — Stage-1.4 known-resolved skip list. A commit a human has
# already reconciled into HEAD (manual conflict resolution) or that depends on
# an unmergeable precedent is detected correctly by Stage-1.5/1.6 every run,
# producing repeated warning noise. Registering its SHA in the skip-list file
# (git/config/gcp-scan-skip.conf, override GCP_SCAN_SKIP_FILE) drops it
# SILENTLY before Stage-1.5/1.6, counted under "Known-resolved (skipped)".
# Reuses _gcp1037_make_repo (foo.txt content-conflict fixture); the conflicting
# "edit foo" commit is source~1.
# ---------------------------------------------------------------------------

@test "bash: _gcp_scan_load_skip_list private function exists" {
    run_in_bash "$GCP_SCAN_SRC"'declare -f _gcp_scan_load_skip_list >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: _gcp_scan_in_skip_list private function exists" {
    run_in_bash "$GCP_SCAN_SRC"'declare -f _gcp_scan_in_skip_list >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "scan #1039: --show-skip-list prints registered SHAs, strips comments/blanks" {
    run_in_bash '
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        skipf=$(mktemp "${TMPDIR:-/tmp}/gcp_skip.XXXXXX")
        printf "deadbeef  # inline reason\n# whole-line comment\n\ncafebabe\n" > "$skipf"
        export GCP_SCAN_SKIP_FILE="$skipf"
        _gcp_scan main upstream/main --show-skip-list
    '
    assert_success
    assert_output --partial "Known-resolved skip list"
    assert_output --partial "deadbeef"
    assert_output --partial "cafebabe"
    # Reasons / full-comment lines must not be emitted as SHA tokens.
    refute_output --partial "whole-line comment"
    refute_output --partial "inline reason"
}

@test "scan #1039: --show-skip-list reports empty when no file registered" {
    run_in_bash '
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        git init -q -b main
        export GCP_SCAN_SKIP_FILE="$repo/does-not-exist.conf"
        _gcp_scan main upstream/main --show-skip-list
    '
    assert_success
    assert_output --partial "Known-resolved skip list"
    assert_output --partial "no skip-list file"
}

@test "scan #1039: registered SHA skipped silently as known-resolved (no conflict warning)" {
    run_in_bash "
        $(_gcp1037_make_repo)
        conflict_sha=\$(git rev-parse source~1)
        skipf=\$(mktemp \"\${TMPDIR:-/tmp}/gcp_skip.XXXXXX\")
        printf '%s  # manually resolved, already in HEAD\n' \"\$conflict_sha\" > \"\$skipf\"
        export GCP_SCAN_SKIP_FILE=\"\$skipf\"
        printf 'y\n' | _gcp_scan main source
    "
    assert_success
    # Counted as known-resolved in the Analysis Result.
    assert_output --partial "Known-resolved (skipped): 1"
    # The Stage-1.6 content-conflict warning must NOT fire for the listed SHA.
    refute_output --partial "predicted content conflict"
    refute_output --partial "Content-conflict (skipped)"
    # Final report carries the known-resolved skip line; no real conflict.
    assert_output --partial "known-resolved"
    refute_output --partial "CONFLICT"
    refute_output --partial "Resolve and run"
}

@test "scan #1039: known-resolved commit not applied; independent commit still applied" {
    run_in_bash "
        $(_gcp1037_make_repo)
        conflict_sha=\$(git rev-parse source~1)
        skipf=\$(mktemp \"\${TMPDIR:-/tmp}/gcp_skip.XXXXXX\")
        printf '%s\n' \"\$conflict_sha\" > \"\$skipf\"
        export GCP_SCAN_SKIP_FILE=\"\$skipf\"
        printf 'y\n' | _gcp_scan main source >/dev/null 2>&1
        git cat-file -e HEAD:bar.txt && echo HAS_BAR
        git show HEAD:foo.txt
        git rev-parse -q --verify CHERRY_PICK_HEAD >/dev/null 2>&1 && echo PICK_ACTIVE || echo PICK_CLEAR
    "
    assert_success
    assert_output --partial "HAS_BAR"
    # foo.txt keeps main's content — the known-resolved edit was never applied.
    assert_output --partial "mainline"
    refute_output --partial "upstream"
    assert_output --partial "PICK_CLEAR"
}

@test "scan #1793: --author=all is rejected as an unknown option" {
    run_in_bash "
        $(_gcp1037_make_repo)
        _gcp_scan --author=all main source
    "
    assert_failure
    assert_output --partial "Unknown option: --author=all"
}

@test "scan #1039: abbreviated SHA token matches by prefix" {
    run_in_bash "
        $(_gcp1037_make_repo)
        conflict_short=\$(git rev-parse --short=8 source~1)
        skipf=\$(mktemp \"\${TMPDIR:-/tmp}/gcp_skip.XXXXXX\")
        printf '%s  # short form\n' \"\$conflict_short\" > \"\$skipf\"
        export GCP_SCAN_SKIP_FILE=\"\$skipf\"
        printf 'y\n' | _gcp_scan main source
    "
    assert_success
    assert_output --partial "Known-resolved (skipped): 1"
    refute_output --partial "Content-conflict (skipped)"
}

@test "scan #1040: glob/short tokens rejected at load (no all-commit silent skip)" {
    # gemini PR #1040 review: tokens are used unescaped as a `case` glob, so a
    # stray `*`/`?` or an over-short prefix must be rejected at load time — else
    # every commit would be silently skipped. The conflicting commit must still
    # be detected by Stage-1.6 (i.e. the wildcard did NOT silence it).
    run_in_bash "
        $(_gcp1037_make_repo)
        skipf=\$(mktemp \"\${TMPDIR:-/tmp}/gcp_skip.XXXXXX\")
        printf '%s\n' '*' '?' '0' 'zz12' '012' > \"\$skipf\"
        export GCP_SCAN_SKIP_FILE=\"\$skipf\"
        printf 'y\n' | _gcp_scan main source
    "
    assert_success
    # No token survived validation -> nothing skipped as known-resolved.
    refute_output --partial "Known-resolved (skipped)"
    # The real content conflict is still detected (wildcard did not silence it).
    assert_output --partial "Content-conflict (skipped): 1"
}

@test "scan #1040: --show-skip-list omits invalid tokens, keeps valid hex SHAs" {
    run_in_bash '
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        git init -q -b main
        skipf=$(mktemp "${TMPDIR:-/tmp}/gcp_skip.XXXXXX")
        printf "%s\n" "*" "0" "deadbeef" "ab12  # ok" > "$skipf"
        export GCP_SCAN_SKIP_FILE="$skipf"
        _gcp_scan main upstream/main --show-skip-list
    '
    assert_success
    assert_output --partial "deadbeef"
    assert_output --partial "ab12"
    # Wildcard and too-short token must not appear as registered SHAs.
    refute_output --partial " *"
}

# ---------------------------------------------------------------------------
# Issue #1215 — Stage-1.4b path-excluded skip list. A class of auto-generated
# commits (e.g. `chore(claude-plugin): sync manifest`) touches ONLY the
# machine-local plugin manifests, spawning an endless stream of new SHAs.
# Rather than registering each SHA (whack-a-mole), a PATH allowlist
# (git/config/gcp-scan-skip-paths.conf, override GCP_SCAN_SKIP_PATHS_FILE)
# silently drops any commit whose whole changed-file SET is a subset of the
# allowlist, counted under "Path-excluded (skipped)". A commit that also
# touches any other file still surfaces. Independent of and
# parallel to the SHA-based Stage-1.4.
#
# Fixture: main seeds both manifest files; source commit A modifies ONLY
# claude/plugin/plugins.json (pure manifest sync — the path-excluded case);
# source commit B adds an unrelated file AND modifies marketplaces.json (mixed
# — must surface and apply cleanly onto main).
# ---------------------------------------------------------------------------

_gcp_pathskip_make_repo() {
    cat <<'FIXTURE'
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Me" GIT_AUTHOR_EMAIL="me@me" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        mkdir -p claude/plugin
        printf 'v0\n' > claude/plugin/plugins.json
        printf 'v0\n' > claude/plugin/marketplaces.json
        git add claude/plugin/plugins.json claude/plugin/marketplaces.json \
            && git commit -qm "init"
        git checkout -q -b source
        # Commit A: pure manifest sync — touches ONLY plugins.json.
        printf 'v1\n' > claude/plugin/plugins.json \
            && git add claude/plugin/plugins.json \
            && git commit -qm "chore(claude-plugin): sync manifest"
        # Commit B: mixed — an unrelated file plus a manifest edit.
        echo real > unrelated.txt
        printf 'v1\n' > claude/plugin/marketplaces.json
        git add unrelated.txt claude/plugin/marketplaces.json \
            && git commit -qm "feat: real change"
        git checkout -q main
        skipf=$(mktemp "${TMPDIR:-/tmp}/gcp_skip_paths.XXXXXX")
        printf 'claude/plugin/plugins.json\nclaude/plugin/marketplaces.json\n' > "$skipf"
        export GCP_SCAN_SKIP_PATHS_FILE="$skipf"
FIXTURE
}

@test "bash: _gcp_scan_load_skip_paths private function exists" {
    run_in_bash "$GCP_SCAN_SRC"'declare -f _gcp_scan_load_skip_paths >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: _gcp_scan_is_path_excluded private function exists" {
    run_in_bash "$GCP_SCAN_SRC"'declare -f _gcp_scan_is_path_excluded >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "scan path-skip: pure manifest-sync commit skipped silently as path-excluded" {
    run_in_bash "
        $(_gcp_pathskip_make_repo)
        printf 'y\n' | _gcp_scan main source
    "
    assert_success
    # Counted as path-excluded in the Analysis Result.
    assert_output --partial "Path-excluded (skipped): 1"
    # The pure-manifest commit never surfaces — no subject, no conflict warning.
    refute_output --partial "sync manifest"
    refute_output --partial "CONFLICT"
    refute_output --partial "Resolve and run"
}

@test "scan path-skip: manifest+unrelated commit is NOT skipped (surfaces and applies)" {
    run_in_bash "
        $(_gcp_pathskip_make_repo)
        printf 'y\n' | _gcp_scan main source >/dev/null 2>&1
        git cat-file -e HEAD:unrelated.txt && echo HAS_UNRELATED
        git rev-parse -q --verify CHERRY_PICK_HEAD >/dev/null 2>&1 && echo PICK_ACTIVE || echo PICK_CLEAR
    "
    assert_success
    # The mixed commit was applied — its unrelated file is now in HEAD.
    assert_output --partial "HAS_UNRELATED"
    # Only the pure-manifest commit was path-excluded, not the mixed one.
    assert_output --partial "PICK_CLEAR"
}

@test "scan #1793: --author=<user> is rejected as an unknown option" {
    run_in_bash "
        $(_gcp_pathskip_make_repo)
        _gcp_scan --author=Me main source
    "
    assert_failure
    assert_output --partial "Unknown option: --author=Me"
}

@test "scan path-skip: --show-skip-paths prints entries, strips comments/blanks" {
    run_in_bash '
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        git init -q -b main
        skipf=$(mktemp "${TMPDIR:-/tmp}/gcp_skip_paths.XXXXXX")
        printf "claude/plugin/plugins.json  # inline reason\n# whole-line comment\n\nclaude/plugin/marketplaces.json\n" > "$skipf"
        export GCP_SCAN_SKIP_PATHS_FILE="$skipf"
        _gcp_scan main upstream/main --show-skip-paths
    '
    assert_success
    assert_output --partial "Path-excluded skip list"
    assert_output --partial "claude/plugin/plugins.json"
    assert_output --partial "claude/plugin/marketplaces.json"
    # Reasons / full-comment lines must not be emitted as path entries.
    refute_output --partial "whole-line comment"
    refute_output --partial "inline reason"
}

@test "scan path-skip: --show-skip-paths reports empty when no file registered" {
    run_in_bash '
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        git init -q -b main
        export GCP_SCAN_SKIP_PATHS_FILE="$repo/does-not-exist.conf"
        _gcp_scan main upstream/main --show-skip-paths
    '
    assert_success
    assert_output --partial "Path-excluded skip list"
    assert_output --partial "no skip-paths file"
}

@test "scan path-skip: comments and blank lines in the paths config are tolerated" {
    run_in_bash "
        $(_gcp_pathskip_make_repo)
        # Rewrite the config with comments and blanks interleaved.
        printf '# header comment\n\nclaude/plugin/plugins.json  # reason\n\n# trailing\nclaude/plugin/marketplaces.json\n' > \"\$skipf\"
        printf 'y\n' | _gcp_scan main source
    "
    assert_success
    # Parsing tolerates the noise -> the pure-manifest commit is still excluded.
    assert_output --partial "Path-excluded (skipped): 1"
    refute_output --partial "sync manifest"
}

# ---------------------------------------------------------------------------
# Issue #1134 — phantom commit: two independent defects.
#
# Bug A: the Stage-1 subject-dup cache used a fixed `git log -n 200` window, so
#   a twin whose subject sat beyond commit 200 was never matched. Since issue
#   #1136 the subject match is a candidate filter gated by patch-id, so a twin
#   with the SAME subject but DIFFERENT content is (correctly) a real commit and
#   is applied — never a phantom and never silently dropped, regardless of how
#   deep its same-subject counterpart sits in base history.
#
# Bug B: the Analysis-phase `while read … <<EOF` loops call git-forking helpers
#   without a `</dev/null` guard, so a helper whose git subprocess reads stdin
#   swallows the loop's remaining here-doc input and terminates the loop after
#   one iteration — dropping later commits from the analysis. The fix redirects
#   every in-loop subprocess from /dev/null.
# ---------------------------------------------------------------------------

@test "scan #1134/#1136 (Bug A): same-subject different-content twin deep in base history is applied, not dropped" {
    # main history places a same-subject twin ~205 commits below HEAD (past the
    # retired -n 200 window). Its source counterpart has a DIFFERENT patch (so
    # `git cherry` still lists it as missing) but the SAME subject. Subject alone
    # must not confirm a skip (issue #1136), so the commit is applied as real
    # content — no phantom, no silent data loss — no matter how deep the twin is.
    run_in_bash '
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        echo init > a.txt && git add a.txt && git commit -qm "init"
        git checkout -q -b source
        echo dupsrc > f2.txt && git add f2.txt && git commit -qm "shared old subject"
        git checkout -q main
        echo dupbase > onbase.txt && git add onbase.txt && git commit -qm "shared old subject"
        # Push the twin beyond the retired 200-commit window.
        i=0; while [ $i -lt 205 ]; do git commit -q --allow-empty -m "pad $i"; i=$((i + 1)); done
        printf "y\n" | _gcp_scan main source
        git cat-file -e HEAD:f2.txt 2>/dev/null && echo HAS_F2 || echo NO_F2
    '
    assert_success
    # The twin carries distinct content -> applied, never skipped as a dup.
    refute_output --partial "(duplicate subject)"
    assert_output --partial "1 applied, 0 skipped (dup), 0 deferred (conflict)"
    # Its payload must reach main — dropping it would be the #1136 data loss.
    assert_output --partial "HAS_F2"
}

@test "scan #1134 (Bug B): Analysis loop survives a helper whose subprocess drains stdin" {
    # Simulate the TTY/environment-dependent failure: the Stage-2 helper reads
    # its stdin (as a git plumbing call can). Without the `</dev/null` guard the
    # first call swallows the loop's here-doc and the loop exits after one
    # iteration, so only 1 of 2 survivors is counted. With the guard both are
    # processed -> both no-op -> count 0 -> "Nothing to do".
    run_in_bash "$GCP_SCAN_SRC"'
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        echo init > a.txt && git add a.txt && git commit -qm "init"
        git checkout -q -b source
        echo one > f1.txt && git add f1.txt && git commit -qm "feat one"
        echo two > f2.txt && git add f2.txt && git commit -qm "feat two"
        git checkout -q main
        # Override the Stage-2 helper: drain stdin like a stdin-reading git
        # subprocess, then report no-op so BOTH survivors must be counted.
        _gcp_scan_preflight_is_noop() { cat >/dev/null 2>&1; return 0; }
        _gcp_scan_run main source
    '
    assert_success
    assert_output --partial "Already in HEAD (no-op): 2"
    assert_output --partial "Nothing to do"
}

# ---------------------------------------------------------------------------
# Issue #1647 — scan at scale: 300+ candidates applied 0 commits and left a
# conflicted worktree. Two compounding defects:
#
#   A. The Stage-1.5/1.6 "precedent" guards built their pick_list membership set
#      from the ENTIRE list instead of the commits BEFORE the candidate in pick
#      order. With hundreds of candidates almost every conflicting file collided
#      with SOME later commit, so the guards were effectively disabled.
#   B. The execution loop aborted the whole remaining batch on the first
#      unpredicted conflict. Static prediction is an approximation, so at scale
#      one always slips through — and it took the other 356 picks down with it.
#      The default is now: roll the single commit back, defer it, keep going.
#      `--stop-on-conflict` restores the legacy all-or-nothing behavior.
#   C. Because the rollback runs --abort / reset --hard, the execution phase now
#      refuses to start on a dirty worktree (the Analysis phase is unaffected).
#   D. The summary reports the real deferred count and lists the deferred
#      commits under "Needs manual resolution"; a non-empty list exits 1.
# ---------------------------------------------------------------------------

_gcp1647_make_repo() {
    # Emits shell that builds the #1647 deferred-conflict fixture and cds in.
    #
    #   A "conf: top edit"    — touches conf.txt far from main's edit -> merges
    #                           cleanly, and acts as the pick_list PRECEDENT that
    #                           makes Stage-1.6 defer B's verdict.
    #   B "conf: bottom edit" — same line main changed -> a REAL conflict that
    #                           only surfaces at the actual cherry-pick.
    #   C "add clean.txt"     — an independent, conflict-free candidate AFTER B.
    cat <<'FIXTURE'
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp1647.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        printf 'l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\n' > conf.txt
        echo init > a.txt
        git add conf.txt a.txt && git commit -qm "init"
        git checkout -q -b source
        printf 'A1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\n' > conf.txt
        git add conf.txt && git commit -qm "conf: top edit"
        printf 'A1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nB10\n' > conf.txt
        git add conf.txt && git commit -qm "conf: bottom edit"
        echo clean > clean.txt && git add clean.txt && git commit -qm "add clean.txt"
        git checkout -q main
        printf 'l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nM10\n' > conf.txt
        git add conf.txt && git commit -qm "main: bottom edit"
FIXTURE
}

@test "scan #1647: a LATER pick_list commit is no precedent — verdict stays flagged (unit)" {
    # Defect A. The precedent guard must only count commits BEFORE the candidate
    # in pick order: the loop applies picks in order, so nothing after the
    # candidate can have changed HEAD's copy by the time the candidate is picked.
    # Pre-fix the whole list was scanned, so c2 (later) wrongly "covered"
    # conf.txt and c1's guaranteed conflict was deferred (rc=0, silent).
    run_in_bash "$GCP_SCAN_SRC
        repo=\"\$(mktemp -d \"\${TMPDIR:-/tmp}/gcp1647u.XXXXXX\")\"
        trap \"rm -rf \$repo\" EXIT
        cd \"\$repo\" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME=\"Me\" GIT_AUTHOR_EMAIL=\"me@me\" \
               GIT_COMMITTER_NAME=\"Test\" GIT_COMMITTER_EMAIL=\"t@t\"
        git init -q -b main
        printf 'A\nB\nC\n' > foo.txt && git add foo.txt && git commit -qm 'init'
        git checkout -q -b source
        printf 'A\nB2\nC\n' > foo.txt && git add foo.txt && git commit -qm 'B->B2'
        c1=\$(git rev-parse HEAD)
        # A LATER commit that also touches foo.txt — must NOT count as precedent.
        printf 'A\nB3\nC\n' > foo.txt && git add foo.txt && git commit -qm 'B2->B3'
        c2=\$(git rev-parse HEAD)
        git checkout -q main
        printf 'A\nBmain\nC\n' > foo.txt && git add foo.txt && git commit -qm 'main diverges'
        out=\$(_gcp_scan_predict_content_conflict \"\$c1\" \"\$c1
\$c2\"); rc=\$?
        echo \"rc=\$rc out=\$out\"
    "
    assert_success
    assert_output --partial "rc=1"
    assert_output --partial "foo.txt"
    refute_output --partial "rc=0"
}

@test "scan #1647: unpredicted conflict is deferred, batch continues, report lists it" {
    # Defect B + D. B's conflict is invisible to Stage-1.6 (precedent A covers
    # conf.txt) and to Stage-2 (it brings genuinely new content), so it only
    # surfaces at the real cherry-pick. The single commit is rolled back and the
    # batch keeps going: A and C still land, the sequencer is clean, and the
    # report names B under "Needs manual resolution" with a copy-pasteable line.
    run_in_bash "
        $(_gcp1647_make_repo)
        printf 'y\n' | _gcp_scan main source
        echo \"scan_rc=\$?\"
        git cat-file -e HEAD:clean.txt 2>/dev/null && echo HAS_CLEAN || echo NO_CLEAN
        # Plain-file test, not rev-parse (issue #1213 precedent).
        [ -f \"\$repo/.git/CHERRY_PICK_HEAD\" ] && echo CPH_PRESENT || echo CPH_MISSING
        git show HEAD:conf.txt
    "
    assert_output --partial "Deferred"
    assert_output --partial "conf.txt"
    assert_output --partial "rolled back, continuing with the rest"
    assert_output --partial "Needs manual resolution"
    assert_output --partial "git cherry-pick "
    assert_output --partial "gcp-scan-skip.conf"
    # 1 deferred is reported instead of the old hardcoded "0 conflicts".
    assert_output --partial "1 deferred (conflict)"
    refute_output --partial "0 conflicts"
    # The batch continued: the later clean candidate still landed.
    assert_output --partial "HAS_CLEAN"
    # Rollback verified — no sequencer state left behind.
    assert_output --partial "CPH_MISSING"
    # Unfinished work -> non-zero exit.
    assert_output --partial "scan_rc=1"
    # The precedent applied; the conflicting edit did not.
    assert_output --partial "A1"
    assert_output --partial "M10"
    refute_output --partial "B10"
}

@test "bash: _gcp_scan_cherry_pick_quiet private function exists" {
    run_in_bash "$GCP_SCAN_SRC"'declare -f _gcp_scan_cherry_pick_quiet >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "scan #1753: git's cherry-pick advice hints are suppressed, CONFLICT line kept" {
    # Issue #1753. The apply loop rolls a deferred conflict back itself, so git's
    # 5-line "hint: ... run git cherry-pick --continue/--skip/--abort" block is
    # advice the user cannot act on, duplicated right above the loop's own
    # `Deferred ... rolled back, continuing with the rest.` summary. Both
    # abort-the-batch exits print their own recovery line via
    # `_gcp_scan_report_conflict_stop`, so nothing actionable is lost.
    # advice.mergeConflict is forced ON in the fixture repo so the test cannot
    # pass vacuously on a machine that disabled it globally. Note that on
    # git < 2.45 that key does not gate this block at all — which is why the
    # fix filters `hint:` off the cherry-pick's stderr as well as setting it.
    run_in_bash "
        $(_gcp1647_make_repo)
        git config advice.mergeConflict true
        printf 'y\n' | _gcp_scan main source
        echo \"scan_rc=\$?\"
        ls .git/gcp-scan-cp-stderr >/dev/null 2>&1 && echo SCRATCH_LEFT || echo SCRATCH_CLEAN
    "
    # No scratch file is created at all: stderr is captured through an fd swap,
    # so there is nothing to leak on an interrupt mid-pick (PR #1755 review).
    assert_output --partial "SCRATCH_CLEAN"
    # The noise is gone.
    refute_output --partial "hint:"
    # The informative body lines survive — no information loss.
    assert_output --partial "CONFLICT (content)"
    assert_output --partial "conf.txt"
    # The loop's own summary still reports the deferral.
    assert_output --partial "rolled back, continuing with the rest"
    assert_output --partial "1 deferred (conflict)"
    assert_output --partial "scan_rc=1"
}

@test "scan #1753: hint filter survives color.advice=always (ANSI-prefixed hints)" {
    # PR #1755 review (agy + codex FOLLOW-UP, generalized). With
    # `color.advice=always` git prefixes every hint line with an ANSI SGR
    # escape, so a bare `^hint: ` anchor misses and all six lines leak through
    # — verified on git 2.43. The fix pins `-c color.advice=false` on the
    # cherry-pick, and `-c` on the command line outranks repo config, so the
    # setting below cannot defeat it.
    run_in_bash "
        $(_gcp1647_make_repo)
        git config advice.mergeConflict true
        git config color.advice always
        git config color.ui always
        printf 'y\n' | _gcp_scan main source
        echo \"scan_rc=\$?\"
    "
    refute_output --partial "hint:"
    assert_output --partial "CONFLICT (content)"
    assert_output --partial "rolled back, continuing with the rest"
    assert_output --partial "1 deferred (conflict)"
    assert_output --partial "scan_rc=1"
}

@test "scan #1647: --stop-on-conflict restores the legacy all-or-nothing abort" {
    # Defect B opt-out. With the flag the first unpredicted conflict aborts the
    # whole remaining batch exactly as before: the sequencer stays ACTIVE for the
    # user to resolve, and later candidates are never attempted.
    run_in_bash "
        $(_gcp1647_make_repo)
        printf 'y\n' | _gcp_scan main source --stop-on-conflict
        echo \"scan_rc=\$?\"
        git cat-file -e HEAD:clean.txt 2>/dev/null && echo HAS_CLEAN || echo NO_CLEAN
        [ -f \"\$repo/.git/CHERRY_PICK_HEAD\" ] && echo CPH_PRESENT || echo CPH_MISSING
    "
    assert_output --partial "Resolve and run"
    # #1753: git's hint block is filtered out now, so the sequencer is left
    # ACTIVE with only this message to recover from — it must name --abort too.
    assert_output --partial "git cherry-pick --abort"
    refute_output --partial "hint:"
    assert_output --partial "scan_rc=1"
    assert_output --partial "CPH_PRESENT"
    # Legacy behavior: the batch stopped, so the later candidate never applied.
    assert_output --partial "NO_CLEAN"
    refute_output --partial "rolled back, continuing with the rest"
}

@test "scan #1647: dirty worktree blocks execution BEFORE the confirmation prompt" {
    # Defect C. The rollback path runs --abort / reset --hard, so uncommitted
    # work must never be in the tree when the execution phase starts. The
    # read-only Analysis phase still runs to completion on a dirty tree (Stage-2
    # stashes/pops internally) — only the prompt + cherry-pick are refused.
    run_in_bash "
        $(_gcp1647_make_repo)
        echo localedit >> a.txt
        printf 'y\n' | _gcp_scan main source
        echo \"scan_rc=\$?\"
        grep -q localedit a.txt && echo EDIT_KEPT || echo EDIT_LOST
        git cat-file -e HEAD:clean.txt 2>/dev/null && echo HAS_CLEAN || echo NO_CLEAN
    "
    # Analysis phase still ran on the dirty tree.
    assert_output --partial "Analysis Result"
    assert_output --partial "Commit List"
    # Blocked before the y/N prompt, with stash guidance.
    refute_output --partial "Do you want to cherry-pick"
    assert_output --partial "git stash push -u"
    assert_output --partial "scan_rc=1"
    # Nothing was cherry-picked and the local edit is untouched.
    assert_output --partial "EDIT_KEPT"
    assert_output --partial "NO_CLEAN"
}

@test "scan #1649: an untracked file (not just a tracked edit) also blocks execution" {
    # Defect C follow-up (agy review, PR #1649): `git diff` / `git diff
    # --cached` never report untracked files, so the original precondition
    # missed this case entirely — an untracked file could survive into the
    # rollback path's `git clean -fd` and be deleted as if it were debris
    # from a failed pick. `git status --porcelain` covers it.
    run_in_bash "
        $(_gcp1647_make_repo)
        # This setting hides untracked files from a bare \`status --porcelain\`.
        git config status.showUntrackedFiles no
        echo scratch > untracked.txt
        printf 'y\n' | _gcp_scan main source
        echo \"scan_rc=\$?\"
        [ -f untracked.txt ] && echo UNTRACKED_KEPT || echo UNTRACKED_LOST
        git cat-file -e HEAD:clean.txt 2>/dev/null && echo HAS_CLEAN || echo NO_CLEAN
    "
    refute_output --partial "Do you want to cherry-pick"
    assert_output --partial "git stash push -u"
    assert_output --partial "scan_rc=1"
    assert_output --partial "UNTRACKED_KEPT"
    assert_output --partial "NO_CLEAN"
}

@test "scan #1649: untracked debris from a rolled-back conflict is cleaned up" {
    # Defect B follow-up (agy review, PR #1649 — "Assumption" flag): `--abort`
    # / `reset --hard` only restore TRACKED content. A failed cherry-pick that
    # brought a genuinely new file alongside its conflicting edit would
    # otherwise leave that file behind as untracked debris even after the
    # commit is correctly reported as deferred. Safe to `git clean -fd`
    # unconditionally here because defect C's precondition (previous two
    # tests) already refused to start on a tree with ANY pre-existing
    # untracked file.
    run_in_bash "
        repo=\"\$(mktemp -d \"\${TMPDIR:-/tmp}/gcp1649.XXXXXX\")\"
        trap \"rm -rf \$repo\" EXIT
        cd \"\$repo\" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME=\"Test\" GIT_AUTHOR_EMAIL=\"t@t\" \
               GIT_COMMITTER_NAME=\"Test\" GIT_COMMITTER_EMAIL=\"t@t\"
        git init -q -b main
        printf 'l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\n' > conf.txt
        echo init > a.txt
        git add conf.txt a.txt && git commit -qm 'init'
        git checkout -q -b source
        printf 'A1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\n' > conf.txt
        git add conf.txt && git commit -qm 'conf: top edit'
        # The conflicting commit ALSO brings a brand-new untracked-once-reverted file.
        printf 'A1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nB10\n' > conf.txt
        echo debris > debris.txt
        git add conf.txt debris.txt && git commit -qm 'conf: bottom edit + debris.txt'
        echo clean > clean.txt && git add clean.txt && git commit -qm 'add clean.txt'
        git checkout -q main
        printf 'l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nM10\n' > conf.txt
        git add conf.txt && git commit -qm 'main: bottom edit'
        printf 'y\n' | _gcp_scan main source
        echo \"scan_rc=\$?\"
        [ -e debris.txt ] && echo DEBRIS_PRESENT || echo DEBRIS_GONE
        git status --porcelain
    "
    assert_output --partial "Deferred"
    assert_output --partial "1 deferred (conflict)"
    assert_output --partial "scan_rc=1"
    # debris.txt travelled with the deferred commit — it must not survive
    # the rollback as orphaned untracked cruft.
    assert_output --partial "DEBRIS_GONE"
}

@test "scan #1649: a later commit depending on a deferred one applies silently — known limitation, surfaced only via Needs manual resolution" {
    # codex review, PR #1649 BLOCKER: static prediction cannot see semantic
    # dependencies across files, so a later commit that logically depends on
    # a deferred commit's content can still apply cleanly (git sees no
    # textual conflict) — the series is left semantically incomplete with no
    # error from git itself. This is an INHERENT limit of any
    # approximate-prediction + partial-automation design (the issue body
    # itself: "Stage-1.5/1.6 은 정적 근사이므로 이 규모에서 예측 실패는
    # 필연이다"), not a regression this PR introduces — a fully general fix
    # would require a real dependency-graph solver, out of scope here. This
    # test pins the CURRENT, documented behavior instead of leaving it an
    # undocumented gap: the dependent commit applies without complaint, but
    # the true culprit (the deferred commit carrying the missing prerequisite)
    # is still named correctly in "Needs manual resolution" — the mitigation
    # a human review of that section is expected to catch.
    run_in_bash "
        $(_gcp1647_make_repo)
        # D3 (a NEW commit after clean.txt) depends on helper content that
        # only D2 ('conf: bottom edit') would have introduced, but touches a
        # DIFFERENT file so git sees no conflict of its own.
        git checkout -q source
        echo 'source helper.sh' > caller.sh && git add caller.sh \
            && git commit -qm 'add caller.sh (depends on conf.txt content D2 would add)'
        git checkout -q main
        printf 'y\n' | _gcp_scan main source
        echo \"scan_rc=\$?\"
        # D2 ('conf: bottom edit') is the one that actually conflicted+deferred.
        git cat-file -e HEAD:caller.sh 2>/dev/null && echo HAS_CALLER || echo NO_CALLER
        git cat-file -e HEAD:clean.txt 2>/dev/null && echo HAS_CLEAN || echo NO_CLEAN
    "
    assert_output --partial "scan_rc=1"
    assert_output --partial "Needs manual resolution"
    # The KNOWN LIMITATION: caller.sh (semantically dependent on the deferred
    # commit) still applies — no error surfaces from that commit itself.
    assert_output --partial "HAS_CALLER"
    # The independent clean.txt candidate still applies too (batch continued).
    assert_output --partial "HAS_CLEAN"
    # The MITIGATION: the report still names the true deferred commit so a
    # human reviewing it can catch the dependency manually.
    assert_output --partial "conf: bottom edit"
    # The MITIGATION, strengthened (codex review, PR #1649 follow-up): the
    # report now explicitly warns to also check the commits that DID apply,
    # not just the deferred ones — closing the exact gap this test pins.
    assert_output --partial "Also review the commits that DID apply"
}

# ---------------------------------------------------------------------------
# Issue #1663 — alias immunity of the config snapshot/restore in
# `_gcp_scan_preflight_is_noop` (#1149 3차 재발).
#
# zsh expands aliases at PARSE time, so sourcing gcp_scan.sh while
# `alias cp='cp -i'` is active (shell-common/aliases/core.sh, loaded in
# zsh/main.zsh's aliases block — BEFORE the functions block) permanently imprints
# `cp -i` into the function body. The restore `cp` then blocks on an
# overwrite confirmation it can never receive on a non-TTY stdin, silently
# fails, and the conflict markers `cherry-pick -n` injected into the tracked
# git/.gitconfig survive — killing every subsequent git command through the
# [include] topology. `emulate -L sh` is run-time and cannot undo a
# parse-time expansion; only putting the word in an ARGUMENT position via
# `command` is structurally immune.
# ---------------------------------------------------------------------------

@test "alias-immunity #1663: lib/gcp_scan_*.sh have no bare cp/rm/mv command words" {
    # Static guard, so a future file-wide cleanup cannot drop the `command`
    # prefix again unnoticed.
    #
    # Rather than enumerate the shell separators a command word may follow —
    # an earlier attempt did, and missed `if cp`, `! rm`, `FOO=bar cp`, and
    # anything after `then`/`else`/`do` (agy + codex, PR #1686) — this inverts
    # the test: strip the call sites that ARE prefixed, then any surviving
    # cp/rm/mv word is by definition unprefixed, whatever precedes it.
    #
    # Comments are stripped QUOTE-AWARE (agy BLOCKER, PR #1686): a `#` only
    # opens a comment when it is outside double quotes and follows whitespace
    # or starts the line. Stripping every `#` onwards would swallow real code
    # after a `#` inside a string, and `${var#pattern}` expansions — both
    # would be silent false NEGATIVES, which is the one failure direction a
    # guard must not have. Prose such as `# ... rm -rf the temp dir` no longer
    # trips it.
    run bash -c '
        awk "{
            line = \$0; out = \"\"; inq = 0; n = length(line)
            for (i = 1; i <= n; i++) {
                c = substr(line, i, 1)
                if (c == \"\\\"\") inq = !inq
                if (c == \"#\" && !inq && (i == 1 || substr(line, i-1, 1) ~ /[ \t]/)) break
                out = out c
            }
            print out
        }" "$@" |
            sed "s/\\bcommand[[:space:]][[:space:]]*\\(cp\\|rm\\|mv\\)\\b/command_OK/g" |
            grep -nE "(^|[^[:alnum:]_./-])(cp|rm|mv)[[:space:]]" || true
    ' _ "${SHELL_COMMON}"/tools/custom/lib/gcp_scan_*.sh
    # No `assert_success`: the pipeline ends in `|| true` (grep exits 1 on the
    # expected no-match), so status is always 0. `assert_output ""` is the real
    # assertion, and it also catches a broken `sed`/`awk` — bats folds stderr
    # into $output.
    assert_output ""
}

@test "alias-immunity #1663: read-only ~/.gitconfig keeps its original mode across the probe" {
    # codex review, PR #1686. `cp -f` on the restore fixes the read-only
    # destination, but `-f` unlinks and recreates — so the new file takes the
    # SOURCE's mode. `mktemp` creates 0600, so a snapshot taken without `-p`
    # silently rewrites a 0444 ~/.gitconfig as 0600. Measured: 444 -> 600
    # without `-p`, 444 -> 444 with it.
    #
    # The assertion targets slot 1 (~/.gitconfig) deliberately. The tracked
    # git/.gitconfig (slot 2) cannot show this: the function ends in
    # `git reset --hard HEAD`, and git re-materializes a tracked file at its
    # own 644 whatever cp did — so slot 2 would pass with or without the fix.
    # Only the untracked slot 1 has cp as the last writer of its mode.
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp1149_make_repo)
        rm -f \"\$HOME/.gitconfig\"
        printf '[include]\n\tpath = %s/git/.gitconfig\n' \"\$repo\" > \"\$HOME/.gitconfig\"
        chmod 444 \"\$HOME/.gitconfig\"
        echo \"before=\$(stat -c %a \"\$HOME/.gitconfig\")\"
        _gcp_scan_preflight_is_noop \"\$side_sha\"; echo \"rc=\$?\"
        echo \"after=\$(stat -c %a \"\$HOME/.gitconfig\")\"
        grep -q '<<<<<<<' git/.gitconfig && echo MARKERS || echo NO_MARKERS
        grep -q 'mainvalue' git/.gitconfig && echo CONTENT_OK || echo CONTENT_LOST
    "
    assert_success
    assert_output --partial "before=444"
    # The mode survived the unlink+recreate (this is what `cp -p` buys).
    assert_output --partial "after=444"
    # And the corruption defence still holds on the tracked file.
    assert_output --partial "NO_MARKERS"
    assert_output --partial "CONTENT_OK"
}

@test "alias-immunity #1663: scan internals never load into an interactive zsh (#2155)" {
    # Since #2155 the scan runs as a bash child process, so zsh never parses
    # its body and no alias can be imprinted. Pin that: the real production
    # load order still defines the `cp -i` alias, yet none of the scan
    # internals exist in the shell. If they ever come back as sourced
    # functions, the parse-time imprint risk of #1663 returns with them.
    run_in_zsh "
        printf 'aliascp=%s\n' \"\${aliases[cp]}\"
        print -r -- \"loaded=\${+functions[_gcp_scan_preflight_is_noop]}\"
    "
    assert_output --partial "aliascp=cp -i"
    assert_output --partial "loaded=0"
}

# ---------------------------------------------------------------------------
# Issue #1666 — 'gcp help scan' advertised two behaviors the code no longer has.
#
#   1. "contiguous range -> bulk cherry-pick" was added by b69c9bf6 and made
#      false by f0c8eff8 (#913), which removed the range shortcut precisely so
#      the no-op merge-probe pre-flight could never be bypassed. Advertising it
#      teaches users the OPPOSITE of the tool's actual safety property.
#   2. "detects duplicates (same subject in base)" describes the pre-#1136
#      behavior. Since #1136 a subject match is only a CANDIDATE filter; a skip
#      is confirmed by `git patch-id --stable`, because skipping on subject
#      alone loses data when a repo reuses commit subjects.
#
# These tests pin the help rows to the real execution path in BOTH directions:
# the output test catches a stale help row, and the static test catches a
# reintroduced range pick that would make the (now honest) help row stale again.
# ---------------------------------------------------------------------------

@test "help #1666: 'gcp help scan' rows match the real scan behavior" {
    # One render, every property pinned against it — the file's convention for
    # "one output, several things to check" (see 'gcp help --list' above).
    # Each refute/assert names its own substring on failure, so a break still
    # points at the exact stale row.
    run_in_bash 'gcp help scan'
    assert_success

    # #913 removed the range shortcut, so the help must not advertise it.
    refute_output --partial "contiguous range"
    refute_output --partial "bulk cherry-pick"
    assert_output --partial "always individual cherry-pick"

    # The range is still PRINTED — as "cancel and do it yourself" guidance.
    # The help must say so, or a reader assumes the tool consumes it.
    assert_output --partial "manual hint"

    # Since #1136 a subject match is only a CANDIDATE filter; patch-id confirms.
    refute_output --partial "same subject in base"
    assert_output --partial "patch-id"
}

# The static half of the contract, in the two forms PR #1687's reviewers asked
# for. Neither claims to PROVE a range pick can never return — a range can be
# assembled anywhere, so no grep can (agy + codex both flagged exactly that
# assumption). What actually enforces the safety property is #913's per-commit
# no-op pre-flight; these guards catch the two shapes a reintroduction would
# most plausibly take, so the now-honest help row cannot go stale unnoticed.
#
# `assert_failure 1` (not a bare `assert_failure`) is load-bearing in both:
# grep answers 1 for a clean no-match but >= 2 for an error, and a bare
# assert_failure would read a broken guard as a pass (agy FOLLOW-UP). The
# explicit `[ -f ]` covers the one error `assert_failure 1` cannot see — in a
# pipeline the rightmost non-zero status wins, so a missing file still surfaces
# as the second grep's 1, not the first grep's 2.

@test "scan #1666: no executed cherry-pick carries git range syntax (any variable name)" {
    # Keyed on git's own spelling of a range — `A..B`, whatever holds it —
    # rather than on one variable name, which a reimplementation could rename
    # past (codex FOLLOW-UP). Only lines that actually RUN cherry-pick count:
    # the ux_* lines legitimately PRINT a range as a manual hint.
    local src="${DOTFILES_ROOT}/shell-common/tools/custom/lib/gcp_scan_run.sh"
    [ -f "$src" ] || fail "guard cannot run — source not found: $src"
    local exec_cp='(^|[;&|]|[[:space:]](then|do|if)[[:space:]]|![[:space:]]*)[[:space:]]*git cherry-pick'
    run bash -c "grep -nE '${exec_cp}' '${src%/*}'/gcp_scan_*.sh | grep -F '..'"
    assert_failure 1
}

@test "scan #1666: \$range_str is display-only — it never reaches an execution path" {
    # The narrower, name-keyed companion: every surviving mention of the
    # variable the tool actually uses must be its own assignment or an output
    # call.
    local src="${DOTFILES_ROOT}/shell-common/tools/custom/lib/gcp_scan_run.sh"
    [ -f "$src" ] || fail "guard cannot run — source not found: $src"
    run bash -c "grep 'range_str' '${src}' | grep -vE 'local range_str=|ux_bullet|ux_info'"
    assert_failure 1
}

@test "scan #2336: status output goes through ux_lib, never raw echo/printf" {
    # A captured value (`x=$(echo ... | wc -l)`) is data, not output, so only
    # echo/printf in statement position counts (`(` is deliberately not one).
    local src="${DOTFILES_ROOT}/shell-common/tools/custom/lib/gcp_scan_run.sh"
    [ -f "$src" ] || fail "guard cannot run — source not found: $src"
    run grep -nE '(^|[;&|){]|[[:space:]](then|else|do))[[:space:]]*(echo|printf)[[:space:]]' "$src"
    assert_failure 1
}

@test "scan #2336: all-conflict scan does not claim the commits are already applied" {
    run_in_bash '
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp_test.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        echo init > a.txt && git add a.txt && git commit -qm "init"
        git checkout -q -b source
        echo theirs > a.txt && git commit -qam "feat: theirs"
        git checkout -q main
        echo ours > a.txt && git commit -qam "main: ours"
        _gcp_scan main source
    '
    assert_success
    assert_output --partial "Content-conflict (skipped): 1"
    assert_output --partial "resolve them manually"
    refute_output --partial "already applied to"
}

# ---------------------------------------------------------------------------
# Issue #1759 — a duplicate block re-applied as a CLEAN append
#
# Both of Stage-2's verdict paths ask a textual question: "does the staged tree
# still differ from HEAD?" That is the right question when the commit's payload
# either landed identically (empty staged diff -> no-op) or collided (conflict
# -> the drift discriminator decides). It is the WRONG question when the payload
# already sits in HEAD at a DIFFERENT position: the merge then has no overlap to
# resolve, applies the hunk cleanly a second time, and leaves a non-empty staged
# diff that reads as real work.
#
# That shape is not hypothetical — it is what a cross-repo cherry-pick produces
# whenever the base-side copy of a block landed somewhere other than where the
# source commit put it. The reported case appended 54 lines to a bats file on
# every single scan (`1 file changed, 54 insertions(+)`), six copies deep,
# because the block was in HEAD but not where the commit expected it.
#
# `_gcp_scan_staged_is_duplicate_append` closes that path. It fires only on the
# narrowest shape that can BE a re-application — every staged path a plain
# modification, every hunk addition-only, and every added block already present
# verbatim and contiguously in HEAD's copy of that same file — so a commit that
# adds anything HEAD lacks, deletes anything, or adds a file keeps its "real
# work" verdict untouched. Contiguity (not the set membership #1177/#1688 use)
# is what keeps a coincidental line repeat out of the verdict, and the
# GCP_SCAN_DUP_BLOCK_MIN_LINES floor covers the rest.
# ---------------------------------------------------------------------------

_gcp1759_make_dup_append_repo() {
    # `source` appends block B to the END of the file. `main` already carries
    # that identical block, landed MID-file by an earlier cross-repo pick, so
    # the two insertions do not overlap: the cherry-pick applies cleanly and
    # appends a SECOND copy of B. Repeat the scan and it appends a third.
    #
    # main's landing commit reuses the source commit's SUBJECT — that is what
    # a cherry-pick does, and precondition 4 reads it as the evidence that
    # this payload already landed once.
    cat <<'FIXTURE'
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp1759.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        seq 1 12 | sed 's/^/L/' > f.txt && git add f.txt && git commit -qm "init"
        git checkout -q -b source
        printf 'B1\nB2\nB3\nB4\n' >> f.txt && git add f.txt && git commit -qm "append block B"
        src=$(git rev-parse HEAD)
        git checkout -q main
        { head -6 f.txt; printf 'B1\nB2\nB3\nB4\n'; tail -6 f.txt; } > n.txt && mv n.txt f.txt
        git add f.txt && git commit -qm "append block B"
FIXTURE
}

@test "bash: _gcp_scan_staged_is_duplicate_append private function exists" {
    run_in_bash "$GCP_SCAN_SRC"'declare -f _gcp_scan_staged_is_duplicate_append >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "preflight #1759: the reported shape really is a CLEAN apply, not a conflict" {
    # Pins the premise the fix rests on. If a future git resolved this as a
    # conflict instead, the clean-apply guard below would be dead code and the
    # drift discriminator (#1177/#1688) would own the case again.
    run_in_bash "
        $(_gcp1759_make_dup_append_repo)
        git cherry-pick -n \"\$src\" >/dev/null 2>&1; echo \"cp_rc=\$?\"
        git diff --cached --quiet && echo STAGED_EMPTY || echo STAGED_DIRTY
        git diff --cached --shortstat
        git reset --hard -q HEAD
    "
    assert_success
    assert_output --partial "cp_rc=0"
    assert_output --partial "STAGED_DIRTY"
    assert_output --partial "4 insertions(+)"
}

@test "preflight #1759: a cleanly re-applied duplicate block is absorbed as a no-op (0), non-destructive" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp1759_make_dup_append_repo)
        orig=\$(git rev-parse HEAD)
        echo localedit > untracked_note.txt
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"rc=\$?\"
        grep -q localedit untracked_note.txt 2>/dev/null && echo EDIT_KEPT || echo EDIT_LOST
        [ \"\$(git rev-parse HEAD)\" = \"\$orig\" ] && echo HEAD_SAME || echo HEAD_MOVED
        git rev-parse -q --verify CHERRY_PICK_HEAD >/dev/null 2>&1 && echo PICK_ACTIVE || echo PICK_CLEAR
    "
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "EDIT_KEPT"
    assert_output --partial "HEAD_SAME"
    assert_output --partial "PICK_CLEAR"
}

@test "preflight #1759: absorbing a duplicate append is announced, never silent" {
    # The #1177 direction: a commit dropped from the candidate list must leave
    # a trace naming the sha, so a wrong verdict is auditable rather than
    # invisible.
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp1759_make_dup_append_repo)
        _gcp_scan_preflight_is_noop \"\$src\"
    "
    assert_success
    assert_output --partial "duplicate append"
    assert_output --partial "f.txt"
}

@test "dup #1759: a genuinely new block is NOT a duplicate append (1)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        seq 1 12 | sed 's/^/L/' > f.txt && git add f.txt && git commit -qm 'seed'
        git checkout -q -b source
        printf 'N1\nN2\nN3\nN4\n' >> f.txt && git add f.txt && git commit -qm 'append new block'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=1"
}

@test "dup #1759: a commit that also DELETES is never absorbed (1)" {
    # Deletion is the #1177 data-loss direction — an addition-only staged diff
    # is a precondition, not a detail.
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        seq 1 12 | sed 's/^/L/' > f.txt && git add f.txt && git commit -qm 'seed'
        git checkout -q -b source
        printf 'B1\nB2\nB3\nB4\n' >> f.txt
        sed -i '3d' f.txt
        git add f.txt && git commit -qm 'append B and drop L3'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        { head -6 f.txt; printf 'B1\nB2\nB3\nB4\n'; tail -6 f.txt; } > n.txt && mv n.txt f.txt
        git add f.txt && git commit -qm 'append B and drop L3'
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=1"
}

@test "dup #1759: a block under the line floor is a coincidence, not a duplicate (1)" {
    # A one-line addition that happens to repeat an existing line is the
    # commonest false positive a contiguity test alone would accept. Routed
    # through the CLEAN apply path on purpose — main's edit sits at the head of
    # the file, far from the appended line, so nothing conflicts and the new
    # discriminator (not #1177's conflict-path one) owns the verdict.
    local fixture="
        $(_gcp903_make_repo)
        printf 'alpha\nbeta\ngamma\n' > f.txt && git add f.txt && git commit -qm 'seed'
        git checkout -q -b source
        printf '    return 0\n' >> f.txt && git add f.txt && git commit -qm 'append a lone return'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf 'alpha\nbeta\n    return 0\ngamma\n' > f.txt
        git add f.txt && git commit -qm 'append a lone return'
    "
    run_in_bash "$GCP_SCAN_SRC$fixture
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=1"

    # ...and it is the FLOOR that rejects it, not one of the other two
    # preconditions: the same fixture IS absorbed once the floor drops to 1.
    # Pins GCP_SCAN_DUP_BLOCK_MIN_LINES as a live knob — the phantom-commit
    # runbook sends users to it, so a default-only test would leave the
    # documented escape hatch unproven.
    run_in_bash "$GCP_SCAN_SRC$fixture
        GCP_SCAN_DUP_BLOCK_MIN_LINES=1
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=0"
}

@test "dup #1759: a commit that ADDS a file is never a duplicate append (1)" {
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        seq 1 12 | sed 's/^/L/' > f.txt && git add f.txt && git commit -qm 'seed'
        git checkout -q -b source
        printf 'B1\nB2\nB3\nB4\n' > new.txt && git add new.txt && git commit -qm 'add new file'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        printf 'B1\nB2\nB3\nB4\n' >> f.txt && git add f.txt && git commit -qm 'same lines, other file'
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=1"
}

@test "dup #1759: a mode-only change has no hunks and is never absorbed (1)" {
    # A non-empty staged diff with zero hunks would make "every added block is
    # already in HEAD" vacuously true.
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        printf 'echo hi\n' > s.sh && git add s.sh && git commit -qm 'add script'
        git checkout -q -b source
        chmod +x s.sh && git add s.sh && git commit -qm 'make it executable'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=1"
}

@test "dup #1759: an intentional repeat of an existing stanza is NOT absorbed (1)" {
    # PR #1760 review, codex BLOCKER + agy Assumption, independently: the
    # payload comparison alone cannot tell a duplicate RE-application from a
    # commit deliberately adding a second copy of an existing stanza, and
    # absorbing the latter is the #1177 data-loss direction. The diff shape
    # here is identical to the absorbed case above — only the SUBJECT differs,
    # which is exactly the signal precondition 4 reads.
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        seq 1 12 | sed 's/^/L/' > f.txt && git add f.txt && git commit -qm 'seed'
        git checkout -q -b source
        printf 'B1\nB2\nB3\nB4\n' >> f.txt
        git add f.txt && git commit -qm 'add a SECOND copy of the B stanza on purpose'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        { head -6 f.txt; printf 'B1\nB2\nB3\nB4\n'; tail -6 f.txt; } > n.txt && mv n.txt f.txt
        git add f.txt && git commit -qm 'introduce the B stanza'
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=1"
}

@test "dup #1759: multi-hunk — a SHORT hunk after a LONG one is judged on its own lines (0)" {
    # PR #1760 review, agy BLOCKER: claimed the awk leaves stale tail entries
    # in `b` when a hunk is shorter than its predecessor. It does leave them —
    # past `bn`, where block_ok never reads. This case and the next pin that
    # both verdicts come out right, so the claim stays disproved rather than
    # merely argued.
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        seq 1 30 | sed 's/^/L/' > f.txt && git add f.txt && git commit -qm 'seed'
        git checkout -q -b source
        { head -5 f.txt; printf 'P1\nP2\nP3\nP4\nP5\nP6\n'; tail -25 f.txt; printf 'Q1\nQ2\nQ3\n'; } > n.txt && mv n.txt f.txt
        git add f.txt && git commit -qm 'two blocks'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        { head -20 f.txt; printf 'P1\nP2\nP3\nP4\nP5\nP6\nQ1\nQ2\nQ3\n'; tail -10 f.txt; } > n.txt && mv n.txt f.txt
        git add f.txt && git commit -qm 'two blocks'
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=0"
}

@test "dup #1759: multi-hunk — one NEW short hunk keeps the whole commit visible (1)" {
    # The other half of the stale-array disproof: were the leftover tail of the
    # LONG first block still being compared, this short second hunk could match
    # on those stale lines and the commit would be wrongly absorbed.
    run_in_bash "$GCP_SCAN_SRC
        $(_gcp903_make_repo)
        seq 1 30 | sed 's/^/L/' > f.txt && git add f.txt && git commit -qm 'seed'
        git checkout -q -b source
        { head -5 f.txt; printf 'P1\nP2\nP3\nP4\nP5\nP6\n'; tail -25 f.txt; printf 'Z1\nZ2\nZ3\n'; } > n.txt && mv n.txt f.txt
        git add f.txt && git commit -qm 'two blocks'
        src=\$(git rev-parse HEAD)
        git checkout -q main
        { head -20 f.txt; printf 'P1\nP2\nP3\nP4\nP5\nP6\n'; tail -10 f.txt; } > n.txt && mv n.txt f.txt
        git add f.txt && git commit -qm 'two blocks'
        _gcp_scan_preflight_is_noop \"\$src\"; echo \"rc=\$?\"
    "
    assert_success
    assert_output --partial "rc=1"
}

@test "scan #1759: the re-application loop terminates — the dup is filtered in Analysis" {
    run_in_bash "
        $(_gcp1759_make_dup_append_repo)
        printf 'y\n' | _gcp_scan main source
    "
    assert_success
    assert_output --partial "Already in HEAD (no-op):"
}

# ---------------------------------------------------------------------------
# Issue #1795 — deferred (unpredicted conflict) commit cache
# ---------------------------------------------------------------------------

_gcp1795_make_repo() {
    # Builds a repo where 'source' has a commit that merges cleanly on initial main,
    # but conflicts unpredicted when cherry-picked, or we set up a commit that
    # hits a deferred conflict directly without precedent C changing HEAD.
    cat <<'FIXTURE'
        repo="$(mktemp -d "${TMPDIR:-/tmp}/gcp1795.XXXXXX")"
        trap "rm -rf $repo" EXIT
        cd "$repo" || exit 1
        export GIT_EDITOR=true GIT_AUTHOR_NAME="Test" GIT_AUTHOR_EMAIL="t@t" \
               GIT_COMMITTER_NAME="Test" GIT_COMMITTER_EMAIL="t@t"
        git init -q -b main
        printf 'l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\n' > conf.txt
        echo init > a.txt
        git add conf.txt a.txt && git commit -qm "init"
        git checkout -q -b source
        printf 'A1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\n' > conf.txt
        git add conf.txt && git commit -qm "conf: top edit"
        printf 'A1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nB10\n' > conf.txt
        git add conf.txt && git commit -qm "conf: bottom edit"
        git checkout -q main
        printf 'l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nM10\n' > conf.txt
        git add conf.txt && git commit -qm "main: bottom edit"
FIXTURE
}

@test "scan #1795: deferred commit is recorded in deferred cache on unpredicted conflict" {
    run_in_bash "
        $(_gcp1795_make_repo)
        cachef=\$(mktemp \"\${TMPDIR:-/tmp}/gcp_def.XXXXXX\")
        export GCP_SCAN_DEFERRED_FILE=\"\$cachef\"
        printf 'y\n' | _gcp_scan main source >/dev/null 2>&1
        head_sha=\$(git rev-parse HEAD)
        cat \"\$cachef\"
    "
    assert_success
    assert_output --partial "unpredicted conflict: conf.txt"
}

@test "scan #1795: 2nd scan with same HEAD skips deferred commit without retrying cherry-pick" {
    run_in_bash "
        $(_gcp1795_make_repo)
        cachef=\$(mktemp \"\${TMPDIR:-/tmp}/gcp_def.XXXXXX\")
        export GCP_SCAN_DEFERRED_FILE=\"\$cachef\"
        # 1st scan: top edit applies, bottom edit hits conflict, rolls back, recorded in cache
        printf 'y\n' | _gcp_scan main source >/dev/null 2>&1
        # 2nd scan: same HEAD, bottom edit is skipped in Analysis phase via deferred cache
        printf 'y\n' | _gcp_scan main source
    "
    assert_output --partial "Deferred-cached (skipped): 1"
    assert_output --partial "still deferred from previous attempt"
    refute_output --partial "Deferred "
}

@test "scan #1795: advancing HEAD invalidates deferred cache, candidate is re-probed" {
    run_in_bash "
        $(_gcp1795_make_repo)
        cachef=\$(mktemp \"\${TMPDIR:-/tmp}/gcp_def.XXXXXX\")
        export GCP_SCAN_DEFERRED_FILE=\"\$cachef\"
        # 1st scan: top edit applies, bottom edit records deferral against post-top-edit HEAD
        printf 'y\n' | _gcp_scan main source >/dev/null 2>&1
        # Reset conf.txt bottom to L10 so bottom edit can be attempted against new HEAD
        printf 'l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\n' > conf.txt
        git add conf.txt && git commit -qm 'revert bottom to l10'
        # 2nd scan: cache is invalidated because HEAD changed, candidate is attempted again
        printf 'y\n' | _gcp_scan main source
    "
    refute_output --partial "Deferred-cached (skipped)"
    refute_output --partial "still deferred from previous attempt"
    assert_output --partial "Cherry-picking "
}

@test "scan #1795: --show-deferred displays recorded cache entries" {
    run_in_bash "
        $(_gcp1795_make_repo)
        cachef=\$(mktemp \"\${TMPDIR:-/tmp}/gcp_def.XXXXXX\")
        export GCP_SCAN_DEFERRED_FILE=\"\$cachef\"
        printf 'y\n' | _gcp_scan main source >/dev/null 2>&1
        _gcp_scan main source --show-deferred
    "
    assert_success
    assert_output --partial "Deferred commit cache"
    assert_output --partial "base HEAD:"
}

