#!/bin/sh
# shellcheck shell=bash
# shellcheck disable=SC2034  # SETUP_* are read by setup.sh's main and hint fn
# shell-common/lib/setup/bootstrap.sh — the gate steps of root ./setup.sh (#2343)
#
# Claude Code install, prerequisite table, auth/key check, skills clone and
# plugin restore. bash only (arrays), explicit source only, defines functions
# and prints nothing at source time. Relies on setup.sh's $DOTFILES_DIR and on
# ux_lib, _setup_extend_path and _setup_with_network (all from entry.sh).
# hermes/setup.sh sources it too, only for _setup_ca_cert_path and _setup_pkg_cmd,
# which need nothing but $DOTFILES_DIR (#2709).
# Steps run with their output captured, so no step here may prompt or
# call sudo: what needs a human is collected in SETUP_FIXES and printed by
# entry.sh's hint function. The one sudo caller, _setup_install_apt_prereqs, is
# not a step: setup.sh calls it directly, so the password prompt is visible.
#
# Gate level: public PCs stop on a missing item (critical); internal/external
# PCs get a notice and carry on, because the install routes on those networks
# are unconfirmed and a working PC must not start failing (#2343 open question).
# Installing the `auto` tools is separate from the level: external does it too,
# only internal prints the command instead (#2657).

SETUP_MODE=""
SETUP_GATE_LEVEL=notice
SETUP_CLAUDE_STATE=present
SETUP_CLAUDE_SKIPPED=0
SETUP_FIXES=()
SETUP_NEED_GH=0
SETUP_NEED_AGE=0
SETUP_NEW_SSH_KEY=0

# Prerequisite SSOT: name|kind|installer|manual command
#   pkg     system package (needs sudo); column 3 = package. apt PCs install it
#           on a TTY (_setup_install_apt_prereqs), otherwise printed
#   locale  system locale (needs sudo): generated along with the pkg rows (#2665),
#           otherwise printed
#   auto    no sudo: installer function runs on public and external PCs;
#           column 4 is the command printed when it fails or is not run
# The certutil row is conditional: hermes/setup.sh needs it only to import a CA (#2709).
_setup_prereq_table() {
    cat <<'TABLE'
zsh|pkg|zsh|
en_US.UTF-8|locale||
jq|pkg|jq|
gh|pkg|gh|
socat|pkg|socat|
mise|auto|_setup_install_mise|curl -fsSLo /tmp/mise-install.sh https://mise.run && sh /tmp/mise-install.sh
uv|auto|_setup_install_uv|./shell-common/tools/custom/install_uv.sh --yes
sops|auto|_setup_install_sops_age|./shell-common/tools/custom/install_sops_age.sh
age|auto|_setup_install_sops_age|./shell-common/tools/custom/install_sops_age.sh
TABLE
    local cert
    if [ "$SETUP_MODE" != public ] && cert=$(_setup_ca_cert_path) && [ -f "$cert" ]; then
        printf 'certutil|pkg|libnss3-tools|\n'
    fi
}

# Print the path of this PC's corporate CA, or fail: HERMES_CORP_CA_CERT, else the
# CA_CERT of security.local.sh, or that file's SSL_CERT_FILE when CA_CERT is the
# system bundle: certutil needs the proxy CA alone (#2711). Read in a subshell, so
# that file's other exports (proxy vars, NODE_EXTRA_CA_CERTS) do not leak into the
# run. hermes/setup.sh too.
_setup_ca_cert_path() {
    local cert="${HERMES_CORP_CA_CERT:-}" security_local="${DOTFILES_DIR}/shell-common/env/security.local.sh"
    if [ -z "$cert" ] && [ -z "${DOTFILES_SKIP_LOCAL_ENV-}" ] && [ -f "$security_local" ]; then
        # shellcheck disable=SC2016  # expanded by the inner sh
        cert=$(DOTFILES_FORCE_INIT=1 sh -c '
            unset SSL_CERT_FILE
            . "$1" >/dev/null 2>&1
            case "${CA_CERT:-}" in
            */ca-certificates.crt | */ca-bundle.crt | */tls-ca-bundle.pem) CA_CERT="${SSL_CERT_FILE:-$CA_CERT}" ;;
            esac
            printf "%s" "${CA_CERT:-}"' _ "$security_local" 2>/dev/null)
    fi
    [ -n "$cert" ] || return 1
    printf '%s\n' "$cert"
}

