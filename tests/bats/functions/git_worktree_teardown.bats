#!/usr/bin/env bats
# tests/bats/functions/git_worktree_teardown.bats
# Real-workflow tests for `gwt teardown` against a fake origin + clone + worktree.
# Each test builds a bare remote and a local clone with a worktree branch,
# simulates the scenario, runs the function via run_in_bash, and asserts on
# both the command result and post-state (refs, branch existence).

load '../test_helper'

# ---------------------------------------------------------------------------
# Fake-repo helpers (run in the bats shell, NOT the run_in_bash subshell)
# ---------------------------------------------------------------------------

# Create: $ORIGIN (bare) <- $CLONE (main) -- $WORKTREE (wt/test/1)
_setup_fake_repo() {
    ORIGIN="$TEST_TEMP_HOME/origin.git"
    CLONE="$TEST_TEMP_HOME/clone"
    WORKTREE="$TEST_TEMP_HOME/clone-test-1"

    export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test \
           GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test

    git init --bare --initial-branch=main "$ORIGIN" >/dev/null
    git clone -q "$ORIGIN" "$CLONE"
    (
        cd "$CLONE"
        echo base > base.txt
        git add base.txt
        git commit -q -m "base"
        git push -q origin main
    )
    git -C "$CLONE" worktree add -q -b wt/test/1 "$WORKTREE" origin/main
}

# Advance origin/main by one commit (simulates a merged PR).
_advance_origin_main() {
    local helper="$TEST_TEMP_HOME/helper"
    rm -rf "$helper"
    git clone -q "$ORIGIN" "$helper"
    (
        cd "$helper"
        echo advance > advance.txt
        git add advance.txt
        git commit -q -m "advance"
        git push -q origin main
    )
    rm -rf "$helper"
    git -C "$CLONE" fetch -q origin
}

# Make clone's local main diverge from origin/main with a local-only commit.
_diverge_local_main() {
    (
        cd "$CLONE"
        git checkout -q main
        echo divergence > divergence.txt
        git add divergence.txt
        git commit -q -m "local-only"
        git checkout -q wt/test/1 2>/dev/null || true
    )
}

setup() {
    setup_isolated_home
    _setup_fake_repo
}

teardown() {
    unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
    teardown_isolated_home
}

# ---------------------------------------------------------------------------
# A/B/C: diagnosability + ff-only sync + strict exit on main-out-of-sync
# ---------------------------------------------------------------------------

@test "teardown: clean merged branch — ff-forwards local main to origin/main" {
    # Simulate: branch was merged into origin/main (HEAD of worktree is the base,
    # origin/main advanced ahead). Running teardown should succeed AND fast-forward
    # the clone's local main to origin/main.
    _advance_origin_main
    local origin_main_sha
    origin_main_sha="$(git -C "$CLONE" rev-parse origin/main)"

    run_in_bash "cd '$WORKTREE' && gwt teardown --force"
    assert_success

    # B: local main advanced to origin/main (via merge --ff-only)
    local after_main_sha
    after_main_sha="$(git -C "$CLONE" rev-parse main)"
    [ "$after_main_sha" = "$origin_main_sha" ]

    # Branch removed
    run git -C "$CLONE" rev-parse --verify --quiet wt/test/1
    assert_failure
}

@test "teardown: diverged local main — strict exit 1 (C-2) with actionable error" {
    # Local main has a commit not in origin/main. fetch --ff-only cannot succeed.
    # Teardown must exit non-zero and explain why.
    _diverge_local_main
    _advance_origin_main

    run_in_bash "cd '$WORKTREE' && gwt teardown --force"
    assert_failure
    # Must mention the actual failing command, not a misleading "network?"
    assert_output --partial "ff-only"
    refute_output --partial "network?"
}

@test "teardown: diverged local main — diagnostic shows ahead/behind counts (#1125)" {
    # 1 local-only commit ahead, 1 origin/main commit behind → the failure
    # message must quantify the divergence, not just say it happened.
    _diverge_local_main
    _advance_origin_main

    run_in_bash "cd '$WORKTREE' && gwt teardown --force 2>&1"
    assert_failure
    assert_output --partial "1 ahead, 1 behind"
    assert_output --partial "diverged from origin/main"
}

@test "teardown: fetch failure surfaces real stderr (A), not 'network?'" {
    # Point origin at a non-existent path so `git fetch origin` fails at step 1.
    git -C "$CLONE" remote set-url origin "$TEST_TEMP_HOME/does-not-exist.git"

    run_in_bash "cd '$WORKTREE' && gwt teardown --force 2>&1"
    # The error output must include something from git itself (e.g. 'does-not-exist'
    # or 'not a git repository' or 'could not read'), and must NOT reduce the
    # problem to a bare 'network?' blurb.
    refute_output --partial "Fetch failed (network?)"
    assert_output --partial "does-not-exist"
}

@test "teardown: no second network round-trip (B) — works after remote is gone" {
    # Advance origin/main, fetch once (teardown's own fetch does this), THEN
    # break the remote. If teardown tried a second fetch/pull it would fail.
    # With merge --ff-only against already-fetched origin/main it must still succeed.
    _advance_origin_main

    # Pre-fetch so origin/main is populated. Then remove the remote on disk.
    git -C "$CLONE" fetch -q origin
    rm -rf "$ORIGIN"

    local origin_main_sha
    origin_main_sha="$(git -C "$CLONE" rev-parse origin/main)"

    # Teardown's own `git fetch` will now fail (that's Bug A — it should report,
    # not silently eat it). It must still proceed to ff-only which works locally.
    run_in_bash "cd '$WORKTREE' && gwt teardown --force 2>&1"
    assert_success

    local after_main_sha
    after_main_sha="$(git -C "$CLONE" rev-parse main)"
    [ "$after_main_sha" = "$origin_main_sha" ]
}

# ---------------------------------------------------------------------------
# D/E/F: merge target = origin/main + actionable unpushed msg + quiet checkout
# ---------------------------------------------------------------------------

# Simulate a squash-merge of the worktree branch into origin/main.
# After this: origin/main contains the worktree's change under a different SHA.
_squash_merge_branch_into_origin_main() {
    # Record the worktree's work commit tree contents
    local wt_file wt_content
    wt_file="$1"
    wt_content="$2"

    local helper="$TEST_TEMP_HOME/squash-helper"
    rm -rf "$helper"
    git clone -q "$ORIGIN" "$helper"
    (
        cd "$helper"
        # Apply the same change as a single commit (squash equivalent)
        printf '%s\n' "$wt_content" > "$wt_file"
        git add "$wt_file"
        git commit -q -m "squash: merged via PR"
        git push -q origin main
    )
    rm -rf "$helper"
    git -C "$CLONE" fetch -q origin
}

