#!/usr/bin/env bats
# tests/bats/functions/git.bats
# Test git utility functions.

load '../test_helper'

setup() {
    setup_isolated_home
}

teardown() {
    teardown_isolated_home
}

# --- function existence ---

@test "bash: git_log function exists" {
    run_in_bash 'declare -f git_log >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: git_log_upstream function exists" {
    run_in_bash 'declare -f git_log_upstream >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: git_branch function exists" {
    run_in_bash 'declare -f git_branch >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: _gb_clean_local function exists" {
    run_in_bash 'declare -f _gb_clean_local >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: _gb_clean_remote function exists" {
    run_in_bash 'declare -f _gb_clean_remote >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: gb alias maps to git_branch" {
    run_in_bash 'alias gb | grep -q git_branch && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: gl alias exists" {
    run_in_bash 'alias gl'
    assert_success
    assert_output --partial "git-log"
}

# --- gb -D remote behavior (server-side deletion against a local bare remote) ---

@test "bash: gb -D remote deletes non-main branches on the remote server" {
    run_in_bash '
        tmp=$(mktemp -d)
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git push -q origin HEAD:docs/some-spec
        git push -q origin HEAD:wt/issue-318/1
        _gb_clean_remote -y origin >/dev/null 2>&1
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
        echo
        rm -rf "$tmp"
    '
    assert_success
    assert_output --partial "REMAINING: main"
    refute_output --partial "docs/some-spec"
    refute_output --partial "wt/issue-318/1"
}

@test "bash: gb -D remote keeps main and reports nothing to delete when only main exists" {
    run_in_bash '
        tmp=$(mktemp -d)
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        _gb_clean_remote -y origin
        rm -rf "$tmp"
    '
    assert_success
    assert_output --partial "No branches to delete"
}

@test "bash: gb -D remote deletes only my branches by default when authors differ" {
    run_in_bash '
        tmp=$(mktemp -d)
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email mine@t; git config user.name mine
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git checkout -q -b mine-branch
        git commit -q --allow-empty -m mine
        git push -q origin HEAD:mine-branch
        git config user.email other@t; git config user.name other
        git checkout -q -b other-branch main
        git commit -q --allow-empty -m other
        git push -q origin HEAD:other-branch
        git config user.email mine@t; git config user.name mine
        _gb_clean_remote -y origin >/dev/null 2>&1
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
        echo
        rm -rf "$tmp"
    '
    assert_success
    assert_output --partial "other-branch"
    refute_output --partial "mine-branch"
}

@test "bash: gb -D remote --all deletes other people's branches too" {
    run_in_bash '
        tmp=$(mktemp -d)
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email mine@t; git config user.name mine
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git checkout -q -b mine-branch
        git commit -q --allow-empty -m mine
        git push -q origin HEAD:mine-branch
        git config user.email other@t; git config user.name other
        git checkout -q -b other-branch main
        git commit -q --allow-empty -m other
        git push -q origin HEAD:other-branch
        git config user.email mine@t; git config user.name mine
        _gb_clean_remote --all -y origin >/dev/null 2>&1
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
        echo
        rm -rf "$tmp"
    '
    assert_success
    assert_output --partial "REMAINING: main"
    refute_output --partial "mine-branch"
    refute_output --partial "other-branch"
}

@test "bash: gb -D remote skips without prompting when nothing is mine" {
    run_in_bash '
        tmp=$(mktemp -d)
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email other@t; git config user.name other
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git checkout -q -b other-branch
        git commit -q --allow-empty -m other
        git push -q origin HEAD:other-branch
        git config user.email third@t; git config user.name third
        _gb_clean_remote origin </dev/null
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
        echo
        rm -rf "$tmp"
    '
    assert_success
    assert_output --partial "No branches of yours to delete"
    assert_output --partial "REMAINING: main other-branch"
}

@test "bash: gb -D remote deletes nothing and warns when user.email is unset" {
    run_in_bash '
        tmp=$(mktemp -d)
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git push -q origin HEAD:some-branch
        git config --unset user.email
        GIT_AUTHOR_EMAIL= GIT_COMMITTER_EMAIL= EMAIL= _gb_clean_remote origin </dev/null
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
        echo
        rm -rf "$tmp"
    '
    assert_success
    assert_output --partial "user.email is unset"
    assert_output --partial "REMAINING: main some-branch"
}

