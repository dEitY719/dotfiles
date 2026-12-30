#!/usr/bin/env bats
# tests/bats/tools/setup_skills_ssot.bats
# Validate scripts/setup-skills-ssot.sh — the workspace-only fan-out that
# composes locally cloned marketplace repos into every non-Claude harness
# (issue #791 / #1376 / #1652, cut over to workspace-only by #1680).

load '../test_helper'

SETUP_SSOT_SCRIPT="${DOTFILES_ROOT}/scripts/setup-skills-ssot.sh"
DIAG_SCRIPT="${DOTFILES_ROOT}/scripts/maintenance/check_codex_skills_budget.py"
UX_LIB_SOURCE="${DOTFILES_ROOT}/shell-common/tools/ux_lib/ux_lib.sh"
# Workspace source enumeration is shared with the Claude Code side (#1652).
SKILL_SOURCES_LIB_SOURCE="${DOTFILES_ROOT}/shell-common/lib/skill_sources.sh"
# main-worktree canonicalization SSOT (#589) — the script reuses it to widen
# the legacy-link match to the main checkout when run from a worktree (#1732).
DOTFILES_ROOT_LIB_SOURCE="${DOTFILES_ROOT}/shell-common/lib/dotfiles_root.sh"

setup() {
    setup_isolated_home

    # Build a minimal dotfiles fixture under TEST_TEMP_HOME so the
    # script can be invoked without touching the real dotfiles tree.
    FIXTURE_DOTFILES="${TEST_TEMP_HOME}/fixture-dotfiles"
    FIXTURE_HOME="${TEST_TEMP_HOME}/fixture-home"
    # Since #1680 the only skill source is the workspace, so the baseline
    # alpha/beta/gamma fixtures live in a clone under the default root.
    BASE_REPO="${FIXTURE_HOME}/para/project/skills/base-skills"
    mkdir -p \
        "${FIXTURE_DOTFILES}/scripts" \
        "${BASE_REPO}/skills/alpha" \
        "${BASE_REPO}/skills/beta" \
        "${BASE_REPO}/skills/gamma" \
        "${FIXTURE_DOTFILES}/shell-common/tools/ux_lib" \
        "${FIXTURE_DOTFILES}/shell-common/lib" \
        "${FIXTURE_HOME}/.codex/skills"

    cp "$SETUP_SSOT_SCRIPT" "${FIXTURE_DOTFILES}/scripts/setup-skills-ssot.sh"
    cp "$UX_LIB_SOURCE" "${FIXTURE_DOTFILES}/shell-common/tools/ux_lib/ux_lib.sh"
    cp "$SKILL_SOURCES_LIB_SOURCE" \
        "${FIXTURE_DOTFILES}/shell-common/lib/skill_sources.sh"
    cp "$DOTFILES_ROOT_LIB_SOURCE" \
        "${FIXTURE_DOTFILES}/shell-common/lib/dotfiles_root.sh"

    for s in alpha beta gamma; do
        cat > "${BASE_REPO}/skills/${s}/SKILL.md" <<EOF
---
name: ${s}
description: stub description for ${s}
---
EOF
    done

    export FIXTURE_DOTFILES FIXTURE_HOME BASE_REPO
}

# Provision the opencode + gemini config dirs so the script's CLI-presence
# guards (`[ -d ~/.config/opencode ]` / `[ -d ~/.gemini ]`) light up. Each
# test that exercises the entry-level synthesis calls this helper to set
# the initial layout (real-dir, dir-symlink, or absent skills/ subdir).
seed_opencode_home() {
    mkdir -p "${FIXTURE_HOME}/.config/opencode"
}
seed_gemini_home() {
    mkdir -p "${FIXTURE_HOME}/.gemini"
}
# Hermes (#1829) is wired through `skills.external_dirs` via the `hermes`
# CLI. The stub below stands in for it (the real one must never run under
# test): it keeps the list as JSON in ~/.hermes/external_dirs.json, answers
# `config get` in the real CLI's YAML shape with a stray stderr warning, and
# logs how many links were left in skills/dotfiles at each `config set`.
seed_hermes_home() {
    mkdir -p "${FIXTURE_HOME}/.hermes" "${TEST_TEMP_HOME}/fake-bin"
    cat > "${TEST_TEMP_HOME}/fake-bin/hermes" <<'STUB'
#!/bin/bash
store="$HOME/.hermes/external_dirs.json"
# Real hermes prints a source-update traceback on stderr per call yet exits 0.
[ -z "${HERMES_STUB_NOISE:-}" ] || echo "Traceback (most recent call last): stub-noise" >&2
[ "$1 $3" = "config skills.external_dirs" ] || exit 2
case "$2" in
    get)
        echo "⚠ install out of sync (stub)" >&2
        [ -f "$store" ] || { echo "Config key not set: $3" >&2; exit 1; }
        python3 -c 'import json,sys; [print("  - " + p) for p in json.load(open(sys.argv[1]))]' "$store"
        ;;
    set)
        [ -z "${HERMES_STUB_SET_FAIL:-}" ] || exit 1
        find "$HOME/.hermes/skills/dotfiles" -type l 2>/dev/null | wc -l \
            >> "$HOME/.hermes/set-calls.log"
        printf '%s' "$4" > "$store"
        ;;
    *) exit 2 ;;
esac
STUB
    chmod +x "${TEST_TEMP_HOME}/fake-bin/hermes"
}
# Portable per-file `stat` snapshot (GNU `-c` first, BSD `-f` fallback —
# same try-GNU-then-BSD idiom as shell-common/functions/file_cleanup.sh).
# A combined `xargs stat -c ...` call fails outright on macOS/BSD stat,
# and with its stderr suppressed both the before/after snapshots would
# collapse to the same empty string — silently defeating the comparison
# instead of failing loudly (agy review, PR #1383).
_stat_snapshot() {
    local f
    while IFS= read -r -d '' f; do
        stat -c '%n %s %Y %a' "$f" 2>/dev/null || stat -f '%N %z %m %OLp' "$f" 2>/dev/null
    done
}

teardown() {
    teardown_isolated_home
}

# $1 (optional) — the checkout to run the script from; defaults to the
# fixture dotfiles tree. The worktree test (#1732) passes its linked
# worktree instead of re-declaring the invocation.
run_setup() {
    HOME="$FIXTURE_HOME" PATH="${TEST_TEMP_HOME}/fake-bin:${PATH}" run bash "${1:-$FIXTURE_DOTFILES}/scripts/setup-skills-ssot.sh"
}

# --- Codex fan-out ---

@test "every workspace skill is symlinked into ~/.codex/skills" {
    run_setup
    assert_success

    for s in alpha beta gamma; do
        local target="${FIXTURE_HOME}/.codex/skills/${s}"
        [ -L "$target" ]
        local resolved
        resolved="$(readlink -f "$target")"
        [ "$resolved" = "$(readlink -f "${BASE_REPO}/skills/${s}")" ]
    done
}

