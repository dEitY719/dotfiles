#!/bin/sh
# lint_setup_steps.sh — root setup.sh / setup-extras.sh 스텝 목록 드리프트 검사 (issue #2142, #2656)
#
# 정책 (docs/.ssot/one-click-setup.md "출력 규약"):
#   - git 이 추적하는 1단계 모듈 setup.sh(`<module>/setup.sh`, root 제외)는
#     root `setup.sh` 나 `setup-extras.sh` 중 한쪽의 main() 에 `./<module>/setup.sh` 로 등록되거나,
#     `<module>/.setup-optin`(등록하지 않는 사유 1줄)을 가져야 한다.
#   - 둘 다 없으면 FAIL(조용히 빠진 모듈), 둘 다 있으면 FAIL(모순).
#   - 두 스크립트 양쪽에 등록되면 FAIL(중복 실행).
#   - 스텝 자동 발견이 아니라 명시 목록 + 이 lint 다 — 순서가 의미를 가진다(#2127).
#
# 사용 (현재 git 저장소 root 기준):
#   sh scripts/lint_setup_steps.sh

set -eu

cd "$(git rev-parse --show-toplevel)"
git() { command git -c core.quotepath=false "$@"; }

# main() 본문에서 주석 줄·줄 끝 주석을 뺀 것 — 주석 속 `./x/setup.sh` 언급은 등록이 아니다.
main_steps() {
    [ -f "$1" ] && awk '/^main\(\) *\{/ { in_main = 1; next }
    in_main && /^\}/ { exit }
    in_main && !/^[[:space:]]*#/ { sub(/[[:space:]]+#.*/, ""); print }' "$1" | grep . && return 0
    echo "FAIL  $1 — main() 을 찾지 못했습니다." >&2
    return 1
}

# 토큰 경계까지 맞춘다 — `../x/setup.sh` 나 `foo./x/setup.sh` 는 등록이 아니다.
has_module() { # has_module <steps> <module>
    printf '%s\n' "$1" | grep -Eq "(^|[[:space:]\"'(])\./$2/setup\.sh([[:space:]\"';)]|$)"
}

required_steps="$(main_steps setup.sh)"
extras_steps="$(main_steps setup-extras.sh)"

errors=0
checked=0

while IFS= read -r file; do
    case "$file" in */*/*) continue ;; esac # 1단계 모듈만
    [ -f "$file" ] || continue
    module="${file%/setup.sh}"
    checked=$((checked + 1))
    registered=0
    if has_module "$required_steps" "$module"; then registered=$((registered + 1)); fi
    if has_module "$extras_steps" "$module"; then registered=$((registered + 1)); fi
    optin=0
    [ -f "${module}/.setup-optin" ] && optin=1
    if [ "$registered" = 2 ]; then
        echo "FAIL  ${module} — setup.sh 와 setup-extras.sh 양쪽 main() 에 등록돼 있습니다(중복)." >&2
        errors=$((errors + 1))
    elif [ "$registered" = 1 ] && [ "$optin" = 1 ]; then
        echo "FAIL  ${module} — setup.sh 나 setup-extras.sh main() 에 등록돼 있는데 ${module}/.setup-optin 도 있습니다(모순)." >&2
        errors=$((errors + 1))
    elif [ "$registered" = 0 ] && [ "$optin" = 0 ]; then
        echo "FAIL  ${module} — setup.sh 와 setup-extras.sh main() 에 없고 ${module}/.setup-optin(사유 1줄)도 없습니다." >&2
        errors=$((errors + 1))
    elif [ "$optin" = 1 ]; then
        echo "info  ${module} — opt-in: $(head -n 1 "${module}/.setup-optin")"
    fi
done <<EOF
$(git ls-files '*/setup.sh')
EOF

echo "lint-setup-steps: checked=${checked} errors=${errors}"

# heredoc 안의 $(git ls-files) 실패는 set -e 에 걸리지 않는다 — 0건은 열거 실패로 본다.
if [ "$checked" -eq 0 ]; then
    echo "FAIL  모듈 setup.sh 를 하나도 찾지 못했습니다(git ls-files 실패?)." >&2
    exit 1
fi

[ "$errors" -eq 0 ] || exit 1
