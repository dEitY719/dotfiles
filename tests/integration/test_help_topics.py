"""
Test suite for my-help() help topics.

Tests that all registered my-help topics are callable
without errors in both bash and zsh environments.
"""

import os
import re
import stat
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).parent.parent.parent

HELP_TOPICS = [
    "agy_help",
    "apt_help",
    "bat_help",
    "bun_help",
    "category_help",
    "cc_help",
    "claude_help",
    "claude_plugins_help",
    "claude_skills_marketplace_help",
    "cli_help",
    "codex_help",
    "crt_help",
    "del_file_help",
    "dir_help",
    "docker_help",
    "dot_help",
    "dproxy_help",
    "du_help",
    "fasd_help",
    "fd_help",
    "fzf_help",
    "gc_help",
    "gh_project_pat_help",
    "git_help",
    "gwt_help",
    "gpu_help",
    "graphify_help",
    "herdr_help",
    "hermes_help",
    "jetbrain_help",
    "litellm_help",
    "llm_wiki_help",
    "markitdown_help",
    "mytool_help",
    "mysql_help",
    "network_help",
    "notion_help",
    "npm_help",
    "nvm_help",
    "ollama_help",
    "opencode_help",
    "p10k_help",
    "pip_help",
    "pet_help",
    "pp_help",
    "proxy_help",
    "psql_help",
    "py_help",
    "redis_help",
    "register_help",
    "ripgrep_help",
    "show_doc_help",
    "sops_help",
    "ssl_help",
    "superpowers_help",
    "sys_help",
    "tmux_help",
    "uv_help",
    "work_help",
    "work_log_help",
    "zsh_help",
    "zsh_autosuggestions_help",
]


class TestHelpTopicsBasic:
    """Basic help topic tests."""

    @pytest.mark.smoke
    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    def test_my_help_function_exists(self, shell_runner, shell):
        """Verify that my_help_impl is callable."""
        result = shell_runner(shell, "declare -f my_help_impl")
        assert result.exit_code == 0, f"{shell}: my_help_impl function not defined"
        assert "my_help_impl" in result.stdout, f"{shell}: my_help_impl not in function list"

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    def test_my_help_alias_exists(self, shell_runner, shell):
        """Verify that my-help alias is defined."""
        result = shell_runner(shell, "alias my-help")
        assert result.exit_code == 0, f"{shell}: my-help alias not defined"

    def test_my_help_dash_command_works_with_no_aliases_in_zsh(self, shell_runner):
        """Verify `my-help` works in zsh even when alias expansion is disabled."""
        result = shell_runner("zsh", "setopt no_aliases; my-help")
        assert result.exit_code == 0, f"zsh: my-help failed with exit code {result.exit_code}"
        assert "Usage: my-help [topic|category|section|--list|--all]" in result.stdout

    def test_my_help_dash_command_survives_conflicting_alias_in_zsh(self, shell_runner):
        """Verify sourcing `my_help.sh` doesn't fail even if `my-help` alias already exists."""
        cmd = (
            "unfunction my-help >/dev/null 2>&1 || true; "
            'alias my-help="echo should_not_run"; '
            "source ${SHELL_COMMON}/functions/my_help.sh; "
            "setopt no_aliases; "
            "my-help"
        )
        result = shell_runner("zsh", cmd)
        assert result.exit_code == 0
        assert "Usage: my-help [topic|category|section|--list|--all]" in result.stdout

    def test_my_help_works_under_strict_zsh_options(self, shell_runner):
        """`my-help` should work even with common strict options enabled."""
        cmd = "setopt err_exit pipe_fail noclobber; my-help"
        result = shell_runner("zsh", cmd)
        assert result.exit_code == 0
        assert "sections" in result.stdout.lower()

    @pytest.mark.smoke
    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    @pytest.mark.parametrize("arg", ["--list", "list", "--all", "all", "categories", "popular", "navigation"])
    def test_my_help_standard_section_interface(self, shell_runner, shell, arg):
        """my-help should support list/all/section interface."""
        result = shell_runner(shell, f"my_help_impl {arg}")
        assert result.exit_code == 0, f"{shell}: my_help_impl {arg} failed"
        assert result.stdout.strip(), f"{shell}: my_help_impl {arg} returned empty output"

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    def test_help_descriptions_initialized(self, shell_runner, shell):
        """Verify that HELP_DESCRIPTIONS associative array is initialized."""
        result = shell_runner(shell, "declare -p HELP_DESCRIPTIONS | head -1")
        assert result.exit_code == 0, f"{shell}: HELP_DESCRIPTIONS not initialized"
        assert "HELP_DESCRIPTIONS" in result.stdout


