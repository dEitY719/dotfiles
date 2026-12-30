#!/usr/bin/env bats
# tests/bats/integrations/senv_ssh.bats
# senv ssh backup / restore (#2698): the SSH private key travels between PCs
# through the vault repo, encrypted to the age key in keys.txt.
#
# Same fixture style as senv_vault_push.bats: the REAL age + ssh-keygen (skip
# when absent), an isolated HOME, a fixture vault clone and a local bare remote.

load '../test_helper'

_SS_SOPS_BIN=$(mise which sops 2>/dev/null || true)
_SS_AGE_BIN=$(mise which age 2>/dev/null || true)

setup() {
    setup_isolated_home
    [ -n "$_SS_SOPS_BIN" ] && [ -n "$_SS_AGE_BIN" ] || skip "sops/age (mise) not installed"
    command -v ssh-keygen >/dev/null 2>&1 || skip "ssh-keygen not installed"
    TOOLS="$(dirname "$_SS_SOPS_BIN"):$(dirname "$_SS_AGE_BIN")"

    SSH_KEY="$HOME/.ssh/id_ed25519"
    KEYS="$HOME/.config/sops/age/keys.txt"
    VAULT="$TEST_TEMP_HOME/vault"
    REMOTE="$TEST_TEMP_HOME/vault-remote.git"
    ORIG="$TEST_TEMP_HOME/orig"
    mkdir -p "$(dirname "$KEYS")" "$ORIG"
    PATH="$TOOLS:$PATH" age-keygen -o "$KEYS" >/dev/null 2>&1
    _new_ssh_key
    cp -p "$SSH_KEY" "$SSH_KEY.pub" "$ORIG/"

    git init -q --bare -b main "$REMOTE"
    git init -q -b main "$VAULT"
    git -C "$VAULT" config user.email t@example.test
    git -C "$VAULT" config user.name t
    git -C "$VAULT" config core.hooksPath /dev/null
    printf 'vault\n' >"$VAULT/README"
    git -C "$VAULT" add README
    git -C "$VAULT" commit -q -m init
    git -C "$VAULT" remote add origin "$REMOTE"
    git -C "$VAULT" push -q -u origin main
    git -C "$VAULT" remote set-head origin main
}

teardown() {
    teardown_isolated_home
}

# Replace ~/.ssh/id_ed25519 with a fresh key, as git/setup.sh does on a new PC.
_new_ssh_key() {
    rm -rf "$HOME/.ssh"
    mkdir -m 700 "$HOME/.ssh"
    ssh-keygen -q -t ed25519 -N "" -C "pc-$RANDOM" -f "$SSH_KEY"
}

_ss() {
    run "${SS_SHELL:-bash}" -c "
        export SENV_VAULT_DIR='$VAULT' HOME='$HOME'
        export DOTFILES_FORCE_INIT=1 DOTFILES_TEST_MODE=1 TERM=dumb
        export PATH='$TOOLS:/usr/bin:/bin'
        unset SOPS_AGE_KEY_FILE
        . '$_BATS_REAL_SHELL_COMMON/tools/ux_lib/ux_lib.sh'
        . '$_BATS_REAL_SHELL_COMMON/tools/integrations/sops.sh'
        export SHELL_COMMON='$TEST_TEMP_HOME/dot/shell-common' # not this repo's .sops.yaml
        $1
    " </dev/null
}

_remote_commits() {
    git --git-dir="$REMOTE" rev-list --count main
}

# Names, contents and modes of everything in ~/.ssh.
_ssh_state() {
    find "$HOME/.ssh" -printf '%p %m %T@\n' | sort
    find "$HOME/.ssh" -type f -exec sha256sum {} + | sort
}

@test "backup commits and pushes only the encrypted key and .pub" {
    _ss "senv ssh backup"
    assert_success
    [ "$(_remote_commits)" -eq 2 ]
    [ "$(git --git-dir="$REMOTE" show --name-only --format= main | tr '\n' '|')" = "secrets/ssh/id_ed25519.age|secrets/ssh/id_ed25519.pub|" ]
    cmp "$ORIG/id_ed25519.pub" "$VAULT/secrets/ssh/id_ed25519.pub"
    # The private key is nowhere in the work tree, the history or the output.
    local line
    line=$(sed -n 2p "$ORIG/id_ed25519")
    if grep -rqF -e "$line" -e "OPENSSH PRIVATE KEY" "$VAULT"; then fail "plaintext in the vault"; fi
    if git -C "$VAULT" log -p | grep -qF "OPENSSH PRIVATE KEY"; then fail "plaintext in history"; fi
    refute_output --partial "$line"
    [ -z "$(git -C "$VAULT" status --porcelain)" ]
}

@test "backup again with the same key changes nothing" {
    _ss "senv ssh backup"
    _ss "senv ssh backup"
    assert_success
    assert_output --partial "no change"
    [ "$(_remote_commits)" -eq 2 ]
}

