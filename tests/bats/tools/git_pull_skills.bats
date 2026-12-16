#!/usr/bin/env bats
# tests/bats/tools/git_pull_skills.bats
# Validate git-pull-skills.sh: syntax, options, and repo synchronization.

load '../test_helper'

SCRIPT_UNDER_TEST="${DOTFILES_ROOT}/claude/plugin/git-pull-skills.sh"

setup() {
    setup_isolated_home
    # No real sleeps between fetch retries in tests (#2512).
    export GIT_PULL_SKILLS_FETCH_BACKOFF=0
}

teardown() {
    teardown_isolated_home
}

@test "git-pull-skills.sh passes bash syntax check" {
    run bash -n "$SCRIPT_UNDER_TEST"
    assert_success
}

@test "git-pull-skills.sh --help displays usage" {
    run bash "$SCRIPT_UNDER_TEST" --help
    assert_success
    assert_output --partial "Usage: git-pull-skills.sh"
    assert_output --partial "--dry-run"
    assert_output --partial "--target"
    assert_output --partial "--jobs"
}

@test "git-pull-skills.sh fails gracefully on missing target" {
    run bash "$SCRIPT_UNDER_TEST" --target "/nonexistent_path_12345"
    assert_failure
    assert_output --partial "Target directory does not exist"
}

@test "git-pull-skills.sh synchronizes out-of-date git repository" {
    local test_skills_dir="${TEST_TEMP_HOME}/skills"
    mkdir -p "$test_skills_dir"

    # Setup remote bare repo
    local remote_repo="${TEST_TEMP_HOME}/remote.git"
    git init --bare "$remote_repo" >/dev/null 2>&1

    # Setup upstream clone to push initial commit
    local upstream_clone="${TEST_TEMP_HOME}/upstream"
    git clone "$remote_repo" "$upstream_clone" >/dev/null 2>&1
    (
        cd "$upstream_clone"
        git checkout -b main >/dev/null 2>&1
        echo "v1" > file.txt
        git config user.name "Test"
        git config user.email "test@example.com"
        git add file.txt
        git commit -m "commit 1" >/dev/null 2>&1
        git push origin main >/dev/null 2>&1
    )

    # Setup local clone inside test_skills_dir
    local local_repo="${test_skills_dir}/sample-skill"
    git clone -b main "$remote_repo" "$local_repo" >/dev/null 2>&1
    (
        cd "$local_repo"
        git config user.name "Test"
        git config user.email "test@example.com"
    )

    # Push commit 2 to remote
    (
        cd "$upstream_clone"
        echo "v2" > file.txt
        git commit -am "commit 2" >/dev/null 2>&1
        git push origin main >/dev/null 2>&1
    )

    # Dry-run check
    run bash "$SCRIPT_UNDER_TEST" --target "$test_skills_dir" --dry-run
    assert_success
    assert_output --partial "sample-skill: updates available from origin/main (dry-run)"
    assert_output --partial "Updates available: 1"

    # Verify local file is still v1
    [ "$(cat "${local_repo}/file.txt")" = "v1" ]

    # Real run
    run bash "$SCRIPT_UNDER_TEST" --target "$test_skills_dir"
    assert_success
    assert_output --partial "sample-skill: updated via ff-only (main)"
    assert_output --partial "Updated: 1"

    # Verify local file is now v2
    [ "$(cat "${local_repo}/file.txt")" = "v2" ]
}

