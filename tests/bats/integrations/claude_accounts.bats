#!/usr/bin/env bats
# tests/bats/integrations/claude_accounts.bats
# Verify multi-account env vars and helper functions.

load '../test_helper'

setup() {
    setup_isolated_home
    # The developer's own CLAUDE_ACCOUNT_EMAIL_<acct> exports would otherwise
    # leak into run_in_bash and turn the "no mapping" cases into mismatches.
    unset "${!CLAUDE_ACCOUNT_EMAIL_@}"
}

teardown() {
    teardown_isolated_home
}

# ---------- Task 1: env defaults ----------

@test "bash: CLAUDE_DEFAULT_ACCOUNT defaults to personal" {
    run_in_bash 'echo "$CLAUDE_DEFAULT_ACCOUNT"'
    assert_success
    assert_output "personal"
}

@test "bash: CLAUDE_ENABLED_ACCOUNTS defaults to 'personal work work1' (external mode)" {
    run_in_bash 'echo "$CLAUDE_ENABLED_ACCOUNTS"'
    assert_success
    assert_output "personal work work1"
}

@test "zsh: CLAUDE_DEFAULT_ACCOUNT defaults to personal" {
    run_in_zsh 'echo "$CLAUDE_DEFAULT_ACCOUNT"'
    assert_success
    assert_output "personal"
}

@test "zsh: CLAUDE_ENABLED_ACCOUNTS defaults to 'personal work work1' (external mode)" {
    run_in_zsh 'echo "$CLAUDE_ENABLED_ACCOUNTS"'
    assert_success
    assert_output "personal work work1"
}

@test "bash: internal setup-mode → CLAUDE_ENABLED_ACCOUNTS='work'" {
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    run_in_bash 'echo "$CLAUDE_DEFAULT_ACCOUNT|$CLAUDE_ENABLED_ACCOUNTS"'
    assert_success
    assert_output "work|work"
}

@test "bash: stale CLAUDE_ENABLED_ACCOUNTS is overwritten by setup-mode default" {
    # Regression for the d36ac3a stale-env trap: ${VAR:-default} preserved
    # a previously-exported value across shell re-init. Setup-mode must win.
    run_in_bash 'export CLAUDE_ENABLED_ACCOUNTS="stale leftover"; source "${DOTFILES_ROOT}/shell-common/env/claude.sh"; echo "$CLAUDE_ENABLED_ACCOUNTS"'
    assert_success
    assert_output "personal work work1"
}

@test "bash: claude.local.sh exports win over claude.sh defaults" {
    # Avoid writing into the real repo (unprecedented in this codebase and
    # gitignored so a leak is invisible). Stage the override under the
    # isolated $HOME instead — torn down by teardown_isolated_home.
    cat > "$HOME/claude.local.sh" <<'LOCAL'
export CLAUDE_DEFAULT_ACCOUNT="work"
export CLAUDE_ENABLED_ACCOUNTS="work"
LOCAL

    run_in_bash '. "$HOME/claude.local.sh"; echo "$CLAUDE_DEFAULT_ACCOUNT|$CLAUDE_ENABLED_ACCOUNTS"'
    assert_success
    assert_output "work|work"
}

# ---------- Task 3: _claude_resolve_account ----------

@test "bash: resolve personal returns ~/.claude-personal" {
    run_in_bash '_claude_resolve_account personal'
    assert_success
    assert_output "$HOME/.claude-personal"
}

@test "bash: resolve work returns ~/.claude-work" {
    run_in_bash '_claude_resolve_account work'
    assert_success
    assert_output "$HOME/.claude-work"
}

@test "bash: resolve unknown account returns non-zero" {
    run_in_bash '_claude_resolve_account xyz'
    assert_failure
    refute_output --partial "/"
}

@test "bash: resolve --list-all returns same as --list (deprecated alias, issue #568)" {
    run_in_bash '_claude_resolve_account --list-all | tr "\n" " "'
    assert_success
    assert_output "personal work work1 "
}

@test "bash: resolve --list returns ENABLED accounts only (default)" {
    run_in_bash '_claude_resolve_account --list | tr "\n" " "'
    assert_success
    assert_output "personal work work1 "
}

@test "bash: resolve --list filters by CLAUDE_ENABLED_ACCOUNTS=work" {
    run_in_bash 'CLAUDE_ENABLED_ACCOUNTS="work" _claude_resolve_account --list | tr "\n" " "'
    assert_success
    assert_output "work "
}

@test "zsh: resolve --list works under zsh (POSIX parity smoke test)" {
    run_in_zsh '_claude_resolve_account --list | tr "\n" " "'
    assert_success
    assert_output "personal work work1 "
}

# ---------- issue #568: convention-based dispatcher ----------

@test "bash: resolve work1 returns ~/.claude-work1 when ENABLED contains work1" {
    run_in_bash 'CLAUDE_ENABLED_ACCOUNTS="personal work work1" _claude_resolve_account work1'
    assert_success
    assert_output "$HOME/.claude-work1"
}

@test "bash: resolve work1 fails when ENABLED omits it" {
    # Issue #568 added work1 to the default ENABLED list, so a bare
    # `_claude_resolve_account work1` succeeds. Override ENABLED to
    # restore the original test premise: dispatcher must reject any
    # name not present in the active list.
    run_in_bash 'CLAUDE_ENABLED_ACCOUNTS="personal work" _claude_resolve_account work1'
    assert_failure
    refute_output --partial "/"
}

@test "bash: resolve --list includes work1 when ENABLED contains work1" {
    run_in_bash 'CLAUDE_ENABLED_ACCOUNTS="personal work work1" _claude_resolve_account --list | tr "\n" " "'
    assert_success
    assert_output "personal work work1 "
}

@test "bash: resolve rejects uppercase name (Work)" {
    run_in_bash 'CLAUDE_ENABLED_ACCOUNTS="Work" _claude_resolve_account Work'
    assert_failure
    refute_output --partial "/"
}

@test "bash: resolve rejects digit-leading name (1work)" {
    run_in_bash 'CLAUDE_ENABLED_ACCOUNTS="1work" _claude_resolve_account 1work'
    assert_failure
    refute_output --partial "/"
}

@test "bash: resolve rejects special-char name (foo\$bar)" {
    run_in_bash 'CLAUDE_ENABLED_ACCOUNTS="foo\$bar" _claude_resolve_account "foo\$bar"'
    assert_failure
    refute_output --partial "/"
}

@test "bash: resolve --list silently skips invalid tokens in ENABLED" {
    run_in_bash 'CLAUDE_ENABLED_ACCOUNTS="personal Work work" _claude_resolve_account --list | tr "\n" " "'
    assert_success
    assert_output "personal work "
}

@test "zsh: resolve work1 routes under zsh (POSIX parity)" {
    run_in_zsh 'CLAUDE_ENABLED_ACCOUNTS="personal work work1" _claude_resolve_account work1'
    assert_success
    assert_output "$HOME/.claude-work1"
}

@test "bash: resolve --list does NOT infinite-recurse on flag-shaped ENABLED token (PR #569 review)" {
    # Regression: an earlier draft of the --list branch called
    # _claude_resolve_account recursively, which would loop forever if
    # CLAUDE_ENABLED_ACCOUNTS happened to contain --list / --list-all.
    # The inline-validation rewrite must drop such tokens silently.
    run_in_bash 'CLAUDE_ENABLED_ACCOUNTS="personal --list work" _claude_resolve_account --list | tr "\n" " "'
    assert_success
    assert_output "personal work "
}

@test "bash: resolve --list survives empty ENABLED under set -u (PR #569 review)" {
    # Regression for the ${VAR:-} hardening — calling --list without
    # CLAUDE_ENABLED_ACCOUNTS exported must not abort under set -u.
    run_in_bash 'unset CLAUDE_ENABLED_ACCOUNTS; set -u; _claude_resolve_account --list'
    assert_success
    assert_output ""
}

# ---------- Task 4: ensure helpers (idempotency) ----------

@test "bash: _claude_ensure_symlink creates new symlink" {
    mkdir -p "$HOME/src" "$HOME/tgt-dir"
    touch "$HOME/src/file.txt"
    run_in_bash "_claude_ensure_symlink '$HOME/src/file.txt' '$HOME/tgt-dir/link'"
    assert_success
    [ -L "$HOME/tgt-dir/link" ]
}

@test "bash: _claude_ensure_symlink is idempotent (already correct)" {
    mkdir -p "$HOME/src" "$HOME/tgt-dir"
    touch "$HOME/src/file.txt"
    ln -s "$HOME/src/file.txt" "$HOME/tgt-dir/link"
    run_in_bash "_claude_ensure_symlink '$HOME/src/file.txt' '$HOME/tgt-dir/link'"
    assert_success
    # dotfiles_ensure_link is a silent no-op on an already-correct link (#2138).
    refute_output --partial "symlink:"
    [ "$(readlink "$HOME/tgt-dir/link")" = "$HOME/src/file.txt" ]
}

@test "bash: _claude_ensure_symlink backs up regular file collision" {
    mkdir -p "$HOME/src" "$HOME/tgt-dir"
    touch "$HOME/src/file.txt"
    echo "old" > "$HOME/tgt-dir/link"
    run_in_bash "_claude_ensure_symlink '$HOME/src/file.txt' '$HOME/tgt-dir/link'"
    assert_success
    [ -L "$HOME/tgt-dir/link" ]
    # Latest-only fixed suffix (#806, #2130): <name>.original, no timestamp.
    grep -q "old" "$HOME/tgt-dir/link.original"
    ! ls "$HOME/tgt-dir/" | grep -qE "link-[0-9]{14}-original" || return 1
}

# ---------- Task 5: account setup ----------

@test "bash: _claude_account_setup_one creates directory-level symlinks (issue #575 → #707)" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude-shared/plugins"

    run_in_bash "_claude_account_setup_one personal '$HOME/.claude-personal'"
    assert_success

    # settings.json is a real-file copy of the SSOT since #940 — a symlink
    # would let /model write through into the tracked dotfiles file (#924).
    [ -f "$HOME/.claude-personal/settings.json" ]
    [ ! -L "$HOME/.claude-personal/settings.json" ]
    cmp -s "${DOTFILES_ROOT}/claude/settings.json" "$HOME/.claude-personal/settings.json"
    [ -L "$HOME/.claude-personal/statusline-command.sh" ]
    [ -L "$HOME/.claude-personal/plugins" ]
    [ -L "$HOME/.claude-personal/projects/GLOBAL/memory" ]
    # CLAUDE.md is a directory-entry symlink to the global-instructions SSOT (#1115).
    [ -L "$HOME/.claude-personal/CLAUDE.md" ]
    [ "$(readlink "$HOME/.claude-personal/CLAUDE.md")" = "${DOTFILES_ROOT}/claude/CLAUDE.md" ]
    # keybindings.json rides the same SSOT-symlink lane (Ctrl+J → chat:sendNow).
    [ -L "$HOME/.claude-personal/keybindings.json" ]
    [ "$(readlink "$HOME/.claude-personal/keybindings.json")" = "${DOTFILES_ROOT}/claude/keybindings.json" ]
    # docs/ is still a single directory-level symlink (#575). skills/ was
    # promoted to a real directory of per-entry symlinks by #707, F-8 so
    # a private overlay can be layered into the same target dir.
    [ -d "$HOME/.claude-personal/skills" ]
    [ ! -L "$HOME/.claude-personal/skills" ]
    [ -L "$HOME/.claude-personal/docs" ]
    [ "$(readlink "$HOME/.claude-personal/docs")" = "${DOTFILES_ROOT}/claude/docs" ]
    # settings.local.json is intentionally a per-PC hand-created regular
    # file (#584) — never a dotfiles symlink.
    [ ! -L "$HOME/.claude-personal/settings.local.json" ]
}

