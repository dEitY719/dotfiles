#!/usr/bin/env bash
# claude/plugin/git-pull-skills.sh
#
# Batch fetch/pull/rebase all git repositories under ~/para/project/skills.
# Safely skips dirty trees and detached/non-main branches.
#
# Monorepo (#2533): with skills-monorepo.json next to this script, a target
# that is the monorepo clone is pulled as one repo. A target that still holds
# individual clones pulls <target>-monorepo when it exists, skips the clones
# found under its plugins_dir, and warns with the manual switch steps.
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

TARGET_DIR="${SKILLS_DIR:-$HOME/para/project/skills}"
DRY_RUN=false
ALL_BRANCHES=false
JOBS="${DOTFILES_SKILLS_JOBS:-4}"

_usage() {
	cat <<USAGE
Usage: git-pull-skills.sh [options]

Options:
  --dry-run             Check repository status and incoming updates without pulling
  --all-branches        Pull non-main branches if tracking remote exists (default: skips non-main branches)
  --target <dir>        Target directory to search for git repositories (default: ~/para/project/skills;
                        hidden directories such as .claude are skipped)
  --jobs <N>            Repositories processed in parallel (default: \$DOTFILES_SKILLS_JOBS or 4; 1 = sequential)
  -h, --help, help      Show this help message

Fetch tuning (env): GIT_PULL_SKILLS_FETCH_TIMEOUT (seconds per attempt, default 30),
GIT_PULL_SKILLS_FETCH_ATTEMPTS (default 3), GIT_PULL_SKILLS_FETCH_BACKOFF (seconds, default 2;
waits N, 2N, ... between attempts; the timeout needs timeout(1) or gtimeout). An upstream-only
fetch failure is a warning, not a failure.

Monorepo: skills-monorepo.json (+ skills-monorepo.local.json override) next to
this script names it. A target that is its clone is pulled as one repo; else
<target>-monorepo is pulled and clones under its plugins_dir are skipped.
USAGE
}

# Parse options
while [ $# -gt 0 ]; do
	case "$1" in
	--dry-run)
		DRY_RUN=true
		shift
		;;
	--all-branches)
		ALL_BRANCHES=true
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
	--jobs)
		JOBS="${2:-}"
		shift $(($# > 1 ? 2 : 1))
		;;
	--jobs=*)
		JOBS="${1#*=}"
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

case "$JOBS" in
'' | *[!0-9]* | 0*)
	ux_error "--jobs (or DOTFILES_SKILLS_JOBS) must be a positive integer, got '$JOBS'."
	exit 2
	;;
esac

if [ ! -d "$TARGET_DIR" ]; then
	ux_error "Target directory does not exist: $TARGET_DIR"
	exit 1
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

MONO_REPO="" MONO_PLUGINS="" MONO_DIR=""
if [ -e "$SCRIPT_DIR/skills-monorepo.json" ] || [ -e "$SCRIPT_DIR/skills-monorepo.local.json" ]; then
	if ! command -v jq >/dev/null 2>&1; then
		ux_warning "jq not found: skills-monorepo config ignored (individual clones only)"
	elif ! MONO_LINE="$(_monorepo_config "$SCRIPT_DIR")"; then
		ux_error "Invalid skills-monorepo config in $SCRIPT_DIR (need {\"repo\": \"<owner>/<repo>\", \"plugins_dir\": \"<name>\"})"
		exit 1
	elif [ -n "$MONO_LINE" ]; then
		MONO_REPO="${MONO_LINE%%$'\t'*}"
		MONO_PLUGINS="${MONO_LINE#*$'\t'}"
	fi
fi

ux_header "Git Pull Skills: $TARGET_DIR"
if $DRY_RUN; then
	ux_info "Mode: DRY-RUN (no working directory modifications)"
fi

