#!/usr/bin/env bats
# tests/bats/claude_hooks/session_start_settings_drift_hook.bats
# Verify the SessionStart hook documented in
#   claude/hooks/session-start-settings-drift.sh (issue #1086)
#
# The hook compares the `.hooks` + `.statusLine` blocks of the dotfiles SSOT
# (claude/settings.json, resolved relative to the hook's own dir) against the
# live ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json. Non-internal modes
# get an advisory; internal mode auto-heals those two keys in place
# (2026-08-18 — gateway-cli owns the rest of the live file, and the old
# re-seed merge is gone, so nothing else carries SSOT changes over).
#
# Cases:
#   1. non-SessionStart event   → exit 0, silent
#   2. empty stdin              → exit 0, silent
#   3. .hooks identical         → exit 0, silent (no drift)
#   4. live missing a hook      → exit 0, drift warning (stderr + additionalContext)
#   5. live file absent         → exit 0, silent
#   6. internal + .hooks drift  → live patched from SSOT, backup, "auto-corrected"
#   7. internal + .statusLine drift → same, gateway-owned keys untouched
#   8. internal + .statusLine drift but SSOT has none → only .hooks healed,
#      message doesn't overclaim .statusLine was corrected
#   9. non-internal + drift     → advisory only, live file NOT mutated
#  10. internal + live missing a whole hook EVENT KEY → the new key is
#      propagated from the real SSOT (#1434 SubagentStop rollout, PR #1438)

load '../test_helper'

setup() {
    setup_isolated_home
    command -v jq >/dev/null 2>&1 || skip "jq not available"

    # Isolated dotfiles/claude tree so SSOT (…/claude/settings.json, resolved
    # relative to the hook) is fully under test control.
    ISO_CLAUDE="$TEST_TEMP_HOME/iso/claude"
    mkdir -p "$ISO_CLAUDE/hooks"
    cp "${_BATS_REAL_DOTFILES_ROOT}/claude/hooks/session-start-settings-drift.sh" \
        "$ISO_CLAUDE/hooks/session-start-settings-drift.sh"
    HOOK="$ISO_CLAUDE/hooks/session-start-settings-drift.sh"

    # SSOT with a two-hook SessionStart block.
    SSOT="$ISO_CLAUDE/settings.json"
    cat >"$SSOT" <<'JSON'
{ "hooks": { "SessionStart": [ { "hooks": [
  { "type": "command", "command": "a.sh" },
  { "type": "command", "command": "b.sh" }
] } ] } }
JSON

    # Live config dir (CLAUDE_CONFIG_DIR override).
    LIVE_DIR="$TEST_TEMP_HOME/live"
    mkdir -p "$LIVE_DIR"
    export CLAUDE_CONFIG_DIR="$LIVE_DIR"
}

teardown() {
    teardown_isolated_home
}

# Feed a SessionStart payload (or the given event) to the hook on stdin.
# stderr is redirected to a file so $output holds only the stdout JSON
# (bats otherwise merges the two, corrupting the JSON parse).
_run_hook() {
    local event="${1:-SessionStart}"
    run bash -c "printf '{\"hook_event_name\":\"%s\"}' '$event' | '$HOOK' 2>'$TEST_TEMP_HOME/stderr'"
    STDERR_CONTENT=$(cat "$TEST_TEMP_HOME/stderr" 2>/dev/null)
}

@test "settings-drift: non-SessionStart event → silent, exit 0" {
    cp "$SSOT" "$LIVE_DIR/settings.json"
    _run_hook "Stop"
    assert_success
    [ -z "$output" ]
}

@test "settings-drift: empty stdin → silent, exit 0" {
    cp "$SSOT" "$LIVE_DIR/settings.json"
    run bash -c "printf '' | '$HOOK'"
    assert_success
    [ -z "$output" ]
}

@test "settings-drift: identical .hooks → no drift, silent exit 0" {
    cp "$SSOT" "$LIVE_DIR/settings.json"
    _run_hook
    assert_success
    [ -z "$output" ]
}