@test "bash: _claude_ensure_settings_copy converts a legacy settings.json symlink to a real file (#940)" {
    mkdir -p "$HOME/.claude-personal"
    ln -s "${DOTFILES_ROOT}/claude/settings.json" "$HOME/.claude-personal/settings.json"

    run_in_bash "_claude_ensure_settings_copy '${DOTFILES_ROOT}/claude/settings.json' '$HOME/.claude-personal/settings.json'"
    assert_success

    [ -f "$HOME/.claude-personal/settings.json" ]
    [ ! -L "$HOME/.claude-personal/settings.json" ]
    cmp -s "${DOTFILES_ROOT}/claude/settings.json" "$HOME/.claude-personal/settings.json"
}

# _settings_copy — run _claude_ensure_settings_copy for the personal account and
# print the migration counter the setup summary uses.
_settings_copy() {
    run_in_bash "SETUP_MIGRATIONS=0; _claude_ensure_settings_copy '${DOTFILES_ROOT}/claude/settings.json' '$HOME/.claude-personal/settings.json'; echo \"rc=\$? migrations=\$SETUP_MIGRATIONS\""
}

@test "bash: _claude_ensure_settings_copy keeps the /model choice in the live settings.json (#2493)" {
    mkdir -p "$HOME/.claude-personal"
    # Stale copy (SSOT key missing) + personal model key, next to a local-only plugin (#1070).
    jq 'del(.hooks) | .model = "opus" | .enabledPlugins["mine@mp"] = true' "${DOTFILES_ROOT}/claude/settings.json" \
        > "$HOME/.claude-personal/settings.json"

    _settings_copy
    assert_output --partial "rc=0 migrations=0"

    # SSOT content is refreshed; the model stays where Claude Code reads it.
    [ "$(jq -S 'del(.model, .enabledPlugins["mine@mp"])' "$HOME/.claude-personal/settings.json")" = \
        "$(jq -S . "${DOTFILES_ROOT}/claude/settings.json")" ]
    [ "$(jq -r '.model' "$HOME/.claude-personal/settings.json")" = "opus" ]
    [ "$(jq -r '.enabledPlugins["mine@mp"]' "$HOME/.claude-personal/settings.json")" = "true" ]
    [ ! -e "$HOME/.claude-personal/settings.local.json" ]

    _settings_copy
    assert_output --partial "up to date"
}

@test "bash: _claude_ensure_settings_copy moves a settings.local.json model into settings.json once (#2493)" {
    mkdir -p "$HOME/.claude-personal"
    _live="$HOME/.claude-personal/settings.json"
    _local="$HOME/.claude-personal/settings.local.json"
    for _case in missing symlink same; do
        rm -f "$_live"
        case "$_case" in
        symlink) ln -s "${DOTFILES_ROOT}/claude/settings.json" "$_live" ;;
        same) cp "${DOTFILES_ROOT}/claude/settings.json" "$_live" ;;
        esac
        printf '{"model":"opus","env":{"A":"b"}}\n' > "$_local"
        chmod 600 "$_local"

        _settings_copy
        assert_output --partial "rc=0 migrations=1"
        [ ! -L "$_live" ]
        [ "$(jq -r '.model' "$_live")" = "opus" ]
        [ "$(jq -c . "$_local")" = '{"env":{"A":"b"}}' ]
        [ "$(stat -c %a "$_local")" = "600" ]
    done

    # A later `/model default` (key removed) is not undone by the next setup.
    jq 'del(.model)' "$_live" > "$_live.new" && mv "$_live.new" "$_live"
    _settings_copy
    assert_output --partial "migrations=0"
    [ "$(jq 'has("model")' "$_live")" = "false" ]
}

@test "bash: _claude_ensure_settings_copy lets the live model win over settings.local.json (#2493)" {
    mkdir -p "$HOME/.claude-personal"
    printf '{"model":"opus"}\n' > "$HOME/.claude-personal/settings.json"
    printf '{"model":"haiku"}\n' > "$HOME/.claude-personal/settings.local.json"

    _settings_copy
    assert_output --partial "rc=0 migrations=1"
    [ "$(jq -r '.model' "$HOME/.claude-personal/settings.json")" = "opus" ]
    [ "$(jq -c . "$HOME/.claude-personal/settings.local.json")" = '{}' ]
}

@test "bash: _claude_ensure_settings_copy keeps both files when the model merge fails (#2493)" {
    mkdir -p "$HOME/.claude-personal" "$HOME/ssot"
    printf '{broken' > "$HOME/ssot/settings.json"
    printf '{"model":"opus"}\n' > "$HOME/.claude-personal/settings.json"
    printf '{"model":"haiku"}\n' > "$HOME/.claude-personal/settings.local.json"

    run_in_bash "_claude_ensure_settings_copy '$HOME/ssot/settings.json' '$HOME/.claude-personal/settings.json'"
    assert_failure
    [ "$(jq -r '.model' "$HOME/.claude-personal/settings.json")" = "opus" ]
    [ "$(jq -r '.model' "$HOME/.claude-personal/settings.local.json")" = "haiku" ]
}

@test "bash: _claude_ensure_settings_copy keeps a settings.json symlink when the model merge fails (#2630)" {
    mkdir -p "$HOME/.claude-personal" "$HOME/ssot"
    printf '{broken' > "$HOME/ssot/settings.json"
    ln -s "${DOTFILES_ROOT}/claude/settings.json" "$HOME/.claude-personal/settings.json"
    printf '{"model":"opus"}\n' > "$HOME/.claude-personal/settings.local.json"

    run_in_bash "_claude_ensure_settings_copy '$HOME/ssot/settings.json' '$HOME/.claude-personal/settings.json'"
    assert_failure
    [ -e "$HOME/.claude-personal/settings.json" ]
    [ "$(jq -r '.model' "$HOME/.claude-personal/settings.local.json")" = "opus" ]
}

@test "bash: _claude_ensure_settings_copy leaves a symlinked settings.local.json model alone (#2630)" {
    mkdir -p "$HOME/.claude-personal"
    printf '{"model":"opus"}\n' > "$HOME/linked-local.json"
    ln -s "$HOME/linked-local.json" "$HOME/.claude-personal/settings.local.json"

    _settings_copy
    assert_output --partial "rc=0 migrations=0"
    [ "$(jq 'has("model")' "$HOME/.claude-personal/settings.json")" = "false" ]
    [ "$(jq -r '.model' "$HOME/linked-local.json")" = "opus" ]
}

@test "bash: _claude_ensure_settings_copy backs up a file whose synced hooks it cannot read (#2630)" {
    mkdir -p "$HOME/.claude-personal"
    printf '{"hooks": {"Stop": "bad"}}\n' > "$HOME/.claude-personal/settings.json"
    printf '{"hooks": [["Stop", "", "ext.sh"]]}\n' > "$HOME/.claude-personal/.claude-accounts-sync.json"

    _settings_copy
    assert_output --partial "rc=0"
    assert_output --partial "settings.json.bak-setup"
    [ "$(jq -r '.hooks.Stop' "$HOME/.claude-personal/settings.json.bak-setup")" = "bad" ]
}

@test "bash: _claude_ensure_settings_copy leaves an existing settings.json alone without jq (#2736)" {
    mkdir -p "$HOME/.claude-personal"
    printf '{"model":"opus"}\n' > "$HOME/.claude-personal/settings.json"

    run_in_bash "command() { [ \"\$2\" != jq ] && builtin command \"\$@\"; }; jq() { return 127; }; _claude_ensure_settings_copy '${DOTFILES_ROOT}/claude/settings.json' '$HOME/.claude-personal/settings.json'; echo \"rc=\$?\""
    assert_output --partial "rc=0"
    assert_output --partial "jq 없음"
    [ "$(cat "$HOME/.claude-personal/settings.json")" = '{"model":"opus"}' ]
}

@test "bash: _claude_ensure_settings_copy keeps the old settings.json when the copy fails (#2630)" {
    mkdir -p "$HOME/.claude-personal"
    ln -s "${DOTFILES_ROOT}/claude/settings.json" "$HOME/.claude-personal/settings.json"

    run_in_bash "cp() { return 1; }; _claude_ensure_settings_copy '${DOTFILES_ROOT}/claude/settings.json' '$HOME/.claude-personal/settings.json'"
    assert_failure
    [ -e "$HOME/.claude-personal/settings.json" ]
    run find "$HOME/.claude-personal" -name 'settings.json.*'
    assert_output ""
}

@test "bash: _claude_ensure_settings_copy takes no model or plugin through a settings.json symlink (#2630)" {
    mkdir -p "$HOME/.claude-personal"
    printf '{"model":"opus","enabledPlugins":{"stale@mp":true}}\n' > "$HOME/old-ssot.json"
    ln -s "$HOME/old-ssot.json" "$HOME/.claude-personal/settings.json"

    _settings_copy
    assert_output --partial "rc=0"
    [ ! -L "$HOME/.claude-personal/settings.json" ]
    cmp -s "${DOTFILES_ROOT}/claude/settings.json" "$HOME/.claude-personal/settings.json"
    [ "$(jq -r '.model' "$HOME/old-ssot.json")" = "opus" ]
}

@test "bash: _claude_ensure_settings_copy removes a dangling settings.local.json symlink (#940)" {
    mkdir -p "$HOME/.claude-personal"
    ln -s "/tmp/torn-down-worktree-DOES-NOT-EXIST/claude/settings.local.json" \
        "$HOME/.claude-personal/settings.local.json"

    run_in_bash "_claude_ensure_settings_copy '${DOTFILES_ROOT}/claude/settings.json' '$HOME/.claude-personal/settings.json'"
    assert_success

    [ ! -L "$HOME/.claude-personal/settings.local.json" ]
    [ ! -e "$HOME/.claude-personal/settings.local.json" ]
}

@test "bash: _claude_ensure_settings_copy is idempotent (second run reports up to date)" {
    mkdir -p "$HOME/.claude-personal"

    run_in_bash "
        _claude_ensure_settings_copy '${DOTFILES_ROOT}/claude/settings.json' '$HOME/.claude-personal/settings.json' >/dev/null 2>&1
        _claude_ensure_settings_copy '${DOTFILES_ROOT}/claude/settings.json' '$HOME/.claude-personal/settings.json'
    "
    assert_success
    assert_output --partial "up to date"
}

@test "bash: _claude_ensure_settings_copy preserves local-only enabledPlugins across a re-copy (#1070)" {
    mkdir -p "$HOME/.claude-personal"
    # Simulate the CLI having written a local-only plugin enable into the
    # account real file: SSOT's 3 entries + one extra not committed to SSOT.
    jq '.enabledPlugins["local-only-demo@demo-marketplace"] = true' \
        "${DOTFILES_ROOT}/claude/settings.json" \
        > "$HOME/.claude-personal/settings.json"

    run_in_bash "_claude_ensure_settings_copy '${DOTFILES_ROOT}/claude/settings.json' '$HOME/.claude-personal/settings.json'"
    assert_success

    # The local-only entry survives the SSOT re-copy...
    [ "$(jq -r '.enabledPlugins["local-only-demo@demo-marketplace"]' \
        "$HOME/.claude-personal/settings.json")" = "true" ]
    # ...and the SSOT-committed entries are still present (no regression).
    [ "$(jq -r '.enabledPlugins["superpowers@claude-plugins-official"]' \
        "$HOME/.claude-personal/settings.json")" = "true" ]
}

@test "bash: _claude_ensure_settings_copy lets SSOT win on conflicting enabledPlugins keys (#1070)" {
    mkdir -p "$HOME/.claude-personal"
    # Local file disables a plugin that the SSOT enables → SSOT must win.
    jq '.enabledPlugins["superpowers@claude-plugins-official"] = false' \
        "${DOTFILES_ROOT}/claude/settings.json" \
        > "$HOME/.claude-personal/settings.json"

    run_in_bash "_claude_ensure_settings_copy '${DOTFILES_ROOT}/claude/settings.json' '$HOME/.claude-personal/settings.json'"
    assert_success

    [ "$(jq -r '.enabledPlugins["superpowers@claude-plugins-official"]' \
        "$HOME/.claude-personal/settings.json")" = "true" ]
}