UPDATED=0
UP_TO_DATE=0
SKIPPED_DIRTY=0
SKIPPED_BRANCH=0
SKIPPED_NOT_GIT=0
FAILED=0
SKIPPED_UPSTREAM=0
PUSH_PENDING=0

# Fetch hardening (#2512): a proxied link to github.com drops fetches now and
# then, so retry with backoff, cap each attempt, and never wait on a prompt.
FETCH_TIMEOUT="${GIT_PULL_SKILLS_FETCH_TIMEOUT:-30}"
FETCH_ATTEMPTS="${GIT_PULL_SKILLS_FETCH_ATTEMPTS:-3}"
FETCH_BACKOFF="${GIT_PULL_SKILLS_FETCH_BACKOFF:-2}"
# A non-number would make the attempt test error out and retry forever.
for var in FETCH_TIMEOUT FETCH_ATTEMPTS FETCH_BACKOFF; do
	[ "$var" = FETCH_BACKOFF ] && [ "${!var}" = 0 ] && continue
	case "${!var}" in
	'' | *[!0-9]* | 0*)
		ux_error "GIT_PULL_SKILLS_$var must be a positive integer (backoff may be 0), got '${!var}'."
		exit 2
		;;
	esac
done
TIMEOUT_CMD=""
if command -v timeout >/dev/null 2>&1; then
	TIMEOUT_CMD=timeout
elif command -v gtimeout >/dev/null 2>&1; then
	TIMEOUT_CMD=gtimeout
else
	ux_warning "timeout(1) not found (macOS: brew install coreutils) — fetches run without a time limit"
fi

# _batch_ssh <dir> — the ssh command that never prompts (a prompt under
# timeout(1) or in a buffered job hangs unseen), or nothing when the user set
# their own: core.sshCommand, GIT_SSH or GIT_SSH_COMMAND win (PR #2513 review).
_batch_ssh() {
	[ -z "${GIT_SSH_COMMAND:-}" ] && [ -z "${GIT_SSH:-}" ] &&
		! git -C "$1" config --get core.sshCommand >/dev/null 2>&1 &&
		printf '%s\n' "ssh -o BatchMode=yes"
	return 0
}

# _fetch <dir> <remote> — git fetch with retry (backoff N, 2N, ...) and a
# per-attempt timeout. On final failure FETCH_ERR holds the last stderr line
# that is not git's generic "could not read from remote" boilerplate.
_fetch() {
	local dir="$1" remote="$2" attempt=1 rc err ssh_cmd
	ssh_cmd="$(_batch_ssh "$dir")"
	FETCH_ERR=""
	while :; do
		err="$(GIT_TERMINAL_PROMPT=0 env ${ssh_cmd:+"GIT_SSH_COMMAND=$ssh_cmd"} \
			${TIMEOUT_CMD:+$TIMEOUT_CMD -k 5 "$FETCH_TIMEOUT"} \
			git -C "$dir" fetch "$remote" 2>&1 >/dev/null)"
		rc=$?
		[ "$rc" -eq 0 ] && return 0
		if [ "$rc" -eq 124 ] && [ -n "$TIMEOUT_CMD" ]; then
			FETCH_ERR="timed out after ${FETCH_TIMEOUT}s (GIT_PULL_SKILLS_FETCH_TIMEOUT)"
		else
			FETCH_ERR="$(printf '%s\n' "$err" | sed -e '/^[[:space:]]*$/d' \
				-e '/^fatal: Could not read from remote repository\.$/d' \
				-e '/^Please make sure you have the correct access rights$/d' \
				-e '/^and the repository exists\.$/d' | tail -n 1)"
			FETCH_ERR="${FETCH_ERR:-git fetch exited $rc}"
		fi
		[ "$attempt" -ge "$FETCH_ATTEMPTS" ] && return 1
		sleep $((FETCH_BACKOFF * attempt))
		attempt=$((attempt + 1))
	done
}

# --- job pool (#2198) -------------------------------------------------------
# Same block in git-pull-skills.sh and update-plugins.sh: each script must stay
# runnable as a single copied file (the bats fixtures copy it alone).

