#!/usr/bin/env bats
# tests/bats/tools/git_clone_skills.bats
# Validate git-clone-skills.sh: syntax, options, manifest-driven repo
# selection, idempotent cloning, and fork upstream registration.
#
# Every test runs fully offline. Network access is prevented two ways:
#   1. PATH is replaced with a minimal stub directory (`_setup_stub_path`),
#      so the only `git` and `gh` reachable are the stubs written here.
#   2. The `git` stub rewrites any `https://<host>/<owner>/<repo>.git` URL
#      passed to `git clone` into a local bare repo under $FAKE_REMOTES.
# A repo with no local bare fixture therefore fails to clone, which is how
# the failure/exit-code path is exercised.

load '../test_helper'

SCRIPT_UNDER_TEST="${DOTFILES_ROOT}/claude/plugin/git-clone-skills.sh"

setup() {
    setup_isolated_home
}

teardown() {
    teardown_isolated_home
}

# --- fixtures ---------------------------------------------------------------

# Write a manifest with two dEitY719 repos and one foreign-owner repo, so
# the default owner filter and --all / --owner can be told apart.
_write_manifest() {
    MANIFEST="${TEST_TEMP_HOME}/marketplaces.json"
    cat >"$MANIFEST" <<'JSON'
{
  "alpha-mkt": "dEitY719/alpha-skills",
  "beta-mkt": "otherowner/beta-skills",
  "gamma-mkt": "dEitY719/gamma-skills"
}
JSON
}

# Minimal PATH containing only the utilities the script needs plus our
# stubs. Guarantees no real `gh` and no network-capable `git` is reachable.
_setup_stub_path() {
    STUB_BIN="${TEST_TEMP_HOME}/stub-bin"
    FAKE_REMOTES="${TEST_TEMP_HOME}/remotes"
    GIT_CALL_LOG="${TEST_TEMP_HOME}/git-calls.log"
    GH_CALL_LOG="${TEST_TEMP_HOME}/gh-calls.log"
    GH_PARENTS="${TEST_TEMP_HOME}/gh-parents"
    mkdir -p "$STUB_BIN" "$FAKE_REMOTES" "$GH_PARENTS"
    : >"$GIT_CALL_LOG"
    : >"$GH_CALL_LOG"

    REAL_GIT="$(command -v git)"

    local util util_path
    for util in bash env dirname basename mkdir sort cat sed tr grep rm uname jq; do
        util_path="$(command -v "$util" 2>/dev/null)" || continue
        ln -sf "$util_path" "${STUB_BIN}/${util}"
    done

    cat >"${STUB_BIN}/git" <<EOF
#!/bin/bash
# Test stub: rewrite remote https URLs on \`git clone\` to local bare repos.
printf 'git %s\n' "\$*" >>"${GIT_CALL_LOG}"
args=()
if [ "\${1:-}" = "clone" ]; then
    for a in "\$@"; do
        case "\$a" in
        https://*) a="${FAKE_REMOTES}/\${a##*/}" ;;
        esac
        args+=("\$a")
    done
else
    args=("\$@")
fi
exec "${REAL_GIT}" "\${args[@]}"
EOF
    chmod +x "${STUB_BIN}/git"
}

# `gh repo view <owner>/<repo> --json parent` stub.
# Returns ${GH_PARENTS}/<repo>.json when present, else {"parent":null}.
# Set GH_STUB_FAIL=1 in the child env to simulate an API/auth failure.
#
# The stub deliberately mirrors the real CLI's *flag contract*, not just its
# output: `gh repo view` takes the repository as a POSITIONAL argument and
# rejects `--repo` (that flag belongs to `gh pr` / `gh issue` / `gh api`).
# An earlier permissive stub scraped the value after `--repo` and accepted
# anything, so it passed against a script whose every real gh call died with
# `unknown flag: --repo` — the warning path swallowed it and all 16 upstream
# probes silently no-op'd. Rejecting unknown flags here is what makes this
# suite able to catch that class of bug at all.
_install_gh_stub() {
    cat >"${STUB_BIN}/gh" <<EOF
#!/bin/bash
printf 'gh %s [GH_HOST=%s]\n' "\$*" "\${GH_HOST:-}" >>"${GH_CALL_LOG}"
if [ -n "\${GH_STUB_FAIL:-}" ]; then
    echo "gh: stubbed failure" >&2
    exit 1
fi
if [ "\${1:-}" != "repo" ] || [ "\${2:-}" != "view" ]; then
    echo "gh: unsupported stub sub-command: \${1:-} \${2:-}" >&2
    exit 1
fi
shift 2
slug=""
while [ \$# -gt 0 ]; do
    case "\$1" in
    --json | -q | --jq | -t | --template | -b | --branch)
        shift 2
        ;;
    -w | --web)
        shift
        ;;
    -*)
        printf 'unknown flag: %s\n' "\$1" >&2
        exit 1
        ;;
    *)
        slug="\$1"
        shift
        ;;
    esac
done
repo="\${slug##*/}"
if [ -f "${GH_PARENTS}/\${repo}.json" ]; then
    cat "${GH_PARENTS}/\${repo}.json"
else
    echo '{"parent":null}'
