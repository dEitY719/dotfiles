#!/usr/bin/env bash
# claude/plugin/git-subtree-pull-skills.sh
#
# Merge each plugin's upstream repository into the skills monorepo clone
# (#2550): for every plugins/<repo> folder whose <repo> the tracked manifest
# (marketplaces.json) names as "<owner>/<repo>", fetch the upstream default
# branch and "git subtree merge" it into plugins/<repo>.
#
# - Upstream URLs are absolute: _gh_ref_url (lib/gh_host.sh) turns each
#   manifest value into one. A marketplaces.json "<owner>/<repo>" shorthand
#   always means github.com (gh / Claude Code convention), never the
#   setup-mode host (#2554); the monorepo clone's URL is never consulted.
# - Idempotent: an upstream tip already in HEAD's history makes no commit.
# - A conflict aborts that repo's merge (tree restored) and is listed as
#   "manual pull needed"; the other repos still run.
# - Never pushes (except --sync --push): merges stay local, the summary says how many await a push.
# - --plugin <repo>[,..] (#2561) limits the run to those folders and reaches a
#   folder marketplaces.json does not name (upstream <monorepo-owner>/<repo>);
#   without it such folders are listed as excluded, with the reason.
#   <monorepo-owner> is the TRACKED skills-monorepo.json owner (#2566): the
#   .local.json overlay may point the clone at a GHES copy, whose owner does
#   not exist on github.com.
# - skills-ghes-only{,.local}.json (#2566): JSON arrays of plugins/<repo> names
#   that have no github.com upstream. Such a folder (when marketplaces.json does
#   not name it) is shown as "upstream 없음" and never fetched or counted as a
#   fetch failure.
# - skills-upstream{,.local}.json (#2569): {"<repo>": "<owner>/<repo>" | git URL}
#   re-points plugins/<repo> at an upstream the rules cannot reach (a fork of
#   someone else's repo). It beats both the marketplaces.json match and the
#   <monorepo-owner>/<repo> rule; the overlay's valid entries win per key; a bad
#   entry is warned about and its folder skipped (never the default upstream); an
#   unreadable file stops the run (fail closed). A remapped fork may carry
#   monorepo-only changes, so
#   --on-conflict upstream|ours lists the files and asks (unless --yes) first.
#   A key with no plugins/<repo> folder is skipped: silently for the tracked file
#   (it reaches every PC, #2571), with a warning for an overlay key (likely a typo)
#   or for a tracked key whose folder differs only in case.
# - --on-conflict (#2561), only for a repo whose subtree merge conflicts (a clean
#   merge keeps monorepo edits): abort (default) as above; upstream lists the
#   files, asks (unless --yes), merges with "-X subtree=<prefix> -X theirs" and
#   forces plugins/<repo> to the upstream tip's tree (verified); ours re-merges
#   with "-X ours". --plugin-test (opt-in) runs the plugin's npm test after a merge.
# - --status (#2561, skills-sync --upstream-status / skills-sync upstream): read-only
#   table of every plugins/<repo>; fetches objects only, no ref/tree change, any
#   branch. Ends with the next command (merge + push) or "모두 최신" (#2573).
# - Local-only changes (#2573): files under plugins/<repo> (all of them: adoption
#   replaces the whole folder) the monorepo changed since its last upstream import
#   and that differ from the upstream tip. --status counts them; --on-conflict upstream would
#   drop them, so it asks even with --yes and only --force-adopt skips that.
# - --all-plugins (#2573, skills-sync upstream pull --all): every folder, like
#   --status, instead of only marketplaces.json targets.
# - Root marketplace drift (#2582): the monorepo's root .claude-plugin/marketplace.json
#   lies outside every subtree prefix, so a merge never updates it. After each
#   merge plugins/<repo>/.claude-plugin/marketplace.json {name, description} is
#   compared with the root entries (the monorepo tests/marketplace-list.sh key);
#   drift only warns unless --sync-marketplace rewrites the root file (jq) and
#   commits it on top of the merge. Entries only the root has are never deleted.
# - --verify (#2582, skills-sync upstream verify): read-only check after a push —
#   HEAD pushed to origin, the CI run for HEAD, and each mirror's plugin.json
#   version (mirror <origin-owner>/<repo>). Exits 1 when any check is not green.
# - --sync (#2604, skills-sync upstream sync): the mirror producer loop. Every plugin
#   whose upstream is ahead (or --plugin) is merged with --sync-marketplace; one with
#   local-only changes is skipped and listed unless an explicit --on-conflict /
#   --force-adopt answers for it. Ends with an "upstream -> mirror" version list and
#   exits 1 when a fetch, merge, push or verify failed (a local-only skip is not one).
# - --push (only with --sync): the one place this script pushes. Refused before any
#   merge when origin is ahead or the push policy forbids github.com, and after the
#   merges when root marketplace drift is left; never forced. Then waits for the CI
#   run of the pushed commit and runs the --verify checks on it.
# - Upstream root files (#2619): changes to ROOT_PATHS in the upstream monorepo
#   (tracked skills-monorepo.json repo) sit outside every subtree prefix, so no merge
#   brings them. Every merge / --status / --dry-run / --sync run warns about the files
#   that upstream commits outside HEAD and after the checkpoint touched and whose
#   content still differs from HEAD (#2621). Warn only: never merged, exit code unchanged.
#   The checkpoint (<git-dir>/skills-sync-root-synced) moves by --root-synced [<sha>]
#   (no sha: the tip last reported, <git-dir>/skills-sync-root-reported) and when
#   --port-root leaves no file; a missing or damaged one means the full range.
# - --port-root (#2621, skills-sync upstream port-root): port those files as one local
#   commit, asking per file (--yes: all, --file <path>: only those). A file that cannot
#   be applied is reported, exits 1 and keeps the checkpoint where it was.
# Opt-in step of skills-sync (SKILLS_SYNC_SUBTREE_PULL=1, or --only subtree-pull).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

UX_LIB="$SCRIPT_DIR/../../shell-common/tools/ux_lib/ux_lib.sh"
if [ -t 1 ] && [ -r "$UX_LIB" ]; then
	# shellcheck source=../../shell-common/tools/ux_lib/ux_lib.sh
	source "$UX_LIB"
else
	ux_header() { printf '\n=== %s ===\n' "$1"; }
	ux_section() { printf '\n--- %s ---\n' "$1"; }
	ux_success() { printf 'OK: %s\n' "$1"; }
	ux_error() { printf 'ERR: %s\n' "$1" >&2; }
	ux_warning() { printf 'WARN: %s\n' "$1"; }
	ux_info() { printf 'INFO: %s\n' "$1"; }
	ux_bullet() { printf '  * %s\n' "$1"; }
fi

# Manifest value -> upstream URL is _gh_ref_url's job (#2554): no URL is ever
# composed here, so a missing helper is an error, not a guessed URL.
GH_HOST_LIB="${SHELL_COMMON:-$SCRIPT_DIR/../../shell-common}/lib/gh_host.sh"
if [ -r "$GH_HOST_LIB" ]; then
	# shellcheck source=../../shell-common/lib/gh_host.sh
	. "$GH_HOST_LIB"
fi

TARGET_DIR="${SKILLS_DIR:-$HOME/para/project/skills}"
TARGET_ARG="" # an explicit --target, repeated in the --status next command
MANIFEST="$SCRIPT_DIR/marketplaces.json"
DRY_RUN=false
STATUS=false
PLUGIN_TEST=false
SYNC_MARKETPLACE=false
VERIFY=false
ROOT_ACK="" # --root-synced <sha>, or "last" without one
PORT_ROOT=false
PORT_FILES="" # --file values, one per line
SYNC=false
PUSH=false
SKIP_RC=0 # exit code when nothing can run (no clone, dirty tree ..)
ON_CONFLICT=abort
YES=false
FORCE_ADOPT=false
ON_CONFLICT_SET=false # an explicit --on-conflict, so --force-adopt never overrides it silently
ALL_PLUGINS=false
SELECTED=$'\n'

_usage() {
	cat <<USAGE
Usage: git-subtree-pull-skills.sh [options]

Merge upstream changes of each monorepo plugins/<repo> registered in the
tracked manifest (claude/plugin/marketplaces.json) via git subtree. Local
merge commits only, pushed only by --sync --push. Conflicting repos are aborted and listed.

Options:
  --dry-run             Report which plugins have upstream changes; merge nothing
  --status              Read-only: every plugins/<repo> vs its upstream (ahead / same / unknown);
                        exits 1 when a fetch failed (skills-ghes-only repos are not failures)
  --plugin <r>[,<r>..]  Only these plugins/<repo>; also ones marketplaces.json lacks
                        (upstream <monorepo-owner>/<repo>). Unknown <repo>: exit 2
  --on-conflict <p>     abort (default) | upstream (adopt the upstream tree, asks
                        unless --yes) | ours (keep monorepo hunks on conflict;
                        asks unless --yes for a skills-upstream.json remapped repo)
  --yes                 Do not ask before --on-conflict upstream|ours changes files
                        (never skips the local-only-change question: --force-adopt)
  --force-adopt         --on-conflict upstream --yes, also overwriting local-only changes
  --all-plugins         Every plugins/<repo> like --status, not only marketplaces.json ones
  --plugin-test         After each merge run plugins/<repo>'s package.json test
                        (npm test, 300s cap; failure only warns). Runs upstream code
  --sync-marketplace    Rewrite the root .claude-plugin/marketplace.json entries of
                        each merged plugin and commit it (default: warn on drift only)
  --verify              Read-only: HEAD pushed, CI run for HEAD, mirror plugin.json
                        versions (exit 1 when one is not green)
  --sync                Merge every plugin whose upstream is ahead, with
                        --sync-marketplace; skip those with local-only changes
                        unless --on-conflict / --force-adopt is given
  --push                With --sync: then git push origin, wait for the CI run
                        (\$SKILLS_SYNC_VERIFY_TIMEOUT seconds, default 900) and verify
  --port-root           Show the diff of each upstream monorepo root file (scripts/, tests/,
                        CLAUDE.md ..) that differs, ask per file, commit the chosen ones
                        with the upstream content (local commit); records the checkpoint
                        when none is left. --yes: all of them, also over local adaptations
  --file <path>         With --port-root: only this file (repeatable)
  --root-synced [<sha>] Record that root-file changes up to <sha> (default: the upstream tip
                        last reported) are handled: no more warning for them
  --target <dir>        Skills workspace (default: \$SKILLS_DIR or ~/para/project/skills)
  --all-branches        Accepted for git-pull-skills.sh compatibility (ignored)
  -h, --help, help      Show this help message
USAGE
}

