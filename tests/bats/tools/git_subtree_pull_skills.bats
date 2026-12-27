#!/usr/bin/env bats
# tests/bats/tools/git_subtree_pull_skills.bats
# Validate claude/plugin/git-subtree-pull-skills.sh (#2550): upstream changes of
# monorepo plugins/<repo> merged locally via git subtree — idempotent, a
# conflict aborts only that repo, never pushes, targets = tracked manifest.

load '../test_helper'

SCRIPT_UNDER_TEST="${DOTFILES_ROOT}/claude/plugin/git-subtree-pull-skills.sh"

setup() {
    setup_isolated_home
    export GIT_AUTHOR_NAME=T GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=T GIT_COMMITTER_EMAIL=t@example.com
    EP="$(git --exec-path)"
    PDIR="$TEST_TEMP_HOME/dotfiles/claude/plugin"
    MONO="$TEST_TEMP_HOME/skills"
    mkdir -p "$PDIR"
    cp "$SCRIPT_UNDER_TEST" "$PDIR/"
    printf '{"repo": "o/skills", "plugins_dir": "plugins"}\n' >"$PDIR/skills-monorepo.json"
    git init -q -b main "$MONO"
    git -C "$MONO" commit -q --allow-empty -m init
    # The upstream monorepo (#2619) is a local repo too: no test touches the network.
    git init -q -b main "$TEST_TEMP_HOME/upskills"
    git -C "$TEST_TEMP_HOME/upskills" commit -q --allow-empty -m init
    git config --global url."file://$TEST_TEMP_HOME/upskills".insteadOf "https://github.com/o/skills.git"
}

teardown() {
    teardown_isolated_home
}

# _upstream <name> — bare upstream repo with one commit; prints its URL.
_upstream() {
    local bare="$TEST_TEMP_HOME/up/$1.git" wt="$TEST_TEMP_HOME/upwt/$1"
    git init -q --bare -b main "$bare"
    git clone -q "$bare" "$wt" 2>/dev/null
    printf 'v1\n' >"$wt/a.txt"
    git -C "$wt" add a.txt
    git -C "$wt" commit -q -m v1
    git -C "$wt" push -q origin HEAD:main
    printf 'file://%s\n' "$bare"
}

# _upstream_commit <name> <content> — push a new a.txt to the upstream.
_upstream_commit() {
    local wt="$TEST_TEMP_HOME/upwt/$1"
    printf '%s\n' "$2" >"$wt/a.txt"
    git -C "$wt" commit -q -am "$2"
    git -C "$wt" push -q origin HEAD:main
}

# _add <name> <url> — subtree-add the upstream as plugins/<name>.
_add() {
    (cd "$MONO" && PATH="$EP:$PATH" GIT_EXEC_PATH="$EP" bash "$EP/git-subtree" add -q --prefix="plugins/$1" "$2" main) >"$TEST_TEMP_HOME/add.log" 2>&1 || { cat "$TEST_TEMP_HOME/add.log"; return 1; }
}

_run() {
    run bash "$PDIR/git-subtree-pull-skills.sh" --target "$MONO" "$@"
}

@test "git-subtree-pull-skills.sh passes bash syntax check and shows help" {
    run bash -n "$SCRIPT_UNDER_TEST"
    assert_success
    run bash "$SCRIPT_UNDER_TEST" --help
    assert_success
    assert_output --partial "Usage: git-subtree-pull-skills.sh"
    run bash "$SCRIPT_UNDER_TEST" --bogus
    assert_failure 2
}

@test "idempotent: no upstream change makes no commit, a change merges once" {
    local url head
    url=$(_upstream a-skills)
    _add a-skills "$url"
    printf '{"a-skills": "%s"}\n' "$url" >"$PDIR/marketplaces.json"
    head=$(git -C "$MONO" rev-parse HEAD)
    _run
    assert_success
    assert_output --partial "Up to date: 1"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$head"

    _upstream_commit a-skills v2
    _run --dry-run
    assert_output --partial "Upstream changes available: 1"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$head"
    _run
    assert_success
    assert_output --partial "Upstream merged: 1"
    assert_output --partial "push 대기"
    assert_equal "$(cat "$MONO/plugins/a-skills/a.txt")" "v2"
    head=$(git -C "$MONO" rev-parse HEAD)
    _run
    assert_output --partial "Upstream merged: 0"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$head"
}

@test "a mirror published by subtree split of the monorepo is up to date, not re-merged" {
    local url head sha
    url=$(_upstream a-skills)
    _add a-skills "$url"
    printf '{"a-skills": "%s"}\n' "$url" >"$PDIR/marketplaces.json"
    printf 'mono\n' >"$MONO/plugins/a-skills/b.txt"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m mono
    sha=$(cd "$MONO" && PATH="$EP:$PATH" GIT_EXEC_PATH="$EP" bash "$EP/git-subtree" split -q --prefix=plugins/a-skills HEAD)
    git -C "$MONO" push -q "$url" "$sha:refs/heads/main"
    # Diverge the tree so only the split ancestry can prove "up to date".
    printf 'later\n' >"$MONO/plugins/a-skills/c.txt"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m later
    head=$(git -C "$MONO" rev-parse HEAD)
    _run
    assert_success
    assert_output --partial "Up to date: 1"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$head"
}

@test "a conflict aborts that repo only, leaves a clean tree, lists it, and never pushes" {
    local a b head
    a=$(_upstream a-skills)
    b=$(_upstream b-skills)
    _add a-skills "$a"
    _add b-skills "$b"
    printf '{"a-skills": "%s", "b-skills": "%s"}\n' "$a" "$b" >"$PDIR/marketplaces.json"
    printf 'local\n' >"$MONO/plugins/a-skills/a.txt"
    git -C "$MONO" commit -q -am local
    _upstream_commit a-skills remote
    _upstream_commit b-skills v2
    _run
    assert_success
    assert_output --partial "a-skills: merge conflict"
    assert_output --partial "Manual pull needed: 1"
    assert_output --partial "수동 pull 필요: a-skills"
    assert_output --partial "Upstream merged: 1"
    assert_equal "$(cat "$MONO/plugins/a-skills/a.txt")" "local"
    assert_equal "$(cat "$MONO/plugins/b-skills/a.txt")" "v2"
    assert_equal "$(git -C "$MONO" status --porcelain --untracked-files=no)" ""
    run git -C "$MONO" rev-parse -q --verify MERGE_HEAD
    assert_failure
    head=$(git -C "$TEST_TEMP_HOME/up/a-skills.git" rev-parse main)
    assert_equal "$head" "$(git -C "$TEST_TEMP_HOME/upwt/a-skills" rev-parse HEAD)"
}

@test "fetch failure, ambiguous folder names and option-like values never stop the other repos" {
    local a b
    a=$(_upstream a-skills)
    b=$(_upstream b-skills)
    _add a-skills "$a"
    _add b-skills "$b"
    _upstream_commit a-skills v2
    printf '{"a": "%s", "b1": "%s", "b2": "o/b-skills", "x": "--upload-pack=x@h:b-skills", "gone": "file:///nonexistent/c-skills.git"}\n' "$a" "$b" >"$PDIR/marketplaces.json"
    mkdir -p "$MONO/plugins/c-skills" && printf 'c\n' >"$MONO/plugins/c-skills/f" && git -C "$MONO" add . && git -C "$MONO" commit -q -m c
    _run
    assert_success
    assert_output --partial "b-skills: more than one manifest entry names this folder (skipped)"
    assert_output --partial "c-skills: upstream fetch failed"
    assert_output --partial "Fetch failed: 1"
    assert_output --partial "Upstream merged: 1"
    refute_output --partial "upload-pack"
    assert_equal "$(cat "$MONO/plugins/a-skills/a.txt")" "v2"
}

@test "a folder that is not a subtree member is never reported up to date once upstream changes" {
    local url
    url=$(_upstream a-skills)
    mkdir -p "$MONO/plugins/a-skills"
    cp "$TEST_TEMP_HOME/upwt/a-skills/a.txt" "$MONO/plugins/a-skills/"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m copy
    printf '{"a": "%s"}\n' "$url" >"$PDIR/marketplaces.json"
    _run
    assert_output --partial "Up to date: 1"
    _upstream_commit a-skills v2
    _run
    assert_success
    refute_output --partial "Up to date: 1"
    assert_output --partial "Manual pull needed: 1"
    assert_equal "$(git -C "$MONO" status --porcelain --untracked-files=no)" ""
}

@test "only tracked-manifest repos present under plugins/ are targets; a dirty monorepo is skipped" {
    local url
    url=$(_upstream a-skills)
    _add a-skills "$url"
    mkdir -p "$MONO/plugins/overlay-skills"
    printf '{"a-skills": "%s", "other": "o/not-in-monorepo"}\n' "$url" >"$PDIR/marketplaces.json"
    _run
    assert_output --partial "Targets: 1"
    # Folder match is case-insensitive, like GitHub slugs.
    printf '{"x": "%s"}\n' "${url/a-skills/A-Skills}" >"$PDIR/marketplaces.json"
    _run
    assert_output --partial "Targets: 1"
    git -C "$MONO" switch -q -c work
    _run
    assert_success
    assert_output --partial "not main (subtree pull skipped)"
    git -C "$MONO" switch -q main
    git -C "$MONO" switch -q --detach
    _run
    assert_output --partial "detached HEAD (subtree pull skipped)"
    git -C "$MONO" switch -q main
    printf 'dirty\n' >>"$MONO/plugins/a-skills/a.txt"
    _run
    assert_success
    assert_output --partial "subtree pull skipped"
}