@test "bash: _claude_ensure_settings_copy keeps SSOT false for a plugin the local manifest does not list (#2594)" {
    mkdir -p "$HOME/.claude-personal" "$HOME/ssot/plugin"
    echo '{"enabledPlugins":{"codex@openai-codex":false,"other@mp":false,"on@mp":true}}' >"$HOME/ssot/settings.json"
    echo '{"plugins":["codex@openai-codex","on@mp"]}' >"$HOME/ssot/plugin/plugins.local.json"
    echo '{"enabledPlugins":{"codex@openai-codex":true,"other@mp":true,"on@mp":false}}' >"$HOME/.claude-personal/settings.json"

    run_in_bash "_claude_ensure_settings_copy '$HOME/ssot/settings.json' '$HOME/.claude-personal/settings.json'"
    assert_success

    # Only the listed plugin's `true` survives; an SSOT `true` still wins over the account.
    [ "$(jq -c '.enabledPlugins' "$HOME/.claude-personal/settings.json")" = \
        '{"codex@openai-codex":true,"other@mp":false,"on@mp":true}' ]
}

@test "bash: _claude_ensure_settings_copy still preserves local-only plugins when the local manifest is malformed (#2594)" {
    mkdir -p "$HOME/.claude-personal" "$HOME/ssot/plugin"
    echo '{"enabledPlugins":{"a@mp":false}}' >"$HOME/ssot/settings.json"
    echo '{broken' >"$HOME/ssot/plugin/plugins.local.json"
    echo '{"enabledPlugins":{"a@mp":true,"mine@mp":true}}' >"$HOME/.claude-personal/settings.json"

    run_in_bash "_claude_ensure_settings_copy '$HOME/ssot/settings.json' '$HOME/.claude-personal/settings.json'"
    assert_success

    [ "$(jq -c '.enabledPlugins' "$HOME/.claude-personal/settings.json")" = '{"a@mp":false,"mine@mp":true}' ]
}

# The #2594 exception reads only plugins.local.json, but restore.sh also enables
# the tracked contract: an overlap here would bring the disable/enable loop back.
@test "SSOT settings.json disables no plugin from the tracked plugins.json contract (#2594)" {
    run jq -rn --slurpfile ssot "${DOTFILES_ROOT}/claude/settings.json" \
        --slurpfile contract "${DOTFILES_ROOT}/claude/plugin/plugins.json" \
        '$contract[0].plugins[] | select($ssot[0].enabledPlugins[.] == false)'
    assert_success
    assert_output ""
}

@test "bash: _claude_ensure_settings_copy re-projects skills-map skillOverrides from state (#2488)" {
    mkdir -p "$HOME/.claude-personal"
    cp "${DOTFILES_ROOT}/claude/settings.json" "$HOME/.claude-personal/settings.json"
    # Stub engine at the PATH link (#2502): the real engine is tested in
    # dEitY719/claudecode-mods; this only checks dotfiles calls `project`.
    mkdir -p "$HOME/.local/bin"
    printf '%s\n' 'import os, sys' \
        'open(os.path.expanduser("~/skills-map-calls"), "a").write(" ".join(sys.argv[1:]) + " cfg=" + os.environ["CLAUDE_CONFIG_DIR"] + "\n")' \
        'print("projected 1")' > "$HOME/.local/bin/skills-map"

    run_in_bash "_claude_ensure_settings_copy '${DOTFILES_ROOT}/claude/settings.json' '$HOME/.claude-personal/settings.json'"
    assert_success
    assert_output --partial "skills-map: projected 1"

    [ "$(cat "$HOME/skills-map-calls")" = "project cfg=$HOME/.claude-personal" ]
    # SSOT keys still present; the tracked SSOT itself never carries skillOverrides
    [ "$(jq -r '.enabledPlugins["superpowers@claude-plugins-official"]' "$HOME/.claude-personal/settings.json")" = "true" ]
    [ "$(jq -r 'has("skillOverrides")' "${DOTFILES_ROOT}/claude/settings.json")" = "false" ]
}

@test "bash: _claude_ensure_settings_copy stays byte-identical to SSOT when no local-only plugins (#1070)" {
    mkdir -p "$HOME/.claude-personal"
    # No extra entries → the merge is a no-op and the copy is exact (keeps
    # the cmp idempotency gate working for the common case).
    cp "${DOTFILES_ROOT}/claude/settings.json" "$HOME/.claude-personal/settings.json"

    run_in_bash "_claude_ensure_settings_copy '${DOTFILES_ROOT}/claude/settings.json' '$HOME/.claude-personal/settings.json'"
    assert_success

    cmp -s "${DOTFILES_ROOT}/claude/settings.json" "$HOME/.claude-personal/settings.json"
}

@test "bash: _claude_account_setup_one unmounts a legacy bind mount on skills (issue #575 migration)" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude-shared/plugins"
    # Simulate a Home-PC that came up under the #287 bind-mount layout:
    # ~/.claude-personal/skills/ exists as a real (would-be-mounted) dir.
    mkdir -p "$HOME/.claude-personal/skills"

    fake_bin="$HOME/fake-bin"
    mkdir -p "$fake_bin"
    cat > "$fake_bin/findmnt" <<SH
#!/usr/bin/env bash
[ "\$1" = "$HOME/.claude-personal/skills" ] && exit 0
exit 1
SH
    chmod +x "$fake_bin/findmnt"
    cat > "$fake_bin/sudo" <<'SH'
#!/usr/bin/env bash
if [ "$1" = "umount" ]; then
    printf '%s\n' "$2" >> "$HOME/fake-umount.log"
    rmdir -- "$2" 2>/dev/null || true
    exit 0
fi
exit 1
SH
    chmod +x "$fake_bin/sudo"

    run_in_bash "export PATH=\"$fake_bin:\$PATH\"; _claude_account_setup_one personal '$HOME/.claude-personal'"
    assert_success
    assert_output --partial "bind-mount detected at $HOME/.claude-personal/skills"
    # #707, F-8: post-unmount the slot is a real directory of per-entry
    # symlinks, not a single dir-symlink. The umount log still records
    # the legacy bind-mount path that was unmounted.
    [ -d "$HOME/.claude-personal/skills" ]
    [ ! -L "$HOME/.claude-personal/skills" ]
    grep -qF "$HOME/.claude-personal/skills" "$HOME/fake-umount.log"
}

@test "bash: claude_accounts_init creates only ENABLED account dirs" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"

    run_in_bash 'CLAUDE_ENABLED_ACCOUNTS="work" CLAUDE_SKIP_BIND_MOUNT=1 claude_accounts_init'
    assert_success

    [ ! -d "$HOME/.claude-personal" ]
    [ -d "$HOME/.claude-work" ]
    [ -d "$HOME/.claude" ]
    [ -d "$HOME/.claude-shared/plugins" ]
}

@test "bash: claude_accounts_init refuses if ~/.claude/ has unmigrated data" {
    # Use a real user-data artifact (.credentials.json), not a random file.
    # The guard intentionally ignores empty bind-mount leftovers like skills/.
    mkdir -p "$HOME/.claude"
    echo '{"fake":"creds"}' > "$HOME/.claude/.credentials.json"

    run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 claude_accounts_init'
    assert_failure
    assert_output --partial "claude-accounts migrate"
}

@test "bash: claude_accounts_init treats ~/.claude-work1 as 'already migrated' when work1 is ENABLED (issue #568)" {
    # Convention-based refactor: the migration guard must iterate
    # CLAUDE_ENABLED_ACCOUNTS, not a hardcoded personal/work pair.
    # Otherwise adding work1 to ENABLED would re-trigger the migrate
    # prompt every shell startup.
    mkdir -p "$HOME/.claude" "$HOME/.claude-work1"
    echo '{"fake":"creds"}' > "$HOME/.claude/.credentials.json"

    run_in_bash 'CLAUDE_ENABLED_ACCOUNTS="personal work work1" CLAUDE_SKIP_BIND_MOUNT=1 claude_accounts_init'
    assert_success
    refute_output --partial "claude-accounts migrate"
}

@test "bash: claude_accounts_init tolerates empty skills/docs leftovers" {
    # Real Home-PC scenario: user unmounted bind mounts, leaving empty dirs.
    # Guard must NOT false-positive on these.
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude/skills" "$HOME/.claude/docs"

    run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 claude_accounts_init'
    assert_success
    [ -d "$HOME/.claude-personal" ]
}

@test "#2664 AC-5: empty sessions/projects/plugins do not trip the migration guard" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude/sessions" "$HOME/.claude/projects" "$HOME/.claude/plugins"

    run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 claude_accounts_init'
    assert_success
    [ -d "$HOME/.claude-personal" ]
}

@test "#2664 AC-5: any content in sessions/projects/plugins still trips the guard" {
    local d
    for d in sessions projects plugins; do
        rm -rf "$HOME/.claude"
        mkdir -p "$HOME/.claude/$d"
        touch "$HOME/.claude/$d/.kept"
        run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 claude_accounts_init'
        assert_failure
        assert_output --partial "claude-accounts migrate"
        [ ! -d "$HOME/.claude-personal" ]
    done
}

@test "#2664: a data dir that cannot be listed counts as user data" {
    [ "$(id -u)" -ne 0 ] || skip "root ignores file permission bits"
    mkdir -p "$HOME/.claude/sessions"
    chmod 000 "$HOME/.claude/sessions"
    run_in_bash '_claude_has_unmigrated_data'
    chmod 700 "$HOME/.claude/sessions"
    assert_success
}

@test "bash: claude_accounts_init is idempotent (second run skips)" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"

    run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 claude_accounts_init'
    run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 claude_accounts_init'
    assert_success
    # Second run re-creates no link (#2138: correct links are silent no-ops).
    refute_output --partial "symlink:"
}

# ---------- Task 6: status ----------

@test "bash: claude_accounts_status shows enabled accounts" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 claude_accounts_init && claude_accounts_status'
    assert_success
    assert_output --partial "Default: personal"
    assert_output --partial "Account: personal"
    assert_output --partial "Account: work"
}

@test "bash: claude_accounts_status reports skills as composed dir, not missing (#707 regression)" {
    # skills/ became a real composed directory in #707 (F-8). The status
    # loop only knew symlink / real-file shapes, so the real dir fell to
    # the else arm and printed "skills: ✗ missing" even though setup.sh's
    # own verify confirmed the dir — a false negative the diagnostic showed.
    mkdir -p "${DOTFILES_ROOT}/claude/docs" "${DOTFILES_ROOT}/claude/workflows"
    run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_init && CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_status'
    assert_success
    assert_output --partial "skills: composed dir ✓"
    refute_output --partial "skills: ✗ missing"
}

@test "bash: claude_accounts_status reports workflows symlink (#707 regression)" {
    # The status loop omitted workflows entirely, so a broken workflows
    # link would never surface at diagnosis time even though setup.sh
    # creates and verifies it.
    mkdir -p "${DOTFILES_ROOT}/claude/docs" "${DOTFILES_ROOT}/claude/workflows"
    run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_init && CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_status'
    assert_success
    assert_output --partial "workflows: symlink ✓"
}

@test "bash: claude_accounts_status reports CLAUDE.md symlink (#1115)" {
    # The status loop enumerates the well-known link set by hand; a new
    # link name must be added here or breakage never surfaces at
    # diagnosis time (same failure mode as the #707 workflows omission).
    mkdir -p "${DOTFILES_ROOT}/claude/docs" "${DOTFILES_ROOT}/claude/workflows"
    run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_init && CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_status'
    assert_success
    assert_output --partial "CLAUDE.md: symlink ✓"
}

