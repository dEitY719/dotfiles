#!/usr/bin/env bats
# tests/bats/functions/git_worktree_spawn.bats
# Tests for `gwt spawn --ai` flag (issue #162).
# Focuses on argument parsing + validation paths that do NOT require a real
# worktree layout — the interesting behavioral change is the decoupling of
# worktree <name> from the agent name.

load '../test_helper'

_setup_fake_main_repo() {
    FAKE_REPO="$TEST_TEMP_HOME/fake-main"
    export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test \
           GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
    git init -q --initial-branch=main "$FAKE_REPO"
    (
        cd "$FAKE_REPO"
        echo base >base.txt
        git add base.txt
        git commit -q -m base
    )
}

setup() {
    setup_isolated_home
    _setup_fake_main_repo
}

teardown() {
    unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
    teardown_isolated_home
}

@test "bash: git_worktree_spawn function exists" {
    run_in_bash 'declare -f git_worktree_spawn >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "bash: spawn --help mentions --ai flag" {
    run_in_bash 'git_worktree_spawn --help'
    assert_success
    assert_output --partial "--ai"
    assert_output --partial "claude"
}

@test "bash: spawn --help no longer shows the <name>-yolo caveat" {
    # The old caveat read "The pane runs '<name>-yolo'". After the agent
    # decoupling, agents run '<agent>-yolo' regardless of <name>.
    run_in_bash 'git_worktree_spawn --help'
    assert_success
    refute_output --partial "<name>-yolo"
}

@test "bash: spawn --tmux is removed with a migration hint (#2355)" {
    run_in_bash "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --wt-name issue-xyz --tmux 2>&1
    "
    assert_failure
    assert_output --partial "--tmux has been removed"
    assert_output --partial "gwt at"
}

@test "bash: spawn --help no longer mentions tmux (#2355)" {
    run_in_bash 'git_worktree_spawn --help'
    assert_success
    refute_output --partial "tmux"
}

@test "zsh: git_worktree_spawn function exists" {
    run_in_zsh 'declare -f git_worktree_spawn >/dev/null && echo ok'
    assert_success
    assert_output --partial "ok"
}

@test "zsh: spawn --help mentions --ai flag" {
    run_in_zsh 'git_worktree_spawn --help'
    assert_success
    assert_output --partial "--ai"
}

@test "bash: spawn --help mentions --launch flag" {
    run_in_bash 'git_worktree_spawn --help'
    assert_success
    assert_output --partial "--launch"
}

@test "zsh: spawn --tmux is removed with a migration hint (#2355)" {
    run_in_zsh "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --wt-name issue-xyz --tmux 2>&1
    "
    assert_failure
    assert_output --partial "--tmux has been removed"
}

@test "bash: spawn rejects unknown agent when --launch is used" {
    run_in_bash "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --wt-name issue-xyz --launch --ai notarealagent 2>&1
    "
    assert_failure
    assert_output --partial "Unknown agent: notarealagent"
}

@test "zsh: spawn rejects unknown agent when --launch is used" {
    run_in_zsh "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --wt-name issue-xyz --launch --ai notarealagent 2>&1
    "
    assert_failure
    assert_output --partial "Unknown agent: notarealagent"
}

@test "zsh: spawn --help mentions --launch flag" {
    run_in_zsh 'git_worktree_spawn --help'
    assert_success
    assert_output --partial "--launch"
}

# ---------------------------------------------------------------------------
# Empty-repo guard: a freshly `git init`-ed repo has no commits, so the base
# ref falls back to the unborn HEAD and `git worktree add` dies with the raw
# `fatal: invalid reference: HEAD`. Surface a friendly error + copy-pasteable
# fix instead.
# ---------------------------------------------------------------------------

@test "bash: spawn in an empty repo fails with a friendly error + fix-it command" {
    run_in_bash "
        EMPTY_REPO='$TEST_TEMP_HOME/empty-repo'
        git init -q --initial-branch=main \"\$EMPTY_REPO\"
        cd \"\$EMPTY_REPO\" || exit 1
        git_worktree_spawn --wt-name feat 2>&1
    "
    assert_failure
    assert_output --partial "no commits yet"
    assert_output --partial "git commit --allow-empty -m"
    # Must NOT leak the raw git error.
    refute_output --partial "invalid reference: HEAD"
}

