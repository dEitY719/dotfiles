#!/usr/bin/env bats
# tests/bats/integrations/claude_accounts_sync.bats
# claude-accounts sync / unsync (issue #2525): propagate what external
# installers put only in ~/.claude (skills, agents, rules, hooks) into every account.

load '../test_helper'

SCRIPT="${DOTFILES_ROOT}/shell-common/tools/custom/claude_accounts.sh"
EXT_PRE='node "/opt/ext/hooks/ext-guard.js"'
EXT_SESSION='bash "/opt/ext/hooks/ext-session.sh"'

setup() {
    setup_isolated_home
    SRC="$HOME/.claude"
    P="$HOME/.claude-personal"
    K="$HOME/.claude-work"
    WS="$HOME/ws"
    mkdir -p "$SRC/skills/x" "$SRC/agents" "$P" "$K" "$WS/repo/skills/wsk"
    : >"$SRC/skills/x/SKILL.md"
    printf -- '---\nname: y\n---\nagent y\n' >"$SRC/agents/y.md"
    # Not an agent definition (no frontmatter): never linked.
    printf '# notes\n' >"$SRC/agents/README.md"
    : >"$WS/repo/skills/wsk/SKILL.md"
    # Workspace-backed entry: plugin-loaded, never fanned out.
    ln -s "$WS/repo/skills/wsk" "$SRC/skills/wsk"

    # ~/.claude/settings.json = one SSOT hook (copied verbatim) + two external ones.
    python3 - "$DOTFILES_ROOT/claude/settings.json" "$SRC/settings.json" "$EXT_PRE" "$EXT_SESSION" <<'PY'
import json, sys
ssot = json.load(open(sys.argv[1]))
data = {"hooks": {
    "PostToolUse": ssot["hooks"]["PostToolUse"],
    "PreToolUse": [{"matcher": "Write|Edit", "hooks": [{"type": "command", "command": sys.argv[3]}]}],
    "SessionStart": [{"hooks": [{"type": "command", "command": sys.argv[4]}]}],
}, "statusLine": {"type": "command", "command": "src-hud"}, "enabledPlugins": {"src@m": True}}
json.dump(data, open(sys.argv[2], "w"), indent=2)
PY

    # personal already has a settings.json; work has none (and no skills/ or agents/).
    cat >"$P/settings.json" <<'JSON'
{
  "model": "opus",
  "env": {"A": "1"},
  "skillOverrides": {"s": "off"},
  "statusLine": {"type": "command", "command": "my-hud"},
  "enabledPlugins": {"mine@m": true},
  "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "mine.sh"}]}]}
}
JSON
    cp "$P/settings.json" "$HOME/personal.orig.json"
}

teardown() {
    teardown_isolated_home
}

ca() {
    run env WORKSPACE_ROOT="$WS" CLAUDE_ENABLED_ACCOUNTS="personal work" "$SCRIPT" "$@"
}

# Everything under both accounts: path, type, mtime, size, link target, content hash.
snap() {
    (cd "$HOME" && find .claude-personal .claude-work -printf '%p %y %T@ %s %l\n' | sort
        find .claude-personal .claude-work -type f -exec sha256sum {} + | sort)
}

# hook_cmds <file> — every hook as "event|matcher|command", one per line.
hook_cmds() {
    python3 - "$1" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for e, gs in d.get("hooks", {}).items():
    for g in gs:
        for h in g.get("hooks", []):
            print(f"{e}|{g.get('matcher', '')}|{h['command']}")
PY
}

@test "sync (dry-run default) plans but changes nothing" {
    local before
    before="$(snap)"
    ca sync
    assert_success
    assert_output --partial "dry-run"
    assert_output --partial "personal: linked=2"
    [ "$(snap)" = "$before" ]
    [ ! -e "$K/skills" ] && [ ! -e "$K/settings.json" ]
}

