#!/usr/bin/env bats
# tests/bats/setup/hermes_setup.bats
# Coverage for hermes/setup.sh Part 1 (_hermes_ensure_config_copy) — the
# write-through symlink leak fix (PR #1381, codex review finding: the PR
# changed this migration logic in three branches but only added a static
# grep golden rule, leaving the branches themselves untested).
#
# `hermes` is stubbed on PATH so Part 2 (CLI install) short-circuits on
# "already installed" and never touches the network. HERMES_SKIP_BROWSER=1
# skips Part 4 (npm). No custom llm_endpoint.local.sh exists in a clean
# checkout, so Part 3 self-skips.

load '../test_helper'

HERMES_SETUP="${_BATS_REAL_DOTFILES_ROOT}/hermes/setup.sh"
HERMES_CONFIG_SRC="${_BATS_REAL_DOTFILES_ROOT}/hermes/config.yaml"
HERMES_BOOTSTRAP="${_BATS_REAL_DOTFILES_ROOT}/hermes/bootstrap_tls.sh"
HERMES_SITE_SRC="${_BATS_REAL_DOTFILES_ROOT}/hermes/sitecustomize.py"

setup() {
    setup_isolated_home
    STUB_BIN="$(mktemp -d)"
    cat > "${STUB_BIN}/hermes" <<'EOF'
#!/bin/sh
[ "$1" = "--version" ] && { echo "Hermes Agent v0.0.0-stub"; exit 0; }
exit 0
EOF
    chmod +x "${STUB_BIN}/hermes"
    export PATH="${STUB_BIN}:/usr/bin:/bin"
    export HERMES_SKIP_BROWSER=1
}

teardown() {
    teardown_isolated_home
    rm -rf "$STUB_BIN"
}

@test "config copy: missing file is seeded from the tracked template" {
    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "Seeded from"
    [ -f "${HOME}/.hermes/config.yaml" ]
    [ ! -L "${HOME}/.hermes/config.yaml" ]
    cmp -s "${HERMES_CONFIG_SRC}" "${HOME}/.hermes/config.yaml"
}

@test "config copy: legacy symlink is detached into a real file with live content preserved" {
    mkdir -p "${HOME}/.hermes"
    live_content="${HOME}/.hermes/.legacy-live-content.yaml"
    printf 'model:\n  provider: nous\n  default: some/model\n_config_version: 38\n' > "$live_content"
    ln -s "$live_content" "${HOME}/.hermes/config.yaml"

    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "Detached legacy symlink"

    [ -f "${HOME}/.hermes/config.yaml" ]
    [ ! -L "${HOME}/.hermes/config.yaml" ]
    cmp -s "$live_content" "${HOME}/.hermes/config.yaml"
    # The tracked template itself must never be touched by this migration.
    ! grep -q '_config_version' "${HERMES_CONFIG_SRC}"
}

@test "config copy: dangling legacy symlink falls back to seeding the template" {
    mkdir -p "${HOME}/.hermes"
    ln -s "/tmp/torn-down-DOES-NOT-EXIST/config.yaml" "${HOME}/.hermes/config.yaml"

    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "Detached legacy symlink"

    [ ! -L "${HOME}/.hermes/config.yaml" ]
    cmp -s "${HERMES_CONFIG_SRC}" "${HOME}/.hermes/config.yaml"
}

@test "config copy: an already-materialized real file is left untouched, even if diverged" {
    mkdir -p "${HOME}/.hermes"
    printf 'model:\n  provider: nous\n  default: my/chosen-model\n' > "${HOME}/.hermes/config.yaml"

    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "Local config already present"

    assert grep -q 'my/chosen-model' "${HOME}/.hermes/config.yaml"
    ! cmp -s "${HERMES_CONFIG_SRC}" "${HOME}/.hermes/config.yaml"
}

