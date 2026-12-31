#!/bin/bash

# pyenv/setup.sh: install pyenv only, no Python versions (install-py does those)
# Run via ./setup-extras.sh; an existing pyenv is left untouched (no pull).

DOTFILES_ROOT="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/.." && pwd)"
# shellcheck source=/dev/null
source "${DOTFILES_ROOT}/shell-common/tools/ux_lib/ux_lib.sh"

# Fixed path: shell-common/tools/integrations/pyenv.sh exports the same one.
dir="$HOME/.pyenv"

if [ -x "$dir/bin/pyenv" ]; then
    ux_info "pyenv 이미 설치됨, 건너뜀: $dir"
    exit 0
fi
# A non-empty directory without the binary may hold versions: never delete it.
if ! git clone https://github.com/pyenv/pyenv.git "$dir" </dev/null; then
    ux_error "pyenv clone 실패: $dir 와 네트워크를 확인한 뒤 다시 실행하세요"
    exit 1
fi
ux_success "pyenv 설치 완료: $dir (Python 설치: install-py)"