@test "bash: claude_accounts_status reports keybindings.json symlink" {
    # Same hand-enumerated link set as the CLAUDE.md test above.
    mkdir -p "${DOTFILES_ROOT}/claude/docs" "${DOTFILES_ROOT}/claude/workflows"
    run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_init && CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_status'
    assert_success
    assert_output --partial "keybindings.json: symlink ✓"
}

@test "bash: claude_accounts_status reports NOT logged in when no .credentials.json" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 claude_accounts_init && claude_accounts_status'
    assert_output --partial "NOT logged in"
}

@test "bash: claude_accounts_status hides disabled accounts (Internal-PC)" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    run_in_bash 'CLAUDE_ENABLED_ACCOUNTS="work" CLAUDE_DEFAULT_ACCOUNT=work CLAUDE_SKIP_BIND_MOUNT=1 claude_accounts_init && CLAUDE_ENABLED_ACCOUNTS="work" CLAUDE_DEFAULT_ACCOUNT=work claude_accounts_status'
    assert_success
    refute_output --partial "Account: personal"
    assert_output --partial "Account: work"
}

# ---------- #2116: internal mode (single account, non-OAuth auth) ----------

# internal PC fixture: ~/.claude with apiKeyHelper, no .credentials.json.
_internal_apikeyhelper_home() {
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    mkdir -p "$HOME/.claude"
    printf '{"apiKeyHelper":"/opt/gw/api-key-helper"}\n' > "$HOME/.claude/settings.json"
}

@test "bash: #2116 internal + apiKeyHelper, no .credentials.json -> logged in" {
    _internal_apikeyhelper_home
    run_in_bash '_claude_account_logged_in "$HOME/.claude"'
    assert_success
}

# Claude Code does not read settings.local.json in the account dir (#2493, #2630).
@test "bash: internal + apiKeyHelper only in settings.local.json -> NOT logged in" {
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    mkdir -p "$HOME/.claude"
    printf '{"apiKeyHelper":"/opt/gw/api-key-helper"}\n' > "$HOME/.claude/settings.local.json"
    run_in_bash '_claude_account_logged_in "$HOME/.claude"'
    assert_failure
}

# ~/.claude/settings-gateway.json: the gateway `--settings` profile (#2636).
_gateway_profile_home() {
    echo "$1" > "$HOME/.dotfiles-setup-mode"
    mkdir -p "$HOME/.claude"
    printf '{"apiKeyHelper":"%s"}\n' "$2" > "$HOME/.claude/settings-gateway.json"
}

@test "bash: #2636 internal + apiKeyHelper only in settings-gateway.json -> logged in" {
    _gateway_profile_home internal /opt/gw/api-key-helper
    run_in_bash '_claude_account_logged_in "$HOME/.claude"'
    assert_success
}

@test "bash: #2636 internal + empty apiKeyHelper in settings-gateway.json -> NOT logged in" {
    _gateway_profile_home internal ""
    run_in_bash 'ANTHROPIC_API_KEY= _claude_account_logged_in "$HOME/.claude"'
    assert_failure
}

@test "bash: #2636 external/public + settings-gateway.json -> still NOT logged in" {
    local _mode
    for _mode in external public; do
        _gateway_profile_home "$_mode" /opt/gw/api-key-helper
        run_in_bash '_claude_account_logged_in "$HOME/.claude"'
        assert_failure
    done
}

@test "bash: #2116 internal + ANTHROPIC_API_KEY -> logged in" {
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    mkdir -p "$HOME/.claude"
    run_in_bash 'ANTHROPIC_API_KEY=sk-test _claude_account_logged_in "$HOME/.claude"'
    assert_success
}

@test "bash: #2116 internal + no auth at all -> NOT logged in" {
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    mkdir -p "$HOME/.claude"
    printf '{"apiKeyHelper":""}\n' > "$HOME/.claude/settings.json"
    run_in_bash '_claude_account_logged_in "$HOME/.claude"'
    assert_failure
}

@test "bash: #2116 external + apiKeyHelper only -> still NOT logged in (OAuth rule kept)" {
    echo "external" > "$HOME/.dotfiles-setup-mode"
    mkdir -p "$HOME/.claude-work"
    printf '{"apiKeyHelper":"/opt/gw/api-key-helper"}\n' > "$HOME/.claude-work/settings.json"
    run_in_bash 'ANTHROPIC_API_KEY=sk-test _claude_account_logged_in "$HOME/.claude-work"'
    assert_failure
}

@test "bash: #2116 claude_accounts_status internal inspects ~/.claude, not ~/.claude-work" {
    _internal_apikeyhelper_home
    run_in_bash 'claude_accounts_status'
    assert_success
    assert_output --partial "internal mode"
    assert_output --partial "$HOME/.claude "
    refute_output --partial ".claude-work"
    refute_output --partial "claude-yolo --user"
    assert_output --partial "apiKeyHelper"
}

@test "bash: #2116 claude_accounts_status external shows OAuth credentials label" {
    echo "external" > "$HOME/.dotfiles-setup-mode"
    mkdir -p "$HOME/.claude-personal"
    printf '{"claudeAiOauth":{"accessToken":"t"}}\n' > "$HOME/.claude-personal/.credentials.json"
    run_in_bash 'CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_status'
    assert_success
    assert_output --partial "OAuth (.credentials.json)"
}

# ---------- Task 7: migrate ----------

@test "bash: claude_accounts_migrate moves ~/.claude → ~/.claude-personal" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude/projects" "$HOME/.claude/sessions"
    echo "creds" > "$HOME/.claude/.credentials.json"
    echo "history" > "$HOME/.claude/history.jsonl"

    # printf instead of `yes`: under a shell with pipefail on, `yes` gets
    # SIGPIPE (141) when the function returns, masking its true exit status.
    run_in_bash 'export CLAUDE_SKIP_BIND_MOUNT=1; printf "y\n" | claude_accounts_migrate'
    assert_success

    [ -d "$HOME/.claude-personal" ]
    [ -f "$HOME/.claude-personal/.credentials.json" ]
    [ -f "$HOME/.claude-personal/history.jsonl" ]
    [ -d "$HOME/.claude-personal/projects" ]
}

@test "bash: claude_accounts_migrate promotes ~/.claude/plugins → ~/.claude-shared/" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude/plugins/marketplaces"
    echo "plugin" > "$HOME/.claude/plugins/marketplaces/test"

    run_in_bash 'export CLAUDE_SKIP_BIND_MOUNT=1; printf "y\n" | claude_accounts_migrate'
    assert_success

    [ -d "$HOME/.claude-shared/plugins/marketplaces" ]
    [ -f "$HOME/.claude-shared/plugins/marketplaces/test" ]
    [ -L "$HOME/.claude-personal/plugins" ]
}

@test "bash: claude_accounts_migrate is idempotent (already migrated)" {
    mkdir -p "$HOME/.claude-personal"
    run_in_bash 'claude_accounts_migrate'
    assert_success
    assert_output --partial "Already migrated"
}

@test "bash: claude_accounts_migrate aborts on user 'n'" {
    mkdir -p "$HOME/.claude/projects"
    run_in_bash 'export CLAUDE_SKIP_BIND_MOUNT=1; printf "n\n" | claude_accounts_migrate'
    assert_failure
    [ -d "$HOME/.claude" ]
    [ ! -d "$HOME/.claude-personal" ]
}

# ---------- Issue #294: .claude.json preservation + recovery ----------

@test "bash: claude_accounts_migrate preserves .claude.json content (issue #294)" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude/projects"
    # Realistic .claude.json with the fields users care about preserving.
    cat > "$HOME/.claude/.claude.json" <<'JSON'
{
  "firstStartTime": "2026-01-01T00:00:00Z",
  "oauthAccount": {"emailAddress": "test@example.com"},
  "opusProMigrationComplete": true,
  "sonnet1m45MigrationComplete": true,
  "migrationVersion": 5
}
JSON
    pre_size=$(wc -c < "$HOME/.claude/.claude.json")

    run_in_bash 'export CLAUDE_SKIP_BIND_MOUNT=1; printf "y\n" | claude_accounts_migrate'
    assert_success

    [ -f "$HOME/.claude-personal/.claude.json" ]
    post_size=$(wc -c < "$HOME/.claude-personal/.claude.json")
    [ "$pre_size" = "$post_size" ]
    grep -q "oauthAccount" "$HOME/.claude-personal/.claude.json"
    grep -q "migrationVersion" "$HOME/.claude-personal/.claude.json"
}

@test "#2664 AC-6: migrate copies ~/.claude.json when ~/.claude has none, and keeps the original" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude/projects"
    printf '{"firstStartTime":"x","oauthAccount":{"e":"a@b"},"hasCompletedOnboarding":true}' >"$HOME/.claude.json"
    cp "$HOME/.claude.json" "$HOME/expected"

    run_in_bash 'export CLAUDE_SKIP_BIND_MOUNT=1; printf "y\n" | claude_accounts_migrate'
    assert_success
    refute_output --partial "sealed snapshot not created"
    cmp "$HOME/expected" "$HOME/.claude-personal/.claude.json"
    cmp "$HOME/expected" "$HOME/.claude.json"
    [ -f "$HOME/.claude-personal/.claude.json.preserved-by-migrate" ]
}

@test "#2664: migrate prefers ~/.claude/.claude.json, and an abort copies nothing" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude/projects"
    echo '{"from":"home"}' >"$HOME/.claude.json"
    run_in_bash 'export CLAUDE_SKIP_BIND_MOUNT=1; printf "n\n" | claude_accounts_migrate'
    assert_failure
    [ ! -e "$HOME/.claude/.claude.json" ]

    echo '{"from":"dir"}' >"$HOME/.claude/.claude.json"
    run_in_bash 'export CLAUDE_SKIP_BIND_MOUNT=1; printf "y\n" | claude_accounts_migrate'
    assert_success
    assert_output --partial "exist and differ"
    grep -q '"dir"' "$HOME/.claude-personal/.claude.json"
}

@test "bash: claude_accounts_migrate logs pre/post .claude.json size (issue #294)" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude/projects"
    printf '{"firstStartTime":"x","oauthAccount":{"e":"a@b"},"migrationVersion":5}' \
        > "$HOME/.claude/.claude.json"

    run_in_bash 'export CLAUDE_SKIP_BIND_MOUNT=1; printf "y\n" | claude_accounts_migrate'
    assert_success
    assert_output --partial "Pre-migrate"
    assert_output --partial "Post-migrate"
}

@test "bash: claude_accounts_migrate creates sealed snapshot for recovery (issue #294)" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude/projects"
    printf '{"firstStartTime":"x","oauthAccount":{"e":"a@b"},"migrationVersion":5}' \
        > "$HOME/.claude/.claude.json"

    run_in_bash 'export CLAUDE_SKIP_BIND_MOUNT=1; printf "y\n" | claude_accounts_migrate'
    assert_success

    [ -f "$HOME/.claude-personal/.claude.json.preserved-by-migrate" ]
    grep -q "oauthAccount" "$HOME/.claude-personal/.claude.json.preserved-by-migrate"
}

@test "bash: claude_accounts_migrate warns when pre-mv .claude.json is tiny (issue #294)" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude/projects"
    # Already in first-start placeholder state before migrate runs.
    printf '{"firstStartTime":"x"}' > "$HOME/.claude/.claude.json"

    run_in_bash 'export CLAUDE_SKIP_BIND_MOUNT=1; printf "y\n" | claude_accounts_migrate'
    assert_success
    assert_output --partial "suspiciously small"
}

