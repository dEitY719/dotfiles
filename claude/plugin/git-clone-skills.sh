#!/usr/bin/env bash
# claude/plugin/git-clone-skills.sh
#
# First-time clone of every skill repository listed in the plugin manifest
# (claude/plugin/marketplaces.json) into the skills workspace.
#
# Companion to git-pull-skills.sh: that one refreshes repositories already
# on disk, this one brings the missing ones down. Idempotent by design — a
# destination that is already a git repo is reported and left untouched,
# never deleted or overwritten (refreshing it is git-pull-skills' job). A
# destination that exists without .git (e.g. a clone interrupted by Ctrl+C)
# is warned about and counted as a failure — still never deleted.
#
# The repository list is read from the manifest at run time; nothing is
# hard-coded here, so adding a marketplace to marketplaces.json is the only
# step needed to have it cloned.
#
# Optional per-machine folder map (#2241): skills-workspace.local.json next to
# the manifest (gitignored) maps a repo name to the folder it is cloned into,
# e.g. {"alpha-skills": "alpha"}. Repos it does not name keep <repo> as the
# folder; no file means no renaming. git-pull-skills.sh and
# _skill_workspace_dirs enumerate folders on disk, so renamed clones stay
# covered by them without reading this file. Limit: a consumer that hard-codes
# a repo folder (scripts/measure-skill-descriptions.sh -> authoring-skills)
# does not follow the map, so leave such repos unmapped.
#
# Monorepo (#2533): skills-monorepo.json next to the manifest names the skills
# monorepo. It is cloned into the target, and manifest repos that exist under
# its plugins_dir are not cloned one by one. A target that already holds
# individual clones gets the monorepo beside it (<target>-monorepo) plus a
# warning with the manual switch steps.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load UX library for semantic log colors (#1114)
UX_LIB="$SCRIPT_DIR/../../shell-common/tools/ux_lib/ux_lib.sh"
if [ -t 1 ] && [ -r "$UX_LIB" ]; then
	# shellcheck source=../../shell-common/tools/ux_lib/ux_lib.sh
	source "$UX_LIB"
else
	UX_PRIMARY="" UX_SUCCESS="" UX_ERROR="" UX_WARNING="" UX_INFO="" UX_MUTED="" UX_RESET="" UX_BOLD=""
	ux_header() { printf '\n=== %s ===\n' "$1"; }
	ux_section() { printf '\n--- %s ---\n' "$1"; }
	ux_success() { printf 'OK: %s\n' "$1"; }
	ux_error() { printf 'ERR: %s\n' "$1" >&2; }
	ux_warning() { printf 'WARN: %s\n' "$1"; }
	ux_info() { printf 'INFO: %s\n' "$1"; }
	ux_bullet() { printf '  * %s\n' "$1"; }
fi

# Host pinning SSOT (#703 / #1403 / #1407). Prefer $SHELL_COMMON, fall back to
# this script's own tree rather than $HOME so a foreign checkout stays
# self-consistent; github.com is the last-resort default, matching
# _gh_resolve_host's own fail-safe branch.
GH_HOST_LIB="${SHELL_COMMON:-$SCRIPT_DIR/../../shell-common}/lib/gh_host.sh"
if [ -r "$GH_HOST_LIB" ]; then
	# shellcheck source=../../shell-common/lib/gh_host.sh
	. "$GH_HOST_LIB"
fi
if command -v _gh_resolve_host >/dev/null 2>&1; then
	GH_TARGET_HOST="$(_gh_resolve_host)"
else
	GH_TARGET_HOST=""
fi
[ -n "$GH_TARGET_HOST" ] || GH_TARGET_HOST="github.com"

TARGET_DIR="${SKILLS_DIR:-$HOME/para/project/skills}"
MANIFEST="$SCRIPT_DIR/marketplaces.json"
OWNER_FILTER="dEitY719"
ALL_OWNERS=false
DRY_RUN=false
NO_UPSTREAM=false