while [ $# -gt 0 ]; do
	case "$1" in
	--dry-run) DRY_RUN=true ;;
	--all-branches) ;;
	--status) STATUS=true DRY_RUN=true ;;
	--yes) YES=true ;;
	--force-adopt) FORCE_ADOPT=true ;;
	--all-plugins) ALL_PLUGINS=true ;;
	--plugin-test) PLUGIN_TEST=true ;;
	--sync-marketplace) SYNC_MARKETPLACE=true ;;
	--verify) VERIFY=true ;;
	--sync) SYNC=true SYNC_MARKETPLACE=true SKIP_RC=1 ;;
	--push) PUSH=true ;;
	--port-root) PORT_ROOT=true SKIP_RC=1 ;;
	--file=*)
		# An empty value (unset variable) must not turn into a silent no-op.
		if [ -z "${1#*=}" ]; then
			ux_error "--file requires a value."
			exit 2
		fi
		PORT_FILES+="${1#*=}"$'\n'
		;;
	--root-synced)
		# No sha: the tip last reported. An empty one is an unset variable, not "no sha".
		case "${2--}" in -*) ROOT_ACK=last SKIP_RC=1 ;; *)
			set -- "$1=$2" "${@:3}"
			continue
			;;
		esac
		;;
	--plugin | --on-conflict | --file)
		if [ -z "${2:-}" ]; then
			ux_error "$1 requires a value."
			exit 2
		fi
		set -- "$1=$2" "${@:3}"
		continue
		;;
	--plugin=*)
		IFS=, read -ra _sel <<<"${1#*=}"
		# An empty value (unset variable) must not widen the run to every plugin.
		if [ ${#_sel[@]} -eq 0 ]; then
			ux_error "--plugin requires a value."
			exit 2
		fi
		for p in ${_sel[@]+"${_sel[@]}"}; do
			if [[ ! "$p" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
				ux_error "--plugin: invalid repo name '$p'"
				exit 2
			fi
			SELECTED+="$p"$'\n'
		done
		;;
	--on-conflict=*)
		ON_CONFLICT="${1#*=}" ON_CONFLICT_SET=true
		case "$ON_CONFLICT" in abort | upstream | ours) ;; *)
			ux_error "--on-conflict: abort | upstream | ours (got '$ON_CONFLICT')"
			exit 2
			;;
		esac
		;;
	--root-synced=*)
		ROOT_ACK="${1#*=}" SKIP_RC=1
		if [[ ! "$ROOT_ACK" =~ ^[0-9a-f]{7,64}$ ]]; then
			ux_error "--root-synced: not a commit sha (got '$ROOT_ACK')"
			exit 2
		fi
		;;
	--target)
		if [ -z "${2:-}" ]; then
			ux_error "--target requires a directory argument."
			exit 2
		fi
		TARGET_DIR="$2" TARGET_ARG="$2"
		shift
		;;
	--target=*) TARGET_DIR="${1#*=}" TARGET_ARG="${1#*=}" ;;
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
	shift
done

if $FORCE_ADOPT; then
	case "$ON_CONFLICT" in upstream) YES=true ;; abort) $ON_CONFLICT_SET || ON_CONFLICT=upstream YES=true ;; esac
	case "$ON_CONFLICT" in upstream) ;; *)
		ux_error "--force-adopt adopts the upstream tree: it cannot go with --on-conflict $ON_CONFLICT"
		exit 2
		;;
	esac
fi
if $ALL_PLUGINS && [ "$SELECTED" != $'\n' ]; then
	ux_error "--all-plugins and --plugin cannot be used together"
	exit 2
fi

if $PUSH && ! $SYNC; then
	ux_error "--push needs --sync"
	exit 2
fi
if $SYNC && { $STATUS || $VERIFY; }; then
	ux_error "--sync cannot go with --status or --verify"
	exit 2
fi
if [ -n "$ROOT_ACK" ] && { $SYNC || $DRY_RUN || $VERIFY; }; then
	ux_error "--root-synced cannot go with --sync, --status, --dry-run or --verify"
	exit 2
fi
if $PORT_ROOT && { $SYNC || $DRY_RUN || $VERIFY || [ -n "$ROOT_ACK" ]; }; then
	ux_error "--port-root cannot go with --sync, --status, --dry-run, --verify or --root-synced"
	exit 2
fi
if [ -n "$PORT_FILES" ] && ! $PORT_ROOT; then
	ux_error "--file needs --port-root"
	exit 2
fi
if $SYNC && [ "$SELECTED" = $'\n' ]; then ALL_PLUGINS=true; fi

if ! command -v _gh_ref_url >/dev/null 2>&1; then
	ux_error "_gh_ref_url not found ($GH_HOST_LIB): cannot build upstream URLs."
	exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
	ux_error "jq is required to read the plugin manifest but was not found in PATH."
	exit 1
fi
if ! MANIFEST_VALUES="$(jq -r '.[] | select(type == "string")' "$MANIFEST" 2>/dev/null)"; then
	ux_error "Cannot read the plugin manifest: $MANIFEST"
	exit 1
fi

# _monorepo_config <dir> — same reader as git-pull-skills.sh (each script stays
# runnable as a single copied file): "<owner>/<repo><TAB><plugins_dir>".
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

if ! MONO_LINE="$(_monorepo_config "$SCRIPT_DIR")"; then
	ux_error "Invalid skills-monorepo config in $SCRIPT_DIR"
	exit 1
fi
if [ -z "$MONO_LINE" ]; then
	ux_info "No skills-monorepo config: nothing to subtree-pull (skipped)"
	exit "$SKIP_RC"
fi
PLUGINS="${MONO_LINE#*$'\t'}"
TARGET_DIR="${TARGET_DIR%/}"
MONO_DIR=""
if [ -e "$TARGET_DIR/.git" ]; then
	MONO_DIR="$TARGET_DIR"
elif [ -e "$TARGET_DIR-monorepo/.git" ]; then
	MONO_DIR="$TARGET_DIR-monorepo"
fi
if [ -z "$MONO_DIR" ] || [ ! -d "$MONO_DIR/$PLUGINS" ]; then
	ux_info "No monorepo clone with $PLUGINS/ at $TARGET_DIR: nothing to subtree-pull (skipped)"
	exit "$SKIP_RC"
fi

# _root_commit <sha> — the full sha when that commit exists in the clone; empty + 1 otherwise.
_root_commit() {
	[[ "$1" =~ ^[0-9a-f]{7,64}$ ]] && git -C "$MONO_DIR" rev-parse -q --verify "$1^{commit}" 2>/dev/null
}
TARGET_OPT="${TARGET_ARG:+ --target $(printf '%q' "$TARGET_ARG")}" # repeated in the root-file next commands
ROOT_SYNCED_FILE="$(git -C "$MONO_DIR" rev-parse --absolute-git-dir)/skills-sync-root-synced"
ROOT_REPORTED_FILE="${ROOT_SYNCED_FILE%synced}reported" # the tip of the last root warning (#2621)
# _root_record <full-sha> — move the checkpoint.
_root_record() {
	if ! printf '%s\n' "$1" >"$ROOT_SYNCED_FILE"; then
		ux_error "루트 파일 확인 지점 기록 실패 ($ROOT_SYNCED_FILE)"
		return 1
	fi
	ux_success "루트 파일 확인 지점 기록: ${1:0:8}"
}
if [ -n "$ROOT_ACK" ]; then
	ref="$ROOT_ACK"
	if [ "$ROOT_ACK" = last ] && ! ref="$(head -n 1 "$ROOT_REPORTED_FILE" 2>/dev/null)"; then
		ux_error "--root-synced: 보고된 루트 변경이 없습니다 — 먼저: skills-sync upstream"
		exit 1
	fi
	if ! sha="$(_root_commit "$ref")"; then
		ux_error "--root-synced: $ref 커밋이 $MONO_DIR 에 없습니다 — 먼저: skills-sync upstream"
		exit 1
	fi
	# The last report can be older than the checkpoint: a bare run never moves it back.
	if [ "$ROOT_ACK" = last ] && cp="$(_root_commit "$(head -n 1 "$ROOT_SYNCED_FILE" 2>/dev/null)")" &&
		git -C "$MONO_DIR" merge-base --is-ancestor "$sha" "$cp"; then
		sha="$cp"
	fi
	_root_record "$sha"
	exit $?
fi

# git-subtree is a #!/bin/sh script; under dash its recursion hits
# "Maximum function recursion depth (1000)" on long histories, so run it with
# bash; it refuses to run unless GIT_EXEC_PATH is set and leads PATH (as
# "git subtree" would arrange).
EXEC_PATH="$(git --exec-path)"
if [ ! -f "$EXEC_PATH/git-subtree" ]; then
	ux_error "git-subtree not found in $EXEC_PATH (install git's contrib subtree)."
	exit 1
fi
_subtree() { PATH="$EXEC_PATH:$PATH" GIT_EXEC_PATH="$EXEC_PATH" bash "$EXEC_PATH/git-subtree" "$@"; }

