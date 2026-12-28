# Module Context

- **Purpose**: Test suite validating bash/zsh compatibility, help system behavior, shell function correctness, and custom tool invariants.
- **Scope**: `tests/` directory — bats shell unit tests, pytest integration tests, and golden rules (git hook integration cases are bats suites in `tests/bats/git/`).

# Operational Commands

- **Run All (recommended)**: `./tests/test`
- **Run All (verbose)**: `./tests/test -v`
- **Run Bats Only**: `./tests/bats/lib/bats-core/bin/bats tests/bats/<group>` (one group dir at a time; `./tests/test` discovers every `tests/bats/**/*.bats` except `lib/` and `_fixtures/`)
- **Run Pytest Only**: `pytest tests/integration/`
- **Single Pytest File**: `pytest tests/integration/test_help_topics.py -v`
- **Run Golden Rules**: `bash tests/golden_rules/test_golden_rules.sh`
- **Run Git Hook Tests**: `./tests/bats/lib/bats-core/bin/bats tests/bats/git` (`test_hooks_*.bats`, `test_pre_push_hook.bats`, `test_prepare_commit_msg.bats`)
- **Full Lint Gate**: `mise run lint` (runs ruff, mypy, shellcheck, shfmt diff)

# Test Structure

```
tests/
├── AGENTS.md              # This file
├── README.md              # Detailed test documentation
├── test                   # Unified runner: bats + pytest + golden rules
├── integration/           # Pytest integration tests (cross-shell parity)
│   ├── conftest.py        # shell_runner fixture and environment isolation
│   ├── test_compatibility.py
│   ├── test_help_topics.py
│   ├── test_mytool_help.py
│   └── test_file_cleanup.py
├── py/                    # Pytest unit tests for tools/py/dotfiles_tools (docs/.ssot/shell-vs-python.md)
├── bats/                  # Bats shell unit tests
│   ├── test_helper.bash   # Common helper (isolation, subprocess runners)
│   ├── lib/               # Git submodules: bats-core, bats-support, bats-assert
│   ├── _fixtures/         # Shared fixtures (not run directly)
│   ├── functions/         # Core utility function tests (largest group; own _fixtures/)
│   ├── claude_hooks/      # claude/hooks/* tests
│   ├── tools/             # Custom tool dry-run tests
│   ├── setup/             # setup.sh and bootstrap tests
│   ├── lib_setup/         # shell-common/lib/setup/*.sh tests
│   ├── integrations/      # tools/integrations/*.sh tests
│   ├── init/              # Initialization & loading tests
│   ├── lint/              # Lint script tests
│   ├── git/               # Git config / hook helper tests
│   └── scripts/           # scripts/*.sh tests
└── golden_rules/          # Static analysis rule checks
    └── test_golden_rules.sh   # git/hooks/checks/run_all.sh over git ls-files (rules live in the checks, #2149)
```

# Golden Rules

- **Hermetic Tests**: Tests must not write to user dotfiles; rely on temporary HOME/ZDOTDIR.
- **No machine-local leaks**: `test_helper.bash` (bats) and `shell_runner` (pytest, #2601) set `DOTFILES_SKIP_LOCAL_ENV=1`, so `env/*.sh` and `hermes/setup.sh` skip gitignored `*.local.sh` and `env/dotenv.sh` skips the repo `.env` (#2598); a test exercising a fixture local file unsets it (#2031). The flag only stops file loading: values already exported by the caller's shell are dropped by name in `setup_isolated_home` (bats) and `MACHINE_LOCAL_VARS` (pytest `conftest.py`).
- **Cross-Shell**: If behavior is intended for both shells, parametrize over `bash` and `zsh`.
- **No Network/Installs**: Tests must not require network access or package installation.
- **Stable Output**: Assert on stable substrings, not full banners.
- **Bats for shell units**: New shell function tests go in `tests/bats/functions/`; `claude/hooks/*` tests go in `tests/bats/claude_hooks/`. Name a file `<target-stem>[_<topic>].bats` so `scripts/test_smoke.sh` maps it.
- **No copy-fixture tests**: Never test a hand copy of code that lives outside this repo (e.g. a marketplace skill) — put the test in that code's repo. #2200 and #2219 moved the last held mirrors (the merge-queue half of `functions/_fixtures/gh_pr_merge_train_queue.sh` went to gh-pr-skills) to their marketplace repos. A fixture that sources the real `shell-common/functions/*.sh` it tests is fine.
- **Pytest for integration**: Cross-shell parity and help system tests stay in pytest.
- **Dry-run only**: Custom tool tests use `bash -n` syntax check or `--help`/`help` mode. Never run actual installations.
- **Subprocess isolation**: Bats tests run dotfiles in subprocesses (run_in_bash/run_in_zsh), not via direct source.

# Testing Strategy

- Use `run_in_bash`/`run_in_zsh` in `tests/bats/test_helper.bash` for isolated shell subprocess execution.
- Use `shell_runner` in `tests/integration/conftest.py` for pytest-based isolated execution.
- For new help topics, add to `shell-common/functions/` and extend coverage in `tests/integration/test_help_topics.py`.
- For new shell functions, add bats tests in `tests/bats/functions/`.
- For new custom tools, add syntax checks in `tests/bats/tools/custom_tools.bats`.
- New module `<module>/setup.sh` requires `tests/bats/setup/<module>_setup.bats` using `run_module_setup <module> [mode]` (2 runs, 2nd run leaves `$HOME` untouched); register it in `main()` of root `setup.sh` or `setup-extras.sh` (exactly one), or add `<module>/.setup-optin` (`scripts/lint_setup_steps.sh`).

# Context Map

- **[Test Suite README](./README.md)** — High-level test architecture
- **[Pytest Fixture](./integration/conftest.py)** — `shell_runner` fixture and environment isolation
- **[Bats Helper](./bats/test_helper.bash)** — `run_in_bash`/`run_in_zsh` helpers
- **[Help Topics Tests](./integration/test_help_topics.py)** — Ensures help topics exist and are callable
- **[Compatibility Tests](./integration/test_compatibility.py)** — Bash/Zsh parity checks
- **[MyTool Tests](./integration/test_mytool_help.py)** — mytool-help function behavior
- **[Init Tests](./bats/init/)** — Shell initialization and env var tests
- **[Function Tests](./bats/functions/)** — Core utility function tests
- **[Tool Tests](./bats/tools/)** — Custom tool validation
- **[Hook Tests](./bats/claude_hooks/)** · **[Setup Tests](./bats/setup/)** · **[Integration Tests](./bats/integrations/)** · **[Git Tests](./bats/git/)**
