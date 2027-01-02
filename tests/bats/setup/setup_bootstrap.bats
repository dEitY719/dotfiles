#!/usr/bin/env bats
# tests/bats/setup/setup_bootstrap.bats
# Root ./setup.sh seven-phase flow (#2343) and ./setup-extras.sh (#2656) driven
# end to end in a sandbox: a non-git copy of both + ux_lib/lib/util with every step script replaced by
# a tracing stub, a sandboxed $HOME and a PATH holding only what each test
# links in. The real installers, sudo and the network are unreachable, and
# without git on PATH setup.sh cannot canonicalize back to a real checkout.

load '../test_helper'

_REAL="${_BATS_REAL_DOTFILES_ROOT}"
# Resolved before setup() narrows PATH to the sandbox bin.
_JQ="$(command -v jq)"
_GIT="$(command -v git)"
# util-linux only: BSD script(1) (macOS) has no -e/-c.
_SCRIPT="$(script --version 2>/dev/null | grep -q util-linux && command -v script || true)"
BASE_TOOLS="bash sh cat grep sed dirname date mkdir rm tail head tr wc cut sort tee chmod ln touch id uname readlink mktemp sleep env ls basename cmp diff cp find iconv"

_stub() { # _stub <path> [extra shell lines]
    mkdir -p "$(dirname "$1")"
    printf '#!/bin/sh\necho "%s" >>"$TRACE"\n%s\n' "${1#"$ROOT"/}" "${2:-}" >"$1"
    chmod +x "$1"
}

_tool() { # _tool <name> [body]: a fake command on the sandbox PATH
    printf '#!/bin/sh\necho "tool:%s $*" >>"$TRACE"\n%s\n' "$1" "${2:-}" >"$BIN/$1"
    chmod +x "$BIN/$1"
}

_all_tools() {
    local t
    for t in zsh gh socat mise uv sops age; do
        _tool "$t"
    done
    ln -sf "$_JQ" "$BIN/jq"
}

_age_key() {
    mkdir -p "$HOME/.config/sops/age"
    echo key >"$HOME/.config/sops/age/keys.txt"
}

setup() {
    setup_isolated_home
    export TMPDIR="$BATS_TEST_TMPDIR"
    ROOT="$BATS_TEST_TMPDIR/root"
    BIN="$BATS_TEST_TMPDIR/bin"
    export TRACE="$BATS_TEST_TMPDIR/trace"
    : >"$TRACE"
    mkdir -p "$ROOT/shell-common/tools" "$BIN"
    cp "$_REAL/setup.sh" "$_REAL/setup-extras.sh" "$ROOT/"
    cp -r "$_REAL/shell-common/tools/ux_lib" "$ROOT/shell-common/tools/"
    cp -r "$_REAL/shell-common/lib" "$_REAL/shell-common/util" "$_REAL/shell-common/env" "$ROOT/shell-common/"
    mkdir -p "$ROOT/shell-common/tools/custom/lib"
    cp "$_REAL/shell-common/tools/custom/lib/install_helpers.sh" "$ROOT/shell-common/tools/custom/lib/"
    local s
    for s in scripts/setup-skills-ssot.sh scripts/verify-config-files.sh \
        bash/setup.sh zsh/setup.sh git/setup.sh obsidian/setup.sh herdr/setup.sh hermes/setup.sh claude/setup.sh \
        agy/setup.sh node/setup.sh pyenv/setup.sh vscode-extensions/setup.sh apt/setup.sh global-packages/setup.sh mcporter/setup.sh \
        ssh/setup.sh gh/setup.sh windows/setup.sh claude/plugin/git-clone-skills.sh claude/plugin/restore.sh \
        shell-common/tools/custom/symlink-manager.sh shell-common/tools/custom/avatar_watched_repos.sh \
        shell-common/tools/custom/install_uv.sh shell-common/tools/custom/install_sops_age.sh; do
        _stub "$ROOT/$s"
    done
    _stub "$ROOT/shell-common/setup.sh" 'case "$2" in public|internal|external) echo "$2" >"$HOME/.dotfiles-setup-mode" ;; esac'
    _stub "$ROOT/shell-common/tools/custom/install_claude.sh" \
        'mkdir -p "$HOME/.local/bin"; printf "#!/bin/sh\necho \"claude \$*\" >>\"$TRACE\"\n" >"$HOME/.local/bin/claude"; chmod +x "$HOME/.local/bin/claude"'
    # The real script: what "no VS Code" means is its decision, not setup.sh's.
    # The stubs make its WSL branch resolve to the same dir as native Linux.
    mkdir -p "$ROOT/.vscode"
    cp "$_REAL/.vscode/sync-push.sh" "$_REAL/.vscode/base.json" "$_REAL/.vscode/keybindings.json" "$ROOT/.vscode/"
    export OSTYPE=linux-gnu
    for s in $BASE_TOOLS; do ln -s "$(command -v "$s")" "$BIN/$s"; done
    _tool locale 'echo en_US.utf8'
    _tool apt-get
    _tool cmd.exe 'echo appdata | iconv -t UTF-16LE'
    _tool wslpath 'echo "$HOME/.config"'
    _tool sudo 'echo "SUDO CALLED" >>"$TRACE"; exit 1'
    _tool curl 'echo "CURL CALLED" >>"$TRACE"; exit 7'
    export PATH="$BIN"
    export DOTFILES_SETUP_CHOICE=1
    unset DOTFILES_SETUP_VERBOSE SOPS_AGE_KEY_FILE
}

teardown() {
    teardown_isolated_home
}

_run_setup() {
    run "$_BASH" "$ROOT/setup.sh" "$@" </dev/null
}

# setup-extras.sh on a PC where ./setup.sh already saved the mode (#2656).
_run_extras() {
    echo public >"$HOME/.dotfiles-setup-mode"
    run "$_BASH" "$ROOT/setup-extras.sh" "$@" </dev/null
}

# The same run on a pseudo-terminal, where a human could answer sudo (#2652).
_run_setup_tty() {
    [ -n "$_SCRIPT" ] || skip "script(1) not installed"
    SHELL="$_BASH" run "$_SCRIPT" -qec "'$_BASH' '$ROOT/setup.sh'" /dev/null </dev/null
}

_BASH="$(command -v bash)"

_order() { # _order <before> <after>: first trace hit of each, in order
    local a b
    a=$(grep -n -m1 -F -- "$1" "$TRACE" | cut -d: -f1)
    b=$(grep -n -m1 -F -- "$2" "$TRACE" | cut -d: -f1)
    [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]
}

_provisioned_pc() {
    _tool claude
    _all_tools
    _tool gh 'case "$1 $2" in "auth token") echo secret-token ;; esac'
    _age_key
}