@test "teardown: D — rebase-merged detection uses origin/main even when local main stale" {
    # 1. Worktree makes a commit with content X
    (
        cd "$WORKTREE"
        echo contentX > feature.txt
        git add feature.txt
        git commit -q -m "feat: X"
    )
    # 2. Simulate PR squash-merge: origin/main gets X under a new SHA
    _squash_merge_branch_into_origin_main feature.txt contentX

    # 3. Make LOCAL main diverge so ff-only fails — _gwt_branch_merged will be
    #    called with a stale local main. Without D fix, it compares patches
    #    against the stale local main (which lacks X) and misses the merge.
    _diverge_local_main

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    # Main sync fails (local diverged) so exit 1 per C-2. But branch delete
    # should still announce "rebase-merged" because origin/main contains the
    # branch's patches.
    assert_failure
    assert_output --partial "rebase-merged"
    refute_output --partial "force-deleted"
    refute_output --partial "not fully merged"
}

@test "teardown: E — unpushed-commits error shows ahead count and push hint" {
    # Worktree branch is ahead of origin/main but never pushed. No --force.
    (
        cd "$WORKTREE"
        echo a > a.txt && git add a.txt && git commit -q -m "a"
        echo b > b.txt && git add b.txt && git commit -q -m "b"
        echo c > c.txt && git add c.txt && git commit -q -m "c"
    )

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    # Must show how many commits are unpushed
    assert_output --partial "3"
    # Must suggest an actual push command the user can run
    assert_output --partial "git push"
    assert_output --partial "wt/test/1"
    # And still mention --force as the alternative
    assert_output --partial "--force"
}

@test "teardown: F — git checkout stdout noise ('Your branch is behind') suppressed" {
    # Make local main behind origin/main. git checkout main would normally print
    # "Your branch is behind 'origin/main' by 1 commits, and can be fast-forwarded."
    # to stdout (unsilenceable by 2>/dev/null). With `checkout -q` it's gone.
    _advance_origin_main

    run_in_bash "cd '$WORKTREE' && gwt teardown --force 2>&1"
    assert_success
    refute_output --partial "Your branch is behind"
    refute_output --partial "use \"git pull\""
}

# ---------------------------------------------------------------------------
# Issue #195: untracked-files pre-flight, stderr surfacing, cwd-on-failure
# ---------------------------------------------------------------------------

@test "teardown: untracked files block teardown with actionable guidance (no --force)" {
    # Put an untracked file inside the worktree — git worktree remove would
    # refuse with a swallowed stderr. The new pre-flight should catch it.
    printf 'stray\n' > "$WORKTREE/.DS_Store"

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    assert_output --partial "Untracked files present"
    # Actionable next-steps surface the three commands from the issue spec.
    assert_output --partial "git status --short"
    assert_output --partial "git clean -fd"
    assert_output --partial "gwt teardown --force"
    # Worktree and branch still exist — we refused cleanly.
    [ -d "$WORKTREE" ]
    run git -C "$CLONE" rev-parse --verify --quiet wt/test/1
    assert_success
}

@test "teardown: untracked files pass with --force and worktree is removed" {
    printf 'stray\n' > "$WORKTREE/.DS_Store"

    run_in_bash "cd '$WORKTREE' && gwt teardown --force 2>&1"
    assert_success
    # Worktree directory is gone and branch deleted.
    [ ! -d "$WORKTREE" ]
    run git -C "$CLONE" rev-parse --verify --quiet wt/test/1
    assert_failure
}

@test "teardown: failed remove surfaces git stderr + path (not just 'use --force')" {
    # Force the `git worktree remove` step to fail with a git-reported reason
    # by locking the worktree. The pre-flights pass (no dirty/untracked/
    # unpushed), so control reaches the remove call. Without the fix, stderr
    # is swallowed and the user sees only "Cannot remove worktree...".
    git -C "$CLONE" worktree lock --reason "held for test" "$WORKTREE"

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    # Path appears so the user knows WHICH worktree failed.
    assert_output --partial "$WORKTREE"
    # git's own reason is surfaced under a "git says:" header, not silenced.
    assert_output --partial "git says:"
    assert_output --partial "locked"
    # Next-action hints still render.
    assert_output --partial "Override: gwt teardown --force"

    # Cleanup: unlock so teardown doesn't leave the temp tree poisoned.
    git -C "$CLONE" worktree unlock "$WORKTREE" 2>/dev/null || true
}

# Helper: bootstrap a parent clone whose main branch carries one submodule,
# then create a worktree that has the submodule populated. Echoes the worktree
# path on stdout. Caller passes a unique branch+worktree suffix.
_setup_clone_with_submodule() {
    local suffix="$1"
    local sub_origin="$TEST_TEMP_HOME/sub-origin-$suffix.git"
    local sub_seed="$TEST_TEMP_HOME/sub-seed-$suffix"
    local sub_wt="$TEST_TEMP_HOME/clone-submodule-$suffix"

    git init --bare --initial-branch=main "$sub_origin" >/dev/null
    git clone -q "$sub_origin" "$sub_seed"
    (
        cd "$sub_seed"
        echo sub > sub.txt
        git add sub.txt
        git commit -q -m "sub-base"
        git push -q origin main
    )
    rm -rf "$sub_seed"

    (
        cd "$CLONE"
        git checkout -q main
        git -c protocol.file.allow=always submodule add "$sub_origin" "tests/bats/lib/bats-core-$suffix" >/dev/null
        git commit -q -m "add test submodule $suffix"
        git push -q origin main
    )

    git -C "$CLONE" worktree add -q -b "wt/submodule/$suffix" "$sub_wt" origin/main
    git -C "$sub_wt" -c protocol.file.allow=always submodule update --init --recursive >/dev/null
    printf '%s\n' "$sub_wt"
}