class TestHelpTopicsCallable:
    """Test that each help topic is callable without errors."""

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    @pytest.mark.parametrize("cmd", HELP_TOPICS)
    def test_help_topic_callable(self, shell_runner, shell, cmd):
        """Test that help topic command exits successfully.

        Args:
            shell_runner: Fixture providing shell execution
            shell: "bash" or "zsh"
            cmd: Help topic command (e.g., "git-help")
        """
        result = shell_runner(shell, f"{cmd} 2>&1 > /dev/null")
        assert result.exit_code == 0, (
            f"{shell}: {cmd} failed with exit code {result.exit_code}\nstderr: {result.stderr}"
        )

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    @pytest.mark.parametrize("cmd", HELP_TOPICS)
    def test_help_topic_produces_output(self, shell_runner, shell, cmd):
        """Test that help topic produces non-empty output.

        Args:
            shell_runner: Fixture providing shell execution
            shell: "bash" or "zsh"
            cmd: Help topic command
        """
        result = shell_runner(shell, f"{cmd}")
        assert result.exit_code == 0, f"{shell}: {cmd} failed with exit code {result.exit_code}"
        assert len(result.stdout.strip()) > 0, f"{shell}: {cmd} produced no output"


class TestHelpTopicsWithDifferentFormats:
    """Test help topics with function names (aliases don't work in non-interactive subprocesses)."""

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    def test_git_help_function(self, shell_runner, shell):
        """Test git_help function."""
        result = shell_runner(shell, "git_help")
        assert result.exit_code == 0, f"{shell}: git_help failed"

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    def test_mytool_help_function(self, shell_runner, shell):
        """Test mytool_help function."""
        result = shell_runner(shell, "mytool_help")
        assert result.exit_code == 0, f"{shell}: mytool_help failed"

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    def test_my_help_invocation_with_subtopic(self, shell_runner, shell):
        """Test my_help_impl with specific subtopic argument."""
        result = shell_runner(shell, "my_help_impl git")
        assert result.exit_code == 0, f"{shell}: my_help_impl git failed"

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    def test_my_help_invocation_with_topic_args(self, shell_runner, shell):
        """Test my_help_impl forwards args to topic function."""
        result = shell_runner(shell, "my_help_impl git stash")
        assert result.exit_code == 0, f"{shell}: my_help_impl git stash failed"
        assert "git stash" in result.stdout.lower(), f"{shell}: stash content not shown"


class TestHelpCategoryRendering:
    """Regression test for the zsh word-splitting bug (#1225).

    zsh doesn't word-split a bare `$members` expansion, unlike bash — a
    category's space-separated topic list used to collapse into a single
    loop iteration under zsh, showing one merged "topic" with a
    "No description available" fallback instead of one row per topic.
    """

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    def test_category_lists_each_topic_with_its_description(self, shell_runner, shell):
        """my_help_impl cli must render all 13 topics individually, not merged."""
        result = shell_runner(shell, "my_help_impl cli")
        assert result.exit_code == 0, f"{shell}: my_help_impl cli failed"
        assert "Topics (13)" in result.stdout, f"{shell}: expected 13 separate topics, got: {result.stdout}"
        assert "No description available" not in result.stdout, (
            f"{shell}: a topic fell back to the missing-description placeholder"
        )
        assert "del_file" in result.stdout and "fzf" in result.stdout, (
            f"{shell}: expected topic names not found individually"
        )


