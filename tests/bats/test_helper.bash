#!/usr/bin/env bash
# tests/bats/test_helper.bash
# Common helper for all bats tests.
# Provides environment isolation and dotfiles loading via subprocesses.

# Load bats libraries
_BATS_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/lib" && pwd)"
load "${_BATS_LIB_DIR}/bats-support/load"
load "${_BATS_LIB_DIR}/bats-assert/load"

# bats-core 1.13.0 workaround (#2054). bats_perform_test keeps the
# BATS_TEST_TIMEOUT watchdog's PID in a function-local that is already gone
# when a FAILING test's EXIT trap calls this, so `kill ""` misses and the
# watchdog — a subshell still holding the file's TAP pipe — idles out the
# full timeout: every red .bats file stalled 300s in a tests/test run. Fall
# back to reaping this test process's own bats-exec-test subshells (the test
# body and teardown are finished by now). Every suite file loads this helper,
# which is sourced after bats defines the original, so this one wins.
bats_abort_timeout_countdown() {
    if [ -n "${BATS_killer_pid:-}" ]; then
        kill "$BATS_killer_pid" >/dev/null 2>&1 || true
        return 0
    fi
    pkill -TERM -P "$$" -f 'bats-exec-test' >/dev/null 2>&1 || true
}

# Project paths
DOTFILES_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export DOTFILES_ROOT
export SHELL_COMMON="${DOTFILES_ROOT}/shell-common"

# Frozen snapshot. setup_isolated_dotfiles_root overrides DOTFILES_ROOT for
# its caller's test body; setup_isolated_home / teardown_isolated_home use
# this snapshot to restore the real-tree value before/after each test so a
# stale override from the previous test cannot leak.
_BATS_REAL_DOTFILES_ROOT="$DOTFILES_ROOT"
_BATS_REAL_SHELL_COMMON="$SHELL_COMMON"
# Keep the first capture: a re-load after the HOME swap must not record the temp dir.
: "${_BATS_REAL_HOME:=$HOME}"

# Test isolation
export DOTFILES_TEST_MODE=1
export DOTFILES_FORCE_INIT=1
# Hermetic against gitignored machine-local overrides (#2031): the env/*.sh
# loaders and hermes/setup.sh skip their *.local.sh files when this is set, so
# an internal PC's real proxy/CA values cannot leak into tests. Tests that
# exercise a fixture *.local.sh unset it themselves.
export DOTFILES_SKIP_LOCAL_ENV=1

