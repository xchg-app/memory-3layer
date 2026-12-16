#!/usr/bin/env bash
# PreCompact hook. The agent gets no turn before a compaction, and this hook's output goes
# to the summarizer. So the client logs the compaction to the session's task and prints
# what the summary must keep. All logic is in bin/memory-3layer, shared by every harness.
BIN="$(cd "$(dirname "${BASH_SOURCE[0]}")/../bin" && pwd)/memory-3layer"
input=""; [[ -t 0 ]] || IFS= read -r -d '' -t 1 input || true
exec </dev/null
bash "$BIN" precompact <<< "$input"
( bash "$BIN" sync --quiet >/dev/null 2>&1 & )
exit 0