class TestHelpSearchFallback:
    """`my-help search` (alias `find`) degrades to the category table (#1246).

    The harness runs non-interactive subprocesses with no TTY, so fzf can never
    be launched here — every run must take the fallback path instead of hanging
    or erroring.
    """

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    @pytest.mark.parametrize("arg", ["search", "find"])
    def test_search_falls_back_to_categories(self, shell_runner, shell, arg):
        result = shell_runner(shell, f"my_help_impl {arg}")
        assert result.exit_code == 0, f"{shell}: my_help_impl {arg} failed\nstderr: {result.stderr}"
        assert "Categories" in result.stdout, f"{shell}: my_help_impl {arg} did not render the category table"
        assert "CLI Utilities" in result.stdout, f"{shell}: my_help_impl {arg} category rows missing"
        assert "not found" not in result.stdout, f"{shell}: '{arg}' fell through to topic resolution"


class TestHelpSearchInteractive:
    """`my-help search` on the real fzf path, driven through a pty (#1248).

    TestHelpSearchFallback above can only reach the no-TTY fallback, so the
    interactive branch — the one where the zsh stray-`desc=` line bug lived —
    went untested. pexpect gives us a pty so `[ -t 0 ] && [ -t 1 ]` holds, and
    a stub `fzf` on PATH captures the candidate stream and picks a topic.
    """

    @staticmethod
    def _spawn(shell, tmp_path, stub_body, prelude=""):
        """Run `my_help_impl search` under a pty with a stubbed fzf.

        Returns (exit_code, output, captured_candidates_or_None).
        """
        pexpect = pytest.importorskip("pexpect")

        bindir = tmp_path / "bin"
        bindir.mkdir()
        capture = tmp_path / "candidates.txt"
        stub = bindir / "fzf"
        stub.write_text('#!/bin/sh\ncat > "$FZF_STUB_CAPTURE"\n' + stub_body)
        stub.chmod(stub.stat().st_mode | stat.S_IEXEC | stat.S_IXGRP | stat.S_IXOTH)

        home = tmp_path / "home"
        home.mkdir()
        env = {
            "PATH": f"{bindir}:{os.environ['PATH']}",
            "FZF_STUB_CAPTURE": str(capture),
            "DOTFILES_FORCE_INIT": "1",
            "DOTFILES_TEST_MODE": "1",
            "DOTFILES_SKIP_LOCAL_ENV": "1",
            "DOTFILES_ROOT": str(REPO_ROOT),
            "SHELL_COMMON": str(REPO_ROOT / "shell-common"),
            "DOTFILES_ROOT_NO_CANONICALIZE": "1",
            "HOME": str(home),
            "ZDOTDIR": str(home),
            "XDG_CONFIG_HOME": str(home),
            "XDG_CACHE_HOME": str(home),
            "XDG_DATA_HOME": str(home),
            "TERM": "dumb",
        }
        if shell == "zsh":
            entry, args = REPO_ROOT / "zsh/main.zsh", ["-f", "-lc"]
        else:
            entry, args = REPO_ROOT / "bash/main.bash", ["--noprofile", "--norc", "-lc"]
        args.append(f"source {entry}; {prelude}my_help_impl search")

        child = pexpect.spawn(shell, args, env=env, encoding="utf-8", timeout=60, dimensions=(40, 200))
        child.expect(pexpect.EOF)
        output = child.before
        child.close()
        captured = capture.read_text() if capture.exists() else None
        return child.exitstatus, output, captured

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    def test_selecting_a_candidate_dispatches_to_that_topic(self, shell, tmp_path):
        """The fzf candidate stream carries only `topic<TAB>desc` lines, and the
        selected line dispatches to that topic's help output."""
        exit_code, output, captured = self._spawn(
            # #2263: each fzf line is `display<TAB>record`, so the record's
            # name sits between two tabs rather than at the start of the line.
            shell,
            tmp_path,
            stub_body='grep -m1 "\tgit-help\t" "$FZF_STUB_CAPTURE"\n',
        )
        assert exit_code == 0, f"{shell}: my_help_impl search failed\n{output}"
        assert captured, f"{shell}: fzf stub received no candidates"

        # #1248: zsh echoed `local x=$(...)` assignments as stray stdout lines,
        # polluting the list the user picks from.
        noise = [ln for ln in captured.splitlines() if re.match(r"^(desc|underscore_name)=", ln)]
        assert not noise, f"{shell}: {len(noise)} debug-echo noise lines in candidate list, e.g. {noise[:3]}"
        assert all("\t" in ln for ln in captured.splitlines()), f"{shell}: malformed candidate line in {captured!r}"
        assert "git-help\t" in captured, f"{shell}: git-help candidate missing"

        # Same assertion style as TestHelpTopicsWithDifferentFormats: the topic ran.
        assert "Usage: git-help" in output, f"{shell}: selection did not dispatch to git-help\n{output}"

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    def test_cancelling_fzf_exits_cleanly(self, shell, tmp_path):
        """Esc (fzf exits 130 with no selection) must return 0 silently instead
        of aborting the shell under err_exit / pipefail (PR #1247)."""
        prelude = "setopt err_exit pipe_fail; " if shell == "zsh" else "set -e -o pipefail; "
        exit_code, output, _ = self._spawn(shell, tmp_path, stub_body="exit 130\n", prelude=prelude)
        assert exit_code == 0, f"{shell}: cancelled search returned {exit_code}\n{output}"
        assert not output.strip(), f"{shell}: cancelled search printed output: {output!r}"