@test "backup retries the push after a failed one" {
    git -C "$VAULT" remote set-url --push origin "$TEST_TEMP_HOME/nope.git"
    _ss "senv ssh backup"
    assert_failure
    assert_output --partial "push failed"
    git -C "$VAULT" remote set-url --push origin "$REMOTE"
    _ss "senv ssh backup"
    assert_success
    [ "$(_remote_commits)" -eq 2 ]
}

@test "backup keeps a different key in the vault unless -f is given" {
    _ss "senv ssh backup"
    _new_ssh_key
    _ss "senv ssh backup"
    assert_failure
    assert_output --partial "senv ssh backup -f"
    [ "$(_remote_commits)" -eq 2 ]
    [ -z "$(git -C "$VAULT" status --porcelain)" ]
    cmp "$ORIG/id_ed25519.pub" "$VAULT/secrets/ssh/id_ed25519.pub"

    _ss "senv ssh backup -f"
    assert_success
    [ "$(_remote_commits)" -eq 3 ]
    cmp "$SSH_KEY.pub" "$VAULT/secrets/ssh/id_ed25519.pub"
}

@test "backup refuses an age key that is not a recipient in the dotfiles .sops.yaml" {
    mkdir -p "$TEST_TEMP_HOME/dot"
    printf 'creation_rules:\n  - age: age1other\n' >"$TEST_TEMP_HOME/dot/.sops.yaml"
    _ss "senv ssh backup -f"
    assert_failure
    assert_output --partial "not a recipient"
    [ "$(_remote_commits)" -eq 1 ]
    printf 'creation_rules:\n  - age: %s\n' "$(PATH="$TOOLS:$PATH" age-keygen -y "$KEYS")" >"$TEST_TEMP_HOME/dot/.sops.yaml"
    _ss "senv ssh backup"
    assert_success
}

@test "backup -f encrypts the same SSH key again to the current age key" {
    _ss "senv ssh backup"
    cp "$KEYS" "$ORIG/old-keys"
    PATH="$TOOLS:$PATH" age-keygen -o "$ORIG/new-keys" >/dev/null 2>&1
    cat "$ORIG/new-keys" "$ORIG/old-keys" >"$KEYS"
    _ss "senv ssh backup -f"
    assert_success
    [ "$(_remote_commits)" -eq 3 ]
    PATH="$TOOLS:$PATH" age -d -i "$ORIG/new-keys" "$VAULT/secrets/ssh/id_ed25519.age" | cmp - "$SSH_KEY"
}

@test "backup sees a different key that another PC pushed" {
    git clone -q "$REMOTE" "$TEST_TEMP_HOME/vault-pc2"
    _ss "senv ssh backup"
    git -C "$TEST_TEMP_HOME/vault-pc2" config core.hooksPath /dev/null
    VAULT="$TEST_TEMP_HOME/vault-pc2"
    _new_ssh_key
    _ss "senv ssh backup"
    assert_failure
    assert_output --partial "senv ssh backup -f"
    [ "$(_remote_commits)" -eq 2 ]
}

@test "backup refuses when other changes are staged in the vault" {
    printf 'x\n' >"$VAULT/other"
    git -C "$VAULT" add other
    _ss "senv ssh backup"
    assert_failure
    [ "$(_remote_commits)" -eq 1 ]
    [ ! -e "$VAULT/secrets/ssh" ]
}

@test "backup without a usable SSH key or keys.txt fails and leaves the vault alone" {
    printf 'not a key\n' >"$SSH_KEY"
    _ss "senv ssh backup"
    assert_failure
    rm "$SSH_KEY"
    _ss "senv ssh backup"
    assert_failure
    assert_output --partial "$SSH_KEY"
    _new_ssh_key
    rm "$KEYS"
    _ss "senv ssh backup"
    assert_failure
    assert_output --partial "senv key setup"
    [ -z "$(git -C "$VAULT" status --porcelain)" ]
    [ "$(_remote_commits)" -eq 1 ]
}

@test "restore on a PC without ~/.ssh gives the original bytes, mode 600" {
    _ss "senv ssh backup"
    rm -rf "$HOME/.ssh"
    _ss "umask 022; senv ssh restore"
    assert_success
    cmp "$ORIG/id_ed25519" "$SSH_KEY"
    cmp "$ORIG/id_ed25519.pub" "$SSH_KEY.pub"
    [ "$(stat -c %a "$SSH_KEY")" = 600 ]
    [ "$(stat -c %a "$HOME/.ssh")" = 700 ]
    [ "$(ls -A "$HOME/.ssh" | wc -l)" -eq 2 ]
}

@test "restore pulls a backup that another PC pushed" {
    git clone -q "$REMOTE" "$TEST_TEMP_HOME/vault-pc2"
    _ss "senv ssh backup"
    VAULT="$TEST_TEMP_HOME/vault-pc2"
    rm -rf "$HOME/.ssh"
    _ss "senv ssh restore"
    assert_success
    cmp "$ORIG/id_ed25519" "$SSH_KEY"
}