@test "config copy: idempotent — running twice in a row never re-symlinks or loses content" {
    run bash "${HERMES_SETUP}"
    assert_success
    first_content="$(cat "${HOME}/.hermes/config.yaml")"

    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "Local config already present"

    [ ! -L "${HOME}/.hermes/config.yaml" ]
    [ "$(cat "${HOME}/.hermes/config.yaml")" = "$first_content" ]
}

@test "sitecustomize: installed into the hermes pinned python only when a corporate CA is set" {
    lib="${HOME}/.hermes/tools/python-3.99.0-linux-x64/lib/python3.99"
    mkdir -p "$lib"

    # The dev shell may already export a corporate CA; the no-CA case needs it unset.
    run env -u SSL_CERT_FILE -u HERMES_CORP_CA_CERT bash "${HERMES_SETUP}"
    assert_success
    refute_output --partial "command not found"
    [ ! -e "${lib}/sitecustomize.py" ]

    run env -u SSL_CERT_FILE HERMES_CORP_CA_CERT=/dev/null bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "installed sitecustomize.py"
    rm "${lib}/sitecustomize.py"

    SSL_CERT_FILE=/dev/null run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "installed sitecustomize.py"
    cmp -s "${_BATS_REAL_DOTFILES_ROOT}/hermes/sitecustomize.py" "${lib}/sitecustomize.py"
}

# --- Part 3: endpoint values from .enc.env (#2096) --------------------------
# sops is stubbed (plain copy of fake values); the hermes stub logs each
# `config set` key so the test proves the value went in without printing it.

_part3_stubs() {
    cat > "${STUB_BIN}/sops" <<'STUB'
#!/bin/sh
for last in "$@"; do :; done
cat "$last"
STUB
    cat > "${STUB_BIN}/hermes" <<STUB
#!/bin/sh
[ "\$1" = "--version" ] && { echo "Hermes Agent v0.0.0-stub"; exit 0; }
[ "\$1 \$2" = "config set" ] && echo "\$3=\$4" >> "${HOME}/hermes-set.log"
exit 0
STUB
    chmod +x "${STUB_BIN}/sops" "${STUB_BIN}/hermes"
    mkdir -p "${HOME}/.config/sops/age"
    printf 'AGE-SECRET-KEY-1FAKE\n' > "${HOME}/.config/sops/age/keys.txt"
    chmod 600 "${HOME}/.config/sops/age/keys.txt"
    export DOTFILES_ENC_ENV="${HOME}/fake.enc.env"
}

@test "endpoint: HERMES_LLM_* come from .enc.env and are never printed" {
    _part3_stubs
    printf 'HERMES_LLM_BASE_URL=https://fake-endpoint.invalid/v1\nHERMES_LLM_API_KEY=fake-key-123\nEXA_API_KEY=fake-exa\n' > "$DOTFILES_ENC_ENV"
    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "LLM endpoint values from .enc.env"
    assert_output --partial "set model.api_key (value not printed)"
    refute_output --partial "fake-key-123"
    refute_output --partial "fake-endpoint.invalid"
    grep -qx "model.base_url=https://fake-endpoint.invalid/v1" "${HOME}/hermes-set.log"
    grep -qx "model.api_key=fake-key-123" "${HOME}/hermes-set.log"
}

@test "endpoint: .enc.env without HERMES keys notes it and falls back" {
    _part3_stubs
    printf 'EXA_API_KEY=fake-exa\n' > "$DOTFILES_ENC_ENV"
    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial ".enc.env has no HERMES_LLM_BASE_URL"
    # An absent key is expected, not a problem: the line must be rendered by
    # ux_info (U+2139 info glyph), never ux_warning (U+26A0 warning glyph).
    local note_line
    note_line="$(printf '%s\n' "$output" | grep -F ".enc.env has no HERMES_LLM_BASE_URL")"
    [[ "$note_line" == *$'\xe2\x84\xb9'* ]] || fail "note not rendered as info: $note_line"
    [[ "$note_line" != *$'\xe2\x9a\xa0'* ]] || fail "note rendered as a warning: $note_line"
    assert_output --partial "No custom LLM endpoint configured"
    [ ! -e "${HOME}/hermes-set.log" ]
}