@test "sync --apply links skills + agents (creating dirs) and merges external hooks" {
    ca sync --apply
    assert_success
    local a
    for a in "$P" "$K"; do
        [ -d "$a/skills" ] && [ -d "$a/agents" ]
        [ "$(readlink "$a/skills/x")" = "$SRC/skills/x" ]
        [ "$(readlink "$a/agents/y.md")" = "$SRC/agents/y.md" ]
        [ ! -e "$a/agents/README.md" ]
        run hook_cmds "$a/settings.json"
        assert_line "PreToolUse|Write|Edit|$EXT_PRE"
        assert_line "SessionStart||$EXT_SESSION"
        refute_output --partial "post-bash-dispatch"
    done
}

@test "second sync --apply is a byte + mtime no-op" {
    ca sync --apply
    assert_success
    local before
    before="$(snap)"
    sleep 1
    ca sync --apply
    assert_success
    assert_output --partial "Nothing to do"
    [ "$(snap)" = "$before" ]
}

@test "workspace-backed skill is never propagated" {
    ca sync --apply
    assert_success
    [ ! -e "$P/skills/wsk" ] && [ ! -L "$P/skills/wsk" ]
    [ ! -e "$K/skills/wsk" ] && [ ! -L "$K/skills/wsk" ]
}

@test "real file/dir and foreign symlink are preserved with a warning" {
    mkdir -p "$P/skills/x" "$K/agents"
    : >"$P/skills/x/mine"
    ln -s /elsewhere/y.md "$K/agents/y.md"
    ca sync --apply
    assert_success
    assert_output --partial "real file/dir"
    assert_output --partial "/elsewhere/y.md"
    assert_output --partial "conflict=1"
    [ -d "$P/skills/x" ] && [ ! -L "$P/skills/x" ] && [ -e "$P/skills/x/mine" ]
    [ "$(readlink "$K/agents/y.md")" = "/elsewhere/y.md" ]
}

@test "other keys, statusLine, enabledPlugins and existing hooks are preserved" {
    ca sync --apply
    assert_success
    run python3 - "$P/settings.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["model"] == "opus" and d["env"] == {"A": "1"} and d["skillOverrides"] == {"s": "off"}
assert d["statusLine"] == {"type": "command", "command": "my-hud"}
assert d["enabledPlugins"] == {"mine@m": True}
assert d["hooks"]["Stop"] == [{"hooks": [{"type": "command", "command": "mine.sh"}]}]
PY
    assert_success
    # The account without a settings.json gets hooks only.
    run python3 -c 'import json,sys; print(sorted(json.load(open(sys.argv[1]))))' "$K/settings.json"
    assert_output "['hooks']"
}

@test "backup is written only when settings.json changes" {
    ca sync --apply
    assert_success
    cmp "$P/settings.json.bak-sync" "$HOME/personal.orig.json"
    # No prior file in work: nothing to back up.
    [ ! -e "$K/settings.json.bak-sync" ]
    rm -f "$P/settings.json.bak-sync"
    ca sync --apply
    assert_success
    [ ! -e "$P/settings.json.bak-sync" ]
}

@test "a symlinked settings.json is refused, not written" {
    mv "$P/settings.json" "$HOME/real-local.json"
    ln -s "$HOME/real-local.json" "$P/settings.json"
    ca sync --apply
    assert_success
    assert_output --partial "symlink"
    [ -L "$P/settings.json" ]
    cmp "$HOME/real-local.json" "$HOME/personal.orig.json"
    # The other account is still synced.
    run hook_cmds "$K/settings.json"
    assert_line "SessionStart||$EXT_SESSION"
}

@test "--only skills touches neither agents nor hooks" {
    ca sync --apply --only skills
    assert_success
    [ -L "$P/skills/x" ]
    [ ! -e "$P/agents" ] && [ ! -e "$K/settings.json" ]
    cmp "$P/settings.json" "$HOME/personal.orig.json"
}

@test "--only rejects an unknown kind" {
    ca sync --only skills,bogus
    assert_failure
    assert_output --partial "bogus"
}

@test "agent that is a symlink in the source is linked to its final target" {
    mkdir -p "$HOME/pkg"
    printf -- '---\nname: z\n---\n' >"$HOME/pkg/z.md"
    ln -s "$HOME/pkg/z.md" "$SRC/agents/z.md"
    ca sync --apply --only agents
    assert_success
    [ "$(readlink "$P/agents/z.md")" = "$HOME/pkg/z.md" ]
}