@test "teardown: submodule block triggers auto-recovery and removes worktree" {
    # Populated submodules block `git worktree remove`, but the parent worktree
    # already passed every dirty-state pre-flight, so retrying with --force
    # only authorizes dropping disposable submodule contents. Teardown should
    # do this automatically — no manual --force rerun.
    local sub_wt
    sub_wt="$(_setup_clone_with_submodule clean)"

    run_in_bash "cd '$sub_wt' && gwt teardown 2>&1"
    assert_success
    assert_output --partial "Submodules detected — retrying removal"
    [ ! -d "$sub_wt" ]
}

@test "teardown: on failure, cwd stays in the worktree (not main repo)" {
    # Same locked-worktree scenario as above. After teardown fails, the shell
    # should still be inside $WORKTREE so the user can `git status` without
    # having to cd back. Verify by echoing pwd from inside the same subshell
    # after the failing call.
    git -C "$CLONE" worktree lock --reason "held for test" "$WORKTREE"

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>/dev/null; printf 'CWD=%s\n' \"\$(pwd)\""
    # Function returned non-zero but we chained with ; so the subshell exits 0.
    assert_output --partial "CWD=$WORKTREE"

    git -C "$CLONE" worktree unlock "$WORKTREE" 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# Issue #236: Claude agent worktree locks
# ---------------------------------------------------------------------------

_dead_pid() {
    sh -c 'exit 0' &
    local pid="$!"
    wait "$pid"
    printf '%s\n' "$pid"
}

_worktree_lock_file() {
    local wt_path="$1"
    local git_dir
    git_dir="$(git -C "$wt_path" rev-parse --git-dir)"
    printf '%s/locked\n' "$git_dir"
}

@test "teardown: stale Claude agent lock is unlocked and removed without --force" {
    local stale_pid
    stale_pid="$(_dead_pid)"
    git -C "$CLONE" worktree lock --reason "claude agent agent-test (pid $stale_pid)" "$WORKTREE"

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_success
    assert_output --partial "Stale Claude agent lock detected"
    assert_output --partial "unlocking worktree"
    [ ! -d "$WORKTREE" ]
}

@test "teardown: live Claude agent lock requires --force and uses double force" {
    git -C "$CLONE" worktree lock --reason "claude agent agent-test (pid $$)" "$WORKTREE"

    run_in_bash "cd '$WORKTREE' && gwt teardown --force 2>&1"
    assert_success
    assert_output --partial "Removing Claude agent locked worktree (--force)"
    [ ! -d "$WORKTREE" ]
}

@test "teardown: live Claude agent lock without --force explains active session" {
    git -C "$CLONE" worktree lock --reason "claude agent agent-test (pid $$)" "$WORKTREE"

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    assert_output --partial "Claude agent lock is active"
    assert_output --partial "ps -p $$"
    assert_output --partial "gwt teardown --force"
    [ -d "$WORKTREE" ]

    git -C "$CLONE" worktree unlock "$WORKTREE" 2>/dev/null || true
}

@test "teardown: stale Claude agent lock is unlocked before dirty-worktree guidance" {
    local stale_pid lock_file
    stale_pid="$(_dead_pid)"
    git -C "$CLONE" worktree lock --reason "claude agent agent-test (pid $stale_pid)" "$WORKTREE"
    lock_file="$(_worktree_lock_file "$WORKTREE")"
    printf 'dirty\n' >>"$WORKTREE/base.txt"

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    assert_output --partial "Stale Claude agent lock detected"
    assert_output --partial "Uncommitted changes. Commit, stash, or use --force."
    [ -d "$WORKTREE" ]
    [ ! -f "$lock_file" ]

    git -C "$WORKTREE" checkout -- base.txt
}

# ---------------------------------------------------------------------------
# Issue #204: --all batch teardown
# ---------------------------------------------------------------------------

# Add N extra worktrees on top of the default wt/test/1 fixture.
# Each is rooted at $TEST_TEMP_HOME/clone-extra-<i> on branch wt/extra/<i>.
_add_extra_worktrees() {
    local count="$1" i
    for i in $(seq 1 "$count"); do
        git -C "$CLONE" worktree add -q -b "wt/extra/$i" \
            "$TEST_TEMP_HOME/clone-extra-$i" origin/main
    done
}

@test "teardown --all: from main repo tears down every linked worktree" {
    _add_extra_worktrees 2

    # Sanity: 4 worktrees total (main + wt/test/1 + 2 extras).
    [ "$(git -C "$CLONE" worktree list --porcelain | grep -c '^worktree ')" -eq 4 ]

    run_in_bash "cd '$CLONE' && gwt teardown --all --force 2>&1"
    assert_success
    assert_output --partial "Succeeded: 3"
    assert_output --partial "Failed:    0"
    assert_output --partial "All worktrees torn down."

    # Only main repo remains.
    [ "$(git -C "$CLONE" worktree list --porcelain | grep -c '^worktree ')" -eq 1 ]
    [ ! -d "$WORKTREE" ]
    [ ! -d "$TEST_TEMP_HOME/clone-extra-1" ]
    [ ! -d "$TEST_TEMP_HOME/clone-extra-2" ]

    # Branches deleted too.
    run git -C "$CLONE" rev-parse --verify --quiet wt/test/1
    assert_failure
    run git -C "$CLONE" rev-parse --verify --quiet wt/extra/1
    assert_failure
    run git -C "$CLONE" rev-parse --verify --quiet wt/extra/2
    assert_failure
}

# Issue #2023: zsh chpwd hooks (e.g. `mise activate`) fire on the subshell's
# `cd "$wt"` and print "not trusted" for every untrusted worktree mise.toml.
# The hook runs AT cd time, so MISE_NO_CONFIG must already be exported then.
# The `cd` wrapper stands in for the hook and logs what it would see.
@test "teardown --all: MISE_NO_CONFIG is exported before cd into each worktree (#2023)" {
    local log="$TEST_TEMP_HOME/cd-env.log"
    run_in_bash "cd() { case \"\$1\" in '$TEST_TEMP_HOME'/clone-*) printf '%s\n' \"\${MISE_NO_CONFIG-unset}\" >> '$log' ;; esac; builtin cd \"\$@\"; }
        cd '$CLONE' && gwt teardown --all --force 2>&1"
    assert_success
    [ "$(grep -c . "$log")" -ge 1 ]
    run grep -v '^1$' "$log"
    assert_failure
}

@test "teardown --all: short alias -a works the same as --all" {
    _add_extra_worktrees 1

    run_in_bash "cd '$CLONE' && gwt teardown -a --force 2>&1"
    assert_success
    assert_output --partial "Succeeded: 2"
}

@test "teardown --all: positional 'all' works the same as --all" {
    _add_extra_worktrees 1

    run_in_bash "cd '$CLONE' && gwt teardown all --force 2>&1"
    assert_success
    assert_output --partial "Succeeded: 2"
}

@test "teardown --all: from inside a worktree tears down self too" {
    _add_extra_worktrees 1

    # Run from inside one of the worktrees; --all should tear down everything,
    # including the cwd worktree.
    run_in_bash "cd '$WORKTREE' && gwt teardown --all --force 2>&1"
    assert_success
    assert_output --partial "Succeeded: 2"
    [ ! -d "$WORKTREE" ]
    [ ! -d "$TEST_TEMP_HOME/clone-extra-1" ]
}

@test "teardown --all: no extra worktrees prints info and exits 0" {
    # Tear down the default fixture first so only main remains.
    run_in_bash "cd '$WORKTREE' && gwt teardown --force 2>&1"
    assert_success

    run_in_bash "cd '$CLONE' && gwt teardown --all --force 2>&1"
    assert_success
    assert_output --partial "No worktrees to tear down."
}

@test "teardown --all: --keep-branch keeps branches" {
    _add_extra_worktrees 1

    run_in_bash "cd '$CLONE' && gwt teardown --all --force --keep-branch 2>&1"
    assert_success
    assert_output --partial "Succeeded: 2"

    # Worktrees gone, branches still exist.
    [ ! -d "$WORKTREE" ]
    [ ! -d "$TEST_TEMP_HOME/clone-extra-1" ]
    run git -C "$CLONE" rev-parse --verify --quiet wt/test/1
    assert_success
    run git -C "$CLONE" rev-parse --verify --quiet wt/extra/1
    assert_success
}

@test "teardown --all: best-effort — one failure does not abort the rest" {
    _add_extra_worktrees 2

    # Lock the first extra so its teardown fails. Other two should still run.
    git -C "$CLONE" worktree lock --reason "held for test" "$TEST_TEMP_HOME/clone-extra-1"

    run_in_bash "cd '$CLONE' && gwt teardown --all --force 2>&1"
    assert_failure
    assert_output --partial "Succeeded: 2"
    assert_output --partial "Failed:    1"
    assert_output --partial "clone-extra-1"

    # The two unlocked ones are gone.
    [ ! -d "$WORKTREE" ]
    [ ! -d "$TEST_TEMP_HOME/clone-extra-2" ]
    # The locked one survived.
    [ -d "$TEST_TEMP_HOME/clone-extra-1" ]

    git -C "$CLONE" worktree unlock "$TEST_TEMP_HOME/clone-extra-1" 2>/dev/null || true
}

@test "teardown --all: confirmation prompt rejects on default 'no'" {
    _add_extra_worktrees 1

    # Pipe an empty answer (defaults to N). Without --force the prompt fires.
    run_in_bash "cd '$CLONE' && printf '\n' | gwt teardown --all 2>&1"
    assert_failure
    assert_output --partial "Aborted."
    # Nothing was actually torn down.
    [ -d "$WORKTREE" ]
    [ -d "$TEST_TEMP_HOME/clone-extra-1" ]
}

@test "teardown --all: confirmation prompt proceeds on 'y'" {
    _add_extra_worktrees 1

    run_in_bash "cd '$CLONE' && printf 'y\n' | gwt teardown --all 2>&1"
    assert_success
    assert_output --partial "Succeeded: 2"
    [ ! -d "$WORKTREE" ]
    [ ! -d "$TEST_TEMP_HOME/clone-extra-1" ]
}

@test "teardown --all: --help mentions the new option" {
    run_in_bash "gwt teardown --help 2>&1"
    assert_success
    assert_output --partial "--all"
    assert_output --partial "tear down every non-main worktree"
}

@test "teardown (no --all) from main repo suggests --all in error" {
    # Backward-compat: bare 'gwt teardown' from main repo still errors,
    # but the error now points to --all as a way out.
    run_in_bash "cd '$CLONE' && gwt teardown 2>&1"
    assert_failure
    assert_output --partial "Not inside a worktree"
    assert_output --partial "gwt teardown --all"
}

# ---------------------------------------------------------------------------
# Issue #307: squash-merge with N>1 local commits + missing upstream
# ---------------------------------------------------------------------------

# Apply the same final tree as the worktree's N commits, but as a SINGLE
# commit on origin/main — the actual squash-merge shape that `git cherry`
# (patch-id 1:1) cannot detect.
_squash_merge_multi_into_origin_main() {
    local helper="$TEST_TEMP_HOME/squash-multi-helper"
    rm -rf "$helper"
    git clone -q "$ORIGIN" "$helper"
    (
        cd "$helper"
        echo a > a.txt
        echo b > b.txt
        echo c > c.txt
        git add a.txt b.txt c.txt
        git commit -q -m "squash: merged via PR (3 commits collapsed)"
        git push -q origin main
    )
    rm -rf "$helper"
    git -C "$CLONE" fetch -q origin
}

@test "teardown: squash-merged worktree (N>1 local commits) is safe without --force" {
    # Worktree has 3 distinct commits never pushed. origin/main gains a single
    # squash commit that materially equals the worktree's tree. Pre-fix:
    # _gwt_commits_safe rejects via git cherry (3 patch-ids vs 1) and blocks
    # teardown. Post-fix: tree equivalence (`git diff origin/main HEAD` is
    # empty) recognizes safety AND _gwt_branch_merged announces rebase-merged
    # so the branch is also cleaned up.
    (
        cd "$WORKTREE"
        # `git worktree add -b ... origin/main` auto-tracks origin/main; clear
        # it to faithfully reproduce the never-pushed worktree from issue #307.
        git branch --unset-upstream 2>/dev/null || true
        echo a > a.txt && git add a.txt && git commit -q -m "a"
        echo b > b.txt && git add b.txt && git commit -q -m "b"
        echo c > c.txt && git add c.txt && git commit -q -m "c"
    )
    _squash_merge_multi_into_origin_main

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_success
    assert_output --partial "rebase-merged"
    [ ! -d "$WORKTREE" ]
    run git -C "$CLONE" rev-parse --verify --quiet wt/test/1
    assert_failure
}

# ---------------------------------------------------------------------------
# Issue #315: PR #307 follow-up — squash-merge then origin/main progresses
# ---------------------------------------------------------------------------

# Push another commit to origin/main that overlaps the squashed change so
# tree-equivalence and patch-id BOTH break — the conditions that defeat
# PR #307's local-only checks. <overlap_file>:<new_content> is what changes.
_progress_origin_main_overlapping() {
    local overlap_file="$1" new_content="$2"
    local helper="$TEST_TEMP_HOME/progress-helper"
    rm -rf "$helper"
    git clone -q "$ORIGIN" "$helper"
    (
        cd "$helper"
        printf '%s\n' "$new_content" > "$overlap_file"
        echo extra > extra.txt
        git add "$overlap_file" extra.txt
        git commit -q -m "progress: another PR merged on top of squash"
        git push -q origin main
    )
    rm -rf "$helper"
    git -C "$CLONE" fetch -q origin
}

# Stub `gh` for the consolidated `gh pr view <branch> --json state,mergeCommit,...
# --jq '.state + " " + (.mergeCommit?.oid // "")'` invocation _gwt_pr_merged_into
# now uses (PR #316 review). MOCK_GH_MERGE_SHA unset → emit empty merge_sha so
# the helper's negative-path test exercises the "no merge commit" branch.
# The dotfiles shell init does not call `gh`, so unhandled invocations are real
# test bugs and exit 1 (same discipline as tests/bats/tools/setup_kanban_board.bats).
_install_gh_mock() {
    local mock_bin="$TEST_TEMP_HOME/mock-bin"
    mkdir -p "$mock_bin"
    cat >"$mock_bin/gh" <<'GH_EOF'
#!/usr/bin/env bash
if [ "$1" = "pr" ] && [ "$2" = "view" ]; then
    # PR head: the local tip unless the test says otherwise.
    printf 'MERGED %s %s\n' "${MOCK_GH_MERGE_SHA:-}" \
        "${MOCK_GH_HEAD_SHA:-$(git rev-parse wt/test/1)}"
    exit 0
fi
printf 'Unhandled gh invocation: %s\n' "$*" >&2
exit 1
GH_EOF
    chmod +x "$mock_bin/gh"
    export PATH="$mock_bin:$PATH"
}

@test "teardown: PR-merged + origin/main progressed past squash — safe via gh PR signal (issue #315)" {
    # Issue #315 follow-up to PR #307. PR #307's tree-equivalence check works
    # only while origin/main is *exactly* at the squash commit. Once another
    # PR merges on top with overlapping changes, tree-equivalence AND
    # patch-id both fail — but the PR is still genuinely merged. Trust the
    # same `gh pr view` signal `gwt status` already uses.
    (
        cd "$WORKTREE"
        git branch --unset-upstream 2>/dev/null || true
        echo a > a.txt && git add a.txt && git commit -q -m "a"
        echo b > b.txt && git add b.txt && git commit -q -m "b"
        echo c > c.txt && git add c.txt && git commit -q -m "c"
    )
    _squash_merge_multi_into_origin_main

    # Capture the squash commit SHA — this is what GitHub's mergeCommit.oid
    # would return for the (mocked) PR. Read from CLONE so we do not have to
    # re-fetch into WORKTREE before the assertions below.
    local squash_sha
    squash_sha="$(git -C "$CLONE" rev-parse origin/main)"

    # Advance origin/main past the squash with overlapping changes — this is
    # exactly what defeats PR #307's local-only checks.
    _progress_origin_main_overlapping a.txt "a-progressed-by-other-pr"

    # Sanity: confirm both local-only signals are now broken. If either
    # accidentally still detects "safe", this test no longer exercises #315.
    run git -C "$WORKTREE" diff --quiet origin/main HEAD
    assert_failure
    run bash -c "git -C '$WORKTREE' cherry origin/main HEAD | grep -q '^+'"
    assert_success

    _install_gh_mock
    export MOCK_GH_MERGE_SHA="$squash_sha"

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_success
    assert_output --partial "rebase-merged"
    [ ! -d "$WORKTREE" ]
    run git -C "$CLONE" rev-parse --verify --quiet wt/test/1
    assert_failure
}

@test "teardown: PR found only in origin's repo is safe without --force (#2650)" {
    (
        cd "$WORKTREE"
        git branch --unset-upstream 2>/dev/null || true
        echo a > a.txt && git add a.txt && git commit -q -m "a"
        echo b > b.txt && git add b.txt && git commit -q -m "b"
        echo c > c.txt && git add c.txt && git commit -q -m "c"
    )
    _squash_merge_multi_into_origin_main
    export MOCK_GH_MERGE_SHA
    MOCK_GH_MERGE_SHA="$(git -C "$CLONE" rev-parse origin/main)"
    _progress_origin_main_overlapping a.txt "a-progressed-by-other-pr"

    # origin reads as a github.com URL but still fetches from the local bare repo.
    git -C "$CLONE" config "url.$ORIGIN.insteadOf" https://github.com/acme/app.git
    git -C "$CLONE" remote set-url origin https://github.com/acme/app.git

    _install_gh_mock
    mv "$TEST_TEMP_HOME/mock-bin/gh" "$TEST_TEMP_HOME/mock-bin/gh-any"
    cat >"$TEST_TEMP_HOME/mock-bin/gh" <<'GH_EOF'
#!/usr/bin/env bash
case "${GH_HOST:-} $* " in
    "github.com "*" --repo acme/app "*) exec gh-any "$@" ;;
esac
echo "no pull requests found" >&2
exit 1
GH_EOF
    chmod +x "$TEST_TEMP_HOME/mock-bin/gh"

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_success
    assert_output --partial "rebase-merged"
    [ ! -d "$WORKTREE" ]
}