@test "git-pull-skills.sh counts unpushed commits of an ahead repo as Push pending (#2556)" {
    local skills="${TEST_TEMP_HOME}/skills" remote="${TEST_TEMP_HOME}/ahead.git"
    mkdir -p "$skills"
    git init --bare -b main "$remote" >/dev/null 2>&1
    git clone "$remote" "$skills/ahead-skill" >/dev/null 2>&1
    (
        cd "$skills/ahead-skill" || exit 1
        git config user.name Test
        git config user.email test@example.com
        git checkout -b main >/dev/null 2>&1
        git commit --allow-empty -m base >/dev/null 2>&1
        git push origin main >/dev/null 2>&1
        git commit --allow-empty -m one >/dev/null 2>&1
        git commit --allow-empty -m two >/dev/null 2>&1
    )
    run bash "$SCRIPT_UNDER_TEST" --target "$skills"
    assert_success
    assert_output --partial "ahead-skill: local is ahead of origin/main (main)"
    assert_output --partial "Push pending (commits): 2"

    # Diverged: the rebase leaves its 1 local commit unpushed, so it counts too.
    git clone "$remote" "${TEST_TEMP_HOME}/other" >/dev/null 2>&1
    git clone "$remote" "$skills/div-skill" >/dev/null 2>&1
    git -C "$skills/div-skill" config user.name Test
    git -C "$skills/div-skill" config user.email test@example.com
    (
        cd "${TEST_TEMP_HOME}/other" || exit 1
        echo r >remote.txt && git add remote.txt
        git -c user.name=T -c user.email=t@e commit -m remote-side >/dev/null 2>&1
        git push origin main >/dev/null 2>&1
        cd "$skills/div-skill" || exit 1
        echo l >local.txt && git add local.txt
        git commit -m local-side >/dev/null 2>&1
    )
    run bash "$SCRIPT_UNDER_TEST" --target "$skills" --jobs 4
    assert_success
    assert_output --partial "div-skill: updated via rebase (origin/main)"
    assert_output --partial "Push pending (commits): 3"
    # Now both are strictly ahead: a sequential run sums the same total.
    run bash "$SCRIPT_UNDER_TEST" --target "$skills" --jobs 1
    assert_success
    assert_output --partial "Push pending (commits): 3"

    # In sync: no Push pending line at all.
    git -C "$skills/ahead-skill" push origin main >/dev/null 2>&1
    git -C "$skills/div-skill" pull --rebase origin main >/dev/null 2>&1
    git -C "$skills/div-skill" push origin main >/dev/null 2>&1
    git -C "$skills/ahead-skill" pull origin main >/dev/null 2>&1
    run bash "$SCRIPT_UNDER_TEST" --target "$skills"
    assert_success
    refute_output --partial "Push pending"
}

@test "git-pull-skills.sh skips dirty repository" {
    local test_skills_dir="${TEST_TEMP_HOME}/skills"
    mkdir -p "$test_skills_dir"

    local remote_repo="${TEST_TEMP_HOME}/remote.git"
    git init --bare "$remote_repo" >/dev/null 2>&1

    local local_repo="${test_skills_dir}/dirty-skill"
    git clone "$remote_repo" "$local_repo" >/dev/null 2>&1
    (
        cd "$local_repo"
        git checkout -b main >/dev/null 2>&1
        git config user.name "Test"
        git config user.email "test@example.com"
        echo "v1" > file.txt
        git add file.txt
        git commit -m "commit 1" >/dev/null 2>&1
        git push origin main >/dev/null 2>&1
        echo "dirty changes" >> file.txt
    )

    run bash "$SCRIPT_UNDER_TEST" --target "$test_skills_dir"
    assert_success
    assert_output --partial "dirty-skill: dirty working tree on 'main' (skipped)"
    assert_output --partial "Skipped (dirty): 1"
}

