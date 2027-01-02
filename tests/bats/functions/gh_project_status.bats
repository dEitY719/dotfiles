#!/usr/bin/env bats
# tests/bats/functions/gh_project_status.bats
# Unit tests for the shared _gh_project_status_sync helper extracted from
# gh_flow.sh. Network-dependent paths (the actual GraphQL query + mutation)
# are not exercised — fixturing live projectV2 state is impractical. We
# cover loading, opt-out guards, arg validation, --only-from option
# parsing, and the _gh_project_status_in_list membership helper.

load '../test_helper'

# lib/ is never auto-sourced (#2225): every body loads the library itself.
L='. "$SHELL_COMMON/lib/gh_project_status.sh"; '

setup() {
    setup_isolated_home
}

teardown() {
    teardown_isolated_home
}

# ---------------------------------------------------------------------------
# Fake `gh` shim used by the _gh_pr_closing_issue_numbers cases below.
# Behaviour is selected by FAKE_GH_MODE so a single stub covers every case
# we need (#264): zero closing issues, one, many, and the GraphQL-failure
# path that proves the helper stays silent and returns 0.
# ---------------------------------------------------------------------------
_setup_fake_gh() {
    STUB_BIN="$TEST_TEMP_HOME/bin"
    mkdir -p "$STUB_BIN"
    cat >"$STUB_BIN/gh" <<'GH'
#!/usr/bin/env bash
# Only the `gh api graphql ... --jq <expr>` shape is exercised here.
case "${FAKE_GH_MODE:-zero}" in
    zero)  exit 0 ;;
    one)   echo 248 ; exit 0 ;;
    many)  printf '248\n239\n241\n' ; exit 0 ;;
    error) echo "graphql: Unknown JSON field" >&2 ; exit 1 ;;
    *)     exit 0 ;;
esac
GH
    chmod +x "$STUB_BIN/gh"
}

# Run _gh_pr_closing_issue_numbers in a bash subshell that has the fake gh
# on PATH and FAKE_GH_MODE set. We can't reuse run_in_bash because it does
# not forward PATH/env into the subshell.
_run_closing_issues_bash() {
    local mode="$1" args="$2"
    run bash --noprofile --norc -c "
        export DOTFILES_ROOT='${DOTFILES_ROOT}'
        export SHELL_COMMON='${SHELL_COMMON}'
        export DOTFILES_FORCE_INIT=1
        export DOTFILES_TEST_MODE=1
        export HOME='${HOME}'
        export TERM=dumb
        export PATH='${STUB_BIN}:${PATH}'
        export FAKE_GH_MODE='${mode}'
        source '${DOTFILES_ROOT}/bash/main.bash'
        . '${SHELL_COMMON}/lib/gh_project_status.sh'
        _gh_pr_closing_issue_numbers ${args}
        echo \"rc=\$?\"
    "
}

# ---------------------------------------------------------------------------
# Loading: helper available in both bash and zsh after main.* sources it
# ---------------------------------------------------------------------------

@test "bash: _gh_project_status_sync helper exists" {
    run_in_bash "$L"'declare -f _gh_project_status_sync >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "zsh: _gh_project_status_sync helper exists" {
    run_in_zsh "$L"'typeset -f _gh_project_status_sync >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: _gh_project_status_in_list helper exists" {
    run_in_bash "$L"'declare -f _gh_project_status_in_list >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: _gh_project_status_mutate helper exists" {
    # Extracted in #244 so the mutation can be retried once on flake.
    run_in_bash "$L"'declare -f _gh_project_status_mutate >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "zsh: _gh_project_status_mutate helper exists" {
    run_in_zsh "$L"'typeset -f _gh_project_status_mutate >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: _gh_project_status_resolve_owner_repo helper exists" {
    # Extracted in #341 so the auto-detect step can be retried once on flake.
    run_in_bash "$L"'declare -f _gh_project_status_resolve_owner_repo >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "zsh: _gh_project_status_resolve_owner_repo helper exists" {
    run_in_zsh "$L"'typeset -f _gh_project_status_resolve_owner_repo >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

# ---------------------------------------------------------------------------
# Host routing (issue #804): _gh_project_status_ensure_host
#
# Callers that don't export GH_HOST must still reach the right host. On the
# internal PC (GHE) the helper resolves GH_HOST via _gh_resolve_host so the
# ProjectV2 graphql calls don't silent-fall-back to github.com. An explicit
# GH_HOST from the caller must never be overwritten (regression-zero).
# ---------------------------------------------------------------------------

@test "bash: _gh_project_status_ensure_host helper exists" {
    run_in_bash "$L"'declare -f _gh_project_status_ensure_host >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "zsh: _gh_project_status_ensure_host helper exists" {
    run_in_zsh "$L"'typeset -f _gh_project_status_ensure_host >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "host: GH_HOST unset + internal mode -> resolves to GHE host" {
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    run_in_bash "$L"'export DOTFILES_GHES_HOST=ghes.example.invalid; unset GH_HOST; _gh_project_status_ensure_host; echo "GH_HOST=$GH_HOST"'
    assert_success
    assert_output --partial "GH_HOST=ghes.example.invalid"
}

@test "host: GH_HOST unset + external mode -> resolves to github.com" {
    echo "external" > "$HOME/.dotfiles-setup-mode"
    run_in_bash "$L"'unset GH_HOST; _gh_project_status_ensure_host; echo "GH_HOST=$GH_HOST"'
    assert_success
    assert_output --partial "GH_HOST=github.com"
}

@test "host: explicit GH_HOST is preserved (no overwrite)" {
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    run_in_bash "$L"'GH_HOST=github.example.com; _gh_project_status_ensure_host; echo "GH_HOST=$GH_HOST"'
    assert_success
    assert_output --partial "GH_HOST=github.example.com"
}

# ---------------------------------------------------------------------------
# Opt-out guards
# ---------------------------------------------------------------------------

@test "opt-out: GH_PROJECT_STATUS_SYNC=0 returns silently" {
    run_in_bash "$L"'GH_PROJECT_STATUS_SYNC=0 _gh_project_status_sync issue 1 "In progress" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    refute_output --partial "[gh-project-status]"
}

@test "opt-out: legacy GH_FLOW_PROJECT_STATUS_SYNC=0 still honored" {
    # Backwards-compat: callers that exported the old name in their env or
    # CI config keep working without churn.
    run_in_bash "$L"'GH_FLOW_PROJECT_STATUS_SYNC=0 _gh_project_status_sync issue 1 "In progress" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    refute_output --partial "[gh-project-status]"
}

# ---------------------------------------------------------------------------
# Arg validation (early returns, no network)
# ---------------------------------------------------------------------------

@test "validation: missing args returns silently" {
    run_in_bash "$L"'_gh_project_status_sync 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    refute_output --partial "[gh-project-status]"
}

@test "validation: invalid kind returns 0 with warning" {
    run_in_bash "$L"'_gh_project_status_sync bogus 42 "In progress" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "invalid kind=bogus"
}

# ---------------------------------------------------------------------------
# --only-from option parsing
# ---------------------------------------------------------------------------

@test "only-from: unknown option rejected with stderr warning" {
    run_in_bash "$L"'_gh_project_status_sync issue 42 "In progress" --bogus 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "unknown option: --bogus"
}

@test "only-from: missing value rejected" {
    run_in_bash "$L"'_gh_project_status_sync issue 42 "In progress" --only-from 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "--only-from requires an argument"
}

# ---------------------------------------------------------------------------
# _gh_project_status_in_list membership semantics
# ---------------------------------------------------------------------------

@test "in_list: single-item match" {
    run_in_bash "$L"'_gh_project_status_in_list "Backlog" "Backlog" && echo MATCH || echo NO'
    assert_success
    assert_output --partial "MATCH"
}

@test "in_list: comma-separated match (first)" {
    run_in_bash "$L"'_gh_project_status_in_list "Backlog" "Backlog,In progress" && echo MATCH || echo NO'
    assert_success
    assert_output --partial "MATCH"
}

@test "in_list: comma-separated match (last)" {
    run_in_bash "$L"'_gh_project_status_in_list "In progress" "Backlog,In progress" && echo MATCH || echo NO'
    assert_success
    assert_output --partial "MATCH"
}

@test "in_list: no match returns 1" {
    run_in_bash "$L"'_gh_project_status_in_list "In review" "Backlog,In progress" && echo MATCH || echo NO'
    assert_success
    assert_output --partial "NO"
}

@test "in_list: empty current value never matches" {
    # Important guard: items with no Status set should not satisfy
    # --only-from "" or any non-empty whitelist.
    run_in_bash "$L"'_gh_project_status_in_list "" "Backlog" && echo MATCH || echo NO'
    assert_success
    assert_output --partial "NO"
}

@test "in_list: status names with internal spaces are preserved" {
    # Regression: a naive trim or word-split would break "In progress".
    run_in_bash "$L"'_gh_project_status_in_list "In progress" "In progress" && echo MATCH || echo NO'
    assert_success
    assert_output --partial "MATCH"
}

# ---------------------------------------------------------------------------
# _gh_pr_closing_issue_numbers — issue #264 (gh pr view --json missing field)
# ---------------------------------------------------------------------------

@test "bash: _gh_pr_closing_issue_numbers helper exists" {
    run_in_bash "$L"'declare -f _gh_pr_closing_issue_numbers >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "zsh: _gh_pr_closing_issue_numbers helper exists" {
    run_in_zsh "$L"'typeset -f _gh_pr_closing_issue_numbers >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "closing-issues: missing pr arg returns silently" {
    run_in_bash "$L"'_gh_pr_closing_issue_numbers "" "owner/repo" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
}

@test "closing-issues: missing repo arg returns silently" {
    run_in_bash "$L"'_gh_pr_closing_issue_numbers 99 "" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
}

@test "closing-issues: malformed repo without slash returns silently" {
    # Guards against feeding a bare project name to gh, which would surface
    # as a noisy GraphQL error in the merge report.
    run_in_bash "$L"'_gh_pr_closing_issue_numbers 99 "no-slash" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    refute_output --partial "248"
}

@test "closing-issues: zero closing issues prints nothing, rc=0" {
    _setup_fake_gh
    _run_closing_issues_bash zero '99 owner/repo'
    assert_success
    assert_output --partial "rc=0"
    refute_output --regexp '^[0-9]+$'
}

@test "closing-issues: one closing issue emits its number" {
    _setup_fake_gh
    _run_closing_issues_bash one '99 owner/repo'
    assert_success
    assert_output --partial "248"
    assert_output --partial "rc=0"
}

@test "closing-issues: multiple closing issues each on their own line" {
    _setup_fake_gh
    _run_closing_issues_bash many '99 owner/repo'
    assert_success
    assert_output --partial "248"
    assert_output --partial "239"
    assert_output --partial "241"
    assert_output --partial "rc=0"
}

@test "closing-issues: gh failure stays silent and returns 0" {
    # This is the regression for #264: when the graphql call (or the older
    # `gh pr view --json closingIssuesReferences` it replaces) errors out,
    # the helper must swallow the error so the merge report is not blocked.
    _setup_fake_gh
    _run_closing_issues_bash error '99 owner/repo'
    assert_success
    assert_output --partial "rc=0"
    refute_output --partial "Unknown JSON field"
}

# ---------------------------------------------------------------------------
# _gh_project_status_resolve_owner_repo — issue #341 (auto-detect retry)
# ---------------------------------------------------------------------------
#
# A stateful fake `gh` covers the retry-on-flake path. The shim records each
# invocation in a counter file so a single bash subprocess sees deterministic
# pass/fail sequences, mirroring how a real graphql connection-reset would be
# observed by the helper (one transient failure followed by recovery).

_setup_fake_gh_repo_view() {
    STUB_BIN="$TEST_TEMP_HOME/bin"
    FAKE_GH_COUNTER="$TEST_TEMP_HOME/fake_gh_calls"
    mkdir -p "$STUB_BIN"
    : >"$FAKE_GH_COUNTER"
    cat >"$STUB_BIN/gh" <<'GH'
#!/usr/bin/env bash
# Only the `gh repo view --json owner,name --jq ...` shape used by
# _gh_project_status_resolve_owner_repo is exercised here.
COUNTER="${FAKE_GH_COUNTER:?FAKE_GH_COUNTER not set}"
n=$(wc -l <"$COUNTER" 2>/dev/null | tr -d ' ')
n=$((n + 1))
echo "$n" >>"$COUNTER"
case "${FAKE_GH_REPO_MODE:-ok}" in
    ok)            echo "owner reponame" ; exit 0 ;;
    empty)         exit 0 ;;
    error)         echo "graphql: connection reset" >&2 ; exit 1 ;;
    flake_then_ok) [ "$n" -ge 2 ] && { echo "owner reponame" ; exit 0 ; } ; exit 1 ;;
    flake_twice)   exit 1 ;;
    *)             exit 0 ;;
