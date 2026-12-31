#!/bin/bash
# hermes/bootstrap_tls.sh: first Hermes install behind a TLS-intercepting proxy
#
# PURPOSE: Python 3.13+ rejects proxy certificates without an Authority Key
#          Identifier, so a first install cannot download Hermes' own pinned
#          Python — the one hermes/setup.sh Part 6 would patch. This script
#          downloads it with a temporarily patched pyenv Python, patches it,
#          then runs hermes/setup.sh (#2723).
# WHEN TO RUN: By hand, after hermes/setup.sh failed with "Missing Authority
#          Key Identifier". Never called by setup.sh or setup-extras.sh.
#
# The pyenv sitecustomize.py is back to its previous state when this ends.

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${_SCRIPT_DIR%/hermes}/shell-common/tools/ux_lib/ux_lib.sh"

# shortcut: fixed to the 3.14 minor of Hermes' pm/lock.json, bump when that minor changes
# (setup.sh, hermes_help.sh and AGENTS.md name the version too).
PY_VERSION="3.14.11"
PY_MINOR="${PY_VERSION%.*}"
PY_ROOT="${PYENV_ROOT:-${HOME}/.pyenv}/versions/${PY_VERSION}"
HERMES_CLONE="${HOME}/.hermes/hermes-agent"
UV_PYTHON_DIR="${UV_PYTHON_INSTALL_DIR:-${XDG_DATA_HOME:-${HOME}/.local/share}/uv/python}"
SITE_SRC="${_SCRIPT_DIR}/sitecustomize.py"
SITE_DST="${PY_ROOT}/lib/python${PY_MINOR}/sitecustomize.py"
SITE_BACKUP="${SITE_DST}.hermes-backup"
SITE_MARKER="${SITE_DST}.hermes-none"

ux_header "Hermes TLS Bootstrap"

# A killed run cannot restore. It leaves either the original as a backup, or a
# marker that there was no original.
if [ -e "${SITE_BACKUP}" ] || [ -L "${SITE_BACKUP}" ]; then
	mv -f "${SITE_BACKUP}" "${SITE_DST}" || exit 1
	ux_warning "restored ${SITE_DST} left patched by an interrupted run"
elif [ -e "${SITE_MARKER}" ]; then
	rm -f "${SITE_DST}" "${SITE_MARKER}" || exit 1
	ux_warning "removed ${SITE_DST} left by an interrupted run"
fi

# ============================================================================
# Step 0: prerequisites — report every missing one, change nothing
# ============================================================================

ready=1
if [ ! -x "${PY_ROOT}/bin/python" ]; then
	ux_error "pyenv Python ${PY_VERSION} not found"
	ux_bullet "Install it (sudo, makes it the pyenv global): install-py ${PY_VERSION}"
	ready=0
fi
if [ ! -f "${HERMES_CLONE}/pm/cli.py" ]; then
	ux_error "Hermes checkout not found: ${HERMES_CLONE}"
	ux_bullet "Run the installer once, a failed run leaves the checkout: ./hermes/setup.sh"
	ready=0
fi
# The Hermes installer prefers a uv-managed Python of this minor over PATH.
if compgen -G "${UV_PYTHON_DIR}/cpython-${PY_MINOR}[.-]*" >/dev/null; then
	ux_error "uv-managed Python ${PY_MINOR} found in ${UV_PYTHON_DIR} — the Hermes installer would use it instead"
	ux_bullet "Remove it, if nothing else needs it: uv python uninstall ${PY_MINOR}"
	ready=0
fi
if [ "${ready}" -eq 0 ]; then
	ux_info "Nothing was installed. Fix the above, then re-run: ./hermes/bootstrap_tls.sh"
	exit 1
fi

# ============================================================================
# Step 1: patch the pyenv Python until this script ends
# ============================================================================

had_original=0
if [ -e "${SITE_DST}" ] || [ -L "${SITE_DST}" ]; then had_original=1; fi

_restore_site() {
	if [ "${had_original}" -eq 0 ]; then
		rm -f "${SITE_DST}" "${SITE_MARKER}"
	elif [ -e "${SITE_BACKUP}" ] || [ -L "${SITE_BACKUP}" ]; then
		mv -f "${SITE_BACKUP}" "${SITE_DST}"
	fi || ux_error "Could not restore ${SITE_DST}"
}
trap _restore_site EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

if [ "${had_original}" -eq 1 ]; then
	mv "${SITE_DST}" "${SITE_BACKUP}" || exit 1
else
	touch "${SITE_MARKER}" || exit 1
fi
cp "${SITE_SRC}" "${SITE_DST}" || exit 1
ux_info "patched pyenv ${PY_VERSION} (non-strict X509) until this script ends"

# ============================================================================
# Steps 2-3: download only Hermes' pinned Python
# ============================================================================

# First on PATH, so the installer's `uv python find --system` picks this one too.
export PATH="${PY_ROOT}/bin:${PATH}"

ux_section "Hermes pinned Python"
if ! (cd "${HERMES_CLONE}" && "${PY_ROOT}/bin/python" -m pm.cli install python); then
	ux_error "Could not download Hermes' pinned Python"
	ux_bullet "Check the output above, then re-run: ./hermes/bootstrap_tls.sh"
	exit 1
fi

# ============================================================================
# Step 4: patch the pinned Python, before the installer downloads with it
# ============================================================================

# Fails when there is no pinned Python or a copy fails.
_patch_pinned() {
	local lib_dir patched=0
	for lib_dir in "${HOME}"/.hermes/tools/python-*/lib/python3.*; do
		[ -d "${lib_dir}" ] || continue
		cp "${SITE_SRC}" "${lib_dir}/sitecustomize.py" || return 1
		patched=1
	done
	[ "${patched}" -eq 1 ]
}

if ! _patch_pinned; then
	ux_error "Could not patch a pinned Python under ~/.hermes/tools"
	exit 1
fi
ux_success "patched Hermes' pinned Python"

# ============================================================================
# Step 5: the normal setup, then patch again what the installer drops
# ============================================================================

HERMES_TLS_BOOTSTRAP=1 bash "${_SCRIPT_DIR}/setup.sh" || exit
# setup.sh Part 6 skips this on a PC with no CA configured.
_patch_pinned || ux_warning "Could not re-patch Hermes' pinned Python"
# setup.sh exits 0 even when the install failed, so look for its launcher.
if [ ! -x "${HERMES_CLONE}/.hermes/bin/hermes" ]; then
	ux_error "Hermes was not installed — see the setup output above"
	exit 1
fi
ux_info "Verify in a new shell: hermes --version"
