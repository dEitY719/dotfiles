#!/usr/bin/env bats
# tests/bats/tools/claude_accounts.bats
# The claude-accounts executable (issue #2146): tools/integrations/claude.sh
# keeps the `claude_accounts` dispatcher as a function and delegates the
# subcommand bodies here; the bodies live in lib/claude_accounts_*.sh.

load '../test_helper'

SCRIPT="${DOTFILES_ROOT}/shell-common/tools/custom/claude_accounts.sh"
LIB_DIR="${DOTFILES_ROOT}/shell-common/tools/custom/lib"

setup() {
    setup_isolated_home
}

teardown() {
    teardown_isolated_home
}

@test "claude_accounts.sh and its libs parse under bash -n" {
    local f
    for f in "$SCRIPT" "$LIB_DIR"/claude_accounts_auth.sh \
        "$LIB_DIR"/claude_accounts_lifecycle.sh "$LIB_DIR"/claude_accounts_skills.sh \
        "$LIB_DIR"/claude_accounts_sync.sh; do
        run bash -n "$f"
        assert_success
    done
}

@test "claude_accounts.sh --help prints the subcommand list" {
    run "$SCRIPT" --help
    assert_success
    assert_output --partial "claude-accounts — Claude Code multi-account management"
    assert_output --partial "repair [--dry-run]"
}