esac
GH
    chmod +x "$STUB_BIN/gh"
}

# Run a snippet in a bash subshell with fake gh on PATH and counter env wired.
# Mirrors _run_closing_issues_bash but exposes FAKE_GH_REPO_MODE +
# FAKE_GH_COUNTER and forwards the counter so cross-call state is visible.
_run_resolve_bash() {
    local mode="$1" snippet="$2"
    run bash --noprofile --norc -c "
        export DOTFILES_ROOT='${DOTFILES_ROOT}'
        export SHELL_COMMON='${SHELL_COMMON}'
        export DOTFILES_FORCE_INIT=1
        export DOTFILES_TEST_MODE=1
        export HOME='${HOME}'
        export TERM=dumb
        export PATH='${STUB_BIN}:${PATH}'
        export FAKE_GH_REPO_MODE='${mode}'
        export FAKE_GH_COUNTER='${FAKE_GH_COUNTER}'
        export _GH_PROJECT_STATUS_RETRY_SLEEP=0
        unset GH_REPO TARGET_REPO
        source '${DOTFILES_ROOT}/bash/main.bash'
        . '${SHELL_COMMON}/lib/gh_project_status.sh'
        ${snippet}
    "
}

@test "resolve: prints owner repo on success" {
    _setup_fake_gh_repo_view
    _run_resolve_bash ok '_gh_project_status_resolve_owner_repo; echo "rc=$?"'
    assert_success
    assert_output --partial "owner reponame"
    assert_output --partial "rc=0"
}

@test "resolve: empty gh output returns failure" {
    _setup_fake_gh_repo_view
    _run_resolve_bash empty '_gh_project_status_resolve_owner_repo; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=1"
}

@test "resolve: gh non-zero exit returns failure" {
    _setup_fake_gh_repo_view
    _run_resolve_bash error '_gh_project_status_resolve_owner_repo 2>/dev/null; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=1"
}

@test "sync auto-detect: retries once and recovers on transient failure" {
    # Regression for #341 — first `gh repo view` fails (simulated socket
    # reset), second succeeds. With the retry in place the helper should
    # proceed past auto-detect into the graphql query stage; that stage
    # is faked to return zero records so the sync exits with the
    # "not in any project" branch (proves we got past auto-detect).
    _setup_fake_gh_repo_view
    _run_resolve_bash flake_then_ok '_gh_project_status_sync issue 42 "In progress" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    refute_output --partial "could not determine owner/repo"
    # Counter records each gh invocation: 2 for repo view (fail+ok) plus 1
    # for the graphql query that fakes back empty.
    run cat "$FAKE_GH_COUNTER"
    [ "${#lines[@]}" -ge 2 ]
}

@test "sync auto-detect: stays fail-quiet when both attempts fail" {
    _setup_fake_gh_repo_view
    _run_resolve_bash flake_twice '_gh_project_status_sync issue 42 "In progress" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "could not determine owner/repo, skipping"
    # Counter must show exactly 2 invocations — one initial, one retry.
    run cat "$FAKE_GH_COUNTER"
    [ "${#lines[@]}" -eq 2 ]
}

# ---------------------------------------------------------------------------
# Verify pair + Approved fail-closed guard — issue #393
# ---------------------------------------------------------------------------
#
# These cases drive the full `_gh_project_status_sync` path (auto-detect →
# discovery query → mutate → verify) plus the Approved guard branch.
#
# The fake `gh` here multiplexes four call shapes by inspecting argv:
#   1. `gh pr view <num> --json reviewDecision --jq ...` → echoes
#      $FAKE_REVIEW_DECISION (default APPROVED). Exits 1 when
#      $FAKE_REVIEW_FAIL=1 to model a network/permission failure.
#   2. `gh repo view --json owner,name --jq ...` → echoes "owner reponame".
#   3. `gh api graphql ... query: mutation(...)` → mutation. Outcome (ok/fail)
#      driven by $FAKE_MUTATE_SEQUENCE (pipe-separated, defaults to all-ok).
#   4. `gh api graphql ... query: query(...) options(names:` → discovery
#      query; emits one synthetic record so the sync loop iterates once,
#      plus $FAKE_DISCOVER_PAGE2 when — and only when — the call opts into
#      gh's own graphql pagination (#1757).
#   5. `gh api graphql ... query: query(...) fieldValueByName` (no options)
#      → verify-current query; emits the next entry of
#      $FAKE_VERIFY_SEQUENCE (pipe-separated; missing entries → empty), or
#      $FAKE_VERIFY_OTHER_BOARD when the read does not name the board it is
#      supposed to be verifying (#1757).
#
# All call shapes append a tag to $FAKE_GH_LOG for assertions.

