#!/usr/bin/env bash
# Every hook of the Kimi Code package. The events and the JSON are Claude Code's, with two differences:
# - a plugin's hook runs in the plugin's directory, and the project's comes in the JSON as cwd;
# - only SessionStart and UserPromptSubmit give text to the agent. What the other harnesses say
#   after a tool call or after a compaction is said here with the user's next message.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/bin/memory-3layer"
input=""; [[ -t 0 ]] || IFS= read -r -d '' -t 1 input || true
exec </dev/null
# cwd and session_id stand before the prompt and the tool's input, so the first match is Kimi's own.
[[ "$input" =~ \"session_id\":\"([A-Za-z0-9_-]+)\" ]] && sid=${BASH_REMATCH[1]} || sid=""
[[ "$input" =~ \"cwd\":\"([^\"]+)\" ]] || exit 0
cd "${BASH_REMATCH[1]//\\\\/\\}" 2>/dev/null || exit 0
compacted="${XDG_STATE_HOME:-$HOME/.local/state}/memory-3layer/compacted/${sid:-none}"

case "${1:-}" in
  start) rm -f "$compacted"; bash "$ROOT/scripts/session-start.sh" <<< "$input" ;;
  prompt)
    [[ -n "$sid" ]] || exit 0
    if [[ -f "$compacted" ]]; then
      rm -f "$compacted"
      bash "$BIN" context <<< "{\"hook_event_name\":\"SessionStart\",\"session_id\":\"$sid\",\"source\":\"compact\"}"
    else
      bash "$BIN" sync tick 60 <<< "{\"hook_event_name\":\"PostToolUse\",\"session_id\":\"$sid\"}"
    fi ;;
  guard) bash "$BIN" guard <<< "$input" ;;
  tool) bash "$BIN" sync tick 60 ;;
  stop) bash "$BIN" sync tick <<< "$input" ;;
  precompact) bash "$ROOT/scripts/pre-compact.sh" <<< "$input" ;;
  compacted) [[ -z "$sid" ]] || { mkdir -p "${compacted%/*}"; : > "$compacted"; find "${compacted%/*}" -type f -mtime +30 -delete 2>/dev/null; } ;;
  end) bash "$ROOT/scripts/session-end.sh" <<< "$input" ;;
esac