@test "teardown: rebase-merged branch ending in an empty commit is safe without --force (#2650)" {
    (
        cd "$WORKTREE"
        git branch --unset-upstream 2>/dev/null || true
        echo contentX > feature.txt && git add feature.txt && git commit -q -m "feat: X"
        git commit -q --allow-empty -m "trigger CI"
    )
    _squash_merge_branch_into_origin_main feature.txt contentX
    _advance_origin_main

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_success
    assert_output --partial "rebase-merged"
    [ ! -d "$WORKTREE" ]
    run git -C "$CLONE" rev-parse --verify --quiet wt/test/1
    assert_failure
}

@test "teardown: merged PR of an earlier branch with the same name does not make new commits safe (#2650)" {
    # wt/<name>/<N> is reused after teardown; the old PR is still MERGED.
    export MOCK_GH_MERGE_SHA MOCK_GH_HEAD_SHA
    MOCK_GH_MERGE_SHA="$(git -C "$CLONE" rev-parse origin/main)"
    MOCK_GH_HEAD_SHA="$MOCK_GH_MERGE_SHA"
    (
        cd "$WORKTREE"
        git branch --unset-upstream 2>/dev/null || true
        echo new > new.txt && git add new.txt && git commit -q -m "new work"
    )
    _install_gh_mock

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    assert_output --partial "are not in origin/main"
    [ -d "$WORKTREE" ]
}