# #1680 removed the .codex-allowlist gate along with the dotfiles SSOT that
# held the file. Nothing may reintroduce a silent per-skill filter.
@test "no allowlist gate survives the workspace cutover (#1680)" {
    run grep -n -e "codex-allowlist" -e "codex_skill_is_allowed" \
        "${FIXTURE_DOTFILES}/scripts/setup-skills-ssot.sh"
    assert_failure
}

# --- Diagnostic script ---

@test "check_codex_skills_budget: reports under-budget and exits 0" {
    run python3 "$DIAG_SCRIPT" \
        --skills-dir "${BASE_REPO}/skills" \
        --budget 1000
    assert_success
    assert_output --regexp 'Skills: +3'
    assert_output --partial "Within budget"
}

@test "check_codex_skills_budget: flags over-budget and exits 1" {
    run python3 "$DIAG_SCRIPT" \
        --skills-dir "${BASE_REPO}/skills" \
        --budget 5
    [ "$status" -eq 1 ]
    assert_output --partial "exceed budget"
    # #1680 retired the .codex-allowlist escape hatch; the advice must not
    # point at a mechanism that no longer exists.
    refute_output --partial ".codex-allowlist"
}

@test "check_codex_skills_budget: no --skills-dir scans the workspace (#1680)" {
    WORKSPACE_ROOT="${FIXTURE_HOME}/para/project/skills" \
        run python3 "$DIAG_SCRIPT" --budget 1000
    assert_success
    assert_output --regexp 'Skills: +3'
    assert_output --partial "para/project/skills"
}

@test "check_codex_skills_budget: default root follows the monorepo plugins/ dir (#2533 F-3)" {
    local root="${FIXTURE_HOME}/para/project/skills"
    HOME="$FIXTURE_HOME" run python3 "$DIAG_SCRIPT" --budget 1000
    assert_output --regexp 'Skills: +3'
    mkdir -p "${root}/plugins"
    mv "$BASE_REPO" "${root}/plugins/"
    HOME="$FIXTURE_HOME" run python3 "$DIAG_SCRIPT" --budget 1000
    assert_success
    assert_output --regexp 'Skills: +3'
    assert_output --partial "skills/plugins"
}

# ---------------------------------------------------------------------
# issue #791 — OpenCode / Gemini entry-level 합성
# 이전 디렉토리-단위 symlink 를 entry-level 합성 디렉토리로 변환.
# ---------------------------------------------------------------------

@test "opencode: fresh install creates entry-level synthesis directory (#791)" {
    seed_opencode_home

    run_setup
    assert_success

    local oc_dir="${FIXTURE_HOME}/.config/opencode/skills"
    [ -d "$oc_dir" ] && [ ! -L "$oc_dir" ]
    for s in alpha beta gamma; do
        [ -L "${oc_dir}/${s}" ]
        [ "$(readlink -f "${oc_dir}/${s}")" = "$(readlink -f "${BASE_REPO}/skills/${s}")" ]
    done
}

@test "gemini: legacy ~/.gemini/skills symlinks are cleaned up and dir removed (#1787)" {
    seed_gemini_home
    local g_dir="${FIXTURE_HOME}/.gemini/skills"
    mkdir -p "$g_dir"
    ln -s "${BASE_REPO}/skills/alpha" "${g_dir}/alpha"
    ln -s "${BASE_REPO}/skills/beta" "${g_dir}/beta"

    run_setup
    assert_success

    [ ! -e "$g_dir" ]
}

@test "opencode: legacy dir-symlink migrates to entry-level synthesis (#791)" {
    seed_opencode_home
    # Pre-state: the legacy directory symlink into the dotfiles SSOT that
    # #1680 deleted — i.e. a dangling link, which holds no user data.
    ln -s "${FIXTURE_DOTFILES}/claude/skills" \
        "${FIXTURE_HOME}/.config/opencode/skills"
    [ -L "${FIXTURE_HOME}/.config/opencode/skills" ]

    run_setup
    assert_success
    assert_output --partial "[opencode] legacy dir-symlink"

    local oc_dir="${FIXTURE_HOME}/.config/opencode/skills"
    [ ! -L "$oc_dir" ]
    [ -d "$oc_dir" ]
    for s in alpha beta gamma; do
        [ -L "${oc_dir}/${s}" ]
    done
}

@test "opencode: synthesis is idempotent on re-run (#791)" {
    seed_opencode_home

    run_setup
    assert_success
    local before
    before="$(ls -la "${FIXTURE_HOME}/.config/opencode/skills")"

    run_setup
    assert_success
    local after
    after="$(ls -la "${FIXTURE_HOME}/.config/opencode/skills")"

    [ "$before" = "$after" ]
}

@test "hermes: config dir absent is a non-fatal warn + skip (#1376)" {
    # No seed_hermes_home — ~/.hermes does not exist.
    run_setup
    assert_success
    assert_output --partial "Hermes 설정 디렉토리가 없습니다"
    [ ! -e "${FIXTURE_HOME}/.hermes" ]
}

@test "opencode: stale entry whose source vanished gets pruned (#791)" {
    seed_opencode_home

    run_setup
    assert_success
    [ -L "${FIXTURE_HOME}/.config/opencode/skills/beta" ]

    # Remove `beta` from the SSOT, then re-run. The stale entry under
    # opencode must be cleaned up.
    rm -rf "${BASE_REPO}/skills/beta"

    run_setup
    assert_success
    [ ! -e "${FIXTURE_HOME}/.config/opencode/skills/beta" ]
    # Other skills still present.
    [ -L "${FIXTURE_HOME}/.config/opencode/skills/alpha" ]
    [ -L "${FIXTURE_HOME}/.config/opencode/skills/gamma" ]
}
# ---------------------------------------------------------------------
# issue #1829 — Hermes 는 symlink 합성 대신 skills.external_dirs 로 연결
# `hermes` 는 stub 이다(seed_hermes_home): external_dirs 를 JSON 파일에 저장하고
# `config get` 은 실제 CLI 처럼 YAML 리스트(`  - /path`) + stderr 경고를 낸다.
# 값이 없으면 실제 CLI 와 같이 "Config key not set" + rc 1.
# ---------------------------------------------------------------------

# stub 저장소의 external_dirs 를 한 줄씩 출력한다.
hermes_dirs() {
    python3 -c 'import json,sys; [print(p) for p in json.load(open(sys.argv[1]))]' \
        "${FIXTURE_HOME}/.hermes/external_dirs.json"
}

@test "hermes: first run registers each workspace repo's skills/ in external_dirs (#1829)" {
    seed_hermes_home
    seed_workspace_skill "$(default_workspace_root)" "packaging-skills" "delta"

    run_setup
    assert_success

    run hermes_dirs
    assert_output "${BASE_REPO}/skills
$(default_workspace_root)/packaging-skills/skills"
    # symlink 합성은 더 이상 하지 않는다.
    [ ! -e "${FIXTURE_HOME}/.hermes/skills/dotfiles" ]
}