_setup_fake_gh_full() {
    STUB_BIN="$TEST_TEMP_HOME/bin"
    FAKE_GH_LOG="$TEST_TEMP_HOME/fake_gh_log"
    FAKE_MUTATE_IDX="$TEST_TEMP_HOME/fake_mutate_idx"
    FAKE_VERIFY_IDX="$TEST_TEMP_HOME/fake_verify_idx"
    mkdir -p "$STUB_BIN"
    : >"$FAKE_GH_LOG"
    echo 0 >"$FAKE_MUTATE_IDX"
    echo 0 >"$FAKE_VERIFY_IDX"
    cat >"$STUB_BIN/gh" <<'GH'
#!/usr/bin/env bash
# Multiplexed fake gh — see _setup_fake_gh_full comment in bats file.
LOG="${FAKE_GH_LOG:?FAKE_GH_LOG not set}"

case "$1 $2" in
    "pr view")
        echo "pr-view" >>"$LOG"
        # Separate tag so existing `grep -c '^pr-view$'` counts stay exact
        # while #1405 can assert the --repo flag actually reached gh.
        echo "pr-view-argv:$*" >>"$LOG"
        if [ "${FAKE_REVIEW_FAIL:-0}" = "1" ]; then
            exit 1
        fi
        # gh's --jq applies a default when reviewDecision is null. The helper
        # uses `// "REVIEW_REQUIRED"`; we emit the raw decision here and let
        # the helper's jq do the substitution.
        echo "${FAKE_REVIEW_DECISION:-APPROVED}"
        exit 0
        ;;
    "repo view")
        echo "repo-view" >>"$LOG"
        # $FAKE_REPO_VIEW_FAIL=1 models an owner/repo resolution failure
        # (gh auth expiry, network reset) — see #1354.
        if [ "${FAKE_REPO_VIEW_FAIL:-0}" = "1" ]; then
            exit 1
        fi
        echo "owner reponame"
        exit 0
        ;;
    "api graphql")
        # Inspect the rest of argv to tell mutation / discovery / verify apart.
        # The query body is passed as the value following `-f query=`.
        all_args="$*"
        if [[ "$all_args" == *"mutation("* ]]; then
            echo "mutate" >>"$LOG"
            idx=$(cat "$FAKE_MUTATE_IDX")
            idx=$((idx + 1))
            echo "$idx" >"$FAKE_MUTATE_IDX"
            # Pipe-separated outcomes: ok|fail|ok ...; missing entries default ok.
            IFS='|' read -ra out <<<"${FAKE_MUTATE_SEQUENCE:-ok}"
            slot="${out[$((idx - 1))]:-ok}"
            if [ "$slot" = "fail" ]; then
                echo "graphql: mutation failed" >&2
                exit 1
            fi
            exit 0
        elif [[ "$all_args" == *"options(names:"* ]]; then
            echo "discover" >>"$LOG"
            # One synthetic project item with empty current Status. Fields are
            # joined with `|` to match the helper's --jq output shape:
            #   project.id | item.id | field.id | option.id | current_status
            echo "proj1|item1|field1|opt1|"
            # #1757: a second page of memberships, reachable only when the
            # caller opts into gh's graphql pagination — `--paginate` plus a
            # declared `$endCursor` variable. An unpaginated query never
            # learns this board exists, and the sync silently no-ops.
            if [ -n "${FAKE_DISCOVER_PAGE2:-}" ] \
                && [[ "$all_args" == *"--paginate"* ]] \
                && [[ "$all_args" == *'$endCursor'* ]]; then
                echo "$FAKE_DISCOVER_PAGE2"
            fi
            exit 0
        elif [[ "$all_args" == *"fieldValueByName"* ]]; then
            echo "verify" >>"$LOG"
            # $FAKE_VERIFY_FAIL=1 models a failing read query — see #1354.
            # $FAKE_VERIFY_FAIL_MSG picks the stderr text, which the helper
            # classifies into rc 2 (missing `project` scope) vs rc 1
            # (generic/network) since #1356; the default keeps the
            # scope-failure shape earlier tests were written against.
            if [ "${FAKE_VERIFY_FAIL:-0}" = "1" ]; then
                echo "${FAKE_VERIFY_FAIL_MSG:-graphql: insufficient scopes}" >&2
                exit 1
            fi
            # $FAKE_VERIFY_STDERR_NOISE models a real `gh` quirk: update
            # notices / proxy warnings on stderr even on a *successful*
            # (exit 0) call — see #1356 agy review, PR #1357.
            [ -n "${FAKE_VERIFY_STDERR_NOISE:-}" ] && echo "$FAKE_VERIFY_STDERR_NOISE" >&2
            # #1757: a verify read that never names the board it is checking
            # gets whichever row the API happened to list first — another
            # board's value. Models the uncorrelated read the fix removes.
            if [ -n "${FAKE_VERIFY_OTHER_BOARD:-}" ] \
                && [[ "$all_args" != *proj1* ]]; then
                echo "$FAKE_VERIFY_OTHER_BOARD"
                exit 0
            fi
            idx=$(cat "$FAKE_VERIFY_IDX")
            idx=$((idx + 1))
            echo "$idx" >"$FAKE_VERIFY_IDX"
            IFS='|' read -ra seq <<<"${FAKE_VERIFY_SEQUENCE:-}"
            val="${seq[$((idx - 1))]:-}"
            [ -n "$val" ] && echo "$val"
            exit 0
        else
            echo "graphql-other" >>"$LOG"
            exit 0
        fi
        ;;
esac
exit 0
GH
    chmod +x "$STUB_BIN/gh"
}

# Run an arbitrary snippet in bash with the full fake gh on PATH.
# All sleep knobs default to 0 so tests don't pause.
# DOTFILES_ROOT_NO_CANONICALIZE=1 matches run_in_bash in test_helper.bash:
# without it, bash/main.bash rewrites ${DOTFILES_ROOT} from this worktree
# back to ~/dotfiles (issue #589) and the tests exercise the installed copy
# instead of the code under test.
_run_full_bash() {
    local snippet="$1"
    run bash --noprofile --norc -c "
        export DOTFILES_ROOT='${DOTFILES_ROOT}'
        export SHELL_COMMON='${SHELL_COMMON}'
        export DOTFILES_FORCE_INIT=1
        export DOTFILES_TEST_MODE=1
        export DOTFILES_ROOT_NO_CANONICALIZE=1
        export HOME='${HOME}'
        export TERM=dumb
        export PATH='${STUB_BIN}:${PATH}'
        export FAKE_GH_LOG='${FAKE_GH_LOG}'
        export FAKE_MUTATE_IDX='${FAKE_MUTATE_IDX}'
        export FAKE_VERIFY_IDX='${FAKE_VERIFY_IDX}'
        export FAKE_REVIEW_DECISION='${FAKE_REVIEW_DECISION:-APPROVED}'
        export FAKE_REVIEW_FAIL='${FAKE_REVIEW_FAIL:-0}'
        export FAKE_MUTATE_SEQUENCE='${FAKE_MUTATE_SEQUENCE:-}'
        export FAKE_VERIFY_SEQUENCE='${FAKE_VERIFY_SEQUENCE:-}'
        export FAKE_DISCOVER_PAGE2='${FAKE_DISCOVER_PAGE2:-}'
        export FAKE_VERIFY_OTHER_BOARD='${FAKE_VERIFY_OTHER_BOARD:-}'
        export FAKE_REPO_VIEW_FAIL='${FAKE_REPO_VIEW_FAIL:-0}'
        export FAKE_VERIFY_FAIL='${FAKE_VERIFY_FAIL:-0}'
        export FAKE_VERIFY_FAIL_MSG='${FAKE_VERIFY_FAIL_MSG:-}'
        export FAKE_VERIFY_STDERR_NOISE='${FAKE_VERIFY_STDERR_NOISE:-}'
        export _GH_PROJECT_STATUS_RETRY_SLEEP=0
        export _GH_PROJECT_STATUS_VERIFY_SLEEP=0
        export _GH_PROJECT_STATUS_GUARD_APPROVED_BYPASS='${_GH_PROJECT_STATUS_GUARD_APPROVED_BYPASS:-0}'
        unset GH_REPO TARGET_REPO
        source '${DOTFILES_ROOT}/bash/main.bash'
        . '${SHELL_COMMON}/lib/gh_project_status.sh'
        ${snippet}
    "
}