@test "#2343: fully provisioned public PC finishes all seven phases, no notice" {
    _provisioned_pc
    _run_setup
    assert_success
    assert_output --partial "[1/7] 모드 선택, 네트워크 설정"
    assert_output --partial "[3/7] 사전 조건 확인"
    assert_output --partial "[7/7] 검증과 요약"
    assert_output --partial "모두 정상"
    refute_output --partial "secret-token"
    run grep -c "SUDO CALLED\|CURL CALLED\|install_claude\|install_uv\|install_sops_age" "$TRACE"
    assert_output "0"
    _order "shell-common/setup.sh" "bash/setup.sh"
}

@test "#2343: re-run of a provisioned PC stays clean and makes no claude call" {
    _provisioned_pc
    _run_setup
    assert_success
    touch "$BATS_TEST_TMPDIR/marker"
    sleep 0.05
    _run_setup
    assert_success
    assert_output --partial "모두 정상"
    run grep -c "tool:claude" "$TRACE"
    assert_output "0"
    # The mode file is written by this suite's shell-common stub.
    run find "$HOME" -type f -newer "$BATS_TEST_TMPDIR/marker" ! -name .dotfiles-setup-mode
    assert_output ""
}

@test "#2343 F-1: missing Claude Code installs after the network step, before prerequisites" {
    _all_tools
    _tool gh 'exit 0'
    _age_key
    _run_setup
    assert_success
    assert_output --partial "다른 터미널에서 claude"
    _order "shell-common/setup.sh" "tools/custom/install_claude.sh"
    _order "tools/custom/install_claude.sh" "bash/setup.sh"
    grep -q "install_claude.sh" "$TRACE"
}

@test "#2736: failed Claude install on public is a notice, repeated after the summary with its checks" {
    _stub "$ROOT/shell-common/tools/custom/install_claude.sh" 'exit 1'
    _all_tools
    _run_setup
    assert_success
    assert_output --partial "안내 스텝: Claude Code"
    grep -q "bash/setup.sh" "$TRACE"
    grep -q "verify-config-files.sh" "$TRACE"
    _after_summary
    assert_output --partial "Claude Code 미설치"
    assert_output --partial "curl -I https://claude.ai"
    assert_output --partial "https_proxy"
    assert_output --partial "SSL_CERT_FILE"
    assert_line --regexp '^ +1\. 빠진 항목 설치$'
    assert_line --regexp '^ +4\. \./setup\.sh'
}

@test "#2343 F-4/F-5/F-6: every missing item is printed at once, again after the summary, without sudo" {
    _tool claude
    _tool locale 'echo C'
    _tool gh
    # Without mise, the stubbed curl fails its installer too.
    _stub "$ROOT/shell-common/tools/custom/install_uv.sh" 'exit 1'
    _stub "$ROOT/shell-common/tools/custom/install_sops_age.sh" 'exit 1'
    _stub "$ROOT/claude/plugin/restore.sh" 'exit 1' # its own hint must not replace the list
    _run_setup
    assert_success
    assert_equal "$(grep -c "zsh: sudo apt install -y zsh" <<<"$output")" 2
    grep -q "bash/setup.sh" "$TRACE"
    grep -q "verify-config-files.sh" "$TRACE"
    _after_summary # #2736: still there when the run is over
    assert_output --partial "zsh: sudo apt install -y zsh"
    assert_output --partial "en_US.UTF-8: sudo apt install -y locales && sudo locale-gen en_US.UTF-8"
    assert_output --partial "jq: sudo apt install -y jq"
    assert_output --partial "socat: sudo apt install -y socat"
    assert_output --partial "mise: curl -fsSLo /tmp/mise-install.sh https://mise.run && sh /tmp/mise-install.sh"
    assert_output --partial "uv: ./shell-common/tools/custom/install_uv.sh --yes"
    assert_output --partial "sops: ./shell-common/tools/custom/install_sops_age.sh"
    assert_output --partial "age: ./shell-common/tools/custom/install_sops_age.sh"
    run grep -c "SUDO CALLED" "$TRACE"
    assert_output "0"
}

@test "#2343 F-6: what needs no sudo is installed automatically and the run continues" {
    _provisioned_pc
    rm "$BIN/uv" "$BIN/sops" "$BIN/age"
    _stub "$ROOT/shell-common/tools/custom/install_uv.sh" 'ln -s /bin/true "$HOME/.local/bin/uv"'
    _stub "$ROOT/shell-common/tools/custom/install_sops_age.sh" 'ln -s /bin/true "$HOME/.local/bin/sops"; ln -s /bin/true "$HOME/.local/bin/age"'
    mkdir -p "$HOME/.local/bin"
    _run_setup
    assert_success
    assert_output --partial "모두 정상"
}

@test "#2343: tools only in the mise shims are not reported missing" {
    _provisioned_pc
    rm "$BIN/uv" "$BIN/sops" "$BIN/age"
    local shims="$XDG_DATA_HOME/mise/shims"
    mkdir -p "$shims"
    ln -s /bin/true "$shims/uv"
    ln -s /bin/true "$shims/sops"
    ln -s /bin/true "$shims/age"
    _run_setup
    assert_success
    run grep -c "install_uv\|install_sops_age" "$TRACE"
    assert_output "0"
}

@test "#2343: a tool mise reports without a shim is not reported missing" {
    _provisioned_pc
    rm "$BIN/age"
    _tool mise 'if [ "$1" = which ] && [ "$2" = age ]; then echo /opt/mise/age/age; exit 0; fi; exit 1'
    _run_setup
    assert_success
    run grep -c "install_sops_age" "$TRACE"
    assert_output "0"
}

@test "#2343 F-7: unauthenticated gh and missing age key are next steps in every mode, done on the re-run" {
    _tool claude
    _all_tools
    _tool gh 'exit 1'
    for DOTFILES_SETUP_CHOICE in 1 2 3; do # #2736: no mode stops here
        : >"$TRACE"
        _run_setup
        assert_success
        assert_output --partial "안내 스텝: 인증과 키(미완료: gh 로그인, age 키)"
        refute_output --partial "빠진 항목"
        grep -q "bash/setup.sh" "$TRACE"
        _after_summary
        assert_line --regexp '^ +2\. gh auth login --insecure-storage$'
        assert_line --regexp '^ +3\. senv key setup'
        assert_output --partial "docs/guide/commands/sops.md" # the manual way when the vault is out of reach
    done
    _tool gh 'exit 0'
    _age_key
    _run_setup
    assert_success
    refute_output --partial "gh auth login"
    refute_output --partial "senv key setup"
}

@test "#2343 F-8: skills clone and plugin restore run in that order, with the PC's proxy" {
    _provisioned_pc
    echo 'export https_proxy=http://proxy.example.com:8080' >"$ROOT/shell-common/env/proxy.local.sh"
    unset DOTFILES_SKIP_LOCAL_ENV
    export SSH_AUTH_SOCK=/keep/me
    _stub "$ROOT/claude/plugin/git-clone-skills.sh" 'echo "clone-proxy=$https_proxy sock=$SSH_AUTH_SOCK" >>"$TRACE"'
    _stub "$ROOT/claude/plugin/restore.sh" 'echo "restore-args=[$*]" >>"$TRACE"'
    _stub "$ROOT/scripts/verify-config-files.sh" 'echo "later-proxy=[$https_proxy]" >>"$TRACE"'
    unset https_proxy
    _run_setup
    assert_success
    assert_output --partial "모두 정상"
    _order "git-clone-skills.sh" "restore.sh"
    grep -qx "clone-proxy=http://proxy.example.com:8080 sock=/keep/me" "$TRACE"
    grep -qxF "restore-args=[--all-accounts]" "$TRACE"
    grep -qxF "later-proxy=[]" "$TRACE"
}

