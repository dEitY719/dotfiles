#!/usr/bin/env bats
# tests/bats/init/project_board_sync_workflow.bats
# Static sanity checks for `.github/workflows/project-board-sync.yml`.
# Behavioural correctness of the helpers it calls is covered in
# tests/bats/functions/gh_project_status.bats; here we only verify
# wiring — the workflow exists, triggers on the right events, calls the
# right helpers with the right guards, and points at the PROJECT_BOARD_PAT
# secret.

load '../test_helper'

WORKFLOW="${DOTFILES_ROOT}/.github/workflows/project-board-sync.yml"

@test "workflow file exists" {
    [ -f "$WORKFLOW" ]
}

@test "triggers on pull_request closed events" {
    grep -q "^on:" "$WORKFLOW"
    grep -q "pull_request:" "$WORKFLOW"
    grep -qE "types:.*closed" "$WORKFLOW"
}

@test "triggers on pull_request opened, ready_for_review, and reopened events" {
    grep -qE "types:.*opened" "$WORKFLOW"
    grep -qE "types:.*ready_for_review" "$WORKFLOW"
    grep -qE "types:.*reopened" "$WORKFLOW"
}

@test "triggers on pull_request_review submitted events" {
    grep -q "pull_request_review:" "$WORKFLOW"
    grep -qE "types:.*\[submitted\]" "$WORKFLOW"
}

@test "guards on merged == true (closed-without-merge skipped)" {
    grep -q "github.event.pull_request.merged == true" "$WORKFLOW"
}

@test "guards PR review approved step on review.state == approved" {
    grep -q "github.event.review.state == 'approved'" "$WORKFLOW"
}

@test "uses PROJECT_BOARD_PAT secret (not the default GITHUB_TOKEN)" {
    # projectV2 mutation requires the `project` scope, which the default
    # GITHUB_TOKEN cannot grant. The workflow must read PAT from secrets.
    grep -q 'secrets.PROJECT_BOARD_PAT' "$WORKFLOW"
}

@test "sources the shared gh_project_status.sh helper" {
    # SSOT: the workflow must reuse the same helper /gh-pr-merge uses,
    # not inline a copy.
    grep -q 'shell-common/lib/gh_project_status.sh' "$WORKFLOW"
}

@test "PR opened step: syncs PR card to In review" {
    grep -Eq '_gh_project_status_sync[[:space:]]+pr[[:space:]]+"\$PR_NUMBER"[[:space:]]+"In review"' "$WORKFLOW"
}

@test "PR opened step: syncs linked Issues to In progress with Backlog,Ready,In review guard" {
    # Issues must not visit "In review" — the opened step immediately corrects
    # the builtin "Pull request linked to issue" workflow that would move them there.
    # "In review" must be in the guard list so the correction still fires when the
    # builtin runs first and the Issue is already at "In review" (#309). "Done" is
    # intentionally excluded so a re-opened PR cannot regress a closed Issue card.
    grep -q '_gh_project_status_sync issue' "$WORKFLOW"
    grep -q -- '--only-from "Backlog,Ready,In review"' "$WORKFLOW"
}

@test "PR review approved step: syncs PR card to Approved" {
    grep -Eq '_gh_project_status_sync[[:space:]]+pr[[:space:]]+"\$PR_NUMBER"[[:space:]]+"Approved"' "$WORKFLOW"
}

@test "PR merged step: calls _gh_project_status_sync for the PR card to Done" {
    grep -Eq '_gh_project_status_sync[[:space:]]+pr[[:space:]]+"\$PR_NUMBER"[[:space:]]+"Done"' "$WORKFLOW"
}

@test "iterates closingIssuesReferences via the shared helper" {
    # _gh_pr_closing_issue_numbers is the helper extracted in #264;
    # the workflow must use it instead of inlining `gh pr view --json
    # closingIssuesReferences` (which does not work on gh ≤ 2.45).
    grep -q '_gh_pr_closing_issue_numbers' "$WORKFLOW"
    ! grep -q 'gh pr view .* closingIssuesReferences' "$WORKFLOW"
}

@test "applies --only-from guard when moving Issue cards to Done" {
    # Mirrors /gh-pr-merge Step 4(b): never bounce a card already at Done
    # backwards. "In review" kept as a safety net for the transition period.
    grep -q -- '--only-from "Backlog,In progress,In review"' "$WORKFLOW"
}

@test "fork PRs without the PAT soft-skip with a warning" {
    # GitHub does not pass repo secrets to fork PR runs. The guard step
    # must warn-and-exit-0 in that case so external contributors do not
    # get red CI for a sync they cannot perform.
    grep -q '::warning::PROJECT_BOARD_PAT not available for fork PR' "$WORKFLOW"
}

@test "canonical PRs without the PAT fail loudly with an actionable error" {
    # Regression guard for #289 / #300: prior revision warned-and-exit-0
    # on the canonical repo too, so the workflow silently no-op'd from
    # PR #290 merge until detection. Now the missing-secret case must
    # error-and-exit-1 on the canonical repo so a misconfigured setup
    # cannot ride along undetected.
    grep -q '::error::PROJECT_BOARD_PAT secret is missing' "$WORKFLOW"
    grep -q 'gh secret set PROJECT_BOARD_PAT' "$WORKFLOW"
}

@test "guard step runs first and discriminates fork vs canonical via PR_HEAD_REPO" {
    # The guard step must compare github.event.pull_request.head.repo.full_name
    # against github.repository — equality means same-repo PR (PAT must
    # exist), inequality means fork PR (soft-skip is correct).
    grep -q 'PR_HEAD_REPO:' "$WORKFLOW"
    grep -q 'github.event.pull_request.head.repo.full_name' "$WORKFLOW"
    # Pin the intent (PR_HEAD_REPO is compared inequality-wise to GH_REPO),
    # not the quoting or brace style. Tolerates rewrites like
    # ${PR_HEAD_REPO}, $PR_HEAD_REPO, "${PR_HEAD_REPO:-}", etc.
    grep -Eq 'PR_HEAD_REPO[^!]*!=[[:space:]]*"?\$\{?GH_REPO' "$WORKFLOW"
}