_setup_resolve_gate() {
    case "${SETUP_CHOICE:-}" in
    1) SETUP_MODE=public ;;
    2) SETUP_MODE=internal ;;
    3) SETUP_MODE=external ;;
    *) SETUP_MODE=$(_dotfiles_setup_mode) || SETUP_MODE="" ;; # verbose path: the menu saved it
    esac
    SETUP_GATE_LEVEL=notice
    if [ "$SETUP_MODE" = public ]; then SETUP_GATE_LEVEL=critical; fi
}

# Trust this repo's mise.toml and nothing else (#2674): mise shims (sops, age) read
# the config of the cwd, so inside the repo they stop at an untrusted one.
_setup_trust_mise() {
    type -P mise >/dev/null || return 0
    (cd "$HOME" && mise trust "${DOTFILES_DIR}/mise.toml" </dev/null) ||
        ux_warning "mise trust 실패 — 직접 실행: mise trust ${DOTFILES_DIR}/mise.toml"
}

# Print the tool's path, or fail. `mise which` runs from $HOME: inside the repo
# an untrusted mise.toml could prompt.
_setup_find_tool() {
    local found
    _setup_extend_path
    if type -P "$1"; then return 0; fi
    type -P mise >/dev/null || return 1
    found=$(cd "$HOME" && mise which "$1" </dev/null 2>/dev/null) || return 1
    [ -n "$found" ] || return 1
    PATH="$PATH:${found%/*}"
    export PATH
    printf '%s\n' "$found"
}

_setup_has_locale() {
    locale -a 2>/dev/null | grep -Eqi "^${1%%.*}\.utf-?8$"
}

# Print the install command of a system package for this PC's package manager.
_setup_pkg_cmd() {
    # certutil's package has another name outside Debian (#2709).
    local rpm="$1" other="$1"
    if [ "$1" = libnss3-tools ]; then rpm=nss-tools other=nss; fi
    if type -P apt-get >/dev/null; then
        printf 'sudo apt install -y %s\n' "$1"
    elif type -P dnf >/dev/null; then
        printf 'sudo dnf install -y %s\n' "$rpm"
    elif type -P yum >/dev/null; then
        printf 'sudo yum install -y %s\n' "$rpm"
    elif type -P pacman >/dev/null; then
        printf 'sudo pacman -S --noconfirm %s\n' "$other"
    elif type -P brew >/dev/null; then
        printf 'brew install %s\n' "$other"
    else
        printf 'sudo apt install -y %s\n' "$1"
    fi
}

_setup_locale_cmd() {
    printf 'sudo apt install -y locales && sudo locale-gen %s\n' "$1"
}

_setup_install_mise() {
    # shellcheck source=shell-common/tools/custom/lib/install_helpers.sh
    . "${DOTFILES_DIR}/shell-common/tools/custom/lib/install_helpers.sh" &&
        run_remote_installer https://mise.run
}

_setup_install_uv() {
    "${DOTFILES_DIR}/shell-common/tools/custom/install_uv.sh" --yes
}

_setup_install_sops_age() {
    "${DOTFILES_DIR}/shell-common/tools/custom/install_sops_age.sh"
}