@test "bash: _gh_project_status_query_current helper exists" {
    run_in_bash "$L"'declare -f _gh_project_status_query_current >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "zsh: _gh_project_status_query_current helper exists" {
    run_in_zsh "$L"'typeset -f _gh_project_status_query_current >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

# ------- query_current exit-code contract (#1354, #1356) -------------------
# rc 0 + value = answered; rc 0 + empty = no board; rc 1 = query failed
# generically (owner/repo resolution, network, GraphQL 5xx); rc 2 = query
# failed because the gh token lacks the `project` scope (#1356).
# The gh-pr-merge Step 2-B gate fails closed on both rc 1 and rc 2 but
# prints a different message for each, so all four cases must stay
# distinguishable.

@test "query_current: Status value present → rc=0 with the value" {
    _setup_fake_gh_full
    FAKE_VERIFY_SEQUENCE="In review" \
        _run_full_bash 'out=$(_gh_project_status_query_current pr 42); echo "rc=$?"; echo "out=[$out]"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "out=[In review]"
}

@test "query_current: stderr noise on a successful call does not pollute the value" {
    # Regression guard (#1356, agy review on PR #1357): `gh` can write
    # update-notifier / proxy-warning text to stderr even on a *successful*
    # (exit 0) call. Before the fix, merging stderr into the same capture
    # as stdout would have made this noise line — not "Approved" — the
    # first line the function returns.
    _setup_fake_gh_full
    FAKE_VERIFY_SEQUENCE="Approved" \
        FAKE_VERIFY_STDERR_NOISE='A new release of gh is available: 2.63.0' \
        _run_full_bash 'out=$(_gh_project_status_query_current pr 42 2>/dev/null); echo "rc=$?"; echo "out=[$out]"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "out=[Approved]"
}

@test "query_current: no board attached → rc=0 with empty stdout" {
    # Fake gh returns zero rows (default FAKE_VERIFY_SEQUENCE) and exits 0.
    _setup_fake_gh_full
    _run_full_bash 'out=$(_gh_project_status_query_current pr 42); echo "rc=$?"; echo "out=[$out]"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "out=[]"
}

@test "query_current: owner/repo resolution failure → rc=1, empty stdout" {
    _setup_fake_gh_full
    FAKE_REPO_VIEW_FAIL=1 \
        _run_full_bash 'out=$(_gh_project_status_query_current pr 42); echo "rc=$?"; echo "out=[$out]"'
    assert_output --partial "rc=1"
    assert_output --partial "out=[]"
    # Bails before the GraphQL read is ever attempted.
    [ "$(grep -c '^verify$' "$FAKE_GH_LOG")" -eq 0 ]
}

@test "query_current: gh api graphql failure — missing project scope → rc=2, empty stdout" {
    # The stub's default stderr ("insufficient scopes") is what GitHub emits
    # when the token has no `project` scope — the projectItems lookup then
    # fails on every repo, board attached or not. That deserves its own rc so
    # the merge gate can name the fix instead of guessing (#1356).
    _setup_fake_gh_full
    FAKE_VERIFY_FAIL=1 \
        _run_full_bash 'out=$(_gh_project_status_query_current pr 42 2>/dev/null); echo "rc=$?"; echo "out=[$out]"'
    assert_output --partial "rc=2"
    assert_output --partial "out=[]"
    # Two calls on failure: the primary attempt (stdout only, stderr
    # discarded so success-path noise never pollutes _raw — agy review,
    # PR #1357) plus one stderr-only re-run purely to classify the error.
    [ "$(grep -c '^verify$' "$FAKE_GH_LOG")" -eq 2 ]
}

@test "query_current: gh api graphql failure — generic/network error → rc=1, empty stdout" {
    # Regression guard: the old `gh ... | head -n 1` pipeline reported
    # head's rc (always 0), so a failed read was indistinguishable from
    # "no board" and the merge gate silently passed.
    _setup_fake_gh_full
    FAKE_VERIFY_FAIL=1 FAKE_VERIFY_FAIL_MSG='graphql: connection reset by peer' \
        _run_full_bash 'out=$(_gh_project_status_query_current pr 42 2>/dev/null); echo "rc=$?"; echo "out=[$out]"'
    assert_output --partial "rc=1"
    assert_output --partial "out=[]"
    [ "$(grep -c '^verify$' "$FAKE_GH_LOG")" -eq 2 ]
}

@test "query_current: gh api graphql failure — 'Resource not accessible' pattern → rc=2, empty stdout" {
    # Second wording GitHub uses for the same scope problem — both globs
    # must classify as rc 2, not just the "insufficient scopes" one.
    _setup_fake_gh_full
    FAKE_VERIFY_FAIL=1 FAKE_VERIFY_FAIL_MSG='graphql: Resource not accessible by integration' \
        _run_full_bash 'out=$(_gh_project_status_query_current pr 42 2>/dev/null); echo "rc=$?"; echo "out=[$out]"'
    assert_output --partial "rc=2"
    assert_output --partial "out=[]"
}

@test "bash: _gh_project_status_set_and_verify helper exists" {
    run_in_bash "$L"'declare -f _gh_project_status_set_and_verify >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

# ------- verify pair -------------------------------------------------------

@test "verify: happy path — single mutation, '(verified)' log" {
    _setup_fake_gh_full
    FAKE_VERIFY_SEQUENCE="In review" \
        _run_full_bash '_gh_project_status_sync pr 42 "In review" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial '-> "In review" (verified)'
    refute_output --partial "(after 1 retry)"
    refute_output --partial "(verified after re-set)"
    refute_output --partial "ERROR"
    # Exactly one mutation, one verify call.
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 1 ]
    [ "$(grep -c '^verify$' "$FAKE_GH_LOG")" -eq 1 ]
}

@test "verify: race revert — re-set + second verify, '(verified after re-set)'" {
    # First verify reads the builtin's overwrite ("In progress"); re-set
    # mutation lands; second verify reads the target. Two mutations total.
    _setup_fake_gh_full
    FAKE_VERIFY_SEQUENCE="In progress|In review" \
        _run_full_bash '_gh_project_status_sync pr 42 "In review" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial 'reverted to "In progress", re-setting'
    assert_output --partial '(verified after re-set)'
    refute_output --partial "ERROR"
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 2 ]
    [ "$(grep -c '^verify$' "$FAKE_GH_LOG")" -eq 2 ]
}

@test "verify: persistent revert — fail loud after 2 verifies, return 0" {
    # Both verifies disagree with the target. Helper logs ERROR but still
    # returns 0 — best-effort policy preserved.
    _setup_fake_gh_full
    FAKE_VERIFY_SEQUENCE="In progress|In progress" \
        _run_full_bash '_gh_project_status_sync pr 42 "In review" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial 'reverted to "In progress", re-setting'
    assert_output --partial 'ERROR: pr #42 verify failed twice'
    assert_output --partial 'target="In review"'
    assert_output --partial 'actual="In progress"'
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 2 ]
    [ "$(grep -c '^verify$' "$FAKE_GH_LOG")" -eq 2 ]
}

@test "verify: mutation flake then recovery — '(verified after 1 retry)'" {
    # First mutation 500s, retry succeeds, verify matches. Two mutations
    # plus one verify call.
    _setup_fake_gh_full
    FAKE_MUTATE_SEQUENCE="fail|ok" \
    FAKE_VERIFY_SEQUENCE="In review" \
        _run_full_bash '_gh_project_status_sync pr 42 "In review" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial '(verified after 1 retry)'
    refute_output --partial "ERROR"
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 2 ]
    [ "$(grep -c '^verify$' "$FAKE_GH_LOG")" -eq 1 ]
}

@test "verify: VERIFY_SLEEP override is honored (no pause in tests)" {
    # Sanity check: when _GH_PROJECT_STATUS_VERIFY_SLEEP=0 the helper still
    # runs the verify call (otherwise the rest of the suite would be lying
    # about coverage). Time the call — must finish well under 1 second.
    _setup_fake_gh_full
    FAKE_VERIFY_SEQUENCE="In review" \
        _run_full_bash '
            t0=$(date +%s)
            _gh_project_status_sync pr 42 "In review" >/dev/null 2>&1
            t1=$(date +%s)
            echo "elapsed=$((t1 - t0))"
        '
    assert_success
    assert_output --partial "elapsed=0"
    [ "$(grep -c '^verify$' "$FAKE_GH_LOG")" -eq 1 ]
}

# ------- multi-board correctness (#1757) -----------------------------------
#
# Both defects need an item on more than one board, so neither shows up on
# the happy path the cases above drive.

@test "sync: a board past the first page of memberships still gets set" {
    # Defect 1 — `projectItems(first: 10)` with no cursor follow. The board
    # that owns the target Status can be the 11th membership; the jq select
    # then finds nothing and the whole sync silently no-ops. The fake only
    # hands over page 2 to a caller that paginates.
    _setup_fake_gh_full
    FAKE_DISCOVER_PAGE2="proj2|item2|field2|opt2|" \
    FAKE_VERIFY_SEQUENCE="In review|In review" \
        _run_full_bash '_gh_project_status_sync pr 42 "In review" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    refute_output --partial "not in any project"
    # One mutate + one verify per board — the page-2 board included.
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 2 ]
    [ "$(grep -c '^verify$' "$FAKE_GH_LOG")" -eq 2 ]
}

@test "verify: reads the board it just wrote, not whichever row comes first" {
    # Defect 2 — the verify read was uncorrelated with the project the
    # mutation targeted. Here every read that fails to name proj1 answers
    # with another board's "Done", which pre-fix reads as a revert and ends
    # in "verify failed twice" on a write that actually landed.
    _setup_fake_gh_full
    FAKE_VERIFY_OTHER_BOARD="Done" \
    FAKE_VERIFY_SEQUENCE="In review" \
        _run_full_bash '_gh_project_status_sync pr 42 "In review" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial '-> "In review" (verified)'
    refute_output --partial 'reverted to "Done"'
    refute_output --partial "ERROR"
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 1 ]
}

@test "query_current: an explicit project pin narrows the read to that board" {
    _setup_fake_gh_full
    FAKE_VERIFY_OTHER_BOARD="Done" \
    FAKE_VERIFY_SEQUENCE="In review" \
        _run_full_bash 'out=$(_gh_project_status_query_current pr 42 "" "proj1"); echo "rc=$?"; echo "out=[$out]"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "out=[In review]"
}

@test "query_current: a standard-base64 node id is accepted, not refused" {
    # PR #1758 (codex): GraphQL node ids are opaque. Narrowing the guard to
    # the base64url alphabet would reject an id carrying `+` or `/` and turn a
    # working verify into a silent "verify failed twice".
    _setup_fake_gh_full
    FAKE_VERIFY_OTHER_BOARD="Done" \
    FAKE_VERIFY_SEQUENCE="In review" \
        _run_full_bash 'out=$(_gh_project_status_query_current pr 42 "" "PVT_a+b/c="); echo "rc=$?"; echo "out=[$out]"'
    assert_success
    assert_output --partial "rc=0"
    [ "$(grep -c '^verify$' "$FAKE_GH_LOG")" -eq 1 ]
}

