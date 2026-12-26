#!/usr/bin/env bats
# tests/bats/functions/ai_cli_run.bats
# Issue #2575: the lane registry (lib/ai_cli_registry.sh), the claude binary
# resolver, and the argv contract of the claude-onprem / opencode /
# opencode-onprem / omp lanes of _ai_cli_run. Stub CLIs record argv, cwd and
# stdin; PATH is narrowed so a real CLI on the host never answers.
load '../test_helper'

setup() {
    setup_isolated_home
    ux_error() { printf '%s\n' "$1" >&2; }
    # shellcheck disable=SC1090
    source "${_BATS_REAL_SHELL_COMMON:?}/lib/ai_cli_run.sh"
    STUB="$TEST_TEMP_HOME/bin"
    export REC="$TEST_TEMP_HOME/rec"
    mkdir -p "$STUB" "$REC"
    export PATH="$STUB:/usr/bin:/bin"
    PROMPT="$TEST_TEMP_HOME/prompt.md"
    printf 'review this diff\n' >"$PROMPT"
    WD="$TEST_TEMP_HOME/wd"
    mkdir -p "$WD"
    WD_REAL=$(cd -P "$WD" && pwd)
    unset DOTFILES_CLAUDE_CLI DOTFILES_OPENCODE_REVIEW_MODEL DOTFILES_OPENCODE_ONPREM_REVIEW_MODEL DOTFILES_OMP_REVIEW_MODEL
}

teardown() {
    teardown_isolated_home
}

# _stub <name> — a CLI that records argv (one per line), cwd, stdin and the
# --file path it got (plus whether that file existed while it ran).
_stub() {
    cat >"$STUB/$1" <<'EOF'
#!/bin/sh
n=${0##*/}
[ "$n $*" = "omp --version" ] && { echo "${STUB_OMP_VERSION-omp/19.8.14}"; exit 0; }
: >"$REC/$n.args"
for a in "$@"; do printf '%s\n' "$a" >>"$REC/$n.args"; done
pwd -P >"$REC/$n.cwd"
prev=""
for a in "$@"; do
    if [ "$prev" = "--file" ]; then
        printf '%s\n' "$a" >"$REC/$n.file"
        [ -f "$a" ] && cp "$a" "$REC/$n.filecopy"
    fi
    prev="$a"
done
case "$n" in opencode* | omp) : >"$REC/$n.stdin" ;; *) cat >"$REC/$n.stdin" ;; esac
echo "판정: LGTM"
EOF
    chmod +x "$STUB/$1"
}

# ── registry ──────────────────────────────────────────────────────────

@test "registry: every lane name is known, joined with the caller's separator" {
    run _ai_cli_names
    assert_output "codex agy claude claude-onprem opencode opencode-onprem hermes omp"
    run _ai_cli_names ', '
    assert_output "codex, agy, claude, claude-onprem, opencode, opencode-onprem, hermes, omp"
    for n in $(_ai_cli_names); do
        _ai_cli_is_known "$n"
    done
}

@test "registry: unknown, empty and multi-word values are rejected" {
    run _ai_cli_is_known nope
    assert_failure
    run _ai_cli_is_known ""
    assert_failure
    run _ai_cli_is_known "codex agy"
    assert_failure
}

@test "registry: no tracked *.sh outside the registry hard-codes the AI allow-list" {
    offenders="$(git -C "$_BATS_REAL_DOTFILES_ROOT" ls-files '*.sh' |
        while IFS= read -r f; do
            grep -lE 'codex ?[|,] ?agy ?[|,] ?claude|codex agy claude' "$_BATS_REAL_DOTFILES_ROOT/$f" 2>/dev/null
        done | grep -v 'shell-common/lib/ai_cli_registry\.sh' || true)"
    [ -z "$offenders" ] || {
        echo "second copy of the AI allow-list in: $offenders" >&2
        return 1
    }
    grep -q '_ai_cli_is_known' "$_BATS_REAL_DOTFILES_ROOT/shell-common/lib/ai_cli_registry.sh"
}

