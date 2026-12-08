#!/bin/bash
# gsd/uninstall.sh: undo gsd/setup.sh in every Claude account
#
# Removes <cdir>/skills/gsd-* and <cdir>/agents/gsd-*.md only when they are
# symlinks into ~/.claude/skills or ~/.claude/agents, and removes only the
# gsd hook entries from <cdir>/settings.local.json. GSD itself in ~/.claude
# is left alone — this script only prints how to remove it.

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

ux_header "GSD Uninstall"

for acct in $(_claude_resolve_account --list); do
	cdir=$(_claude_resolve_account "$acct") || continue
	[ -d "$cdir" ] || continue
	removed=0
	for link in "${cdir}"/skills/gsd-* "${cdir}"/agents/gsd-*.md; do
		[ -L "$link" ] || continue
		case "$(readlink "$link")" in
		"${GSD_SRC}/skills/gsd-"* | "${GSD_SRC}/agents/gsd-"*)
			rm "$link" && removed=$((removed + 1))
			;;
		*) ux_warning "${acct}: ${link} is not our link — left alone" ;;
		esac
	done
	hooks="unchanged"
	if [ -f "${cdir}/settings.local.json" ] &&
		! hooks=$(_gsd_hooks remove "${cdir}/settings.local.json"); then
		ux_warning "${acct}: hook removal failed — ${cdir}/settings.local.json left as is"
		hooks="skipped"
	fi
	ux_success "${acct}: removed ${removed} links, hooks ${hooks}"
done

ux_section "Next (run by hand if you want GSD gone entirely)"
ux_bullet "env -u CLAUDE_CONFIG_DIR npx get-shit-done-cc@latest --claude --global --uninstall   # GSD's own uninstaller; flags: --help"
exit 0