# _subtree_folder <name> — plugins/<name> under exactly that spelling (a glob,
# since -d alone accepts wrong case on macOS) and not a nested clone.
_subtree_folder() {
	local d
	for d in "$MONO_DIR/$PLUGINS"/*/; do
		[ "$d" != "$MONO_DIR/$PLUGINS/$1/" ] || { [ ! -e "$d.git" ] && return 0; }
	done
	return 1
}

# --plugin names a folder, never guesses one: a typo must not look like "nothing to do".
while IFS= read -r p; do
	[ -n "$p" ] || continue
	if ! _subtree_folder "$p"; then
		ux_error "--plugin $p: no subtree folder $MONO_DIR/$PLUGINS/$p"
		exit 2
	fi
done <<<"$SELECTED"

# Cap each fetch like git-pull-skills.sh: an unreachable host must not hang the
# whole skills-sync. shortcut: no retry/backoff, add one if the network is flaky.
TIMEOUT_CMD=()
if command -v timeout >/dev/null 2>&1; then
	TIMEOUT_CMD=(timeout "${DOTFILES_SKILLS_FETCH_TIMEOUT:-60}")
elif command -v gtimeout >/dev/null 2>&1; then
	TIMEOUT_CMD=(gtimeout "${DOTFILES_SKILLS_FETCH_TIMEOUT:-60}")
fi

# _fetch_origin — capped, never-prompting fetch of the clone's origin; the caller reports a failure.
_fetch_origin() { GIT_TERMINAL_PROMPT=0 ${TIMEOUT_CMD[@]+"${TIMEOUT_CMD[@]}"} git -C "$MONO_DIR" fetch -q origin 2>/dev/null; }

# _origin_repo — ORIGIN_HOST / ORIGIN_REPO (<owner>/<repo>) from the clone's own origin URL.
ORIGIN_HOST="" ORIGIN_REPO=""
_origin_repo() {
	local url
	url="$(git -C "$MONO_DIR" config --get remote.origin.url 2>/dev/null)"
	if ! ORIGIN_HOST="$(_gh_host_from_url "$url" 2>/dev/null)" || ! ORIGIN_REPO="$(_gh_parse_owner_repo_url "$url" 2>/dev/null)"; then
		ux_error "$MONO_DIR: origin '$url' is not a known GitHub remote (verify needs it)"
		return 1
	fi
}

# _mirror_version <repo> — plugin.json version of mirror <origin-owner>/<repo>; empty when unreadable.
_mirror_version() {
	GH_HOST="$ORIGIN_HOST" gh api -H 'Accept: application/vnd.github.raw+json' \
		"repos/${ORIGIN_REPO%%/*}/$1/contents/.claude-plugin/plugin.json" 2>/dev/null | jq -r '.version // empty' 2>/dev/null
}

# _version_at <rev>:<dir> — plugin.json version in that tree; empty when it has none.
_version_at() { git -C "$MONO_DIR" show "$1.claude-plugin/plugin.json" 2>/dev/null | jq -r '.version // empty' 2>/dev/null; }

# _verify [<pushed-sha>] — --verify (#2582): read-only report after a push. The monorepo and
# its host come from the clone's own origin URL (the .local.json overlay may
# point the clone at a GHES copy); mirrors are <origin-owner>/<folder>, the
# release split rule. Only "git fetch origin" touches the clone.
# With <pushed-sha> (--sync --push) the CI run of that commit counts: the release job
# may already have put its version-bump commit on origin, and that one has no run.
# CI_PENDING tells the caller that waiting can still turn a failure green.
CI_PENDING=false
_verify() {
	local host repo branch sha ahead behind runs total id concl pending jobs rc=0 d p v_mono v_mirror
	CI_PENDING=false
	_origin_repo || return 1
	host="$ORIGIN_HOST" repo="$ORIGIN_REPO"
	if ! command -v gh >/dev/null 2>&1; then
		ux_error "gh is required for --verify but was not found in PATH."
		return 1
	fi
	branch="$(git -C "$MONO_DIR" branch --show-current 2>/dev/null)"
	[ -n "$branch" ] || branch=main
	ux_header "Upstream Verify: $repo ($host)"
	if ! _fetch_origin; then
		ux_error "git fetch origin failed: cannot compare HEAD with origin/$branch"
		CI_PENDING=true # only the --push wait reads it: a network blip is no verdict
		return 1
	fi
	sha="${1:-$(git -C "$MONO_DIR" rev-parse HEAD)}"
	if ! git -C "$MONO_DIR" rev-parse -q --verify "origin/$branch" >/dev/null; then
		ahead="?"
	else
		ahead="$(git -C "$MONO_DIR" rev-list --count "origin/$branch..HEAD")"
		behind="$(git -C "$MONO_DIR" rev-list --count "HEAD..origin/$branch")"
	fi
	if [ "$ahead" = 0 ] && [ "${behind:-0}" != 0 ] && [ -n "${1:-}" ]; then
		ux_info "origin/$branch 에 이후 커밋 ${behind}개 (release version bump 등) — 로컬 반영: git -C $MONO_DIR pull --ff-only origin $branch"
	elif [ "$ahead" = 0 ] && [ "${behind:-0}" != 0 ]; then
		ux_warning "HEAD 가 origin/$branch 보다 ${behind}커밋 뒤처짐 — 최신 push 를 확인하려면 먼저 pull"
		ux_bullet "pull:       git -C $MONO_DIR pull --ff-only origin $branch"
		return 1
	fi
	if [ "$ahead" != 0 ]; then
		ux_warning "push 전: HEAD 가 origin/$branch 보다 ${ahead}커밋 앞섬 — CI 와 mirror 는 push 후에 갱신된다"
		ux_bullet "push:       git -C $MONO_DIR push origin $branch"
		return 1
	fi
	ux_success "pushed: HEAD ${sha:0:8} = origin/$branch"
	if ! runs="$(GH_HOST="$host" gh api "repos/$repo/actions/runs?head_sha=$sha" 2>/dev/null |
		jq -r '[.workflow_runs[]?] as $all
			| ($all | group_by(.workflow_id) | map(max_by(.id))) as $lat
			| [$lat[] | select(.status == "completed")] as $done
			| ([$done[] | select(.conclusion | IN("success", "skipped", "neutral") | not)] | max_by(.id)) as $bad
			| ([$lat[] | select(.status != "completed")] | length) as $pend
			| ($bad // ($done | max_by(.id))) as $c
			| "\($all | length)|\(if $pend > 0 and $bad == null then "" else ($c.id // "") end)|\(if $bad == null and $c != null then "success" else ($c.conclusion // "") end)|\($pend)"')"; then
		ux_warning "CI run 조회 실패: GH_HOST=$host gh api 'repos/$repo/actions/runs?head_sha=$sha'"
		CI_PENDING=true rc=1
	else
		# "|" not a tab: IFS whitespace would fold the empty id of a pending run.
		IFS='|' read -r total id concl pending <<<"$runs"
		[ "$total" -le 1 ] || ux_info "같은 커밋의 CI run ${total}개 — workflow 별 마지막 run 기준"
		if [ "$total" -eq 0 ]; then
			ux_warning "CI run 없음: push 이벤트 미전달 가능 — GHES 는 수 분 지연·중복이 관측됨. 몇 분 뒤 다시 실행"
			ux_bullet "그래도 없으면: GH_HOST=$host gh workflow run validate --ref $branch -R $repo"
			CI_PENDING=true rc=1
		elif [ -z "$id" ]; then
			ux_warning "CI run ${pending}개 진행 중 (queued/in_progress) — 완료 후 다시 실행"
			CI_PENDING=true rc=1
		elif [ "$concl" = success ]; then
			ux_success "CI run $id: success"
		else
			jobs="$(GH_HOST="$host" gh api "repos/$repo/actions/runs/$id/jobs" 2>/dev/null |
				jq -r '[.jobs[]? | select(.conclusion == "failure") | .name] | join(", ")' 2>/dev/null)"
			ux_warning "CI run $id: $concl — 실패 job: ${jobs:-확인 불가}"
			if [[ ", $jobs, " == *", test, "* ]]; then
				ux_bullet "test 잡: 루트 marketplace 드리프트 의심 — skills-sync upstream pull <repo> --sync-marketplace 후 push"
			fi
			rc=1
		fi
	fi
	# The release job runs last: no mirror is worth asking about before it is done.
	if $CI_PENDING && [ -n "${1:-}" ]; then return 1; fi
	# The bump commit can land after the fetch above and before the run read as done.
	if [ -n "${1:-}" ] && ! _fetch_origin; then
		ux_error "git fetch origin failed: cannot read the released versions"
		CI_PENDING=true
		return 1
	fi
	for d in "$MONO_DIR/$PLUGINS"/*/; do
		p="${d%/}"
		p="${p##*/}"
		[ ! -e "$d.git" ] || continue
		[ "$SELECTED" = $'\n' ] || [[ "$SELECTED" == *$'\n'"$p"$'\n'* ]] || continue
		# No plugin.json = no version source (silbal-skills ..): skipped silently.
		v_mono="$(_version_at "origin/$branch:$PLUGINS/$p/")"
		[ -n "$v_mono" ] || continue
		v_mirror="$(_mirror_version "$p")"
		if [ -z "$v_mirror" ]; then
			ux_warning "mirror ${repo%%/*}/$p: plugin.json version 조회 실패"
			rc=1
		elif [ "$v_mirror" != "$v_mono" ]; then
			ux_warning "mirror $p 아직 $v_mirror (모노레포 $v_mono) — release 대기/실패 의심"
			rc=1
		else
			ux_success "mirror $p: $v_mirror"
		fi
	done
	[ "$rc" -ne 0 ] || ux_success "verify 통과: push · CI · mirror 모두 최신"
	return "$rc"
}
if $VERIFY; then
	_verify
	exit $?
fi

# _push_preflight — --push checks that must hold before the first merge (#2604):
# the push policy (every push URL, as written and as insteadOf rewrites it) and an
# origin branch that is not ahead, so the merges end in a fast-forward push.
_push_preflight() {
	local url behind err
	while IFS= read -r url; do
		[ -n "$url" ] || continue
		if ! command -v _gh_push_github_com_forbidden >/dev/null 2>&1 || _gh_push_github_com_forbidden "$url"; then
			ux_error "--push 거부: 이 PC 정책은 github.com push 를 금지합니다 (모노레포 origin 이 github.com)"
			return 1
		fi
	done < <(
		git -C "$MONO_DIR" config --get-all remote.origin.pushurl || git -C "$MONO_DIR" config --get-all remote.origin.url
		git -C "$MONO_DIR" remote get-url --push --all origin 2>/dev/null
	)
	# Asked before the first merge: a missing login would otherwise look like a slow CI run.
	_origin_repo || return 1
	if ! err="$(GH_HOST="$ORIGIN_HOST" gh api "repos/$ORIGIN_REPO" 2>&1 >/dev/null)"; then
		err="$(grep -m1 '[^[:space:]]' <<<"$err")"
		ux_error "--push 중단: gh 로 $ORIGIN_REPO 조회 실패 (병합 전): ${err:-gh 오류 출력 없음}"
		ux_bullet "재현:       GH_HOST=$ORIGIN_HOST gh api repos/$ORIGIN_REPO --jq .full_name" >&2
		ux_bullet "로그인 확인: gh auth status --hostname $ORIGIN_HOST" >&2
		return 1
	fi
	if ! _fetch_origin ||
		! behind="$(git -C "$MONO_DIR" rev-list --count "HEAD..origin/$PUSH_BRANCH" 2>/dev/null)"; then
		ux_error "--push 중단: origin/$PUSH_BRANCH 확인 실패 (병합 전)"
		return 1
	fi
	if [ "$behind" != 0 ]; then
		ux_error "--push 중단: origin/$PUSH_BRANCH 이 ${behind}커밋 앞섬 (병합 전) — 먼저: git -C $MONO_DIR pull --rebase=false origin $PUSH_BRANCH"
		return 1
	fi
}