# _count <VAR> — record one outcome for <VAR>. Jobs run in subshells, so a
# plain VAR=$((VAR + 1)) would be lost; _pool_flush sums these files instead.
_count() {
	printf '%s\n' "$1" >>"$RES_FILE"
}

# _pool_wait — block until a job finishes. `wait -n` needs bash 4.3+; older
# bash (stock macOS 3.2) waits for the whole running batch instead.
_pool_wait() {
	if [ "${BASH_VERSINFO[0]}" -gt 4 ] || { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -ge 3 ]; }; then
		wait -n
	else
		wait
	fi
}

# _pool_flush [all] — replay finished jobs in launch order and sum their
# outcomes, stopping at the first job still running: output streams while the
# pool works yet stays in argument order, so --jobs 1 and --jobs N print the
# same. "all" (after the final wait) also replays a job that died before its
# DONE line, and counts it as failed.
_pool_flush() {
	local n k
	while [ "$POOL_NEXT" -le "$POOL_SEQ" ]; do
		n=$POOL_NEXT
		if ! grep -qx DONE "$POOL_DIR/$n.res" 2>/dev/null; then
			[ "${1:-}" = all ] || return 0
			ux_error "${POOL_NAMES[n]}: job exited without a result"
			FAILED=$((FAILED + 1))
		fi
		cat "$POOL_DIR/$n.out"
		cat "$POOL_DIR/$n.err" >&2
		if [ -f "$POOL_DIR/$n.res" ]; then
			while IFS= read -r k; do
				case " $POOL_COUNTERS " in
				*" $k "*) printf -v "$k" '%d' $((${!k} + 1)) ;;
				esac
			done <"$POOL_DIR/$n.res"
		fi
		POOL_NEXT=$((n + 1))
	done
}

# _run_pool <worker> <item>... — run `<worker> <item>` for each item, at most
# $JOBS at once, each buffered under $POOL_DIR/<seq>.{out,err,res}.
_run_pool() {
	local worker="$1" item
	shift
	for item in "$@"; do
		while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do
			_pool_wait
			_pool_flush
		done
		POOL_SEQ=$((POOL_SEQ + 1))
		POOL_NAMES[POOL_SEQ]="${item##*/}"
		(
			RES_FILE="$POOL_DIR/$POOL_SEQ.res"
			"$worker" "$item"
			_count DONE
		) >"$POOL_DIR/$POOL_SEQ.out" 2>"$POOL_DIR/$POOL_SEQ.err" &
	done
	wait
	_pool_flush all
}

POOL_SEQ=0
POOL_NEXT=1
POOL_NAMES=()
POOL_DIR="$(mktemp -d)" || {
	ux_error "mktemp -d failed — cannot buffer job output."
	exit 1
}
trap 'rm -rf "$POOL_DIR"' EXIT
# --- end job pool ------------------------------------------------------------

# _count_push_pending <dir> <ref> — one PUSH_PENDING per commit of <dir> not
# yet on <ref>: this script never pushes a diverged or ahead repo (#2556).
_count_push_pending() {
	local n
	n="$(git -C "$1" rev-list --count "$2..HEAD" 2>/dev/null)" || n=0
	while [ "${n:-0}" -gt 0 ]; do
		_count PUSH_PENDING
		n=$((n - 1))
	done
}