@test "_ai_cli_require: unknown value is rc 2 and lists the registry" {
    run _ai_cli_require nope
    assert_failure 2
    assert_output "Unknown --ai value: 'nope' (allowed: $(_ai_cli_names ', '))"
}

@test "_ai_cli_require: an uninstalled lane is rc 1 'not found in PATH'" {
    for n in claude-onprem opencode-onprem omp; do
        run _ai_cli_require "$n"
        assert_failure 1
        assert_output "Required CLI '$n' not found in PATH"
    done
}

@test "_ai_cli_require: installed new lanes pass" {
    for n in claude-onprem opencode-onprem omp; do
        _stub "$n"
        run _ai_cli_require "$n"
        assert_success
    done
}

# ── claude binary resolver ────────────────────────────────────────────

@test "resolver: DOTFILES_CLAUDE_CLI > claude-aws on PATH > claude" {
    run _ai_cli_claude_bin
    assert_output "claude"
    _stub claude-aws
    run _ai_cli_claude_bin
    assert_output "claude-aws"
    DOTFILES_CLAUDE_CLI=my-claude run _ai_cli_claude_bin
    assert_output "my-claude"
    DOTFILES_CLAUDE_CLI="" run _ai_cli_claude_bin
    assert_output "claude-aws"
}

@test "resolver: a claude-aws shell function does not count (command/timeout need a file)" {
    claude-aws() { :; }
    run _ai_cli_claude_bin
    assert_output "claude"
}

@test "_ai_cli_opencode_model refuses a name other than the known settings" {
    run _ai_cli_opencode_model PATH
    assert_failure 1
    assert_output ""
}

@test "_ai_cli_require claude checks the resolved binary" {
    run _ai_cli_require claude
    assert_failure 1
    assert_output "Required CLI 'claude' not found in PATH"
    _stub claude-aws
    run _ai_cli_require claude
    assert_success
    DOTFILES_CLAUDE_CLI=my-claude run _ai_cli_require claude
    assert_failure 1
    assert_output "Required CLI 'my-claude' not found in PATH"
}

@test "claude lane runs the resolved binary, read-only args, no skip-permissions" {
    _stub claude
    _stub claude-aws
    run _ai_cli_run claude "$PROMPT" "" "" "$WD"
    assert_success
    [ ! -e "$REC/claude.args" ]
    assert_equal "$(cat "$REC/claude-aws.args")" "$(printf '%s\n' -p --disallowedTools Bash,Edit,Write,NotebookEdit,WebFetch,WebSearch)"
    assert_equal "$(cat "$REC/claude-aws.cwd")" "$WD_REAL"
    assert_equal "$(cat "$REC/claude-aws.stdin")" "review this diff"
    _stub my-claude
    DOTFILES_CLAUDE_CLI=my-claude run _ai_cli_run claude "$PROMPT"
    assert_success
    assert_equal "$(cat "$REC/my-claude.args")" "-p"
}

# ── claude-onprem ─────────────────────────────────────────────────────

@test "claude-onprem: -p with the prompt on stdin; read-only args with a workdir" {
    _stub claude-onprem
    run _ai_cli_run claude-onprem "$PROMPT"
    assert_success
    assert_output --partial "판정: LGTM"
    assert_equal "$(cat "$REC/claude-onprem.args")" "-p"
    assert_equal "$(cat "$REC/claude-onprem.stdin")" "review this diff"
    run _ai_cli_run claude-onprem "$PROMPT" "" "" "$WD"
    assert_success
    assert_equal "$(cat "$REC/claude-onprem.args")" "$(printf '%s\n' -p --disallowedTools Bash,Edit,Write,NotebookEdit,WebFetch,WebSearch)"
    assert_equal "$(cat "$REC/claude-onprem.cwd")" "$WD_REAL"
}

# ── opencode / opencode-onprem (defect 1: no --dir) ──────────────────