@test "endpoint: no age key warns and falls back without failing setup" {
    _part3_stubs
    rm "${HOME}/.config/sops/age/keys.txt"
    printf 'HERMES_LLM_API_KEY=fake-key-123\n' > "$DOTFILES_ENC_ENV"
    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "senv key import"
    assert_output --partial "No custom LLM endpoint configured"
    [ ! -e "${HOME}/hermes-set.log" ]
}

@test "endpoint: DOTFILES_SKIP_LOCAL_ENV skips the real .enc.env unless one is named" {
    _part3_stubs
    printf 'HERMES_LLM_API_KEY=fake-key-123\n' > "$DOTFILES_ENC_ENV"
    unset DOTFILES_ENC_ENV
    run bash "${HERMES_SETUP}"
    assert_success
    refute_output --partial "LLM endpoint values from .enc.env"
    refute_output --partial "senv key import"
    assert_output --partial "No custom LLM endpoint configured"
    [ ! -e "${HOME}/hermes-set.log" ]
}

# --- Part 2: CLI install (#2340) ---------------------------------------------
# hermes is absent and curl is stubbed, so run_remote_installer executes
# ${HOME}/installer.sh instead of the real one. Its body mimics the upstream
# wire_shell_path: a plain `>>`, which writes through a symlinked rc file and
# which no flag of the real installer disables.