fi
EOF
    chmod +x "${STUB_BIN}/gh"
}

_set_gh_parent() {
    # $1 = repo name, $2 = parent owner, $3 = parent repo
    cat >"${GH_PARENTS}/${1}.json" <<EOF
{"parent":{"owner":{"login":"$2"},"name":"$3"}}
EOF
}

# Create a local bare repo the git stub can clone from.
_make_fake_remote() {
    local name="$1"
    local work="${TEST_TEMP_HOME}/seed-${name}"
    mkdir -p "$work"
    "$REAL_GIT" -C "$work" init -q -b main
    echo "$name" >"${work}/README.md"
    "$REAL_GIT" -C "$work" -c user.name=Test -c user.email=test@example.com add README.md
    "$REAL_GIT" -C "$work" -c user.name=Test -c user.email=test@example.com commit -q -m init
    "$REAL_GIT" clone -q --bare "$work" "${FAKE_REMOTES}/${name}.git"
}

# --- syntax / usage ---------------------------------------------------------

@test "git-clone-skills.sh passes bash syntax check" {
    run bash -n "$SCRIPT_UNDER_TEST"
    assert_success
}

@test "git-clone-skills.sh is executable" {
    [ -x "$SCRIPT_UNDER_TEST" ]
}

@test "git-clone-skills.sh --help displays usage" {
    run bash "$SCRIPT_UNDER_TEST" --help
    assert_success
    assert_output --partial "Usage: git-clone-skills.sh"
    assert_output --partial "--dry-run"
    assert_output --partial "--all"
    assert_output --partial "--target"
    assert_output --partial "--owner"
    assert_output --partial "--manifest"
    assert_output --partial "--no-upstream"
}

@test "git-clone-skills.sh rejects unknown argument with exit 2" {
    run bash "$SCRIPT_UNDER_TEST" --bogus-flag
    [ "$status" -eq 2 ]
    assert_output --partial "Unknown argument: --bogus-flag"
}

@test "git-clone-skills.sh fails on missing manifest" {
    run bash "$SCRIPT_UNDER_TEST" --manifest "${TEST_TEMP_HOME}/nope.json" --dry-run
    assert_failure
    assert_output --partial "Manifest not found"
}

@test "git-clone-skills.sh fails clearly when jq is unavailable" {
    _write_manifest
    local nojq="${TEST_TEMP_HOME}/nojq-bin"
    mkdir -p "$nojq"
    local util util_path
    for util in bash dirname; do
        util_path="$(command -v "$util")"
        ln -sf "$util_path" "${nojq}/${util}"
    done

    run env PATH="$nojq" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "${TEST_TEMP_HOME}/skills" --dry-run
    assert_failure
    assert_output --partial "jq"
}

@test "git-clone-skills.sh fails on a manifest that is not valid JSON" {
    local broken="${TEST_TEMP_HOME}/broken.json"
    echo "{ not json" >"$broken"

    run bash "$SCRIPT_UNDER_TEST" \
        --manifest "$broken" --target "${TEST_TEMP_HOME}/skills" --dry-run
    assert_failure
    assert_output --partial "Failed to read repository list from manifest"
}

# --- manifest-driven selection ---------------------------------------------

@test "git-clone-skills.sh selects only the default owner from the manifest" {
    _write_manifest
    _setup_stub_path

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "${TEST_TEMP_HOME}/skills" --dry-run
    assert_success
    assert_output --partial "alpha-skills"
    assert_output --partial "gamma-skills"
    refute_output --partial "beta-skills"
    assert_output --partial "Total: 2"
}

@test "git-clone-skills.sh --all drops the owner filter" {
    _write_manifest
    _setup_stub_path

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "${TEST_TEMP_HOME}/skills" --all --dry-run
    assert_success
    assert_output --partial "alpha-skills"
    assert_output --partial "beta-skills"
    assert_output --partial "gamma-skills"
    assert_output --partial "Total: 3"
}

@test "git-clone-skills.sh --owner replaces the default owner filter" {
    _write_manifest
    _setup_stub_path

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "${TEST_TEMP_HOME}/skills" \
        --owner otherowner --dry-run
    assert_success
    assert_output --partial "beta-skills"
    refute_output --partial "alpha-skills"
    assert_output --partial "Total: 1"
}

@test "git-clone-skills.sh reads the repo list from the manifest, not a hardcoded list" {
    _setup_stub_path
    local custom="${TEST_TEMP_HOME}/custom.json"
    cat >"$custom" <<'JSON'
{ "only-mkt": "dEitY719/solo-skills" }
JSON

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$custom" --target "${TEST_TEMP_HOME}/skills" --dry-run
    assert_success
    assert_output --partial "solo-skills"
    assert_output --partial "Total: 1"
    refute_output --partial "gh-pr-skills"
}

@test "git-clone-skills.sh uses the resolved host in the clone URL" {
    _write_manifest
    _setup_stub_path

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "${TEST_TEMP_HOME}/skills" --dry-run
    assert_success
    assert_output --partial "https://github.com/dEitY719/alpha-skills.git"
}

# --- dry-run purity ---------------------------------------------------------

