#!/usr/bin/env bats
# tests/bats/functions/senv.bats
# senv: per-project .env encryption wrapper around sops (issue #1833).
# sops / age-keygen are stubs: the "encrypted" file is a plain copy, and every
# sops call is logged so the dotenv type flags can be asserted.

load '../test_helper'

setup() {
    setup_isolated_home
    STUB_BIN="$TEST_TEMP_HOME/stubbin"
    KEY_FILE="$TEST_TEMP_HOME/.config/sops/age/keys.txt"
    PROJ="$TEST_TEMP_HOME/proj"
    SOPS_LOG="$TEST_TEMP_HOME/sops.log"
    mkdir -p "$STUB_BIN" "$(dirname "$KEY_FILE")" "$PROJ"
    cat >"$STUB_BIN/sops" <<STUB
#!/bin/sh
echo "\$*" >>"$SOPS_LOG"
[ -n "\${SOPS_STUB_FAIL-}" ] && { echo "stub decrypt failure" >&2; exit 1; }
for last in "\$@"; do :; done
case "\$1" in -e | -d) cat "\$last" ;; esac
STUB
    # Derives "public keys" only from a file that looks like a private key.
    cat >"$STUB_BIN/age-keygen" <<'STUB'
#!/bin/sh
[ "$1" = "-y" ] && grep -q AGE-SECRET-KEY "$2" && { echo "age1first"; echo "age1second"; echo "AGE-SECRET-KEY-1LEAK"; }
STUB
    # age -p / -d stand-in: the "locked" file is a plain copy.
    cat >"$STUB_BIN/age" <<'STUB'
#!/bin/sh
out=""
while [ $# -gt 1 ]; do
    case "$1" in -o) out="$2"; shift ;; esac
    shift
done
if [ -n "$out" ]; then cat "$1" >"$out"; else cat "$1"; fi
STUB
    chmod +x "$STUB_BIN/sops" "$STUB_BIN/age-keygen" "$STUB_BIN/age"
    printf 'AGE-SECRET-KEY-1LEAK\n' >"$KEY_FILE"
    chmod 600 "$KEY_FILE"
}

teardown() {
    teardown_isolated_home
}

# Run senv inside the project dir with the stubs first on PATH.
_senv() {
    run_in_bash "PATH='$STUB_BIN:/usr/bin:/bin'; cd '$PROJ' && $1"
}

@test "init writes .sops.yaml + .gitignore and is idempotent" {
    _senv "senv init"
    assert_success
    grep -qF "path_regex: '(^|/)\\.(enc\\.)?env(\\.enc)?\$'" "$PROJ/.sops.yaml"
    # The written regex matches .env, .enc.env and legacy .env.enc only.
    re=$(sed -n "s/.*path_regex: '\(.*\)'/\1/p" "$PROJ/.sops.yaml")
    for f in .env .enc.env .env.enc sub/.enc.env; do echo "$f" | grep -qE "$re"; done
    [ -z "$(echo ".env.local" | grep -E "$re")" ]
    grep -qx "    age: age1first,age1second" "$PROJ/.sops.yaml"
    [ "$(grep -c SECRET "$PROJ/.sops.yaml")" -eq 0 ]
    [ "$(cat "$PROJ/.gitignore")" = ".env" ]
    assert_output --partial "git add .sops.yaml .gitignore .enc.env"

    echo "# edited" >>"$PROJ/.sops.yaml"
    _senv "senv init"
    assert_success
    assert_output --partial "already exists"
    grep -q "# edited" "$PROJ/.sops.yaml"
    [ "$(grep -cx '.env' "$PROJ/.gitignore")" -eq 1 ]
}

@test "init appends .env on its own line to a .gitignore without trailing newline" {
    printf 'node_modules' >"$PROJ/.gitignore"
    _senv "senv init"
    assert_success
    [ "$(cat "$PROJ/.gitignore")" = "$(printf 'node_modules\n.env')" ]
}

@test "init without a key file fails with a setup hint" {
    rm "$KEY_FILE"
    _senv "senv init"
    assert_failure
    assert_output --partial "sops-help setup"
    [ ! -e "$PROJ/.sops.yaml" ]
}

@test "enc calls sops with dotenv flags and writes .enc.env by default" {
    printf 'FOO=1\n' >"$PROJ/.env"
    : >"$PROJ/.sops.yaml"
    _senv "senv enc"
    assert_success
    assert_output --partial ".env -> .enc.env"
    grep -qx -- "-e --input-type dotenv --output-type dotenv .env" "$SOPS_LOG"
    [ "$(cat "$PROJ/.enc.env")" = "FOO=1" ]
    [ ! -e "$PROJ/.env.enc" ]
}