@test "--list reports OK / MISSING / FOREIGN / BROKEN per account" {
    mkdir -p "$K/agents" "$P/skills"
    printf 'other\n' >"$HOME/other.md"
    ln -s "$HOME/other.md" "$K/agents/y.md"
    ln -s /gone "$P/skills/x"
    ca sync --apply --only skills
    ca sync --list
    assert_success
    assert_output --partial "OK skills/x"
    assert_output --partial "BROKEN skills/x -> /gone"
    assert_output --partial "MISSING agents/y.md"
    assert_output --partial "FOREIGN agents/y.md"
    assert_output --partial "hooks: 2 pending"
}

@test "unsync removes only what sync created" {
    ca sync --apply
    assert_success
    mkdir -p "$P/skills/realdir"
    ln -s /elsewhere/other "$P/skills/other"
    ca unsync
    assert_success
    [ ! -L "$P/skills/x" ] && [ ! -L "$P/agents/y.md" ] && [ ! -L "$K/skills/x" ]
    [ -d "$P/skills/realdir" ] && [ -L "$P/skills/other" ]
    run hook_cmds "$P/settings.json"
    assert_output "Stop||mine.sh"
    run python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["model"], d["statusLine"]["command"])' "$P/settings.json"
    assert_output "opus my-hud"
}

@test "unsync --only agents keeps skills and hooks" {
    ca sync --apply
    ca unsync --only agents
    assert_success
    [ ! -L "$P/agents/y.md" ] && [ -L "$P/skills/x" ]
    run hook_cmds "$P/settings.json"
    assert_line "SessionStart||$EXT_SESSION"
}

@test "internal setup mode: informs and exits 0 without touching anything" {
    echo internal >"$HOME/.dotfiles-setup-mode"
    local before
    before="$(snap)"
    ca sync --apply
    assert_success
    assert_output --partial "internal"
    [ "$(snap)" = "$before" ]
}

@test "missing ~/.claude source: informs and exits 0" {
    rm -rf "$SRC"
    ca sync --apply
    assert_success
    assert_output --partial "nothing to sync"
    [ ! -e "$P/skills" ]
}

@test "setup only previews: HOME stays byte-identical and the hint is printed" {
    rm -rf "$P" "$K"
    local init='WORKSPACE_ROOT="'"$WS"'" CLAUDE_ENABLED_ACCOUNTS="personal work" CLAUDE_SKIP_BIND_MOUNT=1 claude_accounts_init'
    run_in_bash "$init"
    assert_success
    assert_output --partial "run: claude-accounts sync --apply"
    [ ! -e "$P/skills/x" ] && [ ! -L "$P/skills/x" ] && [ ! -e "$K/agents" ]
    run grep -qs "ext-guard" "$P/settings.json" "$P/settings.local.json" "$K/settings.json" "$K/settings.local.json"
    assert_failure
    # A second setup with the same pending assets writes nothing at all.
    local before
    # Scoped to the Claude dirs: the shell loader itself rewrites ~/.pg_service.conf.
    before="$(cd "$HOME" && find .claude .claude-* -printf '%p %y %T@ %s %l\n' | sort)"
    sleep 1
    run_in_bash "$init"
    assert_success
    assert_output --partial "run: claude-accounts sync --apply"
    [ "$(cd "$HOME" && find .claude .claude-* -printf '%p %y %T@ %s %l\n' | sort)" = "$before" ]
}

# seed_plugin [--no-manifest] — a plugin providing skill brainstorming in the
# shared plugins dir (accounts link plugins/ there, as setup does), plus a
# ~/.claude skill of the same name. A stale cached version provides old-dup.
seed_plugin() {
    local shared="$HOME/.claude-shared/plugins" live stale a
    live="$shared/cache/mkt/sp/2.0"
    stale="$shared/cache/mkt/sp/1.0"
    mkdir -p "$live/skills/brainstorming" "$stale/skills/old-dup" \
        "$SRC/skills/brainstorming" "$SRC/skills/old-dup"
    : >"$live/skills/brainstorming/SKILL.md"
    : >"$stale/skills/old-dup/SKILL.md"
    : >"$SRC/skills/brainstorming/SKILL.md"
    : >"$SRC/skills/old-dup/SKILL.md"
    [ "${1-}" = --no-manifest ] ||
        printf '{"plugins": {"sp@mkt": [{"installPath": "%s"}]}}\n' "$live" >"$shared/installed_plugins.json"
    for a in "$P" "$K"; do ln -s "$shared" "$a/plugins"; done
}

