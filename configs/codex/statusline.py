"""Codex statusline provider: model · effort · context · rate limits · tokens.

Mirrors configs/claude/statusline.sh:

    gpt-6.2-sol ↑ high fast │ ctx ━━━━ 12% │ 5h ━━━━ 1% 2h0m │ 7d ━━━━ 78% 2d8h │ ↑48.7k ↓3 $0.36

Speaks newline-delimited MCP over stdio. Codex reads the advertised resource
about once a second and passes the thread snapshot in
params._meta["com.openai/codex-statusline-state"].
"""

import json
import sys
import time

URI = "ui://dotstrap-statusline/footer"
TOOL = {
    "name": "statusline",
    "title": "dotstrap statusline",
    "description": "Show model, effort, context, rate limits and tokens in the Codex footer.",
    "inputSchema": {"type": "object", "properties": {}},
    "_meta": {
        "openai/ui": {"entrypoints": [{"type": "statusline", "resourceUri": URI}]}
    },
}

# Catppuccin Mocha
TEXT = "#cdd6f4"
SUB = "#9399b2"  # overlay2 — labels
DIM = "#6c7086"  # overlay0 — secondary info
TRACK = "#45475a"  # surface1 — empty bar / separators
MAUVE = "#cba6f7"
SKY = "#89dceb"
GREEN = "#a6e3a1"
YELLOW = "#f9e2af"
PEACH = "#fab387"
RED = "#f38ba8"

BAR_WIDTH = 4
# Arrow rises with the level; same scale as the Claude statusline.
EFFORT_LEVELS = {
    "none": ("·", SUB),
    "minimal": ("↓", SUB),
    "low": ("↓", SUB),
    "medium": ("→", TEXT),
    "high": ("↑", YELLOW),
    "xhigh": ("⇑", PEACH),
    "ultra": ("⇈", PEACH),
    "max": ("⇈", RED),
}


def text(content, color=None, bold=False):
    props = {}
    if color:
        props["color"] = color
    if bold:
        props["weight"] = "bold"
    node = {"type": "text", "children": [content]}
    if props:
        node["props"] = props
    return node


def row(children, gap=1):
    return {"type": "row", "props": {"gap": gap, "wrap": "nowrap"}, "children": children}


def level_color(pct):
    if pct >= 90:
        return RED
    if pct >= 70:
        return YELLOW
    return GREEN