_part2_stubs() {
    rm "${STUB_BIN}/hermes"
    cat > "${STUB_BIN}/curl" <<STUB
#!/bin/sh
while [ \$# -gt 0 ]; do
    [ "\$1" = "-o" ] && cp "${HOME}/installer.sh" "\$2"
    shift
done
exit 0
STUB
    chmod +x "${STUB_BIN}/curl"
    cat > "${HOME}/installer.sh" <<STUB
printf '%s\n' "\$*" > "${HOME}/installer-args"
for rc in .bashrc .bash_profile .zshrc .profile; do
    printf '\n# Hermes Agent command\nexport PATH=hermes\n' >> "${HOME}/\$rc"
done
${1:-}
exit 0
STUB
}

# ~/.bashrc, ~/.bash_profile and ~/.zshrc as setup.sh leaves them: symlinks into
# the repo (a stand-in dir here). ~/.profile is a real, untracked file.
_tracked_rc_links() {
    mkdir -p "${HOME}/dots"
    printf 'bash main\n' > "${HOME}/dots/main.bash"
    printf 'bash profile\n' > "${HOME}/dots/profile.bash"
    printf 'zsh main\n' > "${HOME}/dots/zshrc"
    ln -s "${HOME}/dots/main.bash" "${HOME}/.bashrc"
    ln -s "${HOME}/dots/profile.bash" "${HOME}/.bash_profile"
    ln -s "${HOME}/dots/zshrc" "${HOME}/.zshrc"
    printf 'local profile\n' > "${HOME}/.profile"
}

_assert_tracked_rc_clean() {
    [ "$(cat "${HOME}/dots/main.bash")" = "bash main" ]
    [ "$(cat "${HOME}/dots/profile.bash")" = "bash profile" ]
    [ "$(cat "${HOME}/dots/zshrc")" = "zsh main" ]
    [ -L "${HOME}/.bashrc" ]
    [ -L "${HOME}/.bash_profile" ]
    [ -L "${HOME}/.zshrc" ]
}

@test "install: the installer gets --non-interactive, so hermes setup never blocks" {
    _part2_stubs
    run bash "${HERMES_SETUP}"
    assert_success
    [ "$(cat "${HOME}/installer-args")" = "--non-interactive" ]
}

@test "install: a finished install tells the user to run hermes setup by hand" {
    _part2_stubs
    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "run it yourself: hermes setup"
    # Optional, so info (#2343 F-9); root setup.sh's _step_digest keeps it visible.
    refute_output --partial "⚠"
}

@test "install: an already-installed hermes gets no hermes setup prompt" {
    run bash "${HERMES_SETUP}"
    assert_success
    refute_output --partial "hermes setup"
}

@test "install: a failed install prints no hermes setup prompt and a safe retry" {
    _part2_stubs 'exit 1'
    run bash "${HERMES_SETUP}"
    assert_success
    refute_output --partial "run it yourself"
    assert_output --partial "Retry: ./setup-extras.sh"
    refute_output --partial "| bash"
}

@test "#2664 AC-4: an UnknownIssuer failure points at the CA settings" {
    _part2_stubs 'echo "cause: invalid peer certificate: UnknownIssuer" >&2; exit 1'
    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "cause: invalid peer certificate: UnknownIssuer"
    assert_output --partial "shell-common/env/security.local.sh"
    assert_output --partial "export UV_SYSTEM_CERTS=1 UV_NATIVE_TLS=1"
    refute_output --partial "network or proxy"
}

@test "#2664: curl, git and Python certificate errors point at the CA settings too" {
    _part2_stubs 'echo "$TLS_MSG" >&2; exit 1'
    for TLS_MSG in "curl: (60) SSL certificate problem: unable to get local issuer certificate" \
        "fatal: unable to access: server certificate verification failed. CAfile: none" \
        "ssl.SSLError: [SSL: CERTIFICATE_VERIFY_FAILED] certificate verify failed"; do
        export TLS_MSG
        run bash "${HERMES_SETUP}"
        assert_success
        assert_output --partial "shell-common/env/security.local.sh"
        refute_output --partial "network or proxy"
    done
}

@test "#2664: any other install failure keeps the network hint" {
    _part2_stubs 'exit 1'
    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "network or proxy"
    refute_output --partial "security.local.sh"
}

# --- version line (#2725) -----------------------------------------------------

# A hermes whose --version prints the given lines, as bare `hermes` content.
_version_stub() {
    printf '#!/bin/sh\n[ "$1" = "--version" ] && cat <<"OUT"\n%s\nOUT\nexit 0\n' "$1"
}

_tls_error='Could not resolve the stable source release: <urlopen error [SSL: CERTIFICATE_VERIFY_FAILED] certificate verify failed>'

@test "#2725 AC-1: an already-installed hermes shows its version line, never an error line" {
    _version_stub "${_tls_error}
Hermes Agent v1.1.2 (stub)" > "${STUB_BIN}/hermes"
    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "hermes already installed: Hermes Agent v1.1.2 (stub)"
    refute_output --partial "urlopen error"

    _version_stub "${_tls_error}" > "${STUB_BIN}/hermes"
    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "hermes already installed: version unknown"
    refute_output --partial "urlopen error"
}

@test "#2725 AC-1: a fresh install shows the version line, never an error line" {
    _part2_stubs 'install -m 755 "${HOME}/hermes-new" "$(dirname "$(command -v curl)")/hermes"'
    _version_stub "${_tls_error}
Hermes Agent v1.1.2 (stub)" > "${HOME}/hermes-new"
    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial " installed: Hermes Agent v1.1.2 (stub)"
    refute_output --partial "urlopen error"

    rm "${STUB_BIN}/hermes"
    _version_stub "${_tls_error}" > "${HOME}/hermes-new"
    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial " installed: version unknown"
    refute_output --partial "urlopen error"
}

# --- installer retry (#2709) -------------------------------------------------

_count_runs='echo run >> "${HOME}/runs"; '

_runs() { grep -c . "${HOME}/runs"; }

@test "#2709 AC-1: a non-TLS failure is retried once, and a retry that works leaves no warning" {
    _part2_stubs "$_count_runs"'[ "$(grep -c . "${HOME}/runs")" -gt 1 ] || { echo "fatal: Empty reply from server" >&2; exit 1; }'
    run bash "${HERMES_SETUP}"
    assert_success
    assert_equal "$(_runs)" 2
    assert_output --partial "run it yourself: hermes setup"
    refute_output --partial "⚠"
}

@test "#2709 AC-1: two non-TLS failures stop after the retry with one warning" {
    _part2_stubs "$_count_runs"'exit 1'
    run bash "${HERMES_SETUP}"
    assert_success
    assert_equal "$(_runs)" 2
    assert_equal "$(grep -c "⚠" <<<"$output")" 1
    assert_output --partial "network or proxy"
}

@test "#2709 AC-1: a TLS certificate failure is not retried" {
    _part2_stubs "$_count_runs"'echo "invalid peer certificate: UnknownIssuer" >&2; exit 1'
    run bash "${HERMES_SETUP}"
    assert_success
    assert_equal "$(_runs)" 1
}

@test "#2709 AC-1: an interrupted install is not retried" {
    local rc
    for rc in 130 143; do
        rm -f "${HOME}/runs"
        _part2_stubs "$_count_runs""exit $rc"
        run bash "${HERMES_SETUP}"
        assert_success
        assert_equal "$(_runs)" 1
        # the next round needs the stubbed hermes back: _part2_stubs removes it
        touch "${STUB_BIN}/hermes"
    done
}

@test "#2709 F-2: a missing certutil points at setup-extras.sh" {
    touch "${HOME}/ca.crt"
    # Every command of the script but certutil, which this PC may have.
    local dir="${HOME}/bin-no-certutil"
    mkdir "$dir"
    ln -s /usr/bin/* "$dir/"
    ln -s /bin/* "$dir/" 2>/dev/null || true # the same directory on merged-usr
    rm -f "$dir/certutil"
    HERMES_CORP_CA_CERT="${HOME}/ca.crt" PATH="${STUB_BIN}:$dir" run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "certutil not found"
    assert_output --partial "then re-run ./setup-extras.sh"
}

# Run Part 5 from a copy of the repo with its own security.local.sh ($1), and print
# the path each certutil import got. Further arguments are NAME=value for the run.
_imported_ca() {
    local root="${HOME}/repo" config="$1"
    shift
    if [ ! -d "$root" ]; then
        mkdir "$root"
        cp -r "${_BATS_REAL_DOTFILES_ROOT}/hermes" "${_BATS_REAL_DOTFILES_ROOT}/shell-common" "$root/"
        # This PC's gitignored secrets must not be sourced by the copy.
        find "$root" -name '*.local.sh' -delete
        printf '#!/bin/sh\nfor a; do p=$a; done; echo "$p" >>"$HOME/imported"\n' > "${STUB_BIN}/certutil"
        chmod +x "${STUB_BIN}/certutil"
    fi
    printf '%s\n' "$config" > "$root/shell-common/env/security.local.sh"
    rm -f "${HOME}/imported"
    env -u DOTFILES_SKIP_LOCAL_ENV -u CA_CERT -u HERMES_CORP_CA_CERT "$@" bash "$root/hermes/setup.sh" >"${HOME}/out" 2>&1 || return 1
    cat "${HOME}/imported"
}

@test "#2711 AC-1: a system bundle in CA_CERT imports SSL_CERT_FILE instead" {
    touch "${HOME}/proxy.crt" "${HOME}/single.crt"
    export SSL_CERT_FILE="${HOME}/single.crt" # inherited: the file's own value wins
    local bundle
    for bundle in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt \
        /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem; do
        run _imported_ca "CA_CERT=$bundle
SSL_CERT_FILE=${HOME}/proxy.crt"
        assert_success
        assert_output "${HOME}/proxy.crt"
    done
}

@test "#2711 AC-1: a single certificate in CA_CERT, and HERMES_CORP_CA_CERT, are imported as before" {
    touch "${HOME}/proxy.crt" "${HOME}/single.crt" "${HOME}/hermes.crt"
    run _imported_ca "CA_CERT=${HOME}/single.crt
SSL_CERT_FILE=${HOME}/proxy.crt"
    assert_success
    assert_output "${HOME}/single.crt"

    run _imported_ca "CA_CERT=/etc/ssl/certs/ca-certificates.crt
SSL_CERT_FILE=${HOME}/proxy.crt" "HERMES_CORP_CA_CERT=${HOME}/hermes.crt"
    assert_success
    assert_output "${HOME}/hermes.crt"
    assert grep -q "imported ${HOME}/hermes.crt" "${HOME}/out"
}

@test "#2711: a bundle that still reaches certutil is a warning, not a success" {
    printf -- '-----BEGIN CERTIFICATE-----\n-----BEGIN CERTIFICATE-----\n' > "${HOME}/ca-bundle.crt"
    local ssl
    for ssl in "" "${HOME}/ca-bundle.crt"; do
        run _imported_ca "CA_CERT=${HOME}/ca-bundle.crt
SSL_CERT_FILE=$ssl"
        assert_success
        assert_output "${HOME}/ca-bundle.crt"
        run cat "${HOME}/out"
        assert_output --partial "holds several certificates"
        refute_output --partial "imported ${HOME}/ca-bundle.crt"
    done
}

@test "install: lines appended through rc symlinks are reverted, with a warning" {
    _part2_stubs
    _tracked_rc_links
    run bash "${HERMES_SETUP}"
    assert_success
    _assert_tracked_rc_clean
    assert_output --partial "reverted the installer's edit to ~/.bashrc"
    assert_output --partial "reverted the installer's edit to ~/.bash_profile"
    assert_output --partial "reverted the installer's edit to ~/.zshrc"
}

@test "install: a real, untracked rc file keeps the installer's line" {
    _part2_stubs
    _tracked_rc_links
    run bash "${HERMES_SETUP}"
    assert_success
    grep -q 'export PATH=hermes' "${HOME}/.profile"
    refute_output --partial "edit to ~/.profile"
}

@test "install: uncommitted user edits already in the rc target survive the revert" {
    _part2_stubs
    _tracked_rc_links
    printf 'my unstaged edit\n' >> "${HOME}/dots/main.bash"
    run bash "${HERMES_SETUP}"
    assert_success
    [ "$(cat "${HOME}/dots/main.bash")" = "bash main
my unstaged edit" ]
}

@test "install: a failed installer still has its rc edits reverted" {
    _part2_stubs 'exit 1'
    _tracked_rc_links
    run bash "${HERMES_SETUP}"
    assert_success
    _assert_tracked_rc_clean
}

@test "install: an interrupted setup still has its rc edits reverted" {
    # $PPID is run_remote_installer's subshell, its parent the _keep_rc one.
    _part2_stubs 'kill -TERM "$(ps -o ppid= -p $PPID | tr -d " ")" $PPID; sleep 1'
    _tracked_rc_links
    run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "Hermes CLI install failed"
    _assert_tracked_rc_clean
}

@test "install: a revert that cannot be written keeps the snapshot and names it" {
    [ "$(id -u)" -ne 0 ] || skip "root ignores file permission bits"
    _part2_stubs 'chmod 444 "${HOME}/dots/main.bash"'
    _tracked_rc_links
    TMPDIR="${HOME}" run bash "${HERMES_SETUP}"
    assert_success
    assert_output --partial "could not revert the installer's edit to ~/.bashrc"
    [ "$(cat "${HOME}"/tmp.*/.bashrc)" = "bash main" ]
}

