#!/usr/bin/env bash
# codex.sh - Install/update Codex CLI
set -euo pipefail

DOTSTRAP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "${DOTSTRAP_DIR}/lib/common.sh"

ensure_local_bin
export PATH="${HOME}/.local/bin:${PATH}"

INSTALL_URL="https://chatgpt.com/codex/install.sh"

tmp="$(mktemp -d)"
cleanup() {
    rm -rf "$tmp"
}
trap cleanup EXIT

installer="${tmp}/codex-install.sh"

log_info "Downloading Codex installer..."
if has_cmd curl; then
    curl -fsSL "$INSTALL_URL" -o "$installer"
elif has_cmd wget; then
    wget -q -O "$installer" "$INSTALL_URL"
else
    log_error "curl or wget is required to install Codex"
    exit 1
fi

log_info "Installing/updating Codex CLI..."
CODEX_NON_INTERACTIVE=true \
CODEX_INSTALL_DIR="${HOME}/.local/bin" \
    sh "$installer"

if ! has_cmd codex; then
    log_warn "Codex installer completed, but codex is not on PATH"
    exit 0
fi

# ─── Deploy statusline provider ─────────────────────────────────────────────

CODEX_HOME="${CODEX_HOME:-${HOME}/.codex}"
STATUSLINE_SRC="${DOTSTRAP_DIR}/configs/codex/statusline.py"
STATUSLINE_DST="${CODEX_HOME}/statusline.py"
STATUSLINE_SERVER="dotstrap-statusline"

mkdir -p "${CODEX_HOME}"

if [[ -f "$STATUSLINE_DST" ]] && diff -q "$STATUSLINE_SRC" "$STATUSLINE_DST" &>/dev/null; then
    log_success "statusline.py already up to date"
else
    install -m 644 "$STATUSLINE_SRC" "$STATUSLINE_DST"
    log_success "Deployed statusline.py"
fi

if ! has_cmd python3; then
    log_warn "python3 not found — skipping Codex statusline registration"
elif codex mcp get "$STATUSLINE_SERVER" &>/dev/null; then
    log_success "MCP server ${STATUSLINE_SERVER} already registered"
else
    codex mcp add "$STATUSLINE_SERVER" -- python3 -u "$STATUSLINE_DST"
    log_success "Registered MCP server ${STATUSLINE_SERVER}"
fi

# The provider is picked once in the TUI (/statusline → Choose a status line
# provider); Codex stores it as tui.status_line_provider in config.toml.
codex features enable tui_extensions_statusline >/dev/null
log_success "Custom status line feature enabled"

log_success "Codex ready: $(codex --version)"