@test "git-clone-skills.sh --dry-run touches no disk state" {
    _write_manifest
    _setup_stub_path
    local target="${TEST_TEMP_HOME}/skills-dry"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --dry-run
    assert_success
    assert_output --partial "DRY-RUN"
    [ ! -d "$target" ]
    [ ! -s "$GIT_CALL_LOG" ]
}

# --- real clone -------------------------------------------------------------

@test "git-clone-skills.sh clones missing repositories and creates the target dir" {
    _write_manifest
    _setup_stub_path
    _make_fake_remote "alpha-skills"
    _make_fake_remote "gamma-skills"
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_success
    assert_output --partial "alpha-skills: cloned"
    assert_output --partial "gamma-skills: cloned"
    assert_output --partial "Cloned: 2"
    assert_output --partial "Failed: 0"

    [ -f "${target}/alpha-skills/README.md" ]
    [ -f "${target}/gamma-skills/README.md" ]
    # Clone path is <target>/<repo>, owner is not part of the path.
    [ ! -d "${target}/dEitY719" ]
}

@test "git-clone-skills.sh is idempotent: existing directories are skipped" {
    _write_manifest
    _setup_stub_path
    _make_fake_remote "alpha-skills"
    _make_fake_remote "gamma-skills"
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_success

    # Marker file must survive the second run untouched.
    echo "local work" >"${target}/alpha-skills/LOCAL_MARKER"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_success
    assert_output --partial "alpha-skills: already present (skipped)"
    assert_output --partial "Already present: 2"
    assert_output --partial "Cloned: 0"
    [ -f "${target}/alpha-skills/LOCAL_MARKER" ]
}

@test "git-clone-skills.sh reports failure and exits 1 when a clone fails" {
    _write_manifest
    _setup_stub_path
    # Only alpha has a local bare fixture; gamma's clone must fail.
    _make_fake_remote "alpha-skills"
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_failure
    assert_output --partial "alpha-skills: cloned"
    assert_output --partial "gamma-skills: git clone failed"
    assert_output --partial "Failed: 1"
}

# --- upstream registration --------------------------------------------------

@test "git-clone-skills.sh adds an upstream remote for forks" {
    _write_manifest
    _setup_stub_path
    _install_gh_stub
    _make_fake_remote "alpha-skills"
    _make_fake_remote "gamma-skills"
    _set_gh_parent "alpha-skills" "upstreamowner" "alpha-skills"
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_success
    assert_output --partial "alpha-skills: upstream remote added (upstreamowner/alpha-skills)"
    assert_output --partial "Upstream added: 1"

    run "$REAL_GIT" -C "${target}/alpha-skills" config --get remote.upstream.url
    assert_success
    assert_output "https://github.com/upstreamowner/alpha-skills.git"

    # Non-fork repo must not get an upstream remote.
    run "$REAL_GIT" -C "${target}/gamma-skills" config --get remote.upstream.url
    assert_failure
}

@test "git-clone-skills.sh pins GH_HOST and the repo slug on every gh call" {
    _write_manifest
    _setup_stub_path
    _install_gh_stub
    _make_fake_remote "alpha-skills"
    _make_fake_remote "gamma-skills"
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_success

    # Both halves of the #1403/#1407 contract, read off the stub's own log:
    # the repository is pinned by the positional slug (gh repo view has no
    # --repo flag) and the server by the GH_HOST the stub was invoked with.
    grep -q -- "gh repo view dEitY719/alpha-skills" "$GH_CALL_LOG"
    grep -q -- "--json parent" "$GH_CALL_LOG"
    grep -q -- "GH_HOST=github.com" "$GH_CALL_LOG"

    # A bare `gh repo view --json ...` would read whatever repo the cwd points
    # at, so the slug must never regress to being absent.
    refute grep -q -E "gh repo view (--|-)" "$GH_CALL_LOG"
}

@test "git-clone-skills.sh succeeds with only a warning when gh is absent" {
    _write_manifest
    _setup_stub_path
    # No _install_gh_stub: the minimal PATH has no gh at all.
    _make_fake_remote "alpha-skills"
    _make_fake_remote "gamma-skills"
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_success
    assert_output --partial "gh not found"
    assert_output --partial "Cloned: 2"
    assert_output --partial "Upstream added: 0"
    assert_output --partial "Failed: 0"
}

@test "git-clone-skills.sh succeeds with only a warning when gh fails" {
    _write_manifest
    _setup_stub_path
    _install_gh_stub
    _make_fake_remote "alpha-skills"
    _make_fake_remote "gamma-skills"
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" GH_STUB_FAIL=1 bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_success
    assert_output --partial "upstream detection skipped"
    assert_output --partial "Cloned: 2"
    assert_output --partial "Failed: 0"
}

@test "git-clone-skills.sh --no-upstream skips fork detection entirely" {
    _write_manifest
    _setup_stub_path
    _install_gh_stub
    _make_fake_remote "alpha-skills"
    _make_fake_remote "gamma-skills"
    _set_gh_parent "alpha-skills" "upstreamowner" "alpha-skills"
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --no-upstream
    assert_success
    assert_output --partial "Cloned: 2"
    assert_output --partial "Upstream added: 0"
    [ ! -s "$GH_CALL_LOG" ]

    run "$REAL_GIT" -C "${target}/alpha-skills" config --get remote.upstream.url
    assert_failure
}