@test "enc with an explicit file keeps the <file>.enc name" {
    printf 'FOO=2\n' >"$PROJ/prod.env"
    : >"$PROJ/.sops.yaml"
    _senv "senv enc prod.env"
    assert_success
    [ "$(cat "$PROJ/prod.env.enc")" = "FOO=2" ]
    [ ! -e "$PROJ/.enc.env" ]
}

@test "enc without .sops.yaml hints senv init; failed sops keeps old .enc.env" {
    printf 'FOO=1\n' >"$PROJ/.env"
    _senv "senv enc"
    assert_failure
    assert_output --partial "senv init"

    : >"$PROJ/.sops.yaml"
    echo "OLD" >"$PROJ/.enc.env"
    _senv "SOPS_STUB_FAIL=1 senv enc"
    assert_failure
    [ "$(cat "$PROJ/.enc.env")" = "OLD" ]
    [ "$(find "$PROJ" -name '.enc.env.*' | wc -l)" -eq 0 ]
}

@test "dec refuses to overwrite without -f; -f works and sets mode 600" {
    printf 'FOO=new\n' >"$PROJ/.enc.env"
    echo "FOO=old" >"$PROJ/.env"
    _senv "senv dec"
    assert_failure
    assert_output --partial "senv dec -f"
    [ "$(cat "$PROJ/.env")" = "FOO=old" ]

    _senv "senv dec -f"
    assert_success
    [ "$(cat "$PROJ/.env")" = "FOO=new" ]
    [ "$(stat -c '%a' "$PROJ/.env")" = "600" ]
    grep -qx -- "-d --input-type dotenv --output-type dotenv .enc.env" "$SOPS_LOG"
}

@test "edit passes dotenv flags" {
    printf 'FOO=1\n' >"$PROJ/.enc.env"
    _senv "senv edit"
    assert_success
    grep -qx -- "edit --input-type dotenv --output-type dotenv .enc.env" "$SOPS_LOG"
}

@test "run exports vars literally and never evals" {
    printf '# c\n\nFOO=hello world\nBAR=$(touch pwned)\nbad-key=x\n' >"$PROJ/.enc.env"
    _senv "senv run sh -c 'printf \"%s|%s\\n\" \"\$FOO\" \"\$BAR\"'"
    assert_success
    assert_output 'hello world|$(touch pwned)'
    [ ! -e "$PROJ/pwned" ]
}

@test "run propagates the command exit code" {
    printf 'FOO=1\n' >"$PROJ/.enc.env"
    _senv "senv run sh -c 'exit 7'"
    [ "$status" -eq 7 ]
}

@test "run does not execute the command when decryption fails" {
    printf 'FOO=1\n' >"$PROJ/.enc.env"
    _senv "SOPS_STUB_FAIL=1 senv run touch ran"
    assert_failure
    assert_output --partial "command not run"
    [ ! -e "$PROJ/ran" ]
}

@test "unknown subcommand returns 2 with usage; no args prints usage" {
    _senv "senv bogus"
    [ "$status" -eq 2 ]
    assert_output --partial "unknown senv command: bogus"
    _senv "senv"
    assert_success
    [ "$(printf '%s\n' "$output" | wc -l)" -le 27 ]
    assert_output --partial "키 백업: senv key export -> cp ~/senv-key.age ~/para/project/vault/secrets/"
    assert_output --partial "새 PC: gh auth login -> senv key setup (passphrase 만 입력)"
    assert_output --partial "수동: git clone https://github.com/dEitY719/vault.git ~/para/project/vault"
    assert_output --partial "-> senv key import ~/para/project/vault/secrets/senv-key.age"
    assert_output --partial "-> cd ~/dotfiles && senv check"
    assert_output --partial "passphrase 변경/분실: sops-help newpc"
    assert_output --partial "key setup         새 PC 1회: vault clone/pull -> key import -> senv check"
    refute_output --partial "senv dec -f"
}

@test "no help, alias or doc still points at the retired ~/para/area/vault path (#2239)" {
    run grep -rn "para/area/vault" "$DOTFILES_ROOT/shell-common" "$DOTFILES_ROOT/docs/guide/commands"
    assert_failure 1
    run_in_bash "alias cd-vault"
    assert_output --partial "cd ~/para/project/vault"
}

