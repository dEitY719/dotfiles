#!/bin/bash
# hermes/setup.sh: Hermes Agent install + config activation
#
# PURPOSE: Make a fresh machine's Hermes Agent match this repo — seed the
#          tracked config, install the CLI, wire up a custom OpenAI-compatible
#          LLM endpoint, and (optionally) prepare the browser automation tool
#          for a TLS-intercepting network.
# WHEN TO RUN: Via ./setup-extras.sh (do NOT run manually)
# SSOT: Config template is hermes/config.yaml — copied (never symlinked) to
#       ~/.hermes/config.yaml; see Part 1.
#       Endpoint credentials: HERMES_LLM_* in the repo's .enc.env (#2096),
#       else hermes/llm_endpoint.local.sh
#       (gitignored — copy hermes/llm_endpoint.local.example to create it)
#
# Failure policy: Part 1 (config seed copy) hard-fails — without a local config
# hermes silently reverts to its built-in defaults. Parts 2-6
# soft-fail: they reach the network (installer, npm registry) or depend on
# host-specific state (a certificate path, certutil) that this script cannot
# fix, and everything they provide degrades gracefully — no CLI means the help
# text still tells you how to install it, no endpoint config means hermes falls
# back to its own provider defaults, no browser tool means the agent loses one
# capability. Never abort the parent setup-extras.sh — which runs under `set -e` —
# over any of it: warn and move on.
#
# Optional inputs (all unset by default; each unset one skips its Part):
#   HERMES_AGENT_BROWSER_DIR    — where agent-browser's package.json lives
#   HERMES_BROWSER_FULL_INSTALL — 1 installs the desktop (Electron) workspace too
#   HERMES_CORP_CA_CERT         — root CA to import into Chromium's NSS store
# Opt out of the install halves with HERMES_SKIP_INSTALL=1 / HERMES_SKIP_BROWSER=1.

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES_ROOT="${_SCRIPT_DIR%/hermes}"
SHELL_COMMON="${DOTFILES_ROOT}/shell-common"

source "${SHELL_COMMON}/tools/ux_lib/ux_lib.sh"
source "${SHELL_COMMON}/tools/custom/lib/install_helpers.sh"
# .enc.env reader for Part 3 (both files are interactive-guarded).
DOTFILES_FORCE_INIT=1 source "${SHELL_COMMON}/tools/integrations/sops.sh"
DOTFILES_FORCE_INIT=1 source "${SHELL_COMMON}/functions/secret_run.sh"

HERMES_CONFIG_SRC="${_SCRIPT_DIR}/config.yaml"
HERMES_CONFIG_DIR="${HOME}/.hermes"
HERMES_CONFIG_DST="${HERMES_CONFIG_DIR}/config.yaml"
HERMES_ENDPOINT_LOCAL="${_SCRIPT_DIR}/llm_endpoint.local.sh"
HERMES_INSTALL_URL="https://hermes-agent.nousresearch.com/install.sh"

ux_header "Hermes Agent Setup"

# ============================================================================
# Part 1: config seed copy (hard-fail)
# ============================================================================

# The source must exist; without it a fresh machine gets no seed config and
# hermes silently falls back to its built-in defaults.
if [ ! -f "${HERMES_CONFIG_SRC}" ]; then
	ux_error "Source config not found: ${HERMES_CONFIG_SRC}"
	exit 1
fi

# hermes creates this directory itself on first run, but setup.sh may run first.
if [ ! -d "${HERMES_CONFIG_DIR}" ]; then
	mkdir -p "${HERMES_CONFIG_DIR}" || { ux_error "Could not create: ${HERMES_CONFIG_DIR}"; exit 1; }
	ux_success "Created: ~/.hermes"
fi