@test "zsh: spawn in an empty repo fails with a friendly error + fix-it command" {
    run_in_zsh "
        EMPTY_REPO='$TEST_TEMP_HOME/empty-repo-zsh'
        git init -q --initial-branch=main \"\$EMPTY_REPO\"
        cd \"\$EMPTY_REPO\" || exit 1
        git_worktree_spawn --wt-name feat 2>&1
    "
    assert_failure
    assert_output --partial "no commits yet"
    assert_output --partial "git commit --allow-empty -m"
}

@test "bash: spawn with an invalid --base fails with a friendly error (not raw git)" {
    # gemini-code-assist review (PR #1020): an invalid user-supplied --base
    # must be caught up front, not surface as a cryptic `git worktree add`
    # raw error later.
    run_in_bash "
        cd '$FAKE_REPO' || exit 1
        git_worktree_spawn --wt-name feat --base no-such-ref 2>&1
    "
    assert_failure
    assert_output --partial "base ref 'no-such-ref' is invalid"
    refute_output --partial "invalid reference"
    refute_output --partial "no commits yet"
}

@test "bash: spawn succeeds with unborn HEAD when origin/main exists (no false positive)" {
    # gemini-code-assist review (PR #1020): a repo that has fetched a remote
    # but never checked out (unborn HEAD + valid origin/main) must still be
    # able to spawn — the guard checks the resolved base, not HEAD directly.
    run_in_bash "
        UNBORN='$TEST_TEMP_HOME/unborn-with-origin'
        git init -q --initial-branch=main \"\$UNBORN\"
        cd \"\$UNBORN\" || exit 1
        git remote add origin '$FAKE_REPO'
        git fetch -q origin
        # HEAD is still unborn here, but origin/main resolves.
        git_worktree_spawn --wt-name feat 2>&1
        git show-ref --verify --quiet refs/heads/wt/feat/1 && echo BRANCH_OK
    "
    assert_success
    assert_output --partial "Base:   origin/main"
    assert_output --partial "BRANCH_OK"
}

@test "bash: spawn auto-increments when branch exists without worktree" {
    run_in_bash "
        cd '$FAKE_REPO' || exit 1
        git branch wt/feat/1
        git_worktree_spawn --wt-name feat 2>&1
        git show-ref --verify --quiet refs/heads/wt/feat/2 && echo BRANCH2_OK
        [ -d '$TEST_TEMP_HOME/fake-main-feat-2' ] && echo PATH2_OK
    "
    assert_success
    assert_output --partial "Branch: wt/feat/2"
    assert_output --partial "BRANCH2_OK"
    assert_output --partial "PATH2_OK"
}

# ---------------------------------------------------------------------------
# Issue #243: --launch must not depend on shell alias expansion.
# `_gwt_yolo_command <agent>` is a SSOT dispatch table that returns the
# actual command string to execute, bypassing the brittle alias path.
# ---------------------------------------------------------------------------

@test "bash: _gwt_yolo_command claude returns the function, not the alias name" {
    # Critical regression guard: must NOT return the alias 'claude-yolo'
    # (zsh inside function context fails to expand it — the bug from #243).
    run_in_bash '_gwt_yolo_command claude'
    assert_success
    assert_output "claude_yolo"
    refute_output --partial "claude-yolo"
}

@test "bash: _gwt_yolo_command codex returns the bypass-flagged command" {
    run_in_bash '_gwt_yolo_command codex'
    assert_success
    assert_output "codex --dangerously-bypass-approvals-and-sandbox"
}

@test "bash: _gwt_yolo_command agy returns the skip-permissions command" {
    run_in_bash '_gwt_yolo_command agy'
    assert_success
    assert_output "agy --dangerously-skip-permissions"
}

@test "bash: _gwt_yolo_command gemini is now rejected (removed agent)" {
    run_in_bash '_gwt_yolo_command gemini'
    assert_failure
}

@test "bash: _gwt_yolo_command opencode returns the bare command" {
    run_in_bash '_gwt_yolo_command opencode'
    assert_success
    assert_output "opencode"
}