@test "query_current: a project pin that is not a node id returns rc=1 unqueried" {
    # The pin is spliced into the jq program, so a value outside the
    # base64url node-id alphabet is refused instead of being interpolated —
    # and refused before any gh call goes out.
    _setup_fake_gh_full
    _run_full_bash 'out=$(_gh_project_status_query_current pr 42 "" "not a node id"); echo "rc=$?"; echo "out=[$out]"'
    assert_success
    assert_output --partial "rc=1"
    assert_output --partial "out=[]"
    [ ! -s "$FAKE_GH_LOG" ]
}

# ------- Approved fail-closed guard ----------------------------------------

@test "guard: target=Approved + decision=APPROVED → mutation runs" {
    _setup_fake_gh_full
    FAKE_REVIEW_DECISION="APPROVED" \
    FAKE_VERIFY_SEQUENCE="Approved" \
        _run_full_bash '_gh_project_status_sync pr 42 "Approved" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial '-> "Approved" (verified)'
    refute_output --partial "refusing"
    [ "$(grep -c '^pr-view$' "$FAKE_GH_LOG")" -eq 1 ]
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 1 ]
}

@test "guard: target=Approved + decision=REVIEW_REQUIRED → exit 2, no mutation" {
    _setup_fake_gh_full
    FAKE_REVIEW_DECISION="REVIEW_REQUIRED" \
        _run_full_bash '_gh_project_status_sync pr 42 "Approved" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=2"
    assert_output --partial 'refusing PR #42 -> "Approved": reviewDecision=REVIEW_REQUIRED'
    assert_output --partial "_GH_PROJECT_STATUS_GUARD_APPROVED_BYPASS=1"
    [ "$(grep -c '^pr-view$' "$FAKE_GH_LOG")" -eq 1 ]
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 0 ]
    [ "$(grep -c '^discover$' "$FAKE_GH_LOG")" -eq 0 ]
}

@test "guard: target=Approved + decision=CHANGES_REQUESTED → exit 2, no mutation" {
    _setup_fake_gh_full
    FAKE_REVIEW_DECISION="CHANGES_REQUESTED" \
        _run_full_bash '_gh_project_status_sync pr 42 "Approved" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=2"
    assert_output --partial 'reviewDecision=CHANGES_REQUESTED'
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 0 ]
}

@test "guard: target=Approved + gh pr view fails → UNKNOWN → exit 2" {
    # Safe default: when gh can't tell us the decision, refuse rather than
    # risk an incorrect mutation.
    _setup_fake_gh_full
    FAKE_REVIEW_FAIL=1 \
        _run_full_bash '_gh_project_status_sync pr 42 "Approved" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=2"
    assert_output --partial 'reviewDecision=UNKNOWN'
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 0 ]
}

@test "guard: target=Approved + bypass=1 → guard skipped, mutation runs" {
    _setup_fake_gh_full
    FAKE_REVIEW_DECISION="REVIEW_REQUIRED" \
    FAKE_VERIFY_SEQUENCE="Approved" \
    _GH_PROJECT_STATUS_GUARD_APPROVED_BYPASS=1 \
        _run_full_bash '_gh_project_status_sync pr 42 "Approved" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial '-> "Approved" (verified)'
    refute_output --partial "refusing"
    # gh pr view must NOT have been called when bypass is on.
    [ "$(grep -c '^pr-view$' "$FAKE_GH_LOG")" -eq 0 ]
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 1 ]
}

@test "guard: target=In review → guard does not fire (no pr-view call)" {
    # The guard only inspects "Approved". Other targets must skip the
    # gh pr view round-trip entirely.
    _setup_fake_gh_full
    FAKE_VERIFY_SEQUENCE="In review" \
        _run_full_bash '_gh_project_status_sync pr 42 "In review" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    [ "$(grep -c '^pr-view$' "$FAKE_GH_LOG")" -eq 0 ]
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 1 ]
}

@test "guard: kind=issue + target=Approved → guard does not fire" {
    # Guard is PR-only — issues never have a reviewDecision.
    _setup_fake_gh_full
    FAKE_VERIFY_SEQUENCE="Approved" \
        _run_full_bash '_gh_project_status_sync issue 42 "Approved" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    [ "$(grep -c '^pr-view$' "$FAKE_GH_LOG")" -eq 0 ]
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 1 ]
}

# ---------------------------------------------------------------------------
# Self-check (#724) — "helper present but function undefined" canary
# ---------------------------------------------------------------------------

@test "self-check (#724): healthy source emits no BUG warning to stderr" {
    # Sanity: the real helper defines all four checked entry points.
    # The tail-of-file self-check should see `command -v` succeed for
    # each and stay silent. Catches future regressions where the
    # warning fires on the happy path (false positive). The assertion is
    # deliberately message-shape agnostic (`BUG:` alone) so it keeps
    # biting after #1421 renamed the text to name the missing function.
    run bash --noprofile --norc -c \
        ". \"${SHELL_COMMON}/lib/gh_project_status.sh\" 2>&1; echo \"rc=\$?\""
    assert_success
    assert_output --partial "rc=0"
    refute_output --partial "BUG:"
}

@test "self-check (#724): typo'd/missing function still triggers stderr warning" {
    # Synthesize the failure mode that #724 documents: a helper file
    # whose top-level guards / typos / partial sourcing prevent the
    # canonical functions from ever getting defined. The self-check
    # snippet (mirroring the trailer in gh_project_status.sh) MUST
    # print a stderr warning and the file MUST still return rc 0 so
    # callers' `|| true` chains stay intact. Per gemini-code-assist
    # review on PR #725 the canary started at three entry points;
    # #1421 made it a data-driven loop over four and made each line
    # name its function. The stub defines none of the four, so all four
    # lines must appear — proving the loop does not stop at the first miss.
    #
    # The self-check block is *extracted* from the real helper rather than
    # hand-copied: a verbatim copy silently drifts the moment the trailer
    # changes, which would leave this test passing against a stale mirror.
    {
        printf '#!/bin/sh\n'
        printf '# Simulate: future regression — every public function removed.\n'
        sed -n '/^for _gh_ps_selfcheck_fn in/,/^done$/p' \
            "${SHELL_COMMON}/lib/gh_project_status.sh"
        printf 'unset _gh_ps_selfcheck_fn\n:\n'
    } >"$BATS_TEST_TMPDIR/regressed_helper.sh"
    # Fixture sanity: the extraction really captured the loop.
    [ "$(grep -c '^done$' "$BATS_TEST_TMPDIR/regressed_helper.sh")" -eq 1 ]

    run bash --noprofile --norc -c \
        ". \"$BATS_TEST_TMPDIR/regressed_helper.sh\" 2>&1; echo \"rc=\$?\""
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "BUG: _gh_project_status_sync undefined after source"
    assert_output --partial "BUG: _gh_project_status_query_current undefined after source"
    assert_output --partial "BUG: _gh_project_status_normalize_repo undefined after source"
    assert_output --partial "BUG: _gh_pr_closing_issue_numbers undefined after source"
}

@test "self-check (#1421): removing only normalize_repo triggers a named warning" {
    # #1405 promoted _gh_project_status_normalize_repo to a cross-file
    # dependency (claude/hooks/post-gh-pr-create.sh) and it is also called
    # internally by _gh_project_status_resolve_owner_repo. The pre-#1421
    # three-name check therefore stayed silent when this one function
    # vanished: sync / query_current / closing_issue_numbers were all still
    # defined, so `command -v` passed on each while board sync was
    # functionally dead. Strip just this function out of a copy of the real
    # helper and require the canary to fire, naming the culprit.
    local helper="${SHELL_COMMON}/lib/gh_project_status.sh"
    # Pre-surgery sanity FIRST. The awk pattern below is pinned to the exact
    # `name() {` definition format; if that format ever drifts, awk silently
    # cuts nothing and the post-surgery "is it gone?" check below still reads
    # 0 matches — passing for the wrong reason and failing later in a
    # confusing place. Asserting the pattern matches exactly once in the
    # SOURCE file makes the drift fail here, where the message says why
    # (PR #1426 review, agy).
    [ "$(grep -c '^_gh_project_status_normalize_repo() {$' "$helper")" -eq 1 ] || \
        fail "definition-line format drifted — the awk surgery below no longer matches"

    awk '/^_gh_project_status_normalize_repo\(\) \{$/{skip=1} skip && /^\}$/{skip=0; next} !skip' \
        "$helper" >"$BATS_TEST_TMPDIR/no_normalize_repo.sh"
    # Post-surgery sanity: the target is gone and a sibling survived.
    [ "$(grep -c '^_gh_project_status_normalize_repo() {$' "$BATS_TEST_TMPDIR/no_normalize_repo.sh")" -eq 0 ]
    [ "$(grep -c '^_gh_project_status_sync() {$' "$BATS_TEST_TMPDIR/no_normalize_repo.sh")" -eq 1 ]

    run bash --noprofile --norc -c \
        ". \"$BATS_TEST_TMPDIR/no_normalize_repo.sh\" 2>&1; echo \"rc=\$?\""
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial \
        "BUG: _gh_project_status_normalize_repo undefined after source"
}