@test "plugin-provided skill names are skipped by default (installed versions only)" {
    seed_plugin
    ca sync --apply -v
    assert_success
    assert_output --partial "plugin-dup=1"
    assert_output --partial "plugin-dup (skipped): skills/brainstorming"
    [ ! -e "$P/skills/brainstorming" ] && [ ! -L "$P/skills/brainstorming" ]
    # Only the installPath version counts: the stale cache entry is linked.
    [ "$(readlink "$P/skills/old-dup")" = "$SRC/skills/old-dup" ]
    [ -L "$K/skills/x" ]
}

@test "--include-plugin-dupes links plugin-provided names too" {
    seed_plugin
    ca sync --apply --include-plugin-dupes
    assert_success
    assert_output --partial "plugin-dup=0"
    [ "$(readlink "$P/skills/brainstorming")" = "$SRC/skills/brainstorming" ]
}

@test "no installed_plugins.json: falls back to scanning the plugin cache" {
    seed_plugin --no-manifest
    ca sync --apply
    assert_success
    assert_output --partial "plugin-dup=2"
    [ ! -L "$P/skills/brainstorming" ] && [ ! -L "$P/skills/old-dup" ]
}

@test "unsync still removes a plugin-dup link sync made with --include-plugin-dupes" {
    seed_plugin
    ca sync --apply --include-plugin-dupes
    ca unsync --only skills
    assert_success
    [ ! -L "$P/skills/brainstorming" ] && [ ! -L "$P/skills/x" ]
}

# --- manifest (#2530): sync records what it made; unsync/prune use only that ---

MF=.claude-accounts-sync.json

# drop_src_hook <command> — the installer update/removal: the hook leaves ~/.claude.
drop_src_hook() {
    python3 - "$SRC/settings.json" "$1" <<'PY'
import json, sys
p, cmd = sys.argv[1], sys.argv[2]
d = json.load(open(p))
for e in list(d["hooks"]):
    d["hooks"][e] = [g for g in d["hooks"][e] if all(h["command"] != cmd for h in g["hooks"])]
    if not d["hooks"][e]:
        del d["hooks"][e]
json.dump(d, open(p, "w"), indent=2)
PY
}

# add_hook <settings file> <event> <command>
add_hook() {
    python3 - "$1" "$2" "$3" <<'PY'
import json, os, sys
p, e, cmd = sys.argv[1:]
d = json.load(open(p)) if os.path.exists(p) else {}
d.setdefault("hooks", {}).setdefault(e, []).append({"hooks": [{"type": "command", "command": cmd}]})
json.dump(d, open(p, "w"), indent=2)
PY
}

@test "sync --apply writes a per-account manifest of its links and hooks" {
    ca sync --apply
    assert_success
    run python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(sorted(d["links"])); print(len(d["hooks"]))' "$P/$MF"
    assert_line "['agents/y.md', 'skills/x']"
    assert_line "2"
}

@test "(a) a hook gone from ~/.claude is pruned by the next sync --apply (dry-run shows it)" {
    ca sync --apply
    assert_success
    drop_src_hook "$EXT_SESSION"
    ca sync
    assert_success
    assert_output --partial "pruned=1"
    run hook_cmds "$P/settings.json"
    assert_line "SessionStart||$EXT_SESSION"
    ca sync --apply
    assert_success
    local a
    for a in "$P" "$K"; do
        run hook_cmds "$a/settings.json"
        refute_output --partial "ext-session"
        assert_line "PreToolUse|Write|Edit|$EXT_PRE"
    done
    run hook_cmds "$P/settings.json"
    assert_line "Stop||mine.sh"
}