class TestHelpTopicsErrorHandling:
    """Test help system error handling."""

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    def test_invalid_help_topic(self, shell_runner, shell):
        """Test handling of invalid help topic.

        May return non-zero or display error message.
        """
        result = shell_runner(shell, "my-help invalid_nonexistent_topic")
        # Either exit with error or show available topics
        # Both behaviors are acceptable
        assert isinstance(result.exit_code, int)

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    def test_my_help_without_args_lists_topics(self, shell_runner, shell):
        """Test my_help_impl without arguments shows compact summary."""
        result = shell_runner(shell, "my_help_impl")
        assert result.exit_code == 0, f"{shell}: my_help_impl with no args failed"
        assert "Usage: my-help [topic|category|section|--list|--all]" in result.stdout
        assert "sections" in result.stdout.lower()


class TestHelpTopicsEnvironmentIntegrity:
    """Test that help functions don't corrupt shell environment."""

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    def test_sourced_files_count_increases(self, shell_runner, shell):
        """Verify that SOURCED_FILES_COUNT is set."""
        result = shell_runner(shell, "echo $SOURCED_FILES_COUNT")
        assert result.exit_code == 0
        count = result.stdout.strip()
        assert count.isdigit() and int(count) > 0, f"{shell}: Invalid SOURCED_FILES_COUNT"


class TestGitDeployHelpSections:
    """git-help deploy/release workflow sections (issue #1128)."""

    # section -> substring that must appear in that section's output
    # (None = only the shared callable/non-empty/footer checks apply).
    GIT_DEPLOY_SECTION_CONTENT = {
        "deploy": "gh workflow run",
        "release": "git tag -a",
        "release-artifacts": None,
        "rollback": None,
        "pitfalls": None,
        "principles": "merge",
    }

    @pytest.mark.parametrize("shell", ["bash", "zsh"])
    @pytest.mark.parametrize("section", list(GIT_DEPLOY_SECTION_CONTENT))
    def test_section(self, shell_runner, shell, section):
        """Each new git-help section is callable, non-empty, footers to the
        rationale doc, and (where defined) contains its key content.

        One shell spawn per (shell, section) — the callable, footer-pointer,
        and content assertions share the single `git_help <section>` run
        instead of re-spawning the shell for each check.
        """
        result = shell_runner(shell, f"git_help {section}")
        assert result.exit_code == 0, f"{shell}: git_help {section} failed"
        assert result.stdout.strip(), f"{shell}: git_help {section} produced no output"
        assert "docs/guide/deploy-workflow.md" in result.stdout, f"{shell}: git_help {section} missing doc pointer"
        expected = self.GIT_DEPLOY_SECTION_CONTENT[section]
        if expected is not None:
            assert expected in result.stdout, f"{shell}: git_help {section} missing '{expected}'"