@test "zsh: gb -D remote deletes only my branches by default when authors differ" {
    run_in_zsh '
        tmp=$(mktemp -d)
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email mine@t; git config user.name mine
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git checkout -q -b mine-branch
        git commit -q --allow-empty -m mine
        git push -q origin HEAD:mine-branch
        git config user.email other@t; git config user.name other
        git checkout -q -b other-branch main
        git commit -q --allow-empty -m other
        git push -q origin HEAD:other-branch
        git config user.email mine@t; git config user.name mine
        _gb_clean_remote -y origin >/dev/null 2>&1
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
        echo
        rm -rf "$tmp"
    '
    assert_success
    assert_output --partial "other-branch"
    refute_output --partial "mine-branch"
}

@test "zsh: gb -D remote --all deletes other people's branches too" {
    run_in_zsh '
        tmp=$(mktemp -d)
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email mine@t; git config user.name mine
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git checkout -q -b mine-branch
        git commit -q --allow-empty -m mine
        git push -q origin HEAD:mine-branch
        git config user.email other@t; git config user.name other
        git checkout -q -b other-branch main
        git commit -q --allow-empty -m other
        git push -q origin HEAD:other-branch
        git config user.email mine@t; git config user.name mine
        _gb_clean_remote --all -y origin >/dev/null 2>&1
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
        echo
        rm -rf "$tmp"
    '
    assert_success
    assert_output --partial "REMAINING: main"
    refute_output --partial "mine-branch"
    refute_output --partial "other-branch"
}

@test "zsh: gb -D remote skips without prompting when nothing is mine" {
    run_in_zsh '
        tmp=$(mktemp -d)
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email other@t; git config user.name other
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git checkout -q -b other-branch
        git commit -q --allow-empty -m other
        git push -q origin HEAD:other-branch
        git config user.email third@t; git config user.name third
        _gb_clean_remote origin </dev/null
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
        echo
        rm -rf "$tmp"
    '
    assert_success
    assert_output --partial "No branches of yours to delete"
    assert_output --partial "REMAINING: main other-branch"
}

@test "zsh: gb -D remote deletes nothing and warns when user.email is unset" {
    run_in_zsh '
        tmp=$(mktemp -d)
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git push -q origin HEAD:some-branch
        git config --unset user.email
        GIT_AUTHOR_EMAIL= GIT_COMMITTER_EMAIL= EMAIL= _gb_clean_remote origin </dev/null
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
        echo
        rm -rf "$tmp"
    '
    assert_success
    assert_output --partial "user.email is unset"
    assert_output --partial "REMAINING: main some-branch"
}

@test "bash: gb -D <remote-name> hints 'gb -D remote' instead of failing silently" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git_branch -D origin
    '
    assert_failure
    assert_output --partial "is a remote, not a branch"
    assert_output --partial "gb -D remote origin"
}

@test "bash: gb -D <local-branch-name-matching-remote> still deletes the local branch" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git branch origin
        git_branch -D origin
    '
    assert_success
    assert_output --partial "Deleted branch origin"
}

@test "zsh: gb -D <remote-name> hints 'gb -D remote' instead of failing silently" {
    run_in_zsh '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git_branch -D origin
    '
    assert_failure
    assert_output --partial "is a remote, not a branch"
    assert_output --partial "gb -D remote origin"
}

# --- gb -D remotes/<remote>/<branch> single-branch remote deletion (#1781) ---

@test "bash: gb -D remotes/<remote>/<branch> deletes only that branch" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git push -q origin HEAD:wt/test/1
        git push -q origin HEAD:wt/test/2
        git_branch -D remotes/origin/wt/test/1 -y >/dev/null 2>&1
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
    '
    assert_success
    assert_output --partial "REMAINING: main wt/test/2"
    refute_output --partial "wt/test/1"
}

@test "bash: gb -D <remote>/<branch> short form deletes only that branch" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git push -q origin HEAD:fix/20260907-b78cb1a
        git_branch -D origin/fix/20260907-b78cb1a -y >/dev/null 2>&1
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
    '
    assert_success
    assert_output --partial "REMAINING: main"
    refute_output --partial "fix/20260907-b78cb1a"
}

@test "bash: gb -D remotes/<remote>/<branch> without -y prompts and aborts on no" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git push -q origin HEAD:wt/test/1
        echo n | git_branch -D remotes/origin/wt/test/1
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
    '
    assert_success
    assert_output --partial "REMAINING: main wt/test/1"
}

