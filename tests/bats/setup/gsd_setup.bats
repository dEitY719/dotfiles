#!/usr/bin/env bats
# tests/bats/setup/gsd_setup.bats
# Coverage for gsd/setup.sh + gsd/uninstall.sh: soft-fail without a GSD
# install, idempotent skill/agent links and hook merge per account, never
# touching a foreign link, and uninstall removing only our own entries.
#
# A fake GSD install is created under the isolated $HOME/.claude.

load '../test_helper'

GSD_SETUP="${_BATS_REAL_DOTFILES_ROOT}/gsd/setup.sh"
GSD_UNINSTALL="${_BATS_REAL_DOTFILES_ROOT}/gsd/uninstall.sh"

setup() {
    setup_isolated_home
    SRC="$HOME/.claude"
    mkdir -p "$SRC/skills/gsd-explore" "$SRC/skills/gsd-help" "$SRC/skills/other" "$SRC/agents"
    touch "$SRC/skills/gsd-explore/SKILL.md" "$SRC/agents/gsd-planner.md" "$SRC/agents/other.md"
    cat >"$SRC/settings.json" <<'JSON'
{
  "statusLine": {"type": "command", "command": "/x/hooks/gsd-statusline.js"},
  "hooks": {
    "PreToolUse": [
      {"matcher": "Bash", "hooks": [{"type": "command", "command": "/own/guard.py"}]},
      {"matcher": "Write|Edit", "hooks": [{"type": "command", "command": "node /x/hooks/gsd-prompt-guard.js", "timeout": 5}]}
    ],
    "SessionStart": [
      {"hooks": [{"type": "command", "command": "bash /x/hooks/gsd-session-state.sh"}]}
    ]
  }
}
JSON
    mkdir -p "$HOME/.claude-work" "$HOME/.claude-work1"
    printf '{"model": "opus", "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "/mine.sh"}]}]}}\n' \
        >"$HOME/.claude-work/settings.local.json"
}

teardown() {
    teardown_isolated_home
}

gsd_cmds() {
    python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(sorted(h["command"] for g in d.get("hooks",{}).values() for x in g for h in x["hooks"]))' "$1"
}

@test "setup: missing GSD install warns with install hint and exits 0" {
    rm -r "$SRC/skills/gsd-explore"
    run bash "$GSD_SETUP"
    assert_success
    assert_output --partial "npx get-shit-done-cc@latest"
    [ ! -e "$HOME/.claude-work/skills" ]
}

@test "setup: links gsd skills and agents only, skips missing account dirs" {
    run bash "$GSD_SETUP"
    assert_success
    assert_output --partial "work: skills 2 linked (2 new), agents 1 linked (1 new), hooks added 2"
    [ "$(readlink "$HOME/.claude-work1/skills/gsd-help")" = "$SRC/skills/gsd-help" ]
    [ "$(readlink "$HOME/.claude-work1/agents/gsd-planner.md")" = "$SRC/agents/gsd-planner.md" ]
    [ ! -e "$HOME/.claude-work1/skills/other" ]
    [ ! -e "$HOME/.claude-work1/agents/other.md" ]
    [ ! -e "$HOME/.claude-personal" ]
}

@test "setup: merges only gsd hooks into settings.local.json, keeps other keys" {
    run bash "$GSD_SETUP"
    assert_success
    local f="$HOME/.claude-work/settings.local.json"
    run gsd_cmds "$f"
    assert_output "['/mine.sh', 'bash /x/hooks/gsd-session-state.sh', 'node /x/hooks/gsd-prompt-guard.js']"
    [ "$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["model"], "statusLine" in d)' "$f")" = "opus False" ]
    [ -f "$f.gsd.bak" ]
    # An account without settings.local.json gets one with just the hooks.
    run gsd_cmds "$HOME/.claude-work1/settings.local.json"
    assert_output "['bash /x/hooks/gsd-session-state.sh', 'node /x/hooks/gsd-prompt-guard.js']"
}

@test "setup: second run changes nothing" {
    run bash "$GSD_SETUP"
    assert_success
    local before after
    before=$(cd "$HOME" && find .claude-work .claude-work1 -exec ls -ld --time-style=+%s.%N {} + | sort | md5sum)
    run bash "$GSD_SETUP"
    assert_success
    assert_output --partial "work1: skills 2 linked (0 new), agents 1 linked (0 new), hooks unchanged"
    after=$(cd "$HOME" && find .claude-work .claude-work1 -exec ls -ld --time-style=+%s.%N {} + | sort | md5sum)
    [ "$before" = "$after" ]
}

@test "setup: foreign link and real dir are left alone" {
    mkdir -p "$HOME/.claude-work/skills/gsd-help" "$HOME/.claude-work1/skills"
    ln -s /nonexistent "$HOME/.claude-work1/skills/gsd-explore"
    run bash "$GSD_SETUP"
    assert_success
    [ -d "$HOME/.claude-work/skills/gsd-help" ] && [ ! -L "$HOME/.claude-work/skills/gsd-help" ]
    [ "$(readlink "$HOME/.claude-work1/skills/gsd-explore")" = "/nonexistent" ]
    assert_output --partial "work1: skills 1 linked (1 new)"
}

@test "setup: internal mode skips account steps" {
    echo internal >"$HOME/.dotfiles-setup-mode"
    run bash "$GSD_SETUP"
    assert_success
    [ ! -e "$HOME/.claude-work/skills" ]
    [ ! -e "$HOME/.claude-work1/settings.local.json" ]
}

@test "uninstall: removes only own links and gsd hooks" {
    run bash "$GSD_SETUP"
    assert_success
    ln -s /nonexistent "$HOME/.claude-work/skills/gsd-foreign"
    run bash "$GSD_UNINSTALL"
    assert_success
    [ ! -e "$HOME/.claude-work/skills/gsd-help" ] && [ ! -L "$HOME/.claude-work/skills/gsd-help" ]
    [ ! -L "$HOME/.claude-work/agents/gsd-planner.md" ]
    [ "$(readlink "$HOME/.claude-work/skills/gsd-foreign")" = "/nonexistent" ]
    [ -f "$SRC/skills/gsd-explore/SKILL.md" ]
    run gsd_cmds "$HOME/.claude-work/settings.local.json"
    assert_output "['/mine.sh']"
    run python3 -c 'import json,sys; print(json.load(open(sys.argv[1])))' "$HOME/.claude-work1/settings.local.json"
    assert_output "{}"
}