@test "teardown: PR-merged signal ignored when merge_commit not in main_ref (issue #315)" {
    # Defensive: if gh reports MERGED but the merge_commit is unreachable
    # from origin/main (e.g. a typo SHA, wrong remote, unfetched), the helper
    # must NOT mark commits safe — we'd rather fall back to the existing
    # error path than discard real work.
    (
        cd "$WORKTREE"
        git branch --unset-upstream 2>/dev/null || true
        echo a > a.txt && git add a.txt && git commit -q -m "a"
        echo b > b.txt && git add b.txt && git commit -q -m "b"
    )

    _install_gh_mock
    # Bogus SHA shape (40 hex zeros) — not present anywhere in this repo.
    export MOCK_GH_MERGE_SHA="0000000000000000000000000000000000000000"

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    assert_output --partial "are not in origin/main"
}

@test "teardown: unpushed-commits report renders 'upstream: (none)' on one line" {
    # Reproduce the noisy two-line render from issue #307: when no upstream is
    # set, `git rev-parse --abbrev-ref '@{u}'` exits non-zero AND prints the
    # literal "@{u}" to stdout, which used to leak into the error message.
    (
        cd "$WORKTREE"
        # `git worktree add -b ... origin/main` auto-tracks origin/main; clear
        # it so @{u} is genuinely unset like the real never-pushed scenario.
        git branch --unset-upstream 2>/dev/null || true
        echo unpushed > unpushed.txt && git add unpushed.txt && git commit -q -m "unpushed"
    )

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    assert_output --partial "upstream: (none)"
    refute_output --partial "upstream: @{u}"
}