@test "bash: claude_yolo restores reset .claude.json from snapshot (issue #294)" {
    _setup_claude_mock
    mkdir -p "$HOME/.claude-personal"
    # Snapshot has the real content.
    printf '{"firstStartTime":"x","oauthAccount":{"e":"a@b"},"migrationVersion":5}' \
        > "$HOME/.claude-personal/.claude.json.preserved-by-migrate"
    # Live file has been reset to first-start placeholder (50B-ish).
    printf '{"firstStartTime":"y"}' > "$HOME/.claude-personal/.claude.json"

    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; claude_yolo"
    assert_success
    assert_output --partial "Restored"
    grep -q "oauthAccount" "$HOME/.claude-personal/.claude.json"
    grep -q "migrationVersion" "$HOME/.claude-personal/.claude.json"
}

@test "bash: claude_yolo does NOT restore healthy .claude.json (issue #294)" {
    _setup_claude_mock
    mkdir -p "$HOME/.claude-personal"
    # Live file is healthy: > 500B AND has oauth marker.
    {
        printf '{"firstStartTime":"x","oauthAccount":{"e":"live@b"},"pad":"'
        # 600 chars of padding to push size > 500B
        printf 'x%.0s' $(seq 1 600)
        printf '"}'
    } > "$HOME/.claude-personal/.claude.json"
    # Snapshot exists with DIFFERENT content; must not be used.
    printf '{"firstStartTime":"y","oauthAccount":{"e":"snapshot@b"},"migrationVersion":5}' \
        > "$HOME/.claude-personal/.claude.json.preserved-by-migrate"

    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; claude_yolo"
    assert_success
    refute_output --partial "Restored"
    grep -q "live@b" "$HOME/.claude-personal/.claude.json"
}

@test "bash: claude_yolo does NOT restore when no snapshot (fresh setup, issue #294)" {
    _setup_claude_mock
    mkdir -p "$HOME/.claude-personal"
    # First-start placeholder, but no migrate snapshot — fresh PC.
    printf '{"firstStartTime":"x"}' > "$HOME/.claude-personal/.claude.json"

    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; claude_yolo"
    assert_success
    refute_output --partial "Restored"
    # Live file untouched.
    grep -q "firstStartTime" "$HOME/.claude-personal/.claude.json"
}

@test "bash: claude_yolo does NOT restore when small file has oauth (issue #294)" {
    _setup_claude_mock
    mkdir -p "$HOME/.claude-personal"
    # Small (< 500B) BUT contains oauthAccount → not the reset state.
    printf '{"oauthAccount":{"e":"a@b"}}' > "$HOME/.claude-personal/.claude.json"
    printf '{"oauthAccount":{"e":"OLD@b"},"migrationVersion":1}' \
        > "$HOME/.claude-personal/.claude.json.preserved-by-migrate"

    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; claude_yolo"
    assert_success
    refute_output --partial "Restored"
    grep -q '"a@b"' "$HOME/.claude-personal/.claude.json"
}

# ---------- Task 8: claude_accounts CLI ----------
#
# Aliases need `shopt -s expand_aliases` AND a separate parsing unit
# (bash parses the whole `-c` string in one go before aliases register).
# Use `eval` to force re-parsing — same pattern as
# tests/integration/test_help_compact_policy.py.

@test "bash: claude-accounts list shows enabled accounts" {
    run_in_bash 'shopt -s expand_aliases; eval "claude-accounts list"'
    assert_success
    assert_line --regexp 'personal '
    assert_line --regexp 'work '
    assert_line --regexp 'work1 '
}

@test "bash: claude-accounts (no arg) defaults to status" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    run_in_bash 'shopt -s expand_aliases; CLAUDE_SKIP_BIND_MOUNT=1 claude_accounts_init && eval "claude-accounts"'
    assert_success
    assert_output --partial "Default: personal"
}

@test "bash: claude-accounts unknown subcommand fails" {
    run_in_bash 'shopt -s expand_aliases; eval "claude-accounts foo"'
    assert_failure
    assert_output --partial "Unknown"
}

@test "bash: claude-accounts -h shows help" {
    run_in_bash 'shopt -s expand_aliases; eval "claude-accounts -h"'
    assert_success
    assert_output --partial "status"
    assert_output --partial "setup"
    assert_output --partial "migrate"
}

# ---------- Task 9: claude_yolo dispatcher ----------

# Mock `claude` binary — instead of real call, echo what would have been invoked.
_setup_claude_mock() {
    mkdir -p "$HOME/bin"
    cat > "$HOME/bin/claude" <<'MOCK'
#!/bin/sh
echo "MOCK_CLAUDE: CLAUDE_CONFIG_DIR=${CLAUDE_CONFIG_DIR:-unset} ARGS=$*"
MOCK
    chmod +x "$HOME/bin/claude"
}

@test "bash: claude_yolo defaults to personal account" {
    _setup_claude_mock
    mkdir -p "$HOME/.claude-personal"
    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; claude_yolo"
    assert_success
    assert_output --partial "CLAUDE_CONFIG_DIR=$HOME/.claude-personal"
}

@test "bash: claude_yolo --user work routes to work" {
    _setup_claude_mock
    mkdir -p "$HOME/.claude-work"
    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; claude_yolo --user work"
    assert_success
    assert_output --partial "CLAUDE_CONFIG_DIR=$HOME/.claude-work"
}

@test "bash: claude_yolo --user=work syntax also works" {
    _setup_claude_mock
    mkdir -p "$HOME/.claude-work"
    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; claude_yolo --user=work"
    assert_success
    assert_output --partial "CLAUDE_CONFIG_DIR=$HOME/.claude-work"
}

@test "bash: claude_yolo passes extra args through to claude" {
    _setup_claude_mock
    mkdir -p "$HOME/.claude-work"
    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; claude_yolo --user work --resume foo"
    assert_success
    assert_output --partial "ARGS=--dangerously-skip-permissions --resume foo"
}

@test "bash: claude_yolo --user xyz fails with available list" {
    _setup_claude_mock
    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; claude_yolo --user xyz"
    assert_failure
    assert_output --partial "Unknown account: xyz"
    assert_output --partial "Available"
}

@test "bash: claude_yolo errors when account dir missing" {
    _setup_claude_mock
    rm -rf "$HOME/.claude-work"
    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; claude_yolo --user work"
    assert_failure
    assert_output --partial "Account directory missing"
    assert_output --partial "claude-accounts setup"
}

@test "bash: claude_yolo respects CLAUDE_DEFAULT_ACCOUNT=work (Internal-PC)" {
    _setup_claude_mock
    mkdir -p "$HOME/.claude-work"
    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; CLAUDE_DEFAULT_ACCOUNT=work claude_yolo"
    assert_success
    assert_output --partial "CLAUDE_CONFIG_DIR=$HOME/.claude-work"
}

# ---------- Task 10: alias auto-derivation ----------

@test "bash: claude-yolo-personal alias exists (default ENABLED)" {
    run_in_bash 'shopt -s expand_aliases; alias claude-yolo-personal'
    assert_success
    assert_output --partial "claude_yolo --user personal"
}

@test "bash: claude-yolo-work alias exists (default ENABLED)" {
    run_in_bash 'shopt -s expand_aliases; alias claude-yolo-work'
    assert_success
    assert_output --partial "claude_yolo --user work"
}

@test "bash: _claude_yolo_register_aliases iterates ENABLED only" {
    # Verify the function reads from --list (not hardcoded). Clear all aliases
    # registered at file load, override ENABLED, re-run, then check that only
    # the work alias was re-registered.
    run_in_bash 'shopt -s expand_aliases; CLAUDE_ENABLED_ACCOUNTS="work" unalias -a 2>/dev/null; CLAUDE_ENABLED_ACCOUNTS="work" _claude_yolo_register_aliases; alias | grep "claude-yolo-" || echo NONE'
    assert_success
    assert_output --partial "claude-yolo-work"
    refute_output --partial "claude-yolo-personal"
}

@test "bash: claude-yolo-work alias expansion targets work account" {
    run_in_bash 'shopt -s expand_aliases; alias claude-yolo-work'
    assert_output --partial "--user work"
}

# ---------- Task 11: claude/setup.sh integration ----------

# Stage an isolated DOTFILES_ROOT under $TEST_TEMP_HOME so setup.sh's writes
# (settings.json migration) land in a throwaway tree instead of the
# version-controlled checkout (issue #303). Backup files now live under
# $HOME/.claude-backups (issue #554) — also throwaway since $HOME is isolated.
_setup_sh_prereqs() {
    setup_isolated_dotfiles_root
}

@test "bash: claude/setup.sh creates ~/.claude-personal/ structure" {
    _setup_sh_prereqs

    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success

    # settings.json is a real-file copy since #940 — not a symlink.
    [ -f "$HOME/.claude-personal/settings.json" ]
    [ ! -L "$HOME/.claude-personal/settings.json" ]
    [ -L "$HOME/.claude-personal/projects/GLOBAL/memory" ]
    [ -L "$HOME/.claude-personal/CLAUDE.md" ]
    [ -L "$HOME/.claude-personal/keybindings.json" ]
}

# ---------- Regression: issue #1701 ----------
#
# The account loop above only real-file-copies settings.json for accounts in
# CLAUDE_ENABLED_ACCOUNTS (~/.claude-<name>). The unsuffixed ~/.claude was
# never in that loop, so it stayed a legacy write-through symlink into the
# tracked SSOT for anyone who ran bare `claude` instead of `claude-yolo` —
# exactly the #924 pollution path #940 was supposed to close. setup.sh must
# now real-file-copy that bare path too, independent of ENABLED_ACCOUNTS.

@test "bash: claude/setup.sh installs a real-file settings.json at bare ~/.claude too (#1701)" {
    _setup_sh_prereqs

    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success

    [ -f "$HOME/.claude/settings.json" ]
    [ ! -L "$HOME/.claude/settings.json" ]
}

@test "bash: claude/setup.sh converts a legacy bare ~/.claude/settings.json symlink to a real file (#1701)" {
    _setup_sh_prereqs

    # Reproduce the reported state: ~/.claude/settings.json still a
    # write-through symlink into the tracked SSOT, as it stayed on a PC that
    # migrated to multi-account mode before this fix existed.
    mkdir -p "$HOME/.claude"
    ln -s "${DOTFILES_ROOT}/claude/settings.json" "$HOME/.claude/settings.json"

    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success

    [ -f "$HOME/.claude/settings.json" ]
    [ ! -L "$HOME/.claude/settings.json" ]
}

@test "bash: claude/setup.sh backs up a pre-existing bare ~/.claude/settings.json real file before overwriting it (#1701, PR #1702 codex review)" {
    _setup_sh_prereqs

    # Reproduce the risk codex's review flagged: bare ~/.claude/settings.json
    # was never a symlink and never dotfiles-managed — it is a plain file
    # with content that differs from SSOT (e.g. hand-crafted by a user who
    # ran bare `claude` before this PR existed). _claude_ensure_settings_copy
    # would silently overwrite everything except model/enabledPlugins, so
    # setup.sh must back the file up first.
    mkdir -p "$HOME/.claude"
    printf '{ "hand-crafted": "user content, not SSOT" }\n' > "$HOME/.claude/settings.json"

    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success

    # SSOT still wins — settings.json is real-file-copied per #1701.
    [ -f "$HOME/.claude/settings.json" ]
    [ ! -L "$HOME/.claude/settings.json" ]

    # But the original content survives in the backup, not silently lost.
    backup="$HOME/.claude-backups/settings.json.pre-1701-bare-claude.backup"
    [ -f "$backup" ]
    grep -q "hand-crafted" "$backup"
}