@test "git-pull-skills.sh syncs dual-remote (origin + upstream) repository" {
    local test_skills_dir="${TEST_TEMP_HOME}/skills"
    mkdir -p "$test_skills_dir"

    local remote_origin="${TEST_TEMP_HOME}/origin.git"
    local remote_upstream="${TEST_TEMP_HOME}/upstream.git"
    git init --bare "$remote_origin" >/dev/null 2>&1
    git init --bare "$remote_upstream" >/dev/null 2>&1

    # Seed upstream with initial commit + upstream commit
    local upstream_work="${TEST_TEMP_HOME}/upstream_work"
    git clone "$remote_upstream" "$upstream_work" >/dev/null 2>&1
    (
        cd "$upstream_work"
        git checkout -b main >/dev/null 2>&1
        git config user.name "Test"
        git config user.email "test@example.com"
        echo "base" > base.txt
        git add base.txt
        git commit -m "base commit" >/dev/null 2>&1
        git push origin main >/dev/null 2>&1
    )

    # Seed origin from upstream base
    local origin_work="${TEST_TEMP_HOME}/origin_work"
    git clone "$remote_origin" "$origin_work" >/dev/null 2>&1
    (
        cd "$origin_work"
        git checkout -b main >/dev/null 2>&1
        git config user.name "Test"
        git config user.email "test@example.com"
        git remote add upstream "$remote_upstream" >/dev/null 2>&1
        git pull upstream main >/dev/null 2>&1
        echo "origin change" > origin.txt
        git add origin.txt
        git commit -m "origin commit" >/dev/null 2>&1
        git push origin main >/dev/null 2>&1
    )

    # Add upstream change
    (
        cd "$upstream_work"
        echo "upstream change" > upstream.txt
        git add upstream.txt
        git commit -m "upstream commit" >/dev/null 2>&1
        git push origin main >/dev/null 2>&1
    )

    # Setup local clone inside test_skills_dir with origin and upstream
    local local_repo="${test_skills_dir}/dual-skill"
    git clone -b main "$remote_origin" "$local_repo" >/dev/null 2>&1
    (
        cd "$local_repo"
        git config user.name "Test"
        git config user.email "test@example.com"
        git remote add upstream "$remote_upstream" >/dev/null 2>&1
    )

    # Test dry-run
    run bash "$SCRIPT_UNDER_TEST" --target "$test_skills_dir" --dry-run
    assert_success
    assert_output --partial "dual-skill: updates available from origin/upstream (main, dry-run)"
    assert_output --partial "Updates available: 1"

    # Test real run
    run bash "$SCRIPT_UNDER_TEST" --target "$test_skills_dir"
    assert_success
    assert_output --partial "dual-skill: synced and pushed to origin (main)"
    assert_output --partial "Updated: 1"

    # Verify local has both changes
    [ -f "${local_repo}/origin.txt" ]
    [ -f "${local_repo}/upstream.txt" ]

    # Verify origin remote received the push
    local check_origin="${TEST_TEMP_HOME}/check_origin"
    git clone -b main "$remote_origin" "$check_origin" >/dev/null 2>&1
    [ -f "${check_origin}/upstream.txt" ]

    # Run again: should be up-to-date
    run bash "$SCRIPT_UNDER_TEST" --target "$test_skills_dir"
    assert_success
    assert_output --partial "dual-skill: up-to-date (origin+upstream: main)"
    assert_output --partial "Up to date: 1"
}

@test "git-pull-skills.sh handles merge conflict in dual-remote repository by aborting" {
    local test_skills_dir="${TEST_TEMP_HOME}/skills"
    mkdir -p "$test_skills_dir"

    local remote_origin="${TEST_TEMP_HOME}/origin_conf.git"
    local remote_upstream="${TEST_TEMP_HOME}/upstream_conf.git"
    git init --bare "$remote_origin" >/dev/null 2>&1
    git init --bare "$remote_upstream" >/dev/null 2>&1

    # Base commit
    local setup_work="${TEST_TEMP_HOME}/setup_conf"
    git clone "$remote_upstream" "$setup_work" >/dev/null 2>&1
    (
        cd "$setup_work"
        git checkout -b main >/dev/null 2>&1
        git config user.name "Test"
        git config user.email "test@example.com"
        echo "original line" > conflict.txt
        git add conflict.txt
        git commit -m "base" >/dev/null 2>&1
        git push origin main >/dev/null 2>&1
        git remote add origin_remote "$remote_origin" >/dev/null 2>&1
        git push origin_remote main >/dev/null 2>&1
    )

    # Local repo cloned from origin
    local local_repo="${test_skills_dir}/conflict-skill"
    git clone -b main "$remote_origin" "$local_repo" >/dev/null 2>&1
    (
        cd "$local_repo"
        git config user.name "Test"
        git config user.email "test@example.com"
        git remote add upstream "$remote_upstream" >/dev/null 2>&1
        # Make a commit locally modifying conflict.txt
        echo "local modification" > conflict.txt
        git commit -am "local edit" >/dev/null 2>&1
    )

    # Upstream makes conflicting commit
    (
        cd "$setup_work"
        echo "upstream conflicting edit" > conflict.txt
        git commit -am "upstream conflict" >/dev/null 2>&1
        git push origin main >/dev/null 2>&1
    )

    run bash "$SCRIPT_UNDER_TEST" --target "$test_skills_dir"
    assert_failure
    assert_output --partial "conflict-skill: merge upstream/main failed (conflict)"
    assert_output --partial "Failed: 1"

    # Verify merge was aborted and working tree is clean
    [ -z "$(git -C "$local_repo" status --porcelain)" ]
}


