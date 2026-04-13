#!/bin/bash
# claude-launcher.sh
#
# A wrapper for the Claude Code CLI that makes it work reliably when invoked
# by GUI tools (Obsidian / Claudian, VS Code, Cursor, Zed, etc.) on macOS,
# especially for users in regions that require a local proxy to reach
# api.anthropic.com (e.g. mainland China).
#
# What it fixes:
#   1. macOS GUI apps are launched by launchd and do NOT source ~/.zshrc, so
#      they never inherit HTTPS_PROXY. Node.js-based tools like the Claude
#      Code CLI therefore bypass your local proxy and try to reach Anthropic
#      directly, which fails with:
#          Error: authentication_failed
#          API Error: 403 {"error":{"type":"forbidden",
#                          "message":"Request not allowed"}}
#   2. Node.js does NOT read the macOS System Settings → Network → Proxies
#      configuration. Only the HTTP_PROXY / HTTPS_PROXY env vars work.
#   3. GUI apps are spawned with a minimal PATH that rarely contains
#      /opt/homebrew/bin, so `claude` cannot find its own `node` runtime.
#   4. Any stale ANTHROPIC_API_KEY in the calling shell would override OAuth
#      account-mode login and may itself be invalid.
#
# Usage:
#   1. Put this file at ~/.claude/bin/claude-launcher.sh
#   2. Edit PROXY_URL below to match your local proxy
#   3. chmod +x ~/.claude/bin/claude-launcher.sh
#   4. In your GUI tool's settings, set "Claude CLI path" to the full path
#      of this script (e.g. /Users/YOUR_NAME/.claude/bin/claude-launcher.sh)
#   5. Restart the GUI tool / plugin
#
# See README for troubleshooting.

# ---------- configuration ----------

# Your local proxy. Common defaults:
#   Clash / Mihomo:     http://127.0.0.1:7890
#   ShadowsocksX-NG:    http://127.0.0.1:1087
#   Surge / V2RayX:     http://127.0.0.1:6152
# Override at call time with: PROXY_URL=... claude-launcher.sh
PROXY_URL="${PROXY_URL:-http://127.0.0.1:7890}"

# Path to the real Claude Code CLI. Default assumes Homebrew on Apple Silicon.
# Intel Mac Homebrew would be /usr/local/bin/claude
CLAUDE_BIN="${CLAUDE_BIN:-/opt/homebrew/bin/claude}"

# PATH prefix so the GUI-spawned subprocess can find node, brew, etc.
EXTRA_PATH="${EXTRA_PATH:-/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin}"

# Call log for troubleshooting. Set to /dev/null to disable.
# Only logs timestamps and args - no env vars, no secrets.
LOG="${CLAUDE_LAUNCHER_LOG:-$HOME/.claude/claude-launcher.log}"

# ---------- execution ----------

# Scrub Anthropic auth env vars so claude CLI falls back to OAuth (account mode).
# If you intentionally want to use an API key, comment these out.
unset ANTHROPIC_API_KEY
unset ANTHROPIC_AUTH_TOKEN
unset ANTHROPIC_BASE_URL
unset ANTHROPIC_MODEL
unset ANTHROPIC_SMALL_FAST_MODEL

# Inject proxy so Node.js HTTPS requests go through the local proxy.
export HTTP_PROXY="$PROXY_URL"
export HTTPS_PROXY="$PROXY_URL"
export NO_PROXY="127.0.0.1,localhost,*.local"

# Ensure tools installed via Homebrew / npm are reachable.
export PATH="$EXTRA_PATH:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

# Log (optional, no secrets).
if [ "$LOG" != "/dev/null" ]; then
  mkdir -p "$(dirname "$LOG")" 2>/dev/null
  {
    echo "=== $(date '+%F %T') pid=$$ ==="
    echo "proxy=$PROXY_URL"
    echo "args: $*"
  } >> "$LOG" 2>&1
fi

# Hand off to the real Claude Code CLI.
exec "$CLAUDE_BIN" "$@"