# Run the guard step's own script with a stub `gh` that prints $1 to stderr and
# exits $2. The stub records the env gh would see.
_run_guard() {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    # The first `run: |` block is the guard; it ends where the next step starts.
    awk '/^ +run: \|/ {on = 1; next} on && /^ {6}- / {exit} on {sub(/^ {10}/, ""); print}' \
        "$WORKFLOW" >"$BATS_TEST_TMPDIR/guard.sh"
    cat >"$BATS_TEST_TMPDIR/bin/gh" <<'STUB'
#!/bin/sh
printf '%s|%s\n' "$GH_HOST" "$GH_ENTERPRISE_TOKEN" >"$BATS_TEST_TMPDIR/gh_env"
printf '%s\n' "$STUB_ERR" >&2
exit "$STUB_RC"
STUB
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    STUB_ERR="$1" STUB_RC="$2" PATH="$BATS_TEST_TMPDIR/bin:$PATH" \
        GH_TOKEN=pat GH_REPO=o/r PR_HEAD_REPO=o/r \
        GITHUB_SERVER_URL=https://ghes.example.com \
        run bash "$BATS_TEST_TMPDIR/guard.sh"
}

@test "guard: rejected PAT (401) fails the job (#2644)" {
    _run_guard 'gh: Bad credentials (HTTP 401)' 1
    [ "$status" -eq 1 ]
    [[ "$output" == *"::error::PROJECT_BOARD_PAT was rejected"* ]]
    [[ "$output" == *"--repo ghes.example.com/o/r "* ]]
}

@test "guard: valid PAT passes, pinned to the event server with its token (#2644)" {
    _run_guard '' 0
    [ "$status" -eq 0 ]
    [ "$(cat "$BATS_TEST_TMPDIR/gh_env")" = 'ghes.example.com|pat' ]
}

@test "guard: a non-401 ping failure only warns (#2644)" {
    _run_guard 'gh: Bad Gateway (HTTP 502)' 1
    [ "$status" -eq 0 ]
    [[ "$output" == *"::warning::"* ]]
}

@test "triggers on issues opened events (#2727)" {
    grep -Eq '^  issues:' "$WORKFLOW"
    grep -A1 -E '^  issues:' "$WORKFLOW" | grep -q 'types: \[opened\]'
}

@test "issue opened step calls the add-to-board helper with the Actions variables (#2727)" {
    grep -q "github.event_name == 'issues'" "$WORKFLOW"
    grep -q 'vars.PROJECT_BOARD_OWNER' "$WORKFLOW"
    grep -q 'vars.PROJECT_BOARD_NUMBER' "$WORKFLOW"
    grep -q '_gh_project_add_backlog "$ISSUE_NUMBER"' "$WORKFLOW"
}

@test "guard: issues event without the PAT fails, never takes the fork soft-skip (#2727)" {
    _run_guard '' 0
    GH_TOKEN='' GH_REPO=o/r PR_HEAD_REPO='' GITHUB_EVENT_NAME=issues \
        GITHUB_SERVER_URL=https://ghes.example.com \
        run bash "$BATS_TEST_TMPDIR/guard.sh"
    [ "$status" -eq 1 ]
    [[ "$output" == *"::error::PROJECT_BOARD_PAT secret is missing"* ]]
}

@test "issue opened step: a helper failure fails the job with ::error (#2727)" {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    printf '#!/bin/sh\nexit 1\n' >"$BATS_TEST_TMPDIR/bin/gh"
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    cd "$DOTFILES_ROOT"
    PATH="$BATS_TEST_TMPDIR/bin:$PATH" _run_issue_step o 3
    [ "$status" -eq 1 ]
    [[ "$output" == *"::error::Issue #7 was not registered on project o/3"* ]]
}

# Run the issue-opened step's own script; $1/$2 are the Actions variables.
_run_issue_step() {
    awk '/- name: Issue opened/ {s = 1} s && /^ +run: \|/ {on = 1; next}
        on && /^ {6}- / {exit} on {sub(/^ {10}/, ""); print}' \
        "$WORKFLOW" >"$BATS_TEST_TMPDIR/issue.sh"
    BOARD_OWNER="$1" BOARD_NUMBER="$2" GH_TOKEN=pat GH_REPO=o/r ISSUE_NUMBER=7 \
        GITHUB_SERVER_URL=https://ghes.example.com \
        run bash "$BATS_TEST_TMPDIR/issue.sh"
}

@test "issue opened step: unset board variables print one notice and exit 0 (#2727)" {
    for _vars in ':' 'o:' ':1'; do
        _run_issue_step "${_vars%:*}" "${_vars#*:}"
        [ "$status" -eq 0 ]
        [ "${#lines[@]}" -eq 1 ]
        [[ "$output" == "::notice::"* ]]
    done
}

@test "every step that calls gh pins GH_HOST to the event server (#2644)" {
    # Checked per run block: an unpinned step would fall back to github.com on
    # a runner with no setup-mode file.
    PIN='export GH_HOST="${GITHUB_SERVER_URL#https://}" GH_ENTERPRISE_TOKEN="$GH_TOKEN"' \
        awk '/^ +run: \|/ {n++} index($0, ENVIRON["PIN"]) {pinned[n] = 1}
            END {for (i = 1; i <= n; i++) if (!pinned[i]) exit 1; exit !n}' "$WORKFLOW"
}