@test "bash: gb -D remotes/<bogus-remote>/<branch> falls back to passthrough (unknown remote)" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git_branch -D remotes/nope/some/branch
    '
    assert_failure
    assert_output --partial "not found"
}

@test "bash: gb -D <remote>/<branch> falls back to local delete when a local branch of that literal name exists" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git branch "origin/feature"
        git_branch -D origin/feature
    '
    assert_success
    assert_output --partial "Deleted branch"
}

@test "zsh: gb -D remotes/<remote>/<branch> deletes only that branch" {
    run_in_zsh '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git push -q origin HEAD:wt/test/1
        git push -q origin HEAD:wt/test/2
        git_branch -D remotes/origin/wt/test/1 -y >/dev/null 2>&1
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
    '
    assert_success
    assert_output --partial "REMAINING: main wt/test/2"
    refute_output --partial "wt/test/1"
}

# --- PR #1782 review fixes (#1781) ---

@test "bash: gb -D refuses to delete a protected remote main/master via the single-branch path" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git_branch -D origin/main -y
        gb_rc=$?
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
        exit "$gb_rc"
    '
    assert_failure
    assert_output --partial "Refusing to delete protected branch"
    assert_output --partial "REMAINING: main"
}

@test "bash: gb -D remotes/<remote>/<branch> detects a same-literal local branch even in the remotes/ long form" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git branch "origin/feature"
        git_branch -D remotes/origin/feature
    '
    assert_success
    assert_output --partial "Deleted branch"
}

@test "bash: gb -D <slash-branch> <extra-arg> passes through untouched (not misread as remote delete)" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git branch "origin/topic"
        git branch "other"
        git_branch -D origin/topic other
    '
    assert_success
    assert_output --partial "Deleted branch origin/topic"
    assert_output --partial "Deleted branch other"
}

@test "bash: gb -D <local-branch-name>/<local-branch-name> falls back without leaking -y to git branch -D" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main --bare "$tmp/remote.git"
        git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
        cd "$tmp/work"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git push -q origin HEAD:main
        git branch "origin/feature"
        git_branch -D origin/feature -y
    '
    assert_success
    assert_output --partial "Deleted branch"
    refute_output --partial "unknown switch"
}

# --- gb -D <remote>/<branch> when the server already dropped the branch (#2730) ---

# Clone $tmp/work with a tracking ref for wt/gone that the server has deleted.
_STALE_REF_SETUP='
    tmp=$(mktemp -d)
    trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
    git init -q -b main --bare "$tmp/remote.git"
    git clone -q "$tmp/remote.git" "$tmp/work" 2>/dev/null
    cd "$tmp/work"
    git config user.email t@t; git config user.name t
    git commit -q --allow-empty -m init
    git push -q origin HEAD:main HEAD:wt/live
    git commit -q --allow-empty -m unmerged
    git push -q origin HEAD:wt/gone
    git --git-dir="$tmp/remote.git" update-ref -d refs/heads/wt/gone
'

_assert_stale_ref_pruned() {
    "$1" "$_STALE_REF_SETUP"'
        git_branch -D remotes/origin/wt/gone </dev/null
        gb_rc=$?
        git rev-parse --verify --quiet refs/remotes/origin/wt/gone >/dev/null && echo REF-KEPT
        exit "$gb_rc"
    '
    assert_success
    assert_output --partial "already deleted"
    refute_output --partial "Permanently delete"
    refute_output --partial "REF-KEPT"
}

@test "bash: gb -D <remote>/<branch> prunes the stale ref without prompting when the server branch is gone" {
    _assert_stale_ref_pruned run_in_bash
}

@test "zsh: gb -D <remote>/<branch> prunes the stale ref without prompting when the server branch is gone" {
    _assert_stale_ref_pruned run_in_zsh
}

_assert_live_branch_confirmed() {
    "$1" "$_STALE_REF_SETUP"'
        echo y | git_branch -D origin/wt/live
        printf "REMAINING: "
        git ls-remote --heads "$tmp/remote.git" | sed "s#.*refs/heads/##" | sort | tr "\n" " "
        echo END
    '
    assert_success
    assert_output --partial "Permanently delete"
    assert_output --partial "REMAINING: main END"
}

@test "bash: gb -D <remote>/<branch> still confirms before deleting a live server branch" {
    _assert_live_branch_confirmed run_in_bash
}

@test "zsh: gb -D <remote>/<branch> still confirms before deleting a live server branch" {
    _assert_live_branch_confirmed run_in_zsh
}