@test "#2554: marketplaces.json shorthand is fetched from github.com even when the setup-mode host is a mirror" {
    local url
    url=$(_upstream a-skills)
    _add a-skills "$url"
    _upstream_commit a-skills v2
    # Setup mode resolves _gh_resolve_host to a mirror host; that host must not leak in.
    echo internal >"$HOME/.dotfiles-setup-mode"
    export DOTFILES_GHES_HOST=mirror.example.invalid
    # Offline: github.com resolves to the local bare repos, the mirror host to nothing.
    git config --global url."file://$TEST_TEMP_HOME/up/".insteadOf "https://github.com/o/"
    git config --global url."file:///nonexistent/".insteadOf "https://mirror.example.invalid/"
    printf '{"a": "o/a-skills"}\n' >"$PDIR/marketplaces.json"
    _run
    assert_success
    assert_output --partial "a-skills: merged upstream (https://github.com/o/a-skills.git)"
    refute_output --partial "mirror.example.invalid"
    assert_equal "$(cat "$MONO/plugins/a-skills/a.txt")" "v2"
}

@test "#2554: an unrecognized manifest value is warned about, never skipped silently" {
    local url
    url=$(_upstream a-skills)
    _add a-skills "$url"
    printf '{"a": "%s", "bad": "not a ref"}\n' "$url" >"$PDIR/marketplaces.json"
    _run
    assert_success
    assert_output --partial "not a ref: unrecognized manifest reference (skipped)"
    assert_output --partial "Targets: 1"
}

@test "#2554: host-prefixed and git@ manifest values fetch over https from their own host" {
    local a b
    a=$(_upstream a-skills)
    b=$(_upstream b-skills)
    _add a-skills "$a"
    _add b-skills "$b"
    _upstream_commit a-skills v2
    # Distinct content: identical fixture commits would share a SHA across repos.
    _upstream_commit b-skills v3
    git config --global url."file://$TEST_TEMP_HOME/up/".insteadOf "https://github.com/o/"
    printf '{"a": "github.com/o/a-skills", "b": "git@github.com:o/b-skills.git"}\n' >"$PDIR/marketplaces.json"
    _run
    assert_success
    assert_output --partial "a-skills: merged upstream (https://github.com/o/a-skills)"
    assert_output --partial "b-skills: merged upstream (https://github.com/o/b-skills.git)"
}

@test "#2554: without _gh_ref_url the script fails closed; --help still works" {
    run env SHELL_COMMON="$TEST_TEMP_HOME/no-shell-common" bash "$PDIR/git-subtree-pull-skills.sh" --target "$MONO"
    assert_failure
    assert_output --partial "_gh_ref_url not found"
    run env SHELL_COMMON="$TEST_TEMP_HOME/no-shell-common" bash "$PDIR/git-subtree-pull-skills.sh" --help
    assert_success
}

# --- #2561: --plugin / --on-conflict / --status / exclusion reasons ---

# _conflict_setup — a-skills (in the manifest) with a monorepo edit that
# conflicts with the next upstream commit, plus a monorepo-only file.
_conflict_setup() {
    A=$(_upstream a-skills)
    _add a-skills "$A"
    printf '{"a-skills": "%s"}\n' "$A" >"$PDIR/marketplaces.json"
    printf 'local\n' >"$MONO/plugins/a-skills/a.txt"
    printf 'mono only\n' >"$MONO/plugins/a-skills/extra.txt"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m local
    _upstream_commit a-skills remote
    START=$(git -C "$MONO" rev-parse HEAD)
}

@test "#2561: a conflict aborts by default and with --on-conflict abort" {
    _conflict_setup
    _run --plugin a-skills
    assert_success
    assert_output --partial "a-skills: merge conflict — aborted, manual pull needed"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
    _run --on-conflict abort
    assert_output --partial "Manual pull needed: 1"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
    assert_equal "$(git -C "$MONO" status --porcelain --untracked-files=no)" ""
}

@test "#2561: --on-conflict upstream --yes makes one merge commit whose plugin tree equals the upstream tip" {
    local tip
    _conflict_setup
    tip=$(git -C "$TEST_TEMP_HOME/up/a-skills.git" rev-parse main)
    # extra.txt is a local-only change: only --force-adopt overwrites it (#2573).
    _run --plugin a-skills --on-conflict upstream --force-adopt
    assert_success
    assert_output --partial "a-skills: upstream 채택"
    assert_output --partial "plugins/a-skills/extra.txt"
    assert_output --partial "Upstream merged: 1"
    assert_equal "$(git -C "$MONO" rev-list --count --first-parent "$START..HEAD")" 1
    assert_equal "$(git -C "$MONO" rev-parse HEAD^2)" "$tip"
    assert_equal "$(git -C "$MONO" rev-parse HEAD:plugins/a-skills)" "$(git -C "$MONO" rev-parse "$tip^{tree}")"
    assert_equal "$(git -C "$MONO" status --porcelain --untracked-files=no)" ""
    # Never pushes.
    assert_equal "$(git -C "$TEST_TEMP_HOME/up/a-skills.git" rev-parse main)" "$tip"
}

@test "#2561: --on-conflict ours keeps the monorepo hunk and still records the merge" {
    _conflict_setup
    _run --on-conflict ours
    assert_success
    assert_output --partial "conflicts kept as monorepo"
    assert_equal "$(cat "$MONO/plugins/a-skills/a.txt")" "local"
    assert_equal "$(git -C "$MONO" rev-parse HEAD^2)" "$(git -C "$TEST_TEMP_HOME/up/a-skills.git" rev-parse main)"
}

@test "#2561: unknown --plugin repo or --on-conflict value exits 2 with no change" {
    _conflict_setup
    _run --plugin nope-skills
    assert_failure 2
    assert_output --partial "--plugin nope-skills"
    _run --plugin 'bad/name'
    assert_failure 2
    _run --on-conflict theirs
    assert_failure 2
    _run --plugin
    assert_failure 2
    _run --plugin= --on-conflict upstream --yes
    assert_failure 2
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
}

@test "#2561: a plugin test that rewrites a tracked file is reverted" {
    A=$(_upstream a-skills)
    _add a-skills "$A"
    printf '{"a-skills": "%s"}\n' "$A" >"$PDIR/marketplaces.json"
    printf '{"scripts": {"test": "x"}}\n' >"$MONO/plugins/a-skills/package.json"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m pkg
    _upstream_commit a-skills v2
    mkdir -p "$TEST_TEMP_HOME/bin"
    printf '#!/bin/sh\necho dirty >>a.txt\n' >"$TEST_TEMP_HOME/bin/npm"
    chmod +x "$TEST_TEMP_HOME/bin/npm"
    PATH="$TEST_TEMP_HOME/bin:$PATH" _run --plugin-test
    assert_success
    assert_output --partial "plugin test changed tracked files (reverted)"
    assert_equal "$(git -C "$MONO" status --porcelain --untracked-files=no)" ""
}

@test "#2561: a folder marketplaces.json lacks is excluded with its reason, and --plugin reaches it via the monorepo owner" {
    local url
    url=$(_upstream d-skills)
    git config --global url."file://$TEST_TEMP_HOME/up/".insteadOf "https://github.com/o/"
    _add d-skills "$url"
    _upstream_commit d-skills v2
    printf '{}\n' >"$PDIR/marketplaces.json"
    _run
    assert_success
    assert_output --partial "Targets: 0"
    assert_output --partial "Excluded: 1"
    assert_output --partial "제외: d-skills (marketplaces.json 에 없음"
    _run --plugin d-skills
    assert_success
    assert_output --partial "d-skills: merged upstream (https://github.com/o/d-skills.git)"
    refute_output --partial "제외:"
    assert_equal "$(cat "$MONO/plugins/d-skills/a.txt")" "v2"
}

@test "#2561: --status is read-only, covers unlisted folders and works off main" {
    local a d head
    a=$(_upstream a-skills)
    d=$(_upstream d-skills)
    git config --global url."file://$TEST_TEMP_HOME/up/".insteadOf "https://github.com/o/"
    _add a-skills "$a"
    _add d-skills "$d"
    printf '{"a-skills": "%s"}\n' "$a" >"$PDIR/marketplaces.json"
    _upstream_commit d-skills v2
    _upstream_commit d-skills v3
    git -C "$MONO" switch -q -c work
    printf 'dirty\n' >>"$MONO/plugins/a-skills/a.txt"
    head=$(git -C "$MONO" rev-parse HEAD)
    _run --status
    assert_success
    assert_output --partial "Mode: STATUS (read-only)"
    assert_output --partial "a-skills: up-to-date with upstream"
    assert_output --partial "d-skills: upstream changes available — upstream 2커밋 앞섬"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$head"
    assert_equal "$(git -C "$MONO" status --porcelain --untracked-files=no)" " M plugins/a-skills/a.txt"
}

@test "#2561: --dry-run with --plugin and --on-conflict upstream merges nothing" {
    _conflict_setup
    _run --dry-run --plugin a-skills --on-conflict upstream
    assert_success
    assert_output --partial "Upstream changes available: 1"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
    assert_equal "$(cat "$MONO/plugins/a-skills/a.txt")" "local"
}