@test "git-clone-skills.sh leaves a pre-existing upstream remote alone" {
    _write_manifest
    _setup_stub_path
    _install_gh_stub
    _make_fake_remote "alpha-skills"
    _make_fake_remote "gamma-skills"
    _set_gh_parent "alpha-skills" "upstreamowner" "alpha-skills"
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_success

    "$REAL_GIT" -C "${target}/alpha-skills" remote set-url upstream \
        "https://github.com/handpicked/upstream.git"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_success
    assert_output --partial "Already present: 2"

    run "$REAL_GIT" -C "${target}/alpha-skills" config --get remote.upstream.url
    assert_success
    assert_output "https://github.com/handpicked/upstream.git"
}

# --- integration with the real manifest ------------------------------------

@test "git-clone-skills.sh default manifest yields the dEitY719 skill repos" {
    _setup_stub_path

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --target "${TEST_TEMP_HOME}/skills" --dry-run
    assert_success
    assert_output --partial "gh-pr-skills"
    refute_output --partial "anthropics/skills"
}

@test "git-clone-skills.sh registers a shell alias and help entry" {
    grep -q "alias git-clone-skills=" "${DOTFILES_ROOT}/shell-common/aliases/claude_plugins.sh"
    grep -q "git-clone-skills" "${DOTFILES_ROOT}/shell-common/functions/claude_plugins_help.sh"
}

@test "git-clone-skills.sh warns and fails on an existing non-git directory, never deleting it" {
    _write_manifest
    _setup_stub_path
    _make_fake_remote "gamma-skills"
    local target="${TEST_TEMP_HOME}/skills"
    mkdir -p "${target}/alpha-skills"
    echo "partial" >"${target}/alpha-skills/LEFTOVER"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_failure
    assert_output --partial "alpha-skills: ${target}/alpha-skills exists but is not a git repository"
    assert_output --partial "Failed: 1"
    assert_output --partial "Cloned: 1"
    [ -f "${target}/alpha-skills/LEFTOVER" ]
}

# --- folder map (skills-workspace.local.json, #2241) ------------------------

# The map is read from next to the manifest, so writing it beside the
# temp manifest keeps a developer's real local map out of these tests.
_write_folder_map() {
    printf '%s\n' "$1" >"$(dirname "$MANIFEST")/skills-workspace.local.json"
}

@test "git-clone-skills.sh clones a mapped repo into its mapped folder name" {
    _write_manifest
    _setup_stub_path
    _make_fake_remote "alpha-skills"
    _make_fake_remote "gamma-skills"
    _write_folder_map '{"alpha-skills": "alpha"}'
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_success
    assert_output --partial "Cloned: 2"
    [ -f "${target}/alpha/README.md" ]
    [ ! -e "${target}/alpha-skills" ]
    [ -f "${target}/gamma-skills/README.md" ]

    # Second run finds the mapped folder and skips it.
    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_success
    assert_output --partial "Already present: 2"
}

@test "git-clone-skills.sh --dry-run shows the mapped destination" {
    _write_manifest
    _setup_stub_path
    _write_folder_map '{"alpha-skills": "alpha"}'
    local target="${TEST_TEMP_HOME}/skills-dry"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --dry-run
    assert_success
    assert_output --partial "-> ${target}/alpha (dry-run)"
    [ ! -d "$target" ]
}

@test "git-clone-skills.sh rejects a folder map that is not valid JSON" {
    _write_manifest
    _setup_stub_path
    _write_folder_map '{"alpha-skills": '
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_failure
    assert_output --partial "skills-workspace.local.json"
    [ ! -d "$target" ]
}

@test "git-clone-skills.sh rejects a folder map that is not an object of strings" {
    _write_manifest
    _setup_stub_path
    local target="${TEST_TEMP_HOME}/skills" map
    for map in '["alpha"]' '{"alpha-skills": 1}'; do
        _write_folder_map "$map"
        run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
            --manifest "$MANIFEST" --target "$target"
        assert_failure
        assert_output --partial "skills-workspace.local.json"
        [ ! -d "$target" ]
    done
}

@test "git-clone-skills.sh rejects unsafe folder names in the map" {
    _write_manifest
    _setup_stub_path
    local target="${TEST_TEMP_HOME}/skills" bad
    for bad in '../escape' '/abs/path' 'a/b' '..' '.' '' '.hidden'; do
        _write_folder_map "{\"alpha-skills\": \"${bad}\"}"
        run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
            --manifest "$MANIFEST" --target "$target"
        assert_failure
        assert_output --partial "Invalid folder name"
        [ ! -d "$target" ]
        [ ! -e "${TEST_TEMP_HOME}/escape" ]
    done
}

@test "git-clone-skills.sh fails when two repos resolve to the same folder" {
    _write_manifest
    _setup_stub_path
    _make_fake_remote "alpha-skills"
    _make_fake_remote "gamma-skills"
    _write_folder_map '{"alpha-skills": "gamma-skills"}'
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_failure
    assert_output --partial "already used by another repository"
    assert_output --partial "Failed: 1"
}