@test "opencode: no --dir; cwd is the dir holding the --file copy (both lanes)" {
    export DOTFILES_OPENCODE_REVIEW_MODEL=corp/m1 DOTFILES_OPENCODE_ONPREM_REVIEW_MODEL=corp/m2
    for n in opencode opencode-onprem; do
        _stub "$n"
        run _ai_cli_run "$n" "$PROMPT"
        assert_success
        ! grep -qxF -- "--dir" "$REC/$n.args" || false
        assert_equal "$(sed -n 1p "$REC/$n.args")" "run"
        f=$(cat "$REC/$n.file")
        assert_equal "$(cat "$REC/$n.cwd")" "$(cd -P "$(dirname "$f")" 2>/dev/null && pwd || dirname "$f")"
        assert_equal "$(cat "$REC/$n.filecopy")" "review this diff"
        [ ! -e "$f" ]
    done
    grep -qxF corp/m1 "$REC/opencode.args"
    grep -qxF corp/m2 "$REC/opencode-onprem.args"
}

@test "opencode-onprem: workdir is the cwd, prompt copy lives inside and is removed" {
    export DOTFILES_OPENCODE_ONPREM_REVIEW_MODEL=corp/m2
    _stub opencode-onprem
    run _ai_cli_run opencode-onprem "$PROMPT" "" "" "$WD" "instruction here"
    assert_success
    ! grep -qxF -- "--dir" "$REC/opencode-onprem.args" || false
    grep -qxF "instruction here" "$REC/opencode-onprem.args"
    assert_equal "$(cat "$REC/opencode-onprem.cwd")" "$WD_REAL"
    case "$(cat "$REC/opencode-onprem.file")" in "$WD_REAL"/.ai-cli-prompt.*) ;; *) false ;; esac
    [ ! -e "$(cat "$REC/opencode-onprem.file")" ]
}

@test "opencode-onprem: model falls back to internal.local.sh; unset skips with [WARN]" {
    _stub opencode-onprem
    mkdir -p "$TEST_TEMP_HOME/sc/env"
    SHELL_COMMON="$TEST_TEMP_HOME/sc" run _ai_cli_run opencode-onprem "$PROMPT"
    assert_failure 1
    assert_output --partial "[WARN] --ai opencode-onprem skipped: DOTFILES_OPENCODE_ONPREM_REVIEW_MODEL is not set"
    [ ! -e "$REC/opencode-onprem.args" ]
    printf 'export DOTFILES_OPENCODE_ONPREM_REVIEW_MODEL="corp/parsed"\n' >"$TEST_TEMP_HOME/sc/env/internal.local.sh"
    SHELL_COMMON="$TEST_TEMP_HOME/sc" run _ai_cli_run opencode-onprem "$PROMPT"
    assert_success
    grep -qxF corp/parsed "$REC/opencode-onprem.args"
}

# ── omp ───────────────────────────────────────────────────────────────

@test "omp: --no-tools with and without a workdir, cwd is a private temp dir" {
    _stub omp
    run _ai_cli_run omp "$PROMPT" "" "" "$WD"
    assert_success
    assert_output --partial "판정: LGTM"
    assert_equal "$(cat "$REC/omp.args")" "$(printf '%s\n' -p --no-session --no-tools "@$PROMPT")"
    case "$(cat "$REC/omp.cwd")" in */ai-cli-omp.*) ;; *) false ;; esac
    [ ! -e "$(cat "$REC/omp.cwd")" ]
    DOTFILES_OMP_REVIEW_MODEL=corp/m3 run _ai_cli_run omp "$PROMPT"
    assert_success
    assert_equal "$(cat "$REC/omp.args")" "$(printf '%s\n' -p --no-session --no-tools --model corp/m3 "@$PROMPT")"
}

@test "omp: a version below 19.2 or an unreadable one skips without running" {
    _stub omp
    for v in omp/19.1.1 omp/18.9.0 garbage "" $'update available 20.0.0\nomp/19.1.1'; do
        STUB_OMP_VERSION="$v" run _ai_cli_run omp "$PROMPT"
        assert_failure 1
        assert_output --partial "omp 19.2 or newer is required"
        [ ! -e "$REC/omp.args" ]
    done
    for v in omp/19.2.0 omp/19.10.3 "omp v20.0.0"; do
        STUB_OMP_VERSION="$v" run _ai_cli_run omp "$PROMPT"
        assert_success
    done
}