# Install the missing pkg rows with apt (#2652) and generate the missing locale
# (#2665). Never call it through step_run: the sudo prompt would go to the log.
# Always returns 0, because whatever is still missing is reported by
# _setup_prereq_check right after.
_setup_install_apt_prereqs() {
    local name kind arg manual pkgs=() locales=()
    if [ ! -t 0 ] || ! type -P apt-get >/dev/null || ! type -P sudo >/dev/null; then return 0; fi
    while IFS='|' read -r name kind arg manual; do
        case "$kind" in
        pkg) if ! _setup_find_tool "$name" >/dev/null; then pkgs+=("$arg"); fi ;;
        locale) if ! _setup_has_locale "$name"; then locales+=("$name"); fi ;;
        esac
    done < <(_setup_prereq_table)
    if [ ${#locales[@]} -gt 0 ]; then pkgs+=(locales); fi # has locale-gen
    if [ ${#pkgs[@]} -eq 0 ]; then return 0; fi
    ux_info "apt 패키지 설치 (sudo 암호를 물을 수 있습니다): ${pkgs[*]}"
    if ! sudo true; then # ask once: no sudo rights must not prompt per command
        ux_warning "sudo 인증 실패 — 아래 안내의 명령으로 직접 설치하세요"
        return 0
    fi
    sudo apt-get update || ux_warning "apt-get update 실패 (계속 진행)"
    if ! sudo apt-get install -y "${pkgs[@]}"; then
        # One package apt cannot provide (gh on focal) must not block the rest.
        for arg in "${pkgs[@]}"; do
            sudo apt-get install -y "$arg" ||
                ux_warning "$arg 설치 실패 — 아래 안내의 명령으로 직접 설치하세요"
        done
    fi
    for name in ${locales[@]+"${locales[@]}"}; do
        # Debian's locale-gen ignores the argument and reads /etc/locale.gen.
        sudo sed -i "s/^# *${name//./\\.} /$name /" /etc/locale.gen || true
        sudo locale-gen "$name" ||
            ux_warning "$name 생성 실패 — 아래 안내의 명령으로 직접 생성하세요"
    done
}

# Prints every missing item at once (F-5): SETUP_FIXES holds one
# "<name>: <command>" per item, whatever was not fixed by an auto install. An
# item whose auto install ran and failed says so (#2668).
_setup_prereq_check() {
    local name kind arg manual tried="" failed=""
    SETUP_FIXES=()
    while IFS='|' read -r name kind arg manual; do
        case "$kind" in
        locale)
            if ! _setup_has_locale "$name"; then
                SETUP_FIXES+=("$name: $(_setup_locale_cmd "$name")")
            fi
            ;;
        pkg)
            if ! _setup_find_tool "$name" >/dev/null; then
                SETUP_FIXES+=("$name: $(_setup_pkg_cmd "$arg")")
            fi
            ;;
        auto)
            if _setup_find_tool "$name" >/dev/null; then continue; fi
            # sops and age share one installer: do not retry it for the second row.
            if [ "$SETUP_MODE" != internal ] && [[ " $tried " != *" $arg "* ]]; then
                tried+=" $arg"
                ux_info "$name 자동 설치"
                _setup_with_network "$arg" || true
                if _setup_find_tool "$name" >/dev/null; then continue; fi
            fi
            if [[ " $tried " == *" $arg "* ]]; then
                failed+="${failed:+, }$name"
                SETUP_FIXES+=("자동 설치 실패 — $name: $manual")
            else
                SETUP_FIXES+=("$name: $manual")
            fi
            ;;
        esac
    done < <(_setup_prereq_table)
    _setup_trust_mise
    STEP_NOTE="${failed:+자동 설치 실패: $failed}"
    [ ${#SETUP_FIXES[@]} -eq 0 ]
}

# Never prints the token. `gh auth status` is the fallback for a gh without
# `auth token`; no version gate on purpose (#2343 open question).
_setup_gh_logged_in() {
    gh auth token >/dev/null 2>&1 </dev/null || gh auth status >/dev/null 2>&1 </dev/null
}

# Same path as _senv_key_file (tools/integrations/sops.sh), which needs an
# interactive shell to load.
_setup_age_key_file() {
    printf '%s\n' "${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
}

# Not done yet is normal on a new PC, so the notice line names what is missing and
# _setup_next_steps prints the commands (#2701). A critical gate never gets that
# far and stops before ~/.bashrc is linked, so its commands are printed here and
# load senv themselves.
_setup_auth_check() {
    SETUP_FIXES=()
    SETUP_NEED_GH=0
    SETUP_NEED_AGE=0
    if ! _setup_find_tool gh >/dev/null || ! _setup_gh_logged_in; then SETUP_NEED_GH=1; fi
    if [ ! -s "$(_setup_age_key_file)" ]; then SETUP_NEED_AGE=1; fi
    if [ "$SETUP_NEED_GH$SETUP_NEED_AGE" = 00 ]; then return 0; fi
    if [ "$SETUP_GATE_LEVEL" = critical ]; then
        if [ "$SETUP_NEED_GH" = 1 ]; then SETUP_FIXES+=("gh 로그인: gh auth login --insecure-storage"); fi
        if [ "$SETUP_NEED_AGE" = 1 ]; then
            SETUP_FIXES+=("age 키 (vault 에서 설치, passphrase 입력): bash --rcfile $(printf '%q' "${DOTFILES_DIR}/bash/main.bash") -ic 'senv key setup'")
            SETUP_FIXES+=("vault 에서 받을 수 없으면 수동 복사: docs/guide/commands/sops.md")
        fi
        return 1
    fi
    STEP_PENDING=1
    case "$SETUP_NEED_GH$SETUP_NEED_AGE" in
    11) STEP_NOTE="미완료: gh 로그인, age 키" ;;
    10) STEP_NOTE="미완료: gh 로그인" ;;
    01) STEP_NOTE="미완료: age 키" ;;
    esac
    return 1
}