# --- #2198: --jobs N parallel execution ---------------------------------------

# _mk_clone <name> — bare remote + clone under $SKILLS on main, one commit.
_mk_clone() {
    local name="$1" remote="${TEST_TEMP_HOME}/remotes/$1.git"
    mkdir -p "${TEST_TEMP_HOME}/remotes"
    git init -q --bare -b main "$remote"
    git clone -q "$remote" "$SKILLS/$name" 2>/dev/null
    (
        cd "$SKILLS/$name"
        git checkout -q -b main 2>/dev/null || true
        git config user.name "Test"
        git config user.email "test@example.com"
        echo v1 >f.txt
        git add f.txt
        git commit -qm c1
        git push -q origin main
    )
}

_mk_mixed_skills() {
    SKILLS="${TEST_TEMP_HOME}/skills"
    mkdir -p "$SKILLS"
    _mk_clone alpha
    _mk_clone bravo
    _mk_clone charlie
    _mk_clone delta
    _mk_clone echo
    # bravo: dirty; charlie: broken origin (fetch fails); delta: not git.
    echo dirty >>"$SKILLS/bravo/f.txt"
    git -C "$SKILLS/charlie" remote set-url origin "${TEST_TEMP_HOME}/missing.git"
    rm -rf "$SKILLS/delta/.git"
}

@test "git-pull-skills.sh --jobs 1 and --jobs 4 give identical output and exit code" {
    _mk_mixed_skills
    run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS" --jobs 1
    local out1="$output" rc1="$status"
    run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS" --jobs 4
    [ "$status" -eq "$rc1" ]
    [ "$output" = "$out1" ]
    DOTFILES_SKILLS_JOBS=3 run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS"
    [ "$status" -eq "$rc1" ]
    [ "$output" = "$out1" ]
}

@test "git-pull-skills.sh parallel run keeps going past a failed repo and counts exactly" {
    _mk_mixed_skills
    run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS" --jobs 4
    assert_failure 1
    assert_output --partial "charlie: git fetch origin failed"
    assert_output --partial "Total scanned: 5"
    assert_output --partial "Up to date: 2"
    assert_output --partial "Skipped (dirty): 1"
    assert_output --partial "Skipped (not git): 1"
    assert_output --partial "Failed: 1"
    # Replayed in alphabetical order regardless of completion order.
    local order
    order="$(printf '%s\n' "$output" | grep -oE '^[A-Za-z: ]*(alpha|bravo|charlie|delta|echo):' | grep -oE '(alpha|bravo|charlie|delta|echo)' | paste -sd, -)"
    [ "$order" = "alpha,bravo,charlie,delta,echo" ]
}

@test "git-pull-skills.sh ignores hidden directories such as .claude" {
    SKILLS="${TEST_TEMP_HOME}/skills"
    mkdir -p "$SKILLS/.claude"
    _mk_clone alpha
    run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS"
    assert_success
    refute_output --partial ".claude"
    refute_output --partial "not a git repository"
    assert_output --partial "Total scanned: 1"
}

@test "git-pull-skills.sh rejects a non-positive --jobs value" {
    SKILLS="${TEST_TEMP_HOME}/skills"
    mkdir -p "$SKILLS"
    run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS" --jobs 0
    assert_failure 2
    assert_output --partial "--jobs"
    DOTFILES_SKILLS_JOBS=abc run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS"
    assert_failure 2
}

@test "git-pull-skills.sh counts a job that died without a result as failed" {
    SKILLS="${TEST_TEMP_HOME}/skills"
    mkdir -p "$SKILLS/alpha" "${TEST_TEMP_HOME}/bin"
    # Fake git kills its parent (the job subshell) before any outcome is recorded.
    printf '#!/bin/bash\nkill -9 $PPID\n' >"${TEST_TEMP_HOME}/bin/git"
    chmod +x "${TEST_TEMP_HOME}/bin/git"
    PATH="${TEST_TEMP_HOME}/bin:$PATH" run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS"
    assert_failure 1
    assert_output --partial "alpha: job exited without a result"
    assert_output --partial "Failed: 1"
}

