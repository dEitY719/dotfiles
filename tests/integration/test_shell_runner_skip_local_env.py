"""shell_runner must not load the checkout's machine-local env files (#2601).

The repo .env and shell-common/env/*.local.sh differ per PC and may hold
secrets that a failing assertion would print. The probe .env lives in tmp_path
so that a developer's real .env is never overwritten.
"""

from __future__ import annotations

import pytest

from .conftest import MACHINE_LOCAL_VARS


@pytest.mark.parametrize("shell", ["bash", "zsh"])
def test_shell_runner_skips_dotenv(shell_runner, tmp_path, shell) -> None:
    (tmp_path / ".env").write_text("export DOTENV_PROBE=leaked\n")

    result = shell_runner(
        shell,
        f'DOTFILES_ROOT="{tmp_path}"; . "$SHELL_COMMON/env/dotenv.sh"; '
        'echo "skip=[${DOTFILES_SKIP_LOCAL_ENV-}] probe=[${DOTENV_PROBE-}]"',
    )

    assert result.exit_code == 0, result.stderr
    assert "skip=[1] probe=[]" in result.stdout


def test_shell_runner_drops_exported_keys(shell_runner, monkeypatch) -> None:
    for key in MACHINE_LOCAL_VARS:
        monkeypatch.setenv(key, "leaked")

    result = shell_runner("bash", 'echo "leaked: [$(env | grep "=leaked" | cut -d= -f1 | xargs)]"')

    assert result.exit_code == 0, result.stderr
    assert "leaked: []" in result.stdout