@test "bash: claude/setup.sh re-run does not re-warn or overwrite the #1701 bare backup (idempotent)" {
    _setup_sh_prereqs
    mkdir -p "$HOME/.claude"
    printf '{ "hand-crafted": "user content, not SSOT" }\n' > "$HOME/.claude/settings.json"

    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success

    # Installed copy keeps model/enabledPlugins, so it still differs from SSOT
    # by cmp — the backup's existence is what must gate the second warning.
    printf '{ "model": "opus" }\n' > "$HOME/.claude/settings.json"
    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success
    refute_output --partial "SSOT 와 다른 기존 실파일"
    grep -q "hand-crafted" "$HOME/.claude-backups/settings.json.pre-1701-bare-claude.backup"
}

@test "bash: claude/setup.sh respects Internal-PC mode via .dotfiles-setup-mode" {
    # Issue #571 (F-1) made Internal-PC mode key off the .dotfiles-setup-mode
    # SSOT (single source of truth, set by shell-common/setup.sh) instead of
    # an inline CLAUDE_ENABLED_ACCOUNTS env var — the latter is unconditionally
    # overwritten by shell-common/env/claude.sh (the d36ac3a stale-env fix).
    # Internal-PC now uses ~/.claude/ directly with no per-account dirs.
    _setup_sh_prereqs
    echo "internal" > "$HOME/.dotfiles-setup-mode"

    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success

    [ ! -d "$HOME/.claude-personal" ]
    [ ! -d "$HOME/.claude-work" ]
    [ -d "$HOME/.claude" ]
    [ -L "$HOME/.claude/statusline-command.sh" ]
    [ -L "$HOME/.claude/CLAUDE.md" ]
    [ -L "$HOME/.claude/keybindings.json" ]
}

@test "bash: claude/setup.sh is idempotent (second run)" {
    _setup_sh_prereqs

    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success
    # Second run re-creates no link (#2138: correct links are silent no-ops).
    refute_output --partial "symlink:"
}

# ---------- Regression: issue #296 ----------
#
# After PR #292 (multi-account migration), `~/.claude/` becomes a guard
# directory and `~/.claude/statusline-command.sh` no longer exists. The
# template previously hardcoded that legacy path, causing statusline to
# silently fail under `CLAUDE_CONFIG_DIR=~/.claude-personal`.
# Fix: settings.template.json points at the dotfiles SSOT path, which is
# reachable from every account's CONFIG_DIR via $HOME.

@test "regression #296: statusLine.command in account settings.json resolves to executable" {
    _setup_sh_prereqs

    # Make $HOME/dotfiles resolve to the worktree so the template's
    # ${HOME}/dotfiles/... path is reachable inside the isolated $HOME.
    ln -s "${DOTFILES_ROOT}" "$HOME/dotfiles"

    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success

    for cdir in "$HOME/.claude-personal" "$HOME/.claude-work"; do
        cmd=$(jq -r '.statusLine.command' < "$cdir/settings.json")

        # The legacy ~/.claude/ path is the regression we are guarding against.
        [ "$cmd" != '${HOME}/.claude/statusline-command.sh' ]

        # Expand ${HOME} the same way Claude Code does and verify exec bit.
        expanded=${cmd//\$\{HOME\}/$HOME}
        [ -x "$expanded" ]
    done
}

# ---------- Issue #300, item A: setup.sh auto-migrates legacy statusLine ----------
#
# These tests overwrite settings.json with a fixture that triggers (or
# avoids triggering) the item-A migration. Since _setup_sh_prereqs now
# stages an isolated DOTFILES_ROOT under $TEST_TEMP_HOME (issue #303),
# fixture writes are torn down with $TEST_TEMP_HOME — no save/restore needed.
# Backup files since issue #554 land in $HOME/.claude-backups/, which is
# also under the isolated $TEST_TEMP_HOME.
_use_settings_fixture() {
    cat > "${DOTFILES_ROOT}/claude/settings.json" <<JSON
{
  "statusLine": {
    "type": "command",
    "command": "$1"
  }
}
JSON
}

@test "issue #300-A: setup.sh rewrites legacy statusLine.command literal" {
    _setup_sh_prereqs
    _use_settings_fixture '${HOME}/.claude/statusline-command.sh'
    ln -s "${DOTFILES_ROOT}" "$HOME/dotfiles"

    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success
    assert_output --partial "자동 마이그레이션 완료"

    cmd=$(jq -r '.statusLine.command' "${DOTFILES_ROOT}/claude/settings.json")
    [ "$cmd" = '${HOME}/dotfiles/claude/statusline-command.sh' ]
    # Backup file lives in $HOME/.claude-backups, NOT in the dotfiles tree
    # (issue #554). Asserting both rules keeps a regression visible.
    ls "$HOME/.claude-backups/" | grep -qE 'settings\.json\.pre-statusline-fix\.backup'
    ! ls "${DOTFILES_ROOT}/claude/" 2>/dev/null | grep -qE 'settings\.json\.pre-statusline-fix-'
}

@test "issue #300-A: setup.sh leaves already-migrated statusLine.command alone" {
    _setup_sh_prereqs
    _use_settings_fixture '${HOME}/dotfiles/claude/statusline-command.sh'
    ln -s "${DOTFILES_ROOT}" "$HOME/dotfiles"

    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success
    refute_output --partial "자동 마이그레이션 완료"

    # No backup spawned for a no-op run — check both the legacy in-tree
    # location and the new $HOME/.claude-backups location (issue #554).
    [ -z "$(ls "${DOTFILES_ROOT}/claude/" 2>/dev/null | grep -E 'settings\.json\.pre-statusline-fix-')" ]
    [ -z "$(ls "$HOME/.claude-backups/" 2>/dev/null | grep -E 'settings\.json\.pre-statusline-fix-')" ]
}

@test "issue #300-A: setup.sh preserves user-customised statusLine.command" {
    _setup_sh_prereqs
    _use_settings_fixture "$HOME/bin/my-custom-statusline.sh"
    ln -s "${DOTFILES_ROOT}" "$HOME/dotfiles"

    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success
    refute_output --partial "자동 마이그레이션 완료"

    cmd=$(jq -r '.statusLine.command' "${DOTFILES_ROOT}/claude/settings.json")
    [ "$cmd" = "$HOME/bin/my-custom-statusline.sh" ]
}

# ---------- Regression: issue #554 ----------
#
# claude/setup.sh sources shell-common/{env,tools/integrations}/claude.sh
# to load _claude_resolve_account / _claude_has_unmigrated_data. Both files
# carry an interactive guard that early-returns under non-interactive
# bash unless DOTFILES_FORCE_INIT is set. When ./setup.sh is invoked by an
# end user (no env override), the guard skipped the function definitions,
# producing "command not found" errors and a silently empty
# ENABLED_ACCOUNTS — the entire multi-account install loop was skipped.
#
# run_in_bash always exports DOTFILES_FORCE_INIT=1, so this test
# deliberately bypasses it to mimic the real-user invocation path.

@test "regression #554: claude/setup.sh defines multi-account helpers without DOTFILES_FORCE_INIT" {
    _setup_sh_prereqs

    # No DOTFILES_FORCE_INIT, no DOTFILES_TEST_MODE — mirror the real
    # ./setup.sh invocation as seen on a fresh PC.
    run bash --noprofile --norc -c "
        unset DOTFILES_FORCE_INIT
        unset DOTFILES_TEST_MODE
        export HOME='$HOME'
        export TERM=dumb
        CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 \
            bash '${DOTFILES_ROOT}/claude/setup.sh'
    "
    assert_success
    refute_output --partial "_claude_has_unmigrated_data: command not found"
    refute_output --partial "_claude_resolve_account: command not found"
    refute_output --partial "command not found"
}

@test "regression #571: internal setup defines mount helper without DOTFILES_FORCE_INIT" {
    _setup_sh_prereqs
    echo "internal" > "$HOME/.dotfiles-setup-mode"

    # No DOTFILES_FORCE_INIT — mirror the failing internal-PC invocation path.
    run bash --noprofile --norc -c "
        unset DOTFILES_FORCE_INIT
        unset DOTFILES_TEST_MODE
        export HOME='$HOME'
        export TERM=dumb
        CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 \
            bash '${DOTFILES_ROOT}/claude/setup.sh'
    "
    assert_success
    refute_output --partial "_is_mounted: command not found"
    refute_output --partial "command not found"
    # #707, F-8: skills/ is a real composed directory; docs/ stays a symlink.
    [ -d "$HOME/.claude/skills" ]
    [ ! -L "$HOME/.claude/skills" ]
    [ -L "$HOME/.claude/docs" ]
}

@test "regression #571: internal setup unmounts legacy skills/docs bind mounts" {
    _setup_sh_prereqs
    echo "internal" > "$HOME/.dotfiles-setup-mode"
    mkdir -p "$HOME/.claude/skills" "$HOME/.claude/docs"

    fake_bin="$HOME/fake-bin"
    mkdir -p "$fake_bin"

    cat > "$fake_bin/findmnt" <<SH
#!/usr/bin/env bash
case "\$1" in
    "$HOME/.claude/skills"|"$HOME/.claude/docs") exit 0 ;;
    *) exit 1 ;;
esac
SH
    chmod +x "$fake_bin/findmnt"

    cat > "$fake_bin/sudo" <<'SH'
#!/usr/bin/env bash
if [ "$1" = "umount" ]; then
    printf '%s\n' "$2" >> "$HOME/fake-umount.log"
    exit 0
fi
exit 1
SH
    chmod +x "$fake_bin/sudo"

    run bash --noprofile --norc -c "
        unset DOTFILES_FORCE_INIT
        unset DOTFILES_TEST_MODE
        export HOME='$HOME'
        export TERM=dumb
        export PATH='$fake_bin':\$PATH
        CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 \
            bash '${DOTFILES_ROOT}/claude/setup.sh'
    "
    assert_success
    assert_output --partial "bind-mount detected at $HOME/.claude/skills"
    assert_output --partial "bind-mount detected at $HOME/.claude/docs"
    # Order follows _claude_link_table (#2141) and is not part of the contract.
    [ "$(sort "$HOME/fake-umount.log")" = "$HOME/.claude/docs
$HOME/.claude/skills" ]
    # #707, F-8: skills/ converges to a real composed directory; docs/ stays a symlink.
    [ -d "$HOME/.claude/skills" ]
    [ ! -L "$HOME/.claude/skills" ]
    [ -L "$HOME/.claude/docs" ]
}

# ---------- Issue #300, item C: claude_accounts_status shows oauth binding ----------

@test "issue #300-C: claude_accounts_status prints email/org from .claude.json" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude-personal"
    echo '{"claudeAiOauth":{}}' > "$HOME/.claude-personal/.credentials.json"
    cat > "$HOME/.claude-personal/.claude.json" <<'JSON'
{
  "oauthAccount": {
    "emailAddress": "alice@example.com",
    "organizationName": "Example Inc",
    "organizationType": "claude_team"
  }
}
JSON

    run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_init >/dev/null && CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_status'
    assert_success
    assert_output --partial "Email: alice@example.com"
    assert_output --partial "Org:   Example Inc (claude_team)"
}

@test "issue #300-C: claude_accounts_status omits oauth lines when .claude.json missing" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude-personal"
    echo '{"claudeAiOauth":{}}' > "$HOME/.claude-personal/.credentials.json"
    # No .claude.json — first run / fresh login.

    run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_init >/dev/null && CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_status'
    assert_success
    refute_output --partial "Email:"
    refute_output --partial "Org:"
}

@test "issue #300-C: claude_accounts_status flags expected/actual mismatch with marker" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude-work"
    echo '{"claudeAiOauth":{}}' > "$HOME/.claude-work/.credentials.json"
    cat > "$HOME/.claude-work/.claude.json" <<'JSON'
{"oauthAccount":{"emailAddress":"personal@gmail.com","organizationName":"Personal"}}
JSON

    run_in_bash 'CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_ENABLED_ACCOUNTS=work CLAUDE_DEFAULT_ACCOUNT=work claude_accounts_init >/dev/null && CLAUDE_ENABLED_ACCOUNTS=work CLAUDE_DEFAULT_ACCOUNT=work CLAUDE_ACCOUNT_EMAIL_work=work@corp.com claude_accounts_status'
    assert_success
    assert_output --partial "Email: personal@gmail.com"
    assert_output --partial "expected work@corp.com"
}

