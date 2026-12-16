#!/usr/bin/env bats
# tests/bats/setup/apt_packages.bats
# Coverage for apt/packages.sh (export / diff / install / promote) and
# apt/setup.sh (#2558). apt-mark, dpkg-query, apt-cache, apt-get and sudo are
# stubbed on PATH, so nothing touches the real apt state or the network.

load '../test_helper'

APT_SH="${_BATS_REAL_DOTFILES_ROOT}/apt/packages.sh"

setup() {
    setup_isolated_home
    STUB_BIN="$(mktemp -d)"
    export APT_PACKAGES_DIR="${STUB_BIN}/apt"
    export APT_PACKAGES_HOST=pc-b APT_PACKAGES_SUITE=noble
    export APT_MANUAL="${STUB_BIN}/manual.txt" APT_INSTALLED="${STUB_BIN}/installed.txt"
    export APT_UNAVAILABLE="${STUB_BIN}/unavailable.txt" APT_LOG="${STUB_BIN}/apt.log"
    mkdir -p "$APT_PACKAGES_DIR/packages.d"
    : >"$APT_MANUAL"; : >"$APT_INSTALLED"; : >"$APT_UNAVAILABLE"; : >"$APT_LOG"
    printf '# base\nbash\napt\n' >"$APT_PACKAGES_DIR/base-noble.txt"
    : >"$APT_PACKAGES_DIR/packages.txt"
    stub_apt
    export PATH="${STUB_BIN}:/usr/bin:/bin"
}

teardown() {
    teardown_isolated_home
    rm -rf "$STUB_BIN"
}

# Stubs. apt-get logs its args and fails when APT_FAIL_PKG is among them;
# sudo logs, answers "-n true" with SUDO_N_RC, else runs the command.
stub_apt() {
    cat >"${STUB_BIN}/apt-mark" <<'EOF'
#!/bin/sh
cat "$APT_MANUAL"
EOF
    cat >"${STUB_BIN}/dpkg-query" <<'EOF'
#!/bin/sh
sed 's/^/installed /' "$APT_INSTALLED"
EOF
    cat >"${STUB_BIN}/apt-cache" <<'EOF'
#!/bin/sh
! grep -qx "$2" "$APT_UNAVAILABLE"
EOF
    cat >"${STUB_BIN}/apt-get" <<'EOF'
#!/bin/sh
echo "apt-get $*" >>"$APT_LOG"
case " $* " in *" ${APT_FAIL_PKG:-none} "*) exit 1 ;; esac
exit 0
EOF
    cat >"${STUB_BIN}/sudo" <<'EOF'