@test "hermes: stderr noise from a successful hermes call is not surfaced" {
    seed_hermes_home

    HERMES_STUB_NOISE=1 run_setup
    assert_success
    refute_output --partial "Traceback"
    refute_output --partial "install out of sync"
    assert_output --partial "[hermes] skills.external_dirs 갱신"
}

@test "hermes: re-run is idempotent (#1829)" {
    seed_hermes_home

    run_setup
    assert_success
    local before
    before="$(cat "${FIXTURE_HOME}/.hermes/external_dirs.json")"

    run_setup
    assert_success
    [ "$before" = "$(cat "${FIXTURE_HOME}/.hermes/external_dirs.json")" ]
}

@test "hermes: entries outside the workspace are preserved, stale workspace ones replaced (#1829)" {
    seed_hermes_home
    printf '["/opt/my-skills", "%s/gone-skills/skills"]' "$(default_workspace_root)" \
        > "${FIXTURE_HOME}/.hermes/external_dirs.json"

    run_setup
    assert_success

    run hermes_dirs
    assert_output "/opt/my-skills
${BASE_REPO}/skills"
}

@test "hermes: managed links are removed before config set; user link kept + warned (#1829)" {
    seed_hermes_home
    local h_dir="${FIXTURE_HOME}/.hermes/skills/dotfiles"
    mkdir -p "$h_dir" "${TEST_TEMP_HOME}/elsewhere/mine"
    ln -s "${BASE_REPO}/skills/alpha" "${h_dir}/alpha"
    ln -s "${BASE_REPO}/skills/alpha" "${h_dir}/base-skills__alpha"   # 찌꺼기
    ln -s "$(default_workspace_root)/gone-skills/skills/x" "${h_dir}/x"   # 끊어진 관리 링크
    ln -s "${TEST_TEMP_HOME}/elsewhere/mine" "${h_dir}/mine"

    run_setup
    assert_success
    assert_output --partial "[hermes] 사용자 symlink 보존"

    [ ! -L "${h_dir}/alpha" ]
    [ ! -L "${h_dir}/base-skills__alpha" ]
    [ ! -L "${h_dir}/x" ]
    [ -L "${h_dir}/mine" ]
    # config set 시점에 남아 있던 링크는 사용자 링크 1개뿐 (정리 → 등록 순서).
    [ "$(cat "${FIXTURE_HOME}/.hermes/set-calls.log")" = "1" ]
}

@test "hermes: empty link dir is removed after cleanup (#1829)" {
    seed_hermes_home
    local h_dir="${FIXTURE_HOME}/.hermes/skills/dotfiles"
    mkdir -p "$h_dir"
    ln -s "${BASE_REPO}/skills/alpha" "${h_dir}/alpha"

    run_setup
    assert_success
    [ ! -e "$h_dir" ]
    [ -d "${FIXTURE_HOME}/.hermes/skills" ]
}

@test "hermes: legacy dir-symlink is removed (#1376, #1829)" {
    seed_hermes_home
    mkdir -p "${FIXTURE_HOME}/.hermes/skills"
    # Dangling — the #1680 cutover removed the target.
    ln -s "${FIXTURE_DOTFILES}/claude/skills" "${FIXTURE_HOME}/.hermes/skills/dotfiles"

    run_setup
    assert_success
    [ ! -e "${FIXTURE_HOME}/.hermes/skills/dotfiles" ]
    [ ! -L "${FIXTURE_HOME}/.hermes/skills/dotfiles" ]
}

@test "hermes: user dir-symlink is preserved + warned (#1376, #1829)" {
    seed_hermes_home
    mkdir -p "${FIXTURE_HOME}/.hermes/skills" "${TEST_TEMP_HOME}/elsewhere-hermes/skills"
    ln -s "${TEST_TEMP_HOME}/elsewhere-hermes/skills" "${FIXTURE_HOME}/.hermes/skills/dotfiles"

    run_setup
    assert_success
    assert_output --partial "[hermes] 사용자 symlink"
    [ "$(readlink "${FIXTURE_HOME}/.hermes/skills/dotfiles")" \
        = "${TEST_TEMP_HOME}/elsewhere-hermes/skills" ]
}

@test "hermes: hub metadata and category dirs are left untouched (#1376 NF-1)" {
    seed_hermes_home
    local hs="${FIXTURE_HOME}/.hermes/skills"
    mkdir -p "${hs}/.hub" "${hs}/github/gh-helper" "${hs}/productivity"
    printf 'gh-helper:deadbeef\n' > "${hs}/.bundled_manifest"
    printf 'audit\n' > "${hs}/.hub/audit.log"
    printf 'stub\n' > "${hs}/github/gh-helper/SKILL.md"

    local before
    before="$(cd "$hs" && find . -print0 | LC_ALL=C sort -z | _stat_snapshot)"

    run_setup
    assert_success
    [ "$before" = "$(cd "$hs" && find . -print0 | LC_ALL=C sort -z | _stat_snapshot)" ]
}

@test "hermes: missing hermes binary is an info skip, not a warning (#1829, #2709 AC-3)" {
    seed_hermes_home
    rm -f "${TEST_TEMP_HOME}/fake-bin/hermes"
    mkdir -p "${FIXTURE_HOME}/.hermes/skills/dotfiles"
    ln -s "${BASE_REPO}/skills/alpha" "${FIXTURE_HOME}/.hermes/skills/dotfiles/alpha"

    HOME="$FIXTURE_HOME" PATH="/usr/bin:/bin" \
        run bash "${FIXTURE_DOTFILES}/scripts/setup-skills-ssot.sh"
    assert_success
    assert_output --partial "[hermes] hermes 명령을 찾지 못했습니다"
    refute_line --regexp "⚠.*\[hermes\]"
    # 등록할 수 없으면 기존 링크도 건드리지 않는다.
    [ -L "${FIXTURE_HOME}/.hermes/skills/dotfiles/alpha" ]
}

@test "hermes: failing config set is a non-fatal warn (#1829)" {
    seed_hermes_home

    HERMES_STUB_SET_FAIL=1 run_setup
    assert_success
    assert_output --partial "[hermes] skills.external_dirs 저장 실패"
    [ ! -e "${FIXTURE_HOME}/.hermes/external_dirs.json" ]
    # 정리된 링크는 되살아나 스킬이 사라지지 않는다 (agy, PR #1830).
    [ -L "${FIXTURE_HOME}/.hermes/skills/dotfiles/alpha" ]
}

@test "hermes: cross-repo duplicate skill name warns with both paths (#1829)" {
    seed_hermes_home
    seed_workspace_skill "$(default_workspace_root)" "packaging-skills" "alpha"

    run_setup
    assert_success
    assert_output --partial "[hermes] 스킬 이름 중복"
    assert_output --partial "${BASE_REPO}/skills/alpha"
    assert_output --partial "$(default_workspace_root)/packaging-skills/skills/alpha"
}