# ---------- Issue #300, item B: claude_yolo expected ↔ actual email check ----------

@test "issue #300-B: claude_yolo silent when CLAUDE_ACCOUNT_EMAIL matches actual" {
    _setup_claude_mock
    mkdir -p "$HOME/.claude-personal"
    printf '{"oauthAccount":{"emailAddress":"alice@example.com"}}' \
        > "$HOME/.claude-personal/.claude.json"

    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; CLAUDE_ACCOUNT_EMAIL_personal=alice@example.com claude_yolo"
    assert_success
    refute_output --partial "Account mismatch"
}

@test "issue #300-B: claude_yolo warns on CLAUDE_ACCOUNT_EMAIL mismatch" {
    _setup_claude_mock
    mkdir -p "$HOME/.claude-work"
    printf '{"oauthAccount":{"emailAddress":"personal@gmail.com"}}' \
        > "$HOME/.claude-work/.claude.json"

    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; CLAUDE_ACCOUNT_EMAIL_work=work@corp.com claude_yolo --user work"
    assert_success
    assert_output --partial "Account mismatch on 'work'"
    assert_output --partial "expected: work@corp.com"
    assert_output --partial "actual:   personal@gmail.com"
    assert_output --partial "복구:"
}

@test "issue #300-B: claude_yolo silent when no CLAUDE_ACCOUNT_EMAIL mapping defined" {
    _setup_claude_mock
    mkdir -p "$HOME/.claude-work"
    printf '{"oauthAccount":{"emailAddress":"anyone@anywhere.com"}}' \
        > "$HOME/.claude-work/.claude.json"

    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; claude_yolo --user work"
    assert_success
    refute_output --partial "Account mismatch"
}

# ---------- Issue #575 → #707 → #1680: skills/ entry composition, docs/ dir-symlink ----------
#
# Issue #575 collapsed the bind-mount (#287) + per-skill symlinks
# (#342/#344) into a single directory-level symlink. Issue #707, F-8
# then promoted skills/ to a real directory of per-entry symlinks so
# externally added symlinks can layer into the same target.
# docs/ retained the #575 single directory-symlink design.
#
# #1680 deleted the dotfiles `claude/skills/` SSOT and retired
# _claude_compose_skills_dir; the workspace composer that replaced it
# (_claude_compose_workspace_skills) is retired too: Claude Code loads the
# workspace marketplace repos as plugins (claude/plugin/plugins.json — the
# single SSOT for Claude Code skills), and flat links duplicated every skill
# as an un-namespaced command. _claude_account_setup_one now only keeps
# skills/ a real directory (#707 F-8) and prunes leftover workspace links via
# _claude_prune_workspace_skills; external links and user data stay.

# Stage a FAKE_DOTFILES_ROOT under $HOME (docs/ and the other dotfiles-owned
# symlink sources) plus a fake WORKSPACE_ROOT holding marketplace-repo skill
# fixtures. bash/main.bash unconditionally re-derives DOTFILES_ROOT from its
# own path (see bash/main.bash:59), so setup_isolated_dotfiles_root cannot
# survive a run_in_bash. Instead we override DOTFILES_ROOT *after* main.bash
# sources — claude.sh reads ${DOTFILES_ROOT} at call time, not load time, so
# the override takes effect for the function call under test.
#
# Usage: _seed_ssot_skills <repo> <skill> [<skill>...]
_seed_ssot_skills() {
    export FAKE_DOTFILES_ROOT="$HOME/fake-dotfiles"
    export FAKE_WORKSPACE_ROOT="$HOME/fake-workspace"
    rm -rf "$FAKE_DOTFILES_ROOT" "$FAKE_WORKSPACE_ROOT"
    # Every link source _claude_account_setup_one expects: dotfiles_ensure_link
    # refuses a missing source instead of leaving a dangling link (#2138).
    mkdir -p "$FAKE_DOTFILES_ROOT/claude/docs" "$FAKE_DOTFILES_ROOT/claude/global-memory" \
        "$FAKE_DOTFILES_ROOT/claude/workflows"
    touch "$FAKE_DOTFILES_ROOT/claude/statusline-command.sh" \
        "$FAKE_DOTFILES_ROOT/claude/CLAUDE.md" "$FAKE_DOTFILES_ROOT/claude/keybindings.json"
    # settings.json copy source — _claude_link_apply now fails on any failed
    # row, not only the last one (#2141).
    echo '{}' >"$FAKE_DOTFILES_ROOT/claude/settings.json"
    _seed_ws_skills "$@"
}

# Add skills to a workspace repo without resetting the roots — the
# post-setup half of the re-run test needs exactly that.
# Usage: _seed_ws_skills <repo> <skill> [<skill>...]
_seed_ws_skills() {
    _repo="$1"
    shift
    for _skill in "$@"; do
        mkdir -p "$FAKE_WORKSPACE_ROOT/$_repo/skills/${_skill}"
        printf -- '---\nname: %s\ndescription: stub for %s\n---\n' "$_skill" "$_skill" \
            > "$FAKE_WORKSPACE_ROOT/$_repo/skills/${_skill}/SKILL.md"
    done
    # A real clone keeps .git as a directory (a linked worktree keeps a file,
    # and _skill_workspace_dirs skips those).
    mkdir -p "$FAKE_WORKSPACE_ROOT/$_repo/.git"
}

# Wrap run_in_bash with the DOTFILES_ROOT / WORKSPACE_ROOT overrides for the
# seeded fake roots.
run_with_fake_ssot() {
    run_in_bash "export DOTFILES_ROOT='$FAKE_DOTFILES_ROOT' WORKSPACE_ROOT='$FAKE_WORKSPACE_ROOT'; $1"
}

@test "claude_accounts_init does NOT compose workspace skills (plugins are the SSOT) and dir-symlinks docs/" {
    _seed_ssot_skills packaging-skills alpha beta
    mkdir -p "$HOME/.claude-shared/plugins"

    run_with_fake_ssot 'CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_init'
    assert_success

    # docs/ remains a single directory-level symlink (#575).
    [ -L "$HOME/.claude-personal/docs" ]
    [ "$(readlink "$HOME/.claude-personal/docs")" = "$FAKE_DOTFILES_ROOT/claude/docs" ]
    # skills/ is still a real directory (#707, F-8) ...
    [ -d "$HOME/.claude-personal/skills" ]
    [ ! -L "$HOME/.claude-personal/skills" ]
    # ... but workspace skills are loaded via plugins, never flat-linked.
    [ ! -e "$HOME/.claude-personal/skills/alpha" ] && [ ! -L "$HOME/.claude-personal/skills/alpha" ]
    [ ! -e "$HOME/.claude-personal/skills/beta" ] && [ ! -L "$HOME/.claude-personal/skills/beta" ]
}

@test "claude_accounts_init prunes leftover workspace links and dangling links (even external) and keeps everything else" {
    _seed_ssot_skills packaging-skills alpha
    mkdir -p "$HOME/.claude-shared/plugins" "$HOME/elsewhere/graphify"
    _sk="$HOME/.claude-personal/skills"
    mkdir -p "$_sk/agentmemory-recall" "$_sk/synced" "$_sk/.trash"
    # Left behind by the old flat composition.
    ln -s "$FAKE_WORKSPACE_ROOT/packaging-skills/skills/alpha" "$_sk/alpha"
    ln -s "$FAKE_WORKSPACE_ROOT/removed-skills/skills/old" "$_sk/old"
    # Dangling external link (#2018): no skill to provide, so it goes too.
    ln -s "$HOME/elsewhere/vanished" "$_sk/vanished"
    # Not ours: live external link, file.
    ln -s "$HOME/elsewhere/graphify" "$_sk/graphify"
    echo "note" > "$_sk/README.txt"

    run_with_fake_ssot 'CLAUDE_ENABLED_ACCOUNTS=personal claude_accounts_init'
    assert_success
    assert_output --partial "removed stale skill link: alpha"

    [ ! -e "$_sk/alpha" ] && [ ! -L "$_sk/alpha" ]
    [ ! -e "$_sk/old" ] && [ ! -L "$_sk/old" ]
    [ "$(readlink "$_sk/graphify")" = "$HOME/elsewhere/graphify" ]
    [ ! -e "$_sk/vanished" ] && [ ! -L "$_sk/vanished" ]
    [ -d "$_sk/agentmemory-recall" ] && [ -d "$_sk/synced" ] && [ -d "$_sk/.trash" ]
    grep -q "note" "$_sk/README.txt"
}

@test "issue #707, F-8: user data in skills/ is preserved and no workspace links are added" {
    # The real skills/ dir is the target itself — no top-level backup — and
    # its non-symlink children are never touched.
    _seed_ssot_skills packaging-skills alpha
    mkdir -p "$HOME/.claude-shared/plugins"
    mkdir -p "$HOME/.claude-personal/skills/leftover"
    echo "user-data" > "$HOME/.claude-personal/skills/leftover/notes.md"

    run_with_fake_ssot '_claude_account_setup_one personal "$HOME/.claude-personal"'
    assert_success

    [ -d "$HOME/.claude-personal/skills" ]
    [ ! -L "$HOME/.claude-personal/skills" ]
    [ -z "$(ls -d "$HOME/.claude-personal/skills-"*-original "$HOME/.claude-personal/skills.original" 2>/dev/null)" ]
    grep -q "user-data" "$HOME/.claude-personal/skills/leftover/notes.md"
    [ ! -e "$HOME/.claude-personal/skills/alpha" ] && [ ! -L "$HOME/.claude-personal/skills/alpha" ]
}

@test "issue #575 → #707: second _claude_account_setup_one is idempotent for skills/docs" {
    _seed_ssot_skills packaging-skills alpha
    mkdir -p "$HOME/.claude-shared/plugins" "$HOME/elsewhere/graphify"
    mkdir -p "$HOME/.claude-personal/skills"
    ln -s "$FAKE_WORKSPACE_ROOT/packaging-skills/skills/alpha" "$HOME/.claude-personal/skills/alpha"
    ln -s "$HOME/elsewhere/graphify" "$HOME/.claude-personal/skills/graphify"

    run_with_fake_ssot '_claude_account_setup_one personal "$HOME/.claude-personal"'
    assert_success
    before="$(ls -la "$HOME/.claude-personal/skills")"

    run_with_fake_ssot '_claude_account_setup_one personal "$HOME/.claude-personal"'
    assert_success
    refute_output --partial "symlink:"
    refute_output --partial "removed workspace skill link"
    after="$(ls -la "$HOME/.claude-personal/skills")"
    [ "$before" = "$after" ]

    # docs/ remains a symlink; skills/ remains a real directory.
    [ -L "$HOME/.claude-personal/docs" ]
    [ -d "$HOME/.claude-personal/skills" ]
    [ ! -L "$HOME/.claude-personal/skills" ]
    [ ! -L "$HOME/.claude-personal/skills/alpha" ]
    [ -L "$HOME/.claude-personal/skills/graphify" ]
    # No backups created on the second run — state was already correct.
    [ -z "$(ls -d "$HOME/.claude-personal/skills-"*-original "$HOME/.claude-personal/skills.original" 2>/dev/null)" ]
    [ -z "$(ls -d "$HOME/.claude-personal/docs-"*-original "$HOME/.claude-personal/docs.original" 2>/dev/null)" ]
}