_assert_unreachable_keeps_ref() {
    "$1" "$_STALE_REF_SETUP"'
        git remote set-url origin "$tmp/missing.git"
        git_branch -D origin/wt/gone -y
        gb_rc=$?
        git rev-parse --verify --quiet refs/remotes/origin/wt/gone >/dev/null && echo REF-KEPT
        exit "$gb_rc"
    '
    assert_failure
    assert_output --partial "Failed to delete"
    assert_output --partial "REF-KEPT"
}

@test "bash: gb -D <remote>/<branch> keeps the tracking ref when the remote is unreachable" {
    _assert_unreachable_keeps_ref run_in_bash
}

@test "zsh: gb -D <remote>/<branch> keeps the tracking ref when the remote is unreachable" {
    _assert_unreachable_keeps_ref run_in_zsh
}

_assert_unknown_branch_fails() {
    "$1" "$_STALE_REF_SETUP"'
        git_branch -D origin/wt/never </dev/null
    '
    assert_failure 1
    assert_output --partial "No branch 'wt/never' on remote 'origin'"
    refute_output --partial "Permanently delete"
}

@test "bash: gb -D <remote>/<branch> exits 1 when neither server branch nor tracking ref exists" {
    _assert_unknown_branch_fails run_in_bash
}

@test "zsh: gb -D <remote>/<branch> exits 1 when neither server branch nor tracking ref exists" {
    _assert_unknown_branch_fails run_in_zsh
}

_assert_push_url_branch_deleted() {
    "$1" "$_STALE_REF_SETUP"'
        git init -q -b main --bare "$tmp/fork.git"
        git remote set-url --push origin "$tmp/fork.git"
        git push -q origin HEAD:wt/forkonly
        git_branch -D origin/wt/forkonly -y
        printf "REMAINING: "
        git ls-remote --heads "$tmp/fork.git" | wc -l | tr -d " "
    '
    assert_success
    assert_output --partial "Deleted: origin/wt/forkonly"
    assert_output --partial "REMAINING: 0"
}

@test "bash: gb -D <remote>/<branch> checks the push URL, not the fetch URL" {
    _assert_push_url_branch_deleted run_in_bash
}

@test "zsh: gb -D <remote>/<branch> checks the push URL, not the fetch URL" {
    _assert_push_url_branch_deleted run_in_zsh
}

_assert_fetch_side_ref_kept() {
    "$1" "$_STALE_REF_SETUP"'
        git init -q -b main --bare "$tmp/fork.git"
        git remote set-url --push origin "$tmp/fork.git"
        git_branch -D origin/wt/live -y
        gb_rc=$?
        git rev-parse --verify --quiet refs/remotes/origin/wt/live >/dev/null && echo REF-KEPT
        exit "$gb_rc"
    '
    assert_failure
    refute_output --partial "already deleted"
    assert_output --partial "REF-KEPT"
}

@test "bash: gb -D <remote>/<branch> keeps the ref of a branch still live on the fetch URL" {
    _assert_fetch_side_ref_kept run_in_bash
}

@test "zsh: gb -D <remote>/<branch> keeps the ref of a branch still live on the fetch URL" {
    _assert_fetch_side_ref_kept run_in_zsh
}

@test "bash: gb -D <remote>/<branch> checks every push URL, not only the first" {
    run_in_bash "$_STALE_REF_SETUP"'
        git init -q -b main --bare "$tmp/fork.git"
        git push -q "$tmp/fork.git" HEAD:wt/gone
        git remote set-url --add --push origin "$tmp/remote.git"
        git remote set-url --add --push origin "$tmp/fork.git"
        echo n | git_branch -D origin/wt/gone
    '
    assert_success
    assert_output --partial "Permanently delete"
    refute_output --partial "already deleted"
}

@test "bash: gb -D <remote>/HEAD refuses instead of pruning the symbolic ref" {
    run_in_bash "$_STALE_REF_SETUP"'
        git remote set-head origin main
        git_branch -D origin/HEAD -y
        gb_rc=$?
        git symbolic-ref refs/remotes/origin/HEAD
        exit "$gb_rc"
    '
    assert_failure
    assert_output --partial "Refusing to delete"
    assert_output --partial "refs/remotes/origin/main"
}

# --- gb -D <name>: explicit names bypass keyword protection; typos get hints ---