# _sync_push — push the merges and wait for the pushed commit's CI run (#2604).
# Sets PUSHED (first-parent commits pushed); returns 1 when push or verify failed.
PUSHED=0
_sync_push() {
	local sha n limit="${SKILLS_SYNC_VERIFY_TIMEOUT:-900}" deadline out rc
	[[ "$limit" =~ ^[0-9]+$ ]] || limit=900
	limit=$((10#$limit)) # "0900" is not octal
	sha="$(git -C "$MONO_DIR" rev-parse HEAD)"
	n="$(git -C "$MONO_DIR" rev-list --count --first-parent "origin/$PUSH_BRANCH..HEAD")"
	ux_section "Push"
	if [ "$n" = 0 ]; then
		ux_info "push 할 커밋 없음 — CI·미러 확인: skills-sync upstream verify"
		return 0
	fi
	# Name every commit: earlier unpushed local commits go out with the merges.
	ux_info "push 하는 커밋 ${n}개:"
	git -C "$MONO_DIR" log --first-parent --format='%h %s' "origin/$PUSH_BRANCH..HEAD" |
		while IFS= read -r out; do ux_bullet "$out"; done
	if ! GIT_TERMINAL_PROMPT=0 git -C "$MONO_DIR" push -q origin "$PUSH_BRANCH"; then
		ux_error "push 실패 — 병합 커밋은 로컬에 남아 있습니다: git -C $MONO_DIR push origin $PUSH_BRANCH"
		return 1
	fi
	PUSHED="$n"
	ux_success "push 완료: origin/$PUSH_BRANCH"
	out="$(mktemp "${TMPDIR:-/tmp}/skills-sync-verify.XXXXXX")" || {
		ux_warning "임시 파일 생성 실패 — CI·미러 확인: skills-sync upstream verify"
		return 1
	}
	ux_info "CI run 대기 중 (최대 ${limit}초)"
	deadline=$((SECONDS + limit))
	while :; do
		rc=0
		_verify "$sha" >"$out" 2>&1 || rc=1
		if ! $CI_PENDING || [ "$SECONDS" -ge "$deadline" ]; then break; fi
		sleep 15
	done
	cat "$out"
	rm -f "$out"
	! $CI_PENDING || ux_warning "CI 대기 시간(${limit}초) 초과 — 나중에 확인: skills-sync upstream verify"
	return "$rc"
}

# Upstream owner comes from the tracked manifest only (#2566): the overlay moves
# the clone (e.g. to a GHES copy) but upstream URLs are always github.com.
TRACKED_REPO="$(jq -r '.repo // empty' "$SCRIPT_DIR/skills-monorepo.json" 2>/dev/null)"
MONO_OWNER="${TRACKED_REPO%%/*}"
[[ "$MONO_OWNER" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || MONO_OWNER="${MONO_LINE%%/*}"

# Repos with no github.com upstream (GHES only, #2566): tracked defaults + PC overlay.
GHES_ONLY=$'\n'
for f in "$SCRIPT_DIR/skills-ghes-only.json" "$SCRIPT_DIR/skills-ghes-only.local.json"; do
	[ -e "$f" ] || continue
	if ! _names="$(jq -r 'if type == "array" and all(type == "string") then .[] else error end' "$f" 2>/dev/null)"; then
		ux_warning "Ignoring unreadable $f (expected a JSON array of repo names)"
		continue
	fi
	GHES_ONLY+="$_names"$'\n'
done

# Upstream remap (#2569): the PC overlay is read first so its valid entries win
# per key; a bad overlay value falls back to the tracked one. Fail closed: the
# remap is what guards a fork's --on-conflict, so an unreadable file stops the
# run instead of silently re-pointing the fork at the default upstream.
REMAP_LINES=""
LOCAL_KEYS=$'\n' # overlay keys: only these warn about a missing folder (#2571)
for f in "$SCRIPT_DIR/skills-upstream.local.json" "$SCRIPT_DIR/skills-upstream.json"; do
	[ -e "$f" ] || continue
	# A tab/newline would break the line split: a space fails validation instead.
	if ! _lines="$(jq -r 'if type == "object" then to_entries[] | "\(.key | gsub("[\\t\\r\\n]"; " "))\t\(.value | if type == "string" then gsub("[\\t\\r\\n]"; " ") else "" end)" else error end' "$f" 2>/dev/null)"; then
		ux_error "Unreadable $f (expected a JSON object {\"<repo>\": \"<owner>/<repo>\"}): fix or remove it"
		exit 1
	fi
	REMAP_LINES+="$_lines"$'\n'
	[[ "$f" != *.local.json ]] || LOCAL_KEYS+="$(cut -f1 <<<"$_lines")"$'\n'
done

ux_header "Git Subtree Pull Skills: $MONO_DIR"
MODE_TAG=dry-run
$STATUS && MODE_TAG=status
if $STATUS; then
	ux_info "Mode: STATUS (read-only)"
elif $DRY_RUN; then
	ux_info "Mode: DRY-RUN (no merges)"
fi

# The merge needs a clean tracked tree on a branch; untracked nested clones
# (repos outside the monorepo, #2533) are fine.
BRANCH="$(git -C "$MONO_DIR" branch --show-current 2>/dev/null)"
# The push hint names the branch a merge would land on (main unless on master).
PUSH_BRANCH=main
[ "$BRANCH" != master ] || PUSH_BRANCH=master
$STATUS && BRANCH=main # read-only: any branch, any tree state
case "$BRANCH" in
main | master) ;;
'')
	ux_warning "$MONO_DIR: detached HEAD (subtree pull skipped)"
	exit "$SKIP_RC"
	;;
*)
	# Upstream merges belong on the branch that gets pushed, not a work branch.
	ux_warning "$MONO_DIR: on branch '$BRANCH', not main (subtree pull skipped)"
	exit "$SKIP_RC"
	;;
esac
if ! $STATUS && { [ -n "$(git -C "$MONO_DIR" status --porcelain --untracked-files=no 2>/dev/null)" ] ||
	git -C "$MONO_DIR" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1; }; then
	ux_warning "$MONO_DIR: uncommitted changes or a merge in progress (subtree pull skipped)"
	exit "$SKIP_RC"
fi
# Batch ssh never prompts (a passphrase prompt would hang the sync unseen),
# unless the user set their own ssh command — same rule as git-pull-skills.sh.
if [ -z "${GIT_SSH_COMMAND:-}" ] && [ -z "${GIT_SSH:-}" ] &&
	! git -C "$MONO_DIR" config --get core.sshCommand >/dev/null 2>&1; then
	export GIT_SSH_COMMAND="ssh -o BatchMode=yes"
fi
if $PUSH && ! $DRY_RUN; then _push_preflight || exit 1; fi

# Root files (#2619, #2621): ROOT_PATHS of the upstream monorepo that still need a port.
# docs/ and README are left out as noise; the root marketplace has its own check
# (_marketplace_drift).
ROOT_PATHS=(.github AGENTS.md CLAUDE.md scripts tests)
ROOT_LEFT="" # files left to port, for the --sync summary; empty = could not tell

# _root_pending — fetch the upstream monorepo; set ROOT_TIP, ROOT_CP (checkpoint or empty),
# ROOT_NOTE, ROOT_FILES (one path per line) and ROOT_LEFT. A file counts when an upstream
# commit after the checkpoint touched it AND its content differs from HEAD: the commits keep
# downstream-only files out (the diff alone would list them as upstream deletions), the diff
# drops what is already ported. Returns 1 after a warning when it cannot tell.
_root_pending() {
	local url slug err touched differs
	ROOT_TIP="" ROOT_CP="" ROOT_NOTE="" ROOT_FILES="" ROOT_LEFT=""
	# A clone of the upstream monorepo itself gets root files by a plain pull.
	url="$(git -C "$MONO_DIR" config --get remote.origin.url 2>/dev/null)"
	if _gh_host_is_github_com "$url" &&
		slug="$(_gh_parse_owner_repo_url "$url" 2>/dev/null)" && grep -qixF -- "$TRACKED_REPO" <<<"$slug"; then
		ROOT_LEFT=0
		return 0
	fi
	url="$(_gh_ref_url "$TRACKED_REPO" github.com)" || return 1
	if ! err="$(GIT_TERMINAL_PROMPT=0 ${TIMEOUT_CMD[@]+"${TIMEOUT_CMD[@]}"} git -C "$MONO_DIR" fetch -q -- "$url" HEAD 2>&1)"; then
		ux_warning "루트 파일: upstream fetch failed — 확인 불가 ($url): $(printf '%s\n' "$err" | tail -n 1)"
		return 1
	fi
	ROOT_TIP="$(git -C "$MONO_DIR" rev-parse FETCH_HEAD)"
	if [ -e "$ROOT_SYNCED_FILE" ] && ! ROOT_CP="$(_root_commit "$(head -n 1 "$ROOT_SYNCED_FILE" 2>/dev/null)")"; then
		ROOT_NOTE=" — 확인 지점을 읽을 수 없어 전체 범위"
	fi
	# --first-parent: a subtree merge's second parent is a plugin repo whose own
	# scripts/ and tests/ would otherwise look like root files.
	if ! touched="$(git -C "$MONO_DIR" -c core.quotePath=false log --first-parent -m --no-renames --name-only --format= \
		"$ROOT_TIP" --not HEAD ${ROOT_CP:+"$ROOT_CP"} -- "${ROOT_PATHS[@]}" 2>/dev/null)" ||
		! differs="$(git -C "$MONO_DIR" -c core.quotePath=false diff-tree -r --no-renames --name-only HEAD "$ROOT_TIP" -- "${ROOT_PATHS[@]}" 2>/dev/null)"; then
		ux_warning "루트 파일: upstream 이력 비교 실패 — 확인 불가 ($url)"
		return 1
	fi
	touched="$(grep . <<<"$touched" | sort -u)"
	[ -z "$touched" ] || ROOT_FILES="$(grep -Fx -f <(printf '%s\n' "$touched") <<<"$differs")"
	ROOT_LEFT="$(grep -c . <<<"$ROOT_FILES")"
	return 0 # grep -c exits 1 on a count of 0
}

# _root_reported — the tip a bare --root-synced records: call only after telling the user about
# the pending files (summary mode shows five names and the count of the rest).
_root_reported() { printf '%s\n' "$ROOT_TIP" >"$ROOT_REPORTED_FILE" 2>/dev/null || true; }

# _root_changes — warn about the root files that still need a port.
_root_changes() {
	local files=() commits short line
	_root_pending || return 0
	[ "$ROOT_LEFT" -gt 0 ] || return 0
	while IFS= read -r line; do files+=("$line"); done <<<"$ROOT_FILES"
	commits="$(git -C "$MONO_DIR" --literal-pathspecs log --first-parent --format='%h %s' \
		"$ROOT_TIP" --not HEAD ${ROOT_CP:+"$ROOT_CP"} -- "${files[@]}" 2>/dev/null)"
	short="$(head -n 5 <<<"$ROOT_FILES" | paste -sd, - | sed 's/,/, /g')"
	[ "$ROOT_LEFT" -le 5 ] || short+=" 외 $((ROOT_LEFT - 5))개"
	# The one line skills-sync's summary mode shows, so it names the files itself.
	ux_warning "루트 파일: upstream 변경 — 파일 ${ROOT_LEFT}개 ($short), 커밋 $(grep -c . <<<"$commits")개, 포트 필요$ROOT_NOTE (전체 목록: skills-sync upstream)"
	for line in "${files[@]}"; do ux_bullet "포트할 파일: $line"; done
	while IFS= read -r line; do ux_bullet "upstream 커밋: $line"; done <<<"$commits"
	ux_bullet "포트:       skills-sync upstream port-root$TARGET_OPT"
	ux_bullet "포트 안 함: skills-sync upstream root-synced$TARGET_OPT  (지금까지의 변경을 확인한 것으로 기록)"
	_root_reported
}

# _port_root (#2621) — --port-root: show each pending file's diff, ask, make the chosen files
# equal to the upstream tip in one local commit, and move the checkpoint when none is left.
# Questions come first and changes after them, so a file edited meanwhile is never lost.
_port_root() {
	local start line ans picked=() ported=0 failed=0
	_root_pending || return 1
	if [ -z "$ROOT_TIP" ]; then
		ux_info "루트 파일: 이 clone 의 origin 이 upstream 모노레포입니다 — git pull 로 받습니다"
		return 0
	fi
	if [ "$ROOT_LEFT" -eq 0 ]; then
		ux_success "루트 파일: 포트할 내용 없음"
		_root_record "$ROOT_TIP"
		return
	fi
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		if ! grep -qxF -- "$line" <<<"$ROOT_FILES"; then
			ux_error "--file $line: 포트할 파일 목록에 없습니다 (목록: skills-sync upstream)"
			return 2
		fi
	done <<<"$PORT_FILES"
	if ! $YES && { [ ! -t 0 ] || ! { : >/dev/tty; } 2>/dev/null; }; then
		ux_error "--port-root: 터미널이 아니면 --yes 가 필요합니다 (남은 파일 ${ROOT_LEFT}개, 변경 없음)"
		return 1
	fi
	start="$(git -C "$MONO_DIR" rev-parse HEAD)"
	while IFS= read -r line; do
		[ -z "$PORT_FILES" ] || grep -qxF -- "$line" <<<"$PORT_FILES" || continue
		ux_section "$line"
		git -C "$MONO_DIR" --no-pager --literal-pathspecs diff --no-ext-diff --no-renames "$start" "$ROOT_TIP" -- "$line"
		if ! $YES; then
			ux_info "$line 을 upstream 내용으로 바꿀까요? [y/N]" >/dev/tty
			read -r ans </dev/tty || ans=""
			case "$ans" in y | Y | yes) ;; *) continue ;; esac
		fi
		picked+=("$line")
	done <<<"$ROOT_FILES"
	[ -n "$PORT_FILES" ] || _root_reported
	if [ "$(git -C "$MONO_DIR" rev-parse HEAD)" != "$start" ] ||
		[ -n "$(git -C "$MONO_DIR" status --porcelain --untracked-files=no)" ]; then
		ux_error "루트 파일: 확인을 기다리는 동안 모노레포가 바뀌었습니다 (변경 없음)"
		return 1
	fi
	for line in ${picked[@]+"${picked[@]}"}; do
		# A file <-> directory swap: the path also matches the other side, already applied.
		# git apply, not checkout: it refuses to overwrite an untracked file.
		if git -C "$MONO_DIR" --literal-pathspecs diff --cached --quiet "$ROOT_TIP" -- "$line" ||
			ans="$(git -C "$MONO_DIR" --literal-pathspecs diff-tree -r -p --binary --full-index --no-renames "$start" "$ROOT_TIP" -- "$line" |
				git -C "$MONO_DIR" apply --index --whitespace=nowarn 2>&1)"; then
			ported=$((ported + 1))
		else
			ux_warning "$line: 적용 실패 — $(head -n 1 <<<"$ans")"
			failed=$((failed + 1))
		fi
	done
	if [ "$ported" -gt 0 ]; then
		if ! ans="$(git -C "$MONO_DIR" commit -q -m "chore(root): port $ported file(s) from upstream ${ROOT_TIP:0:8}" 2>&1)"; then
			git -C "$MONO_DIR" reset -q --hard "$start"
			ux_error "루트 파일: 커밋 실패 (되돌림) — $(tail -n 1 <<<"$ans")"
			return 1
		fi
		ux_success "루트 파일 ${ported}개 포트 커밋 — push 대기: git -C $MONO_DIR push origin $PUSH_BRANCH"
	fi
	ROOT_LEFT=$((ROOT_LEFT - ported))
	if [ "$ROOT_LEFT" -eq 0 ]; then
		_root_record "$ROOT_TIP"
		return
	fi
	ux_info "루트 파일 ${ROOT_LEFT}개 남음 — 포트하지 않을 변경이면: skills-sync upstream root-synced$TARGET_OPT"
	[ "$failed" -eq 0 ]
}
if $PORT_ROOT; then
	_port_root
	exit $?
