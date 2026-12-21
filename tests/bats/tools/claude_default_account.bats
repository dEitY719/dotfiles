#!/usr/bin/env bats
# tests/bats/tools/claude_default_account.bats
# shell-common/lib/claude_default_account.sh — the one default-account
# resolver (#2576) — and the two places that consume it: aicron run (cron
# jobs) and herdr_pane.sh _hp_resolve_config_dir (pane routing).

load '../test_helper'

LIB="${DOTFILES_ROOT}/shell-common/lib/claude_default_account.sh"
AICRON="${DOTFILES_ROOT}/shell-common/tools/custom/aicron.sh"

setup() {
    setup_isolated_home
    _WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/claude-default-account.XXXXXX")"
    _LOCAL="${_WORK_DIR}/claude.local.sh"
}

teardown() {
    rm -rf "${_WORK_DIR}"
    teardown_isolated_home
}

# _resolve [VAR=VALUE ...] — run the resolver under /bin/sh with the caller's
# account env cleared, so the developer's shell cannot leak into a case.
_resolve() {
    run env -u CLAUDE_DEFAULT_ACCOUNT -u CLAUDE_ACCOUNTS_LOCAL_FILE -u DOTFILES_SETUP_MODE \
        "HOME=${HOME}" "$@" \
        sh -c 'set -u; . "$1"; _claude_default_account "$2"' _ "${LIB}" "${SHELL_COMMON}"
}

@test "resolver: caller env wins over the file and the mode default" {
    echo 'export CLAUDE_DEFAULT_ACCOUNT="work"' >"${_LOCAL}"
    _resolve "CLAUDE_ACCOUNTS_LOCAL_FILE=${_LOCAL}" CLAUDE_DEFAULT_ACCOUNT=work1
    assert_success
    assert_output "work1"
}

@test "resolver: claude.local.sh wins over the mode default" {
    echo 'export CLAUDE_DEFAULT_ACCOUNT="work1"' >"${_LOCAL}"
    _resolve "CLAUDE_ACCOUNTS_LOCAL_FILE=${_LOCAL}" DOTFILES_SETUP_MODE=external
    assert_output "work1"
}

@test "resolver: missing file falls back to the mode default (external -> personal)" {
    _resolve "CLAUDE_ACCOUNTS_LOCAL_FILE=${_WORK_DIR}/absent.sh" DOTFILES_SETUP_MODE=external
    assert_success
    assert_output "personal"
}

@test "resolver: internal mode default is work" {
    _resolve "CLAUDE_ACCOUNTS_LOCAL_FILE=${_WORK_DIR}/absent.sh" DOTFILES_SETUP_MODE=internal
    assert_output "work"
}

@test "resolver: comment lines and non-literal values are ignored, last active line wins" {
    cat >"${_LOCAL}" <<'EOF'
# export CLAUDE_DEFAULT_ACCOUNT=commented
export CLAUDE_DEFAULT_ACCOUNT="work"
  CLAUDE_DEFAULT_ACCOUNT='work1'  # switched for this month
#CLAUDE_DEFAULT_ACCOUNT=also-commented
export CLAUDE_DEFAULT_ACCOUNT="${CLAUDE_DEFAULT_ACCOUNT:-dynamic}"
EOF
    _resolve "CLAUDE_ACCOUNTS_LOCAL_FILE=${_LOCAL}" DOTFILES_SETUP_MODE=external
    assert_output "work1"
}

@test "resolver: the file is parsed, never sourced" {
    printf '%s\n' 'touch "$HOME/sourced"' 'export CLAUDE_DEFAULT_ACCOUNT=work' >"${_LOCAL}"
    _resolve "CLAUDE_ACCOUNTS_LOCAL_FILE=${_LOCAL}"
    assert_output "work"
    [ ! -e "${HOME}/sourced" ]
}