# ---------------------------------------------------------------------
# issue #1652 / #1680 — 워크스페이스 루트 스캔이 유일한 소스
# 로컬에 clone 된 marketplace repo 들
# (${WORKSPACE_ROOT}/<repo>/skills/<skill>/SKILL.md) 이 소스 전부다.
# 열거 규칙 자체의 SSOT 는 shell-common/lib/skill_sources.sh 이고,
# Claude Code 계정은 플러그인 전용이라 합성하지 않는다 — 예전 flat 링크
# 정리 커버리지는 claude_prune_workspace_skills.bats.
# ---------------------------------------------------------------------

# Seed a workspace repo under the given root.
# Usage: seed_workspace_skill <workspace_root> <repo> <skill> [<skill>...]
seed_workspace_skill() {
    local root="$1" repo="$2"
    shift 2
    local skill
    for skill in "$@"; do
        mkdir -p "${root}/${repo}/skills/${skill}"
        cat > "${root}/${repo}/skills/${skill}/SKILL.md" <<EOF
---
name: ${skill}
description: workspace stub for ${repo}/${skill}
---
EOF
    done
}

# The default workspace root the script derives from \$HOME (F-1).
default_workspace_root() {
    printf '%s\n' "${FIXTURE_HOME}/para/project/skills"
}

run_setup_with_workspace() {
    WORKSPACE_ROOT="$1" HOME="$FIXTURE_HOME" PATH="${TEST_TEMP_HOME}/fake-bin:${PATH}" \
        run bash "${FIXTURE_DOTFILES}/scripts/setup-skills-ssot.sh"
}

@test "workspace: default root ~/para/project/skills is scanned (#1652 F-1)" {
    seed_opencode_home
    seed_workspace_skill "$(default_workspace_root)" "packaging-skills" "delta" "epsilon"

    run_setup
    assert_success

    local oc_dir="${FIXTURE_HOME}/.config/opencode/skills"
    for s in delta epsilon; do
        [ -L "${oc_dir}/${s}" ]
        [ "$(readlink -f "${oc_dir}/${s}")" \
            = "$(readlink -f "$(default_workspace_root)/packaging-skills/skills/${s}")" ]
    done
}

@test "workspace: every repo under the root is scanned (#1652 F-2)" {
    seed_opencode_home
    seed_workspace_skill "$(default_workspace_root)" "packaging-skills" "delta"

    run_setup
    assert_success

    local oc_dir="${FIXTURE_HOME}/.config/opencode/skills"
    # Both workspace repos are represented at once.
    for s in alpha beta gamma; do
        [ -L "${oc_dir}/${s}" ]
        [ "$(readlink -f "${oc_dir}/${s}")" \
            = "$(readlink -f "${BASE_REPO}/skills/${s}")" ]
    done
    [ -L "${oc_dir}/delta" ]
}

@test "workspace: skills reach every harness including codex (#1652 F-4, #1787)" {
    seed_opencode_home
    seed_agy_home
    seed_hermes_home
    seed_workspace_skill "$(default_workspace_root)" "packaging-skills" "delta"

    run_setup
    assert_success

    [ -L "${FIXTURE_HOME}/.config/opencode/skills/delta" ]
    [ -L "${FIXTURE_HOME}/.gemini/config/skills/delta" ]
    grep -qF "packaging-skills/skills" "${FIXTURE_HOME}/.hermes/external_dirs.json"
    [ -L "${FIXTURE_HOME}/.codex/skills/delta" ]
}

@test "workspace: WORKSPACE_ROOT env var overrides the default path (#1652 F-3)" {
    seed_opencode_home
    local custom="${TEST_TEMP_HOME}/custom-workspace"
    seed_workspace_skill "$custom" "other-skills" "zeta"
    # The default location holds a different skill — it must NOT be used.
    seed_workspace_skill "$(default_workspace_root)" "packaging-skills" "delta"

    run_setup_with_workspace "$custom"
    assert_success

    local oc_dir="${FIXTURE_HOME}/.config/opencode/skills"
    [ -L "${oc_dir}/zeta" ]
    [ ! -e "${oc_dir}/delta" ]
}

# With the dotfiles SSOT gone (#1680) an absent workspace means there is
# nothing to link. The script must say so and stop — NOT fall through to the
# fan-out, whose stale-prune would then wipe every entry already composed.
@test "workspace: absent root skips the fan-out instead of pruning it (#1680)" {
    seed_opencode_home
    # Compose once from a real workspace, then take the workspace away.
    run_setup
    assert_success
    [ -L "${FIXTURE_HOME}/.config/opencode/skills/alpha" ]

    rm -rf "${FIXTURE_HOME}/para"
    [ ! -d "$(default_workspace_root)" ]

    run_setup
    assert_success
    refute_output --partial "No such file"
    assert_output --partial "skill 소스가 없습니다"

    # Previously composed entries survive untouched.
    for s in alpha beta gamma; do
        [ -L "${FIXTURE_HOME}/.config/opencode/skills/${s}" ]
    done
}

@test "workspace: repo without a skills/ dir is skipped silently (#1652 Error Case 2)" {
    seed_opencode_home
    local ws
    ws="$(default_workspace_root)"
    mkdir -p "${ws}/not-a-skill-repo/docs"
    printf 'readme\n' > "${ws}/not-a-skill-repo/README.md"
    seed_workspace_skill "$ws" "packaging-skills" "delta"

    run_setup
    assert_success

    [ -L "${FIXTURE_HOME}/.config/opencode/skills/delta" ]
    [ ! -e "${FIXTURE_HOME}/.config/opencode/skills/not-a-skill-repo" ]
    [ ! -e "${FIXTURE_HOME}/.config/opencode/skills/docs" ]
}

@test "workspace: skills/ entry without SKILL.md is not a source (#1652 F-1)" {
    seed_opencode_home
    local ws
    ws="$(default_workspace_root)"
    seed_workspace_skill "$ws" "packaging-skills" "delta"
    # A stray directory under skills/ that is not a skill.
    mkdir -p "${ws}/packaging-skills/skills/_shared"
    printf 'notes\n' > "${ws}/packaging-skills/skills/_shared/NOTES.md"

    run_setup
    assert_success

    [ -L "${FIXTURE_HOME}/.config/opencode/skills/delta" ]
    [ ! -e "${FIXTURE_HOME}/.config/opencode/skills/_shared" ]
}

@test "workspace: name collision — bare name to first repo, others get qualified entries (#1652 NF-1, #1746)" {
    seed_opencode_home
    # `alpha` already comes from base-skills, which sorts first.
    seed_workspace_skill "$(default_workspace_root)" "packaging-skills" "alpha"

    run_setup
    assert_success

    [ "$(readlink -f "${FIXTURE_HOME}/.config/opencode/skills/alpha")" \
        = "$(readlink -f "${BASE_REPO}/skills/alpha")" ]
    # The loser is no longer dropped — it is composed under a repo-qualified
    # entry name so both skills stay reachable (#1746).
    [ "$(readlink -f "${FIXTURE_HOME}/.config/opencode/skills/packaging-skills__alpha")" \
        = "$(readlink -f "$(default_workspace_root)/packaging-skills/skills/alpha")" ]
}