@test "#2561: --on-conflict upstream leaves a cleanly merging repo's monorepo edits alone" {
    local url
    url=$(_upstream a-skills)
    _add a-skills "$url"
    printf '{"a-skills": "%s"}\n' "$url" >"$PDIR/marketplaces.json"
    printf 'mono only\n' >"$MONO/plugins/a-skills/extra.txt"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m local
    _upstream_commit a-skills v2
    _run --on-conflict upstream --yes
    assert_success
    assert_output --partial "a-skills: merged upstream ($url)"
    refute_output --partial "upstream 채택"
    assert_equal "$(cat "$MONO/plugins/a-skills/extra.txt")" "mono only"
    assert_equal "$(cat "$MONO/plugins/a-skills/a.txt")" "v2"
}

@test "#2561: --on-conflict upstream without --yes and without a terminal changes nothing" {
    _conflict_setup
    run bash "$PDIR/git-subtree-pull-skills.sh" --target "$MONO" --on-conflict upstream </dev/null
    assert_success
    # a.txt/extra.txt are local-only changes: refused off a terminal (#2573).
    assert_output --partial "덮어쓰려면 --force-adopt (skipped)"
    assert_output --partial "Manual pull needed: 1"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
    assert_equal "$(cat "$MONO/plugins/a-skills/a.txt")" "local"
}

@test "#2561: --plugin-test is opt-in; a failing test warns and keeps the merge" {
    local url
    url=$(_upstream a-skills)
    _add a-skills "$url"
    printf '{"a-skills": "%s"}\n' "$url" >"$PDIR/marketplaces.json"
    mkdir -p "$TEST_TEMP_HOME/bin"
    printf '#!/bin/sh\necho ran >>"%s/npm.log"\nexit 1\n' "$TEST_TEMP_HOME" >"$TEST_TEMP_HOME/bin/npm"
    chmod +x "$TEST_TEMP_HOME/bin/npm"
    printf '{"scripts": {"test": "x"}}\n' >"$TEST_TEMP_HOME/upwt/a-skills/package.json"
    git -C "$TEST_TEMP_HOME/upwt/a-skills" add package.json
    _upstream_commit a-skills v2
    PATH="$TEST_TEMP_HOME/bin:$PATH" _run
    assert_success
    [ ! -e "$TEST_TEMP_HOME/npm.log" ]
    _upstream_commit a-skills v3
    PATH="$TEST_TEMP_HOME/bin:$PATH" _run --plugin-test
    assert_success
    assert_output --partial "a-skills: plugin test failed (merge kept"
    assert_equal "$(cat "$MONO/plugins/a-skills/a.txt")" "v3"
}

@test "#2566: upstream owner comes from the tracked skills-monorepo.json, not the .local.json overlay" {
    local url
    url=$(_upstream d-skills)
    git config --global url."file://$TEST_TEMP_HOME/up/".insteadOf "https://github.com/o/"
    printf '{"repo": "corp/skills"}\n' >"$PDIR/skills-monorepo.local.json"
    _add d-skills "$url"
    _upstream_commit d-skills v2
    printf '{}\n' >"$PDIR/marketplaces.json"
    _run --status
    assert_success
    assert_output --partial "d-skills: upstream changes available"
    assert_output --partial "Fetch failed: 0"
    _run --plugin d-skills
    assert_success
    assert_output --partial "d-skills: merged upstream (https://github.com/o/d-skills.git)"
    refute_output --partial "corp/"
}

@test "#2566: a skills-ghes-only repo is 'upstream 없음', never a fetch failure; a real failure still warns" {
    local d
    d=$(_upstream d-skills)
    git config --global url."file://$TEST_TEMP_HOME/up/".insteadOf "https://github.com/o/"
    _add d-skills "$d"
    printf '{}\n' >"$PDIR/marketplaces.json"
    printf '["e-skills"]\n' >"$PDIR/skills-ghes-only.json"
    printf '["g-skills"]\n' >"$PDIR/skills-ghes-only.local.json"
    for n in e-skills g-skills; do
        mkdir -p "$MONO/plugins/$n" && printf 'x\n' >"$MONO/plugins/$n/f"
    done
    git -C "$MONO" add . && git -C "$MONO" commit -q -m ghes
    _run --status
    assert_success
    assert_output --partial "e-skills: upstream 없음 (GHES 전용)"
    assert_output --partial "g-skills: upstream 없음 (GHES 전용)"
    assert_output --partial "No upstream (GHES only): 2"
    assert_output --partial "Fetch failed: 0"
    refute_output --partial "e-skills: upstream fetch failed"
    refute_output --partial "제외:"
    # A malformed list (non-array, non-string item) is warned about and ignored.
    printf '["g-skills", 1]\n' >"$PDIR/skills-ghes-only.local.json"
    _run --status --plugin e-skills
    assert_success
    assert_output --partial "Ignoring unreadable $PDIR/skills-ghes-only.local.json"
    assert_output --partial "e-skills: upstream 없음 (GHES 전용)"
    printf '["g-skills"]\n' >"$PDIR/skills-ghes-only.local.json"
    # --plugin narrows --status too: unnamed GHES-only repos stay out.
    _run --status --plugin d-skills
    assert_success
    refute_output --partial "upstream 없음"
    # Not in either list and no upstream repo: still a warning, and --status fails.
    mkdir -p "$MONO/plugins/f-skills" && printf 'x\n' >"$MONO/plugins/f-skills/f"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m f
    _run --status
    assert_failure 1
    assert_output --partial "f-skills: upstream fetch failed"
    assert_output --partial "Fetch failed: 1"
    assert_output --partial "No upstream (GHES only): 2"
    # Merge runs keep exit 0 on a fetch failure (skills-sync WARN contract).
    _run
    assert_success
    assert_output --partial "e-skills: upstream 없음 (GHES 전용)"
}

# --- #2569: skills-upstream{,.local}.json remaps a fork's upstream ---

@test "#2569: a skills-upstream.json mapping beats the monorepo-owner rule and marketplaces.json; overlay wins; bad entries skip" {
    local url
    url=$(_upstream other)
    _upstream other2 >/dev/null
    # o/ (monorepo-owner rule) has no f-skills repo; up/ holds the forks' upstreams.
    git config --global url."file://$TEST_TEMP_HOME/up/".insteadOf "https://github.com/up/"
    git config --global url."file://$TEST_TEMP_HOME/none/".insteadOf "https://github.com/o/"
    _add f-skills "$url"
    _upstream_commit other v2
    printf '{}\n' >"$PDIR/marketplaces.json"
    # Without a mapping the rule's o/f-skills is unreachable (unchanged behavior).
    _run --status
    assert_failure 1
    assert_output --partial "Fetch failed: 1"
    refute_output --partial "upstream 재지정"
    printf '{"f-skills": "up/other"}\n' >"$PDIR/skills-upstream.json"
    _run --status
    assert_success
    assert_output --partial "f-skills: upstream changes available"
    assert_output --partial "Fetch failed: 0"
    assert_output --partial "f-skills: up/other 와 비교 (upstream 재지정)"
    # The mapping also beats a marketplaces.json entry naming the same folder.
    printf '{"f-skills": "o/f-skills"}\n' >"$PDIR/marketplaces.json"
    _run --status
    assert_success
    assert_output --partial "Targets: 1"
    assert_output --partial "f-skills: up/other 와 비교 (upstream 재지정)"
    # The overlay wins per key.
    printf '{"f-skills": "up/other2"}\n' >"$PDIR/skills-upstream.local.json"
    _run --status
    assert_success
    assert_output --partial "f-skills: up-to-date with upstream"
    assert_output --partial "f-skills: up/other2 와 비교 (upstream 재지정)"
    # A malformed overlay value is warned about; the valid tracked value applies.
    printf '{"f-skills": "-bad value", "Bad name!": "up/other"}\n' >"$PDIR/skills-upstream.local.json"
    _run --status
    assert_success
    assert_output --partial "skills-upstream: 'f-skills' -> '-bad value' is not <owner>/<repo> or a git URL (skipped)"
    assert_output --partial "skills-upstream: 'Bad name!'"
    assert_output --partial "f-skills: up/other 와 비교 (upstream 재지정)"
    # No valid value anywhere: the folder is skipped, never sent to the default upstream.
    rm -f "$PDIR/skills-upstream.local.json"
    printf '{"f-skills": "-bad"}\n' >"$PDIR/skills-upstream.json"
    _run --status
    assert_success
    assert_output --partial "Targets: 0"
    assert_output --partial "Fetch failed: 0"
    refute_output --partial "o/f-skills"
    # #2571: a tracked key with no folder is normal on a PC whose monorepo lacks
    # it (the tracked mapping applies to every PC): skipped silently.
    printf '{"f-skills": "up/other", "f-skils": "up/other"}\n' >"$PDIR/skills-upstream.json"
    _run --status
    assert_success
    refute_output --partial "skills-upstream:"
    assert_output --partial "f-skills: up/other 와 비교 (upstream 재지정)"
    # A wrong-case tracked key is not a missing folder: it must not go silent.
    printf '{"F-Skills": "up/other"}\n' >"$PDIR/skills-upstream.json"
    _run --status
    assert_output --partial "skills-upstream: no subtree folder plugins/F-Skills (skipped)"
    # A nested clone of the exact name (#2533) is not a typo: still silent.
    mkdir -p "$MONO/plugins/n-skills/.git"
    printf '{"n-skills": "up/other"}\n' >"$PDIR/skills-upstream.json"
    _run --status
    refute_output --partial "skills-upstream:"
    rm -rf "$MONO/plugins/n-skills"
    printf '{"f-skills": "up/other", "f-skils": "up/other"}\n' >"$PDIR/skills-upstream.json"
    # A key from the PC overlay naming no subtree folder (typo) is still warned about.
    printf '{"f-skils": "up/other"}\n' >"$PDIR/skills-upstream.local.json"
    _run --status
    assert_success
    assert_output --partial "skills-upstream: no subtree folder plugins/f-skils (skipped)"
    assert_output --partial "f-skills: up/other 와 비교 (upstream 재지정)"
    # An unreadable file fails closed: the run stops before any fetch.
    printf '["f-skills"]\n' >"$PDIR/skills-upstream.local.json"
    _run --status
    assert_failure 1
    assert_output --partial "Unreadable $PDIR/skills-upstream.local.json"
    refute_output --partial "Summary"
}