@test "git-clone-skills.sh does not re-clone a repo already present under its default name" {
    _write_manifest
    _setup_stub_path
    _make_fake_remote "alpha-skills"
    _make_fake_remote "gamma-skills"
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_success

    _write_folder_map '{"alpha-skills": "alpha"}'
    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_success
    assert_output --partial "already cloned as 'alpha-skills'"
    [ ! -e "${target}/alpha" ]
}

@test "git-clone-skills.sh rejects a map with duplicate folders before cloning anything" {
    _write_manifest
    _setup_stub_path
    _make_fake_remote "alpha-skills"
    _make_fake_remote "gamma-skills"
    _write_folder_map '{"alpha-skills": "shared", "gamma-skills": "shared"}'
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_failure
    assert_output --partial "same folder"
    [ ! -d "$target" ]
}

@test "git-clone-skills.sh fails when a mapped folder holds a different repository" {
    _write_manifest
    _setup_stub_path
    _make_fake_remote "gamma-skills"
    local target="${TEST_TEMP_HOME}/skills"
    mkdir -p "${target}/alpha"
    "$REAL_GIT" -C "${target}/alpha" init -q
    "$REAL_GIT" -C "${target}/alpha" remote add origin "https://github.com/someone/unrelated.git"
    _write_folder_map '{"alpha-skills": "alpha"}'

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target"
    assert_failure
    assert_output --partial "holds a different repository"
    assert_output --partial "Failed: 1"
}

# --- repo overlay (skills-workspace-repos.local.json, #2244) ------------------

# Read from next to the manifest like the folder map, so --manifest pointing
# at a temp manifest only ever sees the overlay written beside it here.
_write_repo_overlay() {
    printf '%s\n' "$1" >"$(dirname "$MANIFEST")/skills-workspace-repos.local.json"
}

@test "git-clone-skills.sh clones overlay repos past the owner filter" {
    _write_manifest
    _setup_stub_path
    _make_fake_remote "alpha-skills"
    _make_fake_remote "gamma-skills"
    _make_fake_remote "delta-skills"
    _write_repo_overlay '{"delta": "corpowner/delta-skills", "dup": "dEitY719/alpha-skills"}'
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --no-upstream
    assert_success
    assert_output --partial "Cloned: 3"
    [ -f "${target}/delta-skills/README.md" ]
    # Tracked foreign-owner entries keep the filter.
    [ ! -e "${target}/beta-skills" ]
}

@test "git-clone-skills.sh overlay repos honour the folder map" {
    _write_manifest
    _setup_stub_path
    _write_repo_overlay '{"delta": "corpowner/delta-skills"}'
    _write_folder_map '{"delta-skills": "delta"}'
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --dry-run
    assert_success
    assert_output --partial "-> ${target}/delta (dry-run)"
}

@test "git-clone-skills.sh without an overlay ignores marketplaces.local.json" {
    _write_manifest
    _setup_stub_path
    # Hook-written plugin overlay: installed marketplaces, not workspace repos.
    printf '%s\n' '{"official": "anthropics/claude-plugins-official"}' \
        >"$(dirname "$MANIFEST")/marketplaces.local.json"
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --dry-run
    assert_success
    assert_output --partial "Total: 2"
    refute_output --partial "claude-plugins-official"
    refute_output --partial "Repo overlay"
}

@test "git-clone-skills.sh rejects an invalid repo overlay with exit 1" {
    _write_manifest
    _setup_stub_path
    local target="${TEST_TEMP_HOME}/skills" bad
    for bad in '{"delta": ' '["corpowner/delta-skills"]' '{"delta": 1}'; do
        _write_repo_overlay "$bad"
        run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
            --manifest "$MANIFEST" --target "$target"
        [ "$status" -eq 1 ]
        assert_output --partial "skills-workspace-repos.local.json"
        [ ! -d "$target" ]
    done
}

@test "git-clone-skills.sh rejects overlay owners and repo names that are not plain names" {
    _write_manifest
    _setup_stub_path
    _write_repo_overlay '{"up": "corp/..", "hidden": "corp/.hidden", "opt": "-x/delta-skills"}'
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --dry-run
    assert_failure
    assert_output --partial "invalid owner or repository name): corp/.."
    assert_output --partial "invalid owner or repository name): corp/.hidden"
    assert_output --partial "invalid owner or repository name): -x/delta-skills"
    assert_output --partial "Failed: 3"
}

@test "git-clone-skills.sh overlay value with a manifest repo name replaces that manifest slug (#2544)" {
    _write_manifest
    _setup_stub_path
    _make_fake_remote "alpha-skills"
    _make_fake_remote "gamma-skills"
    _write_repo_overlay '{"alpha-alt": "myfork/alpha-skills"}'
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --no-upstream
    assert_success
    assert_output --partial "Cloned: 2"
    refute_output --partial "already used by another repository"
    assert_output --partial "alpha-skills: manifest dEitY719/alpha-skills replaced by repo overlay"
    grep -q "myfork/alpha-skills" "$GIT_CALL_LOG"
    ! grep -q "dEitY719/alpha-skills" "$GIT_CALL_LOG"
}