# ---------------------------------------------------------------------------
# Issue #968: auto-restore repositoryformatversion after last worktree gone
# ---------------------------------------------------------------------------

@test "teardown: last worktree removal restores repositoryformatversion to 0" {
    # Simulate the broken state: git worktree add writes version=1 +
    # extensions.worktreeConfig. After teardown of the only linked worktree
    # these must be restored so gitstatusd v1.5.4 re-recognises the repo.
    git -C "$CLONE" config core.repositoryformatversion 1
    git -C "$CLONE" config extensions.worktreeConfig true

    _advance_origin_main

    run_in_bash "cd '$WORKTREE' && gwt teardown --force 2>&1"
    assert_success

    [ "$(git -C "$CLONE" config core.repositoryformatversion)" = "0" ]
    run git -C "$CLONE" config extensions.worktreeConfig
    assert_failure
}

@test "teardown: non-last worktree removal leaves repositoryformatversion=1" {
    # If another linked worktree still exists after this teardown, the
    # format must stay at 1 (the remaining worktree still needs it).
    git -C "$CLONE" config core.repositoryformatversion 1
    git -C "$CLONE" config extensions.worktreeConfig true

    local extra="$TEST_TEMP_HOME/clone-extra-968"
    git -C "$CLONE" worktree add -q -b wt/extra/968 "$extra" origin/main

    _advance_origin_main

    run_in_bash "cd '$WORKTREE' && gwt teardown --force 2>&1"
    assert_success

    [ "$(git -C "$CLONE" config core.repositoryformatversion)" = "1" ]

    git -C "$CLONE" worktree remove --force "$extra" 2>/dev/null || true
    git -C "$CLONE" branch -D wt/extra/968 2>/dev/null || true
}