@test "missing sops hints install-sops-age" {
    rm "$STUB_BIN/sops"
    _senv "senv enc"
    assert_failure
    assert_output --partial "install-sops-age"
}

@test "zsh: run exports literally and propagates exit code" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
    printf 'FOO=a b\nBAR=$(touch pwned)\n' >"$PROJ/.enc.env"
    run_in_zsh "PATH='$STUB_BIN:/usr/bin:/bin'; cd '$PROJ' && senv run sh -c 'echo \"\$FOO|\$BAR\"; exit 5'"
    [ "$status" -eq 5 ]
    assert_output 'a b|$(touch pwned)'
    [ ! -e "$PROJ/pwned" ]
}

# --- #2058: .enc.env detection, check, key show/import/export -------------

# Stand-in for an interactive terminal: age (stubbed) needs no passphrase.
TTY_OK='_senv_has_tty() { return 0; };'

@test "dec/run/edit/check fall back to legacy .env.enc when .enc.env is absent" {
    printf 'FOO=1\n' >"$PROJ/.env.enc"
    _senv "senv dec"
    assert_success
    [ "$(cat "$PROJ/.env")" = "FOO=1" ]
    grep -qx -- "-d --input-type dotenv --output-type dotenv .env.enc" "$SOPS_LOG"
    _senv "senv run sh -c 'echo \$FOO'"
    assert_output "1"
    _senv "senv edit"
    grep -qx -- "edit --input-type dotenv --output-type dotenv .env.enc" "$SOPS_LOG"
    _senv "senv check"
    assert_output --partial "decrypts: .env.enc"
}

@test "dec prefers .enc.env over .env.enc; an explicit file wins" {
    printf 'FOO=a\n' >"$PROJ/.env.enc"
    printf 'FOO=b\n' >"$PROJ/.enc.env"
    _senv "senv dec"
    [ "$(cat "$PROJ/.env")" = "FOO=b" ]
    _senv "senv dec -f .env.enc"
    [ "$(cat "$PROJ/.env")" = "FOO=a" ]
}

@test "missing ciphertext errors name the standard .enc.env" {
    _senv "senv run true"
    assert_failure
    assert_output --partial ".enc.env (or legacy .env.enc) not found"
    _senv "senv dec"
    assert_failure
    assert_output --partial "input not found: .enc.env"
}

@test "senv help and sops-help workflow use .enc.env" {
    _senv "senv"
    assert_output --partial "encrypt .env -> .enc.env"
    _senv "sops_help newproject; sops_help usage"
    assert_success
    assert_output --partial "senv enc    # .env -> .enc.env"
    assert_output --partial "git add .sops.yaml .gitignore .enc.env"
    refute_output --partial "git add .sops.yaml .gitignore .env.enc"
}

@test "check passes and never prints plaintext" {
    printf 'creation_rules:\n  - age: age1first\n' >"$PROJ/.sops.yaml"
    printf 'FOO=topsecret\n' >"$PROJ/.enc.env"
    _senv "senv check"
    assert_success
    assert_output --partial "decrypts: .enc.env"
    refute_output --partial "topsecret"
    refute_output --partial "AGE-SECRET-KEY"
}

@test "check reports each failure with a next step" {
    printf 'creation_rules:\n  - age: age1other\n' >"$PROJ/.sops.yaml"
    printf 'FOO=topsecret\n' >"$PROJ/.enc.env"
    chmod 644 "$KEY_FILE"
    _senv "SOPS_STUB_FAIL=1 senv check"
    assert_failure
    assert_output --partial "chmod 600"
    assert_output --partial "not a recipient"
    assert_output --partial "cannot decrypt"
    refute_output --partial "topsecret"

    rm "$KEY_FILE"
    _senv "senv check"
    assert_failure
    assert_output --partial "senv key import"
}

@test "key show prints only the public key and the match result" {
    printf 'creation_rules:\n  - age: age1second\n' >"$PROJ/.sops.yaml"
    _senv "senv key show"
    assert_success
    assert_output --partial "age1first age1second"
    assert_output --partial "matches .sops.yaml"
    refute_output --partial "AGE-SECRET-KEY"

    printf 'creation_rules:\n  - age: age1other\n' >"$PROJ/.sops.yaml"
    _senv "senv key show"
    assert_failure
    assert_output --partial "not a recipient"
}