@test "workspace: two repos exposing the same skill — both coexist, bare name to first repo (#1652, #1746)" {
    seed_opencode_home
    local ws
    ws="$(default_workspace_root)"
    # Mirrors the real `packaging-skills` + `packaging-skills-feat-1`
    # (a git worktree of the same repo) sitting side by side.
    seed_workspace_skill "$ws" "aaa-skills" "delta"
    seed_workspace_skill "$ws" "zzz-skills" "delta"

    run_setup
    assert_success

    # Glob order is sorted, so the alphabetically first repo keeps the bare
    # name — and the choice must not flip between runs.
    [ "$(readlink -f "${FIXTURE_HOME}/.config/opencode/skills/delta")" \
        = "$(readlink -f "${ws}/aaa-skills/skills/delta")" ]
    [ "$(readlink -f "${FIXTURE_HOME}/.config/opencode/skills/zzz-skills__delta")" \
        = "$(readlink -f "${ws}/zzz-skills/skills/delta")" ]

    run_setup
    assert_success
    [ "$(readlink -f "${FIXTURE_HOME}/.config/opencode/skills/delta")" \
        = "$(readlink -f "${ws}/aaa-skills/skills/delta")" ]
    [ "$(readlink -f "${FIXTURE_HOME}/.config/opencode/skills/zzz-skills__delta")" \
        = "$(readlink -f "${ws}/zzz-skills/skills/delta")" ]
}

# The exact shape #1746 reports: three unrelated repos each shipping `create`.
@test "workspace: a three-way name collision exposes all three skills (#1746)" {
    seed_opencode_home
    local ws
    ws="$(default_workspace_root)"
    seed_workspace_skill "$ws" "gh-issue-skills" "create"
    seed_workspace_skill "$ws" "gh-pr-skills" "create"
    seed_workspace_skill "$ws" "packaging-skills" "create"

    run_setup
    assert_success

    [ "$(readlink -f "${FIXTURE_HOME}/.config/opencode/skills/create")" \
        = "$(readlink -f "${ws}/gh-issue-skills/skills/create")" ]
    [ "$(readlink -f "${FIXTURE_HOME}/.config/opencode/skills/gh-pr-skills__create")" \
        = "$(readlink -f "${ws}/gh-pr-skills/skills/create")" ]
    [ "$(readlink -f "${FIXTURE_HOME}/.config/opencode/skills/packaging-skills__create")" \
        = "$(readlink -f "${ws}/packaging-skills/skills/create")" ]
}

# `__` inside a repo or skill name means <repo>__<skill> is not injective:
# two unrelated sources can qualify to the exact same final entry name
# (agy/codex review, PR #1747 BLOCKER). The later one must be dropped with a
# warning, never silently overwrite the earlier one's symlink.
@test "workspace: a literal '__' collision between qualified names is dropped, not overwritten (#1747)" {
    seed_opencode_home
    local ws
    ws="$(default_workspace_root)"
    # Claim the bare names "Z" and "Y__Z" first so the next two repos both
    # get qualified — and qualify to the identical string "X__Y__Z".
    seed_workspace_skill "$ws" "0-first" "Z"
    seed_workspace_skill "$ws" "1-second" "Y__Z"
    seed_workspace_skill "$ws" "X" "Y__Z"
    seed_workspace_skill "$ws" "X__Y" "Z"

    run_setup
    assert_success
    [[ "$output" == *"합성 엔트리 이름 충돌"* ]]

    [ "$(readlink -f "${FIXTURE_HOME}/.config/opencode/skills/Z")" \
        = "$(readlink -f "${ws}/0-first/skills/Z")" ]
    [ "$(readlink -f "${FIXTURE_HOME}/.config/opencode/skills/Y__Z")" \
        = "$(readlink -f "${ws}/1-second/skills/Y__Z")" ]
    # "X" sorts before "X__Y", so X's Y__Z wins the collision.
    [ "$(readlink -f "${FIXTURE_HOME}/.config/opencode/skills/X__Y__Z")" \
        = "$(readlink -f "${ws}/X/skills/Y__Z")" ]
    # X__Y's Z is dropped entirely — no entry, under any name, points to it.
    # 3 from this fixture (Z, Y__Z, X__Y__Z) + the fixture's own base-skills
    # alpha/beta/gamma (setup(), no collision) = 6, never 7.
    [ "$(find "${FIXTURE_HOME}/.config/opencode/skills" -mindepth 1 -maxdepth 1 -type l | wc -l)" -eq 6 ]
}

@test "workspace: a linked git worktree never shadows its clone (#1652)" {
    seed_opencode_home
    local ws
    ws="$(default_workspace_root)"
    seed_workspace_skill "$ws" "packaging-skills" "delta"
    mkdir -p "${ws}/packaging-skills/.git"
    # A linked worktree of the same repo: `.git` is a file, and the name
    # sorts ahead of the clone under LC_ALL=C ('-' < '/').
    seed_workspace_skill "$ws" "packaging-skills-feat-1" "delta"
    printf 'gitdir: /elsewhere\n' > "${ws}/packaging-skills-feat-1/.git"

    run_setup
    assert_success

    [ "$(readlink -f "${FIXTURE_HOME}/.config/opencode/skills/delta")" \
        = "$(readlink -f "${ws}/packaging-skills/skills/delta")" ]
    # The worktree is filtered out upstream, so there is no real collision to
    # qualify — no `<worktree>__delta` entry may appear (#1746).
    [ ! -e "${FIXTURE_HOME}/.config/opencode/skills/packaging-skills-feat-1__delta" ]
}

@test "workspace: WORKSPACE_ROOT of \$HOME is refused as too broad (#1652 safety)" {
    seed_opencode_home
    seed_workspace_skill "$(default_workspace_root)" "packaging-skills" "delta"

    run_setup_with_workspace "$FIXTURE_HOME"
    assert_success

    # Refused root == no sources == the #1680 skip guard, not a wipe.
    assert_output --partial "skill 소스가 없습니다"
    [ ! -e "${FIXTURE_HOME}/.config/opencode/skills/delta" ]
}

@test "workspace: stale entry is pruned when the repo disappears (#1652 NF-3)" {
    seed_opencode_home
    local ws
    ws="$(default_workspace_root)"
    seed_workspace_skill "$ws" "packaging-skills" "delta"

    run_setup
    assert_success
    [ -L "${FIXTURE_HOME}/.config/opencode/skills/delta" ]

    rm -rf "${ws}/packaging-skills"

    run_setup
    assert_success
    [ ! -e "${FIXTURE_HOME}/.config/opencode/skills/delta" ]
    # The surviving repo's entries are untouched.
    [ -L "${FIXTURE_HOME}/.config/opencode/skills/alpha" ]
}

@test "workspace: codex prunes a workspace skill once its repo is gone (#1652 NF-3)" {
    local ws
    ws="$(default_workspace_root)"
    seed_workspace_skill "$ws" "packaging-skills" "delta"

    run_setup
    assert_success
    [ -L "${FIXTURE_HOME}/.codex/skills/delta" ]

    rm -rf "${ws}/packaging-skills"

    run_setup
    assert_success
    [ ! -e "${FIXTURE_HOME}/.codex/skills/delta" ]
    [ -L "${FIXTURE_HOME}/.codex/skills/alpha" ]
}