_usage() {
	cat <<USAGE
Usage: git-clone-skills.sh [options]

Clone every skill repository listed in the plugin manifest into the skills
workspace. Repositories already present on disk are skipped, never touched.

Options:
  --dry-run             List what would be cloned without writing anything to disk
  --all                 Clone every repository in the manifest (no owner filter)
  --owner <owner>       Owner to filter the manifest by (default: dEitY719)
  --manifest <path>     Manifest to read the repository list from
                        (default: claude/plugin/marketplaces.json)
  --no-upstream         Do not query gh for fork parents / add upstream remotes
  --target <dir>        Directory to clone into, created when missing
                        (default: \$SKILLS_DIR, else ~/para/project/skills)
  -h, --help, help      Show this help message

Repo overlay (optional, per machine, gitignored):
  skills-workspace-repos.local.json next to the manifest adds repositories,
  same shape as the manifest, e.g. {"delta": "corp/delta-skills"}; the key
  is only a label. Its entries skip the owner filter. An entry with the same
  repo name as a manifest entry replaces it (clone a fork or mirror instead).
  Existing clones keep their origin (warned about), and repos the monorepo
  provides are not cloned (the entry is the standalone fallback once the
  monorepo config no longer provides the repo).

Folder map (optional, per machine, gitignored):
  skills-workspace.local.json next to the manifest maps a repo name to the
  folder it is cloned into, e.g. {"alpha-skills": "alpha"}. Folder names must
  be plain names ([A-Za-z0-9._-], no leading dot); anything else aborts.

Monorepo (optional):
  skills-monorepo.json next to the manifest, {"repo": "<owner>/<repo>",
  "plugins_dir": "plugins"}, is cloned into the target; manifest repos found
  under its plugins_dir are skipped. skills-monorepo.local.json (gitignored)
  overrides its keys. A target holding individual clones gets the monorepo
  at <target>-monorepo and a warning with the manual switch steps.
USAGE
}

# Parse options
while [ $# -gt 0 ]; do
	case "$1" in
	--dry-run)
		DRY_RUN=true
		shift
		;;
	--all)
		ALL_OWNERS=true
		shift
		;;
	--no-upstream)
		NO_UPSTREAM=true
		shift
		;;
	--owner)
		if [ -z "${2:-}" ]; then
			ux_error "--owner requires an owner argument."
			exit 2
		fi
		OWNER_FILTER="$2"
		shift 2
		;;
	--owner=*)
		OWNER_FILTER="${1#*=}"
		shift
		;;
	--manifest)
		if [ -z "${2:-}" ]; then
			ux_error "--manifest requires a path argument."
			exit 2
		fi
		MANIFEST="$2"
		shift 2
		;;
	--manifest=*)
		MANIFEST="${1#*=}"
		shift
		;;
	--target)
		if [ -z "${2:-}" ]; then
			ux_error "--target requires a directory argument."
			exit 2
		fi
		TARGET_DIR="$2"
		shift 2
		;;
	--target=*)
		TARGET_DIR="${1#*=}"
		shift
		;;
	-h | --help | help)
		_usage
		exit 0
		;;
	*)
		ux_error "Unknown argument: $1"
		_usage >&2
		exit 2
		;;
	esac
done

# Clone URLs come only from _gh_ref_url (#2554); without it none can be built.
if ! command -v _gh_ref_url >/dev/null 2>&1; then
	ux_error "_gh_ref_url not found ($GH_HOST_LIB): cannot build clone URLs."
	exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
	ux_error "jq is required to read the plugin manifest but was not found in PATH."
	ux_info "Install jq (e.g. 'sudo apt install jq') and re-run."
	exit 1
fi

if [ ! -r "$MANIFEST" ]; then
	ux_error "Manifest not found or unreadable: $MANIFEST"
	exit 1
fi

# Plain-name allowlist for owners, repo names and folders: rejects '/', '..',
# absolute paths and leading dots (git-pull-skills skips hidden folders).
FOLDER_RE='^[A-Za-z0-9][A-Za-z0-9._-]*$'