# _process_repo <dir> — sync one repository. Repos share no state, so this is
# safe to run concurrently (#2198).
_process_repo() {
	local repo_dir="$1" repo_name branch status_porcelain has_upstream start_sha
	local remote_ref local_sha remote_sha base_sha upstream_down=false ssh_cmd
	repo_name="$(basename "$repo_dir")"

	# 1. Check if git repo
	if ! git -C "$repo_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
		ux_warning "$repo_name: not a git repository (skipped)"
		_count SKIPPED_NOT_GIT
		return 0
	fi

	# 2. Check current branch
	branch="$(git -C "$repo_dir" branch --show-current 2>/dev/null || true)"
	if [ -z "$branch" ]; then
		ux_warning "$repo_name: detached HEAD (skipped)"
		_count SKIPPED_BRANCH
		return 0
	fi

	# Skip non-main/master branches by default unless --all-branches is set
	if ! $ALL_BRANCHES && [ "$branch" != "main" ] && [ "$branch" != "master" ]; then
		ux_info "$repo_name: on non-main branch '$branch' (skipped, use --all-branches to include)"
		_count SKIPPED_BRANCH
		return 0
	fi

	# 3. Check dirty state (uncommitted changes)
	# Force untracked files into the check: the conflict path runs `clean -fd`.
	status_porcelain="$(git -C "$repo_dir" status --porcelain --untracked-files=normal 2>/dev/null || true)"
	# Repos outside the monorepo are cloned inside it (#2533): an untracked
	# nested clone is not a change, and `clean -fd` never removes one.
	if [ "$repo_dir" = "$MONO_DIR" ] && [ -n "$status_porcelain" ]; then
		status_porcelain="$(printf '%s\n' "$status_porcelain" | while IFS= read -r line; do
			[[ "$line" == '?? '*/ && -e "$repo_dir/${line#?? }.git" ]] || printf '%s\n' "$line"
		done)"
	fi
	if [ -n "$status_porcelain" ]; then
		ux_warning "$repo_name: dirty working tree on '$branch' (skipped)"
		_count SKIPPED_DIRTY
		return 0
	fi

	# 4. Check remote origin
	if ! git -C "$repo_dir" config --get remote.origin.url >/dev/null 2>&1; then
		ux_warning "$repo_name: no remote 'origin' configured (skipped)"
		_count SKIPPED_BRANCH
		return 0
	fi

	# 4.1 Check dual-remote (origin + upstream)
	has_upstream=false
	if git -C "$repo_dir" config --get remote.upstream.url >/dev/null 2>&1; then
		has_upstream=true
	fi

	# Fetch origin (and upstream; without refspec to update tracking refs).
	if ! _fetch "$repo_dir" origin; then
		ux_error "$repo_name: git fetch origin failed: $FETCH_ERR"
		_count FAILED
		return 0
	fi
	# An upstream-only failure is a warning: sync against origin alone (#2512).
	if $has_upstream && ! _fetch "$repo_dir" upstream; then
		ux_warning "$repo_name: git fetch upstream failed, upstream merge skipped: $FETCH_ERR"
		_count SKIPPED_UPSTREAM
		has_upstream=false
		upstream_down=true
	fi

	if $has_upstream; then
		start_sha="$(git -C "$repo_dir" rev-parse HEAD 2>/dev/null)"

		# Check if local has incorporated both origin and upstream, and origin is at HEAD
		if git -C "$repo_dir" merge-base --is-ancestor "origin/$branch" HEAD 2>/dev/null && \
		   git -C "$repo_dir" merge-base --is-ancestor "upstream/$branch" HEAD 2>/dev/null && \
		   git -C "$repo_dir" merge-base --is-ancestor HEAD "origin/$branch" 2>/dev/null; then
			ux_success "$repo_name: up-to-date (origin+upstream: $branch)"
			_count UP_TO_DATE
			return 0
		fi

		if $DRY_RUN; then
			ux_info "$repo_name: updates available from origin/upstream ($branch, dry-run)"
			_count UPDATED
			return 0
		fi

		# Merge origin then upstream
		if ! git -C "$repo_dir" merge --no-edit "origin/$branch" >/dev/null 2>&1; then
			git -C "$repo_dir" merge --abort >/dev/null 2>&1 || true
			git -C "$repo_dir" reset --hard "$start_sha" >/dev/null 2>&1 || true
			git -C "$repo_dir" clean -fd >/dev/null 2>&1 || true
			ux_error "$repo_name: merge origin/$branch failed (conflict)"
			_count FAILED
			return 0
		fi

		if ! git -C "$repo_dir" merge --no-edit "upstream/$branch" >/dev/null 2>&1; then
			git -C "$repo_dir" merge --abort >/dev/null 2>&1 || true
			git -C "$repo_dir" reset --hard "$start_sha" >/dev/null 2>&1 || true
			git -C "$repo_dir" clean -fd >/dev/null 2>&1 || true
			ux_error "$repo_name: merge upstream/$branch failed (conflict)"
			_count FAILED
			return 0
		fi

		# Push to origin
		ssh_cmd="$(_batch_ssh "$repo_dir")"
		if env ${ssh_cmd:+"GIT_SSH_COMMAND=$ssh_cmd"} git -C "$repo_dir" push origin "$branch" >/dev/null 2>&1; then
			ux_success "$repo_name: synced and pushed to origin ($branch)"
			_count UPDATED
		else
			ux_error "$repo_name: git push origin failed"
			_count FAILED
		fi
		return 0
	fi

	# Determine tracking remote ref
	remote_ref="origin/$branch"
	if ! git -C "$repo_dir" rev-parse --verify "$remote_ref" >/dev/null 2>&1; then
		# If branch is master/main and origin only has the other one, check fallback
		if [ "$branch" = "master" ] && git -C "$repo_dir" rev-parse --verify "origin/main" >/dev/null 2>&1; then
			remote_ref="origin/main"
		elif [ "$branch" = "main" ] && git -C "$repo_dir" rev-parse --verify "origin/master" >/dev/null 2>&1; then
			remote_ref="origin/master"
		else
			ux_warning "$repo_name: remote ref '$remote_ref' not found (skipped)"
			_count SKIPPED_BRANCH
			return 0
		fi
	fi

	# Compare local branch with remote ref
	local_sha="$(git -C "$repo_dir" rev-parse HEAD 2>/dev/null)"
	remote_sha="$(git -C "$repo_dir" rev-parse "$remote_ref" 2>/dev/null)"

	if [ "$local_sha" = "$remote_sha" ]; then
		ux_success "$repo_name: up-to-date ($branch)"
		_count UP_TO_DATE
		return 0
	fi

	# Check divergence
	base_sha="$(git -C "$repo_dir" merge-base HEAD "$remote_ref" 2>/dev/null || true)"
	if [ "$base_sha" = "$remote_sha" ]; then
		ux_info "$repo_name: local is ahead of $remote_ref ($branch)"
		_count UP_TO_DATE
		_count_push_pending "$repo_dir" "$remote_ref"
		return 0
	fi

	if $DRY_RUN; then
		if [ "$base_sha" = "$local_sha" ]; then
			ux_info "$repo_name: updates available from $remote_ref (dry-run)"
		else
			ux_warning "$repo_name: diverged from $remote_ref (dry-run, $($upstream_down && echo merge || echo rebase) required)"
		fi
		_count UPDATED
		return 0
	fi

	# Fast-forward / rebase on the ref fetched above (no second, uncapped fetch).
	# With upstream down, merge instead: a rebase would flatten an unpushed
	# upstream merge and replay upstream's commits as new ones.
	if git -C "$repo_dir" merge --ff-only "$remote_ref" >/dev/null 2>&1; then
		ux_success "$repo_name: updated via ff-only ($branch)"
		_count UPDATED
	elif $upstream_down && git -C "$repo_dir" merge --no-edit "$remote_ref" >/dev/null 2>&1; then
		ux_success "$repo_name: updated via merge ($remote_ref)"
		_count UPDATED
		_count_push_pending "$repo_dir" "$remote_ref"
	elif ! $upstream_down && git -C "$repo_dir" rebase "$remote_ref" >/dev/null 2>&1; then
		ux_success "$repo_name: updated via rebase ($remote_ref)"
		_count UPDATED
		_count_push_pending "$repo_dir" "$remote_ref"
	else
		# Abort a half-done rebase or merge to keep the repo clean
		git -C "$repo_dir" rebase --abort >/dev/null 2>&1 || true
		git -C "$repo_dir" merge --abort >/dev/null 2>&1 || true
		ux_error "$repo_name: update failed (conflict or $($upstream_down && echo merge || echo rebase) error)"
		_count FAILED
	fi
}