@test "#2343 F-8: the skills-map link, skipped before the clone, is applied right after it" {
    _provisioned_pc
    _run_setup
    assert_success
    run grep -c "symlink-manager.sh" "$TRACE"
    assert_output "2"
    : >"$TRACE"
    mkdir -p "$HOME/.local/bin"
    ln -s /bin/true "$HOME/.local/bin/skills-map"
    _run_setup
    assert_success
    run grep -c "symlink-manager.sh" "$TRACE"
    assert_output "1"
}

@test "#2343 F-9: a restore that leaves a gap is a notice, not a warning or failure" {
    _provisioned_pc
    _stub "$ROOT/claude/plugin/restore.sh" 'exit 1'
    _run_setup
    assert_success
    assert_output --partial "안내 스텝: plugins"
    assert_output --partial "./claude/plugin/restore.sh"
    refute_output --partial "확인 필요"
}

@test "#2668 AC-7: the summary counts the failed restore items and names the first" {
    _provisioned_pc
    _stub "$ROOT/claude/plugin/restore.sh" 'printf "transient\tobsidian-skills\npermanent\tnotes@notes-skills\tfix\ntransient\tobsidian-skills\n" >>"$RESTORE_FAILURE_REPORT"; exit 1'
    _run_setup
    assert_success
    assert_output --partial "안내 (exit 1) · 실패 2건" # a second account's repeat counts once
    assert_output --partial "첫 실패 항목: obsidian-skills"
    assert_output --partial "플러그인 복원: ./claude/plugin/restore.sh --all-accounts"
    assert_output --partial "안내 스텝: plugins(실패 2건)"
    run find "$TMPDIR" -maxdepth 1 -name 'dotfiles-restore-*'
    assert_output ""
}

@test "#2668: only permanent failures show their fix, not the re-run line" {
    _provisioned_pc
    _stub "$ROOT/claude/plugin/restore.sh" 'printf "permanent\tnotes\tfix-it\npermanent\tx@notes\tfix-it\n" >>"$RESTORE_FAILURE_REPORT"; exit 1'
    _run_setup
    assert_success
    assert_output --partial "영구 실패 조치: fix-it"
    assert_equal "$(grep -c "fix-it" <<<"$output")" 1
    refute_output --partial "플러그인 복원: ./claude/plugin/restore.sh"
}

@test "#2668 AC-9: a restore gap without a failed item keeps the old notice" {
    _provisioned_pc
    _stub "$ROOT/claude/plugin/restore.sh" 'exit 1'
    _run_setup
    assert_success
    assert_line "ℹ️  안내 스텝: plugins"
    refute_output --partial "실패"
}

@test "#2343 F-8: internal PC only checks plugins, never installs them" {
    _provisioned_pc
    export DOTFILES_SETUP_CHOICE=2
    _stub "$ROOT/claude/plugin/restore.sh" 'echo "restore-args=[$*]" >>"$TRACE"; exit 1'
    _run_setup
    assert_success
    assert_output --partial "안내 스텝: plugins"
    run grep "restore-args" "$TRACE"
    assert_output "restore-args=[--check]"
}

@test "#2681: one run on a new multi-account PC enables the manifest plugins in every account" {
    _provisioned_pc
    export DOTFILES_SETUP_CHOICE=3
    unset CLAUDE_DEFAULT_ACCOUNT CLAUDE_SHARED_PLUGINS_DIR
    export CLAUDE_ENABLED_ACCOUNTS=work # stale, from a shell of another mode
    cp "$_REAL/claude/plugin/restore.sh" "$ROOT/claude/plugin/restore.sh"
    echo '{"demo": "owner/demo"}' >"$ROOT/claude/plugin/marketplaces.json"
    echo '{"plugins": ["p@demo"]}' >"$ROOT/claude/plugin/plugins.json"
    local acct
    # What claude/setup.sh leaves: account dirs on one shared plugin store.
    mkdir -p "$HOME/.claude-shared/plugins"
    for acct in personal work work1; do
        mkdir -p "$HOME/.claude-$acct"
        ln -s "$HOME/.claude-shared/plugins" "$HOME/.claude-$acct/plugins"
        echo '{}' >"$HOME/.claude-$acct/settings.json"
    done
    _tool claude 'store="$HOME/.claude-shared/plugins"
case "$2 $3" in
"marketplace add") echo "{\"demo\": {}}" >"$store/known_marketplaces.json" ;;
install*) echo "{\"plugins\": {\"p@demo\": [{\"scope\": \"user\"}]}}" >"$store/installed_plugins.json" ;;
esac
case "$2" in install | enable) echo "{\"enabledPlugins\": {\"p@demo\": true}}" >"$CLAUDE_CONFIG_DIR/settings.json" ;; esac'
    _run_setup
    assert_success
    assert_output --partial "모두 정상"
    for acct in personal work work1; do
        run jq -r '.enabledPlugins["p@demo"]' "$HOME/.claude-$acct/settings.json"
        assert_output "true"
    done
}

@test "#2343 F-9: no VS Code is skipped in one line, not failed or warned" {
    _run_extras
    assert_success
    assert_line --regexp '^✅ vscode-settings .*VS Code 설정 디렉토리가 없어 건너뜁니다$'
    assert_output --partial "모두 정상"
    [ ! -e "$HOME/.config/Code" ]
}

@test "#2687: WSL without a runnable cmd.exe says so on the vscode-settings line" {
    export WSL_DISTRO_NAME=test
    _tool cmd.exe 'exit 126'
    _run_extras
    assert_success
    assert_line --regexp '^✅ vscode-settings .*cmd\.exe 를 실행할 수 없습니다 — 건너뜁니다$'
}

@test "#2343 F-9: VS Code present gets the settings, code command on PATH or not" {
    mkdir -p "$HOME/.config/Code/User"
    _run_extras
    assert_success
    refute_output --partial "건너뜁니다"
    cmp "$ROOT/.vscode/base.json" "$HOME/.config/Code/User/settings.json"
}