# What is left for the user, in the order it has to be done (#2701): senv exists
# only in a reloaded shell, the vault needs the login, the SSH key the age key.
_setup_next_steps() {
    local n=1 key
    ux_info "다음 할 일 (순서대로)"
    # A notice-level PC can finish without zsh.
    if type -P zsh >/dev/null; then
        ux_numbered 1 "exec zsh   # 새 설정과 PATH 적용 (bash 사용자는 exec bash)"
    else
        ux_numbered 1 "exec bash   # 새 설정과 PATH 적용"
    fi
    if [ "$SETUP_NEED_GH" = 1 ]; then
        if ! _setup_find_tool gh >/dev/null; then
            n=$((n + 1))
            ux_numbered "$n" "$(_setup_pkg_cmd gh)"
        fi
        n=$((n + 1))
        ux_numbered "$n" "gh auth login --insecure-storage"
    fi
    # internal PCs do not auto-install these, and senv stops without them.
    if [ "$SETUP_NEED_AGE$SETUP_NEW_SSH_KEY" != 00 ]; then
        if ! _setup_find_tool age >/dev/null || ! _setup_find_tool sops >/dev/null; then
            n=$((n + 1))
            ux_numbered "$n" "install-sops-age   # senv 에 필요한 age, sops 설치"
        fi
    fi
    if [ "$SETUP_NEED_AGE" = 1 ]; then
        n=$((n + 1))
        ux_numbered "$n" "senv key setup   # vault 에서 age 키 설치 (passphrase 입력)"
        # Whether internal PCs reach the vault is unconfirmed: keep the manual copy.
        if [ "$SETUP_MODE" = internal ]; then
            key=$(_setup_age_key_file)
            ux_bullet_sub "vault 에 접근할 수 없으면: mkdir -p ${key%/*}, 기존 PC 의 keys.txt 를 $key 에 복사, chmod 600 $key (docs/guide/commands/sops.md)"
        fi
    fi
    if [ "$SETUP_NEW_SSH_KEY" = 1 ]; then
        n=$((n + 1))
        ux_numbered "$n" "senv ssh restore   # vault 에서 SSH 키 설치"
        ux_bullet_sub "vault 에 백업이 없으면: $HOME/.ssh/id_ed25519.pub 내용을 GitHub Settings > SSH and GPG keys 에 등록"
    fi
}

# internal PCs never fetch the claude.ai installer (#2343 open question): the
# manual route is printed instead.
_setup_ensure_claude() {
    SETUP_CLAUDE_STATE=present
    if _setup_find_tool claude >/dev/null; then return 0; fi
    if [ "$SETUP_MODE" = internal ]; then
        SETUP_CLAUDE_STATE=manual
        return 1
    fi
    if _setup_with_network "${DOTFILES_DIR}/shell-common/tools/custom/install_claude.sh" --yes && _setup_find_tool claude >/dev/null; then
        SETUP_CLAUDE_STATE=installed
        return 0
    fi
    SETUP_CLAUDE_STATE=failed
    return 1
}

_setup_hint_claude() {
    if [ "$SETUP_CLAUDE_STATE" = manual ]; then
        ux_bullet_sub "internal PC 는 claude.ai 설치 프로그램을 자동으로 실행하지 않습니다"
        ux_bullet_sub "사내 절차로 Claude Code 를 설치한 뒤 ./setup.sh 를 다시 실행하세요"
        ux_bullet_sub "프록시, CA 안내: docs/guide/setup.md"
        return 0
    fi
    ux_bullet_sub "네트워크 확인: curl -I https://claude.ai (curl 이 없으면 $(_setup_pkg_cmd curl))"
    ux_bullet_sub "프록시 확인: echo \$https_proxy, shell-common/env/proxy.local.sh"
    ux_bullet_sub "CA 확인: echo \$SSL_CERT_FILE, shell-common/env/security.local.sh"
}

_setup_claude_next_steps() {
    if [ "$SETUP_CLAUDE_STATE" != installed ]; then return 0; fi
    ux_info "Claude Code 설치 완료: 다른 터미널에서 claude 로 대화하며 나머지 단계를 진행할 수 있습니다"
    ux_info "다중 계정 PC 는 ./setup.sh 가 끝난 뒤 로그인하면 계정 폴더가 준비된 상태에서 시작합니다"
}