# ~/.hermes/config.yaml is seeded once from the tracked template and is this
# machine's file from then on — never a symlink.
#
# Why not a symlink: hermes rewrites that path itself (OAuth setup, model
# selection, `_config_version` stamping) on paths this repo does not control.
# Through a symlink every one of those writes lands in the tracked
# hermes/config.yaml, replacing the documented placeholder with one PC's live
# runtime state — the same write-through leak claude/settings.json hit via
# `/model` (#924/#940), and the same fix: copy once, never link.
#
#   missing    → copy the tracked template
#   symlink    → detach: copy what it currently *resolves to*, so a legacy
#                link's live content survives the migration (recopying the
#                template here would discard this PC's real settings)
#   real file  → leave untouched. The template is comments only, so it has
#                nothing to re-propagate, and hermes keeps rewriting keys like
#                _config_version — re-syncing would only fight the CLI and
#                clobber the user's model choice.
_hermes_ensure_config_copy() {
	if [ -L "${HERMES_CONFIG_DST}" ]; then
		local resolved
		# Plain `readlink` (no -f, a GNU-only flag missing on macOS/BSD) is
		# enough here: this repo only ever creates this link with an absolute
		# target (HERMES_CONFIG_SRC), so one level of resolution is sufficient.
		resolved=$(readlink "${HERMES_CONFIG_DST}" 2>/dev/null)
		if [ -z "${resolved}" ] || [ ! -f "${resolved}" ]; then
			# Dangling link: no live content to keep, so seed from the template.
			resolved="${HERMES_CONFIG_SRC}"
		fi
		# Stage in the same dir, then `mv` — rename() atomically replaces the
		# symlink with the staged file in one step, so there is never a window
		# where ~/.hermes/config.yaml is missing (a plain rm-then-cp would leave
		# it gone if the copy failed after the removal).
		local staged="${HERMES_CONFIG_DST}.new.$$"
		cp "${resolved}" "${staged}" || { ux_error "Could not stage config copy: ${staged}"; exit 1; }
		mv "${staged}" "${HERMES_CONFIG_DST}" || { rm -f "${staged}"; ux_error "Could not install config copy: ${HERMES_CONFIG_DST}"; exit 1; }
		ux_success "Detached legacy symlink → real file (content preserved): ~/.hermes/config.yaml"
		return 0
	fi

	if [ -e "${HERMES_CONFIG_DST}" ]; then
		ux_success "Local config already present (real file, left as-is): ~/.hermes/config.yaml"
		return 0
	fi

	cp "${HERMES_CONFIG_SRC}" "${HERMES_CONFIG_DST}" || { ux_error "Could not seed config: ${HERMES_CONFIG_DST}"; exit 1; }
	ux_success "Seeded from ${HERMES_CONFIG_SRC}: ~/.hermes/config.yaml"
}

_hermes_ensure_config_copy

# ============================================================================
# Part 2: CLI install (soft-fail, idempotent)
# ============================================================================

# On a TLS error `hermes --version` prints the error before or instead of the version (#2725).
_hermes_version() {
	hermes --version 2>&1 | grep -m1 'Hermes Agent v' ||
		echo "version unknown — check in a new shell: hermes --version"
}