@test "bash: _gwt_yolo_command rejects unknown agent" {
    run_in_bash '_gwt_yolo_command notarealagent'
    assert_failure
}

@test "bash: _gwt_yolo_command --list lists supported agents (SSOT)" {
    # Co-located with the case body — call sites that print supported agents
    # must derive from this output to prevent drift from the dispatch table.
    run_in_bash '_gwt_yolo_command --list'
    assert_success
    assert_output "claude, codex, agy, opencode"
}

@test "zsh: _gwt_yolo_command claude returns the function, not the alias name" {
    # The actual bug from #243 reproduced under zsh — this test must pass
    # before and after sourcing claude.sh, because we no longer rely on
    # alias expansion at all.
    run_in_zsh '_gwt_yolo_command claude'
    assert_success
    assert_output "claude_yolo"
    refute_output --partial "claude-yolo"
}

@test "zsh: _gwt_yolo_command codex returns the bypass-flagged command" {
    run_in_zsh '_gwt_yolo_command codex'
    assert_success
    assert_output "codex --dangerously-bypass-approvals-and-sandbox"
}

@test "zsh: _gwt_yolo_command agy returns the skip-permissions command" {
    run_in_zsh '_gwt_yolo_command agy'
    assert_success
    assert_output "agy --dangerously-skip-permissions"
}

@test "zsh: _gwt_yolo_command opencode returns the bare command" {
    run_in_zsh '_gwt_yolo_command opencode'
    assert_success
    assert_output "opencode"
}

@test "zsh: _gwt_yolo_command rejects unknown agent" {
    run_in_zsh '_gwt_yolo_command notarealagent'
    assert_failure
}

@test "zsh: _gwt_yolo_command --list lists supported agents (SSOT)" {
    run_in_zsh '_gwt_yolo_command --list'
    assert_success
    assert_output "claude, codex, agy, opencode"
}

# ---------------------------------------------------------------------------
# Issue #295: gwt spawn --user <account> wires multi-account dispatch.
# Phase 1 (PR #292) introduced `claude_yolo --user <account>`. Phase 2 here
# threads --user through gwt spawn's --launch path so worktree
# creation can pick a non-default account in one shot.
# ---------------------------------------------------------------------------

@test "bash: spawn --help mentions --user flag" {
    run_in_bash 'git_worktree_spawn --help'
    assert_success
    assert_output --partial "--user"
    assert_output --partial "Claude account"
}

@test "zsh: spawn --help mentions --user flag" {
    run_in_zsh 'git_worktree_spawn --help'
    assert_success
    assert_output --partial "--user"
}

@test "bash: _gwt_yolo_command claude with account appends --user" {
    # The launch dispatcher SSOT must thread account through, otherwise the
    # --launch path silently falls back to the default account.
    run_in_bash '_gwt_yolo_command claude work'
    assert_success
    assert_output "claude_yolo --user work"
}

@test "bash: _gwt_yolo_command claude with empty account stays unchanged" {
    # Regression guard: the no-account path (current default) must not
    # accidentally append a stray --user token.
    run_in_bash '_gwt_yolo_command claude ""'
    assert_success
    assert_output "claude_yolo"
}

@test "zsh: _gwt_yolo_command claude with account appends --user" {
    run_in_zsh '_gwt_yolo_command claude work'
    assert_success
    assert_output "claude_yolo --user work"
}

@test "bash: _gwt_yolo_command non-claude agents ignore account" {
    # Multi-account is claude-only — codex/agy/opencode have no --user
    # support, so any value passed in 2nd position must be a no-op for them.
    run_in_bash '_gwt_yolo_command codex work'
    assert_success
    assert_output "codex --dangerously-bypass-approvals-and-sandbox"
}

@test "bash: spawn rejects --user without --launch" {
    run_in_bash "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --wt-name issue-xyz --user work 2>&1
    "
    assert_failure
    assert_output --partial "--user requires --launch"
}

@test "bash: spawn rejects --user with non-claude agent (--launch)" {
    run_in_bash "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --wt-name issue-xyz --launch --ai codex --user work 2>&1
    "
    assert_failure
    assert_output --partial "--user is only supported with --ai claude"
}