fi

# Targets: manifest value "<owner>/<repo>" (or a git URL) whose <repo> is a
# folder under plugins/ (case-insensitive, like GitHub slugs). Overlay-only
# repos are not in the tracked manifest, so they are never targets.
TARGETS=()
AMBIGUOUS=$'\n'
seen=$'\n'
# Remapped repos first: they win over every rule below. "<name>\t<value>" lines,
# overlay first. REMAPPED holds every key the remap decided (a target, a missing
# folder, or a bad value with no valid fallback): none of them ever falls back
# to the default upstream, which would drop the fork protection.
REMAPPED=$'\n'
REMAP_SRC=()
BAD=$'\n'
while IFS= read -r line; do
	[ -n "$line" ] || continue
	name="${line%%$'\t'*}" val="${line#*$'\t'}"
	[[ "$REMAPPED" != *$'\n'"$name"$'\n'* ]] || continue # the overlay already decided it
	if [[ ! "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || [ -z "$val" ] ||
		! url="$(_gh_ref_url "$val" github.com)"; then
		ux_warning "skills-upstream: '$name' -> '$val' is not <owner>/<repo> or a git URL (skipped)"
		BAD+="$name"$'\n'
		continue
	fi
	REMAPPED+="$name"$'\n'
	seen+="$name"$'\n'
	# Exact on-disk folder, not a nested clone. A missing folder is normal for a
	# tracked key (the mapping reaches every PC, #2571) but a typo in the overlay.
	if ! _subtree_folder "$name"; then
		# A folder differing only in case is a typo, not "missing": it warns. A nested
		# clone of the exact name is a normal layout (#2533) and stays silent.
		if [[ "$LOCAL_KEYS" == *$'\n'"$name"$'\n'* ]] ||
			[ -n "$(find "$MONO_DIR/$PLUGINS" -mindepth 1 -maxdepth 1 -iname "$name" ! -name "$name")" ]; then
			ux_warning "skills-upstream: no subtree folder $PLUGINS/$name (skipped)"
		fi
		continue
	fi
	REMAP_SRC+=("$name"$'\t'"$val")
	TARGETS+=("$name"$'\t'"$url")
done <<<"$REMAP_LINES"
# A bad value with no valid fallback: skip the folder rather than guess its upstream.
SKIPPED=false # a folder left uncompared: --status must not say all are current
while IFS= read -r name; do
	[ -n "$name" ] && [[ "$REMAPPED" != *$'\n'"$name"$'\n'* ]] || continue
	! _subtree_folder "$name" || SKIPPED=true
	REMAPPED+="$name"$'\n'
	seen+="$name"$'\n'
done <<<"$BAD"
shopt -s nocasematch # bash 3.2 has no ${x,,}; folds the folder == repo match below
while IFS= read -r val; do
	# A leading dash would reach git fetch as an option.
	case "$val" in '' | -*) continue ;; esac
	# marketplaces.json shorthand is github.com's, whatever this PC's setup mode.
	if ! url="$(_gh_ref_url "$val" github.com)"; then
		ux_warning "$val: unrecognized manifest reference (skipped)"
		continue
	fi
	repo="${val%/}"
	repo="${repo##*[/:]}"
	repo="${repo%.git}"
	for dir in "$MONO_DIR/$PLUGINS"/*/; do
		dir="${dir%/}"
		name="${dir##*/}"
		[[ "$name" == "$repo" ]] || continue
		[[ "$REMAPPED" != *$'\n'"$name"$'\n'* ]] || continue
		# A nested clone (own .git) is a separate repo, not a subtree member.
		[ ! -e "$dir/.git" ] || continue
		if [[ "$seen" == *$'\n'"$name"$'\n'* ]]; then
			[[ "$AMBIGUOUS" == *$'\n'"$name"$'\n'* ]] && continue
			# Two manifest repos share this folder name: never guess the upstream.
			ux_warning "$name: more than one manifest entry names this folder (skipped)"
			AMBIGUOUS+="$name"$'\n'
			continue
		fi
		seen+="$name"$'\n'
		TARGETS+=("$name"$'\t'"$url")
	done