_hermes_install_cli() {
	if [ "${HERMES_SKIP_INSTALL:-0}" = "1" ]; then
		ux_info "Hermes CLI install skipped (HERMES_SKIP_INSTALL=1)"
		return 0
	fi

	# `hermes --version` is the idempotence check the acceptance criteria name.
	if command -v hermes >/dev/null 2>&1; then
		ux_success "hermes already installed: $(_hermes_version)"
		return 0
	fi

	if ! command -v curl >/dev/null 2>&1; then
		ux_warning "curl not on PATH — Hermes CLI install skipped"
		ux_bullet "Install curl, then re-run: ./hermes/setup.sh"
		return 0
	fi

	ux_section "Hermes CLI"
	ux_info "installing from ${HERMES_INSTALL_URL}"

	# run_remote_installer, not `curl | bash`: it downloads first and runs the
	# file with bash -- see lib/install_helpers.sh for why both matter (#1801).
	# This is also the one step that reaches the public internet, so a
	# proxied/offline machine fails here too — say what to retry and move on.
	# --non-interactive: the installer otherwise ends in `hermes setup </dev/tty`,
	# an unseen question under step_run that waits forever (#2340). It appends to
	# the rc files whatever its flags, hence the _keep_rc variant.
	# tee keeps the output visible and lets the failure branch tell a CA problem
	# from a network one (#2664). -i: a tee killed by Ctrl-C would SIGPIPE the
	# rc-file restore halfway.
	local install_log attempt rc tls_failed=0 aki_failed=0
	install_log=$(mktemp) || install_log=/dev/null
	for attempt in 1 2; do
		run_remote_installer_keep_rc "${HERMES_INSTALL_URL}" --non-interactive 2>&1 | tee -i "${install_log}"
		rc=${PIPESTATUS[0]}
		if grep -qE 'UnknownIssuer|CERTIFICATE_VERIFY_FAILED|certificate (problem|verification failed)' "${install_log}"; then
			tls_failed=1
		fi
		if grep -q 'Missing Authority Key Identifier' "${install_log}"; then
			tls_failed=1
			aki_failed=1
		fi
		# One retry covers a transient failure the installer does not retry itself
		# (#2709). A bad CA fails the same way again; 130/143 is the user stopping it.
		if [ "${attempt}" -eq 2 ] || [ "${tls_failed}" -eq 1 ]; then break; fi
		case "${rc}" in 0 | 130 | 143) break ;; esac
		ux_info "Hermes CLI installer exited with ${rc} — retrying once"
	done
	if [ "${rc}" -eq 0 ]; then
		if command -v hermes >/dev/null 2>&1; then
			ux_success "installed: $(_hermes_version)"
		else
			# The installer usually drops the binary in a dir this shell's PATH
			# picked up before the install ran; a new shell resolves it.
			ux_success "installer finished — open a new shell so PATH picks up hermes"
		fi
		# Optional, so not a warning (#2343 F-9). _step_digest (shell-common/lib/setup/entry.sh)
		# greps both lines to show them in summary mode.
		ux_info "Hermes initial setup is not done — run it yourself: hermes setup"
		ux_info "It offers to import Claude Code settings, memory, skills and MCP servers: read before answering"
	elif [ "${aki_failed}" -eq 1 ]; then
		# Not a CA setting: Python 3.13+ rejects the proxy's certificates (#2723).
		ux_warning "Hermes CLI install failed: Python rejects the proxy certificate (Missing Authority Key Identifier)"
		if [ "${HERMES_TLS_BOOTSTRAP:-0}" = "1" ]; then # set by bootstrap_tls.sh: do not send the user back to it
			ux_bullet "bootstrap_tls.sh did not get past it — keep the output above and report it on issue #2723"
		else
			ux_bullet "Install the Python that can work around it: install-py 3.14.11"
			ux_bullet "Then run: ./hermes/bootstrap_tls.sh"
		fi
	elif [ "${tls_failed}" -eq 1 ]; then
		ux_warning "Hermes CLI install failed: TLS certificate not trusted — check the CA settings in shell-common/env/security.local.sh"
		ux_bullet "Set CA_CERT and SSL_CERT_FILE there to the installed .crt, and enable: export UV_SYSTEM_CERTS=1 UV_NATIVE_TLS=1"
		ux_bullet "Retry: ./setup-extras.sh (it applies those settings; ./hermes/setup.sh needs a new shell first)"
	else
		ux_warning "Hermes CLI install failed (network or proxy is the usual cause)"
		ux_bullet "Retry: ./setup-extras.sh"
		ux_bullet "Details: hermes-help install"
	fi
	[ "${install_log}" = /dev/null ] || rm -f -- "${install_log}"

	return 0
}

_hermes_install_cli

# ============================================================================
# Part 3: custom LLM endpoint (soft-fail, optional)
# ============================================================================