@test "git-clone-skills.sh malformed overlay values do not override manifest slugs (#2544)" {
    _write_manifest
    _setup_stub_path
    _write_repo_overlay '{"bad": "x/y/alpha-skills", "dot": "corp/.gamma-skills"}'
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --dry-run
    assert_failure
    assert_output --partial "https://github.com/dEitY719/alpha-skills.git"
    assert_output --partial "https://github.com/dEitY719/gamma-skills.git"
    assert_output --partial "Malformed manifest entry (expected <owner>/<repo>): x/y/alpha-skills"
    assert_output --partial "Failed: 2"
}

@test "git-clone-skills.sh overlay override matches the repo name case-insensitively (#2544)" {
    _write_manifest
    _setup_stub_path
    _write_repo_overlay '{"a": "myfork/Alpha-Skills"}'

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "${TEST_TEMP_HOME}/skills" --dry-run
    assert_success
    assert_output --partial "myfork/Alpha-Skills.git"
    refute_output --partial "dEitY719/alpha-skills.git"
}

@test "git-clone-skills.sh warns when an existing clone's origin is not the overlay fork (#2544)" {
    _write_manifest
    _setup_stub_path
    _write_repo_overlay '{"a": "myfork/alpha-skills"}'
    local target="${TEST_TEMP_HOME}/skills"
    local upstream="https://github.com/dEitY719/alpha-skills.git"
    mkdir -p "${target}/alpha-skills"
    "$REAL_GIT" -C "${target}/alpha-skills" init -q
    "$REAL_GIT" -C "${target}/alpha-skills" remote add origin "$upstream"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --dry-run
    assert_success
    assert_output --partial "origin is not overlay myfork/alpha-skills"
    run "$REAL_GIT" -C "${target}/alpha-skills" config remote.origin.url
    assert_output "$upstream"

    "$REAL_GIT" -C "${target}/alpha-skills" remote set-url origin git@github.com:myfork/alpha-skills.git
    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --dry-run
    assert_success
    refute_output --partial "origin is not overlay"

    # GitHub slugs are case-insensitive and a trailing slash is still the same repo.
    "$REAL_GIT" -C "${target}/alpha-skills" remote set-url origin https://github.com/MyFork/alpha-skills/
    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --dry-run
    assert_success
    refute_output --partial "origin is not overlay"

    # An origin naming another repository is not the overlay repo either.
    "$REAL_GIT" -C "${target}/alpha-skills" remote set-url origin https://github.com/dEitY719/alpha-old.git
    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --dry-run
    assert_success
    assert_output --partial "origin is not overlay myfork/alpha-skills"
}

@test "git-clone-skills.sh reports an overlay fork of a monorepo member as INFO, not WARN (#2546)" {
    _write_manifest
    _setup_stub_path
    _write_monorepo_config
    mkdir -p "${TEST_TEMP_HOME}/skills/.git" "${TEST_TEMP_HOME}/skills/plugins/alpha-skills"
    _write_repo_overlay '{"a": "myfork/alpha-skills"}'

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "${TEST_TEMP_HOME}/skills" --dry-run
    assert_success
    assert_output --partial "alpha-skills: in monorepo dEitY719/skills (skipped; overlay entry kept as standalone fallback)"
    refute_output --partial "WARN"
}

@test "git-clone-skills.sh skips a monorepo member an overlay spells in another case (#2548)" {
    _write_manifest
    _setup_stub_path
    _write_monorepo_config
    mkdir -p "${TEST_TEMP_HOME}/skills/.git" "${TEST_TEMP_HOME}/skills/plugins/alpha-skills" \
        "${TEST_TEMP_HOME}/skills/plugins/delta-skills"
    # alpha replaces a manifest slug; delta is overlay-only (no manifest spelling).
    _write_repo_overlay '{"a": "myfork/Alpha-Skills", "d": "corp/Delta-Skills"}'

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "${TEST_TEMP_HOME}/skills" --dry-run
    assert_success
    assert_output --partial "alpha-skills: in monorepo dEitY719/skills"
    assert_output --partial "Delta-Skills: in monorepo dEitY719/skills"
    refute_output --partial "myfork/Alpha-Skills.git"
    refute_output --partial "corp/Delta-Skills.git"
}

@test "git-clone-skills.sh reuses a clone at the overlay spelling instead of cloning again (#2548)" {
    _write_manifest
    _setup_stub_path
    _make_fake_remote "gamma-skills"
    local target="${TEST_TEMP_HOME}/skills"
    mkdir -p "${target}/Alpha-Skills"
    "$REAL_GIT" -C "${target}/Alpha-Skills" init -q
    "$REAL_GIT" -C "${target}/Alpha-Skills" remote add origin "https://github.com/myfork/Alpha-Skills.git"
    _write_repo_overlay '{"a": "myfork/Alpha-Skills"}'

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --no-upstream
    assert_success
    assert_output --partial "alpha-skills: already present (skipped)"
    refute_output --partial "origin is not overlay"
    refute_output --partial "Alpha-Skills.git ->"
    [ ! -e "${target}/alpha-skills" ] || [ "${target}/alpha-skills" -ef "${target}/Alpha-Skills" ]
    run grep -c "clone https://github.com/myfork" "$GIT_CALL_LOG"
    assert_output "0"
}

