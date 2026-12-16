#!/usr/bin/env bash
# uninstall.sh — remove what install.sh put into ~/.claude.
#
# Shows the plan by default and changes nothing. Memory is never removed: the data
# directory, the secret store, the config and the state stay, and their paths are printed.
# settings.json is never edited: the entries to take out are printed, and nothing is
# removed while they are still there, since a hook whose script is gone fails at every call.
# A file that differs from this checkout is moved aside, not deleted.
#
# Usage:
#   ./uninstall.sh            # show what would be removed
#   ./uninstall.sh --apply    # remove it
# A plugin install is removed by the harness: claude plugin uninstall memory-3layer@memory-3layer.

set -u

CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"
SRC=$(cd "$(dirname "$0")" && pwd)
TS=$(date +%Y%m%d-%H%M%S)
ASIDE="$CLAUDE_HOME/memory-3layer-removed-$TS"
APPLY=0
case "${1:-}" in
  --apply) APPLY=1 ;;
  '') ;;
  *) echo "usage: uninstall.sh [--apply]" >&2; exit 2 ;;
esac

say() { printf '%s\n' "$*"; }

DATA_HOME="${MEMORY_3LAYER_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/memory-3layer}"
SECRETS="${MEMORY_3LAYER_SECRETS:-${XDG_DATA_HOME:-$HOME/.local/share}/memory-3layer-secrets}"
CONFIG_DIR=$(dirname "${MEMORY_3LAYER_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/memory-3layer/config}")
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/memory-3layer"

say "=== memory-3layer uninstaller ==="
say "Installed in: $CLAUDE_HOME"
[[ $APPLY -eq 1 ]] || say "[PLAN — nothing is changed; run with --apply to remove]"
say ""

# --- What install.sh copies, by the names this checkout has ---
files=()
for f in "$SRC/hooks/"*.sh;    do files+=("hooks/$(basename "$f")"); done
for f in "$SRC/commands/"*.md; do files+=("commands/$(basename "$f")"); done
for f in "$SRC/bin/"*;         do files+=("bin/$(basename "$f")"); done
for f in "$SRC/harness/"*/import-memory; do files+=("harness/${f#"$SRC/harness/"}"); done
files+=("CLAUDE.md")

present=()
for rel in "${files[@]}"; do [[ -f "$CLAUDE_HOME/$rel" ]] && present+=("$rel"); done
link="$HOME/.local/bin/memory-3layer"
has_link=0
[[ -L "$link" && "$(readlink "$link")" == "$CLAUDE_HOME/bin/memory-3layer" ]] && has_link=1

if [[ ${#present[@]} -eq 0 && $has_link -eq 0 ]]; then
  say "Nothing of a manual install is in $CLAUDE_HOME."
  say "A plugin install is removed with: claude plugin uninstall memory-3layer@memory-3layer"
  exit 0
fi

# --- settings.json comes first ---
settings="$CLAUDE_HOME/settings.json"
in_settings=""
[[ -f "$settings" ]] && in_settings=$(grep -nE 'memory-3layer|hooks/(session-start|pre-compact|session-end)\.sh' "$settings" 2>/dev/null)
if [[ -n "$in_settings" ]]; then
  say "settings.json still runs the hooks. Take these entries out of $settings first:"
  while IFS= read -r l; do say "  $l"; done <<< "$in_settings"
  say "Each is one element of a \"hooks\" list; remove the element, and its event when the list is left empty."
  say ""
  if [[ $APPLY -eq 1 ]]; then
    say "STOP: nothing was removed. A hook whose script is gone fails at every call."
    exit 1
  fi
fi

# --- Files ---
say "Files:"
changed=0
for rel in "${present[@]+"${present[@]}"}"; do
  dst="$CLAUDE_HOME/$rel"; src="$SRC/$rel"
  if [[ "$rel" == CLAUDE.md ]] && ! cmp -s "$src" "$dst"; then
    # The entry file of the harness: with other content it is no longer only the protocol.
    say "  = $dst (kept: it differs from the protocol of this checkout; take the protocol out by hand)"
    continue
  fi
  if cmp -s "$src" "$dst"; then
    say "  - $dst"
    [[ $APPLY -eq 0 ]] || rm -f "$dst"
  else
    changed=1
    say "  > $dst (differs from this checkout: moved to $ASIDE/$rel)"
    if [[ $APPLY -eq 1 ]]; then mkdir -p "$(dirname "$ASIDE/$rel")" && mv "$dst" "$ASIDE/$rel"; fi
  fi
done
if [[ $has_link -eq 1 ]]; then
  say "  - $link (link to the client)"
  [[ $APPLY -eq 0 ]] || rm -f "$link"
fi
if [[ $APPLY -eq 1 ]]; then
  for d in "$CLAUDE_HOME/harness/"*/ "$CLAUDE_HOME/harness"; do rmdir "$d" 2>/dev/null; done
fi
baks=$(find "$CLAUDE_HOME/hooks" "$CLAUDE_HOME/commands" "$CLAUDE_HOME/bin" -maxdepth 1 -name '*.bak-*' 2>/dev/null | wc -l | tr -d ' ')
[[ "$baks" == 0 ]] || say "  = $baks backups (*.bak-*) left by earlier installs are kept: remove them by hand."
say ""

# --- What stays ---
say "Kept, because it is yours:"
for d in "$DATA_HOME" "$SECRETS" "$CONFIG_DIR" "$STATE"; do
  [[ -e "$d" ]] && say "  = $d"
done
say "  The first is the memory itself and the second the secret values. Delete them by hand"
say "  only when no storage and no other machine is to have them either."
say ""
if [[ $APPLY -eq 1 ]]; then
  say "=== Removed ==="
  [[ $changed -eq 0 ]] || say "Files that differed are in $ASIDE."
else
  say "=== Plan only. Run ./uninstall.sh --apply to remove. ==="
fi