@test "a skill gone from ~/.claude has its (now broken) link pruned by sync --apply" {
    ca sync --apply
    assert_success
    rm -rf "$SRC/skills/x"
    ca sync
    assert_output --partial "would prune: $P/skills/x"
    [ -L "$P/skills/x" ]
    ca sync --apply
    assert_success
    [ ! -L "$P/skills/x" ] && [ ! -L "$K/skills/x" ]
    [ -L "$P/agents/y.md" ]
}

@test "(b) a manual hook not in the manifest survives unsync even when ~/.claude has the same command" {
    ca sync --apply
    assert_success
    add_hook "$P/settings.json" Notification "manual.sh"
    add_hook "$SRC/settings.json" Notification "manual.sh"
    ca sync --apply
    assert_success
    ca unsync
    assert_success
    run hook_cmds "$P/settings.json"
    assert_line "Notification||manual.sh"
    refute_output --partial "ext-session"
    # In work, sync added it, so unsync takes it back.
    run hook_cmds "$K/settings.json"
    refute_output --partial "manual.sh"
}

@test "(c) unsync --match 'gsd-*' removes only the GSD skills, agents and hooks" {
    local gsd='node "/opt/gsd/hooks/gsd-check-update.js"'
    mkdir -p "$SRC/skills/gsd-plan"
    : >"$SRC/skills/gsd-plan/SKILL.md"
    printf -- '---\nname: gsd-exec\n---\n' >"$SRC/agents/gsd-exec.md"
    add_hook "$SRC/settings.json" SessionStart "$gsd"
    ca sync --apply
    assert_success
    [ -L "$P/skills/gsd-plan" ] && [ -L "$K/agents/gsd-exec.md" ]
    ca unsync --match 'gsd-*'
    assert_success
    local a
    for a in "$P" "$K"; do
        [ ! -L "$a/skills/gsd-plan" ] && [ ! -L "$a/agents/gsd-exec.md" ]
        [ -L "$a/skills/x" ] && [ -L "$a/agents/y.md" ]
        run hook_cmds "$a/settings.json"
        refute_output --partial "gsd-check-update"
        assert_line "SessionStart||$EXT_SESSION"
    done
    # sync --match applies one tool only.
    ca sync --apply --match 'gsd-*'
    assert_success
    assert_output --partial "personal: linked=2"
    [ -L "$P/skills/gsd-plan" ]
    run hook_cmds "$P/settings.json"
    assert_line "SessionStart||$gsd"
}

@test "a link that already existed before sync is not recorded, so unsync keeps it" {
    mkdir -p "$P/skills"
    ln -s "$SRC/skills/x" "$P/skills/x"
    ca sync --apply
    assert_success
    ca unsync
    assert_success
    [ "$(readlink "$P/skills/x")" = "$SRC/skills/x" ]
    [ ! -L "$K/skills/x" ] && [ ! -L "$P/agents/y.md" ]
}

@test "a recorded link the user repointed is neither pruned nor unsynced" {
    ca sync --apply
    assert_success
    ln -sfn /elsewhere/mine "$P/skills/x"
    rm -rf "$SRC/skills/x"
    ca sync --apply
    assert_success
    [ "$(readlink "$P/skills/x")" = /elsewhere/mine ]
    [ ! -L "$K/skills/x" ]
    ca unsync
    [ "$(readlink "$P/skills/x")" = /elsewhere/mine ]
}

@test "--only skills on a fresh account still records its links for a later prune" {
    ca sync --apply --only skills
    assert_success
    rm -rf "$SRC/skills/x"
    ca sync --apply --only skills
    assert_success
    [ ! -L "$P/skills/x" ] && [ ! -L "$K/skills/x" ]
}

@test "recorded hooks are pruned even when ~/.claude/settings.json is gone" {
    ca sync --apply
    assert_success
    rm -f "$SRC/settings.json"
    ca sync --apply
    assert_success
    run hook_cmds "$P/settings.json"
    assert_output "Stop||mine.sh"
}

@test "--match requires a glob" {
    ca unsync --match
    assert_failure
    assert_output --partial "--match requires a glob"
}