# Subdirectories sorted alphabetically; hidden ones (.claude, ...) are never
# skill repos.
REPO_DIRS=()
SKIPPED_MONO=0
[ "$TARGET_DIR" = / ] || TARGET_DIR="${TARGET_DIR%/}"
if [ -n "$MONO_REPO" ] && [ -e "$TARGET_DIR/.git" ]; then
	MONO_DIR="$TARGET_DIR"
	REPO_DIRS+=("$MONO_DIR")
elif [ -n "$MONO_REPO" ] && [ -e "$TARGET_DIR-monorepo/.git" ]; then
	MONO_DIR="$TARGET_DIR-monorepo"
	_monorepo_switch_hint "$TARGET_DIR" "$MONO_DIR"
	REPO_DIRS+=("$MONO_DIR")
fi
while IFS= read -r repo_dir; do
	[ -n "$repo_dir" ] || continue
	if [ "$MONO_DIR" = "$TARGET_DIR" ]; then
		# Inside the monorepo clone only nested clones are repos (plugins/ is not).
		[ -e "$repo_dir/.git" ] || continue
	elif [ -n "$MONO_DIR" ] && [ -d "$MONO_DIR/$MONO_PLUGINS/${repo_dir##*/}" ]; then
		ux_info "${repo_dir##*/}: in monorepo $MONO_REPO (skipped)"
		SKIPPED_MONO=$((SKIPPED_MONO + 1))
		continue
	fi
	REPO_DIRS+=("$repo_dir")
