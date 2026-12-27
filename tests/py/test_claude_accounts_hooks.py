"""dotfiles_tools.claude_accounts.hooks (#2525): external hook merge/remove."""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SSOT = {"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "ssot.sh"}]}]}}
SRC = {
    "hooks": {
        "Stop": [{"hooks": [{"type": "command", "command": "ssot.sh"}, {"type": "command", "command": "ext.sh"}]}],
        "PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "guard.sh"}]}],
    }
}


def run(op: str, tmp: Path, *extra: str) -> tuple[int, str]:
    proc = subprocess.run(
        [sys.executable, "-E", "-s", "-m", "dotfiles_tools.claude_accounts.hooks", op]
        + [str(tmp / n) for n in ("src.json", "ssot.json", "dst.json")]
        + list(extra),
        capture_output=True,
        text=True,
        cwd=ROOT / "tools/py",
        check=False,
    )
    return proc.returncode, proc.stdout.strip()


def seed(tmp: Path, dst: dict[str, object] | None) -> None:
    (tmp / "src.json").write_text(json.dumps(SRC))
    (tmp / "ssot.json").write_text(json.dumps(SSOT))
    if dst is not None:
        (tmp / "dst.json").write_text(json.dumps(dst))


def commands(tmp: Path) -> list[str]:
    data = json.loads((tmp / "dst.json").read_text())
    return [h["command"] for gs in data.get("hooks", {}).values() for g in gs for h in g["hooks"]]


def test_plan_counts_without_writing(tmp_path: Path) -> None:
    seed(tmp_path, None)
    assert run("plan", tmp_path) == (0, "2")
    assert not (tmp_path / "dst.json").exists()


def test_merge_is_idempotent_and_keeps_other_keys(tmp_path: Path) -> None:
    seed(tmp_path, {"model": "opus", "statusLine": {"command": "hud"}})
    assert run("merge", tmp_path) == (0, "2")
    assert sorted(commands(tmp_path)) == ["ext.sh", "guard.sh"]
    data = json.loads((tmp_path / "dst.json").read_text())
    assert data["model"] == "opus" and data["statusLine"] == {"command": "hud"}
    assert (tmp_path / "dst.json.bak-sync").exists()
    before = (tmp_path / "dst.json").stat().st_mtime_ns
    assert run("merge", tmp_path) == (0, "0")
    assert (tmp_path / "dst.json").stat().st_mtime_ns == before


def test_remove_drops_only_external_hooks(tmp_path: Path) -> None:
    seed(tmp_path, {"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "mine.sh"}]}]}})
    run("merge", tmp_path)
    assert run("remove", tmp_path) == (0, "2")
    assert commands(tmp_path) == ["mine.sh"]


def test_symlink_and_bad_json_are_refused(tmp_path: Path) -> None:
    seed(tmp_path, None)
    (tmp_path / "real.json").write_text("{}")
    (tmp_path / "dst.json").symlink_to(tmp_path / "real.json")
    assert run("merge", tmp_path) == (2, "")
    (tmp_path / "dst.json").unlink()
    (tmp_path / "dst.json").write_text("{not json")
    assert run("merge", tmp_path) == (2, "")


def run_mf(op: str, tmp: Path, *extra: str) -> tuple[int, str]:
    return run(op, tmp, "--manifest", str(tmp / "mf.json"), *extra)


def test_manifest_records_and_prunes_vanished_hooks(tmp_path: Path) -> None:
    seed(tmp_path, {"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "mine.sh"}]}]}})
    assert run_mf("merge", tmp_path) == (0, "2 0")
    assert len(json.loads((tmp_path / "mf.json").read_text())["hooks"]) == 2
    (tmp_path / "src.json").write_text(json.dumps({"hooks": {"Stop": SRC["hooks"]["Stop"]}}))
    assert run_mf("plan", tmp_path) == (0, "0 1")
    assert run_mf("merge", tmp_path) == (0, "0 1")
    assert sorted(commands(tmp_path)) == ["ext.sh", "mine.sh"]
    assert run_mf("remove", tmp_path) == (0, "1 0")
    assert commands(tmp_path) == ["mine.sh"]
    assert json.loads((tmp_path / "mf.json").read_text())["hooks"] == []


def test_match_filters_hooks_by_script_basename(tmp_path: Path) -> None:
    seed(tmp_path, None)
    assert run_mf("merge", tmp_path, "--match", "guard*") == (0, "1 0")
    assert commands(tmp_path) == ["guard.sh"]
    assert run_mf("merge", tmp_path) == (0, "1 0")
    assert run_mf("remove", tmp_path, "--match", "ext.*") == (0, "1 0")
    assert commands(tmp_path) == ["guard.sh"]


def test_hook_already_in_dst_is_not_recorded(tmp_path: Path) -> None:
    guard = {"matcher": "Bash", "hooks": [{"type": "command", "command": "guard.sh"}]}
    seed(tmp_path, {"hooks": {"PreToolUse": [guard]}})
    assert run_mf("merge", tmp_path) == (0, "1 0")
    assert run_mf("remove", tmp_path) == (0, "1 0")
    assert commands(tmp_path) == ["guard.sh"]


def seed_old_sync(tmp: Path, *recorded: list[str]) -> None:
    """A sync from before #2630: hooks recorded, but written to settings.local.json."""
    guard = {"matcher": "Bash", "hooks": [{"type": "command", "command": "guard.sh"}]}
    (tmp / "settings.local.json").write_text(json.dumps({"env": {"A": "1"}, "hooks": {"PreToolUse": [guard]}}))
    (tmp / "mf.json").write_text(json.dumps({"hooks": list(recorded)}))


def test_old_sync_hook_the_user_also_has_in_dst_is_left_to_the_user(tmp_path: Path) -> None:
    guard = {"matcher": "Bash", "hooks": [{"type": "command", "command": "guard.sh"}]}
    seed(tmp_path, {"hooks": {"PreToolUse": [guard]}})
    seed_old_sync(tmp_path, ["PreToolUse", "Bash", "guard.sh"])
    assert run_mf("plan", tmp_path) == (0, "1 1")
    assert run_mf("merge", tmp_path) == (0, "1 1")
    assert json.loads((tmp_path / "settings.local.json").read_text()) == {"env": {"A": "1"}}
    assert run_mf("plan", tmp_path) == (0, "0 0")
    assert run_mf("remove", tmp_path) == (0, "1 0")
    assert commands(tmp_path) == ["guard.sh"]


def test_remove_before_any_new_merge_only_cleans_settings_local(tmp_path: Path) -> None:
    guard = {"matcher": "Bash", "hooks": [{"type": "command", "command": "guard.sh"}]}
    seed(tmp_path, {"hooks": {"PreToolUse": [guard]}})
    seed_old_sync(tmp_path, ["PreToolUse", "Bash", "guard.sh"])
    assert run_mf("remove", tmp_path) == (0, "1 0")
    assert commands(tmp_path) == ["guard.sh"]
    assert "hooks" not in json.loads((tmp_path / "settings.local.json").read_text())


def test_prompt_hooks_are_told_apart_by_their_text(tmp_path: Path) -> None:
    def prompt(text: str) -> dict[str, object]:
        return {"hooks": {"Stop": [{"hooks": [{"type": "prompt", "prompt": text}]}]}}

    seed(tmp_path, prompt("mine"))
    (tmp_path / "src.json").write_text(json.dumps(prompt("ext")))
    assert run_mf("merge", tmp_path) == (0, "1 0")
    assert run_mf("remove", tmp_path) == (0, "1 0")
    assert json.loads((tmp_path / "dst.json").read_text()) == prompt("mine")


def test_a_retired_dotfiles_hook_in_a_stale_src_is_not_external(tmp_path: Path) -> None:
    seed(tmp_path, None)
    retired = {"type": "command", "command": "${HOME}/dotfiles/claude/hooks/plugin-sync.sh"}
    (tmp_path / "src.json").write_text(json.dumps({"hooks": {"Stop": [{"hooks": [retired]}]}}))
    assert run_mf("merge", tmp_path) == (0, "0 0")
    assert not (tmp_path / "dst.json").exists()


def manifest_cli(op: str, mf: Path, stdin: str = "") -> tuple[int, str]:
    proc = subprocess.run(
        [sys.executable, "-E", "-s", "-m", "dotfiles_tools.claude_accounts.manifest", op, str(mf)],
        input=stdin,
        capture_output=True,
        text=True,
        cwd=ROOT / "tools/py",
        check=False,
    )
    return proc.returncode, proc.stdout


def test_manifest_links_roundtrip_rejects_paths_outside_skills_agents_rules(tmp_path: Path) -> None:
    mf = tmp_path / "mf.json"
    assert manifest_cli("links", mf) == (1, "")
    lines = (
        "skills/x\t/s/x\nagents/y.md\t/s/y.md\nrules/r.md\t/s/r.md\nrules/sub\t/s/sub\n"
        "skills/../../etc\t/e\n../z\t/z\nskills/..\t/d\nrules/..\t/d\nhooks/h\t/h\nnotab\n"
    )
    assert manifest_cli("set-links", mf, lines) == (0, "")
    expected = "agents/y.md\t/s/y.md\nrules/r.md\t/s/r.md\nrules/sub\t/s/sub\nskills/x\t/s/x\n"
    assert manifest_cli("links", mf) == (0, expected)
    mf.write_text("{broken")
    assert manifest_cli("links", mf)[0] == 2


def plugin_names(kind: str, plugins: Path) -> list[str]:
    proc = subprocess.run(
        [sys.executable, "-E", "-s", "-m", "dotfiles_tools.claude_accounts.plugins", kind, str(plugins)],
        capture_output=True,
        text=True,
        cwd=ROOT / "tools/py",
        check=True,
    )
    return proc.stdout.split()


def test_plugin_names_follow_installed_paths_then_fall_back_to_cache(tmp_path: Path) -> None:
    plugins = tmp_path / "plugins"
    live = plugins / "cache/mkt/sp/2.0"
    stale = plugins / "cache/mkt/sp/1.0"
    for root, skill in ((live, "brainstorming"), (stale, "old-skill")):
        (root / "skills" / skill).mkdir(parents=True)
        (root / "skills" / skill / "SKILL.md").write_text("")
    (live / "agents").mkdir()
    (live / "agents/reviewer.md").write_text("---\n")
    (plugins / "installed_plugins.json").write_text(json.dumps({"plugins": {"sp@mkt": [{"installPath": str(live)}]}}))
    assert plugin_names("skills", plugins) == ["brainstorming"]
    assert plugin_names("agents", plugins) == ["reviewer.md"]
    (plugins / "installed_plugins.json").write_text("{broken")
    assert plugin_names("skills", plugins) == ["brainstorming", "old-skill"]
    assert plugin_names("skills", tmp_path / "absent") == []