@test "#2343 F-9: repos absent from this PC and the Hermes first run show up without counting as warnings" {
    _stub "$ROOT/shell-common/tools/custom/avatar_watched_repos.sh" 'echo "ℹ️  not on this PC (skipped): x, y"'
    # The real lines, so a reworded hermes/setup.sh fails here.
    _stub "$ROOT/hermes/setup.sh" "$(grep -E 'Hermes initial setup is|It offers to import' "$_REAL/hermes/setup.sh" | sed 's/ux_info/echo/')"
    _run_extras
    assert_success
    assert_line --regexp '^✅ avatar-watched-repos .*이 PC 에 없는 저장소: x, y$'
    assert_line --regexp '^✅ hermes .*run it yourself: hermes setup$'
    assert_output --partial "It offers to import Claude Code settings"
    assert_output --partial "모두 정상"
}

@test "#2343 F-9: skills-ssot without OpenCode, Codex or Hermes prints no warning line" {
    grep -q 'not on this PC (skipped): ' "$_REAL/shell-common/tools/custom/avatar_watched_repos.sh"
    run grep -E 'log_warning "(OpenCode|Codex|Hermes) 설정 디렉토리가 없습니다' "$_REAL/scripts/setup-skills-ssot.sh"
    assert_failure
}

@test "#2343 F-10: git/setup.sh generates a missing SSH key without a warning line" {
    _tool ssh-keygen 'while [ $# -gt 0 ]; do [ "$1" = -f ] && { echo k >"$2"; echo k.pub >"$2.pub"; }; shift; done'
    _tool ssh-agent
    _tool ssh-add
    _tool git
    _tool hostname
    sed -n '/^check_ssh_key_exists()/,/^setup_ssh_auto ||/p' "$_REAL/git/setup.sh" >"$BATS_TEST_TMPDIR/ssh.sh"
    run env -u SSH_AUTH_SOCK DOTFILES_REPO_ROOT="$ROOT" "$_BASH" -c \
        '. "$DOTFILES_REPO_ROOT/shell-common/tools/ux_lib/ux_lib.sh"; . "$1"' _ "$BATS_TEST_TMPDIR/ssh.sh"
    assert_success
    assert_output --partial "SSH 키가 생성되었습니다"
    refute_output --partial "⚠"
    [ -f "$HOME/.ssh/id_ed25519" ]
}

# git/setup.sh reduced to its SSH block, run by the root setup; ssh-add's exit
# codes: 2 = no agent, 1 = agent without keys.
_git_ssh_step() { # _git_ssh_step <ssh-add body>
    _tool ssh-keygen 'while [ $# -gt 0 ]; do [ "$1" = -f ] && { echo PRIVATE-BODY >"$2"; echo k.pub >"$2.pub"; }; shift; done'
    _tool ssh-agent
    _tool ssh-add "$1"
    _tool git
    _tool hostname
    {
        printf '#!%s\n' "$_BASH"
        echo 'DOTFILES_REPO_ROOT=$PWD; . ./shell-common/tools/ux_lib/ux_lib.sh'
        sed -n '/^check_ssh_key_exists()/,/^setup_ssh_auto ||/p' "$_REAL/git/setup.sh"
    } >"$ROOT/git/setup.sh"
}

@test "#2681: a socket path without an agent starts no agent and claims no registration" {
    _provisioned_pc
    _git_ssh_step 'exit 2'
    export SSH_AUTH_SOCK="$BATS_TEST_TMPDIR/no-agent.socket"
    _run_setup -v
    assert_success
    assert_output --partial "SSH 에이전트가 없어"
    refute_output --partial "등록되었습니다"
    run grep -E "tool:ssh-agent|tool:ssh-add .*id_ed25519" "$TRACE"
    assert_output ""
}

@test "#2681: a failed ssh-add is a warning on the git step, never a success line" {
    _provisioned_pc
    _git_ssh_step 'exit 1'
    _run_setup
    assert_success
    assert_output --partial "경고 스텝: git"
    assert_output --partial "ssh-add $HOME/.ssh/id_ed25519"
    refute_output --partial "등록되었습니다"
    _git_ssh_step '[ "$1" != -l ] || exit 1'
    _run_setup -v
    assert_success
    assert_output --partial "SSH 키가 에이전트에 등록되었습니다"
    refute_output --partial "⚠"
}

@test "#2681: ssh-add never prompts, and a key the agent already holds is not added again" {
    _provisioned_pc
    mkdir -p "$HOME/.ssh"
    echo k >"$HOME/.ssh/id_ed25519"
    echo "ssh-ed25519 KEYBODY me@pc" >"$HOME/.ssh/id_ed25519.pub"
    _git_ssh_step 'case "$1" in -l | -L) echo "ssh-ed25519 OTHER x" ;; *) echo "askpass=$SSH_ASKPASS_REQUIRE,$SSH_ASKPASS" >>"$TRACE"; exit 1 ;; esac'
    _run_setup
    assert_success
    grep -qxF "askpass=force,false" "$TRACE"
    : >"$TRACE"
    _git_ssh_step 'case "$1" in -l | -L) echo "ssh-ed25519 KEYBODY me@pc" ;; *) exit 1 ;; esac'
    _run_setup
    assert_success
    assert_output --partial "모두 정상"
    run grep "tool:ssh-add .*id_ed25519" "$TRACE"
    assert_output ""
}

# The lines after the final tally: the "다음 할 일" block and the closing notices.
_after_summary() { run sed -n '/setup 완료/,$p' <<<"$output"; }

@test "#2701 AC-1: next steps after the summary list the login before the age key" {
    export DOTFILES_SETUP_CHOICE=3
    _provisioned_pc
    _tool gh 'exit 1'
    rm "$HOME/.config/sops/age/keys.txt"
    _run_setup
    assert_success
    [ "$(grep -c "gh auth login" <<<"$output")" -eq 1 ] # not repeated on the step line
    _after_summary
    assert_line --regexp '^ +1\. exec zsh'
    assert_line --regexp '^ +2\. gh auth login --insecure-storage$'
    assert_line --regexp '^ +3\. senv key setup'
    refute_output --partial "senv ssh restore"
    refute_output --partial "keys.txt" # the manual copy is for internal PCs
}

@test "#2701: an internal PC also gets the manual age key copy" {
    export DOTFILES_SETUP_CHOICE=2
    _provisioned_pc
    rm "$HOME/.config/sops/age/keys.txt"
    _run_setup
    assert_success
    _after_summary
    assert_line --regexp '^ +2\. senv key setup'
    assert_output --partial "$HOME/.config/sops/age/keys.txt"
}

@test "#2701 AC-2: a new SSH key adds senv ssh restore after the age key, in both output modes" {
    export DOTFILES_SETUP_CHOICE=3
    _provisioned_pc
    rm "$HOME/.config/sops/age/keys.txt"
    _git_ssh_step 'exit 2'
    local flag
    for flag in "" -v; do
        rm -rf "$HOME/.ssh"
        _run_setup $flag
        assert_success
        _after_summary
        assert_line --regexp '^ +2\. senv key setup'
        assert_line --regexp '^ +3\. senv ssh restore'
        assert_line --regexp "$HOME/.ssh/id_ed25519.pub .*SSH and GPG keys"
    done
}

