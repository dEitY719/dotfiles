"""
Test configuration and fixtures for dotfiles test suite.

Provides shell runner fixture that sets up isolated test environment
with temporary HOME/ZDOTDIR and environment variables.
"""

import os
import subprocess
import tempfile
from pathlib import Path

import pytest

# Repository root detection
REPO_ROOT = Path(__file__).parent.parent.parent
SHELL_COMMON = REPO_ROOT / "shell-common"
BASH_DIR = REPO_ROOT / "bash"
ZSH_DIR = REPO_ROOT / "zsh"


# pytest-xdist support: provide worker_id fixture for all test modes
@pytest.fixture
def worker_id(request):
    """Get pytest-xdist worker ID.

    Returns:
        - "master" when running sequentially (no xdist)
        - "gw0", "gw1", etc. when running with pytest-xdist
    """
    if hasattr(request.config, "workerinput"):
        # Running with pytest-xdist
        return request.config.workerinput["workerid"]
    else:
        # Running without pytest-xdist
        return "master"


# Credentials and machine-local values a developer's shell may already export
# (.env, *.local.sh, `senv load`). They survive DOTFILES_SKIP_LOCAL_ENV, so
# run_command drops them, like setup_isolated_home in test_helper.bash (#2598).
MACHINE_LOCAL_VARS = (
    "EXA_API_KEY",
    "TWITTER_AUTH_TOKEN",
    "TWITTER_CT0",
    "HERMES_LLM_API_KEY",
    "GH_TOKEN",
    "GITHUB_TOKEN",
    "NPM_TOKEN",
    "BUN_AUTH_TOKEN",
    "HTTP_PROXY",  # proxy URLs can carry a password
    "HTTPS_PROXY",
    "http_proxy",
    "https_proxy",
    "DOTFILES_INTERNAL_DOMAIN",
    "DOTFILES_PROXY_CA_FINGERPRINT",
    "DOTFILES_EXTRA_CA_FINGERPRINTS",
    "DOTFILES_CLAUDE_CLI",
    "DOTFILES_GHES_HOST",
    "GH_HOST",
    "CLAUDE_DEFAULT_ACCOUNT",
    "CLAUDE_ACCOUNTS_LOCAL_FILE",
)


def isolated_env(home) -> dict:
    """Environment that keeps a dotfiles shell inside `home` and this checkout."""
    return {
        "DOTFILES_FORCE_INIT": "1",  # Bypass bash interactive check
        "DOTFILES_TEST_MODE": "1",  # Signal test mode to tools
        # Skip the checkout's .env and *.local.sh (#2601), like test_helper.bash
        "DOTFILES_SKIP_LOCAL_ENV": "1",
        "DOTFILES_ROOT": str(REPO_ROOT),
        "SHELL_COMMON": str(SHELL_COMMON),
        # Validate the checkout under test, not the canonicalized main
        # worktree. main.bash's #589 DOTFILES_ROOT canonicalization walks
        # a linked worktree back to the main worktree, so without this the
        # suite would load shell-common from main and silently ignore a
        # feature branch's changes. No-op in CI / main checkout (already
        # canonical); required for TDD inside linked (AI) worktrees.
        "DOTFILES_ROOT_NO_CANONICALIZE": "1",
        "HOME": str(home),  # Temporary home
        "ZDOTDIR": str(home),  # Prevent zsh user rc loading
        "XDG_CONFIG_HOME": str(home),  # Further isolation
        "XDG_CACHE_HOME": str(home),
        "XDG_DATA_HOME": str(home),
        # Clear interactive indicators
        "TERM": "dumb",
    }


class ShellRunnerResult:
    """Result from executing shell command."""

    def __init__(self, exit_code: int, stdout: str, stderr: str):
        self.exit_code = exit_code
        self.stdout = stdout
        self.stderr = stderr

    def __repr__(self) -> str:
        return f"ShellRunnerResult(exit_code={self.exit_code})"