@test "key import refuses without a tty and over an existing key without -f" {
    cp "$KEY_FILE" "$TEST_TEMP_HOME/senv-key.age"
    _senv "senv key import </dev/null"
    assert_failure
    assert_output --partial "already exists"

    rm "$KEY_FILE"
    _senv "senv key import </dev/null"
    assert_failure
    assert_output --partial "no terminal"
    [ ! -e "$KEY_FILE" ]
}

@test "key import installs the key with mode 600 and checks .sops.yaml" {
    printf 'AGE-SECRET-KEY-1NEW\n' >"$TEST_TEMP_HOME/senv-key.age"
    rm -r "$(dirname "$KEY_FILE")"
    printf 'creation_rules:\n  - age: age1first\n' >"$PROJ/.sops.yaml"
    _senv "$TTY_OK senv key import"
    assert_success
    assert_output --partial "matches .sops.yaml"
    [ "$(cat "$KEY_FILE")" = "AGE-SECRET-KEY-1NEW" ]
    [ "$(stat -c '%a' "$KEY_FILE")" = "600" ]

    printf 'creation_rules:\n  - age: age1other\n' >"$PROJ/.sops.yaml"
    _senv "$TTY_OK senv key import -f"
    assert_success
    assert_output --partial "not a recipient"
}

@test "key import rejects a file that is not an age key and leaves no key" {
    printf 'garbage\n' >"$PROJ/k.age"
    rm "$KEY_FILE"
    _senv "$TTY_OK senv key import k.age"
    assert_failure
    [ ! -e "$KEY_FILE" ]
    [ "$(find "$(dirname "$KEY_FILE")" -type f | wc -l)" -eq 0 ]
}

# git stand-in for key setup: logs its arguments, and a clone creates a vault
# holding the locked key. The dotfiles root is an isolated tree with .enc.env.
_key_setup_env() {
    GIT_LOG="$TEST_TEMP_HOME/git.log"
    VAULT="$TEST_TEMP_HOME/para/project/vault"
    DOT="$TEST_TEMP_HOME/dot"
    cat >"$STUB_BIN/git" <<STUB
#!/bin/sh
echo "\$*" >>"$GIT_LOG"
[ -n "\${GIT_STUB_FAIL-}" ] && { echo "fatal: Authentication failed" >&2; exit 128; }
[ "\$1" = clone ] || exit 0
mkdir -p "\$3/.git" "\$3/secrets"
printf 'AGE-SECRET-KEY-1NEW\n' >"\$3/secrets/senv-key.age"
STUB
    chmod +x "$STUB_BIN/git"
    : >"$GIT_LOG"
    mkdir -p "$DOT"
    printf 'creation_rules:\n  - age: age1first\n' >"$DOT/.sops.yaml"
    printf 'FOO=1\n' >"$DOT/.enc.env"
}

_key_setup() {
    _senv "$TTY_OK export SHELL_COMMON='$DOT/shell-common'; $1 senv key setup"
}

@test "key setup clones a missing vault, imports the key and checks the dotfiles root" {
    _key_setup_env
    rm "$KEY_FILE"
    _key_setup
    assert_success
    [ "$(cat "$GIT_LOG")" = "clone https://github.com/dEitY719/vault.git $VAULT" ]
    [ "$(cat "$KEY_FILE")" = "AGE-SECRET-KEY-1NEW" ]
    assert_output --partial "decrypts: .enc.env"
    [ ! -e "$DOT/.env" ]
}

@test "key setup pulls an existing vault (SENV_VAULT_DIR) before the import" {
    _key_setup_env
    rm "$KEY_FILE"
    mkdir -p "$TEST_TEMP_HOME/v/.git" "$TEST_TEMP_HOME/v/secrets"
    printf 'AGE-SECRET-KEY-1NEW\n' >"$TEST_TEMP_HOME/v/secrets/senv-key.age"
    _key_setup "export SENV_VAULT_DIR='$TEST_TEMP_HOME/v';"
    assert_success
    [ "$(cat "$GIT_LOG")" = "-C $TEST_TEMP_HOME/v pull --ff-only" ]
    [ "$(cat "$KEY_FILE")" = "AGE-SECRET-KEY-1NEW" ]
    assert_output --partial "decrypts: .enc.env"

    # A relative SENV_VAULT_DIR resolves from the caller's directory.
    rm "$KEY_FILE"
    mv "$TEST_TEMP_HOME/v" "$PROJ/v"
    _key_setup "export SENV_VAULT_DIR=v;"
    assert_success
    [ "$(cat "$KEY_FILE")" = "AGE-SECRET-KEY-1NEW" ]
}