@test "claude/setup.sh prunes workspace links in every account and reports the count" {
    _setup_sh_prereqs
    _ws="$HOME/ws-root"
    mkdir -p "$_ws/packaging-skills/skills/alpha" "$_ws/packaging-skills/.git"
    : > "$_ws/packaging-skills/skills/alpha/SKILL.md"
    mkdir -p "$HOME/.claude-personal/skills"
    ln -s "$_ws/packaging-skills/skills/alpha" "$HOME/.claude-personal/skills/alpha"

    run_in_bash "export WORKSPACE_ROOT='$_ws' CLAUDE_ENABLED_ACCOUNTS=personal; CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success
    assert_output --partial "워크스페이스 스킬 링크 정리 1개"
    [ ! -e "$HOME/.claude-personal/skills/alpha" ] && [ ! -L "$HOME/.claude-personal/skills/alpha" ]
    [ -d "$HOME/.claude-personal/skills" ] && [ ! -L "$HOME/.claude-personal/skills" ]

    # Second run: nothing left to prune.
    run_in_bash "export WORKSPACE_ROOT='$_ws' CLAUDE_ENABLED_ACCOUNTS=personal; CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success
    assert_output --partial "워크스페이스 스킬 링크 정리 0개"
}

@test "issue #575: claude-accounts no longer exposes the skills-sync subcommand" {
    run_in_bash 'shopt -s expand_aliases; eval "claude-accounts -h"'
    assert_success
    refute_output --partial "skills-sync"
}

@test "issue #575: claude_skills_sync, _claude_dir_sync_one, claude-mount-* are gone" {
    run_in_bash 'declare -F claude_skills_sync claude_mount_skills claude_mount_docs claude_mount_all _claude_dir_sync_one _claude_count_dir_sync _claude_ensure_bind_mount 2>&1 || true'
    refute_output --partial "claude_skills_sync"
    refute_output --partial "claude_mount_skills"
    refute_output --partial "claude_mount_docs"
    refute_output --partial "claude_mount_all"
    refute_output --partial "_claude_dir_sync_one"
    refute_output --partial "_claude_count_dir_sync"
    refute_output --partial "_claude_ensure_bind_mount"
}

# ---------- Issue #500: setup.sh / migrate 자동화 갭 보강 ----------

@test "issue #500-F1 → #584: setup.sh fails fast when tracked settings.json is missing" {
    # Issue #584 promoted claude/settings.json to a tracked SSOT, so the
    # #500-F1 auto-bootstrap-from-template path was retired — the SSOT is
    # always expected to be present in any healthy checkout. setup.sh
    # now refuses to run rather than silently fabricating one. This test
    # pins that refusal so a future re-introduction of an auto-bootstrap
    # cannot silently re-land.
    _setup_sh_prereqs
    rm -f "${DOTFILES_ROOT}/claude/settings.json"
    ln -s "${DOTFILES_ROOT}" "$HOME/dotfiles"

    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_failure
    assert_output --partial "settings.json 없음"
    [ ! -f "${DOTFILES_ROOT}/claude/settings.json" ]
}

@test "issue #500-F1: setup.sh leaves existing settings.json untouched (idempotent)" {
    _setup_sh_prereqs
    # _setup_sh_prereqs 가 이미 template -> settings.json 복사를 해두었음.
    sentinel='__issue_500_idempotent_marker__'
    cp "${DOTFILES_ROOT}/claude/settings.json" "${DOTFILES_ROOT}/claude/settings.json.before"
    # 사용자 편집 흔적을 남겨 두번째 실행 후에도 보존되는지 검증.
    jq --arg s "$sentinel" '. + {marker: $s}' \
        "${DOTFILES_ROOT}/claude/settings.json" > "${DOTFILES_ROOT}/claude/settings.json.tmp" \
        && mv "${DOTFILES_ROOT}/claude/settings.json.tmp" "${DOTFILES_ROOT}/claude/settings.json"
    ln -s "${DOTFILES_ROOT}" "$HOME/dotfiles"

    run_in_bash "CLAUDE_SKIP_BIND_MOUNT=1 CLAUDE_SKIP_SUDOERS=1 bash '${DOTFILES_ROOT}/claude/setup.sh'"
    assert_success
    refute_output --partial "자동 부트스트랩"
    grep -q "$sentinel" "${DOTFILES_ROOT}/claude/settings.json"
}

@test "issue #500-F2: claude_yolo restores missing .claude.json from snapshot" {
    _setup_claude_mock
    mkdir -p "$HOME/.claude-personal"
    # 사용자가 .claude.json 을 삭제했거나 다른 사고로 사라진 상태.
    printf '{"firstStartTime":"x","oauthAccount":{"e":"a@b"},"migrationVersion":5}' \
        > "$HOME/.claude-personal/.claude.json.preserved-by-migrate"

    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; claude_yolo"
    assert_success
    assert_output --partial "missing .claude.json"
    assert_output --partial "Restored"
    [ -f "$HOME/.claude-personal/.claude.json" ]
    grep -q "oauthAccount" "$HOME/.claude-personal/.claude.json"
    grep -q "migrationVersion" "$HOME/.claude-personal/.claude.json"
}

@test "issue #500-F2: claude_yolo silent on missing .claude.json with no snapshot" {
    _setup_claude_mock
    mkdir -p "$HOME/.claude-personal"
    # snapshot 도 없는 fresh PC — 기존 동작 유지 (silent return).

    run_in_bash "export PATH=\"$HOME/bin:\$PATH\"; claude_yolo"
    assert_success
    refute_output --partial "Restored"
    refute_output --partial "missing .claude.json"
}

@test "issue #500-F3: claude_accounts_migrate warns on missing pre-migrate .claude.json" {
    mkdir -p "${DOTFILES_ROOT}/claude/docs"
    mkdir -p "$HOME/.claude/projects"
    # .claude.json 자체가 부재한 디렉토리 (Home-PC 일부 회복 시나리오).

    run_in_bash 'export CLAUDE_SKIP_BIND_MOUNT=1; printf "y\n" | claude_accounts_migrate'
    assert_success
    assert_output --partial "Pre-migrate ~/.claude/.claude.json missing"
    assert_output --partial "sealed snapshot not created"
    # 부재 시에는 sealed snapshot 도 만들어지지 않아야 함.
    [ ! -f "$HOME/.claude-personal/.claude.json.preserved-by-migrate" ]
}

# Issue #344 (per-skill backup scanner pollution) is no longer reachable
# under #575 — skills/ is a single directory symlink with no per-entry
# backups in scanner view. Tests that exercised the legacy path were
# removed with `_claude_dir_sync_one`.

# ---------- _claude_yolo_export_settings_env: gateway env propagation ----------

@test "bash: settings.local.json env block exports to shell process" {
    mkdir -p "$HOME/.claude-test"
    cat > "$HOME/.claude-test/settings.local.json" <<'JSON'
{
  "env": {
    "ANTHROPIC_BASE_URL": "http://gw.example.local:8090",
    "ANTHROPIC_AUTH_TOKEN": "",
    "ANTHROPIC_MODEL": "TestModel-7B",
    "NODE_TLS_REJECT_UNAUTHORIZED": 0,
    "ANTHROPIC_CUSTOM_HEADERS": "x-foo: bar\nx-baz: qux",
    "CUSTOM_EXTRA_VAR": "owner/repo"
  }
}
JSON

    run_in_bash '
        unset ANTHROPIC_BASE_URL ANTHROPIC_AUTH_TOKEN ANTHROPIC_MODEL \
              NODE_TLS_REJECT_UNAUTHORIZED ANTHROPIC_CUSTOM_HEADERS \
              CUSTOM_EXTRA_VAR
        _claude_yolo_export_settings_env "$HOME/.claude-test"
        printf "BASE=[%s]\nTOKEN=[%s]\nMODEL=[%s]\nTLS=[%s]\nHEADERS=[%s]\nEXTRA=[%s]\n" \
            "${ANTHROPIC_BASE_URL}" "${ANTHROPIC_AUTH_TOKEN}" "${ANTHROPIC_MODEL}" \
            "${NODE_TLS_REJECT_UNAUTHORIZED}" "${ANTHROPIC_CUSTOM_HEADERS}" \
            "${CUSTOM_EXTRA_VAR}"
    '
    assert_success
    assert_output --partial "BASE=[http://gw.example.local:8090]"
    assert_output --partial "TOKEN=[]"
    assert_output --partial "MODEL=[TestModel-7B]"
    assert_output --partial "TLS=[0]"
    # ANTHROPIC_CUSTOM_HEADERS has an embedded newline — assert both halves.
    assert_output --partial "HEADERS=[x-foo: bar"
    assert_output --partial "x-baz: qux]"
    assert_output --partial "EXTRA=[owner/repo]"
}

@test "bash: _claude_yolo_export_settings_env silent no-op when file missing" {
    # No settings.local.json under the test dir.
    mkdir -p "$HOME/.claude-empty"

    run_in_bash '
        unset ANTHROPIC_BASE_URL
        _claude_yolo_export_settings_env "$HOME/.claude-empty"
        echo "exit=$?"
        echo "BASE=[${ANTHROPIC_BASE_URL-<unset>}]"
    '
    assert_success
    assert_output --partial "exit=0"
    assert_output --partial "BASE=[<unset>]"
}

@test "bash: _claude_yolo_export_settings_env silent no-op when env block absent" {
    mkdir -p "$HOME/.claude-noenv"
    echo '{"permissions": {"allow": []}}' > "$HOME/.claude-noenv/settings.local.json"

    run_in_bash '
        unset ANTHROPIC_BASE_URL
        _claude_yolo_export_settings_env "$HOME/.claude-noenv"
        echo "exit=$?"
        echo "BASE=[${ANTHROPIC_BASE_URL-<unset>}]"
    '
    assert_success
    assert_output --partial "exit=0"
    assert_output --partial "BASE=[<unset>]"
}

@test "bash: _claude_yolo_export_settings_env in subshell does not leak to caller" {
    # claude_yolo wraps the helper + `command claude` in (...) precisely
    # so that NODE_TLS_REJECT_UNAUTHORIZED=0 (security-relaxing) and the
    # gateway URL do not persist in the caller's interactive shell.
    mkdir -p "$HOME/.claude-iso"
    cat > "$HOME/.claude-iso/settings.local.json" <<'JSON'
{
  "env": {
    "ANTHROPIC_BASE_URL": "http://iso.example.local:8090",
    "NODE_TLS_REJECT_UNAUTHORIZED": 0
  }
}
JSON

    run_in_bash '
        unset ANTHROPIC_BASE_URL NODE_TLS_REJECT_UNAUTHORIZED
        (
            _claude_yolo_export_settings_env "$HOME/.claude-iso"
            echo "INSIDE_BASE=[${ANTHROPIC_BASE_URL}]"
            echo "INSIDE_TLS=[${NODE_TLS_REJECT_UNAUTHORIZED}]"
        )
        echo "OUTSIDE_BASE=[${ANTHROPIC_BASE_URL-<unset>}]"
        echo "OUTSIDE_TLS=[${NODE_TLS_REJECT_UNAUTHORIZED-<unset>}]"
    '
    assert_success
    assert_output --partial "INSIDE_BASE=[http://iso.example.local:8090]"
    assert_output --partial "INSIDE_TLS=[0]"
    assert_output --partial "OUTSIDE_BASE=[<unset>]"
    assert_output --partial "OUTSIDE_TLS=[<unset>]"
}

@test "bash: _claude_yolo_export_settings_env silent no-op on malformed JSON" {
    mkdir -p "$HOME/.claude-bad"
    echo '{invalid json' > "$HOME/.claude-bad/settings.local.json"

    run_in_bash '
        unset ANTHROPIC_BASE_URL
        _claude_yolo_export_settings_env "$HOME/.claude-bad"
        echo "exit=$?"
        echo "BASE=[${ANTHROPIC_BASE_URL-<unset>}]"
    '
    assert_success
    assert_output --partial "exit=0"
    assert_output --partial "BASE=[<unset>]"
}