@test "git-clone-skills.sh accepts a mapped folder whose origin spells the repo in another case (#2548)" {
    _write_manifest
    _setup_stub_path
    _make_fake_remote "gamma-skills"
    local target="${TEST_TEMP_HOME}/skills"
    mkdir -p "${target}/alpha"
    "$REAL_GIT" -C "${target}/alpha" init -q
    "$REAL_GIT" -C "${target}/alpha" remote add origin "https://github.com/myfork/Alpha-Skills.git"
    _write_folder_map '{"alpha-skills": "alpha"}'
    _write_repo_overlay '{"a": "myfork/Alpha-Skills"}'

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --no-upstream
    assert_success
    refute_output --partial "holds a different repository"
    assert_output --partial "alpha-skills: already present (skipped)"
    assert_output --partial "Failed: 0"
}

@test "git-clone-skills.sh does not clone a mapped repo again when it is present under the overlay spelling (#2548)" {
    _write_manifest
    _setup_stub_path
    _make_fake_remote "gamma-skills"
    local target="${TEST_TEMP_HOME}/skills"
    mkdir -p "${target}/Alpha-Skills"
    "$REAL_GIT" -C "${target}/Alpha-Skills" init -q
    "$REAL_GIT" -C "${target}/Alpha-Skills" remote add origin "https://github.com/myfork/Alpha-Skills.git"
    _write_folder_map '{"alpha-skills": "alpha"}'
    _write_repo_overlay '{"a": "myfork/Alpha-Skills"}'

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --no-upstream
    assert_success
    assert_output --partial "already cloned as 'Alpha-Skills'"
    [ ! -e "${target}/alpha" ]
}

@test "git-clone-skills.sh never advises repointing an unrelated clone in a mapped folder (#2548)" {
    _write_manifest
    _setup_stub_path
    _make_fake_remote "gamma-skills"
    local target="${TEST_TEMP_HOME}/skills"
    mkdir -p "${target}/alpha"
    "$REAL_GIT" -C "${target}/alpha" init -q
    "$REAL_GIT" -C "${target}/alpha" remote add origin "https://github.com/someone/unrelated.git"
    _write_folder_map '{"alpha-skills": "alpha"}'
    _write_repo_overlay '{"a": "myfork/Alpha-Skills"}'

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --no-upstream
    assert_failure
    assert_output --partial "holds a different repository"
    refute_output --partial "set-url"

    # A trailing slash on the right origin is still this repository.
    "$REAL_GIT" -C "${target}/alpha" remote set-url origin "https://github.com/myfork/Alpha-Skills/"
    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --no-upstream
    assert_success
    refute_output --partial "holds a different repository"
}


# --- monorepo work copy (#2533 F-1/F-2) --------------------------------------
# skills-monorepo.json next to the manifest names the monorepo; repos found
# under its plugins_dir are not cloned one by one.

_write_monorepo_config() {
    printf '{"repo": "%s", "plugins_dir": "plugins"}\n' "${1:-dEitY719/skills}" \
        >"$(dirname "$MANIFEST")/skills-monorepo.json"
}

# Bare monorepo fixture: plugins/<name> for each argument after the repo name.
_make_fake_monorepo() {
    local name="$1" work="${TEST_TEMP_HOME}/seed-${1}" p
    shift
    mkdir -p "$work"
    "$REAL_GIT" -C "$work" init -q -b main
    for p in "$@"; do
        mkdir -p "${work}/plugins/${p}/skills/s"
        echo "$p" >"${work}/plugins/${p}/skills/s/SKILL.md"
    done
    echo mono >"${work}/README.md"
    "$REAL_GIT" -C "$work" -c user.name=Test -c user.email=test@example.com add -A
    "$REAL_GIT" -C "$work" -c user.name=Test -c user.email=test@example.com commit -q -m init
    "$REAL_GIT" clone -q --bare "$work" "${FAKE_REMOTES}/${name}.git"
}

@test "monorepo: fresh target gets the monorepo; its plugins are not cloned one by one (#2533)" {
    _write_manifest
    _setup_stub_path
    _write_monorepo_config
    _make_fake_monorepo skills alpha-skills
    _make_fake_remote gamma-skills
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --no-upstream
    assert_success
    [ -d "${target}/.git" ]
    [ -d "${target}/plugins/alpha-skills" ]
    [ ! -e "${target}/alpha-skills" ]
    [ -d "${target}/gamma-skills/.git" ]
    assert_output --partial "alpha-skills: in monorepo"
    run grep -c "clone https://github.com/dEitY719/alpha-skills.git" "$GIT_CALL_LOG"
    assert_output "0"
    run grep -c "clone https://github.com/dEitY719/skills.git" "$GIT_CALL_LOG"
    assert_output "1"
}

@test "monorepo: an existing monorepo clone is kept and only reported (#2533)" {
    _write_manifest
    _setup_stub_path
    _write_monorepo_config
    _make_fake_monorepo skills alpha-skills gamma-skills
    local target="${TEST_TEMP_HOME}/skills"
    "$REAL_GIT" clone -q "${FAKE_REMOTES}/skills.git" "$target"
    : >"$GIT_CALL_LOG"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --no-upstream
    assert_success
    assert_output --partial "already present"
    run grep -c "^git clone" "$GIT_CALL_LOG"
    assert_output "0"
}