@test "#2701 AC-3: with the login and the keys in place only the shell reload is left" {
    _provisioned_pc
    _run_setup
    assert_success
    _after_summary
    assert_line --regexp '^ +1\. exec zsh'
    refute_output --regexp '^ +2\.'
    refute_output --partial "gh auth login"
    refute_output --partial "senv"
}

@test "#2701 AC-4: the unfinished auth step shows no exit code, a failed step still does" {
    export DOTFILES_SETUP_CHOICE=3
    _provisioned_pc
    rm "$HOME/.config/sops/age/keys.txt"
    _stub "$ROOT/claude/plugin/restore.sh" 'exit 1'
    _run_setup
    assert_success
    assert_line --regexp '^ℹ️  인증과 키 \([0-9.]+s\) — 안내 · 미완료: age 키$'
    assert_line --regexp '^ℹ️  plugins .*안내 \(exit 1\)'
}

@test "#2701: a critical failure after the new SSH key still says how to register it" {
    _provisioned_pc
    _git_ssh_step 'exit 2'
    _stub "$ROOT/claude/setup.sh" 'exit 1'
    rm "$BIN/socat"
    _run_setup
    assert_failure 1
    assert_output --partial "senv ssh restore"
    assert_output --partial "$HOME/.ssh/id_ed25519.pub"
    # #2736: phase 3 and the failure block both name what is still missing.
    assert_equal "$(grep -c "socat: sudo apt install -y socat" <<<"$output")" 2
}

@test "#2701: an internal PC without zsh and age is told to install age and reload bash" {
    export DOTFILES_SETUP_CHOICE=2
    _provisioned_pc
    rm "$HOME/.config/sops/age/keys.txt" "$BIN/age" "$BIN/zsh"
    _run_setup
    assert_success
    _after_summary
    assert_line --partial "age: ./shell-common/tools/custom/install_sops_age.sh"
    assert_line --regexp '^ +1\. 빠진 항목 설치$'
    assert_line --regexp '^ +2\. exec bash'
    assert_line --regexp '^ +3\. senv key setup'
    assert_line --regexp '^ +4\. \./setup\.sh'
}

@test "#2701: missing gh and age are listed before the steps that need them" {
    export DOTFILES_SETUP_CHOICE=2
    _provisioned_pc
    rm "$BIN/gh" "$BIN/age"
    _git_ssh_step 'exit 2'
    _run_setup
    assert_success
    _after_summary
    assert_line --regexp '^ +1\. 빠진 항목 설치$'
    [[ "$output" == *"gh: sudo apt install -y gh"*"age: ./shell-common/"*"2. exec zsh"* ]]
    assert_line --regexp '^ +3\. gh auth login'
    assert_line --regexp '^ +4\. senv ssh restore'
    assert_line --regexp '^ +5\. \./setup\.sh'
    refute_output --partial "senv key setup" # the age key is there
}

@test "#2681: only the run that creates the SSH key says where to register it" {
    _provisioned_pc
    _git_ssh_step 'exit 2'
    _run_setup
    assert_success
    assert_line --regexp "^✅ git .*새 SSH 키: $HOME/.ssh/id_ed25519$"
    assert_output --partial "id_ed25519.pub"
    refute_output --partial "PRIVATE-BODY"
    run grep -r "PRIVATE-BODY" "$TMPDIR" --include='*.log'
    assert_output ""
    _run_setup
    assert_success
    refute_output --partial "id_ed25519.pub"
}

@test "#2681: the final summary says how to reload the shell, in both output modes" {
    _provisioned_pc
    local flag
    for flag in "" -v; do
        _run_setup $flag
        assert_success
        run sed -n '/setup 완료/,$p' <<<"$output"
        assert_output --partial "exec bash"
        assert_output --partial "exec zsh"
    done
}

@test "#2681: the claude step knows that the root setup runs it" {
    _provisioned_pc
    _stub "$ROOT/claude/setup.sh" 'echo "from-root=[$CLAUDE_SETUP_FROM_ROOT]" >>"$TRACE"'
    _run_setup
    assert_success
    grep -qxF "from-root=[1]" "$TRACE"
}

@test "#2343: internal PC with nothing installed never runs the installer and still finishes" {
    export DOTFILES_SETUP_CHOICE=2
    _run_setup
    assert_success
    assert_output --partial "internal PC 는 claude.ai 설치 프로그램을 자동으로 실행하지 않습니다"
    assert_output --partial "zsh: sudo apt install -y zsh"
    assert_output --partial "gh auth login"
    run grep -c "install_claude\|install_uv\|install_sops_age\|SUDO CALLED\|CURL CALLED" "$TRACE"
    assert_output "0"
    grep -q "verify-config-files.sh" "$TRACE"
}

@test "#2343: external PC installs Claude Code; failure is a notice and setup continues" {
    export DOTFILES_SETUP_CHOICE=3
    _stub "$ROOT/shell-common/tools/custom/install_claude.sh" 'exit 1'
    _run_setup
    assert_success
    grep -q "install_claude.sh" "$TRACE"
    assert_output --partial "curl -I https://claude.ai"
    assert_output --partial "안내 스텝:"
    grep -q "verify-config-files.sh" "$TRACE"
}

@test "#2657 AC-1: external PC installs the no-sudo tools with the PC's CA settings" {
    _provisioned_pc
    rm "$BIN/uv" "$BIN/sops" "$BIN/age"
    export DOTFILES_SETUP_CHOICE=3
    # security.local.sh, not proxy.local.sh: external setup moves the latter aside.
    echo 'export SSL_CERT_FILE=/opt/fake-ca.crt' >"$ROOT/shell-common/env/security.local.sh"
    unset DOTFILES_SKIP_LOCAL_ENV SSL_CERT_FILE
    mkdir -p "$HOME/.local/bin"
    _stub "$ROOT/shell-common/tools/custom/install_uv.sh" 'echo "uv-ca=$SSL_CERT_FILE" >>"$TRACE"; ln -s /bin/true "$HOME/.local/bin/uv"'
    _stub "$ROOT/shell-common/tools/custom/install_sops_age.sh" 'ln -s /bin/true "$HOME/.local/bin/sops"; ln -s /bin/true "$HOME/.local/bin/age"'
    _run_setup
    assert_success
    assert_output --partial "모두 정상"
    grep -qx "uv-ca=/opt/fake-ca.crt" "$TRACE"
    grep -q "install_sops_age.sh" "$TRACE"
}