# Why `hermes config set` and not the tracked config.yaml: the api_key must
# never land in a git-tracked file (F-2). `hermes config set` writes to
# ~/.hermes/config.yaml, which Part 1 has already guaranteed is a real local
# file rather than a symlink into this repo — so no detach step is needed here.
# And why config.yaml at all rather
# than ~/.hermes/.env — hermes host-gates OPENAI_API_KEY to openai.com /
# openai.azure.com, so a .env key is silently dropped for a custom base_url and
# the request comes back 401. See hermes-help pitfalls.
# Values come from the repo's .enc.env first (#2096); llm_endpoint.local.sh
# stays as the fallback for a PC without the age key or without those keys.
# No per-key merge: if .enc.env has either key, llm_endpoint.local.sh is not read.
# Only the two HERMES_LLM_* keys are exported, and Part 3 runs in a subshell
# so they never reach Parts 4-6.
_hermes_load_enc_endpoint() {
	local plain
	# Hermetic runs (tests) skip the real .enc.env unless one is named explicitly.
	[ -n "${DOTFILES_SKIP_LOCAL_ENV-}" ] && [ -z "${DOTFILES_ENC_ENV-}" ] && return 1
	plain=$(_dotfiles_secret_decrypt) || return 1
	# Inherited values must not pass for .enc.env hits (runs in Part 3's subshell).
	unset HERMES_LLM_BASE_URL HERMES_LLM_API_KEY
	_senv_export_lines "$plain" "HERMES_LLM_BASE_URL HERMES_LLM_API_KEY"
	if [ -z "${HERMES_LLM_BASE_URL:-}" ] && [ -z "${HERMES_LLM_API_KEY:-}" ]; then
		ux_info ".enc.env has no HERMES_LLM_BASE_URL / HERMES_LLM_API_KEY — trying ${HERMES_ENDPOINT_LOCAL##*/}"
		return 1
	fi
	ux_info "LLM endpoint values from .enc.env"
}

_hermes_configure_endpoint() {
	if _hermes_load_enc_endpoint; then
		:
	elif [ -n "${DOTFILES_SKIP_LOCAL_ENV-}" ] || [ ! -f "${HERMES_ENDPOINT_LOCAL}" ]; then
		ux_info "No custom LLM endpoint configured — skipping"
		ux_bullet "To wire one up: add HERMES_LLM_BASE_URL / HERMES_LLM_API_KEY to .enc.env (sops-help secrets)"
		ux_bullet "  or: cp hermes/llm_endpoint.local.example hermes/llm_endpoint.local.sh, fill it in"
		ux_bullet "Then re-run ./hermes/setup.sh"
		return 0
	else
		# shellcheck source=/dev/null
		. "${HERMES_ENDPOINT_LOCAL}" || { ux_warning "Could not source: ${HERMES_ENDPOINT_LOCAL}"; return 0; }

		if [ -z "${HERMES_LLM_BASE_URL:-}" ] && [ -z "${HERMES_LLM_API_KEY:-}" ]; then
			ux_warning "${HERMES_ENDPOINT_LOCAL} sets neither HERMES_LLM_BASE_URL nor HERMES_LLM_API_KEY — skipping"
			return 0
		fi
	fi

	if ! command -v hermes >/dev/null 2>&1; then
		ux_info "hermes not on PATH — endpoint configuration skipped"
		ux_bullet "Install hermes first: hermes-help install"
		return 0
	fi

	ux_section "Custom LLM endpoint"

	if [ -n "${HERMES_LLM_BASE_URL:-}" ]; then
		if hermes config set model.base_url "${HERMES_LLM_BASE_URL}" >/dev/null 2>&1; then
			ux_success "set model.base_url (value not printed)"
		else
			ux_warning "Could not set model.base_url — run manually: hermes config set model.base_url <url>"
		fi
	fi

	# The value is never echoed — only whether the write landed.
	if [ -n "${HERMES_LLM_API_KEY:-}" ]; then
		if hermes config set model.api_key "${HERMES_LLM_API_KEY}" >/dev/null 2>&1; then
			ux_success "set model.api_key (value not printed)"
		else
			ux_warning "Could not set model.api_key — run manually: hermes config set model.api_key <key>"
		fi
	fi

	ux_bullet "Verify: hermes doctor"
	return 0
}