@test "self-check (#1421): the loop variable does not leak into the caller" {
    # The check is a top-level `for` in a *sourced* file, so its loop
    # variable would otherwise persist in the operator's interactive shell.
    run bash --noprofile --norc -c \
        ". \"${SHELL_COMMON}/lib/gh_project_status.sh\"; \
         echo \"leak=[\${_gh_ps_selfcheck_fn-unset}]\""
    assert_success
    assert_output --partial "leak=[unset]"
}

@test "self-check (#1421): zsh — healthy source is silent and leaks nothing" {
    # gh_project_status.sh is sourced by BOTH shell loaders, but every other
    # case in this section drives it through bash only. The #1421 mechanism is
    # a top-level `for` plus an `unset` at file scope — constructs whose
    # word-splitting and scoping rules differ between the shells — so bash-only
    # coverage does not discharge this file's cross-shell requirement
    # (PR #1426 review, codex BLOCKER).
    run zsh -f -c \
        ". \"${SHELL_COMMON}/lib/gh_project_status.sh\" 2>&1; \
         echo \"rc=\$?\"; echo \"leak=[\${_gh_ps_selfcheck_fn-unset}]\""
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "leak=[unset]"
    refute_output --partial "BUG:"
}

@test "self-check (#1421): zsh — removing only normalize_repo still warns" {
    # The zsh half of the named-warning case above: the loop must iterate all
    # four names and print the missing one under zsh too, and the file must
    # still return rc 0 so `|| true` callers are unaffected.
    local helper="${SHELL_COMMON}/lib/gh_project_status.sh"
    [ "$(grep -c '^_gh_project_status_normalize_repo() {$' "$helper")" -eq 1 ] || \
        fail "definition-line format drifted — the awk surgery below no longer matches"

    awk '/^_gh_project_status_normalize_repo\(\) \{$/{skip=1} skip && /^\}$/{skip=0; next} !skip' \
        "$helper" >"$BATS_TEST_TMPDIR/no_normalize_repo_zsh.sh"
    [ "$(grep -c '^_gh_project_status_normalize_repo() {$' "$BATS_TEST_TMPDIR/no_normalize_repo_zsh.sh")" -eq 0 ]

    run zsh -f -c \
        ". \"$BATS_TEST_TMPDIR/no_normalize_repo_zsh.sh\" 2>&1; echo \"rc=\$?\""
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial \
        "BUG: _gh_project_status_normalize_repo undefined after source"
}

@test "self-check (#1421): every cross-file-called function is on the list" {
    # Recurrence guard for #1421 itself. A function defined in this helper
    # and referenced from any other *.sh is a public entry point by use, so
    # it must be covered by the canary. Without this, promoting a private
    # helper to cross-file (as #1405 did) silently widens the coverage gap.
    local helper="${SHELL_COMMON}/lib/gh_project_status.sh"
    local listed missing="" fn _f _hit
    listed=$(sed -n '/^for _gh_ps_selfcheck_fn in/,/^done$/p' "$helper")
    [ -n "$listed" ]  # the loop shape this test reads must still exist

    while IFS= read -r fn; do
        [ -n "$fn" ] || continue
        # Two filters, both load-bearing (PR #1426 review, codex + agy):
        #
        # -w — without a word boundary a short name that is a substring of a
        # longer identifier registers as a caller.
        #
        # comment-stripping — a name mentioned in a *comment* is not a call.
        # This was initially left over-inclusive on the theory that a false
        # positive merely adds one name to the list; that was wrong. The real
        # cost is a RED TEST on an unrelated PR: main's #1425 added the line
        # `# Mirrors _gh_project_status_ensure_host` to gh_pr_review.sh and
        # this guard promptly failed on a function that is genuinely
        # file-local. A recurrence guard that strangers trip by writing prose
        # gets deleted, so it has to distinguish code from commentary.
        #
        # Still deliberately over-inclusive *within code*: a name appearing in
        # a fixture or a string still counts, because a false negative here
        # silently reproduces #1421, which is the expensive direction.
        _hit=0
        while IFS= read -r _f; do
            [ -n "$_f" ] || continue
            if grep -vE '^[[:space:]]*#' "$_f" | grep -qwF "$fn"; then
                _hit=1
                break
            fi
        done < <(grep -rlwF "$fn" --include='*.sh' \
            --exclude='gh_project_status.sh' "$DOTFILES_ROOT" 2>/dev/null)
        [ "$_hit" -eq 1 ] || continue
        case "$listed" in *"$fn"*) continue ;; esac
        missing="$missing $fn"
    done < <(grep -oE '^_[a-z0-9_]+\(\) \{$' "$helper" | sed 's/() {$//' | sort -u)

    [ -z "$missing" ] || \
        fail "cross-file functions missing from the self-check list:$missing"
}

# ---------------------------------------------------------------------------
# Repo pinning — issue #1405
#
# `gh repo view` with no --repo answers "what did `gh repo set-default`
# pick", NOT "what is git's origin". On a host serving several repos in one
# working tree that can sync the wrong board. These cases cover the slug
# normalizer, the resolution precedence chain, the fail-closed behaviour on a
# malformed explicit slug, and the `--repo` plumbing through
# _gh_project_status_sync / _gh_project_status_query_current.
# ---------------------------------------------------------------------------

@test "bash: _gh_project_status_normalize_repo helper exists" {
    run_in_bash "$L"'declare -f _gh_project_status_normalize_repo >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "zsh: _gh_project_status_normalize_repo helper exists" {
    run_in_zsh "$L"'typeset -f _gh_project_status_normalize_repo >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "normalize: owner/repo -> 'owner repo'" {
    run_in_bash "$L"'_gh_project_status_normalize_repo "acme/widgets"; echo "rc=$?"'
    assert_success
    assert_output --partial "acme widgets"
    assert_output --partial "rc=0"
}

@test "normalize: host/owner/repo -> 'owner repo' (host dropped)" {
    # The HOST/OWNER/REPO form is what gh's own GH_REPO accepts; host routing
    # is _gh_project_status_ensure_host's job, so the host is validated then
    # discarded.
    run_in_bash "$L"'_gh_project_status_normalize_repo "github.example.com/acme/widgets"; echo "rc=$?"'
    assert_success
    assert_output --partial "acme widgets"
    assert_output --partial "rc=0"
    refute_output --partial "github.example.com"
}

@test "normalize: empty value returns 1" {
    run_in_bash "$L"'out=$(_gh_project_status_normalize_repo ""); echo "rc=$?"; echo "out=[$out]"'
    assert_success
    assert_output --partial "rc=1"
    assert_output --partial "out=[]"
}

@test "normalize: value without a slash returns 1" {
    run_in_bash "$L"'out=$(_gh_project_status_normalize_repo "norepo"); echo "rc=$?"; echo "out=[$out]"'
    assert_success
    assert_output --partial "rc=1"
    assert_output --partial "out=[]"
}

@test "normalize: four segments returns 1" {
    run_in_bash "$L"'out=$(_gh_project_status_normalize_repo "a/b/c/d"); echo "rc=$?"; echo "out=[$out]"'
    assert_success
    assert_output --partial "rc=1"
    assert_output --partial "out=[]"
}

@test "normalize: trailing empty segment (owner/) returns 1" {
    run_in_bash "$L"'out=$(_gh_project_status_normalize_repo "owner/"); echo "rc=$?"; echo "out=[$out]"'
    assert_success
    assert_output --partial "rc=1"
    assert_output --partial "out=[]"
}

@test "normalize: leading empty segment (/repo) returns 1" {
    run_in_bash "$L"'out=$(_gh_project_status_normalize_repo "/repo"); echo "rc=$?"; echo "out=[$out]"'
    assert_success
    assert_output --partial "rc=1"
    assert_output --partial "out=[]"
}

# ------- resolution precedence ---------------------------------------------
#
# A marker-file fake `gh`: every `repo view` invocation appends a line to
# $FAKE_GH_MARKER, so a test can prove the auto-detect fallback was NOT
# consulted (the file stays absent) as well as that it was.

_setup_fake_gh_marker() {
    STUB_BIN="$TEST_TEMP_HOME/bin"
    FAKE_GH_MARKER="$TEST_TEMP_HOME/fake_gh_repo_view_marker"
    mkdir -p "$STUB_BIN"
    rm -f "$FAKE_GH_MARKER"
    cat >"$STUB_BIN/gh" <<'GH'
#!/usr/bin/env bash
case "$1 $2" in
    "repo view")
        echo "consulted" >>"${FAKE_GH_MARKER:?FAKE_GH_MARKER not set}"
        echo "autoowner autorepo"
        exit 0
        ;;
esac
exit 0
GH
    chmod +x "$STUB_BIN/gh"
}