@test "bash: spawn rejects unknown account with helpful list" {
    # Reuses _claude_resolve_account's error message so the user sees the
    # same "Available: ..." hint as `claude_yolo --user xyz` would print.
    run_in_bash "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --wt-name issue-xyz --launch --user nonexistent-account 2>&1
    "
    assert_failure
    assert_output --partial "Unknown account: nonexistent-account"
    assert_output --partial "Available:"
}

@test "zsh: spawn rejects unknown account with helpful list" {
    run_in_zsh "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --wt-name issue-xyz --launch --user nonexistent-account 2>&1
    "
    assert_failure
    assert_output --partial "Unknown account: nonexistent-account"
}

@test "zsh: spawn rejects --user with non-claude agent" {
    run_in_zsh "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --wt-name issue-xyz --launch --ai codex --user work 2>&1
    "
    assert_failure
    assert_output --partial "--user is only supported with --ai claude"
}

# ---------------------------------------------------------------------------
# Issue #640: --bg flag passes through to `claude --bg "<task>"`. Worktree
# is created then the agent's yolo command is dispatched in background
# mode so Agent View (`claude-yolo agents`) can see the session.
# ---------------------------------------------------------------------------

@test "bash: spawn --help mentions --bg flag" {
    run_in_bash 'git_worktree_spawn --help'
    assert_success
    assert_output --partial "--bg"
    assert_output --partial "Agent View"
}

@test "zsh: spawn --help mentions --bg flag" {
    run_in_zsh 'git_worktree_spawn --help'
    assert_success
    assert_output --partial "--bg"
}

@test "bash: spawn rejects --bg without --launch" {
    # --bg only makes sense when something is being dispatched. Without
    # --launch the worktree is created but nothing runs, so flag
    # the typo loudly.
    run_in_bash "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --wt-name issue-xyz --bg 2>&1
    "
    assert_failure
    assert_output --partial "--bg requires --launch"
}

@test "bash: spawn rejects --bg with --ai codex" {
    # Multi-agent guard: only claude has Agent View / --bg today.
    run_in_bash "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --wt-name issue-xyz --launch --ai codex --bg 2>&1
    "
    assert_failure
    assert_output --partial "--bg is only supported with --ai claude"
}

@test "zsh: spawn rejects --bg without --launch" {
    run_in_zsh "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --wt-name issue-xyz --bg 2>&1
    "
    assert_failure
    assert_output --partial "--bg requires --launch"
}

@test "bash: spawn --launch --bg dispatches claude_yolo --bg with empty task" {
    # End-to-end check via a fake claude_yolo shim. When --bg is given with
    # no task arg, the wrapper passes an empty string and lets claude itself
    # complain if needed. The marker uses '|' between args so word-splitting
    # cannot collapse `--bg` + empty string into a single token.
    run_in_bash "
        cd '$FAKE_REPO' || exit 1
        MARKER='$TEST_TEMP_HOME/spawn-bg-marker'
        export MARKER
        # Shadow claude_yolo with a recorder. _gwt_yolo_command returns the
        # literal 'claude_yolo', so once we redefine the function, eval'd
        # launch_cmd will dispatch into the recorder.
        claude_yolo() {
            local _cy_recorded=''
            for _a in \"\$@\"; do _cy_recorded=\"\${_cy_recorded}|\$_a\"; done
            printf '%s\n' \"\$_cy_recorded\" > \"\$MARKER\"
        }
        git_worktree_spawn --wt-name issue-bgempty --launch --bg >/dev/null 2>&1
        cat \"\$MARKER\"
    "
    assert_success
    # 2 args: '--bg' and '' (empty). Pipe delimiter preserves the empty arg.
    assert_output "|--bg|"
}

@test "bash: spawn --launch --bg --prompt passes the joined prompt through (#650)" {
    run_in_bash "
        cd '$FAKE_REPO' || exit 1
        MARKER='$TEST_TEMP_HOME/spawn-bg-task-marker'
        export MARKER
        claude_yolo() {
            local _cy_recorded=''
            for _a in \"\$@\"; do _cy_recorded=\"\${_cy_recorded}|\$_a\"; done
            printf '%s\n' \"\$_cy_recorded\" > \"\$MARKER\"
        }
        git_worktree_spawn --launch --bg --wt-name issue-bgtask --prompt fix login flow >/dev/null 2>&1
        cat \"\$MARKER\"
    "
    assert_success
    # --prompt joins remaining tokens with single spaces — survives eval as
    # a single argv element to claude_yolo.
    assert_output "|--bg|fix login flow"
}