@test "teardown: other active extensions — keeps repositoryformatversion=1 after last worktree" {
    # If the repo uses another extension (e.g. preciousObjects), the format
    # version must stay at 1 even after the last linked worktree is gone.
    #
    # NB: use preciousObjects, NOT objectFormat=sha256. The clone's objects
    # are SHA-1, so declaring extensions.objectFormat=sha256 makes git read
    # the SHA-1 index as SHA-256 and abort with
    #   fatal: unknown index entry format 0x45450000
    # on the very next git operation (issue #1166). preciousObjects is a
    # storage-agnostic extension that satisfies the same code path
    # (git_worktree.sh keeps version=1 while any extensions.* key remains)
    # without corrupting the repo.
    git -C "$CLONE" config core.repositoryformatversion 1
    git -C "$CLONE" config extensions.worktreeConfig true
    git -C "$CLONE" config extensions.preciousObjects true

    _advance_origin_main

    run_in_bash "cd '$WORKTREE' && gwt teardown --force 2>&1"
    assert_success

    # worktreeConfig removed, but version stays 1 due to preciousObjects.
    run git -C "$CLONE" config extensions.worktreeConfig
    assert_failure
    [ "$(git -C "$CLONE" config core.repositoryformatversion)" = "1" ]
    # Pin the *cause*, not just the effect: the other extension must survive
    # teardown — otherwise a bug that drops preciousObjects while leaving
    # version=1 would slip through (codex review, PR #1172).
    [ "$(git -C "$CLONE" config extensions.preciousObjects)" = "true" ]

    git -C "$CLONE" config --unset extensions.preciousObjects 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# Issue #1835: --all --recursive across sibling repos under $PWD
# ---------------------------------------------------------------------------

# Create bare origin + clone at "$MULTI/<name>" (name may contain spaces).
_make_multi_repo() {
    local name="$1"
    git init -q --bare --initial-branch=main "$TEST_TEMP_HOME/origins/$name.git"
    git clone -q "$TEST_TEMP_HOME/origins/$name.git" "$MULTI/$name" 2>/dev/null
    (
        cd "$MULTI/$name"
        echo base > base.txt
        git add base.txt
        git commit -q -m "base"
        git push -q origin main
    )
}

# $MULTI layout:
#   alpha/              main repo, 2 worktrees: sibling alpha-claude-1 + alpha-claude-2
#   alpha-claude-1/     linked worktree (.git is a file)
#   alpha-claude-2/     linked worktree
#   repo b/             main repo (space in name), 1 worktree outside $MULTI
#   gamma/              main repo, no worktrees
_setup_multi() {
    MULTI="$TEST_TEMP_HOME/multi"
    mkdir -p "$MULTI" "$TEST_TEMP_HOME/origins"
    _make_multi_repo alpha
    _make_multi_repo "repo b"
    _make_multi_repo gamma
    git -C "$MULTI/alpha" worktree add -q -b wt/claude/1 "$MULTI/alpha-claude-1" origin/main
    git -C "$MULTI/alpha" worktree add -q -b wt/claude/2 "$MULTI/alpha-claude-2" origin/main
    git -C "$MULTI/repo b" worktree add -q -b wt/b/1 "$TEST_TEMP_HOME/repo b-wt" origin/main
}

_wt_count() {
    git -C "$1" worktree list --porcelain | grep -c '^worktree '
}

@test "teardown -r: --force removes every linked worktree across repos, cwd unchanged" {
    _setup_multi

    run_in_bash "cd '$MULTI' && gwt teardown -r --force 2>&1; rc=\$?; echo \"CWD=\$(pwd)\"; exit \$rc"
    assert_success
    assert_output --partial "CWD=$MULTI"
    [ "$(_wt_count "$MULTI/alpha")" -eq 1 ]
    [ "$(_wt_count "$MULTI/repo b")" -eq 1 ]
    [ ! -d "$MULTI/alpha-claude-1" ]
    [ ! -d "$MULTI/alpha-claude-2" ]
    [ ! -d "$TEST_TEMP_HOME/repo b-wt" ]
    [ -d "$MULTI/gamma" ]
}

@test "teardown --all --recursive: long form works the same" {
    _setup_multi

    run_in_bash "cd '$MULTI' && gwt teardown --all --recursive --force 2>&1"
    assert_success
    [ ! -d "$MULTI/alpha-claude-1" ]
    [ ! -d "$TEST_TEMP_HOME/repo b-wt" ]
}

@test "teardown -r: plan lists only repos with worktrees (not gamma, not linked dirs)" {
    _setup_multi

    run_in_bash "cd '$MULTI' && printf 'n\n' | gwt teardown -r 2>&1"
    assert_failure
    assert_output --partial "Repository: $MULTI/alpha"
    assert_output --partial "Repository: $MULTI/repo b"
    refute_output --partial "Repository: $MULTI/gamma"
    refute_output --partial "Repository: $MULTI/alpha-claude-1"
    assert_output --partial "$MULTI/alpha-claude-2"
}

@test "teardown -r: without --force prompts exactly once; 'n' removes nothing" {
    _setup_multi

    run_in_bash "cd '$MULTI' && printf 'n\n' | gwt teardown -r 2>&1"
    assert_failure
    assert_output --partial "Aborted."
    [ "$(printf '%s\n' "$output" | grep -c 'Proceed with teardown?')" -eq 1 ]
    [ -d "$MULTI/alpha-claude-1" ]
    [ -d "$MULTI/alpha-claude-2" ]
    [ -d "$TEST_TEMP_HOME/repo b-wt" ]
}

@test "teardown -r: without --force prompts exactly once; 'y' tears everything down" {
    _setup_multi

    run_in_bash "cd '$MULTI' && printf 'y\n' | gwt teardown -r 2>&1"
    assert_success
    [ "$(printf '%s\n' "$output" | grep -c 'Proceed with teardown?')" -eq 1 ]
    [ ! -d "$MULTI/alpha-claude-1" ]
    [ ! -d "$MULTI/alpha-claude-2" ]
    [ ! -d "$TEST_TEMP_HOME/repo b-wt" ]
}

@test "teardown -r: dirty worktree fails only its repo; others cleaned; exit 1" {
    _setup_multi
    echo scratch > "$MULTI/alpha-claude-1/untracked.txt"

    run_in_bash "cd '$MULTI' && printf 'y\n' | gwt teardown -r 2>&1"
    assert_failure
    assert_output --partial "Repositories succeeded: 1"
    assert_output --partial "Repositories failed:    1"
    assert_output --partial "Failed repositories:"
    [ -d "$MULTI/alpha-claude-1" ]
    [ ! -d "$TEST_TEMP_HOME/repo b-wt" ]
}

@test "teardown -r: no main repos under dir prints message and exits 0" {
    mkdir -p "$TEST_TEMP_HOME/empty/plain"

    run_in_bash "cd '$TEST_TEMP_HOME/empty' && gwt teardown -r 2>&1"
    assert_success
    assert_output --partial "No git repositories found under $TEST_TEMP_HOME/empty."
}

@test "teardown -r: repos without worktrees print 'No worktrees to tear down.'" {
    MULTI="$TEST_TEMP_HOME/multi"
    mkdir -p "$MULTI" "$TEST_TEMP_HOME/origins"
    _make_multi_repo gamma

    run_in_bash "cd '$MULTI' && gwt teardown -r 2>&1"
    assert_success
    assert_output --partial "No worktrees to tear down."
}

@test "teardown help: positional 'help' prints help and exits 0" {
    run_in_bash "cd '$CLONE' && gwt teardown help 2>&1"
    assert_success
    assert_output --partial "Usage: gwt teardown"
    assert_output --partial "--recursive"
}

@test "teardown --all outside a repo hints --recursive when subdirs hold repos" {
    _setup_multi

    run_in_bash "cd '$MULTI' && gwt teardown --all 2>&1"
    assert_failure
    assert_output --partial "Not inside a git repository"
    assert_output --partial "gwt teardown --all --recursive"
}

@test "teardown --all outside a repo without subrepos gives no --recursive hint" {
    mkdir -p "$TEST_TEMP_HOME/empty/plain"

    run_in_bash "cd '$TEST_TEMP_HOME/empty' && gwt teardown --all 2>&1"
    assert_failure
    refute_output --partial "--recursive"
}

@test "teardown -r (zsh): --force removes every linked worktree" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
    _setup_multi

    run_in_zsh "cd '$MULTI' && gwt teardown -r --force 2>&1; rc=\$?; echo \"CWD=\$(pwd)\"; exit \$rc"
    assert_success
    assert_output --partial "CWD=$MULTI"
    [ ! -d "$MULTI/alpha-claude-1" ]
    [ ! -d "$MULTI/alpha-claude-2" ]
    [ ! -d "$TEST_TEMP_HOME/repo b-wt" ]
}