@test "install: an rc change that is not a plain append is left alone, with a warning" {
    # git pull in the main checkout mid-install, say: restoring would undo it.
    _part2_stubs 'printf "rewritten\n" > "${HOME}/dots/main.bash"'
    _tracked_rc_links
    run bash "${HERMES_SETUP}"
    assert_success
    [ "$(cat "${HOME}/dots/main.bash")" = "rewritten" ]
    assert_output --partial "~/.bashrc changed during the install"
}

# --- First install behind a TLS-intercepting proxy (#2723) --------------------

@test "#2723 AC-4: a Missing Authority Key Identifier failure points at bootstrap_tls.sh" {
    _part2_stubs "$_count_runs"'echo "[SSL: CERTIFICATE_VERIFY_FAILED] certificate verify failed: Missing Authority Key Identifier" >&2; exit 1'
    run bash "${HERMES_SETUP}"
    assert_success
    assert_equal "$(_runs)" 1
    assert_output --partial "install-py 3.14.11"
    assert_output --partial "./hermes/bootstrap_tls.sh"
    refute_output --partial "security.local.sh"
    refute_output --partial "network or proxy"
}

# The state after a failed first install: pyenv 3.14.11 and the hermes checkout
# exist, the pinned Python does not. The stub python and installer append what
# they see to ~/steps. $1/$2: extra shell code for the stub python/installer.
_bootstrap_stubs() {
    unset UV_PYTHON_INSTALL_DIR PYENV_ROOT # a real one would escape $HOME
    export SSL_CERT_FILE=/dev/null # Part 6 runs only with a CA configured
    PY_ROOT="${HOME}/.pyenv/versions/3.14.11"
    PY_SITE="${PY_ROOT}/lib/python3.14/sitecustomize.py"
    PINNED_SITE="${HOME}/.hermes/tools/python-3.14.9-linux-x64/lib/python3.14/sitecustomize.py"
    mkdir -p "${PY_ROOT}/bin" "${PY_SITE%/*}" "${HOME}/.hermes/hermes-agent/pm"
    touch "${HOME}/.hermes/hermes-agent/pm/cli.py"
    cat > "${PY_ROOT}/bin/python" <<STUB
#!/bin/sh
cmp -s "${HERMES_SITE_SRC}" "${PY_SITE}" && patched=yes || patched=no
echo "python \$* cwd=\${PWD##*/} patched=\$patched" >> "${HOME}/steps"
${1:-}
mkdir -p "${PINNED_SITE%/*}"
STUB
    chmod +x "${PY_ROOT}/bin/python"
    # Like the real one, this installer drops the pinned Python's sitecustomize.py.
    _part2_stubs "cmp -s '${HERMES_SITE_SRC}' '${PINNED_SITE}' && pinned=yes || pinned=no
cmp -s '${HERMES_SITE_SRC}' '${PY_SITE}' && patched=yes || patched=no
echo \"installer python=\$(command -v python) pinned=\$pinned patched=\$patched\" >> '${HOME}/steps'
rm -f '${PINNED_SITE}'
${2:-}
mkdir -p '${HOME}/.hermes/hermes-agent/.hermes/bin'
install -m 755 /dev/null '${HOME}/.hermes/hermes-agent/.hermes/bin/hermes'"
}