def bar(pct):
    filled = min(BAR_WIDTH, max(0, (pct * BAR_WIDTH + 50) // 100))
    return row(
        [
            text("━" * filled, level_color(pct)),
            text("━" * (BAR_WIDTH - filled), TRACK),
        ],
        gap=0,
    )


def gauge(label, pct):
    pct = round(pct)
    return [text(label, SUB), bar(pct), text(f"{pct}%", level_color(pct))]


def fmt_num(n):
    if n >= 1_000_000:
        return f"{n / 1_000_000:.1f}M"
    if n >= 1_000:
        return f"{n / 1_000:.1f}k"
    return str(int(n))


def fmt_remaining(resets_at, now):
    s = max(0, int(resets_at - now))
    d, h, m = s // 86400, s % 86400 // 3600, s % 3600 // 60
    if d:
        return f"{d}d{h}h"
    if h:
        return f"{h}h{m}m"
    return f"{m}m"


def fmt_window(minutes):
    if minutes is None:
        return "lim"
    if minutes % 1440 == 0:
        return f"{minutes // 1440}d"
    if minutes % 60 == 0:
        return f"{minutes // 60}h"
    return f"{minutes}m"


def short_model(model):
    name = model.get("display_name") or model.get("id") or "codex"
    return name.lower().replace(" ", "-")


def effort_segment(level):
    if not level:
        return None
    level = level.lower()
    symbol, color = EFFORT_LEVELS.get(level, ("·", SUB))
    return text(f"{symbol} {level}", color)


def pick_rate_limits(account):
    """Prefer the general "codex" bucket; fall back to the first snapshot."""
    snapshots = account.get("rate_limits") or []
    for snap in snapshots:
        if snap.get("limit_id") == "codex":
            return snap
    return snapshots[0] if snapshots else None


def rate_segments(account, now):
    snap = pick_rate_limits(account)
    if not snap:
        return []
    segments = []
    for window in (snap.get("primary_limit"), snap.get("secondary_limit")):
        if not window or window.get("used_percent") is None:
            continue
        parts = gauge(fmt_window(window.get("window_minutes")), window["used_percent"])
        resets_at = window.get("resets_at")
        if resets_at is not None:
            parts.append(text(fmt_remaining(resets_at, now), DIM))
        segments.append(row(parts))
    return segments


def token_segment(usage):
    total = usage.get("total") or {}
    cost = usage.get("cost") or {}
    parts = []
    if total:
        parts += [
            row([text("↑", DIM), text(fmt_num(total.get("total_input_tokens", 0)), SKY)], gap=0),
            row([text("↓", DIM), text(fmt_num(total.get("output_tokens", 0)), SKY)], gap=0),
        ]
    if cost.get("total_cost_usd") is not None:
        parts.append(text(f"${cost['total_cost_usd']:.2f}", DIM))
    elif cost.get("total_credits") is not None:
        parts.append(text(f"{cost['total_credits']:.1f}cr", DIM))
    return row(parts) if parts else None


def render(state):
    """Return the UI tree for this resource read's thread."""
    thread = state.get("thread") or {}
    model = thread.get("model") or {}
    usage = thread.get("usage") or {}
    context = usage.get("context") or {}
    now = time.time()

    head = [text(short_model(model), MAUVE, bold=True)]
    effort = effort_segment(model.get("reasoning_level"))
    if effort:
        head.append(effort)
    tier = model.get("service_tier") or model.get("service_tier_display_name") or ""
    if tier.lower() in ("priority", "fast"):
        head.append(text("fast", SKY))

    segments = [row(head)]
    if context.get("used_percentage") is not None:
        segments.append(row(gauge("ctx", context["used_percentage"])))
    segments += rate_segments(state.get("account") or {}, now)
    tokens = token_segment(usage)
    if tokens:
        segments.append(tokens)

    children = []
    for i, segment in enumerate(segments):
        if i:
            children.append(text("│", TRACK))
        children.append(segment)
    return row(children)


def respond(method, params):
    if method == "initialize":
        return {
            "protocolVersion": "2025-06-18",
            "capabilities": {"tools": {}, "resources": {}},
            "serverInfo": {"name": "dotstrap-statusline", "version": "1.0"},
        }
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": [TOOL]}
    if method == "tools/call":
        if params.get("name") != TOOL["name"]:
            raise ValueError("Unknown tool name")
        return {
            "content": [{"type": "text", "text": f"The statusline resource is {URI}."}]
        }
    if method == "resources/list":
        return {
            "resources": [
                {"name": "footer", "uri": URI, "mimeType": "application/json"}
            ]
        }
    if method == "resources/templates/list":
        return {"resourceTemplates": []}
    if method == "resources/read":
        if params.get("uri") != URI:
            raise ValueError("Unknown resource URI")
        state = params.get("_meta", {}).get("com.openai/codex-statusline-state", {})
        return {
            "contents": [
                {
                    "uri": URI,
                    "mimeType": "application/json",
                    "text": json.dumps(render(state), ensure_ascii=False),
                }
            ]
        }
    raise KeyError(method)


def main():
    for line in sys.stdin.buffer:
        reply = {"jsonrpc": "2.0", "id": None}
        try:
            request = json.loads(line)
            if not isinstance(request, dict) or not isinstance(
                request.get("method"), str
            ):
                reply["error"] = {"code": -32600, "message": "Invalid request"}
            elif "id" not in request:
                continue
            else:
                reply["id"] = request["id"]
                reply["result"] = respond(request["method"], request.get("params") or {})
        except json.JSONDecodeError:
            reply["error"] = {"code": -32700, "message": "Parse error"}
        except KeyError:
            reply["error"] = {"code": -32601, "message": "Method not found"}
        except (TypeError, ValueError, AttributeError):
            reply["error"] = {"code": -32602, "message": "Invalid parameters"}
        print(json.dumps(reply, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    main()