# The qualified name has to round-trip through skill_source_path_for, or
# codex's stale prune would delete it on the very next run (#1746).
@test "workspace: codex keeps a qualified entry, then prunes it with its repo (#1746)" {
    local ws
    ws="$(default_workspace_root)"
    seed_workspace_skill "$ws" "aaa-skills" "delta"
    seed_workspace_skill "$ws" "zzz-skills" "delta"

    run_setup
    assert_success
    run_setup
    assert_success
    [ -L "${FIXTURE_HOME}/.codex/skills/zzz-skills__delta" ]

    rm -rf "${ws}/zzz-skills"

    run_setup
    assert_success
    [ ! -e "${FIXTURE_HOME}/.codex/skills/zzz-skills__delta" ]
    [ -L "${FIXTURE_HOME}/.codex/skills/delta" ]
}

# The review-all case (#2389): the collision resolves by a rename, so the
# loser's source still exists and only its mangled name went away. Every
# harness must drop the leftover qualified link, keep the restored bare name
# and the renamed skill, and leave user-made `*__*` links alone.
@test "workspace: a mangled entry is pruned once its collision resolves (#2389)" {
    seed_opencode_home
    seed_hermes_home
    mkdir -p "${FIXTURE_HOME}/.gemini/antigravity-cli"
    export HERMES_STUB_SET_FAIL=1 # hermes falls back to compose (#1829)
    local ws d mangled="gh-verify-skills__review-all"
    ws="$(default_workspace_root)"
    seed_workspace_skill "$ws" "gh-issue-skills" "review-all"
    seed_workspace_skill "$ws" "gh-verify-skills" "review-all"
    local dirs=(
        "${FIXTURE_HOME}/.config/opencode/skills"
        "${FIXTURE_HOME}/.codex/skills"
        "${FIXTURE_HOME}/.gemini/config/skills"
        "${FIXTURE_HOME}/.hermes/skills/dotfiles"
    )

    run_setup
    assert_success
    for d in "${dirs[@]}"; do
        [ -L "${d}/${mangled}" ]
    done
    # User-made links: a `*__*` one outside the workspace in every harness,
    # a managed one whose name does not decompose to its own target's
    # <repo>__<skill> (compose layout), and a codex bare name pointing
    # outside the workspace (the codex refresh branch must keep it).
    mkdir -p "${TEST_TEMP_HOME}/private/thing"
    for d in "${dirs[@]}"; do
        ln -s "${TEST_TEMP_HOME}/private/thing" "${d}/mine__thing"
    done
    ln -s "${BASE_REPO}/skills/alpha" \
        "${FIXTURE_HOME}/.config/opencode/skills/my__alpha"
    rm -f "${FIXTURE_HOME}/.codex/skills/beta"
    ln -s "${TEST_TEMP_HOME}/private/thing" "${FIXTURE_HOME}/.codex/skills/beta"

    mv "${ws}/gh-issue-skills/skills/review-all" \
        "${ws}/gh-issue-skills/skills/issue-review-all"

    run_setup
    assert_success
    for d in "${dirs[@]}"; do
        [ ! -L "${d}/${mangled}" ]
        [ "$(readlink -f "${d}/review-all")" \
            = "$(readlink -f "${ws}/gh-verify-skills/skills/review-all")" ]
        [ -L "${d}/issue-review-all" ]
        [ -L "${d}/mine__thing" ]
    done
    [ -L "${FIXTURE_HOME}/.config/opencode/skills/my__alpha" ]
    [ "$(readlink "${FIXTURE_HOME}/.codex/skills/beta")" \
        = "${TEST_TEMP_HOME}/private/thing" ]
}

@test "workspace: SKILL.md edits are live through the composed link (#1652 NF-2)" {
    seed_opencode_home
    local ws
    ws="$(default_workspace_root)"
    seed_workspace_skill "$ws" "packaging-skills" "delta"

    run_setup
    assert_success

    # Edit the source in place — no re-install, no re-run.
    printf 'EDITED-IN-WORKSPACE\n' \
        >> "${ws}/packaging-skills/skills/delta/SKILL.md"

    run grep -q 'EDITED-IN-WORKSPACE' \
        "${FIXTURE_HOME}/.config/opencode/skills/delta/SKILL.md"
    assert_success
}

@test "workspace: synthesis stays idempotent with a workspace present (#1652)" {
    seed_opencode_home
    seed_workspace_skill "$(default_workspace_root)" "packaging-skills" "delta"

    run_setup
    assert_success
    local before
    before="$(ls -la "${FIXTURE_HOME}/.config/opencode/skills")"

    run_setup
    assert_success
    local after
    after="$(ls -la "${FIXTURE_HOME}/.config/opencode/skills")"

    [ "$before" = "$after" ]
}


# ---------------------------------------------------------------------
# issue #1732 — entry-level stale symlink cleanup
# PR #1729 taught the *directory-level* migration to recognize a broken
# link into the deleted `dotfiles/claude/skills` SSOT (#1680), but the
# *entry-level* loops kept classifying such a link as user data. Two
# distinct symptoms follow: an entry whose name still has a live source
# is never replaced (the skill stays hidden), and an entry whose name no
# longer exists anywhere is never pruned (dead links accumulate).
# ---------------------------------------------------------------------

# Seed the composed dir, then inject the legacy links the #1680 cutover
# stranded there. Two shapes: `alpha` collides with a live source (hidden
# skill), `legacy-orphan` has no source at all (dead link).
seed_legacy_entries() {
    local dir="$1"
    rm -f "${dir}/alpha"
    ln -s "${FIXTURE_DOTFILES}/claude/skills/alpha/" "${dir}/alpha"
    ln -s "${FIXTURE_DOTFILES}/claude/skills/legacy-orphan/" "${dir}/legacy-orphan"
}

@test "opencode: legacy entries are cleaned across every harness (#1732)" {
    seed_opencode_home
    seed_hermes_home
    run_setup
    assert_success

    local oc_dir="${FIXTURE_HOME}/.config/opencode/skills"
    local h_dir="${FIXTURE_HOME}/.hermes/skills/dotfiles"
    mkdir -p "$h_dir"
    seed_legacy_entries "$oc_dir"
    seed_legacy_entries "$h_dir"

    run_setup
    assert_success

    [ -e "${oc_dir}/alpha" ]
    [ "$(readlink -f "${oc_dir}/alpha")" = "$(readlink -f "${BASE_REPO}/skills/alpha")" ]
    [ ! -L "${oc_dir}/legacy-orphan" ]
    # Hermes 는 external_dirs 로 연결하므로 레거시 링크는 전부 정리된다 (#1829).
    [ ! -e "$h_dir" ]
}