(_hermes_configure_endpoint)

# Named FreeLLMAPI provider, only with a registered key (#2746). It never
# touches model.*, so the HERMES_LLM_* values above keep priority.
bash "${_SCRIPT_DIR}/freellmapi.sh" add || ux_warning "FreeLLMAPI provider not set — see the lines above"

# ============================================================================
# Part 4: agent-browser (soft-fail, optional)
# ============================================================================

# agent-browser is a root-package.json dependency that happens to sit in a
# workspace tree shared with the Electron desktop app. `--workspaces=false`
# installs the root only, which is all the CLI needs (pitfall 2).
#
# The install location is not fixed by this repo — it depends on how the
# upstream installer laid things out on this host. Rather than hardcode a path
# that may not exist, probe a couple of likely ones and otherwise ask the user.
_hermes_find_browser_dir() {
	local candidate
	for candidate in "${HOME}/.hermes" "${HOME}/.local/share/hermes"; do
		if [ -f "${candidate}/package.json" ]; then
			printf '%s' "${candidate}"
			return 0
		fi
	done
	return 1
}

_hermes_install_browser() {
	if [ "${HERMES_SKIP_BROWSER:-0}" = "1" ]; then
		ux_info "agent-browser install skipped (HERMES_SKIP_BROWSER=1)"
		return 0
	fi

	local browser_dir="${HERMES_AGENT_BROWSER_DIR:-}"

	if [ -n "${browser_dir}" ]; then
		if [ ! -f "${browser_dir}/package.json" ]; then
			ux_warning "HERMES_AGENT_BROWSER_DIR has no package.json: ${browser_dir} — skipping"
			return 0
		fi
	else
		browser_dir=$(_hermes_find_browser_dir) || {
			ux_info "agent-browser install location not found — skipping"
			ux_bullet "Point at it explicitly: HERMES_AGENT_BROWSER_DIR=<dir with package.json> ./hermes/setup.sh"
			ux_bullet "Or install by hand — see: hermes-help install"
			return 0
		}
	fi

	if ! command -v npm >/dev/null 2>&1; then
		ux_warning "npm not on PATH — agent-browser install skipped"
		return 0
	fi

	ux_section "agent-browser"

	local npm_flag="--workspaces=false"
	local mode="root only (--workspaces=false)"
	if [ "${HERMES_BROWSER_FULL_INSTALL:-0}" = "1" ]; then
		npm_flag=""
		mode="full (desktop workspace included)"
	fi

	ux_info "installing in ${browser_dir} — ${mode}"
	if (cd "${browser_dir}" && npm install ${npm_flag}); then
		ux_success "agent-browser dependencies installed (${mode})"
		if [ -n "${npm_flag}" ]; then
			ux_bullet "Need the Electron desktop app too? HERMES_BROWSER_FULL_INSTALL=1 ./hermes/setup.sh"
		fi
	else
		ux_warning "npm install failed in ${browser_dir}"
		ux_bullet "Retry: cd ${browser_dir} && npm install ${npm_flag}"
	fi

	return 0
}

_hermes_install_browser

# ============================================================================
# Part 5: root CA import for Chromium's NSS store (soft-fail, optional)
# ============================================================================

# Chromium — which agent-browser drives — reads its own NSS database, not the
# system CA bundle. Behind a TLS-intercepting proxy that makes every navigation
# fail with an SSL error while curl/pip/uv keep working (pitfall 3).
#
# Which CA this PC uses is decided by _setup_ca_cert_path, shared with setup.sh,
# which installs certutil on the same condition (#2709).
DOTFILES_DIR="${DOTFILES_ROOT}" # read by bootstrap.sh
# shellcheck source=shell-common/lib/setup/bootstrap.sh
source "${SHELL_COMMON}/lib/setup/bootstrap.sh"