@test "#2657 AC-2: external PC whose installers fail gets the commands and still finishes" {
    _provisioned_pc
    rm "$BIN/mise" "$BIN/uv" "$BIN/sops" "$BIN/age"
    export DOTFILES_SETUP_CHOICE=3
    _stub "$ROOT/shell-common/tools/custom/install_uv.sh" 'exit 1'
    _stub "$ROOT/shell-common/tools/custom/install_sops_age.sh" 'exit 1'
    _run_setup
    assert_success
    grep -q "CURL CALLED" "$TRACE" # the mise installer
    grep -q "install_uv.sh" "$TRACE"
    assert_output --partial "mise: curl -fsSLo /tmp/mise-install.sh https://mise.run && sh /tmp/mise-install.sh"
    assert_output --partial "uv: ./shell-common/tools/custom/install_uv.sh --yes"
    assert_output --partial "자동 설치 실패 — sops: ./shell-common/tools/custom/install_sops_age.sh"
    assert_output --partial "자동 설치 실패 — age: ./shell-common/tools/custom/install_sops_age.sh"
    assert_output --partial "안내 스텝: 사전 조건(자동 설치 실패: mise, uv, sops, age)"
    grep -q "verify-config-files.sh" "$TRACE"
    run grep -c "install_sops_age.sh" "$TRACE"
    assert_output "1"
}

@test "#2657 AC-3: a skipped claude step is named after the summary, with the fix, in both output modes" {
    _provisioned_pc
    _stub "$ROOT/claude/setup.sh" 'echo "⚠️ 기존 사용자 데이터"; exit "${CLAUDE_SETUP_SKIP_RC:-0}"'
    local flag
    for flag in "" -v; do
        _run_setup $flag
        assert_success
        run sed -n '/setup 완료/,$p' <<<"$output"
        assert_output --partial "Claude 설정 미적용"
        assert_output --partial "claude-accounts migrate"
        assert_output --partial "다시 실행: ./setup.sh"
    done
}

@test "#2657: a claude step that applied or failed is not reported as skipped" {
    _provisioned_pc
    _run_setup
    assert_success
    refute_output --partial "Claude 설정 미적용"
    _stub "$ROOT/claude/setup.sh" 'exit 3'
    _run_setup
    assert_failure 1
    assert_output --partial "claude 실패 [critical] (exit 3"
    assert_output --partial "bash -x ./claude/setup.sh"
    refute_output --partial "Claude 설정 미적용"
}

@test "#2674 AC-1: setup trusts this repo's mise.toml only, from outside the repo, in every mode" {
    _provisioned_pc
    _tool mise 'echo "mise-cwd=$PWD" >>"$TRACE"'
    for DOTFILES_SETUP_CHOICE in 1 2 3; do
        : >"$TRACE"
        _run_setup
        assert_success
        assert_equal "$(grep "tool:mise trust" "$TRACE")" "tool:mise trust $ROOT/mise.toml"
        grep -qxF "mise-cwd=$HOME" "$TRACE"
    done
}

@test "#2674: a failed mise trust is a warning with the command, and setup continues" {
    _provisioned_pc
    _tool mise 'exit 1'
    _run_setup
    assert_success
    assert_output --partial "직접 실행: mise trust $ROOT/mise.toml"
}

@test "#2674: without mise nothing is trusted and setup still finishes" {
    _provisioned_pc
    rm "$BIN/mise"
    export DOTFILES_SETUP_CHOICE=2
    _run_setup
    assert_success
    refute_output --partial "mise trust"
}

@test "#2674 AC-3: the summary shows how to install oh-my-zsh only while it is missing" {
    _provisioned_pc
    _run_setup
    assert_success
    run sed -n '/setup 완료/,$p' <<<"$output"
    assert_output --partial "./shell-common/tools/custom/install_zsh.sh && ./shell-common/tools/custom/install_p10k.sh"
    mkdir -p "$HOME/.oh-my-zsh"
    touch "$HOME/.oh-my-zsh/oh-my-zsh.sh"
    _run_setup
    assert_success
    refute_output --partial "oh-my-zsh"
}

@test "#2343: non-interactive run with no known mode stops before any step" {
    unset DOTFILES_SETUP_CHOICE
    _run_setup
    assert_failure
    assert_output --partial "DOTFILES_SETUP_CHOICE"
    [ ! -s "$TRACE" ]
}

@test "#2652 AC-1: on a TTY missing apt packages install together and the sudo prompt is visible" {
    _provisioned_pc
    rm "$BIN/zsh" "$BIN/socat"
    # Captured by step_run, stdout would be a file and the prompt unseen.
    _tool sudo '[ -t 0 ] && [ -t 1 ] && echo "sudo-password-prompt"
case "$*" in "apt-get install"*) ln -s /bin/true "$BIN/zsh"; ln -s /bin/true "$BIN/socat" ;; esac'
    export BIN
    _run_setup_tty
    assert_success
    assert_output --partial "sudo-password-prompt"
    assert_output --partial "모두 정상"
    run grep "tool:sudo" "$TRACE"
    assert_output "tool:sudo true
tool:sudo apt-get update
tool:sudo apt-get install -y zsh socat"
    _order "tool:sudo apt-get install" "bash/setup.sh"
}

@test "#2652: failed update and batch install retry per package" {
    _provisioned_pc
    rm "$BIN/zsh" "$BIN/socat"
    _tool sudo 'case "$*" in
"apt-get update" | "apt-get install -y zsh socat") exit 1 ;;
"apt-get install -y zsh") ln -s /bin/true "$BIN/zsh" ;;
"apt-get install -y socat") ln -s /bin/true "$BIN/socat" ;;
esac'
    export BIN
    _run_setup_tty
    assert_success
    assert_output --partial "모두 정상"
    assert_output --partial "apt-get update 실패"
}

@test "#2652 AC-2: without a TTY sudo is never called and the commands are printed" {
    _provisioned_pc
    rm "$BIN/zsh"
    export DOTFILES_SETUP_CHOICE=3
    _run_setup
    assert_success
    assert_output --partial "zsh: sudo apt install -y zsh"
    run grep -c "SUDO CALLED" "$TRACE"
    assert_output "0"
}

@test "#2652 AC-2: on a TTY without apt-get sudo is never called" {
    _provisioned_pc
    rm "$BIN/zsh" "$BIN/apt-get"
    export DOTFILES_SETUP_CHOICE=3
    _run_setup_tty
    assert_success
    assert_output --partial "zsh: sudo apt install -y zsh"
    run grep -c "SUDO CALLED" "$TRACE"
    assert_output "0"
}

@test "#2652 AC-3, #2736: a PC in any mode whose zsh install fails gets the command and still finishes" {
    _provisioned_pc
    rm "$BIN/zsh"
    # The real script, with an interpreter that is missing like /bin/zsh is there.
    mkdir -p "$ROOT/zsh/app"
    cp "$_REAL/zsh/zshrc" "$ROOT/zsh/"
    cp "$_REAL/zsh/app/p10k.zsh" "$ROOT/zsh/app/"
    sed '1s|.*|#!/nonexistent/zsh|' "$_REAL/zsh/setup.sh" >"$ROOT/zsh/setup.sh"
    local choice
    for choice in 1 2 3; do
        : >"$TRACE"
        rm -f "$HOME/.zshrc"
        export DOTFILES_SETUP_CHOICE="$choice"
        _run_setup_tty
        assert_success
        assert_output --partial "zsh: sudo apt install -y zsh"
        [ "$(grep -c "tool:sudo" "$TRACE")" = 1 ] # refused sudo: no second prompt
        [ "$(readlink "$HOME/.zshrc")" = "$ROOT/zsh/zshrc" ]
        grep -q "verify-config-files.sh" "$TRACE"
    done
}

