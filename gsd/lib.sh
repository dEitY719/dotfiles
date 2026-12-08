#!/bin/bash
# gsd/lib.sh: shared bootstrap for gsd/setup.sh and gsd/uninstall.sh
#
# Sourced, never executed. Loads ux_lib + the multi-account helpers
# (_claude_resolve_account, _dotfiles_setup_mode) the same way graphify/lib.sh
# does, and defines the source paths plus the hook merge/remove helper.

_GSD_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES_ROOT="${_GSD_DIR%/gsd}"
SHELL_COMMON="${DOTFILES_ROOT}/shell-common"

source "${SHELL_COMMON}/tools/ux_lib/ux_lib.sh"
# Both files carry the interactive guard; DOTFILES_FORCE_INIT lets a script load them.
DOTFILES_FORCE_INIT=1 . "${SHELL_COMMON}/env/claude.sh"
DOTFILES_FORCE_INIT=1 . "${SHELL_COMMON}/tools/integrations/claude.sh"

# Single source: the GSD installer run with CLAUDE_CONFIG_DIR unset lands here.
GSD_SRC="${HOME}/.claude"

# _gsd_hooks merge|remove <dst settings.local.json> [src settings.json]
# merge: copy every hook whose command contains /hooks/gsd- from src .hooks
#        into dst .hooks, deduped by exact command string per event.
# remove: drop those hooks from dst, then any group/event left empty.
# Other keys are preserved; dst is written atomically and backed up to
# <dst>.gsd.bak only when it changes. Prints "added N" / "removed N" /
# "unchanged"; exit 1 on unreadable JSON (file left untouched).
_gsd_hooks() {
	python3 - "$@" <<'PY'
import json, os, shutil, sys, tempfile

mode, dst = sys.argv[1], sys.argv[2]
MARK = "/hooks/gsd-"

def load(path):
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as f:
        return json.load(f)

def is_gsd(h):
    return MARK in str(h.get("command", ""))

try:
    data = load(dst)
    src = load(sys.argv[3]) if mode == "merge" else {}
except (OSError, ValueError) as e:
    print(f"cannot read JSON: {e}", file=sys.stderr)
    sys.exit(1)

hooks = data.get("hooks", {})
count = 0
if mode == "merge":
    for event, groups in (src.get("hooks") or {}).items():
        have = {h.get("command") for g in hooks.get(event, []) for h in g.get("hooks", [])}
        for g in groups:
            missing = [h for h in g.get("hooks", []) if is_gsd(h) and h.get("command") not in have]
            if missing:
                hooks.setdefault(event, []).append({**g, "hooks": missing})
                have.update(h.get("command") for h in missing)
                count += len(missing)
else:
    for event in list(hooks):
        kept = []
        for g in hooks[event]:
            inner = [h for h in g.get("hooks", []) if not is_gsd(h)]
            count += len(g.get("hooks", [])) - len(inner)
            if inner or not g.get("hooks"):
                kept.append({**g, "hooks": inner} if "hooks" in g else g)
        if kept:
            hooks[event] = kept
        else:
            del hooks[event]

if count == 0:
    print("unchanged")
    sys.exit(0)

if hooks:
    data["hooks"] = hooks
else:
    data.pop("hooks", None)
if os.path.exists(dst):
    shutil.copy2(dst, dst + ".gsd.bak")
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(dst) or ".", prefix=".settings.local.")
with os.fdopen(fd, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2, ensure_ascii=False)
    f.write("\n")
if os.path.exists(dst):
    shutil.copymode(dst, tmp)
os.replace(tmp, dst)
print(("added " if mode == "merge" else "removed ") + str(count))
PY
}