# _fork_conflict_setup — f-skills remapped to upstream "other" with a monorepo
# edit that conflicts with the next upstream commit.
_fork_conflict_setup() {
    A=$(_upstream other)
    _add f-skills "$A"
    printf '{}\n' >"$PDIR/marketplaces.json"
    printf '{"f-skills": "%s"}\n' "$A" >"$PDIR/skills-upstream.json"
    printf 'local\n' >"$MONO/plugins/f-skills/a.txt"
    git -C "$MONO" commit -q -am local
    _upstream_commit other remote
    START=$(git -C "$MONO" rev-parse HEAD)
}

@test "#2569: a remapped repo's --on-conflict ours|upstream lists files and refuses without --yes off a terminal" {
    _fork_conflict_setup
    for p in ours upstream; do
        run bash "$PDIR/git-subtree-pull-skills.sh" --target "$MONO" --on-conflict "$p" </dev/null
        assert_success
        assert_output --partial "plugins/f-skills/a.txt"
        # upstream also meets a local-only change (a.txt), which --yes cannot answer (#2573).
        if [ "$p" = ours ]; then
            assert_output --partial "--on-conflict $p needs --yes when not interactive"
        else
            assert_output --partial "덮어쓰려면 --force-adopt (skipped)"
        fi
        assert_output --partial "Manual pull needed: 1"
        assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
        assert_equal "$(git -C "$MONO" status --porcelain --untracked-files=no)" ""
        assert_equal "$(cat "$MONO/plugins/f-skills/a.txt")" "local"
    done
    # abort needs no confirmation.
    run bash "$PDIR/git-subtree-pull-skills.sh" --target "$MONO" </dev/null
    assert_success
    assert_output --partial "f-skills: merge conflict — aborted, manual pull needed"
    refute_output --partial "needs --yes"
    # --yes is the explicit consent.
    _run --on-conflict ours --yes
    assert_success
    assert_output --partial "upstream 재지정 fork — upstream 과 다른 파일 1개"
    assert_output --partial "conflicts kept as monorepo"
    assert_equal "$(cat "$MONO/plugins/f-skills/a.txt")" "local"
}

@test "#2569: declining the fork prompt never rolls back edits made while it waited" {
    script -qefc true /dev/null >/dev/null 2>&1 </dev/null || skip "needs util-linux script (a pty)"
    _fork_conflict_setup
    local log="$TEST_TEMP_HOME/tty.log"
    {
        for _ in $(seq 200); do
            grep -q '진행할까요' "$log" 2>/dev/null && break
            sleep 0.1
        done
        printf 'wip\n' >>"$MONO/plugins/f-skills/a.txt"
        printf 'n\n'
    } | script -qefc "bash '$PDIR/git-subtree-pull-skills.sh' --target '$MONO' --on-conflict ours" "$log" >/dev/null
    grep -q '취소' "$log"
    assert_equal "$(cat "$MONO/plugins/f-skills/a.txt")" "$(printf 'local\nwip')"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
}


# --- #2573: local-only changes, next-command hint, --force-adopt, --all-plugins ---

# _local_setup — a-skills whose monorepo copy adds skills/mine.md (local only) and
# conflicts on a.txt; upstream then changes a.txt and adds skills/theirs.md.
_local_setup() {
    A=$(_upstream a-skills)
    _add a-skills "$A"
    printf '{"a-skills": "%s"}\n' "$A" >"$PDIR/marketplaces.json"
    mkdir -p "$MONO/plugins/a-skills/skills"
    printf 'mine\n' >"$MONO/plugins/a-skills/skills/mine.md"
    mkdir -p "$MONO/plugins/a-skills/.claude-plugin"
    printf '{}\n' >"$MONO/plugins/a-skills/.claude-plugin/plugin.json"
    printf 'local\n' >"$MONO/plugins/a-skills/a.txt"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m local
    mkdir -p "$TEST_TEMP_HOME/upwt/a-skills/skills"
    printf 'theirs\n' >"$TEST_TEMP_HOME/upwt/a-skills/skills/theirs.md"
    git -C "$TEST_TEMP_HOME/upwt/a-skills" add .
    _upstream_commit a-skills remote
    START=$(git -C "$MONO" rev-parse HEAD)
}

@test "#2573: --status counts local-only changes anywhere in the plugin (not upstream ones) and prints the next commands" {
    _local_setup
    _run --status
    assert_success
    assert_output --partial "a-skills: upstream changes available — upstream 1커밋 앞섬, 로컬 전용 변경 3개"
    assert_output --partial "plugins/a-skills/skills/mine.md"
    assert_output --partial "plugins/a-skills/.claude-plugin/plugin.json"
    assert_output --partial "plugins/a-skills/a.txt"
    refute_output --partial "plugins/a-skills/skills/theirs.md"
    assert_output --partial "upstream 이 앞선 plugin 1개: a-skills"
    assert_output --partial "병합:       skills-sync upstream pull"
    refute_output --partial "skills-sync upstream pull a-skills"
    assert_output --partial "push origin main      (push 하지 않으면 사내 mirror 가 갱신되지 않는다)"
    assert_output --partial "로컬 전용 변경 있음: a-skills"
    refute_output --partial "모두 최신"
}

@test "#2588: --status --plugin keeps the names in the next command (bare pull would merge all)" {
    _local_setup
    _run --status --plugin a-skills
    assert_success
    assert_output --partial "병합:       skills-sync upstream pull a-skills"
}

@test "#2573: --status says 모두 최신 when nothing is ahead" {
    local url
    url=$(_upstream a-skills)
    _add a-skills "$url"
    printf '{"a-skills": "%s"}\n' "$url" >"$PDIR/marketplaces.json"
    _run --status
    assert_success
    assert_output --partial "모두 최신"
    refute_output --partial "병합:"
}

@test "#2573: --on-conflict upstream --yes never drops local-only changes; --force-adopt does" {
    local tip
    _local_setup
    tip=$(git -C "$TEST_TEMP_HOME/up/a-skills.git" rev-parse main)
    _run --on-conflict upstream --yes
    assert_success
    assert_output --partial "a-skills: 로컬 전용 변경 3개 — upstream 채택 시 사라집니다"
    assert_output --partial "덮어쓰려면 --force-adopt (skipped)"
    assert_output --partial "Manual pull needed: 1"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
    assert_equal "$(cat "$MONO/plugins/a-skills/skills/mine.md")" "mine"
    _run --force-adopt
    assert_success
    assert_output --partial "a-skills: merged upstream ($A, upstream tree adopted)"
    assert_output --partial "push origin main"
    assert_equal "$(git -C "$MONO" rev-parse HEAD:plugins/a-skills)" "$(git -C "$MONO" rev-parse "$tip^{tree}")"
    [ ! -e "$MONO/plugins/a-skills/skills/mine.md" ]
}

@test "#2573: a locally renamed deployable file counts as a local-only change" {
    local url
    url=$(_upstream a-skills)
    mkdir -p "$TEST_TEMP_HOME/upwt/a-skills/skills"
    printf 'same\n' >"$TEST_TEMP_HOME/upwt/a-skills/skills/old.md"
    git -C "$TEST_TEMP_HOME/upwt/a-skills" add .
    _upstream_commit a-skills seed
    _add a-skills "$url"
    printf '{"a-skills": "%s"}\n' "$url" >"$PDIR/marketplaces.json"
    git -C "$MONO" mv plugins/a-skills/skills/old.md plugins/a-skills/skills/renamed.md
    printf 'local\n' >"$MONO/plugins/a-skills/a.txt"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m local
    _upstream_commit a-skills remote
    START=$(git -C "$MONO" rev-parse HEAD)
    _run --on-conflict upstream --yes
    assert_success
    assert_output --partial "plugins/a-skills/skills/renamed.md"
    assert_output --partial "덮어쓰려면 --force-adopt (skipped)"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
}

@test "#2573: --all-plugins reaches folders marketplaces.json lacks; bad combinations exit 2" {
    local url
    url=$(_upstream d-skills)
    git config --global url."file://$TEST_TEMP_HOME/up/".insteadOf "https://github.com/o/"
    _add d-skills "$url"
    _upstream_commit d-skills v2
    printf '{}\n' >"$PDIR/marketplaces.json"
    _run --all-plugins --plugin d-skills
    assert_failure 2
    _run --force-adopt --on-conflict ours
    assert_failure 2
    # An explicit abort is not silently overridden either (PR #2574 review).
    _run --on-conflict abort --force-adopt
    assert_failure 2
    _run --all-plugins
    assert_success
    refute_output --partial "제외:"
    assert_output --partial "d-skills: merged upstream"
    assert_equal "$(cat "$MONO/plugins/d-skills/a.txt")" "v2"
}

# --- #2582: root marketplace drift, --sync-marketplace, --verify ---

# _pmp <dir> <json-plugins-array> — write <dir>/.claude-plugin/marketplace.json.
_pmp() {
    mkdir -p "$1/.claude-plugin"
    jq -n --argjson p "$2" '{name: "x", plugins: $p}' >"$1/.claude-plugin/marketplace.json"
}