@test "settings-drift: live missing a hook → drift warning" {
    cat >"$LIVE_DIR/settings.json" <<'JSON'
{ "hooks": { "SessionStart": [ { "hooks": [
  { "type": "command", "command": "a.sh" }
] } ] } }
JSON
    _run_hook
    assert_success
    assert_output --partial '"hookEventName": "SessionStart"'
    assert_output --partial 'hook drift'
    [[ "$STDERR_CONTENT" == *"hook drift"* ]]

    ctx=$(printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext')
    [[ "$ctx" == *"./setup.sh"* ]]
}

@test "settings-drift: overlay-style extra top-level key is ignored (only .hooks compared)" {
    # Live has identical .hooks but an extra overlay-style key —
    # must NOT be flagged as drift.
    cat >"$LIVE_DIR/settings.json" <<'JSON'
{ "model": "global.anthropic.claude-opus-4-7",
  "hooks": { "SessionStart": [ { "hooks": [
  { "type": "command", "command": "a.sh" },
  { "type": "command", "command": "b.sh" }
] } ] } }
JSON
    _run_hook
    assert_success
    [ -z "$output" ]
}

@test "settings-drift: live settings.json absent → silent, exit 0" {
    _run_hook
    assert_success
    [ -z "$output" ]
}

# --- Internal-mode self-heal (2026-08-18) ---------------------------------
# Nothing re-seeds settings.json any more (gateway-cli owns the file), so
# on internal PCs the hook patches the two dotfiles-owned keys itself.

@test "settings-drift: internal mode + .hooks drift → live patched from SSOT + backup" {
    printf 'internal' >"$HOME/.dotfiles-setup-mode"
    cat >"$LIVE_DIR/settings.json" <<'JSON'
{ "hooks": { "SessionStart": [ { "hooks": [
  { "type": "command", "command": "a.sh" }
] } ] } }
JSON
    _run_hook
    assert_success

    # Advisory still emitted, but reworded as already-fixed.
    ctx=$(printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext')
    [[ "$ctx" == *"auto-corrected"* ]]
    [[ "$ctx" == *".hooks"* ]]
    [[ "$ctx" != *"./setup.sh"* ]]

    # Live .hooks now matches the SSOT exactly.
    run bash -c "jq -S -c '.hooks' '$LIVE_DIR/settings.json'"
    ssot_hooks=$(jq -S -c '.hooks' "$SSOT")
    [ "$output" = "$ssot_hooks" ]

    # Latest-only backup lives outside the dotfiles tree (#554/#919).
    [ -f "$HOME/.claude-backups/settings.json.pre-drift-heal.backup" ]
    run jq -r '[.hooks.SessionStart[0].hooks[].command] | join(",")' \
        "$HOME/.claude-backups/settings.json.pre-drift-heal.backup"
    [ "$output" = "a.sh" ]
}

@test "settings-drift: internal mode + .statusLine drift → patched, gateway keys untouched" {
    printf 'internal' >"$HOME/.dotfiles-setup-mode"
    # SSOT gains a statusLine; .hooks stay identical so ONLY statusLine drifts.
    cat >"$SSOT" <<'JSON'
{ "hooks": { "SessionStart": [ { "hooks": [
  { "type": "command", "command": "a.sh" },
  { "type": "command", "command": "b.sh" }
] } ] },
  "statusLine": { "type": "command", "command": "dotfiles-statusline.sh" } }
JSON
    # Live: gateway-cli-owned keys + a clobbered statusLine.
    cat >"$LIVE_DIR/settings.json" <<'JSON'
{ "apiKeyHelper": "gateway-cli token",
  "awsCredentialExport": "gateway-cli creds",
  "awsAuthRefresh": "gateway-cli refresh",
  "cleanupPeriodDays": 365000,
  "env": { "ANTHROPIC_BASE_URL": "https://gateway.internal" },
  "model": "gateway-opus",
  "availableModels": ["gateway-opus"],
  "enabledPlugins": { "gateway-migration": true },
  "hooks": { "SessionStart": [ { "hooks": [
  { "type": "command", "command": "a.sh" },
  { "type": "command", "command": "b.sh" }
] } ] },
  "statusLine": { "type": "command", "command": "gateway-cli statusline" } }
JSON
    _run_hook
    assert_success

    ctx=$(printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext')
    [[ "$ctx" == *"auto-corrected"* ]]
    [[ "$ctx" == *".statusLine"* ]]

    # statusLine restored from the SSOT.
    run jq -r '.statusLine.command' "$LIVE_DIR/settings.json"
    [ "$output" = "dotfiles-statusline.sh" ]

    # Every gateway-cli / Claude-Code-native key survives byte-for-byte.
    run jq -r '.apiKeyHelper' "$LIVE_DIR/settings.json"
    [ "$output" = "gateway-cli token" ]
    run jq -r '.awsCredentialExport' "$LIVE_DIR/settings.json"
    [ "$output" = "gateway-cli creds" ]
    run jq -r '.awsAuthRefresh' "$LIVE_DIR/settings.json"
    [ "$output" = "gateway-cli refresh" ]
    run jq -r '.cleanupPeriodDays' "$LIVE_DIR/settings.json"
    [ "$output" = "365000" ]
    run jq -r '.env.ANTHROPIC_BASE_URL' "$LIVE_DIR/settings.json"
    [ "$output" = "https://gateway.internal" ]
    run jq -r '.model' "$LIVE_DIR/settings.json"
    [ "$output" = "gateway-opus" ]
    run jq -r '.availableModels | join(",")' "$LIVE_DIR/settings.json"
    [ "$output" = "gateway-opus" ]
    run jq -r '.enabledPlugins."gateway-migration"' "$LIVE_DIR/settings.json"
    [ "$output" = "true" ]

    [ -f "$HOME/.claude-backups/settings.json.pre-drift-heal.backup" ]
}

@test "settings-drift: internal mode + env.CLAUDE_CODE_PLUGIN_DIRS missing → only that env sub-key healed (#2029)" {
    printf 'internal' >"$HOME/.dotfiles-setup-mode"
    cat >"$SSOT" <<'JSON'
{ "hooks": { "SessionStart": [ { "hooks": [
  { "type": "command", "command": "a.sh" },
  { "type": "command", "command": "b.sh" }
] } ] },
  "env": { "CLAUDE_CODE_PLUGIN_DIRS": "~/dotfiles/claude/mods/cache-watch", "ENABLE_PROMPT_CACHING_1H": "1" } }
JSON
    cat >"$LIVE_DIR/settings.json" <<'JSON'
{ "env": { "ANTHROPIC_BASE_URL": "https://gateway.internal" },
  "hooks": { "SessionStart": [ { "hooks": [
  { "type": "command", "command": "a.sh" },
  { "type": "command", "command": "b.sh" }
] } ] } }
JSON
    _run_hook
    assert_success

    ctx=$(printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext')
    [[ "$ctx" == *"auto-corrected"* ]]
    [[ "$ctx" == *"CLAUDE_CODE_PLUGIN_DIRS"* ]]

    run jq -r '.env.CLAUDE_CODE_PLUGIN_DIRS' "$LIVE_DIR/settings.json"
    [ "$output" = "~/dotfiles/claude/mods/cache-watch" ]
    run jq -r '.env.ANTHROPIC_BASE_URL' "$LIVE_DIR/settings.json"
    [ "$output" = "https://gateway.internal" ]
    # Other SSOT env keys are NOT claimed.
    run jq -r '.env.ENABLE_PROMPT_CACHING_1H // "absent"' "$LIVE_DIR/settings.json"
    [ "$output" = "absent" ]
}

@test "settings-drift: internal mode + stale single-mod CLAUDE_CODE_PLUGIN_DIRS → healed to the multi-mod SSOT value (#2465)" {
    printf 'internal' >"$HOME/.dotfiles-setup-mode"
    cat >"$SSOT" <<'JSON'
{ "hooks": { "SessionStart": [ { "hooks": [ { "type": "command", "command": "a.sh" } ] } ] },
  "env": { "CLAUDE_CODE_PLUGIN_DIRS": "~/dotfiles/claude/mods/cache-watch:~/dotfiles/claude/mods/skills-map" } }
JSON
    cat >"$LIVE_DIR/settings.json" <<'JSON'
{ "env": { "ANTHROPIC_BASE_URL": "https://gateway.internal", "CLAUDE_CODE_PLUGIN_DIRS": "~/dotfiles/claude/mods/cache-watch" },
  "hooks": { "SessionStart": [ { "hooks": [ { "type": "command", "command": "a.sh" } ] } ] } }
JSON
    _run_hook
    assert_success

    ctx=$(printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext')
    [[ "$ctx" == *"CLAUDE_CODE_PLUGIN_DIRS"* ]]
    run jq -r '.env.CLAUDE_CODE_PLUGIN_DIRS' "$LIVE_DIR/settings.json"
    [ "$output" = "~/dotfiles/claude/mods/cache-watch:~/dotfiles/claude/mods/skills-map" ]
    run jq -r '.env.ANTHROPIC_BASE_URL' "$LIVE_DIR/settings.json"
    [ "$output" = "https://gateway.internal" ]
}

@test "settings-drift: internal mode + .statusLine drift but SSOT defines none → only .hooks healed, message doesn't overclaim" {
    printf 'internal' >"$HOME/.dotfiles-setup-mode"
    # SSOT has NO .statusLine at all — the heal has nothing to put back.
    cat >"$SSOT" <<'JSON'
{ "hooks": { "SessionStart": [ { "hooks": [
  { "type": "command", "command": "a.sh" },
  { "type": "command", "command": "b.sh" }
] } ] } }
JSON
    # Live: .hooks drifted (missing b.sh) AND carries a statusLine the SSOT
    # doesn't define — both differ from SSOT, but only .hooks is healable.
    cat >"$LIVE_DIR/settings.json" <<'JSON'
{ "hooks": { "SessionStart": [ { "hooks": [
  { "type": "command", "command": "a.sh" }
] } ] },
  "statusLine": { "type": "command", "command": "gateway-cli statusline" } }
JSON
    _run_hook
    assert_success

    ctx=$(printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext')
    [[ "$ctx" == *"auto-corrected"* ]]
    # Message must credit only what was actually healed...
    [[ "$ctx" == *".hooks"* ]]
    # ...and must NOT claim .statusLine was corrected when it was skipped.
    [[ "$ctx" != *"in: .hooks, .statusLine"* ]]
    [[ "$ctx" == *"NOT auto-corrected"* ]]

    # .hooks healed from SSOT.
    run bash -c "jq -S -c '.hooks' '$LIVE_DIR/settings.json'"
    ssot_hooks=$(jq -S -c '.hooks' "$SSOT")
    [ "$output" = "$ssot_hooks" ]

    # .statusLine left exactly as-is — nothing to heal it with.
    run jq -r '.statusLine.command' "$LIVE_DIR/settings.json"
    [ "$output" = "gateway-cli statusline" ]
}

# --- Rollout of a NEWLY ADDED hook event key (#1434, PR #1438 codex) ------
# Issue #1434 registered gh_issue_flow_stop_guard.py on `SubagentStop` in the
# tracked SSOT. Nothing pinned that an already-installed live settings.json —
# which has `Stop` but no `SubagentStop` key at all — actually gets the new
# event back. The healer assigns `.hooks` wholesale, so it does; this test is
# what fails if it is ever narrowed to a fixed list of event names.
#
# Uses the REAL dotfiles SSOT (not the synthetic a.sh/b.sh one) on purpose:
# the assertion then covers both halves of the rollout — the SSOT really
# registers the guard on `SubagentStop`, and the healer really carries a brand
# new event key over into the live file.

@test "settings-drift: internal mode + live missing the whole SubagentStop key → new event key propagated from SSOT" {
    printf 'internal' >"$HOME/.dotfiles-setup-mode"
    cp "${_BATS_REAL_DOTFILES_ROOT}/claude/settings.json" "$SSOT"

    # Live = the SSOT as it looked before #1434: `Stop` present, the whole
    # `SubagentStop` event key absent.
    jq 'del(.hooks.SubagentStop)' "$SSOT" >"$LIVE_DIR/settings.json"
    run jq -r '.hooks | has("Stop")' "$LIVE_DIR/settings.json"
    [ "$output" = "true" ]
    run jq -r '.hooks | has("SubagentStop")' "$LIVE_DIR/settings.json"
    [ "$output" = "false" ]

    _run_hook
    assert_success

    ctx=$(printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext')
    [[ "$ctx" == *"auto-corrected"* ]]
    [[ "$ctx" == *".hooks"* ]]

    # The newly added EVENT KEY exists in the healed live file and carries the
    # guard command — a healer narrowed to a fixed event list would leave the
    # key missing and fail right here.
    run jq -r '.hooks | has("SubagentStop")' "$LIVE_DIR/settings.json"
    [ "$output" = "true" ]
    run jq -r '[.hooks.SubagentStop[].hooks[].command] | join(",")' "$LIVE_DIR/settings.json"
    [[ "$output" == *"gh_issue_flow_stop_guard.py"* ]]

    # Whole block matches the SSOT (no partial merge left behind).
    run bash -c "jq -S -c '.hooks' '$LIVE_DIR/settings.json'"
    ssot_hooks=$(jq -S -c '.hooks' "$SSOT")
    [ "$output" = "$ssot_hooks" ]
}

# skills-map (#2488): gateway-cli can rewrite the internal live file without
# .skillOverrides; the hook re-projects it from the per-PC state file.
_skills_map_fixture() {
    mkdir -p "$ISO_CLAUDE/mods/skills-map/bin"
    cp "${_BATS_REAL_DOTFILES_ROOT}/claude/mods/skills-map/bin/skills_map.py" "$ISO_CLAUDE/mods/skills-map/bin/"
    cp "$SSOT" "$LIVE_DIR/settings.json"
    _h=$(python3 -c 'import hashlib,os,sys; print(hashlib.sha256(os.path.realpath(sys.argv[1]).encode()).hexdigest()[:12])' "$LIVE_DIR")
    mkdir -p "$XDG_CONFIG_HOME/skills-map"
    printf '{"version": 1, "overrides": {"grill-me": "off"}, "plugins": {}}\n' >"$XDG_CONFIG_HOME/skills-map/state-$_h.json"
}

@test "settings-drift: internal mode re-projects skills-map skillOverrides from state (#2488)" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not available"
    printf 'internal' >"$HOME/.dotfiles-setup-mode"
    _skills_map_fixture
    _run_hook
    assert_success
    [ "$(jq -r '.skillOverrides["grill-me"]' "$LIVE_DIR/settings.json")" = "off" ]
}

@test "settings-drift: internal mode + unreadable skills-map state → hook still exits 0, live untouched (#2488)" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not available"
    printf 'internal' >"$HOME/.dotfiles-setup-mode"
    _skills_map_fixture
    printf '{broken' >"$XDG_CONFIG_HOME/skills-map/state-$_h.json"
    _run_hook
    assert_success
    [ "$(jq -r 'has("skillOverrides")' "$LIVE_DIR/settings.json")" = "false" ]
}

@test "settings-drift: non-internal mode leaves skillOverrides to setup.sh (#2488)" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not available"
    _skills_map_fixture
    _run_hook
    assert_success
    [ "$(jq -r 'has("skillOverrides")' "$LIVE_DIR/settings.json")" = "false" ]
}

@test "settings-drift: non-internal mode + drift → advisory only, live NOT mutated" {
    printf 'external' >"$HOME/.dotfiles-setup-mode"
    cat >"$LIVE_DIR/settings.json" <<'JSON'
{ "hooks": { "SessionStart": [ { "hooks": [
  { "type": "command", "command": "a.sh" }
] } ] } }
JSON
    cp "$LIVE_DIR/settings.json" "$TEST_TEMP_HOME/live-before.json"

    _run_hook
    assert_success

    ctx=$(printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext')
    [[ "$ctx" == *"./setup.sh"* ]]
    [[ "$ctx" != *"auto-corrected"* ]]

    # Byte-identical: the advisory path never writes.
    run cmp -s "$TEST_TEMP_HOME/live-before.json" "$LIVE_DIR/settings.json"
    assert_success
    [ ! -e "$HOME/.claude-backups/settings.json.pre-drift-heal.backup" ]
}

# --- reader SSOT resolution (#1810 F1) ----------------------------------------
# Mode comes from shell-common/util/setup_mode_read.sh. Legacy numeric "2" with
# CRLF must still heal; an unreachable lib degrades to advisory, never a failure.

@test "settings-drift: legacy '2' + CRLF mode file is internal (heals)" {
    printf '2\r\n' >"$HOME/.dotfiles-setup-mode"
    cat >"$LIVE_DIR/settings.json" <<'JSON'
{ "hooks": { "SessionStart": [ { "hooks": [
  { "type": "command", "command": "a.sh" }
] } ] } }
JSON
    _run_hook
    assert_success
    ctx=$(printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext')
    [[ "$ctx" == *"auto-corrected"* ]]
}

@test "settings-drift: lib unreachable (copied hook, no SHELL_COMMON) → advisory only, exit 0" {
    printf 'internal' >"$HOME/.dotfiles-setup-mode"
    cat >"$LIVE_DIR/settings.json" <<'JSON'
{ "hooks": { "SessionStart": [ { "hooks": [
  { "type": "command", "command": "a.sh" }
] } ] } }
JSON
    run env -i HOME="$HOME" PATH="$PATH" CLAUDE_CONFIG_DIR="$LIVE_DIR" bash -c \
        "printf '{\"hook_event_name\":\"SessionStart\"}' | '$HOOK' 2>/dev/null"
    assert_success
    ctx=$(printf '%s' "$output" | jq -r '.hookSpecificOutput.additionalContext')
    [[ "$ctx" == *"./setup.sh"* ]]
    run jq -r '[.hooks.SessionStart[0].hooks[].command] | join(",")' "$LIVE_DIR/settings.json"
    [ "$output" = "a.sh" ]
}