# --- #2512: fetch retry, stderr, upstream downgrade, timeout ------------------

# _fake_git <body> — git shim on PATH: <body> runs for `fetch`, anything else
# goes to the real git. $FAKE_LOG gets one line per fetch call.
_fake_git() {
    local bin="${TEST_TEMP_HOME}/bin"
    mkdir -p "$bin"
    export FAKE_LOG="${TEST_TEMP_HOME}/fetch.log" REAL_GIT
    REAL_GIT="$(command -v git)"
    {
        printf '#!/bin/bash\ncase " $* " in *" fetch "*)\necho "$*" >>"$FAKE_LOG"\n'
        printf '%s\n' "$1"
        printf ';; esac\nexec "$REAL_GIT" "$@"\n'
    } >"$bin/git"
    chmod +x "$bin/git"
    FAKE_PATH="$bin:$PATH"
}

@test "git-pull-skills.sh retries a transient fetch failure and does not count it" {
    SKILLS="${TEST_TEMP_HOME}/skills"
    _mk_clone alpha
    _fake_git '[ "$(wc -l <"$FAKE_LOG")" -gt 1 ] || { echo "fatal: proxy hiccup" >&2; exit 128; }'
    PATH="$FAKE_PATH" run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS"
    assert_success
    assert_output --partial "Up to date: 1"
    refute_output --partial "Failed"
    [ "$(wc -l <"$FAKE_LOG")" -eq 2 ]
}

@test "git-pull-skills.sh reports the last stderr line after all fetch attempts fail" {
    SKILLS="${TEST_TEMP_HOME}/skills"
    _mk_clone alpha
    _fake_git 'printf "fatal: first\nfatal: proxy refused\n\n" >&2; exit 128'
    PATH="$FAKE_PATH" run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS"
    assert_failure 1
    assert_output --partial "alpha: git fetch origin failed: fatal: proxy refused"
    assert_output --partial "Failed: 1"
    [ "$(wc -l <"$FAKE_LOG")" -eq 3 ]
}

@test "git-pull-skills.sh downgrades an upstream-only fetch failure to a warning" {
    SKILLS="${TEST_TEMP_HOME}/skills"
    _mk_clone alpha
    git -C "$SKILLS/alpha" remote add upstream "${TEST_TEMP_HOME}/missing-upstream.git"
    run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS" --jobs 2
    assert_success
    assert_output --partial "alpha: git fetch upstream failed, upstream merge skipped:"
    assert_output --partial "alpha: up-to-date (main)"
    assert_output --partial "Upstream fetch failed (origin-only sync): 1"
    refute_output --partial "Failed:"
}

@test "git-pull-skills.sh times out a hung fetch and keeps going" {
    command -v timeout >/dev/null || skip "timeout(1) not installed"
    SKILLS="${TEST_TEMP_HOME}/skills"
    _mk_clone alpha
    _mk_clone bravo
    _fake_git 'case " $* " in *"/alpha "*) sleep 20 ;; esac'
    SECONDS=0
    GIT_PULL_SKILLS_FETCH_TIMEOUT=1 GIT_PULL_SKILLS_FETCH_ATTEMPTS=1 PATH="$FAKE_PATH" \
        run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS" --jobs 2
    [ "$SECONDS" -lt 15 ]
    assert_failure 1
    assert_output --partial "alpha: git fetch origin failed: timed out after 1s"
    assert_output --partial "bravo: up-to-date (main)"
    assert_output --partial "Failed: 1"
}

@test "git-pull-skills.sh rejects non-numeric fetch tuning instead of retrying forever" {
    SKILLS="${TEST_TEMP_HOME}/skills"
    mkdir -p "$SKILLS"
    local var
    for var in TIMEOUT ATTEMPTS BACKOFF; do
        run env "GIT_PULL_SKILLS_FETCH_${var}=abc" bash "$SCRIPT_UNDER_TEST" --target "$SKILLS"
        assert_failure 2
        assert_output --partial "GIT_PULL_SKILLS_FETCH_${var}"
    done
}