# _drift_setup — a-skills (upstream marketplace "a": desc "old") merged into a
# monorepo whose root marketplace (owner o) lists it in sync; then the upstream
# changes the description (2 commits). Root also lists "gone", only it has.
_drift_setup() {
    local url wt="$TEST_TEMP_HOME/upwt/a-skills"
    url=$(_upstream a-skills)
    _pmp "$wt" '[{"name": "a", "description": "old", "source": "./"}]'
    git -C "$wt" add . && git -C "$wt" commit -q -m mkt && git -C "$wt" push -q origin HEAD:main
    _add a-skills "$url"
    printf '{"a-skills": "%s"}\n' "$url" >"$PDIR/marketplaces.json"
    mkdir -p "$MONO/.claude-plugin"
    jq -n --indent 2 '{name: "skills", owner: {name: "o", url: "https://github.com/o"}, plugins: [
        {name: "a", description: "old", source: {source: "github", repo: "o/a-skills"}}]}' >"$MONO/.claude-plugin/marketplace.json"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m root
    _pmp "$wt" '[{"name": "a", "description": "new", "source": "./"}, {"name": "a2", "description": "sub", "source": "./sub"}]'
    git -C "$wt" add . && git -C "$wt" commit -q -m desc && git -C "$wt" push -q origin HEAD:main
    _upstream_commit a-skills v2
}

@test "#2582: a merge with root marketplace drift only warns, changes no file, and counts commits" {
    local before
    _drift_setup
    cp "$MONO/.claude-plugin/marketplace.json" "$TEST_TEMP_HOME/rmp.before"
    before=$(git -C "$MONO" rev-parse HEAD)
    _run
    assert_success
    assert_output --partial "Upstream merged: 1"
    assert_output --partial "Upstream commits merged: 2"
    assert_output --partial "Marketplace drift: 1"
    assert_output --partial "entry a description 불일치, push 전 sync 필요"
    assert_output --partial "entry a2 누락"
    assert_output --partial "sync 먼저"
    assert_output --partial "skills-sync upstream pull a-skills --sync-marketplace"
    cmp "$MONO/.claude-plugin/marketplace.json" "$TEST_TEMP_HOME/rmp.before"
    assert_equal "$(git -C "$MONO" rev-list --count --first-parent "$before..HEAD")" 1
    assert_equal "$(git -C "$MONO" status --porcelain --untracked-files=no)" ""
    # A rerun with --sync-marketplace repairs the already merged repo.
    _run --sync-marketplace
    assert_success
    assert_output --partial "Marketplace synced: 1"
    assert_equal "$(git -C "$MONO" log -1 --format=%s)" "chore(marketplace): sync a-skills with the merged upstream"
}

@test "#2582: --sync-marketplace adds one sync commit on the merge; root matches the plugin marketplace" {
    local before want got
    _drift_setup
    jq --indent 2 '.plugins += [{name: "gone", description: "g", source: {source: "github", repo: "o/a-skills"}}]' \
        "$MONO/.claude-plugin/marketplace.json" >"$TEST_TEMP_HOME/r" && mv "$TEST_TEMP_HOME/r" "$MONO/.claude-plugin/marketplace.json"
    git -C "$MONO" commit -q -am gone
    before=$(git -C "$MONO" rev-parse HEAD)
    _run --sync-marketplace
    assert_success
    assert_equal "$(git -C "$MONO" rev-list --count --first-parent "$before..HEAD")" 2
    assert_equal "$(git -C "$MONO" log -1 --format=%s)" "chore(marketplace): sync a-skills with the merged upstream"
    assert_equal "$(git -C "$MONO" log -1 --format=%s HEAD^)" "Merge upstream file://$TEST_TEMP_HOME/up/a-skills.git into plugins/a-skills"
    assert_equal "$(git -C "$MONO" diff --name-only HEAD^ HEAD)" ".claude-plugin/marketplace.json"
    # Same mapping as the monorepo tests/marketplace-list.sh expected().
    want='[{"description":"new","name":"a","source":{"repo":"o/a-skills","source":"github"}},{"description":"sub","name":"a2","source":{"path":"sub","source":"git-subdir","url":"o/a-skills"}},{"description":"g","name":"gone","source":{"repo":"o/a-skills","source":"github"}}]'
    got=$(jq -cS '.plugins | sort_by(.name)' "$MONO/.claude-plugin/marketplace.json")
    assert_equal "$got" "$want"
    # A root-only entry is never deleted: it stays a warned drift.
    assert_output --partial "entry gone 루트에만 있음, 직접 삭제 필요"
    assert_output --partial "Marketplace drift: 1"
    assert_equal "$(git -C "$MONO" status --porcelain --untracked-files=no)" ""
}

@test "#2582: a plugin without its own marketplace.json is skipped silently" {
    local url
    url=$(_upstream a-skills)
    _add a-skills "$url"
    printf '{"a-skills": "%s"}\n' "$url" >"$PDIR/marketplaces.json"
    mkdir -p "$MONO/.claude-plugin"
    printf '{"name": "skills", "owner": {"name": "o"}, "plugins": []}\n' >"$MONO/.claude-plugin/marketplace.json"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m root
    _upstream_commit a-skills v2
    _run --sync-marketplace
    assert_success
    assert_output --partial "Upstream merged: 1"
    refute_output --partial "Marketplace drift"
    refute_output --partial "드리프트"
    assert_equal "$(git -C "$MONO" log -1 --format=%s)" "Merge upstream $url into plugins/a-skills"
}

# _verify_setup — monorepo with origin https://github.com/o/skills.git (redirected
# to a local bare repo), pushed; a-skills has plugin.json 1.2.0, b-skills has none.
# A gh stub answers from $GHD/{runs,jobs,mirror-<repo>}.json and logs to $GHD/gh.log.
_verify_setup() {
    local url
    url=$(_upstream a-skills)
    _add a-skills "$url"
    printf '{"a-skills": "%s"}\n' "$url" >"$PDIR/marketplaces.json"
    mkdir -p "$MONO/plugins/a-skills/.claude-plugin" "$MONO/plugins/b-skills"
    printf '{"name": "a", "version": "1.2.0"}\n' >"$MONO/plugins/a-skills/.claude-plugin/plugin.json"
    printf 'b\n' >"$MONO/plugins/b-skills/f"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m plugin
    git init -q --bare -b main "$TEST_TEMP_HOME/origin.git"
    # origin is this URL here: drop setup's redirect of it to the upstream fixture.
    git config --global --unset url."file://$TEST_TEMP_HOME/upskills".insteadOf
    git -C "$MONO" remote add origin https://github.com/o/skills.git
    git -C "$MONO" config url."file://$TEST_TEMP_HOME/origin.git".insteadOf https://github.com/o/skills.git
    git -C "$MONO" push -q origin main
    export GHD="$TEST_TEMP_HOME/ghd"
    mkdir -p "$GHD" "$TEST_TEMP_HOME/bin"
    cat >"$TEST_TEMP_HOME/bin/gh" <<'EOF'
#!/bin/bash
printf 'GH_HOST=%s %s\n' "${GH_HOST:-}" "$*" >>"$GHD/gh.log"
case "$*" in
*"actions/runs?head_sha="*) cat "$GHD/runs.json" ;;
*/jobs) cat "$GHD/jobs.json" ;;
*"api repos/o/skills") ;;
*/contents/*)
    r="$*"
    r="${r#*repos/}"
    r="${r#*/}"
    cat "$GHD/mirror-${r%%/*}.json" 2>/dev/null || exit 1
    ;;
*) exit 1 ;;
esac
EOF
    chmod +x "$TEST_TEMP_HOME/bin/gh"
    printf '{"version": "1.2.0"}\n' >"$GHD/mirror-a-skills.json"
    printf '{"total_count": 1, "workflow_runs": [{"id": 7, "status": "completed", "conclusion": "success"}]}\n' >"$GHD/runs.json"
}

_verify() {
    PATH="$TEST_TEMP_HOME/bin:$PATH" _run --verify "$@"
}

@test "#2582: --verify passes when pushed, CI green and mirrors current; it changes nothing" {
    local head
    _verify_setup
    head=$(git -C "$MONO" rev-parse HEAD)
    _verify
    assert_success
    assert_output --partial "pushed: HEAD"
    assert_output --partial "CI run 7: success"
    assert_output --partial "mirror a-skills: 1.2.0"
    assert_output --partial "verify 통과"
    run cat "$GHD/gh.log"
    assert_output --partial "GH_HOST=github.com api repos/o/skills/actions/runs?head_sha=$head"
    assert_output --partial "repos/o/a-skills/contents/.claude-plugin/plugin.json"
    refute_output --partial "b-skills"
    # (e) a stale mirror warns and fails.
    printf '{"version": "1.1.0"}\n' >"$GHD/mirror-a-skills.json"
    _verify --plugin a-skills
    assert_failure 1
    assert_output --partial "mirror a-skills 아직 1.1.0 (모노레포 1.2.0)"
    # (f) a failed lookup prints a command that can be pasted as is (#2627).
    rm "$GHD/runs.json"
    _verify
    assert_failure 1
    assert_output --partial "GH_HOST=github.com gh api 'repos/o/skills/actions/runs?head_sha=$head'"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$head"
    assert_equal "$(git -C "$MONO" status --porcelain --untracked-files=no)" ""
}