# _read_repo_slugs — emit the manifest's "<owner>/<repo>" values, one per line.
#
# Non-string values are ignored so a future manifest that grows nested objects
# cannot turn into bogus clone targets. sort -u collapses two marketplaces that
# happen to name the same repository.
#
# Override (#2544): a well-formed overlay value whose <repo> part equals a
# manifest slug's <repo> part replaces that manifest slug, so a fork or mirror
# can be cloned without a folder clash. Malformed overlay values take no part
# (the slug loop still reports them).
_read_repo_slugs() {
	local overrides='[]'
	if [ -n "$REPO_OVERLAY" ]; then
		overrides="$(jq -c --arg re "$FOLDER_RE" \
			'[.[] | split("/") | select(length == 2 and all(.[]; test($re))) | .[1] | ascii_downcase]' \
			"$REPO_OVERLAY")" || return 1
	fi
	jq -r --argjson all "$ALL_OWNERS" --arg owner "$OWNER_FILTER" --argjson ov "$overrides" \
		'.[] | select(type == "string") | select($all or startswith($owner + "/"))
		| select(split("/") as $p | ($p | length) == 2 and ($ov | index([$p[1] | ascii_downcase]) != null) | not)' \
		"$MANIFEST" || return 1
	# Overlay entries are an explicit per-machine opt-in: no owner filter.
	[ -z "$REPO_OVERLAY" ] || jq -r '.[]' "$REPO_OVERLAY"
}

# _in_overlay <slug> — rc 0 when the repo overlay names exactly <slug>.
_in_overlay() {
	[ -n "$REPO_OVERLAY" ] && jq -e --arg s "$1" 'any(.[]; . == $s)' "$REPO_OVERLAY" >/dev/null
}

# Repo overlay (#2244): skills-workspace-repos.local.json next to the manifest
# (gitignored) adds {"<name>": "<owner>/<repo>"} entries on top of the tracked
# manifest, e.g. repos that must not be named in a public file. The key is
# only a label (only the values are read), as in marketplaces.json. Deliberately
# NOT marketplaces.local.json: the plugin-sync hook writes every installed
# marketplace there (third-party ones included, all would be cloned) and
# restore.sh registers every entry there as a plugin marketplace.
REPO_OVERLAY="$(dirname "$MANIFEST")/skills-workspace-repos.local.json"
if [ -e "$REPO_OVERLAY" ]; then
	if ! jq -e 'type == "object" and all(.[]; type == "string")' "$REPO_OVERLAY" >/dev/null 2>&1; then
		ux_error "Repo overlay must be a JSON object of \"<name>\": \"<owner>/<repo>\" strings: $REPO_OVERLAY"
		exit 1
	fi
else
	REPO_OVERLAY=""
fi

if ! REPO_SLUGS="$(_read_repo_slugs 2>/dev/null | LC_ALL=C sort -u)"; then
	ux_error "Failed to read repository list from manifest: $MANIFEST"
	exit 1
fi

# Folder map (#2241): validated up front (FOLDER_RE) so a bad entry aborts
# before any directory is created.
FOLDER_MAP="$(dirname "$MANIFEST")/skills-workspace.local.json"
if [ -e "$FOLDER_MAP" ]; then
	if ! jq -e 'type == "object" and all(.[]; type == "string")' "$FOLDER_MAP" >/dev/null 2>&1; then
		ux_error "Folder map must be a JSON object of \"<repo>\": \"<folder>\" strings: $FOLDER_MAP"
		exit 1
	fi
	BAD_FOLDERS="$(jq -r --arg re "$FOLDER_RE" \
		'to_entries[] | select(.value | test($re) | not) | "\(.key) -> \(.value | @json)"' "$FOLDER_MAP")"
	if [ -n "$BAD_FOLDERS" ]; then
		ux_error "Invalid folder name in $FOLDER_MAP (plain name only: no '/', '..', absolute path or leading dot):"
		while IFS= read -r bad; do ux_error "  $bad"; done <<<"$BAD_FOLDERS"
		exit 1
	fi
	# Reject duplicate targets before anything is cloned, so a bad map never
	# leaves a half-finished run behind.
	DUP_FOLDERS="$(jq -r '[.[]] | group_by(.)[] | select(length > 1)[0]' "$FOLDER_MAP")"
	if [ -n "$DUP_FOLDERS" ]; then
		ux_error "Folder map maps several repositories to the same folder ($FOLDER_MAP): $(printf '%s' "$DUP_FOLDERS" | tr '\n' ' ')"
		exit 1
	fi
else
	FOLDER_MAP=""
fi