@test "an unreadable manifest fails and leaves the links alone" {
    ca sync --apply
    assert_success
    printf '{broken' >"$P/$MF"
    ca unsync
    assert_failure
    assert_output --partial "unreadable manifest"
    [ -L "$P/skills/x" ]
    [ ! -L "$K/skills/x" ]
}

@test "unsync without a manifest (synced before #2530) falls back to the source-derived set" {
    ca sync --apply
    assert_success
    rm -f "$P/$MF" "$K/$MF"
    # That sync wrote settings.local.json; settings.json hooks are the user's own.
    add_hook "$P/settings.local.json" SessionStart "$EXT_SESSION"
    add_hook "$P/settings.local.json" Stop "local-mine.sh"
    ca unsync
    assert_success
    [ ! -L "$P/skills/x" ] && [ ! -L "$K/agents/y.md" ]
    run hook_cmds "$P/settings.local.json"
    assert_output "Stop||local-mine.sh"
    run hook_cmds "$P/settings.json"
    assert_line "SessionStart||$EXT_SESSION"
}

# old_sync <account dir> — the state a pre-#2630 sync left: hooks recorded but
# written to settings.local.json, which Claude Code does not read.
old_sync() {
    add_hook "$1/settings.local.json" SessionStart "$EXT_SESSION"
    add_hook "$1/settings.local.json" Stop "local-mine.sh"
    printf '{"hooks": [["SessionStart", "", "%s"]]}\n' "${EXT_SESSION//\"/\\\"}" >"$1/$MF"
}

@test "sync --apply moves hooks an older sync put in settings.local.json (#2630)" {
    old_sync "$P"
    ca sync --apply --only hooks
    assert_success
    run hook_cmds "$P/settings.json"
    assert_line "SessionStart||$EXT_SESSION"
    run hook_cmds "$P/settings.local.json"
    assert_output "Stop||local-mine.sh"
    ca unsync --only hooks
    assert_success
    run hook_cmds "$P/settings.json"
    assert_output "Stop||mine.sh"
}

@test "hooks a pre-manifest sync left in settings.local.json stay owned after two syncs (#2630)" {
    old_sync "$P"
    rm -f "$P/$MF"
    ca sync --apply --only hooks
    assert_success
    run hook_cmds "$P/settings.local.json"
    assert_output "Stop||local-mine.sh"
    ca sync --apply --only hooks
    assert_success
    ca unsync --only hooks
    assert_success
    run hook_cmds "$P/settings.json"
    assert_output "Stop||mine.sh"
}

@test "a hook the user already had in settings.json is not claimed by the move (#2630)" {
    old_sync "$P"
    add_hook "$P/settings.json" SessionStart "$EXT_SESSION"
    ca sync --apply --only hooks
    assert_success
    ca unsync --only hooks
    assert_success
    run hook_cmds "$P/settings.json"
    assert_line "SessionStart||$EXT_SESSION"
    refute_output --partial "ext-guard"
}

@test "setup keeps synced hooks in the accounts and in ~/.claude (#2630)" {
    ca sync --apply --only hooks
    assert_success
    add_hook "$P/settings.json" Notification "by-hand.sh"
    local d copy="_claude_ensure_settings_copy '$DOTFILES_ROOT/claude/settings.json'"
    for d in "$P" "$SRC"; do
        run_in_bash "$copy '$d/settings.json'"
        assert_success
        run hook_cmds "$d/settings.json"
        assert_line "PreToolUse|Write|Edit|$EXT_PRE"
        assert_line "SessionStart||$EXT_SESSION"
        assert_line --partial "post-bash-dispatch"
        # Not recorded: setup still resets it to the SSOT.
        refute_output --partial "by-hand.sh"
        [ "$(grep -c ext-guard "$d/settings.json")" -eq 1 ]
        run_in_bash "$copy '$d/settings.json'"
        assert_output --partial "up to date"
    done
    # Nothing pending afterwards, and unsync still takes them back.
    ca sync --only hooks
    assert_output --partial "personal: linked=0 skipped=0 conflict=0 plugin-dup=0 hooks=0 pruned=0"
    ca unsync --only hooks
    run hook_cmds "$P/settings.json"
    refute_output --partial "ext-"
}