@test "#2582: --verify fails on an unpushed HEAD, a missing CI run, and a failed run naming its jobs" {
    local head
    _verify_setup
    # (b) duplicate runs: the latest completed one decides; failed jobs are named.
    printf '{"workflow_runs": [{"id": 3, "status": "completed", "conclusion": "cancelled"}, {"id": 5, "status": "completed", "conclusion": "failure"}]}\n' >"$GHD/runs.json"
    printf '{"jobs": [{"name": "lint", "conclusion": "success"}, {"name": "test", "conclusion": "failure"}]}\n' >"$GHD/jobs.json"
    _verify
    assert_failure 1
    assert_output --partial "같은 커밋의 CI run 2개"
    assert_output --partial "CI run 5: failure — 실패 job: test"
    assert_output --partial "--sync-marketplace"
    # (c) no run yet: delay warning plus the manual trigger.
    printf '{"total_count": 0, "workflow_runs": []}\n' >"$GHD/runs.json"
    _verify
    assert_failure 1
    assert_output --partial "push 이벤트 미전달 가능"
    assert_output --partial "gh workflow run validate --ref main"
    # (a) unpushed: push hint, no CI query.
    git -C "$MONO" commit -q --allow-empty -m local
    head=$(git -C "$MONO" rev-parse HEAD)
    : >"$GHD/gh.log"
    _verify
    assert_failure 1
    assert_output --partial "push 전: HEAD 가 origin/main 보다 1커밋 앞섬"
    assert_output --partial "push origin main"
    [ ! -s "$GHD/gh.log" ]
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$head"
    assert_equal "$(git -C "$MONO" rev-parse origin/main)" "$(git -C "$MONO" rev-parse HEAD^)"
}

@test "#2582: --verify reports a pending run and a HEAD behind origin instead of passing" {
    local head
    _verify_setup
    # A pending run with no failure: the empty id must not shift the fields.
    printf '{"workflow_runs": [{"id": 4, "workflow_id": 1, "status": "in_progress", "conclusion": null}, {"id": 2, "workflow_id": 2, "status": "completed", "conclusion": "success"}]}\n' >"$GHD/runs.json"
    _verify
    assert_failure 1
    assert_output --partial "CI run 1개 진행 중"
    run cat "$GHD/gh.log"
    refute_output --partial "/jobs"
    # Behind origin: never claim "pushed", no CI query.
    head=$(git -C "$MONO" rev-parse HEAD)
    git -C "$MONO" commit -q --allow-empty -m newer
    git -C "$MONO" push -q origin main
    git -C "$MONO" reset -q --hard "$head"
    : >"$GHD/gh.log"
    _verify
    assert_failure 1
    assert_output --partial "1커밋 뒤처짐"
    refute_output --partial "pushed: HEAD"
    [ ! -s "$GHD/gh.log" ]
}

# --- #2604: --sync / --push ---

# _sync_setup — _verify_setup plus an upstream a-skills commit bumping plugin.json to
# 1.3.0 (its first plugin.json reached the monorepo by subtree, so nothing is local-only).
# origin.git's hook stands in for the release job: gh's mirror file follows a push.
_sync_setup() {
    local wt="$TEST_TEMP_HOME/upwt/a-skills" url
    _verify_setup
    url="file://$TEST_TEMP_HOME/up/a-skills.git"
    mkdir -p "$wt/.claude-plugin"
    printf '{"name": "a", "version": "1.2.0"}\n' >"$wt/.claude-plugin/plugin.json"
    printf 'seed\n' >"$wt/seed.txt" # a tree unlike the monorepo's, so the merge below is real
    git -C "$wt" add . && git -C "$wt" commit -q -m plugin && git -C "$wt" push -q origin HEAD:main
    _run --plugin a-skills
    git -C "$MONO" push -q origin main
    printf '{"name": "a", "version": "1.3.0"}\n' >"$wt/.claude-plugin/plugin.json"
    _upstream_commit a-skills v2
    printf '#!/bin/sh\necho '"'"'{"version": "1.3.0"}'"'"' >"%s/mirror-a-skills.json"\n' "$GHD" >"$TEST_TEMP_HOME/origin.git/hooks/post-receive"
    chmod +x "$TEST_TEMP_HOME/origin.git/hooks/post-receive"
    printf '["b-skills"]\n' >"$PDIR/skills-ghes-only.json"
    START=$(git -C "$MONO" rev-parse HEAD)
}

_sync() {
    PATH="$TEST_TEMP_HOME/bin:$PATH" _run --sync "$@"
}

@test "#2604: --sync merges without pushing and lists upstream -> mirror versions" {
    _sync_setup
    _sync --dry-run --push
    assert_success
    assert_output --partial "병합 예정 1 / push 0커밋"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
    _sync
    assert_success
    assert_output --partial "a-skills: 1.3.0 → 1.2.0 (병합)"
    assert_output --partial "upstream sync: 병합 1 / push 0커밋 / skip 0 / 실패 0"
    assert_output --partial "push origin main"
    assert_equal "$(cat "$MONO/plugins/a-skills/a.txt")" "v2"
    assert_equal "$(git -C "$TEST_TEMP_HOME/origin.git" rev-parse main)" "$START"
}

@test "#2604: --sync --push pushes, waits for a pending CI run and reports the new mirror version" {
    _sync_setup
    cp "$GHD/runs.json" "$GHD/green.json"
    printf '{"workflow_runs": []}\n' >"$GHD/runs.json"
    # Waiting is what turns the run green; the release job also adds its bump commit.
    cat >"$TEST_TEMP_HOME/bin/sleep" <<EOF
#!/bin/bash
echo slept >>"$GHD/sleep.log"
cp "$GHD/green.json" "$GHD/runs.json"
git clone -q "$TEST_TEMP_HOME/origin.git" "$TEST_TEMP_HOME/rel"
git -C "$TEST_TEMP_HOME/rel" commit -q --allow-empty -m bump
git -C "$TEST_TEMP_HOME/rel" push -q origin main
EOF
    chmod +x "$TEST_TEMP_HOME/bin/sleep"
    _sync --push
    assert_success
    assert_equal "$(wc -l <"$GHD/sleep.log" | tr -d ' ')" 1
    assert_output --partial "push 하는 커밋 1개"
    assert_output --partial "CI run 7: success"
    assert_output --partial "이후 커밋 1개"
    assert_output --partial "a-skills: 1.3.0 → 1.3.0 (병합)"
    assert_output --partial "병합 1 / push 1커밋 / skip 0 / 실패 0 / CI·미러 확인 통과"
    assert_equal "$(git -C "$TEST_TEMP_HOME/origin.git" rev-parse main^)" "$(git -C "$MONO" rev-parse HEAD)"
    # origin is ahead now: the next --push stops before merging anything.
    _upstream_commit a-skills v3
    START=$(git -C "$MONO" rev-parse HEAD)
    _sync --push
    assert_failure 1
    assert_output --partial "1커밋 앞섬 (병합 전)"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
}

@test "#2604: --sync --push exits 1 on a CI wait timeout and on a red run" {
    _sync_setup
    printf '{"workflow_runs": []}\n' >"$GHD/runs.json"
    SKILLS_SYNC_VERIFY_TIMEOUT=0 _sync --push
    assert_failure 1
    assert_output --partial "CI 대기 시간(0초) 초과"
    assert_output --partial "CI·미러 확인 미통과"
    _upstream_commit a-skills v3
    printf '{"workflow_runs": [{"id": 5, "status": "completed", "conclusion": "failure"}]}\n' >"$GHD/runs.json"
    printf '{"jobs": [{"name": "lint", "conclusion": "failure"}]}\n' >"$GHD/jobs.json"
    _sync --push
    assert_failure 1
    assert_output --partial "실패 job: lint"
}

@test "#2604: --sync skips local-only changes with the reason; an explicit policy proceeds" {
    _sync_setup
    printf 'mine\n' >"$MONO/plugins/a-skills/mine.md"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m local && git -C "$MONO" push -q origin main
    START=$(git -C "$MONO" rev-parse HEAD)
    _sync --push
    assert_success
    assert_output --partial "plugins/a-skills/mine.md"
    assert_output --partial "로컬 전용 변경으로 skip: a-skills"
    assert_output --partial "병합 0 / push 0커밋 / skip 1 (로컬 전용 변경)"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
    _sync --on-conflict upstream
    assert_success
    assert_output --partial "병합 1 / push 0커밋 / skip 0"
    assert_equal "$(cat "$MONO/plugins/a-skills/mine.md")" "mine"
}

@test "#2604: --sync merges over the release job's version bump, never over a real edit" {
    _sync_setup
    local pj="$MONO/plugins/a-skills/.claude-plugin/plugin.json"
    printf '{"name": "a", "version": "1.2.1"}\n' >"$pj"
    git -C "$MONO" commit -q -am "chore(release): bump" && git -C "$MONO" push -q origin main
    START=$(git -C "$MONO" rev-parse HEAD)
    # Both sides moved the version line, so the plain merge conflicts: upstream is newer and wins.
    _sync --on-conflict=abort
    assert_success
    assert_output --partial "release version bump replaced"
    assert_output --partial "병합 1 / push 0커밋 / skip 0 / 실패 0"
    assert_equal "$(jq -r .version "$pj")" 1.3.0
    PATH="$TEST_TEMP_HOME/bin:$PATH" _run --status
    assert_output --partial "push 대기 커밋"
    # A monorepo version above upstream is never lowered.
    git -C "$MONO" reset -q --hard "$START"
    printf '{"name": "a", "version": "2.0.0"}\n' >"$pj"
    git -C "$MONO" commit -q -am "chore(release): bump"
    _sync
    assert_failure 1
    assert_equal "$(jq -r .version "$pj")" 2.0.0
    # More than the version changed: held, even with an explicit abort policy.
    printf '{"name": "a", "version": "1.2.1", "description": "mine"}\n' >"$pj"
    git -C "$MONO" commit -q -am edit
    _sync --on-conflict=abort
    assert_success
    assert_output --partial "skip 1 (로컬 전용 변경)"
}