@test "key setup with an existing key only runs the check" {
    _key_setup_env
    _key_setup
    assert_success
    [ ! -s "$GIT_LOG" ]
    [ "$(cat "$KEY_FILE")" = "AGE-SECRET-KEY-1LEAK" ]
    assert_output --partial "decrypts: .enc.env"
}

@test "key setup stops with a gh auth login hint when clone or pull fails" {
    _key_setup_env
    rm "$KEY_FILE"
    _key_setup "export GIT_STUB_FAIL=1;"
    assert_failure
    assert_output --partial "see the git error above"
    assert_output --partial "gh auth login"
    [ ! -e "$KEY_FILE" ]

    mkdir -p "$VAULT/.git"
    _key_setup "export GIT_STUB_FAIL=1;"
    assert_failure
    assert_output --partial "gh auth login"
    [ ! -e "$KEY_FILE" ]
}

@test "key setup fails when the import or the check fails" {
    _key_setup_env
    rm "$KEY_FILE"
    mkdir -p "$VAULT/.git"
    _key_setup
    assert_failure
    assert_output --partial "locked key not found"

    printf 'AGE-SECRET-KEY-1LEAK\n' >"$KEY_FILE"
    chmod 600 "$KEY_FILE"
    _key_setup "export SOPS_STUB_FAIL=1;"
    assert_failure
    assert_output --partial "cannot decrypt"
    refute_output --partial "keys.txt.bak"

    # Only a key that is not a recipient gets the replace-the-key hint.
    printf 'creation_rules:\n  - age: age1other\n' >"$DOT/.sops.yaml"
    _key_setup
    assert_failure
    assert_output --partial "mv -n $KEY_FILE $KEY_FILE.bak"
}

@test "key setup rejects arguments and needs a terminal before any git call" {
    _key_setup_env
    rm "$KEY_FILE"
    _senv "senv key setup extra"
    [ "$status" -eq 2 ]
    _senv "senv key setup </dev/null"
    assert_failure
    assert_output --partial "no terminal"
    [ ! -s "$GIT_LOG" ]
}

@test "key setup never pulls in a vault directory that is not a clone" {
    _key_setup_env
    rm "$KEY_FILE"
    mkdir -p "$VAULT"
    _key_setup
    assert_success
    [ "$(cat "$GIT_LOG")" = "clone https://github.com/dEitY719/vault.git $VAULT" ]
}

@test "zsh: key setup clones, imports and checks" {
    command -v zsh >/dev/null 2>&1 || skip "zsh not installed"
    _key_setup_env
    rm "$KEY_FILE"
    run_in_zsh "PATH='$STUB_BIN:/usr/bin:/bin'; cd '$PROJ' && $TTY_OK export SHELL_COMMON='$DOT/shell-common'; senv key setup"
    assert_success
    [ "$(cat "$KEY_FILE")" = "AGE-SECRET-KEY-1NEW" ]
    assert_output --partial "decrypts: .enc.env"
}

@test "key export guards: git work tree, existing file, no tty" {
    git -C "$PROJ" init -q
    _senv "senv key export -o '$PROJ/k.age' </dev/null"
    assert_failure
    assert_output --partial "git work tree"
    [ ! -e "$PROJ/k.age" ]

    echo old >"$TEST_TEMP_HOME/senv-key.age"
    _senv "senv key export </dev/null"
    assert_failure
    assert_output --partial "already exists"
    [ "$(cat "$TEST_TEMP_HOME/senv-key.age")" = "old" ]

    _senv "senv key export -f </dev/null"
    assert_failure
    assert_output --partial "no terminal"
    [ "$(cat "$TEST_TEMP_HOME/senv-key.age")" = "old" ]
}

@test "key export writes a verified locked copy (stubbed age)" {
    _senv "$TTY_OK senv key export"
    assert_success
    cmp -s "$TEST_TEMP_HOME/senv-key.age" "$KEY_FILE"
    [ "$(stat -c '%a' "$TEST_TEMP_HOME/senv-key.age")" = "600" ]
}

# --- create-pr (#2228) -------------------------------------------------------
# Real git against a local bare remote; gh is a logging stub.