@test "codex: legacy entries are relinked and pruned (#1732)" {
    run_setup
    assert_success

    local c_dir="${FIXTURE_HOME}/.codex/skills"
    seed_legacy_entries "$c_dir"

    run_setup
    assert_success

    [ -e "${c_dir}/alpha" ]
    [ "$(readlink -f "${c_dir}/alpha")" = "$(readlink -f "${BASE_REPO}/skills/alpha")" ]
    [ ! -L "${c_dir}/legacy-orphan" ]
}

# Preserving user data is the intended path, so it reports at info level —
# a warning there would mark every setup run as "needs attention" (#1874).
@test "codex: user-owned stale dir is preserved with info, not warning (#1874)" {
    local c_dir="${FIXTURE_HOME}/.codex/skills"
    mkdir -p "${c_dir}/user-own"

    run_setup
    assert_success
    [ -d "${c_dir}/user-own" ]
    assert_output --partial "[codex] stale skill 보존(사용자 데이터 감지)"
    refute_output --partial "⚠️  [codex] stale skill 보존"
}

# The counter-case that keeps the fix honest: a broken link pointing
# somewhere that is NOT the deleted SSOT (a temporarily unmounted user
# mount, say) still holds recoverable user intent — preserve it.
# ---------------------------------------------------------------------
# issue #1731 — Antigravity CLI (agy) 전용 합성 (근거: agy/AGENTS.md)
# ---------------------------------------------------------------------

# agy 상태 디렉토리. 설치 판별은 이 디렉토리 또는 PATH 상의 `agy` 바이너리다.
seed_agy_home() {
    mkdir -p "${FIXTURE_HOME}/.gemini/antigravity-cli"
}

# agy 가 설치되지 않은 환경을 재현한다 — 상태 디렉토리를 안 만드는 것만으로는
# 부족하고, 실행 PC 의 PATH 에 놓인 실제 `agy` 바이너리도 가려야 한다.
run_setup_without_agy() {
    HOME="$FIXTURE_HOME" PATH="/usr/bin:/bin" \
        run bash "${FIXTURE_DOTFILES}/scripts/setup-skills-ssot.sh"
}

@test "agy: composes into its own ~/.gemini/config/skills root (#1731, #1787)" {
    seed_agy_home

    run_setup
    assert_success

    local a_dir="${FIXTURE_HOME}/.gemini/config/skills"
    [ -d "$a_dir" ] && [ ! -L "$a_dir" ]
    for s in alpha beta gamma; do
        [ -L "${a_dir}/${s}" ]
        [ "$(readlink -f "${a_dir}/${s}")" = "$(readlink -f "${BASE_REPO}/skills/${s}")" ]
    done

    # 순정 gemini skills 경로는 더 이상 합성되지 않는다 (#1787)
    [ ! -e "${FIXTURE_HOME}/.gemini/skills" ]
}

@test "agy: neither state dir nor binary skips the fan-out (#1731, #1787)" {
    # ~/.gemini 는 있지만 agy 는 설치되지 않은 순정 Gemini 환경.
    seed_gemini_home

    run_setup_without_agy
    assert_success
    # agy 는 optional — 미설치 스킵은 경고가 아닌 info (#1874).
    assert_output --partial "Antigravity(agy) 를 찾지 못했습니다"
    refute_output --partial "⚠️  Antigravity(agy)"
    [ ! -e "${FIXTURE_HOME}/.gemini/config/skills" ]
    # 순정 Gemini 경로는 더 이상 합성되지 않는다 (#1787).
    [ ! -e "${FIXTURE_HOME}/.gemini/skills" ]
}

@test "agy: binary on PATH alone triggers the fan-out (#1731, agy FOLLOW-UP)" {
    # 바이너리는 설치됐지만 아직 한 번도 실행하지 않아 상태 디렉토리가 없는 환경.
    seed_gemini_home
    mkdir -p "${TEST_TEMP_HOME}/fake-bin"
    printf '#!/bin/sh\nexit 0\n' > "${TEST_TEMP_HOME}/fake-bin/agy"
    chmod +x "${TEST_TEMP_HOME}/fake-bin/agy"

    HOME="$FIXTURE_HOME" PATH="${TEST_TEMP_HOME}/fake-bin:${PATH}" \
        run bash "${FIXTURE_DOTFILES}/scripts/setup-skills-ssot.sh"
    assert_success

    [ ! -d "${FIXTURE_HOME}/.gemini/antigravity-cli" ]
    [ -L "${FIXTURE_HOME}/.gemini/config/skills/alpha" ]
}

@test "agy: stale entry whose source vanished gets pruned (#1731)" {
    seed_agy_home

    run_setup
    assert_success
    [ -L "${FIXTURE_HOME}/.gemini/config/skills/beta" ]

    rm -rf "${BASE_REPO}/skills/beta"

    run_setup
    assert_success
    [ ! -e "${FIXTURE_HOME}/.gemini/config/skills/beta" ]
    [ -L "${FIXTURE_HOME}/.gemini/config/skills/alpha" ]
}

@test "agy: user symlink to non-SSOT location is preserved + warned (#1731)" {
    seed_agy_home
    mkdir -p "${FIXTURE_HOME}/.gemini/config" "${TEST_TEMP_HOME}/elsewhere/agy-skills"
    ln -s "${TEST_TEMP_HOME}/elsewhere/agy-skills" \
        "${FIXTURE_HOME}/.gemini/config/skills"

    run_setup
    assert_success
    assert_output --partial "[agy] 사용자 symlink"

    [ -L "${FIXTURE_HOME}/.gemini/config/skills" ]
    [ "$(readlink "${FIXTURE_HOME}/.gemini/config/skills")" = "${TEST_TEMP_HOME}/elsewhere/agy-skills" ]
}

# --- Workspace root router (#2123 F-3) ---
# The workspace root is where skill-editing sessions start, but it is not a
# git repo and has no context doc of its own. setup-skills-ssot.sh links
# <root>/AGENTS.md and <root>/CLAUDE.md to the dotfiles-owned router so those
# sessions find docs/.ssot/skills-distribution.md.

seed_router_source() {
    mkdir -p "${FIXTURE_DOTFILES}/claude/workspace"
    cp "${DOTFILES_ROOT}/claude/workspace/AGENTS.md" \
        "${FIXTURE_DOTFILES}/claude/workspace/AGENTS.md"
    ROUTER_SRC="${FIXTURE_DOTFILES}/claude/workspace/AGENTS.md"
    WS_ROOT="${FIXTURE_HOME}/para/project/skills"
}

@test "router: links AGENTS.md and CLAUDE.md at the workspace root (#2123)" {
    seed_router_source
    run_setup
    assert_success

    for f in AGENTS.md CLAUDE.md; do
        [ -L "${WS_ROOT}/${f}" ]
        [ "$(readlink -f "${WS_ROOT}/${f}")" = "$(readlink -f "$ROUTER_SRC")" ]
    done
}

@test "router: second run changes nothing (#2123 NF-1)" {
    seed_router_source
    run_setup
    assert_success
    local before
    before="$(ls -l --time-style=full-iso "$WS_ROOT"/AGENTS.md "$WS_ROOT"/CLAUDE.md)"

    run_setup
    assert_success
    refute_output --partial "라우터 연결:"
    [ "$(ls -l --time-style=full-iso "$WS_ROOT"/AGENTS.md "$WS_ROOT"/CLAUDE.md)" = "$before" ]
}