# certutil imports the PC's CA into Chromium's store (hermes/setup.sh Part 5, #2709).
_ca_pc() {
    _provisioned_pc
    unset DOTFILES_SKIP_LOCAL_ENV HERMES_CORP_CA_CERT CA_CERT
    touch "$BATS_TEST_TMPDIR/ca.crt"
}

_ca_in_security_local() {
    printf 'export CA_CERT=%s\n' "$BATS_TEST_TMPDIR/ca.crt" >"$ROOT/shell-common/env/security.local.sh"
}

@test "#2709 AC-2: internal/external PC with a CA file installs libnss3-tools" {
    _ca_pc
    _ca_in_security_local
    _tool sudo 'case "$*" in "apt-get install"*) ln -s /bin/true "$BIN/certutil" ;; esac'
    export BIN
    local choice
    for choice in 2 3; do
        : >"$TRACE"
        rm -f "$BIN/certutil"
        export DOTFILES_SETUP_CHOICE="$choice"
        _run_setup_tty
        assert_success
        grep -qx "tool:sudo apt-get install -y libnss3-tools" "$TRACE"
    done
}

@test "#2709 AC-2: HERMES_CORP_CA_CERT wins over security.local.sh; without a TTY the command is printed" {
    _ca_pc
    export DOTFILES_SETUP_CHOICE=3
    HERMES_CORP_CA_CERT="$BATS_TEST_TMPDIR/ca.crt" _run_setup
    assert_success
    assert_output --partial "certutil: sudo apt install -y libnss3-tools"
    _ca_in_security_local
    HERMES_CORP_CA_CERT=/nonexistent/ca.crt _run_setup
    assert_success
    refute_output --partial "libnss3-tools"
}

@test "#2709 AC-2: no CA file, or a public PC, never asks for libnss3-tools" {
    _ca_pc
    export DOTFILES_SETUP_CHOICE=3
    _run_setup
    assert_success
    refute_output --partial "libnss3-tools"
    printf 'export CA_CERT=/nonexistent/ca.crt\n' >"$ROOT/shell-common/env/security.local.sh"
    _run_setup
    assert_success
    refute_output --partial "libnss3-tools"
    _ca_in_security_local
    export DOTFILES_SETUP_CHOICE=1
    _run_setup
    assert_success
    refute_output --partial "libnss3-tools"
}

@test "#2709: a dnf PC is told the package that has certutil there" {
    _ca_pc
    _ca_in_security_local
    rm "$BIN/apt-get"
    _tool dnf
    export DOTFILES_SETUP_CHOICE=2
    _run_setup
    assert_success
    assert_output --partial "certutil: sudo dnf install -y nss-tools"
}

@test "#2665 AC-1: every installer bootstrap.sh runs directly is 100755 in the git index" {
    local scripts s
    scripts=$(grep -v '^[[:space:]]*#' "$_REAL/shell-common/lib/setup/bootstrap.sh" |
        grep -oE 'shell-common/tools/custom/[A-Za-z0-9_-]+\.sh' | sort -u)
    grep -q install_sops_age.sh <<<"$scripts"
    for s in $scripts; do
        run "$_GIT" -C "$_REAL" ls-files -s -- "$s"
        assert_output --regexp "^100755 .*$s$"
    done
}

@test "#2665 AC-3: on a TTY a missing locale is installed and generated with the apt packages" {
    _provisioned_pc
    rm "$BIN/zsh"
    _tool locale 'if [ -e "$BIN/locale-made" ]; then echo en_US.utf8; else echo C; fi'
    # Like Debian's: locale-gen makes only what /etc/locale.gen has uncommented.
    echo "# en_US.UTF-8 UTF-8" >"$BIN/locale.gen"
    _tool sudo 'case "$*" in
"apt-get install"*) ln -s /bin/true "$BIN/zsh" ;;
"sed -i "*) sed -i "$3" "$BIN/locale.gen" ;;
"locale-gen en_US.UTF-8") if grep -qx "en_US.UTF-8 UTF-8" "$BIN/locale.gen"; then touch "$BIN/locale-made"; fi ;;
esac'
    export BIN
    _run_setup_tty
    assert_success
    assert_output --partial "모두 정상"
    run grep "tool:sudo" "$TRACE"
    assert_output "tool:sudo true
tool:sudo apt-get update
tool:sudo apt-get install -y zsh locales
tool:sudo sed -i s/^# *en_US\.UTF-8 /en_US.UTF-8 / /etc/locale.gen
tool:sudo locale-gen en_US.UTF-8"
}

@test "#2665 AC-2: external notices from shell-common reach the summary without a warning" {
    _provisioned_pc
    # The real lines, so a reworded setup.d message fails here.
    _stub "$ROOT/shell-common/setup.sh" "echo \"\$2\" >\"\$HOME/.dotfiles-setup-mode\"
set -- env/security.local.sh; _wip_vars=CA_CERT; _wip_say=echo; _pcae_file=env/claude.local.sh
$(grep -hE '^ +(ux_info|"\$_wip_say") .*(e-mails not set|still has placeholder)' "$_REAL/shell-common/setup.d/account_prompts.sh" \
        "$_REAL/shell-common/setup.d/local_files.sh" | sed 's/ux_info/echo/')"
    export DOTFILES_SETUP_CHOICE=3
    _run_setup
    assert_success
    assert_output --partial "Claude account e-mails not set"
    assert_output --partial "env/security.local.sh still has placeholder values (CA_CERT)"
    assert_output --partial "모두 정상"
}

@test "#2665 AC-3: a failed locale-gen, or no TTY, prints the locale command" {
    _provisioned_pc
    _tool locale 'echo C'
    _tool sudo '[ "$1" != locale-gen ]'
    export DOTFILES_SETUP_CHOICE=3
    _run_setup
    assert_success
    assert_output --partial "en_US.UTF-8: sudo apt install -y locales && sudo locale-gen en_US.UTF-8"
    run grep -c "tool:sudo" "$TRACE"
    assert_output "0"
    _run_setup_tty
    assert_success
    assert_output --partial "en_US.UTF-8: sudo apt install -y locales && sudo locale-gen en_US.UTF-8"
    grep -q "tool:sudo locale-gen en_US.UTF-8" "$TRACE"
}