@test "#2604: --sync --push stops before merging when gh cannot read the monorepo" {
    _sync_setup
    printf '#!/bin/sh\nexit 1\n' >"$TEST_TEMP_HOME/bin/gh"
    _sync --push
    assert_failure 1
    assert_output --partial "gh auth status"
    assert_output --partial "gh 오류 출력 없음"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
}

@test "#2627: --push preflight shows gh's own error and the command that reproduces it" {
    _sync_setup
    cat >"$TEST_TEMP_HOME/bin/gh" <<'EOF'
#!/bin/sh
echo '{"message": "response body"}'
echo >&2
echo 'gh: Not Found (HTTP 404)' >&2
echo 'second stderr line' >&2
exit 1
EOF
    _sync --push
    assert_failure 1
    assert_output --partial "gh: Not Found (HTTP 404)"
    refute_output --partial "response body"
    refute_output --partial "second stderr line"
    assert_output --regexp "GH_HOST=[^ ]+ gh api repos/[^ ]+/[^ ]+ --jq .full_name"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
}

@test "#2604: --push is refused by the internal-PC policy, by left-over drift, and without --sync" {
    _sync_setup
    DOTFILES_SETUP_MODE=internal _sync --push
    assert_failure 1
    assert_output --partial "--push 거부"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$START"
    # A root-only marketplace entry needs a hand edit: merged, never pushed.
    _pmp "$TEST_TEMP_HOME/upwt/a-skills" '[{"name": "a", "description": "d", "source": "./"}]'
    git -C "$TEST_TEMP_HOME/upwt/a-skills" add . && _upstream_commit a-skills v3
    mkdir -p "$MONO/.claude-plugin"
    printf '{"owner": {"name": "o"}, "plugins": [{"name": "gone", "source": {"source": "github", "repo": "o/a-skills"}}]}\n' >"$MONO/.claude-plugin/marketplace.json"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m root && git -C "$MONO" push -q origin main
    START=$(git -C "$MONO" rev-parse HEAD)
    _sync --push
    assert_failure 1
    assert_output --partial "push 보류"
    assert_output --partial "병합 1 / push 0커밋"
    assert_equal "$(git -C "$TEST_TEMP_HOME/origin.git" rev-parse main)" "$START"
    _run --push
    assert_failure 2
    # Nothing can run on a work branch: not a success for a one-shot command.
    git -C "$MONO" checkout -q -b work
    _sync
    assert_failure 1
}

@test "#2604: --sync --push rides out a failed CI query and reads a release bump made during it" {
    _sync_setup
    rm "$TEST_TEMP_HOME/origin.git/hooks/post-receive"
    # First query: a network error. Second: the release job bumps, then the run reads as done.
    mv "$TEST_TEMP_HOME/bin/gh" "$TEST_TEMP_HOME/bin/gh.real"
    cat >"$TEST_TEMP_HOME/bin/gh" <<EOF
#!/bin/bash
if [[ "\$*" == *"actions/runs?head_sha="* ]]; then
    [ -e "$GHD/failed" ] || { : >"$GHD/failed"; exit 1; }
    git clone -q "$TEST_TEMP_HOME/origin.git" "$TEST_TEMP_HOME/rel"
    printf '{"name": "a", "version": "1.3.1"}\n' >"$TEST_TEMP_HOME/rel/plugins/a-skills/.claude-plugin/plugin.json"
    git -C "$TEST_TEMP_HOME/rel" commit -q -am bump
    git -C "$TEST_TEMP_HOME/rel" push -q origin main
    printf '{"version": "1.3.1"}' >"$GHD/mirror-a-skills.json"
fi
exec "$TEST_TEMP_HOME/bin/gh.real" "\$@"
EOF
    printf '#!/bin/sh\n' >"$TEST_TEMP_HOME/bin/sleep"
    chmod +x "$TEST_TEMP_HOME/bin/gh" "$TEST_TEMP_HOME/bin/sleep"
    SKILLS_SYNC_VERIFY_TIMEOUT=0900 _sync --push
    assert_success
    assert_output --partial "mirror a-skills: 1.3.1"
    assert_output --partial "CI·미러 확인 통과"
}

# --- #2619: upstream root files outside every subtree prefix ---

# _root_commit <path> <message> — commit a file to the upstream monorepo.
_root_commit() {
    mkdir -p "$(dirname "$TEST_TEMP_HOME/upskills/$1")"
    printf '%s\n' "$2" >"$TEST_TEMP_HOME/upskills/$1"
    git -C "$TEST_TEMP_HOME/upskills" add . && git -C "$TEST_TEMP_HOME/upskills" commit -q -m "$2"
}

# _root_setup — one up-to-date plugin, so only the root check has anything to say.
_root_setup() {
    A=$(_upstream a-skills)
    _add a-skills "$A"
    printf '{"a-skills": "%s"}\n' "$A" >"$PDIR/marketplaces.json"
}

@test "#2619: an upstream root change warns with its files and commits, also when every plugin is up to date" {
    local head
    _root_setup
    _root_commit scripts/release.sh "fix release push"
    _root_commit CLAUDE.md "docs claude"
    head=$(git -C "$MONO" rev-parse HEAD)
    _run
    assert_success
    assert_output --partial "Up to date: 1"
    assert_output --partial "WARN: 루트 파일: upstream 변경 — 파일 2개 (CLAUDE.md, scripts/release.sh), 커밋 2개"
    assert_output --partial "$(git -C "$TEST_TEMP_HOME/upskills" log -1 --format='%h %s' HEAD~1)"
    assert_output --partial "skills-sync upstream port-root --target $MONO"
    assert_output --partial "skills-sync upstream root-synced --target $MONO"
    # Warn only: nothing merged, and --status keeps exit 0 with the same warning.
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$head"
    _run --status
    assert_success
    assert_output --partial "루트 파일: upstream 변경"
    assert_output --partial "모두 최신"
}

@test "#2619: no root change, plugins/ docs/ changes and imported plugin history never warn" {
    local up="$TEST_TEMP_HOME/upskills"
    _root_setup
    _run
    refute_output --partial "루트 파일"
    _root_commit plugins/a-skills/scripts/x.sh "plugin work"
    _root_commit docs/note.md "docs"
    # A subtree merge brings the plugin repo's own scripts/ history in as a second parent.
    mkdir -p "$TEST_TEMP_HOME/upwt/a-skills/scripts"
    printf 'x\n' >"$TEST_TEMP_HOME/upwt/a-skills/scripts/own.sh"
    git -C "$TEST_TEMP_HOME/upwt/a-skills" add . && git -C "$TEST_TEMP_HOME/upwt/a-skills" commit -q -m "plugin own script"
    (cd "$up" && PATH="$EP:$PATH" GIT_EXEC_PATH="$EP" bash "$EP/git-subtree" add -q --prefix=plugins/b "$TEST_TEMP_HOME/upwt/a-skills" main) 2>/dev/null
    _run
    assert_success
    refute_output --partial "루트 파일"
}

@test "#2619: --root-synced stops the repeat warning; only later commits warn again" {
    local sha up="$TEST_TEMP_HOME/upskills"
    _root_setup
    _root_commit scripts/release.sh "first change"
    _run
    sha=$(git -C "$up" rev-parse HEAD)
    _run --root-synced "${sha:0:10}"
    assert_success
    _run
    assert_success
    refute_output --partial "루트 파일"
    _root_commit tests/t.sh "second change"
    _run
    assert_output --partial "파일 1개 (tests/t.sh), 커밋 1개"
    refute_output --partial "first change"
    # A bad value, an unknown commit or a mix of modes records nothing.
    _run --root-synced nope
    assert_failure 2
    _run --root-synced ""
    assert_failure 2
    _run --root-synced "$sha" --status
    assert_failure 2
    _run --root-synced 0123456789abcdef0123456789abcdef01234567
    assert_failure 1
    _run
    refute_output --partial "first change"
}

@test "#2619: a damaged checkpoint falls back to the full range" {
    _root_setup
    _root_commit scripts/release.sh "first change"
    _run
    _run --root-synced "$(git -C "$TEST_TEMP_HOME/upskills" rev-parse HEAD)"
    assert_success
    printf 'garbage\n' >"$MONO/.git/skills-sync-root-synced"
    _run
    assert_success
    assert_output --partial "확인 지점을 읽을 수 없어 전체 범위"
    assert_output --partial "first change"
}

@test "#2619: a failed upstream monorepo fetch only warns; the clone of upstream itself is not checked" {
    _root_setup
    _root_commit scripts/release.sh "first change"
    mv "$TEST_TEMP_HOME/upskills" "$TEST_TEMP_HOME/gone"
    _run --status
    assert_success
    assert_output --partial "루트 파일: upstream fetch failed — 확인 불가"
    assert_output --partial "Fetch failed: 0"
    mv "$TEST_TEMP_HOME/gone" "$TEST_TEMP_HOME/upskills"
    git -C "$MONO" remote add origin git@github.com:o/skills.git
    _run
    assert_success
    refute_output --partial "루트 파일"
}

# --- #2621: content-based port list, --port-root, bare --root-synced, sync summary ---