@test "bash: spawn --launch --user work --bg threads account through" {
    # AC-6 path: --user work + --bg → claude_yolo --user work --bg ''.
    # Stand up the work account dir so _claude_resolve_account succeeds.
    run_in_bash "
        mkdir -p '$HOME/.claude-work' '$HOME/.claude-personal'
        # Space-separated whitelist (see claude.sh _claude_resolve_account).
        export CLAUDE_ENABLED_ACCOUNTS='personal work'
        cd '$FAKE_REPO' || exit 1
        MARKER='$TEST_TEMP_HOME/spawn-bg-user-marker'
        export MARKER
        claude_yolo() {
            local _cy_recorded=''
            for _a in \"\$@\"; do _cy_recorded=\"\${_cy_recorded}|\$_a\"; done
            printf '%s\n' \"\$_cy_recorded\" > \"\$MARKER\"
        }
        git_worktree_spawn --wt-name issue-bgwork --launch --user work --bg >/dev/null 2>&1
        cat \"\$MARKER\"
    "
    assert_success
    # 4 args: '--user', 'work', '--bg', ''
    assert_output "|--user|work|--bg|"
}

@test "bash: spawn without --bg still dispatches plain claude_yolo" {
    # Regression guard: default --launch path must NOT silently grow --bg.
    run_in_bash "
        cd '$FAKE_REPO' || exit 1
        MARKER='$TEST_TEMP_HOME/spawn-no-bg-marker'
        export MARKER
        claude_yolo() {
            local _cy_recorded=''
            for _a in \"\$@\"; do _cy_recorded=\"\${_cy_recorded}|\$_a\"; done
            printf '%s\n' \"[\$_cy_recorded]\" > \"\$MARKER\"
        }
        git_worktree_spawn --wt-name issue-nobg --launch >/dev/null 2>&1
        cat \"\$MARKER\"
    "
    assert_success
    # Empty arg list — claude_yolo invoked with zero extra args.
    assert_output "[]"
}

# ---------------------------------------------------------------------------
# Issue #650: option-only grammar — --wt-name (required), --prompt (trailing),
# hard-break removal of positional <name>, --task, and --bg's optional task.
# Each test maps to one AC in the issue body.
# ---------------------------------------------------------------------------