@test "restore keeps a different existing key under a timestamped name" {
    _ss "senv ssh backup"
    _new_ssh_key
    cp "$SSH_KEY" "$ORIG/new"
    cp "$SSH_KEY.pub" "$ORIG/new.pub"
    _ss "senv ssh restore"
    assert_success
    cmp "$ORIG/id_ed25519" "$SSH_KEY"
    cmp "$ORIG/id_ed25519.pub" "$SSH_KEY.pub"
    local saved
    saved=$(find "$HOME/.ssh" -name 'id_ed25519.bak-*' ! -name '*.pub')
    [[ "$saved" =~ id_ed25519\.bak-[0-9]{8}-[0-9]{6}$ ]]
    cmp "$ORIG/new" "$saved"
    cmp "$ORIG/new.pub" "$saved.pub"
    [ "$(stat -c %a "$saved")" = 600 ]
    assert_output --partial "$saved"
}

@test "restore with the same key changes nothing" {
    _ss "senv ssh backup"
    local before
    before=$(_ssh_state)
    _ss "senv ssh restore"
    assert_success
    [ "$(_ssh_state)" = "$before" ]
}

@test "restore with the same key only warns about an open mode" {
    _ss "senv ssh backup"
    chmod 644 "$SSH_KEY"
    _ss "senv ssh restore"
    assert_success
    assert_output --partial "chmod 600 $SSH_KEY"
    [ "$(stat -c %a "$SSH_KEY")" = 644 ]
}

@test "backup and restore work under noclobber" {
    _ss "set -C; senv ssh backup"
    assert_success
    _ss "set -C; senv ssh backup"
    assert_success
    _new_ssh_key
    _ss "set -C; senv ssh restore"
    assert_success
    cmp "$ORIG/id_ed25519" "$SSH_KEY"
}

@test "restore does not write through a symlinked .pub" {
    _ss "senv ssh backup"
    _new_ssh_key
    mv "$SSH_KEY.pub" "$ORIG/linked.pub"
    cp "$ORIG/linked.pub" "$ORIG/linked.before"
    ln -s "$ORIG/linked.pub" "$SSH_KEY.pub"
    _ss "senv ssh restore"
    assert_success
    cmp "$ORIG/linked.before" "$ORIG/linked.pub"
    cmp "$ORIG/id_ed25519.pub" "$SSH_KEY.pub"
}

@test "restore leaves ~/.ssh alone and fails when decryption fails" {
    _ss "senv ssh backup"
    _new_ssh_key
    rm "$KEYS"
    PATH="$TOOLS:$PATH" age-keygen -o "$KEYS" >/dev/null 2>&1
    local before
    before=$(_ssh_state)
    _ss "senv ssh restore"
    assert_failure
    [ "$(_ssh_state)" = "$before" ]

    rm -rf "$HOME/.ssh"
    _ss "senv ssh restore"
    assert_failure
    [ ! -e "$HOME/.ssh" ]
}

@test "restore refuses a vault file that holds something else than an SSH key" {
    mkdir -p "$VAULT/secrets/ssh"
    printf 'hello\n' | PATH="$TOOLS:$PATH" age -a -r "$(PATH="$TOOLS:$PATH" age-keygen -y "$KEYS")" -o "$VAULT/secrets/ssh/id_ed25519.age"
    local before
    before=$(find "$HOME/.ssh" -type f -exec sha256sum {} + | sort)
    _ss "senv ssh restore"
    assert_failure
    [ "$(find "$HOME/.ssh" -type f -exec sha256sum {} + | sort)" = "$before" ]
}

@test "restore without a backup or without the vault remote fails with a next step" {
    _ss "senv ssh restore"
    assert_failure
    assert_output --partial "senv ssh backup"
    git -C "$VAULT" remote set-url origin "$TEST_TEMP_HOME/nope.git"
    _ss "senv ssh restore"
    assert_failure
    assert_output --partial "gh auth login"
    cmp "$ORIG/id_ed25519" "$SSH_KEY"
}

@test "ssh rejects unknown subcommands and options" {
    for args in "" bogus "backup --bogus" "restore extra"; do
        _ss "senv ssh $args"
        [ "$status" -eq 2 ]
    done
    [ "$(_remote_commits)" -eq 1 ]
}

@test "zsh: backup then restore round trip" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
    SS_SHELL=zsh _ss "senv ssh backup"
    assert_success
    _new_ssh_key
    SS_SHELL=zsh _ss "senv ssh restore"
    assert_success
    cmp "$ORIG/id_ed25519" "$SSH_KEY"
}

@test "senv usage and sops-help list both commands and the new PC order" {
    _ss "senv"
    assert_success
    assert_output --partial "ssh backup"
    assert_output --partial "ssh restore"
    assert_output --partial "-> senv ssh restore"
    run_in_bash "sops_help usage; sops_help newpc"
    assert_success
    assert_output --partial "senv ssh backup"
    assert_output --partial "gh auth login -> senv key setup -> senv ssh restore"
}