_pr_repo() {
    GH_LOG="$TEST_TEMP_HOME/gh.log"
    printf '#!/bin/sh\necho "$*" >>"%s"\necho https://example.test/pr/1\n' "$GH_LOG" >"$STUB_BIN/gh"
    chmod +x "$STUB_BIN/gh"
    REMOTE="$TEST_TEMP_HOME/remote.git"
    git init -q --bare -b main "$REMOTE"
    git init -q -b main "$PROJ"
    git -C "$PROJ" config user.email t@example.test
    git -C "$PROJ" config user.name t
    git -C "$PROJ" config core.hooksPath /dev/null
    printf 'A=1\n' >"$PROJ/.env"
    printf 'keep\n' >"$PROJ/README"
    : >"$PROJ/.sops.yaml"
    git -C "$PROJ" add README .sops.yaml
    git -C "$PROJ" commit -q -m init
    git -C "$PROJ" remote add origin "$REMOTE"
    git -C "$PROJ" push -q -u origin main
    git -C "$PROJ" remote set-head origin main
}

@test "create-pr: branches, commits only .enc.env, pushes, opens PR" {
    _pr_repo
    _senv "senv create-pr"
    assert_success
    [[ "$output" == *"https://example.test/pr/1"* ]]
    br=$(git -C "$PROJ" symbolic-ref --short HEAD)
    [[ "$br" == chore/reencrypt-env-* ]]
    [ "$(git -C "$PROJ" show --name-only --format=%s HEAD | tr '\n' '|')" = "chore(secrets): .enc.env 를 현재 .env 로 다시 암호화한다||.enc.env|" ]
    git -C "$REMOTE" rev-parse --verify "$br"
    grep -q -- "--base main" "$GH_LOG"
}

@test "create-pr: refuses off the default branch" {
    _pr_repo
    git -C "$PROJ" switch -q -c feature
    _senv "senv create-pr"
    assert_failure
    [[ "$output" == *"default branch"* ]]
    [ ! -f "$PROJ/.enc.env" ]
}

@test "create-pr: refuses other staged changes" {
    _pr_repo
    printf 'x\n' >"$PROJ/other"
    git -C "$PROJ" add other
    _senv "senv create-pr"
    assert_failure
    [[ "$output" == *"other"* ]]
    [ "$(git -C "$PROJ" symbolic-ref --short HEAD)" = main ]
}

@test "create-pr: unchanged .enc.env exits 0 without a branch" {
    _pr_repo
    cp "$PROJ/.env" "$PROJ/.enc.env"
    git -C "$PROJ" add .enc.env
    git -C "$PROJ" commit -q -m enc
    git -C "$PROJ" push -q origin main
    _senv "senv create-pr"
    assert_success
    [[ "$output" == *"no change"* ]]
    [ "$(git -C "$PROJ" symbolic-ref --short HEAD)" = main ]
    [ ! -f "$GH_LOG" ]
}

@test "create-pr: refuses unpushed commits on the default branch" {
    _pr_repo
    printf 'y\n' >"$PROJ/local"
    git -C "$PROJ" add local
    git -C "$PROJ" commit -q -m local
    _senv "senv create-pr"
    assert_failure
    [[ "$output" == *"unpushed"* ]]
    [ ! -f "$PROJ/.enc.env" ]
}

@test "create-pr: rejects arguments" {
    _pr_repo
    _senv "senv create-pr other.env"
    assert_failure
    [[ "$output" == *"no arguments"* ]]
}

@test "create-pr: unchanged plaintext is detected even though sops output is non-deterministic" {
    _pr_repo
    printf '#!/bin/sh\ncase "$1" in -d) printf "A=1\\n" ;; -e) echo "enc-$$-$(date +%%N)" ;; esac\n' >"$STUB_BIN/sops"
    printf 'enc-0\n' >"$PROJ/.enc.env"
    git -C "$PROJ" add .enc.env
    git -C "$PROJ" commit -q -m enc
    git -C "$PROJ" push -q origin main
    _senv "senv create-pr"
    assert_success
    [[ "$output" == *"no change"* ]]
    [ "$(git -C "$PROJ" symbolic-ref --short HEAD)" = main ]
    [ ! -f "$GH_LOG" ]
}

@test "create-pr: refuses from a subdirectory and when behind origin" {
    _pr_repo
    mkdir "$PROJ/sub"
    run_in_bash "PATH='$STUB_BIN:/usr/bin:/bin'; cd '$PROJ/sub' && senv create-pr"
    assert_failure
    [[ "$output" == *"repository root"* ]]
    git -C "$PROJ" commit -q --allow-empty -m upstream
    git -C "$PROJ" push -q origin main
    git -C "$PROJ" reset -q --hard HEAD~1
    _senv "senv create-pr"
    assert_failure
    [[ "$output" == *"behind"* ]]
}
