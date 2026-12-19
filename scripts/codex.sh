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

codex features enable tui_extensions_statusline >/dev/null
log_success "Custom status line feature enabled"

# Select the provider the way /statusline → Choose a status line provider does:
# Codex stores the choice as tui.status_line_provider in config.toml. A choice
# that is already there, including Default status line, is left alone.
select_statusline_provider() {
    python3 - "$1" "$2" <<'PY'
import os
import re
import sys
import tempfile

path, server = sys.argv[1:3]
entry = f'status_line_provider = {{ server = "{server}", tool = "statusline" }}\n'

try:
    with open(path, encoding="utf-8") as f:
        lines = f.read().splitlines(keepends=True)
except FileNotFoundError:
    lines = []

body = [line.split("#", 1)[0] for line in lines]
if any(re.search(r"\bstatus_line_provider\b", line) for line in body):
    print("kept")
    sys.exit(0)

tui = next((i for i, line in enumerate(body) if line.strip() == "[tui]"), None)
if tui is None:
    if lines and not lines[-1].endswith("\n"):
        lines[-1] += "\n"
    lines += (["\n"] if lines else []) + ["[tui]\n", entry]
else:
    lines.insert(tui + 1, entry)

directory = os.path.dirname(os.path.abspath(path))
fd, tmp = tempfile.mkstemp(dir=directory, prefix=".config.toml.")
with os.fdopen(fd, "w", encoding="utf-8") as f:
    f.writelines(lines)
if os.path.exists(path):
    os.chmod(tmp, os.stat(path).st_mode & 0o7777)
os.replace(tmp, path)
print("selected")
PY
}

if has_cmd python3; then
    case "$(select_statusline_provider "${CODEX_HOME}/config.toml" "$STATUSLINE_SERVER")" in
        selected) log_success "Selected ${STATUSLINE_SERVER} as the status line provider" ;;
        kept)     log_success "Status line provider already chosen — left unchanged" ;;
    esac
fi

log_success "Codex ready: $(codex --version)"