done <<<"$MANIFEST_VALUES"
shopt -u nocasematch

# Folders no manifest entry names (#2561): --status and --plugin reach them via
# <monorepo-owner>/<repo>; otherwise they are listed as excluded, never silently.
EXCLUDED=()
NO_UPSTREAM=0
for dir in "$MONO_DIR/$PLUGINS"/*/; do
	name="${dir%/}"
	name="${name##*/}"
	[ ! -e "$MONO_DIR/$PLUGINS/$name/.git" ] || continue
	[[ "$seen" != *$'\n'"$name"$'\n'* ]] || continue
	if [[ "$GHES_ONLY" == *$'\n'"$name"$'\n'* ]]; then
		if [ "$SELECTED" = $'\n' ] || [[ "$SELECTED" == *$'\n'"$name"$'\n'* ]]; then
			ux_info "$name: upstream 없음 (GHES 전용)"
			NO_UPSTREAM=$((NO_UPSTREAM + 1))
		fi
		continue
	fi
	if $STATUS || $ALL_PLUGINS || [[ "$SELECTED" == *$'\n'"$name"$'\n'* ]]; then
		url="$(_gh_ref_url "$MONO_OWNER/$name" github.com)" || continue
		TARGETS+=("$name"$'\t'"$url")
	elif [ "$SELECTED" = $'\n' ]; then
		EXCLUDED+=("$name")
	fi
done
# --plugin: everything not named is left alone.
if [ "$SELECTED" != $'\n' ]; then
	_kept=()
	for t in ${TARGETS[@]+"${TARGETS[@]}"}; do
		[[ "$SELECTED" == *$'\n'"${t%%$'\t'*}"$'\n'* ]] && _kept+=("$t")
	done
	TARGETS=(${_kept[@]+"${_kept[@]}"})
fi

MERGED=0
UP_TO_DATE=0
FAILED=0
MANUAL=()
AHEAD=()     # --status: plugins whose upstream is ahead (#2573)
LOCAL_ONLY=() # --status: of those, the ones with local-only changes
COMMITS=0     # upstream commits the merges brought in (#2582)
DRIFT=0       # merged repos whose root marketplace entries drifted (#2582)
DRIFT_REPOS=()
SYNCED=0 # --sync-marketplace commits made
HELD=()  # --sync: skipped for local-only changes (#2604)
ROWS=()  # --sync: "<name>\t<upstream version>\t<result>" of every plugin not up to date

# _row <name> <result> — remember a --sync report line; reads the loop's $tip (empty: fetch failed).
_row() { ! $SYNC || ROWS+=("$1"$'\t'"${tip:+$(_version_at "$tip:")}"$'\t'"$2"); }

# _restore <sha> — undo a failed merge; the tree was clean before it began.
_restore() {
	git -C "$MONO_DIR" merge --abort >/dev/null 2>&1 || true
	if [ "$(git -C "$MONO_DIR" rev-parse HEAD)" != "$1" ] ||
		[ -n "$(git -C "$MONO_DIR" status --porcelain --untracked-files=no)" ]; then
		git -C "$MONO_DIR" reset -q --hard "$1" >/dev/null 2>&1 || true
	fi
}

# _bullet_files <prefix> <lines> — one bullet per non-empty path, as <prefix>/<path>.
_bullet_files() {
	local f
	while IFS= read -r f; do [ -z "$f" ] || ux_bullet "$1/$f"; done <<<"$2"
}

# _confirm <name> <files> [strict] — --on-conflict upstream|ours may overwrite
# monorepo edits: ask on the terminal (summary mode hides stdout), refuse without
# one. strict (local-only changes, #2573): --yes does not answer it.
_confirm() {
	local ans
	[ "${3:-}" = strict ] || ! $YES || return 0
	if [ ! -t 0 ] || ! { : >/dev/tty; } 2>/dev/null; then
		if [ "${3:-}" = strict ]; then
			ux_warning "$1: 로컬 전용 변경이 있어 확인 없이 채택하지 않습니다 — 덮어쓰려면 --force-adopt (skipped)"
		else
			ux_warning "$1: --on-conflict $ON_CONFLICT needs --yes when not interactive (skipped)"
		fi
		return 1
	fi
	{
		ux_warning "$1: --on-conflict $ON_CONFLICT 로 바뀔 수 있는 파일:"
		while IFS= read -r ans; do ux_bullet "$ans"; done <<<"$2"
		ux_info "진행할까요? [y/N]"
	} >/dev/tty
	read -r ans </dev/tty || ans=""
	case "$ans" in y | Y | yes) return 0 ;; esac
	ux_warning "$1: --on-conflict $ON_CONFLICT 취소 (skipped)"
	return 1
}

# _fork_ok <name> <prefix> <tip> <start> — a remapped (fork) repo may hold
# monorepo-only changes upstream never had: list where it differs from upstream
# and ask before merging. Not remapped: no question (the #2561 behavior).
# On failure nothing was touched, so the caller must not roll back (see _adopt).
_fork_ok() {
	local files
	[[ "$REMAPPED" == *$'\n'"$1"$'\n'* ]] || return 0
	files="$(git -C "$MONO_DIR" diff --no-renames --name-only "$4:$2" "$3" 2>/dev/null)"
	ux_info "$1: upstream 재지정 fork — upstream 과 다른 파일 $(grep -c . <<<"$files")개"
	_bullet_files "$2" "$files"
	_confirm "$1" "$files" || return 1
	if [ "$(git -C "$MONO_DIR" rev-parse HEAD)" != "$4" ] ||
		[ -n "$(git -C "$MONO_DIR" status --porcelain --untracked-files=no)" ]; then
		ux_warning "$1: monorepo changed while waiting for confirmation (skipped)"
		return 1
	fi
}

# _local_only <prefix> <tip> [<split>] — files under <prefix> the monorepo changed
# since its last upstream import (merge-base of the tip with HEAD or the split
# mirror, whichever is newer) that still differ from the tip: what adopting the
# upstream tree would drop (#2573). Every path counts (plugin.json, scripts/ ..),
# since adoption replaces the whole prefix. Fail closed: no common base counts
# every differing file, and a failed diff prints LOCAL_ONLY_UNKNOWN.
# Prints paths relative to <prefix>, one per line.
LOCAL_ONLY_UNKNOWN="<비교 실패 — 로컬 전용 변경 확인 불가>"
_local_only() {
	local cur base differ mine
	# No such folder in HEAD: nothing local to lose.
	cur="$(git -C "$MONO_DIR" rev-parse -q --verify "HEAD:$1" 2>/dev/null)" || return 0
	# --no-renames: each diff would name only one side of a rename, and the two
	# sides never intersect, hiding a locally renamed file.
	differ="$(git -C "$MONO_DIR" diff --no-renames --name-only "$cur" "$2" 2>/dev/null)" ||
		{ printf '%s\n' "$LOCAL_ONLY_UNKNOWN"; return 0; }
	[ -n "$differ" ] || return 0
	if base="$(git -C "$MONO_DIR" merge-base "$2" HEAD ${3:+"$3"} 2>/dev/null)"; then
		mine="$(git -C "$MONO_DIR" diff --no-renames --name-only "$base" "$cur" 2>/dev/null)" ||
			{ printf '%s\n' "$LOCAL_ONLY_UNKNOWN"; return 0; }
		comm -12 <(sort <<<"$differ") <(sort <<<"$mine")
	else
		printf '%s\n' "$differ"
	fi
}

# _release_only <prefix> <tip> <split> <files> — true when the only thing the monorepo
# changed in <files> (from _local_only) is the version in plugin.json: the release job's
# own bump, not an edit to protect (#2604). No common base = not provable = false.
_release_only() {
	local base f a b
	base="$(git -C "$MONO_DIR" merge-base "$2" HEAD ${3:+"$3"} 2>/dev/null)" || return 1
	while IFS= read -r f; do
		case "/$f" in */.claude-plugin/plugin.json) ;; *) return 1 ;; esac
		a="$(git -C "$MONO_DIR" show "$base:$f" 2>/dev/null | jq -Se 'del(.version)' 2>/dev/null)" || return 1
		b="$(git -C "$MONO_DIR" show "HEAD:$1/$f" 2>/dev/null | jq -Se 'del(.version)' 2>/dev/null)" || return 1
		[ "$a" = "$b" ] || return 1
	done <<<"$4"
}

# _adopt <name> <prefix> <tip> <url> <start> — merge with upstream winning
# conflicts, then make <prefix> exactly the upstream tree in the same merge
# commit: -X theirs keeps monorepo-only lines/files, which the issue rules out.
_adopt() {
	local name="$1" prefix="$2" tip="$3" url="$4" start="$5" files lo
	files="$(git -C "$MONO_DIR" diff --no-renames --name-only "$start:$prefix" "$tip" 2>/dev/null)"
	ux_info "$name: upstream 채택 — 바뀌는 파일 $(grep -c . <<<"$files")개"
	_bullet_files "$prefix" "$files"
	# rc 2 = nothing touched, so the caller must not roll back: the prompt may
	# have waited long enough for the user to edit or commit in the monorepo.
	# The upstream tree replaces the prefix, so local-only changes are lost: --yes
	# does not answer for them, only --force-adopt does (#2573).
	lo="$(_local_only "$prefix" "$tip" "$split")"
	if [ -n "$lo" ] && ! $FORCE_ADOPT; then
		ux_warning "$name: 로컬 전용 변경 $(grep -c . <<<"$lo")개 — upstream 채택 시 사라집니다"
		_bullet_files "$prefix" "$lo"
		# The prompt shows every file adoption changes, local-only ones marked.
		_confirm "$name" "$(awk 'NR == FNR { lo[$0] = 1; next } { print $0 (($0 in lo) ? "  (로컬 전용)" : "") }' \
			<(printf '%s\n' "$lo") <(printf '%s\n' "$files"))" strict || return 2
	else
		_confirm "$name" "$files" || return 2
	fi
	if [ "$(git -C "$MONO_DIR" rev-parse HEAD)" != "$start" ] ||
		[ -n "$(git -C "$MONO_DIR" status --porcelain --untracked-files=no)" ]; then
		ux_warning "$name: monorepo changed while waiting for confirmation (skipped)"
		return 2
	fi
	git -C "$MONO_DIR" merge -q --no-ff --no-commit --allow-unrelated-histories \
		-X subtree="$prefix" -X theirs "$tip" >/dev/null 2>&1
	git -C "$MONO_DIR" rev-parse -q --verify MERGE_HEAD >/dev/null || return 1
	git -C "$MONO_DIR" rm -rqf --ignore-unmatch -- "$prefix" >/dev/null 2>&1 &&
		git -C "$MONO_DIR" read-tree --prefix="$prefix/" -u "$tip" &&
		[ -z "$(git -C "$MONO_DIR" ls-files -u)" ] &&
		git -C "$MONO_DIR" commit -q -m "Merge upstream $url into $prefix (on-conflict: upstream)" || return 1
	# Verify: prefix == upstream tip, nothing outside prefix touched.
	[ "$(git -C "$MONO_DIR" rev-parse "HEAD:$prefix")" = "$(git -C "$MONO_DIR" rev-parse "$tip^{tree}")" ] &&
		git -C "$MONO_DIR" diff --quiet "$start" HEAD -- . ":(exclude)$prefix" || return 1
}