@test "git-pull-skills.sh fetch error skips git's boilerplate and ssh never prompts" {
    SKILLS="${TEST_TEMP_HOME}/skills"
    _mk_clone alpha
    _fake_git 'echo "ssh=$GIT_SSH_COMMAND" >>"$FAKE_LOG"
printf "host: Permission denied (publickey).\nfatal: Could not read from remote repository.\n\nPlease make sure you have the correct access rights\nand the repository exists.\n" >&2; exit 128'
    unset GIT_SSH_COMMAND
    GIT_PULL_SKILLS_FETCH_ATTEMPTS=1 PATH="$FAKE_PATH" \
        run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS" --jobs 1
    assert_failure 1
    assert_output --partial "alpha: git fetch origin failed: host: Permission denied (publickey)."
    grep -qF "ssh=ssh -o BatchMode=yes" "$FAKE_LOG"
}

@test "git-pull-skills.sh merges, not rebases, a diverged repo while upstream is down" {
    SKILLS="${TEST_TEMP_HOME}/skills"
    _mk_clone alpha
    local repo="$SKILLS/alpha" other="${TEST_TEMP_HOME}/other" before
    git clone -q "${TEST_TEMP_HOME}/remotes/alpha.git" "$other"
    git -C "$other" -c user.name=T -c user.email=t@example.com commit -q --allow-empty -m remote
    git -C "$other" push -q origin main
    git -C "$repo" commit -q --allow-empty -m local
    before="$(git -C "$repo" rev-parse HEAD)"
    git -C "$repo" remote add upstream "${TEST_TEMP_HOME}/missing-upstream.git"
    run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS"
    assert_success
    assert_output --partial "alpha: updated via merge (origin/main)"
    git -C "$repo" merge-base --is-ancestor "$before" HEAD
}

@test "git-pull-skills.sh treats untracked files as dirty even with showUntrackedFiles=no" {
    SKILLS="${TEST_TEMP_HOME}/skills"
    _mk_clone alpha
    git -C "$SKILLS/alpha" config status.showUntrackedFiles no
    echo keep >"$SKILLS/alpha/untracked.txt"
    run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS"
    assert_success
    assert_output --partial "alpha: dirty working tree"
}

@test "git-pull-skills.sh rejects 0 for fetch timeout/attempts but allows backoff 0" {
    SKILLS="${TEST_TEMP_HOME}/skills"
    mkdir -p "$SKILLS"
    local var
    for var in TIMEOUT ATTEMPTS; do
        run env "GIT_PULL_SKILLS_FETCH_${var}=0" bash "$SCRIPT_UNDER_TEST" --target "$SKILLS"
        assert_failure 2
        assert_output --partial "GIT_PULL_SKILLS_FETCH_${var}"
    done
    GIT_PULL_SKILLS_FETCH_BACKOFF=0 run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS"
    assert_success
}

@test "git-pull-skills.sh keeps a repo's own core.sshCommand for fetch" {
    SKILLS="${TEST_TEMP_HOME}/skills"
    _mk_clone alpha
    git -C "$SKILLS/alpha" config core.sshCommand "ssh -i my-key"
    _fake_git 'echo "ssh=${GIT_SSH_COMMAND-unset}" >>"$FAKE_LOG"'
    unset GIT_SSH_COMMAND GIT_SSH
    PATH="$FAKE_PATH" run bash "$SCRIPT_UNDER_TEST" --target "$SKILLS" --jobs 2
    assert_success
    grep -qF "ssh=unset" "$FAKE_LOG"
}


# --- monorepo work copy (#2533 F-2) ------------------------------------------
# The script reads skills-monorepo.json from its own dir, so these tests run a
# copy of it next to a fixture config.

_mono_seed_bare() {
    # $1 = bare repo path; remaining args = plugins/<name> dirs to commit.
    local bare="$1" work="${TEST_TEMP_HOME}/seed-$(basename "$1" .git)" p
    shift
    git init -q -b main "$work"
    for p in "$@"; do mkdir -p "${work}/plugins/${p}"; echo "$p" >"${work}/plugins/${p}/README.md"; done
    echo x >"${work}/README.md"
    git -C "$work" add -A
    git -C "$work" -c user.name=T -c user.email=t@example.com commit -q -m init
    git clone -q --bare "$work" "$bare"
}