def run_command(
    cmd: str,
    shell: str = "bash",
    env: dict = None,
    cwd: str = None,
) -> ShellRunnerResult:
    """
    Execute command in specified shell with custom environment.

    Args:
        cmd: Command to execute
        shell: Shell type ("bash" or "zsh")
        env: Environment variables (merged with current env)
        cwd: Working directory

    Returns:
        ShellRunnerResult with exit_code, stdout, stderr
    """
    # Prepare environment
    run_env = os.environ.copy()
    for key in MACHINE_LOCAL_VARS:
        run_env.pop(key, None)
    if env:
        run_env.update(env)
    # Inside a git hook git prepends its exec-path to PATH, so `git-help`
    # would resolve to git's own binary instead of the dotfiles function (#2031).
    git_exec = run_env.pop("GIT_EXEC_PATH", None)
    if git_exec:
        run_env["PATH"] = os.pathsep.join(p for p in run_env.get("PATH", "").split(os.pathsep) if p != git_exec)

    # Construct shell invocation
    if shell == "bash":
        # bash: non-interactive, no profile/rc, login shell
        full_cmd = f"bash --noprofile --norc -lc '{cmd}'"
    elif shell == "zsh":
        # zsh: force user rc off, login shell
        full_cmd = f"zsh -f -lc '{cmd}'"
    else:
        raise ValueError(f"Unknown shell: {shell}")

    try:
        result = subprocess.run(
            full_cmd,
            shell=True,
            capture_output=True,
            text=True,
            timeout=60,
            cwd=cwd,
            env=run_env,
        )
        return ShellRunnerResult(
            exit_code=result.returncode,
            stdout=result.stdout,
            stderr=result.stderr,
        )
    except subprocess.TimeoutExpired:
        return ShellRunnerResult(
            exit_code=124,
            stdout="",
            stderr="Command timed out after 60 seconds",
        )
    except Exception as e:
        return ShellRunnerResult(
            exit_code=255,
            stdout="",
            stderr=f"Error executing command: {str(e)}",
        )


@pytest.fixture
def temp_home(worker_id):
    """Create and cleanup temporary HOME directory (xdist-aware).

    Each pytest-xdist worker gets a unique temporary directory
    to avoid conflicts during parallel execution.
    """
    # worker_id is "master" for non-parallel or "gw0", "gw1", etc. for parallel
    with tempfile.TemporaryDirectory(prefix=f"dotfiles_test_{worker_id}_") as tmpdir:
        yield tmpdir


@pytest.fixture
def shell_runner(temp_home):
    """
    Fixture providing shell_runner function for executing commands.

    Sets up isolated test environment with:
    - Temporary HOME and ZDOTDIR (prevents user config interference)
    - DOTFILES_FORCE_INIT=1 (forces bash initialization in non-interactive mode)
    - DOTFILES_TEST_MODE=1 (signals test mode to custom tools)
    - DOTFILES_SKIP_LOCAL_ENV=1 (ignores the checkout's .env and *.local.sh)
    - DOTFILES_ROOT and SHELL_COMMON paths
    - Disabled XDG directories (further isolation)

    Returns:
        Function: runner(shell, cmd, env_overrides=None) -> ShellRunnerResult
    """

    def runner(shell: str, cmd: str, env_overrides: dict = None) -> ShellRunnerResult:
        """
        Run command in isolated test environment.

        Args:
            shell: "bash" or "zsh"
            cmd: Command to execute
            env_overrides: Optional dict of additional environment variables

        Returns:
            ShellRunnerResult with exit_code, stdout, stderr
        """
        # Base environment for tests
        test_env = isolated_env(temp_home)

        # Apply overrides if provided
        if env_overrides:
            test_env.update(env_overrides)

        # Build initialization command
        if shell == "bash":
            init_cmd = f"source {BASH_DIR}/main.bash; {cmd}"
        elif shell == "zsh":
            init_cmd = f"source {ZSH_DIR}/main.zsh; {cmd}"
        else:
            raise ValueError(f"Unknown shell: {shell}")

        return run_command(init_cmd, shell=shell, env=test_env)

    return runner


# Pytest hooks for better output


def pytest_configure(config):
    """Configure pytest with custom markers."""
    config.addinivalue_line(
        "markers",
        "slow: marks tests as slow (deselect with '-m \"not slow\"')",
    )
    config.addinivalue_line(
        "markers",
        "bash: marks tests that run in bash shell",
    )
    config.addinivalue_line(
        "markers",
        "zsh: marks tests that run in zsh shell",
    )


def pytest_collection_modifyitems(config, items):
    """Add markers to tests based on name."""
    for item in items:
        # Mark bash/zsh tests
        if "bash" in item.nodeid:
            item.add_marker(pytest.mark.bash)
        if "zsh" in item.nodeid:
            item.add_marker(pytest.mark.zsh)