# _plugin_test <name> — opt-in (--plugin-test): it runs freshly fetched upstream
# code. package.json "test" script, if any; a failure warns, the merge stays.
_plugin_test() {
	local d="$MONO_DIR/$PLUGINS/$1"
	$PLUGIN_TEST && [ -f "$d/package.json" ] && command -v npm >/dev/null 2>&1 &&
		jq -e '.scripts.test // empty' "$d/package.json" >/dev/null 2>&1 || return 0
	# No stdin and a time cap: a watch-mode or prompting test would hang unseen.
	if (cd "$d" && CI=true ${TIMEOUT_CMD[@]+"${TIMEOUT_CMD[0]}" 300} npm test </dev/null >/dev/null 2>&1); then
		ux_info "$1: plugin test passed"
	else
		ux_warning "$1: plugin test failed (merge kept — cd $d && npm test)"
	fi
	# Tracked files the test rewrote would make the next plugin's merge fail.
	if [ -n "$(git -C "$MONO_DIR" status --porcelain --untracked-files=no -- "$PLUGINS/$1")" ]; then
		ux_warning "$1: plugin test changed tracked files (reverted)"
		git -C "$MONO_DIR" checkout -q HEAD -- "$PLUGINS/$1"
	fi
}

# _marketplace_drift <name> (#2582) — root .claude-plugin/marketplace.json vs
# plugins/<name>/.claude-plugin/marketplace.json on {name, description}, the
# monorepo tests/marketplace-list.sh key. Either file missing: silent skip (a
# monorepo without a marketplace). Default warns; --sync-marketplace replaces
# descriptions, appends missing entries (source mapped like that test's
# expected(): "./" -> github <owner>/<name>, a subfolder -> git-subdir + path)
# and commits on top of the merge. Root-only entries are never deleted.
_marketplace_drift() {
	local pmp="$MONO_DIR/$PLUGINS/$1/.claude-plugin/marketplace.json" rmp="$MONO_DIR/.claude-plugin/marketplace.json"
	local drift tmp kind entry left=0
	[ -f "$pmp" ] && [ -f "$rmp" ] || return 0
	# shellcheck disable=SC2016 # jq program, not shell
	if ! drift="$(jq -r --slurpfile p "$pmp" --arg repo "$1" '
		((.owner.name // "") + "/" + $repo) as $r | .plugins as $root | ($p[0].plugins // []) as $mine
		| ($mine[] | . as $e | ([$root[] | select(.name == $e.name)] | first) as $hit
			| if $hit == null then "누락\t\($e.name)" elif $hit.description != $e.description then "description 불일치\t\($e.name)" else empty end),
		  ($root[] | select((.source.repo // .source.url) == $r) | .name as $n
			| select([$mine[] | select(.name == $n)] == []) | "루트에만 있음\t\($n)")' "$rmp" 2>/dev/null)"; then
		ux_warning "$1: marketplace.json 을 읽지 못해 루트 드리프트 확인 불가"
		! $PUSH || { DRIFT=$((DRIFT + 1)) DRIFT_REPOS+=("$1"); } # unknown is not clean
		return 0
	fi
	[ -n "$drift" ] || return 0
	if $SYNC_MARKETPLACE && grep -qv '^루트에만 있음' <<<"$drift"; then
		tmp="$rmp.sync.$$"
		# shellcheck disable=SC2016 # jq program, not shell
		if jq --indent 2 --slurpfile p "$pmp" --arg repo "$1" '
			((.owner.name // "") + "/" + $repo) as $r
			| reduce ($p[0].plugins // [])[] as $e (.;
				if any(.plugins[]; .name == $e.name)
				then .plugins |= map(if .name == $e.name then .description = $e.description else . end)
				else .plugins += [{name: $e.name, description: $e.description, source: (
					if $e.source == "./" then {source: "github", repo: $r}
					else {source: "git-subdir", url: $r, path: ($e.source | ltrimstr("./"))} end)}] end)' \
			"$rmp" >"$tmp" 2>/dev/null && mv "$tmp" "$rmp" &&
			{ git -C "$MONO_DIR" diff --quiet -- .claude-plugin/marketplace.json ||
				{ git -C "$MONO_DIR" add -- .claude-plugin/marketplace.json &&
					git -C "$MONO_DIR" commit -q -m "chore(marketplace): sync $1 with the merged upstream" -- .claude-plugin/marketplace.json; }; }; then
			ux_success "$1: 루트 marketplace sync 커밋 (chore(marketplace): sync $1 with the merged upstream)"
			SYNCED=$((SYNCED + 1))
			drift="$(grep '^루트에만 있음' <<<"$drift")"
		else
			rm -f "$tmp"
			git -C "$MONO_DIR" checkout -q HEAD -- .claude-plugin/marketplace.json 2>/dev/null
			ux_warning "$1: 루트 marketplace sync 실패 (파일 되돌림)"
		fi
	fi
	while IFS=$'\t' read -r kind entry; do
		[ -n "$kind" ] || continue
		left=1
		if [ "$kind" = "루트에만 있음" ]; then
			ux_warning "$1: 루트 marketplace 드리프트 — entry $entry 루트에만 있음, 직접 삭제 필요"
		else
			ux_warning "$1: 루트 marketplace 드리프트 — entry $entry $kind, push 전 sync 필요"
		fi
	done <<<"$drift"
	[ "$left" -eq 0 ] || { DRIFT=$((DRIFT + 1)) DRIFT_REPOS+=("$1"); }
}

# _merged <name> <new-commits> — count a successful merge and run its post-merge checks.
_merged() {
	MERGED=$((MERGED + 1)) COMMITS=$((COMMITS + $2))
	_row "$1" 병합
	_plugin_test "$1"
	_marketplace_drift "$1"
}

for t in ${TARGETS[@]+"${TARGETS[@]}"}; do
	name="${t%%$'\t'*}" url="${t#*$'\t'}" split="" tip=""
	[[ "$AMBIGUOUS" != *$'\n'"$name"$'\n'* ]] || continue
	prefix="$PLUGINS/$name"
	if ! err="$(GIT_TERMINAL_PROMPT=0 ${TIMEOUT_CMD[@]+"${TIMEOUT_CMD[@]}"} git -C "$MONO_DIR" fetch -q -- "$url" HEAD 2>&1)"; then
		ux_warning "$name: upstream fetch failed — 확인 불가 ($url): $(printf '%s\n' "$err" | tail -n 1)"
		FAILED=$((FAILED + 1))
		_row "$name" "fetch 실패"
		continue
	fi
	tip="$(git -C "$MONO_DIR" rev-parse FETCH_HEAD)"
	# Up to date when upstream adds nothing: same tree, tip already merged, or
	# (the monorepo publishes mirrors with "subtree split") tip contained in
	# the split of HEAD — that last check walks history, so it runs last.
	if [ "$(git -C "$MONO_DIR" rev-parse "$tip^{tree}")" = "$(git -C "$MONO_DIR" rev-parse -q --verify "HEAD:$prefix" 2>/dev/null)" ] ||
		git -C "$MONO_DIR" merge-base --is-ancestor "$tip" HEAD 2>/dev/null ||
		{ split="$(cd "$MONO_DIR" && _subtree split -q --prefix="$prefix" HEAD 2>/dev/null)" &&
			git -C "$MONO_DIR" merge-base --is-ancestor "$tip" "$split" 2>/dev/null; }; then
		ux_success "$name: up-to-date with upstream"
		UP_TO_DATE=$((UP_TO_DATE + 1))
		# A rerun with --sync-marketplace repairs a repo merged by an earlier run.
		! $SYNC_MARKETPLACE || $DRY_RUN || _marketplace_drift "$name"
		continue
	fi
	lo="" released=false
	if $SYNC || $DRY_RUN; then lo="$(_local_only "$prefix" "$tip" "$split")"; fi
	if [ -n "$lo" ] && $SYNC && _release_only "$prefix" "$tip" "$split" "$lo"; then lo="" released=true; fi
	# --sync never decides over monorepo-only edits: an adopting or keeping policy does (#2604).
	if [ -n "$lo" ] && $SYNC && [ "$ON_CONFLICT" = abort ]; then
		ux_warning "$name: 로컬 전용 변경 $(grep -c . <<<"$lo")개 — 병합하지 않음 (skipped)"
		_bullet_files "$prefix" "$lo"
		HELD+=("$name")
		_row "$name" "skip: 로컬 전용 변경"
		continue
	fi
	if $DRY_RUN; then
		ahead="$(git -C "$MONO_DIR" rev-list --count "$tip" --not HEAD ${split:+"$split"} 2>/dev/null || echo "?")"
		if [ -n "$lo" ]; then
			ux_warning "$name: upstream changes available — upstream ${ahead}커밋 앞섬, 로컬 전용 변경 $(grep -c . <<<"$lo")개 ($MODE_TAG)"
			_bullet_files "$prefix" "$lo"
			LOCAL_ONLY+=("$name")
		else
			ux_info "$name: upstream changes available — upstream ${ahead}커밋 앞섬 ($MODE_TAG)"
		fi
		AHEAD+=("$name")
		MERGED=$((MERGED + 1))
		_row "$name" "병합 예정"
		continue
	fi
	start="$(git -C "$MONO_DIR" rev-parse HEAD)"
	new="$(git -C "$MONO_DIR" rev-list --count "$tip" --not "$start" ${split:+"$split"} 2>/dev/null || echo 0)"
	if out="$(cd "$MONO_DIR" && _subtree merge --prefix="$prefix" -m "Merge upstream $url into $prefix" "$tip" 2>&1)"; then
		ux_success "$name: merged upstream ($url)"
		_merged "$name" "$new"
	else
		conflict=false
		if [ -n "$(git -C "$MONO_DIR" ls-files -u 2>/dev/null)" ]; then conflict=true; fi
		_restore "$start"
		if $conflict && [ "$ON_CONFLICT" = ours ] && _fork_ok "$name" "$prefix" "$tip" "$start"; then
			if git -C "$MONO_DIR" merge -q --no-ff --allow-unrelated-histories -X subtree="$prefix" -X ours \
				-m "Merge upstream $url into $prefix (on-conflict: ours)" "$tip" >/dev/null 2>&1; then
				ux_success "$name: merged upstream ($url, conflicts kept as monorepo)"
				_merged "$name" "$new"
				continue
			fi
			_restore "$start"
		fi
		# Only the release bump conflicts and upstream is newer: its tree loses nothing.
		if $conflict && $released && [ "$ON_CONFLICT" = abort ] &&
			[ "$(printf '%s\n' "$(_version_at "HEAD:$prefix/")" "$(_version_at "$tip:")" | sort -V | tail -n 1)" = "$(_version_at "$tip:")" ] &&
			FORCE_ADOPT=true YES=true _adopt "$name" "$prefix" "$tip" "$url" "$start"; then
			ux_success "$name: merged upstream ($url, release version bump replaced)"
			_merged "$name" "$new"
			continue
		fi
		# A clean merge never reaches here, so monorepo edits survive unless they conflict.
		if $conflict && [ "$ON_CONFLICT" = upstream ]; then
			rc=0
			_adopt "$name" "$prefix" "$tip" "$url" "$start" || rc=$?
			if [ "$rc" -eq 0 ]; then
				ux_success "$name: merged upstream ($url, upstream tree adopted)"
				_merged "$name" "$new"
				continue
			fi
			[ "$rc" -eq 2 ] || _restore "$start"
			ux_warning "$name: merge conflict — upstream adoption not applied, manual pull needed"
			MANUAL+=("$name")
			_row "$name" "수동 pull 필요"
			continue
		fi
		if $conflict; then
			ux_warning "$name: merge conflict — aborted, manual pull needed"
		else
			ux_warning "$name: subtree merge failed — $(printf '%s\n' "$out" | tail -n 1)"
		fi
		MANUAL+=("$name")
		_row "$name" "수동 pull 필요"
	fi
done
# skills-sync's mirror-lag probe discards this output: a warning nobody sees must not count as reported.
[ -n "${SKILLS_SYNC_SKIP_ROOT:-}" ] || _root_changes

ux_section "Summary"
ux_bullet "Targets: ${#TARGETS[@]}"
if $DRY_RUN; then
	ux_bullet "Upstream changes available: $MERGED"
else
	ux_bullet "Upstream merged: $MERGED"
	ux_bullet "Upstream commits merged: $COMMITS"
fi
[ "$DRIFT" -eq 0 ] || ux_bullet "Marketplace drift: $DRIFT"
[ "$SYNCED" -eq 0 ] || ux_bullet "Marketplace synced: $SYNCED"
ux_bullet "Up to date: $UP_TO_DATE"
ux_bullet "Fetch failed: $FAILED"
[ "$NO_UPSTREAM" -eq 0 ] || ux_bullet "No upstream (GHES only): $NO_UPSTREAM"
ux_bullet "Manual pull needed: ${#MANUAL[@]}"
for r in ${REMAP_SRC[@]+"${REMAP_SRC[@]}"}; do
	for t in ${TARGETS[@]+"${TARGETS[@]}"}; do
		[ "${t%%$'\t'*}" = "${r%%$'\t'*}" ] || continue
		ux_info "${r%%$'\t'*}: ${r#*$'\t'} 와 비교 (upstream 재지정)"
	done
done
if [ ${#EXCLUDED[@]} -gt 0 ]; then
	ux_bullet "Excluded: ${#EXCLUDED[@]}"
	ux_info "제외: ${EXCLUDED[*]} (marketplaces.json 에 없음 — --plugin <repo> 로 지정)"
fi
if [ ${#MANUAL[@]} -gt 0 ]; then
	ux_warning "수동 pull 필요: ${MANUAL[*]} — git subtree pull --prefix=$PLUGINS/<repo> <upstream-url> <default-branch>"
fi
PUSH_HINT="git -C $MONO_DIR push origin $PUSH_BRANCH      (push 하지 않으면 사내 mirror 가 갱신되지 않는다)"
if ! $DRY_RUN && ! $PUSH && [ "$MERGED" -gt 0 ]; then
	ux_info "upstream 변경 ${MERGED}건 로컬 반영 — push 대기. push 후 확인: skills-sync upstream verify"
fi
if [ "$DRIFT" -gt 0 ]; then
	ux_warning "sync 먼저: 루트 marketplace 드리프트 ${DRIFT}개 repo — push 하면 모노레포 CI test 잡이 실패한다"
	if $SYNC_MARKETPLACE; then
		ux_bullet "루트에만 있는 entry 를 .claude-plugin/marketplace.json 에서 직접 정리한 뒤 push"
	else
		ux_bullet "sync:       skills-sync upstream pull ${DRIFT_REPOS[*]} --sync-marketplace${TARGET_ARG:+ --target $(printf '%q' "$TARGET_ARG")}"
	fi
fi
if ! $DRY_RUN && ! $PUSH && [ $((MERGED + SYNCED)) -gt 0 ]; then
	ux_bullet "병합 후:    $PUSH_HINT"
fi
# --status ends with the command to run next (#2573).
if $STATUS; then
	# Merged but not pushed: the mirrors are still behind (#2604).
	n="$(git -C "$MONO_DIR" rev-list --count --first-parent "origin/$PUSH_BRANCH..HEAD" 2>/dev/null || echo 0)"
	[ "$n" = 0 ] || ux_info "push 대기 커밋 ${n}개: $PUSH_HINT"
	if [ ${#AHEAD[@]} -gt 0 ]; then
		ux_info "upstream 이 앞선 plugin ${#AHEAD[@]}개: $(printf '%s, ' "${AHEAD[@]}" | sed 's/, $//')"
		# Bare pull merges every plugin: a --plugin-filtered run keeps its names.
		names=""
		[ "$SELECTED" = $'\n' ] || names=" ${AHEAD[*]}"
		ux_bullet "병합:       skills-sync upstream pull$names${TARGET_ARG:+ --target $(printf '%q' "$TARGET_ARG")}"
		ux_bullet "병합 후:    $PUSH_HINT"
		if [ ${#LOCAL_ONLY[@]} -gt 0 ]; then
			ux_warning "로컬 전용 변경 있음: ${LOCAL_ONLY[*]} — 충돌 시 --adopt 는 확인을 받고, 덮어쓰려면 --force-adopt"
		fi
	elif [ "$FAILED" -eq 0 ] && [ "$AMBIGUOUS" = $'\n' ] && ! $SKIPPED; then
		ux_success "모두 최신"
	fi
fi
# --sync ends with push (opt-in), the version list and one result line (#2604).
if $SYNC; then
	rc=0
	verified=""
	[ $((FAILED + ${#MANUAL[@]})) -eq 0 ] || rc=1
	if $PUSH && ! $DRY_RUN; then
		if [ "$DRIFT" -gt 0 ]; then
			ux_error "push 보류: 루트 marketplace 드리프트를 먼저 정리한 뒤 다시 실행하세요"
			rc=1 verified=" / push 보류"
		elif _sync_push; then
			[ "$PUSHED" = 0 ] || verified=" / CI·미러 확인 통과"
		else
			rc=1 verified=" / CI·미러 확인 미통과"
			[ "$PUSHED" != 0 ] || verified=" / push 실패"
		fi
	fi
	if [ ${#ROWS[@]} -gt 0 ]; then
		ux_section "upstream 버전 → 미러 버전"
		_origin_repo >/dev/null 2>&1 || ORIGIN_REPO=""
		for t in "${ROWS[@]}"; do
			# Cut by hand: IFS=<tab> read would fold an empty version field.
			name="${t%%$'\t'*}" t="${t#*$'\t'}" v=""
			[ -z "$ORIGIN_REPO" ] || v="$(_mirror_version "$name")"
			up="${t%%$'\t'*}"
			ux_bullet "$name: ${up:-?} → ${v:-?} (${t#*$'\t'})"
		done
	fi
	if [ ${#HELD[@]} -gt 0 ]; then
		ux_warning "로컬 전용 변경으로 skip: ${HELD[*]} — 확인 후 skills-sync upstream pull ${HELD[*]} [--adopt]${TARGET_ARG:+ --target $(printf '%q' "$TARGET_ARG")}, 그다음 sync 재실행"
	fi
	# A successful sync still leaves root files behind: say so next to the result (#2621).
	case "$ROOT_LEFT" in
	'') ux_warning "루트 포트: 확인 불가" ;;
	0) ux_info "루트 포트 남은 파일 없음" ;;
	*) ux_info "루트 포트 ${ROOT_LEFT}개 파일 남음 — skills-sync upstream port-root$TARGET_OPT" ;;
	esac
	label=병합
	! $DRY_RUN || label="병합 예정"
	msg="upstream sync: $label $MERGED / push ${PUSHED}커밋 / skip ${#HELD[@]}$([ ${#HELD[@]} -eq 0 ] || printf ' (로컬 전용 변경)') / 실패 $((FAILED + ${#MANUAL[@]}))$verified"
	if [ "$rc" -eq 0 ]; then ux_success "$msg"; else ux_warning "$msg"; fi
	if ! $PUSH && ! $DRY_RUN && [ $((MERGED + SYNCED)) -gt 0 ]; then
		ux_info "push 까지 한 번에: skills-sync upstream sync --push"
	fi
	exit "$rc"
fi
# --status is a report: a real fetch error is its failure. Merge runs keep
# exit 0 (skills-sync treats per-repo problems as WARN, only a broken run fails).
if $STATUS && [ "$FAILED" -gt 0 ]; then
	exit 1
fi
exit 0