@test "#2723 AC-1: bootstrap patches pyenv, gets the pinned Python, patches it, then runs setup.sh" {
    _bootstrap_stubs
    run bash "${HERMES_BOOTSTRAP}"
    assert_success
    run cat "${HOME}/steps"
    assert_output "python -m pm.cli install python cwd=hermes-agent patched=yes
installer python=${PY_ROOT}/bin/python pinned=yes patched=yes"
    # Put back after the installer dropped it.
    cmp "${HERMES_SITE_SRC}" "${PINNED_SITE}"
    [ ! -e "${PY_SITE}" ]
}

@test "#2723 AC-2: a missing prerequisite changes nothing and names the next command" {
    local case hint before
    for case in no-python no-clone uv-managed; do
        rm -rf "${HOME}/.pyenv" "${HOME}/.hermes" "${HOME}/uv"
        touch "${STUB_BIN}/hermes" # _part2_stubs removes it
        _bootstrap_stubs
        case "$case" in
        no-python)
            rm -rf "${PY_ROOT}"
            hint="install-py 3.14.11"
            ;;
        no-clone)
            rm -rf "${HOME}/.hermes/hermes-agent"
            hint="./hermes/setup.sh"
            ;;
        uv-managed)
            # XDG_DATA_HOME is the isolated home here.
            mkdir -p "${HOME}/uv/python/cpython-3.14.3-linux-x86_64-gnu"
            hint="uv python uninstall 3.14"
            ;;
        esac
        before="$(find "${HOME}" | sort)"
        run bash "${HERMES_BOOTSTRAP}"
        assert_failure 1
        assert_output --partial "$hint"
        assert_equal "$(find "${HOME}" | sort)" "$before"
    done
}