@test "a recorded hook the SSOT adopted stays in settings.json when its record is dropped (#2630)" {
    local cmd
    cmd="$(jq -r '.hooks.Stop[0].hooks[0].command' "$DOTFILES_ROOT/claude/settings.json")"
    cp "$DOTFILES_ROOT/claude/settings.json" "$P/settings.json"
    jq -n --arg c "$cmd" '{hooks: [["Stop", "", $c]]}' >"$P/$MF"
    ca sync --apply --only hooks
    assert_success
    run hook_cmds "$P/settings.json"
    assert_line "Stop||$cmd"
    run cat "$P/$MF"
    refute_output --partial "gh_issue_flow_stop_guard"
}

@test "setup keeps a recorded prompt hook despite another broken manifest (#2630)" {
    printf '{"hooks": {"Stop": [{"hooks": [{"type": "prompt", "prompt": "p"}]}]}}\n' >"$SRC/settings.json"
    printf '{"hooks": [["Stop", "", "p"]]}\n' >"$P/$MF"
    printf '{broken' >"$K/$MF"
    run_in_bash "_claude_ensure_settings_copy '$DOTFILES_ROOT/claude/settings.json' '$SRC/settings.json'"
    assert_success
    run jq -e '[.hooks.Stop[].hooks[] | select(.type == "prompt")] | length == 1' "$SRC/settings.json"
    assert_success
}

@test "--help documents sync and unsync" {
    ca --help
    assert_success
    assert_output --partial "sync [--apply]"
    assert_output --partial "unsync"
}

@test "zsh: sourced sync applies and is idempotent" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
    local body="
        . '${DOTFILES_ROOT}/shell-common/tools/ux_lib/ux_lib.sh'
        . '${DOTFILES_ROOT}/shell-common/util/setup_mode_read.sh'
        . '${DOTFILES_ROOT}/shell-common/lib/skill_sources.sh'
        . '${DOTFILES_ROOT}/shell-common/tools/integrations/claude.sh'
        . '${DOTFILES_ROOT}/shell-common/tools/custom/lib/claude_accounts_sync.sh'
        claude_accounts_sync \"\$@\""
    run env WORKSPACE_ROOT="$WS" CLAUDE_ENABLED_ACCOUNTS="personal work" zsh -f -c "$body" zsh --apply
    assert_success
    [ "$(readlink "$K/skills/x")" = "$SRC/skills/x" ]
    [ "$(readlink "$K/agents/y.md")" = "$SRC/agents/y.md" ]
    [ ! -e "$K/skills/wsk" ]
    run hook_cmds "$K/settings.json"
    assert_line "PreToolUse|Write|Edit|$EXT_PRE"
    run env WORKSPACE_ROOT="$WS" CLAUDE_ENABLED_ACCOUNTS="personal work" zsh -f -c "$body" zsh --apply
    assert_success
    assert_output --partial "Nothing to do"
    assert_output --partial "work: linked=0 skipped=2 conflict=0 plugin-dup=0 hooks=0"
}

# --- rules: ~/.claude/rules/* (*.md files and whole dirs) into every account ---

# seed_rules — a.md and the sub/ dir are rules; b.txt and the dot-dir are not.
seed_rules() {
    mkdir -p "$SRC/rules/sub" "$SRC/rules/.git"
    printf '# a\n' >"$SRC/rules/a.md"
    printf 'not a rule\n' >"$SRC/rules/b.txt"
    printf '# c\n' >"$SRC/rules/sub/c.md"
}

@test "rules: dry-run plans *.md files and dirs, changes nothing" {
    seed_rules
    local before
    before="$(snap)"
    ca sync --only rules
    assert_success
    assert_output --partial "personal: linked=2"
    [ "$(snap)" = "$before" ]
    [ ! -e "$P/rules" ] && [ ! -e "$K/rules" ]
}