@test "resolver: DOTFILES_SKIP_LOCAL_ENV skips the default store path" {
    mkdir -p "${_WORK_DIR}/sc/env"
    echo 'export CLAUDE_DEFAULT_ACCOUNT=work1' >"${_WORK_DIR}/sc/env/claude.local.sh"
    run env -u CLAUDE_DEFAULT_ACCOUNT -u CLAUDE_ACCOUNTS_LOCAL_FILE DOTFILES_SETUP_MODE=external \
        sh -c '. "$1"; _claude_default_account "$2"; DOTFILES_SKIP_LOCAL_ENV= _claude_default_account "$2"' \
        _ "${LIB}" "${_WORK_DIR}/sc"
    assert_line --index 0 "personal"
    assert_line --index 1 "work1"
}

@test "resolver: a one-off override (--account path) never writes the store" {
    echo 'export CLAUDE_DEFAULT_ACCOUNT="work"' >"${_LOCAL}"
    cp "${_LOCAL}" "${_WORK_DIR}/before"
    _resolve "CLAUDE_ACCOUNTS_LOCAL_FILE=${_LOCAL}" CLAUDE_DEFAULT_ACCOUNT=work1
    assert_output "work1"
    cmp "${_LOCAL}" "${_WORK_DIR}/before"
    _resolve "CLAUDE_ACCOUNTS_LOCAL_FILE=${_LOCAL}"
    assert_output "work"
    # avatar-issue-watcher's --account only exports the variable for its run.
    run grep -nE '>>?[[:space:]]*"?[^"]*(claude\.local\.sh|CLAUDE_ACCOUNTS_LOCAL_FILE)' \
        "${SHELL_COMMON}/tools/custom/avatar_issue_watcher.sh"
    assert_failure
}

@test "resolver: no second copy of the parser or the resolver in tracked shell files" {
    cd "${DOTFILES_ROOT}"
    run bash -c 'git grep --untracked -nE "^[[:space:]]*(_claude_accounts_default_file_value|_claude_default_account)[[:space:]]*\(\)" -- "*.sh" | cut -d: -f1 | sort -u'
    assert_output "shell-common/lib/claude_default_account.sh"
    # Nothing else parses CLAUDE_DEFAULT_ACCOUNT= out of a file.
    run bash -c 'git grep --untracked -nE "(sed|grep|awk).*CLAUDE_DEFAULT_ACCOUNT=" -- "*.sh" | grep -v "^shell-common/lib/claude_default_account.sh:"'
    assert_output ""
    # The pane router no longer carries its own :-personal fallback.
    run grep -n 'CLAUDE_DEFAULT_ACCOUNT:-personal' "${SHELL_COMMON}/tools/custom/lib/herdr_pane.sh"
    assert_failure
}

# --- aicron run injection ---------------------------------------------------

_aicron_fixture() {
    mkdir -p "${_WORK_DIR}/state"
    cat >"${_WORK_DIR}/job.sh" <<'EOF'
#!/bin/sh
printf 'acct=%s\n' "${CLAUDE_DEFAULT_ACCOUNT:-unset}"
EOF
    chmod +x "${_WORK_DIR}/job.sh"
    cat >"${_WORK_DIR}/cron-jobs.json" <<EOF
{ "defaults": { "env": {} },
  "jobs": [
    { "name": "free", "script": "${_WORK_DIR}/job.sh", "schedule": "* * * * *", "args": [], "env": {} },
    { "name": "pinned", "script": "${_WORK_DIR}/job.sh", "schedule": "* * * * *", "args": [],
      "env": { "CLAUDE_DEFAULT_ACCOUNT": "personal" } },
    { "name": "emptypin", "script": "${_WORK_DIR}/job.sh", "schedule": "* * * * *", "args": [],
      "env": { "CLAUDE_DEFAULT_ACCOUNT": "" } }
  ] }
EOF
}

# Bare cron-like env: no CLAUDE_DEFAULT_ACCOUNT, so the stored value decides.
_aicron_run() {
    run env -i HOME="${HOME}" PATH="/usr/local/bin:/usr/bin:/bin" \
        AICRON_MANIFEST="${_WORK_DIR}/cron-jobs.json" AICRON_STATE_DIR="${_WORK_DIR}/state" \
        CLAUDE_ACCOUNTS_LOCAL_FILE="${_LOCAL}" DOTFILES_SETUP_MODE=external \
        sh "${AICRON}" run "$1"
    assert_success
    run cat "${_WORK_DIR}/state/logs/$1.log"
}