@test "teardown -r (zsh): 'n' prompts once and removes nothing" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
    _setup_multi

    run_in_zsh "cd '$MULTI' && printf 'n\n' | gwt teardown -r 2>&1"
    assert_failure
    [ "$(printf '%s\n' "$output" | grep -c 'Proceed with teardown?')" -eq 1 ]
    [ -d "$MULTI/alpha-claude-1" ]
    refute_output --partial "Repository: $MULTI/gamma"
}

# ---------------------------------------------------------------------------
# Issue #2022: detached HEAD worktree must not report a phantom "HEAD" branch
# delete, and a failed `git branch -D` must not print a success line.
# ---------------------------------------------------------------------------

@test "teardown: detached HEAD worktree — no phantom branch delete (#2022)" {
    local detached="$TEST_TEMP_HOME/clone-detached"
    git -C "$CLONE" worktree add -q --detach "$detached" origin/main
    local before
    before="$(git -C "$CLONE" branch --format='%(refname:short)' | sort)"

    run_in_bash "cd '$detached' && gwt teardown 2>&1"
    assert_success
    assert_output --partial "Detached HEAD"
    refute_output --partial "Branch deleted"
    refute_output --partial "force-deleted"
    refute_output --partial "not fully merged"
    [ ! -d "$detached" ]
    [ "$(git -C "$CLONE" branch --format='%(refname:short)' | sort)" = "$before" ]
    grep -q 'branch=(detached)' "$CLONE/.git/ai-worktree-spawn.log"
}

@test "teardown: failed branch -D does not print a success line (#2022)" {
    # A second worktree holding the same branch makes `git branch -D` refuse.
    git -C "$CLONE" worktree add -q -f "$TEST_TEMP_HOME/clone-twin" wt/test/1

    run_in_bash "cd '$WORKTREE' && gwt teardown --force 2>&1"
    refute_output --partial "Branch deleted"
    refute_output --partial "Branch force-deleted"
    assert_output --partial "wt/test/1"
    git -C "$CLONE" rev-parse --verify --quiet refs/heads/wt/test/1 >/dev/null
}

# ---------------------------------------------------------------------------
# Issue #2276: commits preserved on another remote branch; main-repo pre-flight
# ---------------------------------------------------------------------------

# Give the worktree branch one never-pushed commit with no upstream.
_wt_commit_no_upstream() {
    (
        cd "$WORKTREE"
        git branch --unset-upstream 2>/dev/null || true
        echo feat > feat.txt && git add feat.txt && git commit -q -m "feat"
    )
}

@test "teardown: commits on another remote branch are safe without upstream (#2276)" {
    _wt_commit_no_upstream
    git -C "$WORKTREE" push -q origin HEAD:refs/heads/refactor/x

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_success
    assert_output --partial "origin/refactor/x"
    refute_output --partial "git push -u"
    [ ! -d "$WORKTREE" ]
}

@test "teardown: commits on no remote branch still block (#2276 regression)" {
    _wt_commit_no_upstream

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    assert_output --partial "git push -u origin wt/test/1"
    [ -d "$WORKTREE" ]
}

@test "teardown: dirty main repo that blocks checkout — nothing removed (#2276)" {
    (
        cd "$CLONE"
        git checkout -q -b refactor/x
        echo changed > base.txt && git commit -q -am "change base"
        echo dirty > base.txt
    )

    run_in_bash "cd '$WORKTREE' && gwt teardown --force 2>&1"
    assert_failure
    assert_output --partial "base.txt"
    [ -d "$WORKTREE" ]
    git -C "$CLONE" rev-parse --verify --quiet refs/heads/wt/test/1 >/dev/null
    # --force never touches the main repo's changes
    [ "$(cat "$CLONE/base.txt")" = "dirty" ]
}

@test "teardown: dirty main repo unrelated to main still tears down (#2276)" {
    (
        cd "$CLONE"
        git checkout -q -b refactor/x
        echo dirty > base.txt
    )

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_success
    [ ! -d "$WORKTREE" ]
    [ "$(git -C "$CLONE" rev-parse --abbrev-ref HEAD)" = "main" ]
}

@test "teardown: main held by another worktree — nothing removed (#2276)" {
    git -C "$CLONE" checkout -q -b refactor/x
    git -C "$CLONE" worktree add -q "$TEST_TEMP_HOME/clone-main" main

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    assert_output --partial "checked out in another worktree"
    [ -d "$WORKTREE" ]
}

@test "teardown: stale remote ref of a deleted branch is not trusted (#2276)" {
    _wt_commit_no_upstream
    git -C "$WORKTREE" push -q origin HEAD:refs/heads/gone
    git -C "$WORKTREE" fetch -q origin
    git --git-dir="$ORIGIN" branch -q -D gone

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    assert_output --partial "git push -u origin wt/test/1"
    [ -d "$WORKTREE" ]
}

@test "teardown: checkout failure after removal shows git stderr + recovery hint (#2276)" {
    # Pre-flight passes; a held index lock in the main repo then fails checkout.
    git -C "$CLONE" checkout -q -b refactor/x
    : > "$CLONE/.git/index.lock"

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    assert_output --partial "git:"
    assert_output --partial "index.lock"
    assert_output --partial "git branch -d wt/test/1"
}

@test "teardown: unmerged paths in main repo block teardown (#2276)" {
    (
        cd "$CLONE"
        git checkout -q -b refactor/x
        echo ours > base.txt && git commit -q -am ours
        git checkout -q -b refactor/y main
        echo theirs > base.txt && git commit -q -am theirs
        git merge -q refactor/x >/dev/null 2>&1 || true
    )

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    assert_output --partial "base.txt"
    [ -d "$WORKTREE" ]
}

@test "teardown: staged rename of a path main changes blocks teardown (#2276)" {
    (
        cd "$CLONE"
        git checkout -q -b refactor/x
        echo changed > base.txt && git commit -q -am "change base"
        git mv base.txt moved.txt
    )

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    assert_output --partial "base.txt"
    [ -d "$WORKTREE" ]
}

@test "teardown: fetch failure — remote-branch signal is not trusted (#2276)" {
    _wt_commit_no_upstream
    git -C "$WORKTREE" push -q origin HEAD:refs/heads/refactor/x
    git -C "$CLONE" remote set-url origin "$TEST_TEMP_HOME/missing.git"

    run_in_bash "cd '$WORKTREE' && gwt teardown 2>&1"
    assert_failure
    refute_output --partial "preserved on remote"
    [ -d "$WORKTREE" ]
}