@test "omp: a prompt over the 5 MiB @file limit skips without running" {
    _stub omp
    head -c 5242881 /dev/zero >"$PROMPT"
    run _ai_cli_run omp "$PROMPT"
    assert_failure 1
    assert_output --partial "5 MiB @file limit"
    [ ! -e "$REC/omp.args" ]
}

# ── read-only stance with a workdir (#2591) ──────────────────────────

@test "agy: --mode plan only with a workdir" {
    command -v jq >/dev/null 2>&1 || skip "jq not installed"
    cat >"$STUB/agy" <<'EOF'
#!/bin/sh
: >"$REC/agy.args"
for a in "$@"; do printf '%s\n' "$a" >>"$REC/agy.args"; done
cat >/dev/null
printf '%s\n' '{"event":"result","result":{"status":"SUCCESS","response":"판정: LGTM"}}'
EOF
    chmod +x "$STUB/agy"
    run _ai_cli_run agy "$PROMPT" "" "" "$WD"
    assert_success
    assert_output --partial "판정: LGTM"
    assert_equal "$(sed -n '1,2p' "$REC/agy.args")" "$(printf '%s\n' --mode plan)"
    run _ai_cli_run agy "$PROMPT"
    assert_success
    ! grep -qxF -- "--mode" "$REC/agy.args" || false
    # agy_run.sh is interactive-guarded: it must load without FORCE_INIT too.
    unset DOTFILES_FORCE_INIT
    run _ai_cli_run agy "$PROMPT"
    assert_success
}

@test "hermes: -t todo (no file/terminal/web toolsets) only with a workdir" {
    _stub hermes
    run _ai_cli_run hermes "$PROMPT" "" "" "$WD"
    assert_success
    assert_equal "$(cat "$REC/hermes.args")" "$(printf '%s\n' -t todo -z 'review this diff')"
    assert_equal "$(cat "$REC/hermes.cwd")" "$WD_REAL"
    run _ai_cli_run hermes "$PROMPT"
    assert_success
    assert_equal "$(cat "$REC/hermes.args")" "$(printf '%s\n' -z 'review this diff')"
}

@test "--agent plan: opencode only with a workdir, opencode-onprem always" {
    export DOTFILES_OPENCODE_REVIEW_MODEL=corp/m1 DOTFILES_OPENCODE_ONPREM_REVIEW_MODEL=corp/m2
    for n in opencode opencode-onprem; do
        _stub "$n"
        run _ai_cli_run "$n" "$PROMPT" "" "" "$WD"
        assert_success
        assert_equal "$(grep -xF -A1 -- --agent "$REC/$n.args" | sed -n 2p)" "plan"
        run _ai_cli_run "$n" "$PROMPT"
        assert_success
    done
    ! grep -qxF -- "--agent" "$REC/opencode.args" || false
    grep -qxF -- "--agent" "$REC/opencode-onprem.args"
}

@test "_ai_cli_reads_workdir: hermes (-t todo) and omp (--no-tools) have no file tools" {
    for n in $(_ai_cli_names); do
        if [ "$n" = hermes ] || [ "$n" = omp ]; then
            ! _ai_cli_reads_workdir "$n" || false
        else
            _ai_cli_reads_workdir "$n"
        fi
    done
}

# ── timeout wrapping ─────────────────────────────────────────────────

@test "new lanes are bounded by the slow-CLI timeout (rc 124)" {
    export DOTFILES_OPENCODE_ONPREM_REVIEW_MODEL=corp/m2
    for n in claude-onprem opencode-onprem omp; do
        printf '#!/bin/sh\n[ "$1" = --version ] && { echo omp/19.8.14; exit; }\nsleep 5\n' >"$STUB/$n"
        chmod +x "$STUB/$n"
        GH_PR_REVIEW_SLOW_CLI_TIMEOUT_SEC=1 run _ai_cli_run "$n" "$PROMPT"
        assert_failure 124
        assert_output --partial "timed out after 1s"
    done
}
