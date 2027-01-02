#!/usr/bin/env bats
# shellcheck shell=bash
# get_hw_info.sh CUDA version parsing (issue #2733).

load '../test_helper'

# $1: nvidia-smi banner line
_run_gpu_info() {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat >"$BATS_TEST_TMPDIR/bin/nvidia-smi" <<EOF
#!/bin/sh
case "\$1" in
*name,*) echo "GPU, 610.88, 16303 MiB, 14670 MiB, 12.0" ;;
*temperature*) echo "31, 24.00, 300.00, 8" ;;
*) echo "$1" ;;
esac
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/nvidia-smi"
    run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" bash -c \
        'source "$1"; show_gpu_info' _ "$SHELL_COMMON/tools/custom/get_hw_info.sh"
    assert_success
}

@test "gpu info: CUDA version from the 610 'CUDA UMD Version' banner" {
    _run_gpu_info "| NVIDIA-SMI 610.57.01   KMD Version: 610.88   CUDA UMD Version: 13.3 |"
    assert_line --regexp 'CUDA[^A-Za-z0-9]+13\.3'
}

@test "gpu info: CUDA version from the legacy 'CUDA Version' banner" {
    _run_gpu_info "| NVIDIA-SMI 555.42   Driver Version: 555.42   CUDA Version: 12.5 |"
    assert_line --regexp 'CUDA[^A-Za-z0-9]+12\.5'
}

@test "gpu info: non-numeric CUDA version is shown, not blanked" {
    _run_gpu_info "| NVIDIA-SMI 555.42   Driver Version: 555.42   CUDA Version: N/A |"
    assert_line --regexp 'CUDA[^A-Za-z0-9]+N/A'
}

@test "gpu info: banner without a CUDA field shows 'unknown'" {
    _run_gpu_info "| NVIDIA-SMI 555.42   Driver Version: 555.42 |"
    assert_line --regexp 'CUDA[^A-Za-z0-9]+unknown'
}