_mono_script() {
    MONO_SCRIPT_DIR="${TEST_TEMP_HOME}/plugin"
    mkdir -p "$MONO_SCRIPT_DIR"
    cp "$SCRIPT_UNDER_TEST" "$MONO_SCRIPT_DIR/git-pull-skills.sh"
    printf '{"repo": "dEitY719/skills", "plugins_dir": "plugins"}\n' >"$MONO_SCRIPT_DIR/skills-monorepo.json"
}

@test "git-pull-skills.sh pulls a monorepo target as one repo, not its subdirs (#2533)" {
    _mono_script
    _mono_seed_bare "${TEST_TEMP_HOME}/skills.git" alpha-skills
    local target="${TEST_TEMP_HOME}/skills"
    git clone -q "${TEST_TEMP_HOME}/skills.git" "$target"

    run bash "$MONO_SCRIPT_DIR/git-pull-skills.sh" --target "$target"
    assert_success
    assert_output --partial "skills: up-to-date"
    assert_output --partial "Total scanned: 1"
    refute_output --partial "not a git repository"
}

@test "git-pull-skills.sh pre-switch: skips monorepo members, pulls the sibling monorepo, warns (#2533)" {
    _mono_script
    _mono_seed_bare "${TEST_TEMP_HOME}/skills.git" alpha-skills
    _mono_seed_bare "${TEST_TEMP_HOME}/remotes/alpha-skills.git"
    _mono_seed_bare "${TEST_TEMP_HOME}/remotes/other-skills.git"
    local target="${TEST_TEMP_HOME}/skills"
    mkdir -p "$target"
    git clone -q "${TEST_TEMP_HOME}/remotes/alpha-skills.git" "${target}/alpha-skills"
    git clone -q "${TEST_TEMP_HOME}/remotes/other-skills.git" "${target}/other-skills"
    git clone -q "${TEST_TEMP_HOME}/skills.git" "${target}-monorepo"

    run bash "$MONO_SCRIPT_DIR/git-pull-skills.sh" --target "$target"
    assert_success
    assert_output --partial "alpha-skills: in monorepo"
    refute_output --partial "alpha-skills: up-to-date"
    assert_output --partial "other-skills: up-to-date"
    assert_output --partial "skills-monorepo: up-to-date"
    assert_output --partial "mv ${target} ${target}.pre-monorepo"
    [ -d "${target}/alpha-skills" ]
}

@test "git-pull-skills.sh: a nested clone does not make the monorepo dirty (#2533)" {
    _mono_script
    _mono_seed_bare "${TEST_TEMP_HOME}/skills.git" alpha-skills
    _mono_seed_bare "${TEST_TEMP_HOME}/remotes/other-skills.git"
    local target="${TEST_TEMP_HOME}/skills"
    git clone -q "${TEST_TEMP_HOME}/skills.git" "$target"
    git clone -q "${TEST_TEMP_HOME}/remotes/other-skills.git" "${target}/other-skills"

    run bash "$MONO_SCRIPT_DIR/git-pull-skills.sh" --target "$target"
    assert_success
    assert_output --partial "skills: up-to-date"
    assert_output --partial "other-skills: up-to-date"
    assert_output --partial "Skipped (dirty): 0"
}

@test "git-pull-skills.sh without a cloned monorepo keeps pulling individual clones (#2533)" {
    _mono_script
    _mono_seed_bare "${TEST_TEMP_HOME}/remotes/alpha-skills.git"
    local target="${TEST_TEMP_HOME}/skills"
    mkdir -p "$target"
    git clone -q "${TEST_TEMP_HOME}/remotes/alpha-skills.git" "${target}/alpha-skills"

    run bash "$MONO_SCRIPT_DIR/git-pull-skills.sh" --target "$target"
    assert_success
    assert_output --partial "alpha-skills: up-to-date"
    refute_output --partial "pre-monorepo"
}