# _monorepo_config <dir> — print "<owner>/<repo><TAB><plugins_dir>" from
# <dir>/skills-monorepo.json, whose keys skills-monorepo.local.json (gitignored)
# overrides (#2533 F-1). Prints nothing when neither file exists or repo is "".
# Returns 1 on a malformed file. No host here: clone URLs use the resolved host.
_monorepo_config() {
	local files=() line repo plugins re='^[A-Za-z0-9][A-Za-z0-9._-]*$'
	[ ! -e "$1/skills-monorepo.json" ] || files+=("$1/skills-monorepo.json")
	[ ! -e "$1/skills-monorepo.local.json" ] || files+=("$1/skills-monorepo.local.json")
	[ ${#files[@]} -gt 0 ] || return 0
	line="$(jq -rs 'if all(type == "object") then add | "\(.repo // "")\t\(.plugins_dir // "plugins")" else error end' \
		"${files[@]}" 2>/dev/null)" || return 1
	repo="${line%%$'\t'*}" plugins="${line#*$'\t'}"
	[ -n "$repo" ] || return 0
	[[ "${repo%%/*}" =~ $re ]] && [[ "${repo#*/}" =~ $re ]] && [[ "$plugins" =~ $re ]] || return 1
	printf '%s\t%s\n' "$repo" "$plugins"
}

# _monorepo_switch_hint <target> <monorepo_dir> — the manual switch (#2533 F-2).
# Renaming is never automatic: the old tree may hold unpushed work.
_monorepo_switch_hint() {
	ux_warning "$1 holds individual clones (pre-monorepo layout); the monorepo is at $2. Its members there are no longer updated. Switch by hand:"
	ux_bullet "1. confirm: no unpushed work in $1/*, and $2 is up to date"
	ux_bullet "2. mv $1 $1.pre-monorepo"
	ux_bullet "3. mv $2 $1"
	ux_bullet "4. run skills-sync: it re-clones the repos that are not in the monorepo"
	ux_bullet "note: linked worktrees keep absolute gitdir paths; after the mv run 'git worktree repair' in each affected clone"
}

if ! MONO_LINE="$(_monorepo_config "$(dirname "$MANIFEST")")"; then
	ux_error "Invalid skills-monorepo config next to $MANIFEST (need {\"repo\": \"<owner>/<repo>\", \"plugins_dir\": \"<name>\"})"
	exit 1
fi
MONO_REPO="${MONO_LINE%%$'\t'*}"
MONO_PLUGINS="${MONO_LINE#*$'\t'}"
MONO_DIR=""

ux_header "Git Clone Skills: $TARGET_DIR"
ux_info "Manifest: $MANIFEST"
ux_info "Host: $GH_TARGET_HOST"
if $ALL_OWNERS; then
	ux_info "Owner filter: (none, --all)"
else
	ux_info "Owner filter: $OWNER_FILTER"
fi
[ -z "$REPO_OVERLAY" ] || ux_info "Repo overlay: $REPO_OVERLAY"
# Name every manifest slug an overlay entry replaced (#2544), so the swap is visible.
if [ -n "$REPO_OVERLAY" ]; then
	while IFS= read -r slug; do
		if [ -n "$slug" ] && ! printf '%s\n' "$REPO_SLUGS" | grep -Fxq -- "$slug"; then
			ux_info "${slug#*/}: manifest $slug replaced by repo overlay"
		fi
	done <<<"$(jq -r --argjson all "$ALL_OWNERS" --arg owner "$OWNER_FILTER" \
		'.[] | select(type == "string") | select($all or startswith($owner + "/")) | select(test("^[^/]+/[^/]+$"))' "$MANIFEST")"
fi
[ -z "$FOLDER_MAP" ] || ux_info "Folder map: $FOLDER_MAP"
[ -z "$MONO_REPO" ] || ux_info "Monorepo: $MONO_REPO ($MONO_PLUGINS/)"
if $DRY_RUN; then
	ux_info "Mode: DRY-RUN (no disk modifications)"
fi

TOTAL=0
CLONED=0
ALREADY=0
UPSTREAM_ADDED=0
FAILED=0
IN_MONO=0
USED_FOLDERS="|"

# _register_upstream OWNER REPO DIR
#
# Detect whether <OWNER>/<REPO> is a fork and, if so, add its parent as the
# `upstream` remote of the freshly cloned DIR. Best-effort by contract: a
# missing / unauthenticated / failing `gh`, or JSON this script cannot parse,
# warns and returns 0 — an undetectable fork must never turn a good clone
# into a failure.
#
# Every gh call carries BOTH halves of the #1403/#1407 host-pinning contract:
# the GH_HOST= prefix pins the server, and an explicit <owner>/<repo> pins the
# repository. Neither substitutes for the other — a bare `gh repo view --json
# parent` would answer for whatever repo the *current directory* resolves to.
#
# `gh repo view` takes that repository POSITIONALLY and has no --repo flag
# (--repo belongs to gh pr / gh issue / gh api). Spelling it `--repo <slug>`
# here made every call exit 1 with `unknown flag: --repo`, which this
# function's own warning path then swallowed.
_register_upstream() {
	local owner="$1" repo="$2" dir="$3"
	local gh_json parent_slug up_url

	if git -C "$dir" config --get remote.upstream.url >/dev/null 2>&1; then
		ux_info "$repo: upstream remote already configured (left as is)"
		return 0
	fi

	if ! command -v gh >/dev/null 2>&1; then
		ux_warning "$repo: gh not found (upstream detection skipped)"
		return 0
	fi

	if ! gh_json="$(GH_HOST="$GH_TARGET_HOST" gh repo view "$owner/$repo" --json parent 2>/dev/null)" ||
		[ -z "$gh_json" ]; then
		ux_warning "$repo: gh repo view failed (upstream detection skipped)"
		return 0
	fi

	if ! parent_slug="$(printf '%s' "$gh_json" |
		jq -r '.parent | if type == "object" then "\(.owner.login)/\(.name)" else "" end' 2>/dev/null)"; then
		ux_warning "$repo: could not parse gh JSON (upstream detection skipped)"
		return 0
	fi

	case "$parent_slug" in
	"" | null | */ | */*/*)
		ux_info "$repo: not a fork (no upstream remote added)"
		return 0
		;;
	esac

	if ! up_url="$(_gh_ref_url "$parent_slug" "$GH_TARGET_HOST")"; then
		ux_warning "$repo: unrecognized upstream reference '$parent_slug' (no upstream remote added)"
		return 0
	fi
	if git -C "$dir" remote add upstream "$up_url" >/dev/null 2>&1; then
		ux_success "$repo: upstream remote added ($parent_slug)"
		UPSTREAM_ADDED=$((UPSTREAM_ADDED + 1))
	else
		ux_warning "$repo: failed to add upstream remote ($parent_slug)"
	fi
	return 0
}

# The target directory is created on demand — unlike git-pull-skills.sh, a
# missing workspace is the normal first-run state, not an error. Skipped in
# dry-run so the mode stays side-effect free.
if ! $DRY_RUN && [ ! -d "$TARGET_DIR" ]; then
	if ! mkdir -p "$TARGET_DIR" 2>/dev/null; then
		ux_error "Could not create target directory: $TARGET_DIR"
		exit 1
	fi
	ux_info "Created target directory: $TARGET_DIR"
fi

# _dir_has_entries <dir> — rc 0 when <dir> holds anything (dotfiles included).
_dir_has_entries() {
	local e
	for e in "$1"/* "$1"/.[!.]* "$1"/..?*; do
		[ -e "$e" ] || [ -L "$e" ] && return 0
	done
	return 1
}

# _has_child_clone <dir> — rc 0 when a direct child of <dir> is a git clone
# (.git dir or file): only that marks the pre-monorepo layout, not stray files.
_has_child_clone() {
	local e
	for e in "$1"/*/.git; do
		[ -e "$e" ] && return 0
	done
	return 1
}

# Without the monorepo, cloning its members one by one into the target would
# leave a false pre-monorepo layout behind for the next run: skip them all.
MONO_UNAVAILABLE=false
if [ -n "$MONO_REPO" ]; then
	MONO_DIR="$TARGET_DIR"
	if [ -e "$TARGET_DIR/.git" ]; then
		:
	elif _has_child_clone "$TARGET_DIR"; then
		MONO_DIR="${TARGET_DIR%/}-monorepo"
		_monorepo_switch_hint "${TARGET_DIR%/}" "$MONO_DIR"
	elif _dir_has_entries "$TARGET_DIR"; then
		ux_warning "$TARGET_DIR is not empty and not a git clone: monorepo $MONO_REPO not cloned (move its entries away and re-run)"
		FAILED=$((FAILED + 1))
		MONO_UNAVAILABLE=true
	fi
	if ! mono_url="$(_gh_ref_url "$MONO_REPO" "$GH_TARGET_HOST")"; then
		ux_error "$MONO_REPO: unrecognized monorepo reference"
		FAILED=$((FAILED + 1))
		MONO_UNAVAILABLE=true
	fi
	if $MONO_UNAVAILABLE; then
		:
	elif [ -e "$MONO_DIR/.git" ]; then
		ux_info "$MONO_REPO: monorepo already present at $MONO_DIR (skipped)"
	elif $DRY_RUN; then
		ux_info "$MONO_REPO: would clone monorepo $mono_url -> $MONO_DIR (dry-run)"
	elif git clone "$mono_url" "$MONO_DIR" >/dev/null 2>&1; then
		ux_success "$MONO_REPO: monorepo cloned from $mono_url"
	else
		ux_error "$MONO_REPO: monorepo git clone failed ($mono_url)"
		FAILED=$((FAILED + 1))
		MONO_UNAVAILABLE=true
	fi
	if $MONO_UNAVAILABLE; then
		ux_warning "Individual clones skipped: monorepo $MONO_REPO is not available"
		REPO_SLUGS=""
	fi
fi

while IFS= read -r slug; do
	[ -n "$slug" ] || continue

	case "$slug" in
	*/*/* | /* | */)
		ux_warning "Malformed manifest entry (expected <owner>/<repo>): $slug"
		FAILED=$((FAILED + 1))
		continue
		;;
	*/*) ;;
	*)
		ux_warning "Malformed manifest entry (expected <owner>/<repo>): $slug"
		FAILED=$((FAILED + 1))
		continue
		;;
	esac

	repo_owner="${slug%%/*}"
	repo_name="${slug#*/}"
	# repo_name becomes a folder under TARGET_DIR when unmapped: reject '..', '.',
	# leading dots and other non-plain names (overlay entries are free-form).
	# The owner lands in the clone URL, so it gets the same plain-name check.
	if ! [[ "$repo_name" =~ $FOLDER_RE ]] || ! [[ "$repo_owner" =~ $FOLDER_RE ]]; then
		ux_warning "Malformed manifest entry (invalid owner or repository name): $slug"
		FAILED=$((FAILED + 1))
		continue
	fi
	TOTAL=$((TOTAL + 1))
	# GitHub slugs are case-insensitive, so an overlay may spell the repo in
	# another case (#2548): local names follow the manifest spelling, the clone
	# URL keeps the overlay spelling, and a clone at either spelling is reused.
	if ! clone_url="$(_gh_ref_url "$slug" "$GH_TARGET_HOST")"; then
		ux_warning "$slug: unrecognized repository reference (skipped)"
		FAILED=$((FAILED + 1))
		continue
	fi
	ov_name="$repo_name"
	in_ov=false
	if _in_overlay "$slug"; then
		in_ov=true
		repo_name="$(jq -r --arg r "$repo_name" \
			'first(.[] | strings | split("/") | select(length == 2) | .[1] | select(ascii_downcase == ($r | ascii_downcase))) // $r' "$MANIFEST")"
	fi

	# Matched against the plugins_dir listing, not one path, so overlay-only
	# entries in another case are found on case-sensitive filesystems too.
	in_mono=false
	if [ -n "$MONO_DIR" ]; then
		shopt -s nocasematch
		for d in "$MONO_DIR/$MONO_PLUGINS"/*/; do
			d="${d%/}"
			[[ "${d##*/}" == "$repo_name" ]] && in_mono=true && break
		done
		shopt -u nocasematch
	fi
	if $in_mono; then
		if $in_ov; then
			ux_info "$repo_name: in monorepo $MONO_REPO (skipped; overlay entry kept as standalone fallback)"
		else
			ux_info "$repo_name: in monorepo $MONO_REPO (skipped)"
		fi
		IN_MONO=$((IN_MONO + 1))
		continue
	fi

	folder="$repo_name"
	[ -z "$FOLDER_MAP" ] || folder="$(jq -r --arg r "$repo_name" '.[$r] // $r' "$FOLDER_MAP")"
	case "$USED_FOLDERS" in
	*"|$folder|"*)
		ux_warning "$repo_name: folder '$folder' is already used by another repository (fix ${FOLDER_MAP:-skills-workspace.local.json}${REPO_OVERLAY:+ or $REPO_OVERLAY})"
		FAILED=$((FAILED + 1))
		continue
		;;
	esac
	USED_FOLDERS="$USED_FOLDERS$folder|"
	dest_dir="$TARGET_DIR/$folder"
	# An unmapped clone made earlier under the overlay spelling is this repo.
	if [ "$folder" = "$repo_name" ] && [ ! -e "$dest_dir/.git" ] && [ -e "$TARGET_DIR/$ov_name/.git" ]; then
		dest_dir="$TARGET_DIR/$ov_name"
	fi

	# Idempotency: an existing git repo is reported and never modified. A
	# non-repo directory is a broken leftover: fail loudly, never delete.
	if [ -e "$dest_dir" ] && [ ! -e "$dest_dir/.git" ]; then
		ux_warning "$repo_name: $dest_dir exists but is not a git repository (remove it manually and re-run)"
		FAILED=$((FAILED + 1))
		continue
	fi
	# A mapped folder holding some other repository's clone must not pass as
	# "already present": this repo would silently never be cloned. Checked before
	# the overlay warning, which would otherwise advise repointing that clone.
	if [ "$folder" != "$repo_name" ] && [ -e "$dest_dir" ]; then
		origin="$(git -C "$dest_dir" config --get remote.origin.url 2>/dev/null)"
		origin="${origin%/}"
		shopt -s nocasematch
		same=false
		case "$origin" in */"$repo_name" | */"$repo_name".git) same=true ;; esac
		shopt -u nocasematch
		if ! $same; then
			ux_warning "$repo_name: mapped folder $dest_dir holds a different repository (fix ${FOLDER_MAP})"
			FAILED=$((FAILED + 1))
			continue
		fi
	fi
	# An existing clone keeps its origin, so an overlay fork/mirror (#2544) would
	# silently not apply: say so. The origin URL is not printed (may hold a token).
	existing="$dest_dir"
	[ -e "$existing/.git" ] || existing="$TARGET_DIR/$repo_name"
	[ -e "$existing/.git" ] || existing="$TARGET_DIR/$ov_name"
	if [ -e "$existing/.git" ] && $in_ov; then
		origin="$(git -C "$existing" config --get remote.origin.url 2>/dev/null)"
		origin="${origin%/}"
		# GitHub slugs are case-insensitive, like the override match above.
		shopt -s nocasematch
		case "${origin%.git}" in
		*[:/]"$slug") ;;
		*) ux_warning "$repo_name: $existing origin is not overlay $slug (switch by hand: git -C $existing remote set-url origin $clone_url)" ;;
		esac
		shopt -u nocasematch
	fi
	# A clone kept under the default name from before the map existed would
	# otherwise be cloned a second time, duplicating its skills in the workspace.
	if [ "$folder" != "$repo_name" ] && [ ! -e "$dest_dir" ]; then
		for d in "$repo_name" "$ov_name"; do
			[ -e "$TARGET_DIR/$d/.git" ] || continue
			ux_warning "$repo_name: already cloned as '$d' (mapped folder '$folder' not created; rename the folder or drop the map entry)"
			ALREADY=$((ALREADY + 1))
			continue 2
		done
	fi
	if [ -e "$dest_dir" ]; then
		ux_info "$repo_name: already present (skipped)"
		ALREADY=$((ALREADY + 1))
		continue
	fi

	if $DRY_RUN; then
		ux_info "$repo_name: would clone $clone_url -> $dest_dir (dry-run)"
		CLONED=$((CLONED + 1))
		continue
	fi

	if ! git clone "$clone_url" "$dest_dir" >/dev/null 2>&1; then
		ux_error "$repo_name: git clone failed ($clone_url)"
		FAILED=$((FAILED + 1))
		continue
	fi

	ux_success "$repo_name: cloned from $clone_url"
	CLONED=$((CLONED + 1))

	$NO_UPSTREAM || _register_upstream "$repo_owner" "$ov_name" "$dest_dir"
done <<EOF
$REPO_SLUGS
EOF

ux_section "Summary"
ux_bullet "Total: $TOTAL"
if $DRY_RUN; then
	ux_bullet "Would clone: $CLONED"
else
	ux_bullet "Cloned: $CLONED"
fi
ux_bullet "Already present: $ALREADY"
[ -z "$MONO_REPO" ] || ux_bullet "In monorepo: $IN_MONO"
ux_bullet "Upstream added: $UPSTREAM_ADDED"
ux_bullet "Failed: $FAILED"

if [ "$FAILED" -gt 0 ]; then
	exit 1
fi

exit 0