_port() {
    _run --port-root "$@" </dev/null
}

@test "#2621: a file whose content already matches HEAD, or that only the monorepo has, is not listed" {
    _root_setup
    _root_commit scripts/release.sh "same"
    _root_commit tests/t.sh "different"
    mkdir -p "$MONO/scripts"
    printf 'same\n' >"$MONO/scripts/release.sh"
    printf 'own\n' >"$MONO/scripts/downstream-only.sh"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m "manual port"
    _run
    assert_output --partial "파일 1개 (tests/t.sh), 커밋 1개"
    refute_output --partial "release.sh"
    refute_output --partial "downstream-only.sh"
    # Everything ported by hand: nothing left to warn about.
    mkdir -p "$MONO/tests"
    printf 'different\n' >"$MONO/tests/t.sh"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m "manual port 2"
    _run
    assert_success
    refute_output --partial "루트 파일"
}

@test "#2621: --port-root --yes ports new, deleted and symlink files in one commit and records the checkpoint" {
    local up="$TEST_TEMP_HOME/upskills" start
    _root_setup
    mkdir -p "$MONO/scripts"
    printf 'old\n' >"$MONO/scripts/gone.sh"
    printf 'real\n' >"$MONO/AGENTS.md"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m base
    _root_commit scripts/gone.sh "old"
    git -C "$up" rm -q scripts/gone.sh
    ln -s CLAUDE.md "$up/AGENTS.md"
    _root_commit "tests/a b.sh" "new test"
    _root_commit CLAUDE.md "claude"
    start=$(git -C "$MONO" rev-parse HEAD)
    # No terminal and no --yes: nothing changes.
    _port
    assert_failure 1
    assert_output --partial "--yes 가 필요합니다"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$start"
    # A prefix or color setting of the user must not break the patch.
    git config --global diff.noprefix true
    git config --global color.ui always
    _port --yes
    assert_success
    assert_output --partial "4개 포트 커밋"
    assert_equal "$(git -C "$MONO" rev-parse HEAD^)" "$start"
    assert_equal "$(git -C "$MONO" status --porcelain)" ""
    assert_equal "$(readlink "$MONO/AGENTS.md")" "CLAUDE.md"
    assert_equal "$(cat "$MONO/tests/a b.sh")" "new test"
    [ ! -e "$MONO/scripts/gone.sh" ]
    assert_equal "$(cat "$MONO/.git/skills-sync-root-synced")" "$(git -C "$up" rev-parse HEAD)"
    _run
    refute_output --partial "루트 파일"
    _port --yes
    assert_success
    assert_output --partial "포트할 내용 없음"
}

@test "#2621: --port-root --file ports only the named file; an unknown path changes nothing" {
    _root_setup
    _root_commit scripts/release.sh "release"
    _root_commit tests/t.sh "test"
    _port --yes --file scripts/nope.sh
    assert_failure 2
    [ ! -e "$MONO/scripts" ]
    _port --yes --file scripts/release.sh
    assert_success
    assert_output --partial "루트 파일 1개 남음"
    [ ! -e "$MONO/.git/skills-sync-root-synced" ]
    _run
    assert_output --partial "파일 1개 (tests/t.sh)"
    # The last pending file completes the port.
    _port --yes --file=tests/t.sh
    assert_success
    [ -s "$MONO/.git/skills-sync-root-synced" ]
    _run --file tests/t.sh
    assert_failure 2
    _port --status
    assert_failure 2
}

@test "#2621: a file that cannot be applied is reported, the others are ported, no checkpoint" {
    _root_setup
    _root_commit scripts/release.sh "release"
    _root_commit tests/t.sh "test"
    mkdir -p "$MONO/tests"
    printf 'mine\n' >"$MONO/tests/t.sh" # untracked: never overwritten
    _port --yes
    assert_failure 1
    assert_output --partial "tests/t.sh: 적용 실패"
    assert_equal "$(cat "$MONO/tests/t.sh")" "mine"
    assert_equal "$(cat "$MONO/scripts/release.sh")" "release"
    [ ! -e "$MONO/.git/skills-sync-root-synced" ]
}

@test "#2621: a rejected port commit is rolled back and records no checkpoint" {
    local start
    _root_setup
    _root_commit scripts/release.sh "release"
    start=$(git -C "$MONO" rev-parse HEAD)
    printf '#!/bin/sh\necho nope >&2\nexit 1\n' >"$MONO/.git/hooks/pre-commit"
    chmod +x "$MONO/.git/hooks/pre-commit"
    _port --yes
    assert_failure 1
    assert_output --partial "커밋 실패 (되돌림) — nope"
    assert_equal "$(git -C "$MONO" rev-parse HEAD)" "$start"
    assert_equal "$(git -C "$MONO" status --porcelain)" ""
    [ ! -e "$MONO/.git/skills-sync-root-synced" ]
}

@test "#2621: edits made while --port-root waits for an answer are kept and nothing is ported" {
    script -qefc true /dev/null >/dev/null 2>&1 </dev/null || skip "needs util-linux script (a pty)"
    local log="$TEST_TEMP_HOME/tty.log"
    _root_setup
    _root_commit scripts/release.sh "release"
    {
        for _ in $(seq 200); do
            grep -q '바꿀까요' "$log" 2>/dev/null && break
            sleep 0.1
        done
        printf 'wip\n' >"$MONO/plugins/a-skills/a.txt"
        printf 'y\n'
        sleep 1
    } | script -qefc "bash '$PDIR/git-subtree-pull-skills.sh' --target '$MONO' --port-root" "$log" >/dev/null || true
    grep -q '모노레포가 바뀌었습니다' "$log"
    assert_equal "$(cat "$MONO/plugins/a-skills/a.txt")" "wip"
    [ ! -e "$MONO/scripts" ]
}

@test "#2621: --port-root asks per file on a terminal and ports only the accepted ones" {
    script -qefc true /dev/null >/dev/null 2>&1 </dev/null || skip "needs util-linux script (a pty)"
    local log="$TEST_TEMP_HOME/tty.log"
    _root_setup
    _root_commit scripts/release.sh "release"
    _root_commit tests/t.sh "test"
    {
        for _ in $(seq 200); do
            grep -q '바꿀까요' "$log" 2>/dev/null && break
            sleep 0.1
        done
        printf 'y\nn\n'
        sleep 1
    } | script -qefc "bash '$PDIR/git-subtree-pull-skills.sh' --target '$MONO' --port-root" "$log" >/dev/null
    assert_equal "$(cat "$MONO/scripts/release.sh")" "release"
    [ ! -e "$MONO/tests" ]
    [ ! -e "$MONO/.git/skills-sync-root-synced" ]
    grep -q '1개 남음' "$log"
}

@test "#2621: a bare --root-synced records the tip last reported, not a newer or an unseen one" {
    local sha up="$TEST_TEMP_HOME/upskills"
    _root_setup
    _root_commit scripts/release.sh "first change"
    _run --root-synced
    assert_failure 1
    assert_output --partial "보고된 루트 변경이 없습니다"
    # skills-sync's mirror-lag probe throws the output away: that is not a report.
    SKILLS_SYNC_SKIP_ROOT=1 _run --status
    refute_output --partial "루트 파일"
    _run --root-synced
    assert_failure 1
    _run
    sha=$(git -C "$up" rev-parse HEAD)
    _root_commit tests/t.sh "second change"
    _run --root-synced
    assert_success
    assert_equal "$(cat "$MONO/.git/skills-sync-root-synced")" "$sha"
    _run
    assert_output --partial "파일 1개 (tests/t.sh)"
}

@test "#2621: --sync ends with the root files left to port, or says there are none" {
    _root_setup
    _run --sync
    assert_success
    assert_output --partial "루트 포트 남은 파일 없음"
    _root_commit scripts/release.sh "release"
    _run --sync
    assert_success
    assert_output --partial "루트 포트 1개 파일 남음 — skills-sync upstream port-root"
    mv "$TEST_TEMP_HOME/upskills" "$TEST_TEMP_HOME/gone"
    _run --sync
    assert_success
    assert_output --partial "루트 포트: 확인 불가"
}

@test "#2621: a bare --root-synced ignores a tip --file never showed and never moves back" {
    local sha newer up="$TEST_TEMP_HOME/upskills"
    _root_setup
    _root_commit scripts/release.sh "release"
    _run
    sha=$(git -C "$up" rev-parse HEAD)
    _root_commit tests/t.sh "unseen"
    _port --yes --file scripts/release.sh
    assert_success
    _run --root-synced
    assert_success
    assert_equal "$(cat "$MONO/.git/skills-sync-root-synced")" "$sha"
    newer=$(git -C "$up" rev-parse HEAD)
    _run --root-synced "$newer"
    assert_success
    _run --root-synced
    assert_success
    assert_equal "$(cat "$MONO/.git/skills-sync-root-synced")" "$newer"
    _port --file=
    assert_failure 2
}

@test "#2621: --port-root handles an upstream file that became a directory" {
    local up="$TEST_TEMP_HOME/upskills"
    _root_setup
    mkdir -p "$MONO/scripts"
    printf 'file\n' >"$MONO/scripts/x"
    git -C "$MONO" add . && git -C "$MONO" commit -q -m base
    _root_commit scripts/x "file"
    git -C "$up" rm -q scripts/x
    _root_commit scripts/x/y "nested"
    _port --yes
    assert_success
    assert_equal "$(cat "$MONO/scripts/x/y")" "nested"
    assert_equal "$(git -C "$MONO" status --porcelain)" ""
}