# Run a snippet with the marker fake on PATH. $1 is a block of env
# assignments applied AFTER main.bash is sourced (so nothing the loader does
# can clobber them); $2 is the snippet under test.
_run_marker_bash() {
    local env_block="$1" snippet="$2"
    run bash --noprofile --norc -c "
        export DOTFILES_ROOT='${DOTFILES_ROOT}'
        export SHELL_COMMON='${SHELL_COMMON}'
        export DOTFILES_FORCE_INIT=1
        export DOTFILES_TEST_MODE=1
        export DOTFILES_ROOT_NO_CANONICALIZE=1
        export HOME='${HOME}'
        export TERM=dumb
        export PATH='${STUB_BIN}:${PATH}'
        export FAKE_GH_MARKER='${FAKE_GH_MARKER}'
        export _GH_PROJECT_STATUS_RETRY_SLEEP=0
        export _GH_PROJECT_STATUS_VERIFY_SLEEP=0
        unset GH_REPO TARGET_REPO
        source '${DOTFILES_ROOT}/bash/main.bash'
        . '${SHELL_COMMON}/lib/gh_project_status.sh'
        ${env_block}
        ${snippet}
    "
}

@test "resolve: no override falls back to gh repo view" {
    _setup_fake_gh_marker
    _run_marker_bash '' '_gh_project_status_resolve_owner_repo; echo "rc=$?"'
    assert_success
    assert_output --partial "autoowner autorepo"
    assert_output --partial "rc=0"
    [ -f "$FAKE_GH_MARKER" ]
}

@test "resolve: TARGET_REPO beats gh repo view" {
    _setup_fake_gh_marker
    _run_marker_bash 'export TARGET_REPO=tgt/tgtrepo' \
        '_gh_project_status_resolve_owner_repo; echo "rc=$?"'
    assert_success
    assert_output --partial "tgt tgtrepo"
    assert_output --partial "rc=0"
    refute_output --partial "autoowner"
    [ ! -f "$FAKE_GH_MARKER" ]
}

@test "resolve: GH_REPO beats TARGET_REPO" {
    _setup_fake_gh_marker
    _run_marker_bash 'export GH_REPO=envown/envrepo; export TARGET_REPO=tgt/tgtrepo' \
        '_gh_project_status_resolve_owner_repo; echo "rc=$?"'
    assert_success
    assert_output --partial "envown envrepo"
    assert_output --partial "rc=0"
    refute_output --partial "tgt tgtrepo"
    [ ! -f "$FAKE_GH_MARKER" ]
}

@test "resolve: explicit arg beats GH_REPO" {
    _setup_fake_gh_marker
    _run_marker_bash 'export GH_REPO=envown/envrepo; export TARGET_REPO=tgt/tgtrepo' \
        '_gh_project_status_resolve_owner_repo "argown/argrepo"; echo "rc=$?"'
    assert_success
    assert_output --partial "argown argrepo"
    assert_output --partial "rc=0"
    refute_output --partial "envown envrepo"
    [ ! -f "$FAKE_GH_MARKER" ]
}

@test "resolve: explicit HOST/OWNER/REPO arg is accepted" {
    _setup_fake_gh_marker
    _run_marker_bash '' \
        '_gh_project_status_resolve_owner_repo "gh.example.net/argown/argrepo"; echo "rc=$?"'
    assert_success
    assert_output --partial "argown argrepo"
    assert_output --partial "rc=0"
    [ ! -f "$FAKE_GH_MARKER" ]
}

@test "resolve: malformed explicit arg returns 2 and never consults gh repo view" {
    # Fail-closed core of #1405: a typo'd slug must NOT silently fall back to
    # auto-detect, or the sync would happily write to whatever repo
    # `gh repo set-default` happens to point at. rc 2 (not 1) marks it as
    # deterministic so _gh_project_status_sync skips its #341 retry sleep.
    _setup_fake_gh_marker
    _run_marker_bash '' \
        'out=$(_gh_project_status_resolve_owner_repo "typo-no-slash"); echo "rc=$?"; echo "out=[$out]"'
    assert_success
    assert_output --partial "rc=2"
    assert_output --partial "out=[]"
    [ ! -f "$FAKE_GH_MARKER" ]
}

@test "resolve: malformed GH_REPO returns 2 and never consults gh repo view" {
    _setup_fake_gh_marker
    _run_marker_bash 'export GH_REPO=a/b/c/d' \
        'out=$(_gh_project_status_resolve_owner_repo); echo "rc=$?"; echo "out=[$out]"'
    assert_success
    assert_output --partial "rc=2"
    assert_output --partial "out=[]"
    [ ! -f "$FAKE_GH_MARKER" ]
}

@test "sync: malformed explicit pin skips the #341 retry sleep entirely" {
    # A deterministic resolution failure must not pay the 5s retry: with the
    # sleep left at its real default the whole sync still has to return
    # promptly. Guards the rc 1 / rc 2 split above from silently collapsing.
    _setup_fake_gh_marker
    _run_marker_bash 'unset _GH_PROJECT_STATUS_RETRY_SLEEP' \
        'SECONDS=0; _gh_project_status_sync issue 42 "In progress" --repo "typo-no-slash" 2>&1; echo "rc=$?"; echo "elapsed=$SECONDS"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "could not determine owner/repo, skipping"
    assert_output --partial "elapsed=0"
    [ ! -f "$FAKE_GH_MARKER" ]
}

# ------- --repo plumbing through _gh_project_status_sync --------------------

@test "repo-opt: --repo with missing value rejected" {
    run_in_bash "$L"'_gh_project_status_sync issue 42 "In progress" --repo 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "--repo requires an argument"
}

@test "repo-opt: unknown option after --repo still warns and returns 0" {
    run_in_bash "$L"'_gh_project_status_sync issue 42 "In progress" --repo a/b --bogus 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "unknown option: --bogus"
}

@test "repo-opt: empty --repo value falls through to TARGET_REPO (#1405)" {
    # An empty value is "not supplied", NOT "skip the sync": callers pass
    # "$SOME_VAR" whose binding can legitimately come back empty, and a hard
    # skip there would defeat the helper's own #341 retry.
    _setup_fake_gh_marker
    _run_marker_bash 'export TARGET_REPO=env/fallback' \
        '_gh_project_status_sync issue 42 "In progress" --repo "" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    refute_output --partial "--repo requires an argument"
    refute_output --partial "could not determine owner/repo"
    [ ! -f "$FAKE_GH_MARKER" ]
}

@test "repo-opt: empty --repo value still reaches gh repo view when no env is set" {
    _setup_fake_gh_marker
    _run_marker_bash '' \
        '_gh_project_status_sync issue 42 "In progress" --repo "" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    refute_output --partial "--repo requires an argument"
    [ -f "$FAKE_GH_MARKER" ]
}

@test "repo-opt: --repo pins the repo, skipping gh repo view auto-detect" {
    _setup_fake_gh_marker
    _run_marker_bash '' \
        '_gh_project_status_sync issue 42 "In progress" --repo pinned/board 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    refute_output --partial "could not determine owner/repo"
    [ ! -f "$FAKE_GH_MARKER" ]
}

@test "repo-opt: malformed --repo fails closed (no auto-detect rescue)" {
    _setup_fake_gh_marker
    _run_marker_bash '' \
        '_gh_project_status_sync issue 42 "In progress" --repo typo 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "could not determine owner/repo, skipping"
    [ ! -f "$FAKE_GH_MARKER" ]
}

# ------- Approved guard carries --repo, and still fires when resolve fails --

@test "guard: gh pr view carries --repo from the resolved owner/repo" {
    _setup_fake_gh_full
    FAKE_REVIEW_DECISION="APPROVED" \
    FAKE_VERIFY_SEQUENCE="Approved" \
        _run_full_bash '_gh_project_status_sync pr 42 "Approved" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    grep -q -- '^pr-view-argv:.*--repo owner/reponame' "$FAKE_GH_LOG"
}

@test "guard: --repo option overrides the repo passed to gh pr view" {
    _setup_fake_gh_full
    FAKE_REVIEW_DECISION="APPROVED" \
    FAKE_VERIFY_SEQUENCE="Approved" \
        _run_full_bash '_gh_project_status_sync pr 42 "Approved" --repo pin/board 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    grep -q -- '^pr-view-argv:.*--repo pin/board' "$FAKE_GH_LOG"
    # Explicit --repo short-circuits auto-detect entirely.
    [ "$(grep -c '^repo-view$' "$FAKE_GH_LOG")" -eq 0 ]
}

@test "guard: owner/repo resolution failure does NOT skip the Approved guard" {
    # Ordering regression for #1405: resolution now runs first so the guard
    # can pass --repo, but a resolution failure must not turn a fail-closed
    # policy check into a fail-open skip. Expect rc 2, not rc 0.
    _setup_fake_gh_full
    FAKE_REPO_VIEW_FAIL=1 \
    FAKE_REVIEW_DECISION="REVIEW_REQUIRED" \
        _run_full_bash '_gh_project_status_sync pr 42 "Approved" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=2"
    assert_output --partial 'refusing PR #42 -> "Approved": reviewDecision=UNKNOWN'
    assert_output --partial 'owner/repo unresolved'
    # No `gh pr view` at all on this path: a bare call would read whichever
    # repo `gh repo set-default` picked (PR #1409 review, codex BLOCKER).
    [ "$(grep -c '^pr-view$' "$FAKE_GH_LOG")" -eq 0 ]
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 0 ]
    refute_output --partial "--repo /"
}