@test "bash: gb -D <keyword-protected-branch> deletes it when named explicitly" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main "$tmp/w"; cd "$tmp/w"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git branch fix/symlink-backup-rollback
        git_branch -D fix/symlink-backup-rollback
        if git rev-parse --verify --quiet refs/heads/fix/symlink-backup-rollback >/dev/null; then echo STILL-THERE; fi
    '
    assert_success
    assert_output --partial "Deleted branch fix/symlink-backup-rollback"
    refute_output --partial "STILL-THERE"
}

@test "bash: gb -D <truncated-name> fails, suggests the full branch, deletes nothing" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main "$tmp/w"; cd "$tmp/w"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git branch fix/symlink-backup-rollback
        gb_rc=0
        git_branch -D fix/symlink-backup-rollbac || gb_rc=$?
        git rev-parse --verify --quiet refs/heads/fix/symlink-backup-rollback >/dev/null && echo KEPT
        exit "$gb_rc"
    '
    assert_failure
    assert_output --partial "Did you mean"
    assert_output --partial "gb -D fix/symlink-backup-rollback"
    assert_output --partial "KEPT"
}

@test "bash: gb -D <unmatched-name> prints no suggestions" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main "$tmp/w"; cd "$tmp/w"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git_branch -D nope
    '
    assert_failure
    refute_output --partial "Did you mean"
}

@test "bash: gb -D local hints how to delete keyword-protected branches" {
    run_in_bash '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main "$tmp/w"; cd "$tmp/w"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git branch wip-thing
        git_branch -D local
    '
    assert_success
    assert_output --partial "No local branches to delete"
    assert_output --partial "gb -D <branch>"
}

@test "zsh: gb -D <truncated-name> fails and suggests the full branch" {
    run_in_zsh '
        tmp=$(mktemp -d)
        trap "rm -rf \"$tmp\"" EXIT INT TERM HUP
        git init -q -b main "$tmp/w"; cd "$tmp/w"
        git config user.email t@t; git config user.name t
        git commit -q --allow-empty -m init
        git branch fix/symlink-backup-rollback
        git_branch -D fix/symlink-backup-rollbac
    '
    assert_failure
    assert_output --partial "gb -D fix/symlink-backup-rollback"
}

# --- git worktree functions ---

@test "bash: gwt function exists" {
    run_in_bash 'declare -f gwt >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: git_worktree_list function exists" {
    run_in_bash 'declare -f git_worktree_list >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: git_worktree_add function exists" {
    run_in_bash 'declare -f git_worktree_add >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: git_worktree_remove function exists" {
    run_in_bash 'declare -f git_worktree_remove >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

# --- git_ssh_check ---

@test "bash: git_ssh_check function exists" {
    run_in_bash 'declare -f git_ssh_check >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: git-ssh-check alias exists" {
    run_in_bash 'alias git-ssh-check'
    assert_success
}

# --- git_log output (in a git repo) ---

@test "bash: git_log produces output in git repo" {
    run_in_bash "cd '${DOTFILES_ROOT}' && git_log"
    assert_success
}

# --- git_log --author (#1863) ---

_author_repo_setup() {
    R="${BATS_TEST_TMPDIR}/r"
    git init -q "$R" && cd "$R" || return 1
    git -c user.name="Alice A" -c user.email=a@x commit -q --allow-empty -m by-alice
    git -c user.name="Bob B" -c user.email=b@x commit -q --allow-empty -m by-bob
}

@test "bash: gl --author filters to matching author" {
    _author_repo_setup
    run_in_bash "cd '$R' && git_log --author Alice"
    assert_success
    assert_output --partial "by-alice"
    refute_output --partial "by-bob"
}

@test "bash: gl -a --author=<name> and spaced value work" {
    _author_repo_setup
    run_in_bash "cd '$R' && git_log -a --author='Bob B'"
    assert_success
    assert_output --partial "by-bob"
    refute_output --partial "by-alice"
}

@test "bash: gl --author without value fails" {
    run_in_bash "git_log --author"
    assert_failure
    assert_output --partial "requires a value"
}

# --- zsh parity ---

@test "zsh: git_log function exists" {
    run_in_zsh 'declare -f git_log >/dev/null && echo ok'
    assert_success
}

@test "zsh: gwt function exists" {
    run_in_zsh 'declare -f gwt >/dev/null && echo ok'
    assert_success
}

@test "zsh: git_ssh_check function exists" {
    run_in_zsh 'declare -f git_ssh_check >/dev/null && echo ok'
    assert_success
}
