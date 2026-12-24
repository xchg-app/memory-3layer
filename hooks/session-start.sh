#!/usr/bin/env bash
# SessionStart hook: refresh the search index in the background, then tell the
# agent what to read. All logic is in bin/memory-3layer, shared by every harness.
BIN="$(cd "$(dirname "${BASH_SOURCE[0]}")/../bin" && pwd)/memory-3layer"

# A hook runs without the shell's PATH additions, and qmd needs node.
for p in "$HOME/.npm-global/bin" /usr/local/bin /opt/homebrew/bin; do
  [[ -d "$p" ]] && PATH="$p:$PATH"
done
export PATH

# The hook's JSON has to reach `context`, and git or ssh below would swallow stdin.
input=""
# Read with the shell, with a limit: macOS has no `timeout`, and a harness may leave stdin open.
[[ -t 0 ]] || IFS= read -r -t 1 -d '' input || true
exec </dev/null

( bash "$BIN" refresh --debounce >/dev/null 2>&1 & )
# Which sessions left nothing in memory: read for the next start, this one uses the last result.
( bash "$BIN" sessions scan >/dev/null 2>&1 & )
# Latest data first, but the context does not wait for it longer than this: on a slow
# network the sync outran the hook's time limit, the harness ended the hook, and the
# session got no context at all. Past the limit the sync goes on in the background.
bash "$BIN" sync --pull --quiet >/dev/null 2>&1 &
pull=$!; n=0
while kill -0 "$pull" 2>/dev/null && (( n < ${MEMORY_3LAYER_START_WAIT:-15} * 5 )); do sleep 0.2; n=$((n + 1)); done
( bash "$BIN" sync --quiet >/dev/null 2>&1 & )
# A harness that limits each hook's context passes --part project here and runs
# `memory-3layer context --part task` and `--part identity` as hooks of their own.
exec bash "$BIN" context "$@" <<< "$input"