@test "guard: resolution failure refuses even when the default repo would say APPROVED" {
    # PR #1409 review (codex BLOCKER): the wrong-repo read is the hazard, so
    # an unresolved repo refuses (rc 2) rather than consulting `gh pr view`
    # without --repo and trusting whatever reviewDecision comes back. The
    # stub is primed with APPROVED precisely to prove it is never asked.
    _setup_fake_gh_full
    FAKE_REPO_VIEW_FAIL=1 \
    FAKE_REVIEW_DECISION="APPROVED" \
        _run_full_bash '_gh_project_status_sync pr 42 "Approved" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=2"
    assert_output --partial 'owner/repo unresolved'
    refute_output --partial "could not determine owner/repo, skipping"
    [ "$(grep -c '^pr-view$' "$FAKE_GH_LOG")" -eq 0 ]
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 0 ]
}

@test "guard: non-Approved target still reaches the deferred bail-out on resolution failure" {
    # The deferred "skipping" bail-out is still the outcome for every target
    # the Approved guard does not gate — proves the guard change narrowed
    # nothing else (PR #1409 review).
    _setup_fake_gh_full
    FAKE_REPO_VIEW_FAIL=1 \
        _run_full_bash '_gh_project_status_sync pr 42 "In review" 2>&1; echo "rc=$?"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "could not determine owner/repo, skipping"
    [ "$(grep -c '^mutate$' "$FAKE_GH_LOG")" -eq 0 ]
}

# ------- query_current explicit repo argument -------------------------------

@test "query_current: explicit malformed repo returns rc=1" {
    # Four-way rc contract is unchanged: a resolution failure — including a
    # typo'd explicit slug — stays rc 1 so board gates fail closed.
    _setup_fake_gh_full
    _run_full_bash 'out=$(_gh_project_status_query_current pr 42 "typo"); echo "rc=$?"; echo "out=[$out]"'
    assert_output --partial "rc=1"
    assert_output --partial "out=[]"
    # Bails before the GraphQL read is attempted, and without auto-detecting.
    [ "$(grep -c '^verify$' "$FAKE_GH_LOG")" -eq 0 ]
    [ "$(grep -c '^repo-view$' "$FAKE_GH_LOG")" -eq 0 ]
}

@test "query_current: explicit repo pins the query without auto-detect" {
    _setup_fake_gh_full
    FAKE_VERIFY_SEQUENCE="In review" \
        _run_full_bash 'out=$(_gh_project_status_query_current pr 42 "pin/board"); echo "rc=$?"; echo "out=[$out]"'
    assert_success
    assert_output --partial "rc=0"
    assert_output --partial "out=[In review]"
    [ "$(grep -c '^repo-view$' "$FAKE_GH_LOG")" -eq 0 ]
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

@test "zsh: #1505 foreign-checkout guard warns when gh_project_status.sh is sourced under zsh" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not available"
    command -v git >/dev/null 2>&1 || skip "git not available"

    _setup_foreign_home_1505
    run_in_zsh '. "$SHELL_COMMON/lib/gh_project_status.sh"'
    assert_success
    assert_output --partial "[WARN] dotfiles: loaded from a foreign checkout"
    assert_output --partial "shell-common/lib/gh_project_status.sh"
}

@test "bash: #1505 foreign-checkout guard warns when gh_project_status.sh is sourced under bash" {
    command -v git >/dev/null 2>&1 || skip "git not available"

    _setup_foreign_home_1505
    run_in_bash '. "$SHELL_COMMON/lib/gh_project_status.sh"'
    assert_success
    assert_output --partial "[WARN] dotfiles: loaded from a foreign checkout"
    assert_output --partial "shell-common/lib/gh_project_status.sh"
}

# ---------------------------------------------------------------------------
# #2727: _gh_project_add_backlog — safety net for boards whose builtin
# "Auto-add to project" never fires. The stub runs the helper's own --jq
# expression over a fixture, so the filter is under test too.
# ---------------------------------------------------------------------------
_run_add_backlog() {
    STUB_BIN="$TEST_TEMP_HOME/bin"
    FAKE_GH_LOG="$TEST_TEMP_HOME/fake_gh_log"
    mkdir -p "$STUB_BIN"
    : >"$FAKE_GH_LOG"
    cat >"$STUB_BIN/gh" <<'GH'
#!/usr/bin/env bash
jq_expr=""
prev=""
for a in "$@"; do
    [ "$prev" = "--jq" ] && jq_expr="$a"
    prev="$a"
done
case "$*" in
    *addProjectV2ItemById*)
        echo add >>"$FAKE_GH_LOG"
        [ "${FAKE_ADD_FAIL:-0}" = 1 ] && { echo "gh: Resource not accessible" >&2; exit 1; }
        printf '{"data":{"addProjectV2ItemById":{"item":{"id":"ITEM_1","fieldValueByName":%s}}}}' \
            "${FAKE_ITEM_STATUS:-null}" | jq -r "$jq_expr"
        ;;
    *updateProjectV2ItemFieldValue*)
        echo "set:$*" >>"$FAKE_GH_LOG"
        ;;
    *repositoryOwner*)
        echo lookup >>"$FAKE_GH_LOG"
        [ "${FAKE_401:-0}" = 1 ] && { echo "gh: Bad credentials (HTTP 401)" >&2; exit 1; }
        printf '{"data":{"repositoryOwner":{"projectV2":{"id":"PVT_1","field":{"id":"FIELD_1","options":%s}}},"repository":{"issue":{"id":"%s","projectItems":{"nodes":%s}}}}}' \
            "${FAKE_OPTIONS:-[{\"id\":\"opt1\"\}]}" "${FAKE_ISSUE_ID-ISSUE_1}" "${FAKE_ITEMS:-[]}" | jq -r "$jq_expr"
        ;;
    *fieldValueByName*) printf '%s\n' "${FAKE_VERIFY-Backlog}" ;;
    *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
GH
    chmod +x "$STUB_BIN/gh"
    export FAKE_GH_LOG
    run env PATH="$STUB_BIN:$PATH" GH_HOST=github.com _GH_PROJECT_STATUS_VERIFY_SLEEP=0 \
        bash --noprofile --norc -c ". '${SHELL_COMMON}/lib/gh_project_status.sh'; _gh_project_add_backlog $1"
}

ADD_ARGS='7 --project o/3 --repo o/r'

@test "add-backlog: no card -> adds it and sets Backlog with an inline option id" {
    FAKE_ITEMS='[{"project":{"id":"PVT_OTHER"}}]' _run_add_backlog "$ADD_ARGS"
    assert_success
    assert_output --partial 'issue #7 added to o/3 as "Backlog"'
    grep -q '^add$' "$FAKE_GH_LOG"
    grep -q 'singleSelectOptionId: "opt1"' "$FAKE_GH_LOG"
}

@test "add-backlog: card with a Status already on the board -> no write" {
    FAKE_ITEMS='[{"project":{"id":"PVT_1"},"fieldValueByName":{"name":"Done"}}]' \
        _run_add_backlog "$ADD_ARGS"
    assert_success
    assert_output --partial "already on o/3"
    ! grep -Eq '^(add|set)' "$FAKE_GH_LOG"
}

@test "add-backlog: card without a Status (failed earlier write) -> sets Backlog" {
    FAKE_ITEMS='[{"project":{"id":"PVT_1"},"fieldValueByName":null}]' _run_add_backlog "$ADD_ARGS"
    assert_success
    grep -q '^set' "$FAKE_GH_LOG"
}

@test "add-backlog: a card that raced in with a Status keeps it" {
    FAKE_ITEM_STATUS='{"name":"In progress"}' _run_add_backlog "$ADD_ARGS"
    assert_success
    assert_output --partial '"In progress"'
    ! grep -q '^set' "$FAKE_GH_LOG"
}

@test "add-backlog: PAT 401 on lookup -> rc 1, gh error visible, no write" {
    FAKE_401=1 _run_add_backlog "$ADD_ARGS"
    assert_failure 1
    assert_output --partial "HTTP 401"
    ! grep -Eq '^(add|set)' "$FAKE_GH_LOG"
}

@test "add-backlog: no Backlog option -> rc 1" {
    FAKE_OPTIONS='[]' _run_add_backlog "$ADD_ARGS"
    assert_failure 1
    assert_output --partial 'no Status "Backlog" option'
}

@test "add-backlog: rejected add mutation -> rc 1" {
    FAKE_ADD_FAIL=1 _run_add_backlog "$ADD_ARGS"
    assert_failure 1
}

@test "add-backlog: Status still empty after the write -> rc 1" {
    FAKE_VERIFY= _run_add_backlog "$ADD_ARGS"
    assert_failure 1
}

@test "add-backlog: card moved on before the read-back -> success" {
    FAKE_VERIFY='In progress' _run_add_backlog "$ADD_ARGS"
    assert_success
    assert_output --partial 'since moved to "In progress"'
}

@test "add-backlog: issue not found -> rc 1, no write" {
    FAKE_ISSUE_ID= _run_add_backlog "$ADD_ARGS"
    assert_failure 1
    assert_output --partial "not found"
    ! grep -Eq '^(add|set)' "$FAKE_GH_LOG"
}

@test "add-backlog: unset or malformed --project -> rc 1 with no gh call" {
    for _p in '/' 'o/' '/3' 'o/x'; do
        _run_add_backlog "7 --project $_p --repo o/r"
        assert_failure 1
        [ ! -s "$FAKE_GH_LOG" ]
    done
}