done < <(find "$TARGET_DIR" -mindepth 1 -maxdepth 1 -type d ! -name '.*' | LC_ALL=C sort)
TOTAL=${#REPO_DIRS[@]}

POOL_COUNTERS="UPDATED UP_TO_DATE SKIPPED_DIRTY SKIPPED_BRANCH SKIPPED_NOT_GIT SKIPPED_UPSTREAM PUSH_PENDING FAILED"
# Parallel jobs have their output buffered, so a credential prompt would hang
# unseen: fail that fetch instead (#2198 review). ssh prompts: _batch_ssh.
if [ "$JOBS" -gt 1 ]; then
	export GIT_TERMINAL_PROMPT=0
fi
_run_pool _process_repo ${REPO_DIRS[@]+"${REPO_DIRS[@]}"}

ux_section "Summary"
ux_bullet "Total scanned: $TOTAL"
if $DRY_RUN; then
	ux_bullet "Updates available: $UPDATED"
else
	ux_bullet "Updated: $UPDATED"
fi
ux_bullet "Up to date: $UP_TO_DATE"
ux_bullet "Skipped (dirty): $SKIPPED_DIRTY"
ux_bullet "Skipped (non-main / detached): $SKIPPED_BRANCH"
ux_bullet "Skipped (not git): $SKIPPED_NOT_GIT"
[ -z "$MONO_DIR" ] || ux_bullet "Skipped (in monorepo): $SKIPPED_MONO"
[ "$PUSH_PENDING" -eq 0 ] || ux_bullet "Push pending (commits): $PUSH_PENDING"
if [ "$SKIPPED_UPSTREAM" -gt 0 ]; then
	ux_warning "Upstream fetch failed (origin-only sync): $SKIPPED_UPSTREAM"
fi
if [ "$FAILED" -gt 0 ]; then
	ux_bullet "Failed: $FAILED"
	exit 1
fi

exit 0