@test "rules: --apply links *.md and dirs, skips non-md and dot entries, records them" {
    seed_rules
    ca sync --apply
    assert_success
    local a
    for a in "$P" "$K"; do
        [ "$(readlink "$a/rules/a.md")" = "$SRC/rules/a.md" ]
        [ "$(readlink "$a/rules/sub")" = "$SRC/rules/sub" ]
        [ -f "$a/rules/sub/c.md" ]
        [ ! -e "$a/rules/b.txt" ] && [ ! -e "$a/rules/.git" ]
    done
    run python3 -c 'import json,sys; print(sorted(json.load(open(sys.argv[1]))["links"]))' "$P/$MF"
    assert_output "['agents/y.md', 'rules/a.md', 'rules/sub', 'skills/x']"
}

@test "rules: --only rules touches neither skills, agents nor hooks" {
    seed_rules
    ca sync --apply --only rules
    assert_success
    [ -L "$P/rules/a.md" ]
    [ ! -e "$P/skills" ] && [ ! -e "$P/agents" ] && [ ! -e "$K/settings.json" ]
    cmp "$P/settings.json" "$HOME/personal.orig.json"
}

@test "rules: a real file in the account rules/ is kept as a conflict" {
    seed_rules
    mkdir -p "$P/rules"
    printf 'mine\n' >"$P/rules/a.md"
    ca sync --apply --only rules
    assert_success
    assert_output --partial "real file/dir"
    assert_output --partial "conflict=1"
    [ ! -L "$P/rules/a.md" ] && [ "$(cat "$P/rules/a.md")" = mine ]
    [ -L "$K/rules/a.md" ]
}

@test "rules: a symlinked account rules/ dir is refused, never written through" {
    seed_rules
    mkdir -p "$HOME/shared-rules"
    ln -s "$HOME/shared-rules" "$P/rules"
    ca sync --apply --only rules
    assert_success
    assert_output --partial "refuse: $P/rules is a symlink"
    assert_output --partial "conflict=1"
    [ -z "$(ls -A "$HOME/shared-rules")" ]
    [ -L "$K/rules/a.md" ]
}

@test "rules: a rule gone from ~/.claude is pruned; unsync removes exactly the recorded links" {
    seed_rules
    ca sync --apply
    assert_success
    rm -f "$SRC/rules/a.md"
    ca sync
    assert_output --partial "would prune: $P/rules/a.md"
    ca sync --apply
    assert_success
    [ ! -L "$P/rules/a.md" ] && [ -L "$P/rules/sub" ]
    printf 'mine\n' >"$P/rules/manual.md"
    ca unsync --only rules
    assert_success
    [ ! -L "$P/rules/sub" ] && [ ! -L "$K/rules/sub" ]
    [ -f "$P/rules/manual.md" ]
    [ -L "$P/skills/x" ] && [ -L "$P/agents/y.md" ]
}

@test "rules: unsync never removes through an account rules/ later replaced by a symlink" {
    seed_rules
    ca sync --apply --only rules
    assert_success
    # The user swaps rules/ for their own fan-out dir holding an identical link.
    mkdir -p "$HOME/shared-rules"
    ln -s "$SRC/rules/a.md" "$HOME/shared-rules/a.md"
    rm -rf "$P/rules"
    ln -s "$HOME/shared-rules" "$P/rules"
    ca unsync --only rules
    assert_success
    [ -L "$HOME/shared-rules/a.md" ]
    [ ! -L "$K/rules/a.md" ]
}

@test "rules: a symlinked ~/.claude/rules source is still synced" {
    seed_rules
    mv "$SRC/rules" "$HOME/real-rules"
    ln -s "$HOME/real-rules" "$SRC/rules"
    ca sync --apply --only rules
    assert_success
    [ -L "$P/rules/a.md" ] && [ -f "$P/rules/a.md" ]
}

@test "rules: an account rules/ already linked to ~/.claude/rules is in sync, not a conflict" {
    seed_rules
    ln -s "$SRC/rules" "$P/rules"
    ca sync --apply --only rules
    assert_success
    refute_output --partial "refuse: $P/rules"
    assert_output --partial "personal: linked=0 skipped=0 conflict=0"
    [ -L "$K/rules/a.md" ]
}