@test "#2723 AC-3: the pyenv sitecustomize.py is as before after success, failure and interruption" {
    # The interruption hits the script itself, not only the subshell around python.
    local code rc kill_script='p=$PPID
while ps -o args= -p $p | grep -q "^bash .*bootstrap_tls.sh"; do
    up=$(ps -o ppid= -p $p | tr -d " "); kill -TERM $p; p=$up
done; sleep 1'
    for code in ":" "exit 1" "$kill_script"; do
        case "$code" in ":") rc=0 ;; "exit 1") rc=1 ;; *) rc=143 ;; esac
        rm -rf "${HOME}/.pyenv" "${HOME}/.hermes"
        touch "${STUB_BIN}/hermes"
        _bootstrap_stubs "$code"

        run bash "${HERMES_BOOTSTRAP}"
        assert_equal "$status" "$rc"
        assert_equal "$(ls -A "${PY_SITE%/*}")" ""

        rm -rf "${PINNED_SITE%/*}"
        echo "# mine" > "${PY_SITE}"
        run bash "${HERMES_BOOTSTRAP}"
        assert_equal "$status" "$rc"
        assert_equal "$(ls -A "${PY_SITE%/*}")" "sitecustomize.py"
        assert_equal "$(cat "${PY_SITE}")" "# mine"
    done
}

@test "#2723 AC-3: a backup left by a killed run is put back" {
    _bootstrap_stubs
    cp "${HERMES_SITE_SRC}" "${PY_SITE}"
    echo "# mine" > "${PY_SITE}.hermes-backup"
    run bash "${HERMES_BOOTSTRAP}"
    assert_success
    assert_equal "$(ls -A "${PY_SITE%/*}")" "sitecustomize.py"
    assert_equal "$(cat "${PY_SITE}")" "# mine"
}

@test "#2723 AC-3: a patch left by a killed run with no original is not kept" {
    _bootstrap_stubs
    cp "${HERMES_SITE_SRC}" "${PY_SITE}"
    touch "${PY_SITE}.hermes-none"
    run bash "${HERMES_BOOTSTRAP}"
    assert_success
    assert_equal "$(ls -A "${PY_SITE%/*}")" ""
}

@test "#2723 AC-3: a copy of our sitecustomize.py that the user made is kept" {
    _bootstrap_stubs
    cp "${HERMES_SITE_SRC}" "${PY_SITE}"
    run bash "${HERMES_BOOTSTRAP}"
    assert_success
    assert_equal "$(ls -A "${PY_SITE%/*}")" "sitecustomize.py"
    cmp "${HERMES_SITE_SRC}" "${PY_SITE}"
}

@test "#2723: the pinned Python stays patched with no CA configured" {
    _bootstrap_stubs
    unset SSL_CERT_FILE HERMES_CORP_CA_CERT
    run bash "${HERMES_BOOTSTRAP}"
    assert_success
    cmp "${HERMES_SITE_SRC}" "${PINNED_SITE}"
}

@test "#2723: bootstrap fails when setup.sh could not install hermes" {
    _bootstrap_stubs ":" "echo 'Missing Authority Key Identifier'; exit 1"
    run bash "${HERMES_BOOTSTRAP}"
    assert_failure 1
    assert_output --partial "Hermes was not installed"
    refute_output --partial "run: ./hermes/bootstrap_tls.sh" # no loop back to itself
    [ ! -e "${PY_SITE}" ]
}