# claude/setup.sh skips itself when ~/.claude holds unmigrated data. It exits 0
# for its other callers, so ask for a distinct code and keep it for the summary
# (#2657); 75 so that no failing child command (jq exits 3) can look like a skip.
# FROM_ROOT leaves out its notices about what phase 6 installs anyway (#2681).
_setup_run_claude() {
    local rc=0
    CLAUDE_SETUP_SKIP_RC=75 CLAUDE_SETUP_FROM_ROOT=1 "$@" || rc=$?
    if [ "$rc" -eq 75 ]; then
        SETUP_CLAUDE_SKIPPED=1
        return 0
    fi
    # step_run prints this only for a path command, which this wrapper is not.
    if [ "$rc" -ne 0 ]; then ux_info "상세 재현: bash -x $1"; fi
    return "$rc"
}

_setup_claude_skip_notice() {
    if [ "$SETUP_CLAUDE_SKIPPED" != 1 ]; then return 0; fi
    ux_warning "Claude 설정 미적용: ~/.claude/ 에 이관하지 않은 기존 데이터가 있어 건너뛰었습니다"
    ux_bullet_sub "쉘을 재시작한 뒤 실행: claude-accounts migrate"
    ux_bullet_sub "이어서 다시 실행: ./setup.sh"
}

# Not installed automatically: running that external script is the user's call (#2674).
_setup_omz_notice() {
    if [ -f "$HOME/.oh-my-zsh/oh-my-zsh.sh" ]; then return 0; fi
    ux_info "oh-my-zsh 가 없어 zsh 가 기본 프롬프트로 시작합니다"
    # One command: install_zsh.sh clears the screen, so a second line would be lost.
    ux_bullet_sub "설치 (테마 포함): ./shell-common/tools/custom/install_zsh.sh && ./shell-common/tools/custom/install_p10k.sh"
}

# GIT_TERMINAL_PROMPT / BatchMode: a credential or host-key prompt would wait
# unseen in summary mode. The symlinks step ran before this clone, so its
# skills-map row (source inside the clone) is applied here on a first run.
_setup_clone_skills() {
    local rc=0
    GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes}" \
        _setup_with_network "${DOTFILES_DIR}/claude/plugin/git-clone-skills.sh" || rc=$?
    if [ ! -e "$HOME/.local/bin/skills-map" ]; then
        "${DOTFILES_DIR}/shell-common/tools/custom/symlink-manager.sh" init || rc=$?
    fi
    return "$rc"
}

# restore.sh is add-only and makes no claude call when nothing is missing, so a
# re-run changes no file; it exits 1 when an item is left over. internal PCs
# only get the read-only check: gateway-cli owns ~/.claude/settings.json there
# and restore.sh enables plugins in it (#2343 open question). Every other PC
# restores all enabled accounts, as skills-sync does (#2681).
_setup_restore_plugins() {
    local args=(--all-accounts) rc=0 report n kind item fix first="" retry=0 seen="|" fixes=()
    local rerun="플러그인 복원: ./claude/plugin/restore.sh --all-accounts"
    SETUP_FIXES=("$rerun")
    if [ "$SETUP_MODE" = internal ]; then args=(--check); fi
    # One line per failed item, "<kind><TAB><item>[<TAB><fix>]" (#2668).
    report=$(mktemp "${TMPDIR:-/tmp}/dotfiles-restore-XXXXXX") || report=""
    # claude/setup.sh re-reads the account list; an exported one from an older
    # shell would make restore.sh skip accounts (#2681).
    RESTORE_FAILURE_REPORT="$report" \
        _setup_with_network env -u CLAUDE_ENABLED_ACCOUNTS \
        "${DOTFILES_DIR}/claude/plugin/restore.sh" "${args[@]}" || rc=$?
    if [ -z "$report" ]; then return "$rc"; fi
    while IFS=$'\t' read -r kind item fix; do
        first="${first:-$item}"
        # A permanent failure never heals on a re-run (#2453): show its fix, once,
        # and keep the re-run line only when a transient one is left.
        if [ "$kind" != permanent ]; then
            retry=1
        elif [[ "$seen" != *"|$fix|"* ]]; then
            seen+="$fix|"
            fixes+=("영구 실패 조치: $fix")
        fi
    done <"$report"
    # Every account reports the same item again: count it once.
    n=$(($(cut -f2 "$report" | sort -u | wc -l)))
    rm -f "$report"
    if [ "$n" -gt 0 ]; then
        STEP_NOTE="실패 ${n}건"
        SETUP_FIXES=("첫 실패 항목: $first" ${fixes[@]+"${fixes[@]}"})
        if [ "$retry" = 1 ]; then SETUP_FIXES+=("$rerun"); fi
    fi
    return "$rc"
}