@test "router: an existing regular file is kept and warned about (#2123 NF-1)" {
    seed_router_source
    printf 'user notes\n' > "${WS_ROOT}/CLAUDE.md"

    run_setup
    assert_success
    assert_output --partial "CLAUDE.md"
    assert_output --partial "일반 파일"

    [ ! -L "${WS_ROOT}/CLAUDE.md" ]
    [ "$(cat "${WS_ROOT}/CLAUDE.md")" = "user notes" ]
    # The other name is still linked.
    [ -L "${WS_ROOT}/AGENTS.md" ]
}

@test "router: a symlink pointing elsewhere is re-pointed at the router (#2123)" {
    seed_router_source
    printf 'other\n' > "${TEST_TEMP_HOME}/other.md"
    ln -s "${TEST_TEMP_HOME}/other.md" "${WS_ROOT}/AGENTS.md"

    run_setup
    assert_success
    [ "$(readlink -f "${WS_ROOT}/AGENTS.md")" = "$(readlink -f "$ROUTER_SRC")" ]
}

@test "router: a missing workspace root is skipped with an info line (#2123)" {
    seed_router_source
    rm -rf "${FIXTURE_HOME}/para"

    run_setup
    assert_success
    assert_output --partial "라우터 연결을 건너뜁니다"
    [ ! -e "${WS_ROOT}/AGENTS.md" ]
}

@test "router: a missing router source is warned about and skipped (#2123)" {
    seed_router_source
    rm -f "$ROUTER_SRC"

    run_setup
    assert_success
    assert_output --partial "라우터 원본이 없습니다"
    [ ! -e "${WS_ROOT}/AGENTS.md" ]
    [ ! -L "${WS_ROOT}/AGENTS.md" ]
}


# --- Monorepo work copy (#2533 F-3/F-4) ---
# After the switch ~/para/project/skills is the dEitY719/skills clone and
# skills live under its plugins/ dir, at the same depth as before.

# Turn the fixture's pre-monorepo workspace into the monorepo layout the
# manual switch produces: old tree kept as skills.pre-monorepo, repos under
# skills/plugins, the monorepo's own AGENTS.md at its root.
switch_to_monorepo_layout() {
    local root
    root="$(default_workspace_root)"
    mv "$root" "${root}.pre-monorepo"
    mkdir -p "${root}/plugins" "${root}/.git"
    cp -a "${root}.pre-monorepo/." "${root}/plugins/"
    rm -f "${root}/plugins/AGENTS.md" "${root}/plugins/CLAUDE.md"
    printf 'monorepo notes\n' > "${root}/AGENTS.md"
}

# Count the skill links of one harness dir.
count_links() {
    find "$1" -mindepth 1 -maxdepth 1 -type l | wc -l
}

@test "monorepo: same link count in old and new layout, pre-switch links replaced (#2533)" {
    seed_opencode_home
    seed_workspace_skill "$(default_workspace_root)" "packaging-skills" "delta" "epsilon"
    # A repo with no skills (design-skills) composes nothing in either layout.
    mkdir -p "$(default_workspace_root)/design-skills/scripts"

    run_setup
    assert_success
    local oc_dir="${FIXTURE_HOME}/.config/opencode/skills" cx_dir="${FIXTURE_HOME}/.codex/skills"
    local oc_before cx_before
    oc_before="$(count_links "$oc_dir")"
    cx_before="$(count_links "$cx_dir")"
    [ "$oc_before" -eq 5 ]

    switch_to_monorepo_layout
    run_setup
    assert_success

    [ "$(count_links "$oc_dir")" -eq "$oc_before" ]
    [ "$(count_links "$cx_dir")" -eq "$cx_before" ]
    # Every link now resolves into plugins/; none is left dangling.
    [ -z "$(find "$oc_dir" "$cx_dir" -mindepth 1 -maxdepth 1 -xtype l)" ]
    local link
    for link in "$oc_dir"/* "$cx_dir"/*; do
        [ -L "$link" ] || continue
        case "$(readlink "$link")" in
            "$(default_workspace_root)/plugins/"*) ;;
            *) echo "not relinked: $link -> $(readlink "$link")"; return 1 ;;
        esac
    done
}

@test "monorepo: a broken pre-switch link with no new source is pruned (#2533 F-4)" {
    seed_opencode_home
    seed_workspace_skill "$(default_workspace_root)" "gone-skills" "zeta"
    run_setup
    assert_success
    local oc_dir="${FIXTURE_HOME}/.config/opencode/skills"
    [ -L "${oc_dir}/zeta" ]

    switch_to_monorepo_layout
    rm -rf "$(default_workspace_root)/plugins/gone-skills"
    run_setup
    assert_success
    [ ! -L "${oc_dir}/zeta" ]
    [ -L "${oc_dir}/alpha" ]
}

@test "monorepo: router links at the monorepo root, not inside plugins/ (#2533 F-4)" {
    seed_router_source
    switch_to_monorepo_layout

    run_setup
    assert_success
    # The monorepo's own AGENTS.md is a regular file: kept and warned about.
    assert_output --partial "일반 파일"
    [ "$(cat "${WS_ROOT}/AGENTS.md")" = "monorepo notes" ]
    [ -L "${WS_ROOT}/CLAUDE.md" ]
    [ "$(readlink -f "${WS_ROOT}/CLAUDE.md")" = "$(readlink -f "$ROUTER_SRC")" ]
    [ ! -e "${WS_ROOT}/plugins/AGENTS.md" ]
    [ ! -e "${WS_ROOT}/plugins/CLAUDE.md" ]
}

@test "monorepo: a git-tracked AGENTS.md symlink at the monorepo root is left alone (#2533 F-4)" {
    seed_router_source
    switch_to_monorepo_layout
    rm -rf "${WS_ROOT}/.git" "${WS_ROOT}/AGENTS.md"
    printf 'monorepo rules\n' > "${WS_ROOT}/CLAUDE.md"
    ln -s CLAUDE.md "${WS_ROOT}/AGENTS.md"
    git -C "$WS_ROOT" init -q
    git -C "$WS_ROOT" add AGENTS.md CLAUDE.md
    git -C "$WS_ROOT" -c user.name=T -c user.email=t@example.com commit -q -m init

    run_setup
    assert_success
    # Tracked files are the normal monorepo state: no warning (#2537).
    refute_output --partial "덮어쓰지 않습니다"
    assert_output --partial "추적하는 파일이라 그대로 둡니다"
    [ "$(readlink "${WS_ROOT}/AGENTS.md")" = "CLAUDE.md" ]
    [ "$(cat "${WS_ROOT}/CLAUDE.md")" = "monorepo rules" ]
    [ -z "$(git -C "$WS_ROOT" status --porcelain -- AGENTS.md CLAUDE.md)" ]
}
