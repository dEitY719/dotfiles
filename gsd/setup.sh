#!/bin/bash
# gsd/setup.sh: expose the GSD (get-shit-done) install in ~/.claude to every
#               enabled Claude account
#
# PURPOSE: the GSD installer follows CLAUDE_CONFIG_DIR, which a plain terminal
#          does not export, so skills/agents/hooks land only in ~/.claude.
#          This links <cdir>/skills/gsd-* and <cdir>/agents/gsd-*.md to that
#          copy and merges the gsd hook entries into <cdir>/settings.local.json
#          (not settings.json: claude/setup.sh rewrites that from the SSOT).
#          Workflows (~/.claude/get-shit-done/) and hook scripts are referenced
#          by absolute path, so they need no per-account copy.
# WHEN TO RUN: Manually (opt-in), after installing or updating GSD. Not wired
#          into root ./setup.sh.
# Idempotent. Soft-fail: every problem is a warning and the script exits 0.

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
# shellcheck source=../shell-common/lib/setup/link.sh
. "${SHELL_COMMON}/lib/setup/link.sh" || exit 1

ux_header "GSD Setup"

if [ ! -f "${GSD_SRC}/skills/gsd-explore/SKILL.md" ]; then
	ux_warning "GSD not installed in ${GSD_SRC} — nothing to set up"
	ux_bullet "Install it first: env -u CLAUDE_CONFIG_DIR npx get-shit-done-cc@latest"
	ux_bullet "Then re-run: ./gsd/setup.sh"
	exit 0
fi

if [ "$(_dotfiles_setup_mode)" = "internal" ]; then
	ux_info "Internal mode (single account ~/.claude) — no account links needed"
	exit 0
fi

# _gsd_link_all <src glob dir> <pattern> <dest dir> — prints "<ok> <new>".
_gsd_link_all() {
	local src tgt ok=0 new=0
	for src in "$1"/$2; do
		[ -e "$src" ] || continue
		tgt="$3/${src##*/}"
		if [ -L "$tgt" ] && [ "$tgt" -ef "$src" ]; then
			ok=$((ok + 1))
			continue
		fi
		# keep: a link elsewhere or a real file/dir is the user's — warn, leave alone.
		dotfiles_ensure_link "$src" "$tgt" --on-mismatch keep >&2 || continue
		[ -L "$tgt" ] && [ "$tgt" -ef "$src" ] && ok=$((ok + 1)) && new=$((new + 1))
	done
	echo "$ok $new"
}

for acct in $(_claude_resolve_account --list); do
	cdir=$(_claude_resolve_account "$acct") || continue
	if [ ! -d "$cdir" ]; then
		ux_info "skip ${acct}: ${cdir} does not exist"
		continue
	fi
	mkdir -p "${cdir}/skills" "${cdir}/agents"
	read -r s_ok s_new < <(_gsd_link_all "${GSD_SRC}/skills" 'gsd-*' "${cdir}/skills")
	read -r a_ok a_new < <(_gsd_link_all "${GSD_SRC}/agents" 'gsd-*.md' "${cdir}/agents")
	if ! hooks=$(_gsd_hooks merge "${cdir}/settings.local.json" "${GSD_SRC}/settings.json"); then
		ux_warning "${acct}: hook merge failed — ${cdir}/settings.local.json left as is"
		hooks="skipped"
	fi
	ux_success "${acct}: skills ${s_ok} linked (${s_new} new), agents ${a_ok} linked (${a_new} new), hooks ${hooks}"
done

ux_info "Restart open Claude Code sessions to pick up skills, agents and hooks"
exit 0