setup_isolated_home() {
    # Restore real DOTFILES_ROOT first — the previous test may have pointed
    # it at a (now-deleted) isolated tree via setup_isolated_dotfiles_root.
    export DOTFILES_ROOT="$_BATS_REAL_DOTFILES_ROOT"
    export SHELL_COMMON="$_BATS_REAL_SHELL_COMMON"

    TEST_TEMP_HOME="$(mktemp -d)"
    export HOME="$TEST_TEMP_HOME"
    # An isolated $HOME is NOT isolation while CLAUDE_CONFIG_DIR still points
    # at the developer's real account dir: every `${CLAUDE_CONFIG_DIR:-$HOME/.claude}`
    # consumer (statusline-command.sh, session-start-settings-drift.sh,
    # claude/tools/register-drift-hook.sh, …) would escape the sandbox and
    # write to the live config. Suites that need the override set it themselves
    # (see tests/bats/claude_hooks/session_start_settings_drift_hook.bats).
    unset CLAUDE_CONFIG_DIR
    # Same leak class: a developer's real DOTFILES_PLUGIN_SYNC_DISABLED=1
    # override (see CLAUDE.md personal-overrides section) would silently
    # short-circuit plugin-sync hook tests. Suites that need it set do so
    # themselves.
    unset DOTFILES_PLUGIN_SYNC_DISABLED
    # A real API key would read as "logged in" in the account auth tests.
    unset ANTHROPIC_API_KEY
    # Clear inherited setup mode and host; tests can set them for each case.
    unset DOTFILES_SETUP_MODE DOTFILES_GHES_HOST
    # A test may exercise the Codex guard explicitly; the invoking agent must
    # not cause unrelated interactive-shell tests to skip initialization.
    unset CODEX_CLI CODEX_MANAGED_BY_NPM CODEX_SANDBOX_NETWORK_DISABLED
    # A real skills workspace root would let skills-sync's unregistered-marketplace
    # scan (#2443) read the developer's clones instead of the isolated $HOME.
    unset SKILLS_DIR WORKSPACE_ROOT
    # A caller's exported GH_HOST (gh-flow sessions pin github.com) overrides
    # the host the code under test would resolve from the setup mode (#2469).
    unset GH_HOST
    unset HERDR_PANE_ID
    # An exported ZSH_CUSTOM points plugin checks at the developer's real folder.
    unset ZSH_CUSTOM
    # A shell that ran `claude-accounts default` exports the account (#2576);
    # it would beat every fixture claude.local.sh in resolver/pane tests.
    unset CLAUDE_DEFAULT_ACCOUNT CLAUDE_ACCOUNTS_LOCAL_FILE
    # Per-PC fetch tuning (#2512) would change retry counts and timeouts.
    unset GIT_PULL_SKILLS_FETCH_TIMEOUT GIT_PULL_SKILLS_FETCH_ATTEMPTS GIT_PULL_SKILLS_FETCH_BACKOFF
    # Keys a developer's shell already exported (.env, `senv load`) survive the
    # skip flag above and would be printed by secret-run assertions (#2598).
    unset EXA_API_KEY TWITTER_AUTH_TOKEN TWITTER_CT0
    # env/uv.sh exports these on an internal PC (#2495).
    unset UV_EXTRA_INDEX_URL UV_NATIVE_TLS UV_SYSTEM_CERTS DOTFILES_UV_EXTRA_INDEX_URL DOTFILES_UV_EXPORTED_INDEX
    # A developer's exported CA fingerprints and internal domain add rows and
    # warnings to diagnose_internal output (#2637).
    unset DOTFILES_PROXY_CA_FINGERPRINT DOTFILES_EXTRA_CA_FINGERPRINTS DOTFILES_INTERNAL_DOMAIN
    # external setup fills in the one CA installed on this PC (#2664); an absent
    # dir keeps the developer's real certificate out of the fixtures.
    export DOTFILES_LOCAL_CA_DIR="$TEST_TEMP_HOME/ca-certificates"
    # Pin the claude resolver: a claude-aws on the developer's PATH (#2575), or
    # an exported override, would run instead of a suite's claude stub (#2637).
    # Resolver tests unset this.
    export DOTFILES_CLAUDE_CLI=claude
    # The developer's real ~/.opencode/bin on PATH makes ai_cli_manage.sh see
    # a second opencode install once HOME is isolated (#2469).
    PATH=":$PATH:"
    # Loop: one pass leaves the 2nd of two adjacent duplicates (shared colon).
    local _oc
    for _oc in "$_BATS_REAL_HOME/.opencode/bin" "$_BATS_REAL_HOME/.opencode/bin/"; do
        while [[ "$PATH" == *":$_oc:"* ]]; do
            PATH="${PATH//":$_oc:"/:}"
        done
    done
    PATH="${PATH#:}"
    export PATH="${PATH%:}"
    export ZDOTDIR="$TEST_TEMP_HOME"
    export XDG_CONFIG_HOME="$TEST_TEMP_HOME"
    export XDG_CACHE_HOME="$TEST_TEMP_HOME"
    export XDG_DATA_HOME="$TEST_TEMP_HOME"
    export TERM=dumb
}

teardown_isolated_home() {
    if [ -n "$TEST_TEMP_HOME" ] && [ -d "$TEST_TEMP_HOME" ]; then
        rm -rf "$TEST_TEMP_HOME"
    fi
    export DOTFILES_ROOT="$_BATS_REAL_DOTFILES_ROOT"
    export SHELL_COMMON="$_BATS_REAL_SHELL_COMMON"
}