_hermes_import_ca() {
	local cert_path
	cert_path=$(_setup_ca_cert_path) || {
		# The common case on a normal network: nothing to do, and no sudo
		# prompt (F-4).
		return 0
	}

	ux_section "Chromium NSS root CA"

	if [ ! -f "${cert_path}" ]; then
		ux_warning "CA certificate not found: ${cert_path} — skipping NSS import"
		return 0
	fi

	if ! command -v certutil >/dev/null 2>&1; then
		ux_warning "certutil not found — agent-browser may fail with SSL errors behind a TLS-intercepting proxy"
		ux_bullet "Install it: $(_setup_pkg_cmd libnss3-tools)   (then re-run ./setup-extras.sh)"
		return 0
	fi

	mkdir -p "${HOME}/.pki/nssdb" || { ux_warning "Could not create ~/.pki/nssdb — skipping NSS import"; return 0; }

	# -A on an existing nickname replaces it, so re-running is idempotent.
	if certutil -d "sql:${HOME}/.pki/nssdb" -A -t "C,," -n "corp-root-ca" -i "${cert_path}" >/dev/null 2>&1; then
		# certutil may take only the first certificate of a bundle (#2711).
		if [ "$(grep -c 'BEGIN CERTIFICATE' "${cert_path}")" -gt 1 ]; then
			ux_warning "${cert_path} holds several certificates — 'corp-root-ca' may not be the proxy CA"
			ux_bullet "Point SSL_CERT_FILE in shell-common/env/security.local.sh, or HERMES_CORP_CA_CERT, at the proxy CA alone"
		else
			ux_success "imported ${cert_path} into ~/.pki/nssdb as 'corp-root-ca'"
		fi
		ux_bullet "Verify: certutil -d sql:\$HOME/.pki/nssdb -L"
		ux_bullet "snap Chromium keeps a separate DB — see: hermes-help pitfalls"
	else
		ux_warning "certutil import failed for ${cert_path}"
		ux_bullet "Retry: certutil -d sql:\$HOME/.pki/nssdb -A -t \"C,,\" -n corp-root-ca -i ${cert_path}"
	fi

	return 0
}

_hermes_import_ca

# ============================================================================
# Part 6: relax strict X509 in Hermes' pinned Python (soft-fail, optional)
# ============================================================================

# Python 3.13+ rejects certs without an Authority Key Identifier, which is what
# a TLS-intercepting proxy hands out — Hermes' own downloads (node, npm, ...)
# then die with "Missing Authority Key Identifier" on every invocation.
#
# Target is the stdlib dir of the pinned interpreter under ~/.hermes/tools, not
# a venv: the package-manager worker runs from a per-generation venv that is
# rebuilt on update, and PM strips every PYTHON* env var, so neither
# site-packages nor PYTHONPATH survives. `sitecustomize` is found via the
# stdlib dir. A new pinned Python needs a re-run of this script.
# Only runs when a corporate CA is configured.
_hermes_install_sitecustomize() {
	{ [ -n "${SSL_CERT_FILE:-}" ] || _setup_ca_cert_path >/dev/null; } || return 0

	local lib_dir
	for lib_dir in "${HERMES_CONFIG_DIR}"/tools/python-*/lib/python3.*; do
		[ -d "${lib_dir}" ] || continue
		if cp "${_SCRIPT_DIR}/sitecustomize.py" "${lib_dir}/sitecustomize.py"; then
			ux_success "installed sitecustomize.py (non-strict X509) into ${lib_dir#${HOME}/}"
		else
			ux_warning "Could not install sitecustomize.py into ${lib_dir}"
		fi
	done
	return 0
}

_hermes_install_sitecustomize

ux_info "Details and pitfalls: hermes-help"

# Install failures are warnings, never fatal — pin the status so the parent's
# `set -e` cannot trip over Parts 2-6. See the header comment.
exit 0