@test "aicron run: injects the stored default when the manifest pins none" {
    _aicron_fixture
    echo 'export CLAUDE_DEFAULT_ACCOUNT="work1"' >"${_LOCAL}"
    _aicron_run free
    assert_output "acct=work1"
    refute_output --partial "WARNING"
    # Switch: the next run follows without any manifest change.
    echo 'export CLAUDE_DEFAULT_ACCOUNT="work"' >"${_LOCAL}"
    _aicron_run free
    assert_line --index 1 "acct=work"
}

@test "aicron run: an empty pin counts as no pin and gets the stored default" {
    _aicron_fixture
    echo 'export CLAUDE_DEFAULT_ACCOUNT="work1"' >"${_LOCAL}"
    _aicron_run emptypin
    assert_output "acct=work1"
}

@test "aicron run: warns in the job log when nothing is stored (mode default)" {
    _aicron_fixture
    _aicron_run free
    assert_line --index 0 --partial "WARNING: no CLAUDE_DEFAULT_ACCOUNT= line in claude.local.sh"
    assert_line --index 1 "acct=personal"
}

@test "aicron run: a job's own CLAUDE_DEFAULT_ACCOUNT wins over the stored default" {
    _aicron_fixture
    echo 'export CLAUDE_DEFAULT_ACCOUNT="work1"' >"${_LOCAL}"
    _aicron_run pinned
    assert_output "acct=personal"
}

# --- herdr pane routing -------------------------------------------------------

@test "herdr_pane: resolve_config_dir routes to the stored default when env is empty" {
    echo 'export CLAUDE_DEFAULT_ACCOUNT="work1"' >"${_LOCAL}"
    run env -u CLAUDE_DEFAULT_ACCOUNT -u CLAUDE_CONFIG_DIR \
        "HOME=${HOME}" "SHELL_COMMON=${SHELL_COMMON}" DOTFILES_SETUP_MODE=external \
        "CLAUDE_ENABLED_ACCOUNTS=personal work1" "CLAUDE_ACCOUNTS_LOCAL_FILE=${_LOCAL}" \
        bash -c '. "$SHELL_COMMON/tools/ux_lib/ux_lib.sh"; . "$SHELL_COMMON/tools/custom/lib/herdr_pane.sh"; _hp_resolve_config_dir "$SHELL_COMMON" job-x stderr 2>&1; echo "rc=$?"'
    assert_output --partial ".claude-work1"
    refute_output --partial ".claude-personal"
    assert_output --partial "rc=1"
}

# --- claude-accounts default subcommand --------------------------------------

@test "default: writes one literal line, replaces the old one, keeps comments" {
    printf '# keep me\nexport CLAUDE_DEFAULT_ACCOUNT=personal\nexport CLAUDE_ENABLED_ACCOUNTS="personal work1"\n' >"${_LOCAL}"
    run env CLAUDE_ACCOUNTS_LOCAL_FILE="${_LOCAL}" CLAUDE_ENABLED_ACCOUNTS="personal work1" \
        bash "${SHELL_COMMON}/tools/custom/claude_accounts.sh" default work1
    assert_success
    run grep -c '^export CLAUDE_DEFAULT_ACCOUNT=' "${_LOCAL}"
    assert_output "1"
    run grep -c 'keep me\|CLAUDE_ENABLED_ACCOUNTS' "${_LOCAL}"
    assert_output "2"
    _resolve "CLAUDE_ACCOUNTS_LOCAL_FILE=${_LOCAL}"
    assert_output "work1"
}

@test "default: rejects an account that is not enabled and leaves the file alone" {
    printf 'export CLAUDE_DEFAULT_ACCOUNT=personal\n' >"${_LOCAL}"
    run env CLAUDE_ACCOUNTS_LOCAL_FILE="${_LOCAL}" CLAUDE_ENABLED_ACCOUNTS="personal" \
        bash "${SHELL_COMMON}/tools/custom/claude_accounts.sh" default nope
    assert_failure
    run cat "${_LOCAL}"
    assert_output "export CLAUDE_DEFAULT_ACCOUNT=personal"
}

@test "default: --help documents the subcommand" {
    run bash "${SHELL_COMMON}/tools/custom/claude_accounts.sh" --help
    assert_output --partial "default [<acct>]"
}