@test "#2665 AC-2: backing up the distro's own ~/.bashrc is no warning, an edited one is" {
    [ -f /etc/skel/.bashrc ] || skip "no /etc/skel/.bashrc"
    _provisioned_pc
    local t
    for t in realpath mv; do ln -s "$(PATH=/usr/bin:/bin command -v "$t")" "$BIN/$t"; done
    cp "$_REAL/bash/setup.sh" "$_REAL/bash/main.bash" "$_REAL/bash/profile.bash" "$ROOT/bash/"
    cp /etc/skel/.bashrc "$HOME/.bashrc"
    export DOTFILES_SETUP_CHOICE=3
    _run_setup
    assert_success
    assert_output --partial "모두 정상"
    cmp /etc/skel/.bashrc "$HOME/.bashrc.original"
    rm "$HOME/.bashrc" "$HOME/.bashrc.original"
    echo "# mine" >"$HOME/.bashrc"
    _run_setup
    assert_success
    assert_output --partial "⚠️  backed up: $HOME/.bashrc"
}

@test "#2652 AC-4: on a TTY with nothing missing sudo is never called" {
    _provisioned_pc
    _run_setup_tty
    assert_success
    assert_output --partial "모두 정상"
    run grep -c "SUDO CALLED" "$TRACE"
    assert_output "0"
}

# The step scripts of F-2, in order. vscode-settings runs the real sync-push.sh,
# which leaves no trace; the vscode tests above cover it.
EXTRAS_STEPS="obsidian/setup.sh
herdr/setup.sh
hermes/setup.sh
pyenv/setup.sh
agy/setup.sh
node/setup.sh
windows/setup.sh
vscode-extensions/setup.sh
global-packages/setup.sh
apt/setup.sh
mcporter/setup.sh
scripts/setup-skills-ssot.sh
shell-common/tools/custom/avatar_watched_repos.sh
scripts/verify-config-files.sh"

@test "#2656 AC-1: setup.sh runs only the required steps and points at setup-extras.sh" {
    _provisioned_pc
    mkdir -p "$HOME/.local/bin"
    ln -s /bin/true "$HOME/.local/bin/skills-map" # no second symlinks run
    _run_setup
    assert_success
    assert_output --partial "./setup-extras.sh"
    refute_output --partial "vscode-settings"
    run grep -v '^tool:' "$TRACE"
    assert_output "shell-common/setup.sh
bash/setup.sh
zsh/setup.sh
git/setup.sh
shell-common/tools/custom/symlink-manager.sh
claude/setup.sh
ssh/setup.sh
gh/setup.sh
claude/plugin/git-clone-skills.sh
claude/plugin/restore.sh
scripts/verify-config-files.sh"
}

@test "#2656 AC-2: setup-extras.sh runs its steps in order and a re-run leaves \$HOME untouched" {
    mkdir -p "$HOME/.config/Code/User"
    _run_extras
    assert_success
    assert_output --partial "모두 정상"
    assert_equal "$(grep -v '^tool:' "$TRACE")" "$EXTRAS_STEPS"
    # vscode-settings leaves no trace, so check its place in the printed lines.
    run bash -c 'printf "%s\n" "$1" | grep -oE "(vscode-extensions|vscode-settings|global-packages) \("' _ "$output"
    assert_output "vscode-extensions (
vscode-settings (
global-packages ("
    touch "$BATS_TEST_TMPDIR/marker"
    sleep 0.05
    run "$_BASH" "$ROOT/setup-extras.sh" </dev/null
    assert_success
    run find "$HOME" -newer "$BATS_TEST_TMPDIR/marker"
    assert_output ""
}

@test "#2656: setup-extras.sh finds tools in ~/.local/bin before the shell is reloaded" {
    mkdir -p "$HOME/.local/bin"
    ln -s /bin/true "$HOME/.local/bin/extras-probe"
    _stub "$ROOT/obsidian/setup.sh" 'command -v extras-probe >/dev/null && echo "probe-found" >>"$TRACE"'
    _run_extras
    assert_success
    grep -qx "probe-found" "$TRACE"
}

@test "#2664 AC-3: the hermes step gets the PC's CA settings, the steps after it do not" {
    printf 'export SSL_CERT_FILE=/opt/fake-ca.crt\nexport UV_NATIVE_TLS=1\n' >"$ROOT/shell-common/env/security.local.sh"
    unset DOTFILES_SKIP_LOCAL_ENV SSL_CERT_FILE
    _stub "$ROOT/hermes/setup.sh" 'echo "hermes-ca=$SSL_CERT_FILE tls=$UV_NATIVE_TLS" >>"$TRACE"'
    _stub "$ROOT/agy/setup.sh" 'echo "agy-ca=[$SSL_CERT_FILE]" >>"$TRACE"'
    _run_extras
    assert_success
    grep -qx "hermes-ca=/opt/fake-ca.crt tls=1" "$TRACE"
    grep -qxF "agy-ca=[]" "$TRACE"
}

@test "#2656 AC-3: setup-extras.sh without a saved mode runs no step and points at setup.sh" {
    unset DOTFILES_SETUP_MODE
    local mode
    for mode in "" garbage; do
        [ -z "$mode" ] || echo "$mode" >"$HOME/.dotfiles-setup-mode"
        run "$_BASH" "$ROOT/setup-extras.sh" </dev/null
        assert_failure 1
        assert_output --partial "./setup.sh"
        [ ! -s "$TRACE" ]
    done
}

@test "#2656: a failed optional extra continues; a failed skills-ssot stops and names setup-extras.sh" {
    _stub "$ROOT/herdr/setup.sh" 'exit 1'
    _run_extras
    assert_success
    assert_output --partial "실패 스텝(optional): herdr"
    grep -q "verify-config-files.sh" "$TRACE"
    : >"$TRACE"
    _stub "$ROOT/scripts/setup-skills-ssot.sh" 'exit 1'
    _run_extras
    assert_failure 1
    assert_output --partial "위 조치 후 ./setup-extras.sh 를 다시 실행하세요"
    run grep -c "verify-config-files.sh" "$TRACE"
    assert_output "0"
}

@test "#2656 F-3: setup-extras.sh -v streams the step output" {
    _stub "$ROOT/obsidian/setup.sh" 'echo obsidian-detail'
    _run_extras
    refute_output --partial "obsidian-detail"
    _run_extras -v
    assert_success
    assert_output --partial "obsidian-detail"
}

@test "#2728 AC-1, AC-2: a missing herdr shows herdr-install on its line without a warning, an installed one shows nothing" {
    local f
    for f in setup.sh config.toml plugins.conf tools.conf; do cp "$_REAL/herdr/$f" "$ROOT/herdr/$f"; done
    ln -s "$(PATH=/usr/bin:/bin command -v awk)" "$BIN/awk"
    mkdir -p "$HOME/.config/herdr"
    ln -s "$ROOT/herdr/config.toml" "$HOME/.config/herdr/config.toml"
    export HERDR_SKIP_TOOLS=1
    _run_extras
    assert_success
    assert_output --regexp "✅ herdr \([0-9.]+s\) — herdr 바이너리 없음 — herdr-install 실행"
    assert_output --partial "모두 정상"
    _tool herdr
    _run_extras
    assert_success
    assert_output --regexp "✅ herdr \([0-9.]+s\)"
    refute_output --partial "herdr-install"
    assert_output --partial "모두 정상"
}