# run_module_setup <module> [mode] — idempotency harness for <module>/setup.sh
# (issue #2142). Seeds ~/.dotfiles-setup-mode and exports DOTFILES_SETUP_MODE
# (lib/setup/mode.sh precedence: env > --mode > file), runs the script twice
# via its own shebang, and fails unless both runs exit 0 and the 2nd run
# touched nothing under $HOME. Leaves the 2nd run's $status/$output for extra
# asserts. Calls setup_isolated_home itself when the caller has not; stub
# external binaries on PATH before calling. An absolute path in place of
# <module> runs that script (the harness's own self-test uses it).
# shellcheck disable=SC2154  # status/output are set by bats' run
run_module_setup() {
    local module="$1" mode="${2:-public}" marker found script
    case "$module" in
    /*) script="$module" ;;
    *) script="${_BATS_REAL_DOTFILES_ROOT}/${module}/setup.sh" ;;
    esac
    [ -n "${TEST_TEMP_HOME:-}" ] && [ "$HOME" = "$TEST_TEMP_HOME" ] || setup_isolated_home
    printf '%s\n' "$mode" >"$HOME/.dotfiles-setup-mode"
    export DOTFILES_SETUP_MODE="$mode"

    run "$script"
    [ "$status" -eq 0 ] || {
        echo "run_module_setup: ${module} 1st run exit ${status}: ${output}" >&2
        return 1
    }
    marker="$(mktemp "${BATS_TEST_TMPDIR}/marker.XXXXXX")"
    # mtime is jiffy-coarse: step past the marker's tick so a write in the
    # same tick still counts as newer.
    # shortcut: assumes sub-second mtime (ext4/tmpfs/WSL); on a 1s-granularity
    # FS a 2nd-run write can tie the marker and go unseen — sleep 1 there.
    sleep 0.05
    run "$script"
    [ "$status" -eq 0 ] || {
        echo "run_module_setup: ${module} 2nd run exit ${status}: ${output}" >&2
        return 1
    }
    found="$(find "$HOME" -newer "$marker")"
    [ -z "$found" ] || {
        echo "run_module_setup: ${module} 2nd run changed:" >&2
        echo "$found" >&2
        return 1
    }
}

# Stage an isolated DOTFILES_ROOT for tests that invoke claude/setup.sh or
# write to ${DOTFILES_ROOT}/claude/. Without this, setup.sh leaves
# `settings.json.pre-statusline-fix-*` backup files in the version-controlled
# tree and fixture writes mutate the gitignored claude/settings.json — both
# survive interrupted runs (issue #303).
#
# Layout: $TEST_TEMP_HOME/dotfiles-iso/
#   bash, zsh, shell-common  → symlinks to real tree (read-only by tests)
#   claude/                  → real dir (mutable; setup.sh writes backups here)
#     setup.sh               → cp of real (NOT symlink — setup.sh resolves
#                              DOTFILES_ROOT via realpath of its own path,
#                              so a symlink would escape isolation)
#     statusline-command.sh  → symlink (read-only)
#     settings.json          → cp of real tracked SSOT (mutable copy; see #584)
#     skills/, docs/, global-memory/ → empty dirs (satisfy setup.sh's
#                              `[ -d ]` source-existence guards)
#
# Side effect: re-exports DOTFILES_ROOT and SHELL_COMMON to point at the
# isolated tree. teardown_isolated_home restores the real values.
# Precondition: setup_isolated_home must have run (TEST_TEMP_HOME exists).
setup_isolated_dotfiles_root() {
    # Hard-fail if the precondition isn't met. Without this, an empty
    # TEST_TEMP_HOME makes `iso_root` resolve to `/dotfiles-iso` (system root).
    [ -n "$TEST_TEMP_HOME" ] || {
        echo "setup_isolated_dotfiles_root: TEST_TEMP_HOME not set — call setup_isolated_home first" >&2
        return 1
    }
    local real_root="$_BATS_REAL_DOTFILES_ROOT"
    local iso_root="$TEST_TEMP_HOME/dotfiles-iso"

    mkdir -p "$iso_root/claude"
    ln -s "$real_root/shell-common" "$iso_root/shell-common"
    ln -s "$real_root/bash" "$iso_root/bash"
    ln -s "$real_root/zsh" "$iso_root/zsh"

    cp "$real_root/claude/setup.sh" "$iso_root/claude/setup.sh"
    ln -s "$real_root/claude/statusline-command.sh"  "$iso_root/claude/statusline-command.sh"
    ln -s "$real_root/claude/statusline-hud-wrapper.sh" "$iso_root/claude/statusline-hud-wrapper.sh"

    # No claude/skills: #1680 moved every skill into its own marketplace repo,
    # and the harness dirs are composed from ${WORKSPACE_ROOT} instead.
    mkdir -p "$iso_root/claude/docs" "$iso_root/claude/global-memory" \
        "$iso_root/claude/workflows"
    cp "$real_root/claude/CLAUDE.md" "$iso_root/claude/CLAUDE.md"
    cp "$real_root/claude/keybindings.json" "$iso_root/claude/keybindings.json"

    if [ -f "$real_root/claude/settings.json" ]; then
        cp "$real_root/claude/settings.json" "$iso_root/claude/settings.json"
    else
        echo '{}' > "$iso_root/claude/settings.json"
    fi

    export DOTFILES_ROOT="$iso_root"
    export SHELL_COMMON="$iso_root/shell-common"
}

# copy_setup_lib <fixture-shell-common> — copy shell-common/lib/setup, the
# setup.d/ fragments and the files they source into a minimal fixture tree,
# for tests that copy a single setup script (shell-common/setup.sh sources
# lib/setup/link.sh since #2138, lib/setup/mode.sh + setup.d/ since #2140).
copy_setup_lib() {
    mkdir -p "$1/lib/setup" "$1/setup.d" "$1/util" || return 1
    cp "$_BATS_REAL_DOTFILES_ROOT"/shell-common/lib/setup/*.sh "$1/lib/setup/" &&
        cp "$_BATS_REAL_DOTFILES_ROOT"/shell-common/setup.d/*.sh "$1/setup.d/" &&
        cp "$_BATS_REAL_DOTFILES_ROOT/shell-common/util/setup_mode_read.sh" "$1/util/" &&
        cp "$_BATS_REAL_DOTFILES_ROOT/shell-common/lib/dotfiles_root.sh" \
            "$_BATS_REAL_DOTFILES_ROOT/shell-common/lib/dotfiles_backup.sh" \
            "$_BATS_REAL_DOTFILES_ROOT/shell-common/lib/freellmapi_env.sh" \
            "$1/lib/"
}

# Run a command in bash subprocess with dotfiles loaded.
#
# DOTFILES_ROOT_NO_CANONICALIZE=1 bypasses the worktree-canonicalization
# helper (issue #589) that bash/main.bash and zsh/main.zsh would otherwise
# use to rewrite ${DOTFILES_ROOT} from this worktree's path back to the
# main repo. Tests need to exercise the worktree's code, not whatever
# is installed at ~/dotfiles.
run_in_bash() {
    run bash --noprofile --norc -c "
        export DOTFILES_ROOT='${DOTFILES_ROOT}'
        export SHELL_COMMON='${SHELL_COMMON}'
        export DOTFILES_FORCE_INIT=1
        export DOTFILES_TEST_MODE=1
        export DOTFILES_ROOT_NO_CANONICALIZE=1
        export HOME='${HOME}'
        export TERM=dumb
        source '${DOTFILES_ROOT}/bash/main.bash'
        $1
    "
}

# Epoch seconds <1> as the ISO-8601 UTC stamp `gh pr list --json` returns.
# GNU `date -d @EPOCH` first, then BSD/macOS `date -r EPOCH`, then python3 —
# README.md advertises macOS support, and a GNU-only invocation here would
# take every suite that builds `gh pr list` fixtures down on BSD. Shared by
# every suite that needs one (tools/pr_merge_train_cron.bats,
# functions/gh_pr_merge_train_quiet_period.bats, …) so the cascade lives once.
_epoch_to_iso() {
    local _epoch="$1" _out=""
    _out=$(date -u -d "@${_epoch}" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null) \
        && [ -n "${_out}" ] && { printf '%s\n' "${_out}"; return 0; }
    _out=$(date -u -r "${_epoch}" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null) \
        && [ -n "${_out}" ] && { printf '%s\n' "${_out}"; return 0; }
    _out=$(python3 -c "import datetime; print(datetime.datetime.fromtimestamp(${_epoch}, datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'))" 2>/dev/null) \
        && [ -n "${_out}" ] && { printf '%s\n' "${_out}"; return 0; }
    return 1
}

# Quote each argument with printf %q and print them space-joined, for
# interpolation into a `bash -c "..."` command string (e.g. a `for x in ...`
# list built from bats args). Assign the result with `args_q="$(quote_args ...)"`.
quote_args() {
    local q="" arg
    for arg in "$@"; do
        q+=" $(printf '%q' "$arg")"
    done
    printf '%s' "$q"
}

# Run BODY in a bash subprocess after sourcing a tools/custom/*.sh script that
# resolves its own dependencies via `source "$(dirname "$0")/init.sh"`.
#
# Sourcing under `bash -c` makes $0 == "bash", so `dirname "$0"` would resolve
# relative to the caller's cwd instead of the script's — hence the leading
# `cd` into TOOLS_DIR before sourcing. DOTFILES_TEST_MODE=1 still loads ux_lib
# (#2144); doubles installed in BODY are defined later, so they override it.
# The script's own main() stays dormant: its
# direct-exec guard compares BASH_SOURCE[0] against $0, which never matches
# while sourced.
#
# Usage: run_sourced_tool_script TOOLS_DIR SCRIPT BODY
run_sourced_tool_script() {
    local tools_dir="$1" script="$2" body="$3"
    run bash -c "
        export DOTFILES_ROOT='${DOTFILES_ROOT}'
        export DOTFILES_TEST_MODE=1
        export HOME='${HOME}'
        export TERM=dumb
        cd '${tools_dir}' || exit 1
        source '${script}'
        ${body}
    "
}

# Feed a JSON payload to claude/statusline-command.sh and capture its
# rendered line. Callers must set STATUSLINE to the script path before use
# (see tests/bats/integrations/claude_statusline_*.bats).
_render() {
    run bash -c "printf '%s' '$1' | bash '${STATUSLINE}'"
}

# Same as _render but with the ANSI colour codes stripped, so an assertion can
# pin exact segment adjacency — which is what proves a separator was *not*
# emitted. The ESC byte is interpolated rather than written as `\x1b` so the
# sed script works on BSD sed too.
_render_plain() {
    local esc
    esc=$(printf '\033')
    run bash -c "printf '%s' '$1' | bash '${STATUSLINE}' | sed 's/${esc}\[[0-9;]*m//g'"
}

# Run a command in zsh subprocess with dotfiles loaded
run_in_zsh() {
    run zsh -f -c "
        export DOTFILES_ROOT='${DOTFILES_ROOT}'
        export SHELL_COMMON='${SHELL_COMMON}'
        export DOTFILES_FORCE_INIT=1
        export DOTFILES_TEST_MODE=1
        export DOTFILES_ROOT_NO_CANONICALIZE=1
        export HOME='${HOME}'
        export ZDOTDIR='${HOME}'
        export TERM=dumb
        source '${DOTFILES_ROOT}/zsh/main.zsh'
        $1
    "
}

# Assert that $1 is a name `herdr agent start` will accept.
#
# The rule is `^[a-z][a-z0-9_-]{0,31}$`, and it lives here rather than inlined
# in each suite because #1530 is exactly what happens when a naming rule is
# copied: three call sites each carried their own fold, all three were wrong,
# and 76 dispatches were refused before anyone read the stderr. The producing
# side is `shell-common/lib/herdr_agent_name.sh`; this is the
# independent oracle three suites check it against
# (`herdr_agent_name.bats`, `pr_merge_train_cron.bats`,
# `avatar_issue_watcher.bats`; the post-merge-verify suite moved to
# dEitY719/gh-verify-skills in #2200).
assert_valid_herdr_name() {
    [[ "$1" =~ ^[a-z][a-z0-9_-]{0,31}$ ]] ||
        fail "not a valid herdr agent name: '$1'"
}

# Build a $HOME whose "dotfiles" child is an unrelated git repo, and point
# $HOME at it — the #1454/#1505 foreign-checkout guard's regression fixture.
# Consolidated from six near-identical per-file copies (PR #1548 review,
# agy) into this single SSOT.
#
# Base tmpdir: prefer $TEST_TEMP_HOME (set by setup_isolated_home, already
# exported and torn down by teardown_isolated_home) when the caller's setup()
# ran it; fall back to bats' own $BATS_TEST_TMPDIR for suites that don't use
# setup_isolated_home. This is the one real divergence the six copies had —
# preserved here rather than forcing every caller onto setup_isolated_home.
_setup_foreign_home_1505() {
    FOREIGN_HOME_1505="${TEST_TEMP_HOME:-$BATS_TEST_TMPDIR}/foreign-home-1505"
    mkdir -p "$FOREIGN_HOME_1505/dotfiles"
    git -C "$FOREIGN_HOME_1505/dotfiles" init -q -b main
    git -C "$FOREIGN_HOME_1505/dotfiles" -c user.email=t@t -c user.name=t \
        commit --allow-empty -q -m init
    export HOME="$FOREIGN_HOME_1505"
}

# A claude account directory that is *logged in* — the directory plus a
# non-empty `.credentials.json` (issue #1561). Both halves are load-bearing:
# since #1561 a directory without credentials fails the tick fast, so a fixture
# that only ran `mkdir` would make every dispatch/launch test red.
#
# Shared by `avatar_issue_watcher.bats` and `pr_merge_train_cron.bats`, which
# both fixture the same production rule (`_claude_account_logged_in` in
# `shell-common/tools/custom/lib/claude_accounts_auth.sh`) — so the fixture tracks that
# rule from one place rather than two.
_make_account() {
    mkdir -p "$1"
    printf '{"claudeAiOauth":{"accessToken":"test"}}\n' >"$1/.credentials.json"
}

# sleep: logs the wait it was asked for and returns immediately. The settle
# wait added in #1560 is *unconditional* and defaults to 13 real seconds, so a
# suite without this stub would pay it on every dispatch test — and, worse,
# would have no way to tell "the tick settled" from "the tick was slow". Every
# other wait in those ticks is already overridden to 0 by the suite's own
# `_run_tick`, so a logged `sleep` line is the settle wait and nothing else.
#
# Requires the caller's `${_BIN_DIR}` (first on PATH) and `${CALL_LOG}`
# conventions, which both cron suites already share.
_install_sleep_stub() {
    cat >"${_BIN_DIR}/sleep" <<'EOF'
#!/bin/sh
printf 'sleep %s\n' "$*" >>"${CALL_LOG}"
exit 0
EOF
    chmod +x "${_BIN_DIR}/sleep"
}

# date: freezes `date +%s` at install time; every other form runs the real
# date. A settle loop bounded by both a poll count and a wall-clock deadline
# would otherwise stop on the deadline under load, making an exact poll-count
# assertion flaky (#2031). Same `${_BIN_DIR}` convention as _install_sleep_stub.
_install_frozen_clock_stub() {
    cat >"${_BIN_DIR}/date" <<EOF2
#!/bin/sh
[ "\$*" = "+%s" ] && { echo $(date +%s); exit 0; }
exec $(command -v date) "\$@"
EOF2
    chmod +x "${_BIN_DIR}/date"
}

# Fill $1 with links to the system commands except the ones named after it, so a
# test can see a command as missing even on a box that has it installed.
mirror_path_without() {
    local dir="$1" name
    shift
    mkdir -p "$dir"
    ln -s /usr/bin/* "$dir/" 2>/dev/null || true
    ln -s /bin/* "$dir/" 2>/dev/null || true
    for name in "$@"; do
        rm -f "${dir:?}/${name}"
    done
}