#!/bin/sh
echo "sudo $*" >>"$APT_LOG"
[ "$1" = -n ] && exit "${SUDO_N_RC:-0}"
exec "$@"
EOF
    chmod +x "${STUB_BIN}"/*
}

host() { printf '%s\n' "${@:2}" >"$APT_PACKAGES_DIR/packages.d/$1.txt"; }

@test "export writes packages.d/<host>.txt minus the suite base" {
    printf 'zsh\nbash\njq\napt\n' >"$APT_MANUAL"
    run bash "$APT_SH" export
    assert_success
    run grep -v '^#' "$APT_PACKAGES_DIR/packages.d/pc-b.txt"
    assert_output "$(printf 'jq\nzsh')"
}

@test "diff <host> reports both directions against the live list" {
    printf 'jq\nzsh\n' >"$APT_MANUAL"
    host pc-a jq tmux ripgrep
    run bash "$APT_SH" diff pc-a
    assert_success
    assert_output --partial 'pc-b에만 1개'
    assert_output --partial 'pc-a에만 2개'
    assert_output --partial 'ripgrep'
}

@test "diff <hostA> <hostB> compares two snapshots; comments ignored" {
    host pc-a '# header' jq tmux
    host pc-c jq
    run bash "$APT_SH" diff pc-a pc-c
    assert_success
    assert_output --partial 'pc-a에만 1개'
    assert_output --partial 'pc-c에만 0개'
}

@test "diff with an unknown host fails and names the known hosts" {
    host pc-a jq
    run bash "$APT_SH" diff nope
    assert_failure
    assert_output --partial 'pc-a'
}

@test "install --from --dry-run lists missing packages and installs nothing" {
    printf 'jq\n' >"$APT_INSTALLED"
    host pc-a jq tmux
    run bash "$APT_SH" install --from pc-a --dry-run
    assert_success
    assert_output --partial '설치될 1개'
    assert_output --partial 'tmux'
    run grep -F 'apt-get' "$APT_LOG"
    assert_failure
}

@test "install --from installs only missing; unavailable ones warn and skip" {
    printf 'jq\n' >"$APT_INSTALLED"
    printf 'libfuse2t64\n' >"$APT_UNAVAILABLE"
    host pc-a jq tmux libfuse2t64
    run bash "$APT_SH" install --from pc-a
    assert_success
    assert_output --partial 'libfuse2t64'
    run grep -Fx 'apt-get install -y tmux' "$APT_LOG"
    assert_success
}

@test "install retries one by one when the batch fails, never uninstalls" {
    printf 'bad\ntmux\n' >"$APT_PACKAGES_DIR/packages.txt"
    printf 'jq\n' >"$APT_MANUAL"
    export APT_FAIL_PKG=bad
    run bash "$APT_SH" install
    assert_success
    assert_output --partial '설치 실패'
    assert_output --partial 'packages.txt 에 없는 수동 설치 1개'
    run grep -Fx 'apt-get install -y tmux' "$APT_LOG"
    assert_success
    run grep -E 'remove|purge' "$APT_LOG"
    assert_failure
}

@test "promote --from appends the chosen candidates to packages.txt" {
    host pc-a jq tmux zsh
    printf 'jq\n' >"$APT_PACKAGES_DIR/packages.txt"
    run bash "$APT_SH" promote --from pc-a <<<"$(printf 'y\nn\n')"
    assert_success
    run grep -v '^#' "$APT_PACKAGES_DIR/packages.txt"
    assert_output "$(printf 'jq\ntmux')"
}

@test "promote: a adds the rest without asking, q stops" {
    host pc-a a1 a2 a3
    run bash "$APT_SH" promote --from pc-a <<<"$(printf 'n\na\n')"
    assert_success
    run grep -v '^#' "$APT_PACKAGES_DIR/packages.txt"
    assert_output "$(printf 'a2\na3')"
    : >"$APT_PACKAGES_DIR/packages.txt"
    run bash "$APT_SH" promote --from pc-a <<<"$(printf 'y\nq\n')"
    run grep -v '^#' "$APT_PACKAGES_DIR/packages.txt"
    assert_output 'a1'
}

@test "diff with no snapshots names no bogus host" {
    run bash "$APT_SH" diff nope
    assert_failure
    refute_output --partial '*'
}

@test "promote --dry-run changes nothing" {
    host pc-a jq tmux
    run bash "$APT_SH" promote --from pc-a --dry-run
    assert_success
    assert_output --partial 'pc-a에만 2개'
    run cat "$APT_PACKAGES_DIR/packages.txt"
    assert_output ''
}

@test "setup.sh never prompts: sudo needing a password is a warning, exit 0" {
    printf 'tmux\n' >"$APT_PACKAGES_DIR/packages.txt"
    export SUDO_N_RC=1
    run bash "${_BATS_REAL_DOTFILES_ROOT}/apt/setup.sh"
    assert_success
    assert_output --partial 'sudo'
    run grep -F 'apt-get' "$APT_LOG"
    assert_failure
}

@test "setup.sh is idempotent and leaves \$HOME untouched" {
    printf 'tmux\n' >"$APT_PACKAGES_DIR/packages.txt"
    printf 'tmux\n' >"$APT_INSTALLED"
    run_module_setup apt
    run grep -F 'apt-get install' "$APT_LOG"
    assert_failure
}

@test "create-pr exports, branches, commits only the host file, pushes, opens a PR" {
    printf 'jq\nzsh\n' >"$APT_MANUAL"
    local repo="${STUB_BIN}/repo" remote="${STUB_BIN}/remote.git"
    git init -q --bare -b main "$remote"
    git init -q -b main "$repo"
    git -C "$repo" config user.email t@t && git -C "$repo" config user.name t
    git -C "$repo" remote add origin "$remote"
    mkdir -p "$repo/apt"
    cp "$APT_PACKAGES_DIR"/base-noble.txt "$APT_PACKAGES_DIR"/packages.txt "$repo/apt/"
    git -C "$repo" add -A && git -C "$repo" commit -qm init && git -C "$repo" push -q origin main
    git -C "$repo" remote set-head origin main
    echo junk >"$repo/untracked.txt"
    printf '#!/bin/sh\necho "gh $*" >>"$APT_LOG"\necho https://example.test/pr/1\n' >"${STUB_BIN}/gh"
    chmod +x "${STUB_BIN}/gh"
    APT_PACKAGES_DIR="$repo/apt" run bash "$APT_SH" create-pr
    assert_success
    assert_output --partial 'https://example.test/pr/1'
    run git -C "$repo" show --stat --format=%s HEAD
    assert_output --partial 'apt/packages.d/pc-b.txt'
    refute_output --partial 'untracked.txt'
    run git -C "$remote" branch --list 'chore/apt-packages-pc-b-*'
    assert_output --partial 'chore/apt-packages-pc-b-'
    run grep -F 'gh pr create' "$APT_LOG"
    assert_success
}

@test "create-pr refuses to run off the default branch" {
    local repo="${STUB_BIN}/repo" remote="${STUB_BIN}/remote.git"
    git init -q --bare -b main "$remote"
    git init -q -b main "$repo"
    git -C "$repo" config user.email t@t && git -C "$repo" config user.name t
    git -C "$repo" remote add origin "$remote"
    git -C "$repo" commit -q --allow-empty -m init && git -C "$repo" push -q origin main
    git -C "$repo" remote set-head origin main
    git -C "$repo" switch -qc feat
    printf '#!/bin/sh\nexit 0\n' >"${STUB_BIN}/gh" && chmod +x "${STUB_BIN}/gh"
    mkdir -p "$repo/apt"
    APT_PACKAGES_DIR="$repo/apt" run bash "$APT_SH" create-pr
    assert_failure
    assert_output --partial '기본 브랜치'
}