@test "monorepo: pre-switch target clones beside it and warns, never renames (#2533 F-2)" {
    _write_manifest
    _setup_stub_path
    _write_monorepo_config
    _make_fake_monorepo skills alpha-skills gamma-skills
    local target="${TEST_TEMP_HOME}/skills"
    mkdir -p "${target}/alpha-skills"
    "$REAL_GIT" -C "${target}/alpha-skills" init -q

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --no-upstream
    assert_success
    [ -d "${target}-monorepo/.git" ]
    [ -d "${target}-monorepo/plugins/gamma-skills" ]
    # The old tree is untouched and gamma-skills is not cloned into it.
    [ -d "${target}/alpha-skills/.git" ]
    [ ! -e "${target}/gamma-skills" ]
    [ ! -e "${target}.pre-monorepo" ]
    assert_output --partial "WARN"
    assert_output --partial "mv ${target} ${target}.pre-monorepo"
    assert_output --partial "mv ${target}-monorepo ${target}"
}

@test "monorepo: skills-monorepo.local.json overrides the tracked repo (#2533 F-1)" {
    _write_manifest
    _setup_stub_path
    _write_monorepo_config
    printf '{"repo": "corp/mono"}\n' >"$(dirname "$MANIFEST")/skills-monorepo.local.json"
    _make_fake_monorepo mono alpha-skills gamma-skills

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "${TEST_TEMP_HOME}/skills" --no-upstream
    assert_success
    grep -q "clone https://github.com/corp/mono.git" "$GIT_CALL_LOG"
    run grep -c "clone https://github.com/dEitY719/skills.git" "$GIT_CALL_LOG"
    assert_output "0"
    # plugins_dir falls back to the tracked file's value; members are skipped.
    [ -d "${TEST_TEMP_HOME}/skills/plugins/alpha-skills" ]
    [ ! -e "${TEST_TEMP_HOME}/skills/alpha-skills" ]
}

@test "monorepo: a malformed monorepo config aborts before cloning (#2533)" {
    _write_manifest
    _setup_stub_path
    printf '{"repo": "../evil"}\n' >"$(dirname "$MANIFEST")/skills-monorepo.json"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "${TEST_TEMP_HOME}/skills" --no-upstream
    assert_failure
    assert_output --partial "skills-monorepo"
    run grep -c "^git clone" "$GIT_CALL_LOG"
    assert_output "0"
}

@test "monorepo: a failed monorepo clone clones no member individually and fails (#2533)" {
    _write_manifest
    _setup_stub_path
    _write_monorepo_config dEitY719/missing
    _make_fake_remote alpha-skills
    _make_fake_remote gamma-skills
    local target="${TEST_TEMP_HOME}/skills"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --no-upstream
    assert_failure
    assert_output --partial "monorepo git clone failed"
    assert_output --partial "Individual clones skipped"
    [ ! -e "${target}/alpha-skills" ]
    [ ! -e "${target}/gamma-skills" ]
    run grep -c "clone https://github.com/dEitY719/alpha-skills.git" "$GIT_CALL_LOG"
    assert_output "0"
}

@test "monorepo: stray non-clone entries are not a pre-monorepo layout (#2533)" {
    _write_manifest
    _setup_stub_path
    _write_monorepo_config
    _make_fake_monorepo skills alpha-skills gamma-skills
    local target="${TEST_TEMP_HOME}/skills"
    mkdir -p "${target}/.claude" "${target}/empty"
    : >"${target}/.DS_Store"

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --no-upstream
    assert_failure
    refute_output --partial "pre-monorepo layout"
    assert_output --partial "${target} is not empty and not a git clone"
    [ ! -e "${target}-monorepo" ]
    [ ! -e "${target}/gamma-skills" ]
    run grep -c "^git clone" "$GIT_CALL_LOG"
    assert_output "0"
}

@test "monorepo: a child clone among stray entries still gets the switch warning (#2533)" {
    _write_manifest
    _setup_stub_path
    _write_monorepo_config
    _make_fake_monorepo skills alpha-skills gamma-skills
    local target="${TEST_TEMP_HOME}/skills"
    mkdir -p "${target}/.claude" "${target}/alpha-skills"
    "$REAL_GIT" -C "${target}/alpha-skills" init -q

    run env PATH="$STUB_BIN" bash "$SCRIPT_UNDER_TEST" \
        --manifest "$MANIFEST" --target "$target" --no-upstream
    assert_success
    assert_output --partial "pre-monorepo layout"
    assert_output --partial "git worktree repair"
    [ -d "${target}-monorepo/.git" ]
}

@test "#2554: git-clone-skills.sh fails closed without _gh_ref_url; --help still works" {
    run env SHELL_COMMON="$TEST_TEMP_HOME/no-shell-common" bash "$SCRIPT_UNDER_TEST" --dry-run --target "$TEST_TEMP_HOME/ws"
    assert_failure
    assert_output --partial "_gh_ref_url not found"
    run env SHELL_COMMON="$TEST_TEMP_HOME/no-shell-common" bash "$SCRIPT_UNDER_TEST" --help
    assert_success
}