@test "claude_accounts.sh routes each subcommand to its function" {
    run bash -c "
        . '$SCRIPT'
        claude_accounts_status() { echo 'status' \"\$@\"; }
        claude_accounts_init() { echo 'init' \"\$@\"; }
        claude_accounts_migrate() { echo 'migrate' \"\$@\"; }
        claude_accounts_rollback() { echo 'rollback' \"\$@\"; }
        claude_accounts_repair() { echo 'repair' \"\$@\"; }
        claude_accounts_link() { echo 'link' \"\$@\"; }
        claude_accounts_unlink() { echo 'unlink' \"\$@\"; }
        claude_accounts_sync() { echo 'sync' \"\$@\"; }
        claude_accounts_unsync() { echo 'unsync' \"\$@\"; }
        main; main status; main setup; main migrate
        main rollback work; main repair --dry-run; main link x --force; main unlink x
        main sync --apply; main unsync --only hooks
    "
    assert_success
    assert_output "status
status
init
migrate
rollback work
repair --dry-run
link x --force
unlink x
sync --apply
unsync --only hooks"
}

@test "claude_accounts.sh: unknown subcommand fails with help" {
    run "$SCRIPT" bogus
    assert_failure
    assert_output --partial "Unknown subcommand: bogus"
}

@test "claude_accounts.sh list prints enabled accounts with login email" {
    mkdir -p "$HOME/.claude-personal"
    echo '{"oauthAccount":{"emailAddress":"a@b.c"}}' >"$HOME/.claude-personal/.claude.json"
    run env CLAUDE_ENABLED_ACCOUNTS="personal work" "$SCRIPT" list
    assert_success
    assert_line --regexp 'personal.*a@b\.c'
    assert_line --regexp 'work[^@]*-'
}

@test "integrations/claude.sh: dispatcher delegates and moved names stay defined" {
    run bash -c "
        . '${DOTFILES_ROOT}/shell-common/tools/ux_lib/ux_lib.sh'
        . '${DOTFILES_ROOT}/shell-common/tools/integrations/claude.sh'
        for f in claude_accounts claude_accounts_status claude_accounts_init \
            claude_accounts_link _claude_resolve_account _claude_ensure_symlink \
            _claude_prune_workspace_skills _claude_install_herdr_hook \
            _claude_account_setup_one _claude_has_unmigrated_data; do
            declare -F \"\$f\" >/dev/null || echo \"missing \$f\"
        done
        CLAUDE_ENABLED_ACCOUNTS='a b' claude_accounts list
    "
    assert_success
    assert_line --regexp '^ *a '
    assert_line --regexp '^ *b '
}

@test "integrations/claude.sh: lazy loader re-dispatches to the real body (bash, zsh)" {
    local tgt="$TEST_TEMP_HOME/lazy-skills" sh
    for sh in bash zsh; do
        command -v "$sh" >/dev/null 2>&1 || continue
        rm -rf "$tgt"
        : >"$tgt"   # a stray file: the real _claude_prepare_skills_dir backs it up
        run "$sh" -c "
            . '${DOTFILES_ROOT}/shell-common/tools/ux_lib/ux_lib.sh'
            . '${DOTFILES_ROOT}/shell-common/tools/integrations/claude.sh'
            _claude_prepare_skills_dir '$tgt' >/dev/null 2>&1 || exit 1
            [ -d '$tgt' ] && [ -e '$tgt.original' ] || exit 2
            # second call goes straight to the real body (no reload)
            _claude_accounts_load() { return 1; }
            _claude_prepare_skills_dir '$tgt' >/dev/null 2>&1 || exit 3
        "
        assert_success
        rm -rf "$tgt" "$tgt.original"
    done
}

@test "integrations/claude.sh stays under 500 lines" {
    run wc -l <"${DOTFILES_ROOT}/shell-common/tools/integrations/claude.sh"
    assert_success
    [ "$output" -le 500 ]
}

# ---- login (issue #2615) ----

# stub claude: records its call and "logs in" as $STUB_EMAIL (default: --email)
_login_fixture() {
    mkdir -p "$HOME/bin" "$HOME/.claude-work1"
    cat >"$HOME/bin/claude" <<'EOF'
#!/bin/sh
echo "$CLAUDE_CONFIG_DIR $*" >"$HOME/claude.args"
[ -z "${STUB_FAIL:-}" ] || exit 1
printf '{"oauthAccount":{"emailAddress":"%s"}}' "${STUB_EMAIL:-$4}" >"$CLAUDE_CONFIG_DIR/.claude.json"
EOF
    chmod +x "$HOME/bin/claude"
    STORE="$HOME/claude.local.sh"
    printf '# keep\nexport CLAUDE_ACCOUNT_EMAIL_work1="old@x.com"\n' >"$STORE"
}

_login() {
    run env PATH="$HOME/bin:$PATH" CLAUDE_ENABLED_ACCOUNTS="personal work1" \
        CLAUDE_ACCOUNTS_LOCAL_FILE="$STORE" "$SCRIPT" login "$@"
}

@test "login: matching email updates the expected email" {
    _login_fixture
    _login work1 new@x.com
    assert_success
    assert_equal "$(cat "$HOME/claude.args")" "$HOME/.claude-work1 auth login --email new@x.com"
    assert_equal "$(cat "$STORE")" '# keep
export CLAUDE_ACCOUNT_EMAIL_work1=new@x.com'
}

@test "login: stores the signed-in casing, not the typed one" {
    _login_fixture
    STUB_EMAIL=New@x.com _login work1 new@x.com
    assert_success
    grep -qx 'export CLAUDE_ACCOUNT_EMAIL_work1=New@x.com' "$STORE"
}

@test "login: a write that would break the store is refused" {
    _login_fixture
    printf 'if true; then\n    export CLAUDE_ACCOUNT_EMAIL_work1=old@x.com\nfi\n' >"$STORE"
    local before
    before=$(cat "$STORE")
    _login work1 new@x.com
    assert_failure
    assert_equal "$(cat "$STORE")" "$before"
}

@test "expected email: hyphenated account does not borrow another account's" {
    run bash -c ". '$DOTFILES_ROOT/shell-common/tools/custom/lib/claude_accounts_auth.sh'
        CLAUDE_ACCOUNT_EMAIL_work=a@b.co _claude_expected_email work-eng"
    assert_success
    assert_output ""
}

@test "login: no email argument reuses the stored expected email" {
    _login_fixture
    _login work1
    assert_success
    grep -q -- '--email old@x.com' "$HOME/claude.args"
}

@test "login: failed or mismatched login leaves the store unchanged" {
    _login_fixture
    local before
    before=$(cat "$STORE")
    STUB_FAIL=1 _login work1 new@x.com
    assert_failure
    STUB_EMAIL=other@x.com _login work1 new@x.com
    assert_failure
    assert_output --partial "other@x.com"
    assert_equal "$(cat "$STORE")" "$before"
}

@test "login: bad input never reaches claude" {
    _login_fixture
    local bad
    for bad in 'a@b.c;id' 'a$(id)@b.co' 'noat' '-x@b.co' 'a@b@c.co'; do
        _login work1 "$bad"
        assert_failure
    done
    _login nobody a@b.co
    assert_failure
    [ ! -e "$HOME/claude.args" ]
}

@test "login: warns when another account already uses the email" {
    _login_fixture
    mkdir -p "$HOME/.claude-personal"
    echo '{"oauthAccount":{"emailAddress":"new@x.com"}}' >"$HOME/.claude-personal/.claude.json"
    _login work1 new@x.com
    assert_success
    assert_output --partial "personal"
}

@test "login: --help shows the login example" {
    run "$SCRIPT" --help
    assert_output --partial "claude-accounts login work1 deity719@gmail.com"
}