@test "bash: AC-1 spawn --launch --wt-name issue-11 succeeds (option-only call)" {
    # End-to-end smoke that the new grammar is recognized at all.
    run_in_bash "
        cd '$FAKE_REPO' || exit 1
        MARKER='$TEST_TEMP_HOME/spawn-ac1-marker'
        export MARKER
        claude_yolo() { printf 'called\n' > \"\$MARKER\"; }
        git_worktree_spawn --launch --wt-name issue-11 >/dev/null 2>&1
        cat \"\$MARKER\"
    "
    assert_success
    assert_output --partial "called"
}

@test "bash: AC-2 spawn --launch --user --prompt joins trailing tokens (#650)" {
    # AC-2 + AC-9 path together: --prompt joins all remaining tokens with
    # single spaces, threads through --user, and lands on claude_yolo as a
    # single argv element.
    run_in_bash "
        mkdir -p '$HOME/.claude-work1'
        export CLAUDE_ENABLED_ACCOUNTS='personal work1'
        cd '$FAKE_REPO' || exit 1
        MARKER='$TEST_TEMP_HOME/spawn-ac2-marker'
        export MARKER
        claude_yolo() {
            local _cy_recorded=''
            for _a in \"\$@\"; do _cy_recorded=\"\${_cy_recorded}|\$_a\"; done
            printf '%s\n' \"\$_cy_recorded\" > \"\$MARKER\"
        }
        git_worktree_spawn --launch --ai claude --user work1 --wt-name issue-717 \
            --prompt 이슈 717 내용 읽고 요약해. >/dev/null 2>&1
        cat \"\$MARKER\"
    "
    assert_success
    assert_output "|--user|work1|이슈 717 내용 읽고 요약해."
}

@test "bash: AC-3 spawn --launch --bg without --prompt sends empty payload" {
    run_in_bash "
        cd '$FAKE_REPO' || exit 1
        MARKER='$TEST_TEMP_HOME/spawn-ac3-marker'
        export MARKER
        claude_yolo() {
            local _cy_recorded=''
            for _a in \"\$@\"; do _cy_recorded=\"\${_cy_recorded}|\$_a\"; done
            printf '%s\n' \"\$_cy_recorded\" > \"\$MARKER\"
        }
        git_worktree_spawn --launch --bg --wt-name issue-718 >/dev/null 2>&1
        cat \"\$MARKER\"
    "
    assert_success
    assert_output "|--bg|"
}

@test "bash: AC-4 spawn --launch --bg --prompt threads multi-token prompt to --bg" {
    run_in_bash "
        cd '$FAKE_REPO' || exit 1
        MARKER='$TEST_TEMP_HOME/spawn-ac4-marker'
        export MARKER
        claude_yolo() {
            local _cy_recorded=''
            for _a in \"\$@\"; do _cy_recorded=\"\${_cy_recorded}|\$_a\"; done
            printf '%s\n' \"\$_cy_recorded\" > \"\$MARKER\"
        }
        git_worktree_spawn --launch --bg --ai claude --wt-name issue-718 \
            --prompt 오늘의 날씨 검색해 >/dev/null 2>&1
        cat \"\$MARKER\"
    "
    assert_success
    assert_output "|--bg|오늘의 날씨 검색해"
}

@test "bash: AC-6 hard-break — positional <name> errors with --wt-name fix-it" {
    run_in_bash "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn issue-11 --launch 2>&1
    "
    assert_failure
    assert_output --partial "Positional <name> is no longer supported."
    # The name in the fix-it hint is single-quoted (PR #652 review:
    # copy-paste safe with paths/names that contain spaces).
    assert_output --partial "--wt-name 'issue-11'"
    assert_output --partial "--launch"
}

@test "bash: AC-7 hard-break — --task errors with --prompt fix-it" {
    run_in_bash "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --wt-name foo --task auth 2>&1
    "
    assert_failure
    assert_output --partial "--task flag has been removed"
    assert_output --partial "--prompt"
}

@test "bash: AC-8 missing --wt-name errors cleanly" {
    run_in_bash "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --launch 2>&1
    "
    assert_failure
    assert_output --partial "<name> is required"
    assert_output --partial "--wt-name"
}

@test "bash: AC-10 token after --prompt that looks like a flag triggers warning" {
    # `--launch` after `--prompt` is absorbed into prompt text. The warning
    # is emitted ONCE on stderr; the spawn still succeeds.
    run_in_bash "
        cd '$FAKE_REPO' || exit 1
        MARKER='$TEST_TEMP_HOME/spawn-ac10-marker'
        export MARKER
        claude_yolo() {
            local _cy_recorded=''
            for _a in \"\$@\"; do _cy_recorded=\"\${_cy_recorded}|\$_a\"; done
            printf '%s\n' \"\$_cy_recorded\" > \"\$MARKER\"
        }
        # Provide --launch BEFORE --prompt so dispatch happens; the
        # second --launch is the one that should be absorbed.
        git_worktree_spawn --launch --wt-name issue-ac10 \
            --prompt do thing --launch then more 2>&1
        cat \"\$MARKER\"
    "
    assert_success
    assert_output --partial "consumed as prompt text"
    assert_output --partial "|do thing --launch then more"
}

@test "bash: AC-11 --bg consumes no positional task — bare token errors as positional" {
    # --bg is a pure boolean now; the next non-flag token (foo) hits the
    # AC-6 positional guard rather than being silently swallowed.
    run_in_bash "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --launch --bg foo --wt-name issue-bg11 2>&1
    "
    assert_failure
    assert_output --partial "Positional <name> is no longer supported."
}

@test "zsh: AC-6 hard-break — positional <name> errors under zsh" {
    run_in_zsh "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn issue-11 --launch 2>&1
    "
    assert_failure
    assert_output --partial "Positional <name> is no longer supported."
}

@test "zsh: AC-7 hard-break — --task errors under zsh" {
    run_in_zsh "
        cd '${DOTFILES_ROOT}' || exit 1
        git_worktree_spawn --wt-name foo --task auth 2>&1
    "
    assert_failure
    assert_output --partial "--task flag has been removed"
}

@test "bash: spawn --help mentions --wt-name and --prompt (#650)" {
    run_in_bash 'git_worktree_spawn --help'
    assert_success
    assert_output --partial "--wt-name"
    assert_output --partial "--prompt"
    assert_output --partial "Removed (#650)"
}

@test "bash: spawn --launch --prompt without --bg passes prompt as TUI first message" {
    # Behavior matrix: --prompt without --bg → claude_yolo 'X Y' (no --bg).
    run_in_bash "
        cd '$FAKE_REPO' || exit 1
        MARKER='$TEST_TEMP_HOME/spawn-prompt-only-marker'
        export MARKER
        claude_yolo() {
            local _cy_recorded=''
            for _a in \"\$@\"; do _cy_recorded=\"\${_cy_recorded}|\$_a\"; done
            printf '%s\n' \"\$_cy_recorded\" > \"\$MARKER\"
        }
        git_worktree_spawn --launch --wt-name issue-tui --prompt hello world >/dev/null 2>&1
        cat \"\$MARKER\"
    "
    assert_success
    # Single positional arg, no --bg.
    assert_output "|hello world"
}

# ---------------------------------------------------------------------------
# Standalone sourcing (#2156): gwt is split across git_worktree.sh,
# git_worktree_spawn.sh, gwt_help.sh and lib/agent_launch.sh. A consumer that
# sources the gwt files without the loader (a cron or skill script; the issue
# watcher used to, via its since-removed _iw_gwt) must still get spawn, help
# and the AI launcher.
# ---------------------------------------------------------------------------

_source_gwt_standalone() {
    printf '%s' "
        . '${DOTFILES_ROOT}/shell-common/tools/ux_lib/ux_lib.sh'
        DOTFILES_FORCE_INIT=1; export DOTFILES_FORCE_INIT
        for f in git_worktree git_worktree_spawn gwt_help; do
            . '${DOTFILES_ROOT}/shell-common/functions/'\$f.sh || exit 1
        done
    "
}

@test "standalone: the three gwt files run spawn and gwt -h without the loader" {
    run bash --noprofile --norc -c "
        export SHELL_COMMON='${DOTFILES_ROOT}/shell-common'
        $(_source_gwt_standalone)
        cd '$FAKE_REPO' || exit 1
        gwt spawn --wt-name standalone 2>&1 || exit 1
        gwt -h 2>&1
        declare -f _agent_launch_cmd >/dev/null && echo LIB_OK
    "
    assert_success
    assert_output --partial "Worktree spawned"
    assert_output --partial "Usage: gwt-help"
    assert_output --partial "LIB_OK"
}

@test "standalone: agent_launch.sh resolves from DOTFILES_ROOT when SHELL_COMMON is unset" {
    run bash --noprofile --norc -c "
        unset SHELL_COMMON
        export DOTFILES_ROOT='${DOTFILES_ROOT}'
        $(_source_gwt_standalone)
        declare -f _agent_launch_cmd >/dev/null && echo LIB_OK
    "
    assert_success
    assert_output --partial "LIB_OK"
}

# ---------------------------------------------------------------------------
# Issue #2641: a non-interactive shell that sources only the gwt files has no
# claude_yolo / _claude_resolve_account; the claude launch path loads them.
# ---------------------------------------------------------------------------

_setup_fake_claude() {
    mkdir -p "$TEST_TEMP_HOME/bin" "$HOME/.claude-work" "$HOME/.claude-personal"
    cat >"$TEST_TEMP_HOME/bin/claude" <<'EOF'
#!/bin/sh
echo "FAKE_CLAUDE dir=$CLAUDE_CONFIG_DIR args=$*"
EOF
    chmod +x "$TEST_TEMP_HOME/bin/claude"
}

# _run_gwt_standalone <bash|zsh> <commands> — no loader, no inherited accounts,
# and no DOTFILES_FORCE_INIT left over once the gwt files are sourced.
_run_gwt_standalone() {
    local sh_cmd="bash --noprofile --norc"
    [ "$1" = zsh ] && sh_cmd="zsh -f"
    run $sh_cmd -c "
        export SHELL_COMMON='${DOTFILES_ROOT}/shell-common'
        export PATH='${TEST_TEMP_HOME}/bin':\"\$PATH\"
        unset CLAUDE_ENABLED_ACCOUNTS CLAUDE_DEFAULT_ACCOUNT
        $(_source_gwt_standalone)
        unset DOTFILES_FORCE_INIT
        cd '$FAKE_REPO' || exit 1
        $2
    "
}

@test "standalone: spawn --launch --user loads the claude helpers (bash, zsh) (#2641)" {
    _setup_fake_claude
    local sh
    for sh in bash zsh; do
        _run_gwt_standalone "$sh" "gwt spawn --launch --ai claude --user work --wt-name $sh 2>&1"
        assert_success
        refute_output --partial "Unknown account"
        assert_output --partial "FAKE_CLAUDE dir=$HOME/.claude-work args=--dangerously-skip-permissions"
    done
}

@test "standalone: spawn --launch without --user finds claude_yolo (#2641)" {
    _setup_fake_claude
    _run_gwt_standalone bash "gwt spawn --launch --wt-name nouser 2>&1"
    assert_success
    assert_output --partial "FAKE_CLAUDE dir=$HOME/.claude-personal"
}

@test "standalone: unknown account still lists the valid ones (#2641)" {
    _run_gwt_standalone bash "gwt spawn --launch --user nope --wt-name x 2>&1"
    assert_failure
    assert_output --partial "Unknown account: nope"
    assert_output --partial "Available: personal work work1"
}

@test "standalone: unloadable claude helpers fail before the worktree exists (#2641)" {
    _run_gwt_standalone bash "SHELL_COMMON=/nonexistent; gwt spawn --launch --wt-name noload 2>&1"
    assert_failure
    assert_output --partial "Cannot load the claude launch helpers"
    [ ! -d "${FAKE_REPO}-noload-1" ]
}

@test "standalone: a caller's CLAUDE_DEFAULT_ACCOUNT survives the lazy load (bash, zsh) (#2641)" {
    _setup_fake_claude
    local sh
    for sh in bash zsh; do
        _run_gwt_standalone "$sh" "export CLAUDE_DEFAULT_ACCOUNT=work; gwt spawn --launch --wt-name keep-$sh 2>&1"
        assert_success
        assert_output --partial "FAKE_CLAUDE dir=$HOME/.claude-work"
    done
}

@test "standalone: an inherited CLAUDE_ENABLED_ACCOUNTS skips env/claude.sh (#2641)" {
    _setup_fake_claude
    _run_gwt_standalone bash "export CLAUDE_ENABLED_ACCOUNTS=work CLAUDE_DOC_GENERATOR=keep
        gwt spawn --launch --user work --wt-name inherit 2>&1; echo DOC=\$CLAUDE_DOC_GENERATOR"
    assert_success
    assert_output --partial "FAKE_CLAUDE dir=$HOME/.claude-work"
    assert_output --partial "DOC=keep"
}

@test "standalone: internal (single-account) mode launches with ~/.claude (#2641)" {
    _setup_fake_claude
    mkdir -p "$HOME/.claude"
    printf 'internal\n' >"$HOME/.dotfiles-setup-mode"
    _run_gwt_standalone bash "gwt spawn --launch --wt-name single 2>&1"
    assert_success
    assert_output --partial "FAKE_CLAUDE dir=$HOME/.claude args="
}

@test "standalone: --launch with no yolo command fails before the worktree exists" {
    _run_gwt_standalone bash "gwt spawn --launch --ai cursor --wt-name noyolo 2>&1"
    assert_failure
    assert_output --partial "No --launch yolo command for agent: cursor"
    [ ! -d "${FAKE_REPO}-noyolo-1" ]
}
