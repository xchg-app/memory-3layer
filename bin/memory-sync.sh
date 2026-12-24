#!/usr/bin/env bash
# memory-sync.sh — sync the data directory with the storages the user configured.
# Design: docs/sync.md. Run through `memory-3layer sync`.
#
# The data directory stays one plain tree. Each storage is a private git repository
# cloned under the state directory, and those clones are only transport.

set -u

bash4() {
  # A bash 4 or newer: macOS ships 3.2, and a hook's PATH may not reach Homebrew's.
  local b
  for b in /opt/homebrew/bin/bash /usr/local/bin/bash; do
    [[ -x "$b" ]] && "$b" -c '(( BASH_VERSINFO[0] >= 4 ))' 2>/dev/null && { printf '%s' "$b"; return 0; }
  done
  return 1
}

if (( BASH_VERSINFO[0] < 4 )); then
  if b=$(bash4); then exec "$b" "${BASH_SOURCE[0]}" "$@"; fi
  echo "memory-3layer: sync needs bash 4 or newer, this is $BASH_VERSION. On macOS: brew install bash" >&2
  exit 1
fi

SELF_DIR=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
# git prints a path with non-ASCII bytes quoted and escaped unless told not to, and every
# list of files here is read as plain paths.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.quotePath GIT_CONFIG_VALUE_0=false
# shellcheck source=bin/memory-lib.sh
source "$SELF_DIR/memory-lib.sh"
DATA="${MEMORY_3LAYER_HOME:?}"
# The directory itself, not a link to it: find does not enter a link it is given, and every
# change would stay here while sync reports success.
[[ -d "$DATA" ]] && DATA=$(cd "$DATA" && pwd -P)
STATE="${MEMORY_3LAYER_STATE:?}"
CONFIG_DIR="${MEMORY_3LAYER_CONFIG_DIR:?}"
LOCAL_CONF="$CONFIG_DIR/storage.conf"
ROUTING_CONF="$DATA/routing.conf"
# Whose memory this is: on disk every file lies under its author's @<name>.
ME="${MEMORY_3LAYER_ME:?}"
STORES="$STATE/storages"
# Files of projects without code: one git repository per space.
FILES_DIR="${MEMORY_3LAYER_FILES:-$HOME/xchg/files}"
PLACES_HERE="$CONFIG_DIR/projects.conf"
PLACES_HUB="$DATA/identity/@$ME/projects.conf"
# A file over this size is not committed there: git hostings refuse it, and history keeps it.
FILES_BYTES=${MEMORY_3LAYER_FILES_BYTES:-50000000}
SECRETS="${MEMORY_3LAYER_SECRETS:-${XDG_DATA_HOME:-$HOME/.local/share}/memory-3layer-secrets}"
HOST=$(hostname -s 2>/dev/null || echo unknown)

MODE=full
ALLOW_DELETES=""
# The project whose memory may go to a shared hub for the first time in this run.
PUBLISH=""
# More deletions than this in one sync are held back as a likely accident.
MAX_DELETES=${MEMORY_3LAYER_MAX_DELETES:-10}
# A storage may refuse large files (a hub takes 1 MB a file). After a refused push, files
# over this size stay on this machine and the rest is sent; 0 turns that off.
FILE_BYTES=${MEMORY_3LAYER_FILE_BYTES:-1000000}
# How long a sync run by hand waits for another one to finish.
LOCK_WAIT=${MEMORY_3LAYER_LOCK_WAIT:-30}
QUIET=0
NET_TIMEOUT=30
# With no changes of its own, a tick still syncs this often, to bring in other machines' work.
TICK_SECONDS=${MEMORY_3LAYER_TICK_SECONDS:-300}

declare -A RULE=()
declare -A ACCESS=()
# WRITE[<key>]: a project's `write` lines, "<address> <level>...", one a line; set and empty
# when it writes nowhere. A project that has it is not looked up in RULE.
declare -A WRITE=()
# READ[<key>]: hubs other members' memory of a project is read from, besides those it is
# written to; "none" for nobody's.
declare -A READ=()
declare -A LEARNED=()
# For the storage being synced: files laid out here at its last sync, what may go to a
# shared hub by project, and how many files wait for that word, by project and level.
declare -A SEEN=()
declare -A APPROVED=()
declare -A HELD=()
declare -A LOCAL_RULES=()
NET_WHY=""
NET_REMOTE=""
declare -A SKIPPED=()
declare -A LARGE=()
ARRIVED=()
FIRST_ARRIVED=""
# This member's login when the storage being synced is a memory hub (docs/hub.md), else empty.
HUB_LOGIN=""
HUB_SHARED=0
CONTRACT=1

say() { [[ $QUIET -eq 1 ]] || printf '%s\n' "$*"; }

# --- configuration ------------------------------------------------------------

read_conf() {
  # key = value, [project <key>], # comment. The first file read wins on the same rule.
  local file=$1 line section="" storage="" k v
  [[ -f "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line=${line%$'\r'}
    line=$(printf '%s' "$line" | sed -E 's/(^|[[:space:]])#.*$//; s/^[[:space:]]+//; s/[[:space:]]+$//')
    [[ -n "$line" ]] || continue
    if [[ "$line" =~ ^\[project[[:space:]]+([^]]+)\]$ ]]; then
      section=${BASH_REMATCH[1]}; storage=""
      # A key that can't be one would be a rule no project ever matches.
      if ! good_key "$section"; then
        printf 'memory-3layer: bad project key in %s, its rules are ignored: %s\n' "$file" "$line" >&2; section="?"
      fi
      continue
    fi
    if [[ "$line" =~ ^\[storage[[:space:]]+([^]]+)\]$ ]]; then
      # Access is per machine: key paths differ, and routing.conf travels.
      section=""; storage=""
      if [[ "$file" == "$LOCAL_CONF" ]]; then
        storage=${BASH_REMATCH[1]}
      else
        printf 'memory-3layer: [storage] is read only from %s, ignored in %s\n' "$LOCAL_CONF" "$file" >&2
        section="?"
      fi
      continue
    fi
    if [[ "$line" == \[* ]]; then
      printf 'memory-3layer: unknown section in %s: %s\n' "$file" "$line" >&2; section="?"; continue
    fi
    [[ "$line" == *=* ]] || { printf 'memory-3layer: bad line in %s, ignored\n' "$file" >&2; continue; }
    k=${line%%=*}; v=${line#*=}
    k=$(printf '%s' "$k" | tr -d '[:space:]'); v=$(printf '%s' "$v" | sed -E 's/^[[:space:]]+//')
    [[ "$section" == "?" ]] && continue
    if [[ -n "$storage" ]]; then
      case "$k" in
        ssh_key|ssh_agent) ACCESS[$storage|$k]=${v/#\~/$HOME} ;;
        username|login) ACCESS[$storage|$k]=$v ;;
        password)
          if [[ "$v" == secret://* ]]; then
            ACCESS[$storage|$k]=${v#secret://}
          else
            ACCESS[$storage|bad]=1
            printf 'memory-3layer: password must be secret://<name>, in [storage] of %s\n' "$file" >&2
          fi ;;
        *) printf 'memory-3layer: unknown key in [storage] of %s: %s\n' "$file" "$k" >&2 ;;
      esac
      continue
    fi
    if [[ "$k" == read ]]; then
      if [[ -n "$section" ]]; then READ[$section]="${READ[$section]:-}$v"$'\n'
      else printf 'memory-3layer: read belongs in a [project] section, ignored in %s\n' "$file" >&2; fi
      continue
    fi
    if [[ "$k" == write ]]; then add_write "$file" "$section" "$v"; continue; fi
    case "$k" in
      default|project|session|archive) ;;
      identity) [[ -z "$section" ]] || { printf 'memory-3layer: identity is global only, ignored in [project %s]\n' "$section" >&2; continue; } ;;
      *) printf 'memory-3layer: unknown key in %s: %s\n' "$file" "$k" >&2; continue ;;
    esac
    [[ -n "${RULE[$section|$k]:-}" ]] || RULE[$section|$k]=$v
  done < "$file"
}

add_write() {
  # add_write <file> <key> <address [level...]>: one more hub for a project's memory. A
  # project the local file has rules for takes none from routing.conf.
  local file=$1 key=$2 addr l levels=""
  local -a w
  read -ra w <<< "$3"
  addr=${w[0]:-}
  if [[ -z "$key" ]]; then
    printf 'memory-3layer: write belongs in a [project] section, ignored in %s\n' "$file" >&2; return 0
  fi
  if [[ "$file" != "$LOCAL_CONF" && -n "${LOCAL_RULES[$key]:-}" ]]; then return 0; fi
  WRITE[$key]=${WRITE[$key]:-}
  [[ -n "$addr" && "$addr" != none ]] || return 0
  for l in "${w[@]:1}"; do
    case "$l" in
      core|tasks|archive|files|all) levels+=" $l" ;;
      # Left out, not guessed: a wrong word must never send more than was asked for.
      *) printf 'memory-3layer: unknown level in %s, ignored: %s (core, tasks, archive, files, all)\n' "$file" "$l" >&2 ;;
    esac
  done
  [[ ${#w[@]} -gt 1 ]] || levels=" core"
  [[ -z "$levels" ]] || WRITE[$key]+="$addr$levels"$'\n'
  return 0
}

good_key() {
  # The same test the client applies to a project key.
  [[ "$1" =~ ^[A-Za-z0-9._/-]+$ && "$1" != _unassigned* && "$1" != /* && "$1" != */ ]] || return 1
  case "/$1/" in */../*|*/./*|*//*) return 1 ;; esac
}

load_conf() {
  local id
  RULE=(); ACCESS=(); WRITE=(); READ=(); LOCAL_RULES=()
  read_conf "$LOCAL_CONF"
  for id in "${!RULE[@]}" "${!WRITE[@]}"; do id=${id%|*}; [[ -z "$id" ]] || LOCAL_RULES[$id]=1; done
  read_conf "$ROUTING_CONF"
}

first_rule() {
  local id
  for id in "$@"; do
    if [[ -n "${RULE[$id]:-}" ]]; then printf '%s' "${RULE[$id]}"; return 0; fi
  done
  printf none
}

route() {
  # route <key> <layer>: the most specific rule wins, and a project beats a layer.
  # An archive follows the L2 storage unless it has its own rule.
  local key=$1 layer=$2
  case "$layer" in
    identity) first_rule '|identity' '|default' ;;
    meta) first_rule '|default' ;;
    archive) first_rule "$key|archive" "$key|session" "$key|default" '|archive' '|session' '|default' ;;
    *) first_rule "$key|$layer" "$key|default" "|$layer" '|default' ;;
  esac
}

# Routing, a storage's list of files and a conflict work with the path of a file without
# its author, since all of them are about this user's own memory. at() says where it is
# on disk, own_path() is the way back.

at() {
  # at <path without the author>: sets AT to the file on disk.
  local k
  case "$1" in
    identity/*) AT="$DATA/identity/@$ME/${1#identity/}" ;;
    projects/*) k=$(path_key "$1"); AT="$DATA/projects/$k/@$ME/${1#projects/"$k"/}" ;;
    *) AT="$DATA/$1" ;;
  esac
}

own_path() {
  # own_path <path in the data dir>: sets OWN to it without the author, or to nothing for
  # the memory of someone else and for a file that has no author.
  local rest
  OWN=""
  case "$1" in
    identity/@"$ME"/*) OWN="identity/${1#identity/@"$ME"/}" ;;
    identity/*) ;;
    projects/*/@*/*)
      rest=${1#*/@}
      [[ "${rest%%/*}" == "$ME" ]] && OWN="${1%%/@*}/${rest#*/}" ;;
    projects/*) ;;
    *) OWN=$1 ;;
  esac
  return 0
}

route_path() {
  # route_path <path without the author>
  local p=$1 name key layer
  case "$p" in
    identity/*) route - identity; return ;;
    routing.conf|aliases.tsv) route - meta; return ;;
    projects/*) ;;
    *) printf none; return ;;
  esac
  p=${p#projects/}; name=${p##*/}
  case "$p" in
    */_tasks/archive/*) route "${p%%/_tasks/*}" archive; return ;;
    */_tasks/*) route "${p%%/_tasks/*}" session; return ;;
    */_files/*) route "${p%%/_files/*}" session; return ;;
    */_secrets/*) key=${p%%/_secrets/*} ;;
    */imported/*) key=${p%%/imported/*} ;;
    */superseded/*) key=${p%%/superseded/*} ;;
    *) key=${p%/*} ;;
  esac
  case "$name" in
    CORE.md) layer=session ;;
    SESSION.*|CORE.*) layer=archive ;;
    *) layer=project ;;
  esac
  route "$key" "$layer"
}

level_of() {
  # level_of <path without the author>: sets LEVEL to the level of `write` that sends the
  # file. CORE.log goes with the archive: its diffs hold what CORE.md no longer says.
  case "$1" in
    */_tasks/archive/*) LEVEL=archive ;;
    */_tasks/*) LEVEL=tasks ;;
    */_files/*) LEVEL=files ;;
    */_secrets/*|*/imported/*|*/superseded/*) LEVEL=all ;;
    */CORE.md) LEVEL=core ;;
    */CORE.*|*/SESSION.*) LEVEL=archive ;;
    *) LEVEL=all ;;
  esac
}

writes() {
  # writes <key> <address> [level]: a `write` line of the project sends that level there,
  # or anything at all when no level is given.
  local a levels
  while read -r a levels; do
    [[ "$a" == "$2" ]] || continue
    [[ -n "${3:-}" ]] || return 0
    case " $levels " in *" $3 "*|*" all "*) return 0 ;; esac
  done <<< "${WRITE[$1]:-}"
  return 1
}

goes_to() {
  # goes_to <path without the author> <address>: the file is kept in that storage.
  local k
  # The other version of a disputed file belongs to this machine only: anywhere else it
  # would open the same dispute again.
  [[ "$1" != */superseded/conflict-* ]] || return 1
  if [[ ${#WRITE[@]} -gt 0 && "$1" == projects/*/* ]]; then
    k=$(path_key "$1")
    if [[ -n "${WRITE[$k]+x}" ]]; then level_of "$1"; writes "$k" "$2" "$LEVEL"; return; fi
  fi
  [[ "$(route_path "$1")" == "$2" ]]
}

key_stores() {
  # key_stores <key> [level]: every storage that keeps the project's memory, or that level
  # of it, one a line.
  local a levels
  if [[ -n "${WRITE[$1]+x}" ]]; then
    while read -r a levels; do
      [[ -n "$a" ]] && writes "$1" "$a" "${2:-}" && printf '%s\n' "$a"
    done <<< "${WRITE[$1]}" | awk '!seen[$0]++'
  else
    a=$(route "$1" session); [[ "$a" == none ]] || printf '%s\n' "$a"
  fi
  return 0
}

read_hubs() {
  # read_hubs <key>: the hubs other members' memory of the project comes from, one a line:
  # those it is written to, and its `read` lines.
  [[ "${READ[$1]:-}" != none$'\n' ]] || return 0
  { key_stores "$1"; printf '%s' "${READ[$1]:-}"; } | awk '$0 != "none" && !seen[$0]++'
}

only_read() {
  # only_read <address>: a `read` line names it and nothing of this machine goes there.
  local v found=1
  for v in "${RULE[@]}"; do [[ "$v" != "$1" ]] || return 1; done
  for v in "${WRITE[@]}"; do ! grep -qF -- "$1 " <<< "$v" || return 1; done
  for v in "${READ[@]}"; do ! grep -qxF -- "$1" <<< "$v" || found=0; done
  return $found
}

path_key() {
  # The project key of a path under projects/, as route_path reads it.
  local p=${1#projects/}
  case "$p" in
    */_tasks/*) printf '%s' "${p%%/_tasks/*}" ;;
    */_files/*) printf '%s' "${p%%/_files/*}" ;;
    */_secrets/*) printf '%s' "${p%%/_secrets/*}" ;;
    */imported/*) printf '%s' "${p%%/imported/*}" ;;
    */superseded/*) printf '%s' "${p%%/superseded/*}" ;;
    *) printf '%s' "${p%/*}" ;;
  esac
}

declare -A ALIAS=()
ALIAS_READ=""

current_key() {
  # current_key <key>: the key it was moved to with rekey, or itself.
  local key=$1 old new i
  if [[ -z "$ALIAS_READ" ]]; then
    ALIAS_READ=1
    if [[ -f "$DATA/aliases.tsv" ]]; then
      while IFS=$'\t' read -r old new; do [[ -n "$old" && -n "$new" ]] && ALIAS[$old]=$new; done < "$DATA/aliases.tsv"
    fi
  fi
  for i in 1 2 3 4 5; do
    [[ -n "${ALIAS[$key]:-}" ]] || break
    key=${ALIAS[$key]}
  done
  printf '%s' "$key"
}

stray() {
  # stray <path in the data dir> <address>: true when this machine keeps that file in
  # another storage, or in none. A project is judged by the key it has now: after a rekey
  # the storage still names it by the old one, and a rule left on the old key would make
  # the copy there look current. Sets STRAY_KEY, STRAY_OLD and STRAY_ROUTE.
  local p=$1 k
  STRAY_KEY=""; STRAY_OLD=""; STRAY_ROUTE=$(route_path "$p")
  if [[ "$p" == projects/*/* ]]; then
    k=$(path_key "$p"); STRAY_KEY=$(current_key "$k")
    if [[ "$STRAY_KEY" != "$k" ]]; then
      STRAY_OLD=$k; STRAY_ROUTE=$(route_path "projects/$STRAY_KEY/${p#projects/"$k"/}")
    fi
  fi
  k=${STRAY_KEY:-}
  if [[ -n "$k" && -n "${WRITE[$k]+x}" ]]; then
    STRAY_ROUTE=$(key_stores "$k" | paste -sd' ' -); STRAY_ROUTE=${STRAY_ROUTE:-none}
    ! writes "$k" "$2"; return
  fi
  [[ "$STRAY_ROUTE" != "$2" ]]
}

memory_keys() {
  # Keys of the projects that have memory on this machine.
  [[ -d "$DATA/projects" ]] || return 0
  find "$DATA/projects" -type f \( -name CORE.md -o -path '*/_tasks/*.md' \) ! -path '*/superseded/*' \
    | grep -F "/@$ME/" | sed -e "s#^$DATA/projects/##" -e 's#/@.*##' | grep -v '^_unassigned' | sort -u
}

unrouted() {
  # unrouted <key>: its memory goes to no storage, and nobody said so for this project:
  # the "none" comes from the general rules, as it does for every new project when the
  # default is none. A [project] section that says none is a decision and is left alone.
  [[ -z "${WRITE[$1]+x}" && "$(route "$1" session)" == none && -z "${RULE[$1|default]:-}${RULE[$1|session]:-}${RULE[$1|project]:-}${RULE[$1|archive]:-}" ]]
}

partial() {
  # partial <key>: it is written somewhere, and nowhere whole.
  [[ -n "${WRITE[$1]:-}" && -z "$(key_stores "$1" all)" ]]
}

# --- memory hubs --------------------------------------------------------------
# In a hub a member's files sit under @<login>, on disk under @<name>: the same person can
# have another login in every hub.

hub_local() {
  # hub_local <path in the data dir>: what a hub's layout does not name and so stays on
  # the machine: routing, losing copies of a conflict, what was imported from a harness,
  # and a SESSION.md left by version 7, which a hub refuses. Its archives are sent.
  [[ -n "$HUB_LOGIN" ]] || return 1
  case "$1" in
    routing.conf|projects/*/superseded/*|projects/*/imported/*|identity/*superseded/*) return 0 ;;
    projects/*/_tasks/*) return 1 ;;
    projects/*/SESSION.md) return 0 ;;
  esac
  return 1
}

lose() {
  # lose <file> <path in the data dir> <whose version it is>: keeps the losing version of
  # a conflict next to the file, on this machine only.
  at "$(loser_path "$2" "$3")"; put "$1" "$AT"
}

disputed() {
  # disputed <file on disk>: another version of it waits under superseded/conflict-*. Until
  # the agent has merged the two and deleted that copy, the file goes to no storage and
  # none replaces it. An encrypted secret can't be merged: there the newer one wins.
  local d
  [[ "$1" != *.gpg ]] || return 1
  for d in "${1%/*}"/superseded/conflict-*/; do
    [[ -f "$d${1##*/}" ]] && return 0
  done
  return 1
}

dispute() {
  # dispute <their version> <path without the author> <whose it is>: keeps it next to the
  # file and tells the session that works on the project.
  local f d
  at "$2"; f=$AT
  for d in "${f%/*}"/superseded/conflict-*/; do
    [[ -f "$d${f##*/}" ]] && cmp -s "$1" "$d${f##*/}" && return 0
  done
  lose "$1" "$2" "$3"
  notice "$2" "SYNC CONFLICT: $f was changed on another machine in the same place. Their version: $AT. Merge the two into $f now, then delete that copy; until then the file is not synced."
  printf '%s: changed on two machines in the same place, not synced until merged: %s\n' "$ADDR" "$f" >&2
}

notice() {
  # notice <path without the author> <text>: said once to a session on that project, after
  # its next tool call.
  [[ "$1" == projects/*/* ]] || return 0
  mkdir -p "$STATE/notices"
  printf '%s\n' "$2" >> "$STATE/notices/$(path_key "$1" | cksum | cut -d' ' -f1)"
}

is_archive() { [[ "$1" == */CORE.archive.*.md || "$1" == */SESSION.archive*.md ]]; }

pusher() {
  # The machine that made the last commit on the remote, as a directory name.
  local h
  h=$(git -C "$CLONE" log -1 --format=%s "origin/$BRANCH" 2>/dev/null | sed -nE 's/^sync ([A-Za-z0-9._-]+).*/\1/p')
  printf '%s' "${h:-remote}"
}

load_approved() {
  # What may go to this shared hub: "<key><TAB><levels>" a line. A project that is there
  # already was approved before this list existed, or on another machine.
  local k levels l
  APPROVED=()
  [[ $HUB_SHARED -eq 1 ]] || return 0
  if [[ -f "$CLONE.published" ]]; then
    while IFS=$'\t' read -r k levels; do APPROVED[$k]="${APPROVED[$k]:-} $levels"; done < "$CLONE.published"
  fi
  remote_ref || return 0
  while IFS= read -r k; do
    [[ -n "$k" && -z "${APPROVED[$k]:-}" ]] || continue
    levels=all
    if [[ -n "${WRITE[$k]+x}" ]]; then
      levels=$(git -C "$CLONE" ls-tree -r --name-only "origin/$BRANCH" -- "projects/$k/@$HUB_LOGIN/" | while IFS= read -r l; do
        level_of "$l"; printf '%s\n' "$LEVEL"; done | sort -u | paste -sd' ' -)
    fi
    approve "$k" "$levels"
  done < <(git -C "$CLONE" ls-tree -r --name-only "origin/$BRANCH" | sed -nE "s#^projects/(.*)/@$HUB_LOGIN/.*#\1#p; s#^(identity)/@$HUB_LOGIN/.*#\1#p" | sort -u)
  return 0
}

approve() {
  APPROVED[$1]="${APPROVED[$1]:-} $2"
  printf '%s\t%s\n' "$1" "$2" >> "$CLONE.published"
}

held() {
  # held <path without the author>: it would be the first of its level that this project
  # gives a shared hub. What entered a hub stays in its history, so the user says so first.
  local k levels
  [[ $HUB_SHARED -eq 1 ]] || return 1
  if [[ "$1" == projects/*/* ]]; then k=$(path_key "$1"); level_of "$1"; else k=identity; LEVEL=all; fi
  case " ${APPROVED[$k]:-} " in *" $LEVEL "*|*" all "*) return 1 ;; esac
  if [[ -n "$PUBLISH" && "$PUBLISH" == "$k" ]]; then
    levels=$(while read -r a l; do [[ "$a" != "$ADDR" ]] || printf '%s\n' "$l"; done <<< "${WRITE[$k]:-}" | paste -sd' ' -)
    approve "$k" "${levels:-all}"
    return 1
  fi
  HELD[$k$'\t'$LEVEL]=$(( ${HELD[$k$'\t'$LEVEL]:-0} + 1 ))
}

to_clone() {
  # to_clone <path in the data dir>: where it is in the clone.
  local p=$1 k
  [[ -n "$HUB_LOGIN" ]] || { printf '%s' "$p"; return; }
  case "$p" in
    identity/*) printf 'identity/@%s/%s' "$HUB_LOGIN" "${p#identity/}" ;;
    projects/*) k=$(path_key "$p"); printf 'projects/%s/@%s/%s' "$k" "$HUB_LOGIN" "${p#projects/"$k"/}" ;;
    *) printf '%s' "$p" ;;
  esac
}

from_clone() {
  # from_clone <path in the clone>: where it is in the data dir. Nothing for what is not
  # this member's memory: another member's namespace, the hub's own files, and what an
  # earlier client sent that stays on the machine now.
  local p; p=$(clone_path "$1")
  hub_local "$p" || printf '%s' "$p"
}

clone_path() {
  local c=$1 rest key tail
  [[ -n "$HUB_LOGIN" ]] || { printf '%s' "$c"; return; }
  case "$c" in
    aliases.tsv) printf '%s' "$c" ;;
    identity/@"$HUB_LOGIN"/*) printf 'identity/%s' "${c#identity/@"$HUB_LOGIN"/}" ;;
    projects/*/@*)
      # A key has no segment starting with @, so it ends before the first one.
      rest=${c#projects/}; key=${rest%%/@*}; tail=${rest#"$key"/@}
      [[ "${tail%%/*}" == "$HUB_LOGIN" && "$tail" == */* ]] && printf 'projects/%s/%s' "$key" "${tail#*/}" ;;
  esac
  return 0
}

readme_header() {
  # readme_header <key>: a value from the header of the hub's README, read from stdin.
  awk -v k="$1" 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
    index($0, k ": ") == 1 { print substr($0, length(k) + 3); exit }'
}

hub_mode() {
  # Sets HUB_LOGIN for the current storage. Fails with a reason when it is a hub this
  # machine can't write to.
  local has
  HUB_LOGIN=""; HUB_SHARED=0
  if git -C "$CLONE" rev-parse -q --verify "origin/$BRANCH" >/dev/null 2>&1; then
    has=$(git -C "$CLONE" show "origin/$BRANCH:README.md" 2>/dev/null | readme_header contract)
  else
    has=$({ readme_header contract < "$CLONE/README.md"; } 2>/dev/null)
  fi
  [[ -n "$has" ]] || return 0
  if [[ "$has" != "$CONTRACT" ]]; then
    NET_WHY="the hub is on contract $has, this client knows $CONTRACT"; return 1
  fi
  HUB_LOGIN=${ACCESS[$ADDR|login]:-}
  if [[ ! "$HUB_LOGIN" =~ ^[a-z0-9][a-z0-9._-]*$ ]]; then
    HUB_LOGIN=""; NET_WHY="this is a memory hub: set login = <your login> under [storage $ADDR] in $LOCAL_CONF"; return 1
  fi
  return 0
}

learn_routes() {
  # Routing is not kept in a hub. A project this member has in a hub, and no rule for on
  # this machine, lives in that hub: the rule is written to the local file. A project
  # that already has a rule is left alone, and `sync status` shows it as kept elsewhere.
  # Several hubs can hold one project, so each one found in the same run adds its line. A
  # hub with other members gets only the levels it has: more would publish the journals.
  local d key levels l
  [[ -n "$HUB_LOGIN" && "$ADDR" != "$(first_rule '|default')" ]] || return 0
  while IFS= read -r d; do
    key=${d#projects/}; key=${key%%/@*}
    [[ -n "$key" ]] || continue
    if [[ -z "${LEARNED[$key]:-}" ]]; then
      [[ -z "${RULE[$key|default]:-}${RULE[$key|session]:-}${WRITE[$key]+x}" ]] || continue
    elif writes "$key" "$ADDR"; then continue
    fi
    # Not a project moved to another key: what the hub has under the old one is a leftover.
    good_key "$key" && [[ "$(current_key "$key")" == "$key" ]] || continue
    levels=all
    if [[ $HUB_SHARED -eq 1 ]]; then
      levels=$(git -C "$CLONE" ls-files "projects/$key/@$HUB_LOGIN/*" | while IFS= read -r l; do
        level_of "$(clone_path "$l")"; [[ "$LEVEL" == all ]] || printf '%s\n' "$LEVEL"; done | sort -u | paste -sd' ' -)
      levels=${levels:-core}
    fi
    mkdir -p "$CONFIG_DIR"
    printf '\n[project %s]\nwrite = %s %s\n' "$key" "$ADDR" "$levels" >> "$LOCAL_CONF"
    WRITE[$key]="${WRITE[$key]:-}$ADDR $levels"$'\n'; LEARNED[$key]=1
    say "$key: found in the hub $ADDR, kept there from now on: $levels (rule added to $LOCAL_CONF)"
  done < <(git -C "$CLONE" ls-files "projects/*/@$HUB_LOGIN/*" | sed -E "s#/@$HUB_LOGIN/.*#/@#" | sort -u)
  return 0
}

contact_row() {
  # A member is in the hub's contact book. Others in it mean the hub is shared.
  local c="$CLONE/contacts.md"
  [[ -n "$HUB_LOGIN" ]] || return 0
  [[ -f "$c" ]] || printf '# Contacts\n\n| login | name | aliases | contact |\n|---|---|---|---|\n' > "$c"
  grep -qF "| $HUB_LOGIN |" "$c" || printf '| %s | %s |  |  |\n' "$HUB_LOGIN" "$HUB_LOGIN" >> "$c"
  book_has_others "$c" && HUB_SHARED=1
  return 0
}

book_has_others() {
  # book_has_others <contacts.md>: a row below the table's header with another login.
  awk -F'|' -v me=" $HUB_LOGIN " '/^\|-/ { body = 1; next } body && $2 ~ /^ [a-z0-9]/ && $2 != me { n++ } END { exit !n }' "$1" 2>/dev/null
}

has_password() { [[ "$1" =~ ://[^/@:]+:[^/@]+@ ]]; }

all_stores() {
  # The default storage first: it can carry the routing for the others.
  local id v default
  default=$(first_rule '|default')
  [[ "$default" != none ]] && printf '%s\n' "$default"
  {
    for id in "${!READ[@]}"; do
      while read -r v; do [[ -z "$v" || "$v" == none || "$v" == "$default" ]] || printf '%s\n' "$v"; done <<< "${READ[$id]}"
    done
    for id in "${!WRITE[@]}"; do
      while read -r v _; do [[ -z "$v" || "$v" == "$default" ]] || printf '%s\n' "$v"; done <<< "${WRITE[$id]}"
    done
    for id in "${!RULE[@]}"; do
      v=${RULE[$id]}
      [[ "$v" == none || "$v" == "$default" ]] || printf '%s\n' "$v"
    done
    # A connected hub is synced even before a rule sends anything there: its projects
    # are how this machine learns what it holds.
    for id in "${!ACCESS[@]}"; do
      [[ "$id" == *"|login" && "${id%|login}" != "$default" ]] && printf '%s\n' "${id%|login}"
    done
  } | sort -u
}

# --- helpers ------------------------------------------------------------------

store_id() { printf '%s' "$1" | cksum | cut -d' ' -f1; }

to_epoch() {
  # ISO-8601 to seconds, or nothing. BSD date has no -d. It doesn't read an offset either,
  # so the marker is taken as UTC there, and that is what the protocol writes.
  local iso=$1 plain
  date -d "$iso" +%s 2>/dev/null && return 0
  plain=${iso%Z}; plain=${plain%%.*}; plain=${plain%%+*}
  date -j -u -f '%Y-%m-%dT%H:%M:%S' "$plain" +%s 2>/dev/null
}

stamp_of() {
  # Seconds from the last_updated marker of a file, or nothing.
  local s
  s=$(grep -oE 'last_updated:[[:space:]]*[0-9T:.Z+-]+' "$1" 2>/dev/null | head -n1 | sed 's/last_updated:[[:space:]]*//')
  [[ -n "$s" ]] && to_epoch "$s"
}

theirs_is_newer() {
  # theirs_is_newer <ours file> <theirs file> <ours fallback> <theirs fallback>
  local a b
  a=$(stamp_of "$1"); b=$(stamp_of "$2")
  [[ -n "$a" ]] || a=$3
  [[ -n "$b" ]] || b=$4
  [[ "${b:-0}" -gt "${a:-0}" ]]
}

loser_path() {
  # Where the losing version of a conflict goes, next to the file.
  local p=$1 host=$2 dir=.
  [[ "$p" == */* ]] && dir=${p%/*}
  printf '%s/superseded/conflict-%s/%s' "$dir" "$host" "${p##*/}"
}

mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }

put() {
  # put <source> <destination>
  # Through a temp file, so a session reading the destination never sees half of it.
  mkdir -p "${2%/*}" && cp -p "$1" "$2.$$.tmp" && mv -f "$2.$$.tmp" "$2"
}

routed_files() {
  # Paths in the data dir that go to this storage. Aliases are written per storage.
  local addr=$1 p
  [[ -d "$DATA" ]] || return 0
  while IFS= read -r p; do
    own_path "${p#"$DATA"/}"; p=$OWN
    case "$p" in ''|*.template.md|*.tmp|aliases.tsv|.*) continue ;; esac
    hub_local "$p" && continue
    goes_to "$p" "$addr" && printf '%s\n' "$p"
  done < <(find "$DATA" -type f | sort)
  return 0
}

# --- secrets ------------------------------------------------------------------
# A storage the user gave a password for (`secret sync on <address>`) also keeps the
# secrets routed to it, each as a gpg-encrypted file: identity/_secrets/<name>.gpg for
# the user's own, projects/<key>/_secrets/<name>.gpg for a project's. The encrypted
# copy lies in the data directory and travels like any other file. A copy and its
# secret carry the same mtime, and the newer of the two is the one that changed.

seal_pass() {
  local f; f="$SECRETS/.sync/$(store_id "$1")"
  [[ -f "$f" ]] && printf '%s' "$f"
}

seal_gpg() {
  # seal_gpg <password file> <gpg arguments>. Its own home keeps the user's gpg out of it.
  local pw=$1; shift
  ( umask 077; mkdir -p "$SECRETS/.sync/gnupg" )
  gpg --homedir "$SECRETS/.sync/gnupg" --batch --yes --quiet --no-tty --pinentry-mode loopback \
    --no-symkey-cache --passphrase-file "$pw" "$@" 2>/dev/null
}

secret_of() {
  # secret_of <path of an encrypted copy in the data dir>: the secret's file in the store.
  local p=$1 n
  n=${p##*/}; n=${n%.gpg}
  case "$p" in
    identity/_secrets/*) printf '%s/%s' "$SECRETS" "$n" ;;
    *) p=${p#projects/}; printf '%s/.projects/%s/%s' "$SECRETS" "${p%%/_secrets/*}" "$n" ;;
  esac
}

sealed_files() {
  # Encrypted copies in the data dir that this storage holds.
  local addr=$1 p
  while IFS= read -r p; do
    own_path "${p#"$DATA"/}"; p=$OWN
    [[ "${p%/*}" == */_secrets ]] && goes_to "$p" "$addr" && printf '%s\n' "$p"
  done < <(find "$DATA/identity" "$DATA/projects" -type f -path '*/_secrets/*.gpg' 2>/dev/null | sort)
  return 0
}

secret_files() {
  # Secrets on this machine that go to this storage, as the paths of their copies.
  local addr=$1 f p
  {
    for f in "$SECRETS"/*; do
      [[ -f "$f" && "$f" != *.tmp ]] && printf 'identity/_secrets/%s.gpg\n' "${f##*/}"
    done
    [[ -d "$SECRETS/.projects" ]] && find "$SECRETS/.projects" -type f ! -name '*.tmp' | sort | while IFS= read -r f; do
      f=${f#"$SECRETS"/.projects/}; printf 'projects/%s/_secrets/%s.gpg\n' "${f%/*}" "${f##*/}"
    done
  } | while IFS= read -r p; do
    goes_to "$p" "$addr" && printf '%s\n' "$p"
  done
  return 0
}

secrets_out() {
  # Encrypts what changed here since its copy was made. Nothing is done with a password
  # that does not open the copies already there: two passwords in one storage would
  # leave each machine with secrets it can't read.
  local addr=$1 pw p t f
  SEAL_BAD=0
  pw=$(seal_pass "$addr") || return 0
  command -v gpg >/dev/null 2>&1 || return 0
  if [[ ! -f "$pw.ok" ]]; then
    t=$(sealed_files "$addr" | head -n1)
    at "$t"
    if [[ -n "$t" ]] && ! seal_gpg "$pw" --decrypt "$AT" >/dev/null; then SEAL_BAD=1; return 0; fi
    : > "$pw.ok"
  fi
  while IFS= read -r p; do
    at "$p"; t=$AT; f=$(secret_of "$p")
    if [[ -f "$t" ]]; then
      [[ "$f" -nt "$t" ]] || continue
    elif grep -qxF "$p" "$pw.have" 2>/dev/null && [[ ! "$f" -nt "$pw.have" ]]; then
      # Its copy was here at the last sync and is gone: secrets_in removes the secret.
      continue
    fi
    mkdir -p "${t%/*}"
    if seal_gpg "$pw" --symmetric --cipher-algo AES256 --s2k-mode 3 --s2k-digest-algo SHA512 \
         --s2k-count 65011712 --armor --output "$t.tmp" "$f"; then
      mv -f "$t.tmp" "$t" && touch -r "$f" "$t"
    else
      rm -f "$t.tmp"
    fi
  done < <(secret_files "$addr")
  return 0
}

secrets_in() {
  # Decrypts the copies that arrived or changed, and removes a secret whose copy another
  # machine deleted.
  local addr=$1 pw p t f waiting=0
  pw=$(seal_pass "$addr") || pw=""
  if [[ -n "$pw" ]] && ! command -v gpg >/dev/null 2>&1; then
    printf '%s: gpg is not installed, secrets are not synced\n' "$addr" >&2; return 0
  fi
  while IFS= read -r p; do
    [[ -n "$pw" ]] || { waiting=$((waiting + 1)); continue; }
    [[ $SEAL_BAD -eq 0 ]] || break
    at "$p"; t=$AT; f=$(secret_of "$p")
    [[ -f "$f" && ! "$t" -nt "$f" ]] && continue
    if ( umask 077; mkdir -p "${f%/*}" && seal_gpg "$pw" --decrypt --output "$f.tmp" "$t" ); then
      mv -f "$f.tmp" "$f" && touch -r "$t" "$f"; : > "$pw.ok"
    else
      rm -f "$f.tmp"; SEAL_BAD=1
    fi
  done < <(sealed_files "$addr")
  if [[ -z "$pw" ]]; then
    [[ $waiting -eq 0 ]] || say "$addr: $waiting encrypted secrets are kept there. To use them on this machine: memory-3layer secret sync on $addr"
    return 0
  fi
  if [[ $SEAL_BAD -eq 1 ]]; then
    printf '%s: the password given for secrets does not open the ones kept there, secrets are not synced. Give the one used on the other machine: memory-3layer secret sync on %s\n' "$addr" "$addr" >&2
    return 0
  fi
  while IFS= read -r p; do
    [[ -n "$p" ]] && at "$p" && [[ ! -f "$AT" ]] || continue
    f=$(secret_of "$p")
    [[ -f "$f" && ! "$f" -nt "$pw.have" ]] || continue
    rm -f "$f"; f=${p##*/}; say "$addr: secret ${f%.gpg} was deleted on another machine, removed here"
  done < <(cat "$pw.have" 2>/dev/null)
  sealed_files "$addr" > "$pw.have.tmp" && mv -f "$pw.have.tmp" "$pw.have"
  return 0
}

# --- one storage --------------------------------------------------------------

g() { git -C "$CLONE" -c user.name=memory-3layer -c "user.email=memory-3layer@$HOST" -c core.hooksPath=/dev/null -c commit.gpgsign=false "$@"; }

access_problem() {
  # What is wrong with this storage's access settings, before going to the network.
  local a=$1 v
  [[ -z "${ACCESS[$a|bad]:-}" ]] || { printf 'password in storage.conf is not a secret:// reference'; return; }
  v=${ACCESS[$a|ssh_key]:-}
  [[ -z "$v" || -f "$v" ]] || { printf 'ssh key file is missing'; return; }
  v=${ACCESS[$a|ssh_agent]:-}
  [[ -z "$v" || -S "$v" ]] || { printf 'ssh agent socket is not running'; return; }
  v=${ACCESS[$a|password]:-}
  if [[ -n "$v" ]] && ! bash "$SELF_DIR/memory-secrets.sh" has "$v" >/dev/null 2>&1; then
    printf 'secret %s is missing on this machine' "$v"
  fi
}

classify() {
  # classify <exit code> <stderr>. Only this label is shown, never git's own text.
  local e; e=$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')
  [[ "$1" == 124 || "$1" == 142 ]] && { printf 'unreachable'; return; }
  case "$e" in
    *"remote rejected"*|*"hook declined"*) printf 'refused' ;;
    *"host key verification failed"*) printf 'host key not trusted' ;;
    *"permission denied"*|*"authentication failed"*|*"could not read username"*|*"could not read password"*|*"not allowed"*|*"access denied"*|*"not authorized"*|*" 401"*|*" 403"*) printf 'access denied' ;;
    *"could not resolve"*|*"timed out"*|*"connection refused"*|*"network is unreachable"*|*"no route to host"*|*"connection reset"*|*"closed by remote host"*) printf 'unreachable' ;;
    *"repository not found"*|*"does not exist"*|*"does not appear to be a git repository"*|*"not found"*) printf 'not found' ;;
    *) printf 'failed' ;;
  esac
}

time_limit() {
  # A command prefix that limits a run to $1 seconds: macOS has no timeout, but has perl.
  # perl's alarm ends with 142, which classify also reads as a timeout.
  if command -v timeout >/dev/null; then LIMIT=(timeout "$1")
  elif command -v gtimeout >/dev/null; then LIMIT=(gtimeout "$1")
  elif command -v perl >/dev/null; then LIMIT=(perl -e 'alarm shift; exec @ARGV' "$1")
  else LIMIT=(env)
  fi
}

net_git() {
  # git against the current storage, with its access settings and never a prompt.
  # The password reaches git through the environment, so it is not in any argument.
  local rc=0 err ssh key agent user pass
  local -a envs=(GIT_TERMINAL_PROMPT=0) opts=() wrap=() LIMIT=()
  time_limit "$NET_TIMEOUT"
  NET_WHY=$(access_problem "$ADDR")
  [[ -z "$NET_WHY" ]] || return 1
  ssh="${GIT_SSH_COMMAND:-ssh} -o BatchMode=yes -o ConnectTimeout=$NET_TIMEOUT"
  key=${ACCESS[$ADDR|ssh_key]:-}; agent=${ACCESS[$ADDR|ssh_agent]:-}
  user=${ACCESS[$ADDR|username]:-}; pass=${ACCESS[$ADDR|password]:-}
  [[ -z "$key" ]] || ssh+=" -i $(printf '%q' "$key") -o IdentitiesOnly=yes -o IdentityAgent=none"
  [[ -z "$agent" ]] || envs+=("SSH_AUTH_SOCK=$agent")
  [[ -z "$user" ]] || opts+=(-c "credential.username=$user")
  if [[ -n "$pass" ]]; then
    envs+=("MEMORY_3LAYER_GIT_USER=${user:-git}")
    wrap=(bash "$SELF_DIR/memory-secrets.sh" run "MEMORY_3LAYER_GIT_PASS=$pass" --)
    opts+=(-c credential.helper= -c 'credential.helper=!f() { test "$1" = get && printf "username=%s\npassword=%s\n" "$MEMORY_3LAYER_GIT_USER" "$MEMORY_3LAYER_GIT_PASS"; }; f')
  fi
  err=$(env "${envs[@]}" GIT_SSH_COMMAND="$ssh" "${wrap[@]}" "${LIMIT[@]}" git "${opts[@]}" "$@" 2>&1 >/dev/null) || rc=$?
  [[ $rc -eq 0 ]] && return 0
  NET_WHY=$(classify "$rc" "$err")
  # What the server itself said. git's own text is never shown: it can hold an address.
  NET_REMOTE=$(printf '%s\n' "$err" | sed -nE 's/^remote:[[:space:]]*//p' | sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g; s/[[:space:]]+$//; /^$/d')
  return "$rc"
}

remote_ref() {
  git -C "$CLONE" rev-parse -q --verify "origin/$BRANCH" >/dev/null 2>&1
}

copy_out() {
  # Data dir -> clone. On the first sync the two have no common history, so a file
  # that differs follows the conflict rule instead of silently replacing the remote.
  local addr=$1 first=$2 p f c rc
  while IFS= read -r p; do
    # A path that belongs to one machine stays out of a shared hub.
    [[ $HUB_SHARED -eq 1 && "$p" == projects/local/* ]] && continue
    [[ -n "${LARGE[$p]:-}" ]] && { SKIPPED[$p]=1; continue; }
    at "$p"; f=$AT; c="$CLONE/$(to_clone "$p")"
    [[ -f "$c" ]] && cmp -s "$f" "$c" && continue
    disputed "$f" && continue
    [[ -f "$c" ]] || ! held "$p" || continue
    # What lies in _files is the user's own and can be of any size: it is held back before
    # it gets into a commit, not after the server has refused one.
    if [[ "$p" == projects/*/_files/* && $FILE_BYTES -gt 0 && $(wc -c < "$f") -gt $FILE_BYTES ]]; then
      SKIPPED[$p]=1; LARGE[$p]=1; printf '%s\n' "$(to_clone "$p")" >> "$CLONE.large"
      printf '%s: too large for a storage, stays on this machine: %s\n' "$ADDR" "$f" >&2
      continue
    fi
    rc=0; bash "$SELF_DIR/memory-secrets.sh" scan "$f" >/dev/null || rc=$?
    if [[ $rc -ne 0 ]]; then
      SKIPPED[$p]=1
      if [[ $rc -eq 1 ]]; then printf 'SECRET, stays local: %s\n' "$f"; else printf 'not checked for secrets, stays local: %s\n' "$f"; fi
      continue
    fi
    # The clone has it and this machine never laid it out from there: the first sync, or a
    # rule added later. There is no common version to compare the two with.
    if [[ -f "$c" && ( "$first" == 1 || ( -f "$CLONE.seen" && -z "${SEEN[$p]:-}" ) ) ]]; then
      if is_journal "$p"; then
        merge_journals "$f" "$c" > "$c.merged" && mv "$c.merged" "$c"; continue
      elif [[ "$p" != *.gpg && "$p" != routing.conf ]]; then
        dispute "$c" "$p" "$(pusher)"; continue
      fi
      if theirs_is_newer "$f" "$c" "$(mtime "$f")" "$(mtime "$c")"; then
        lose "$f" "$p" "$HOST"
        continue
      fi
      lose "$c" "$p" remote
    fi
    put "$f" "$c"
  done < <(routed_files "$addr")
  # What an earlier client sent to the hub and the layout does not name.
  if [[ -n "$HUB_LOGIN" ]]; then
    while IFS= read -r c; do
      hub_local "$(clone_path "$c")" && rm -f "$CLONE/$c"
    done < <(git -C "$CLONE" ls-files "projects/*/@$HUB_LOGIN/*")
  fi
  return 0
}

drop_stale_journals() {
  # An active journal whose every record is already in the project's archive is a copy
  # from before the close, brought back by a machine that had it, and the task shows as
  # active again. It goes; remove_deleted then takes it out of the storage. A journal
  # with records after the close is new work and stays.
  # Record ids are unique, so any archived journal of the project will do.
  local addr=$1 p f k ids re='s/^## ([0-9-]+T[0-9:]+Z-[0-9a-f]+) [a-z]+ s:[^ ]+( [a-z]+:[^ ]+)*$/\1/p'
  local -a arch
  while IFS= read -r p; do
    [[ "$p" == projects/*/_tasks/*.md && "$p" != */_tasks/*/* ]] || continue
    k=${p%%/_tasks/*}
    at "$p"; f=$AT; arch=("${f%/*}"/archive/*/*.md)
    [[ -e "${arch[0]}" ]] || continue
    ids=$(sed -nE "$re" "$f")
    [[ -n "$ids" ]] || continue
    grep -vxqF -f <(sed -nE "$re" "${arch[@]}") <<< "$ids" && continue
    rm -f "$f"
    p=${p##*/}; say "${k#projects/}: task ${p%.md} is closed, dropped a stale copy of its journal"
  done < <(routed_files "$addr")
  return 0
}

remove_deleted() {
  # A file this machine had in its data dir at the last sync, and that is gone now,
  # was deleted on purpose. Only files from this machine's own list count: the base
  # commit may hold files this machine never laid out (another client wrote the base,
  # the route arrived later), and their absence is not a deletion.
  # Many deletions at once look like an accident, not a decision: they are not
  # applied, and copy_in brings the files back, unless the user asked with --allow-deletes.
  local addr=$1 p c rest counted=0
  local -a gone=()
  [[ -f "$CLONE.seen" ]] || return 0
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    at "$p"; [[ -e "$AT" ]] && continue
    disputed "$AT" && continue
    c=$(to_clone "$p")
    [[ -e "$CLONE/$c" ]] || continue
    goes_to "$p" "$addr" || continue
    gone+=("$c")
    # A closed task moved into the archive is not a loss.
    if [[ "$p" == projects/*/_tasks/* && "$p" != */_tasks/archive/* ]]; then
      rest=${p#*/_tasks/}
      compgen -G "${AT%"$rest"}archive/*/$rest" >/dev/null && continue
    fi
    counted=$((counted+1))
  done < "$CLONE.seen"
  if [[ $counted -gt $MAX_DELETES && -z "$ALLOW_DELETES" ]]; then
    printf '%s: %d files are gone from this machine; not deleting them from the storage, they are restored. If the deletion is intended, delete them again and run: memory-3layer sync --allow-deletes\n' "$ADDR" "$counted" >&2
    return 0
  fi
  for p in "${gone[@]}"; do rm -f "$CLONE/$p"; done
  return 0
}

write_seen() {
  # What this storage has in the data dir now: the only files a later sync may delete.
  # The name stays with the directories that carry it, whatever the settings say later.
  [[ ! -d "$DATA" || -s "$DATA/.me" ]] || printf '%s\n' "$ME" > "$DATA/.me"
  routed_files "$1" > "$CLONE.seen.tmp" && mv -f "$CLONE.seen.tmp" "$CLONE.seen"
}

write_elsewhere() {
  # Projects this storage holds that this machine routes elsewhere, one line each:
  # key, this storage, the local route, and the old key when the storage has the project
  # under one. On a new machine it is usually a missing [project] rule in storage.conf,
  # after a rekey a rule left on the old key, and the session on that project is told.
  local addr=$1 p
  local -A done_=()
  while IFS= read -r p; do
    p=$(from_clone "$p")
    [[ "$p" == projects/*/* ]] || continue
    stray "$p" "$addr" || continue
    [[ -z "${done_[$STRAY_KEY]:-}" ]] || continue
    done_[$STRAY_KEY]=1
    printf '%s\t%s\t%s\t%s\n' "$STRAY_KEY" "$addr" "$STRAY_ROUTE" "$STRAY_OLD"
  done < <(git -C "$CLONE" ls-files) > "$CLONE.elsewhere"
}

write_aliases() {
  # An alias names a project, so it goes only to that project's own storage.
  local addr=$1 old new
  [[ -f "$DATA/aliases.tsv" ]] || return 0
  # A hub's root holds only what its contract names; resolve_conflicts joins the lines there.
  [[ -n "$HUB_LOGIN" || -f "$CLONE/.gitattributes" ]] || printf 'aliases.tsv merge=union\n' > "$CLONE/.gitattributes"
  while IFS=$'\t' read -r old new; do
    [[ -n "$new" ]] || continue
    [[ $HUB_SHARED -eq 0 || -n "${APPROVED[$new]:-}" ]] || continue
    if if [[ -n "${WRITE[$new]+x}" ]]; then writes "$new" "$addr"; else [[ "$(route "$new" project)" == "$addr" ]]; fi; then
      grep -qxFe "$old"$'\t'"$new" "$CLONE/aliases.tsv" 2>/dev/null || printf '%s\t%s\n' "$old" "$new" >> "$CLONE/aliases.tsv"
    fi
  done < "$DATA/aliases.tsv"
  return 0
}

commit_local() {
  g add -A
  g diff --cached --quiet && return 0
  g commit -q -m "sync $HOST"
}

load_large() {
  # Files held back by hold_large, while they are still over the limit.
  local c p keep=""
  LARGE=()
  [[ -s "$CLONE.large" ]] || { rm -f "$CLONE.large"; return 0; }
  while IFS= read -r c; do
    p=$(from_clone "$c")
    at "$p"
    [[ -n "$p" && -f "$AT" && $FILE_BYTES -gt 0 && $(wc -c < "$AT") -gt $FILE_BYTES ]] || continue
    LARGE[$p]=1; keep+="$c"$'\n'
  done < <(sort -u "$CLONE.large")
  printf '%s' "$keep" > "$CLONE.large"
}

hold_large() {
  # After a refused push: files over the limit among what was not sent stay on this
  # machine, and the commits not sent are made again without them, since a server checks
  # every file of a push and not only the last state. Their paths are kept in
  # $CLONE.large, so the next syncs leave them out, and the session is told.
  # A file that was over the limit only in between, deleted or made smaller since, is
  # still in the commits not sent: they are made again for it too.
  local c n=0
  (( FILE_BYTES > 0 )) && remote_ref || return 1
  while IFS= read -r c; do
    [[ -f "$CLONE/$c" && $(wc -c < "$CLONE/$c") -gt $FILE_BYTES ]] || continue
    printf '%s\n' "$c" >> "$CLONE.large"; n=$((n + 1))
    printf '%s: too large for this storage, stays on this machine: %s\n' "$ADDR" "$c" >&2
  done < <(g diff --name-only --no-renames --diff-filter=AM "origin/$BRANCH" HEAD)
  (( n > 0 )) || n=$(g rev-list --objects "origin/$BRANCH..HEAD" | g cat-file --batch-check='%(objecttype) %(objectsize) %(rest)' |
    awk -v max="$FILE_BYTES" '$1 == "blob" && $2 > max { n++ } END { print n + 0 }')
  (( n > 0 )) || return 1
  g reset -q --soft "origin/$BRANCH"
  if [[ -s "$CLONE.large" ]]; then
    while IFS= read -r c; do
      g rm -q --cached --ignore-unmatch -- "$c"; rm -f "$CLONE/$c"
      g checkout -q "origin/$BRANCH" -- "$c" 2>/dev/null
    done < "$CLONE.large"
  fi
  commit_local
}

resolve_conflicts() {
  # Different parts of a file were merged by git already. For the rest the storage keeps
  # what it has, this machine keeps its own, and the agent merges the two.
  local p d from ours theirs tmp
  tmp=$(mktemp -d)
  from=$(pusher)
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    ours="$tmp/ours"; theirs="$tmp/theirs"
    g show ":2:$p" > "$ours" 2>/dev/null || : > "$ours"
    g show ":3:$p" > "$theirs" 2>/dev/null || : > "$theirs"
    if ! g cat-file -e ":3:$p" 2>/dev/null; then
      cp "$ours" "$CLONE/$p"
    elif ! g cat-file -e ":2:$p" 2>/dev/null; then
      mkdir -p "$(dirname "$CLONE/$p")"; cp "$theirs" "$CLONE/$p"
    elif is_journal "$p"; then
      merge_journals "$ours" "$theirs" > "$CLONE/$p"
    elif [[ "$p" == aliases.tsv || "$p" == contacts.md ]]; then
      # Lists that members only add lines to.
      awk '!seen[$0]++' "$ours" "$theirs" > "$CLONE/$p"
    elif is_archive "$p"; then
      # Only appended to in practice: both sides' parts are kept.
      g show ":1:$p" > "$tmp/base" 2>/dev/null || : > "$tmp/base"
      git merge-file -p --union "$ours" "$tmp/base" "$theirs" > "$CLONE/$p"
    elif [[ "$p" != *.gpg ]] && d=$(from_clone "$p") && [[ "$d" == identity/* || "$d" == projects/* ]]; then
      dispute "$theirs" "$d" "$from"
      cp "$theirs" "$CLONE/$p"
    elif theirs_is_newer "$ours" "$theirs" "$(g log -1 --format=%ct HEAD -- "$p")" "$(g log -1 --format=%ct "origin/$BRANCH" -- "$p")"; then
      d=$(from_clone "$p"); [[ -z "$d" ]] || lose "$ours" "$d" "$HOST"
      cp "$theirs" "$CLONE/$p"
    else
      d=$(from_clone "$p"); [[ -z "$d" ]] || lose "$theirs" "$d" "$from"
      cp "$ours" "$CLONE/$p"
    fi
  done < <(g diff --name-only --diff-filter=U)
  rm -rf "$tmp"
  g add -A
  g commit -q --no-edit -m "sync $HOST: merge"
}

merge_remote() {
  remote_ref || return 0
  if ! git -C "$CLONE" rev-parse -q --verify HEAD >/dev/null 2>&1; then
    g reset -q --hard "origin/$BRANCH"
    return 0
  fi
  g merge -q --no-edit "origin/$BRANCH" >/dev/null 2>&1 || resolve_conflicts
}

keep_local_write() {
  # keep_local_write <path> <its path in the clone> <commit before the merge>. Sessions keep
  # writing while a sync runs. Succeeds if the data dir has a write made after copy_out and
  # it has been kept; it reaches the storage at the next sync.
  local p=$1 c=$2 pre=$3 f before after here merged base
  before=$(git -C "$CLONE" rev-parse -q --verify "$pre:$c" 2>/dev/null || true)
  after=$(git -C "$CLONE" rev-parse -q --verify "HEAD:$c" 2>/dev/null || true)
  [[ "$before" == "$after" ]] && return 0
  at "$p"; f=$AT
  here=$(git -C "$CLONE" hash-object --no-filters "$f")
  [[ "$here" == "$before" ]] && return 1
  if is_journal "$p"; then
    merged="$f.$$.tmp"
    merge_journals "$f" "$CLONE/$c" > "$merged" && mv -f "$merged" "$f"
  else
    base=$(mktemp); merged="$f.$$.tmp"
    if [[ -n "$before" ]] && git -C "$CLONE" cat-file blob "$before" > "$base" \
       && git merge-file -p "$f" "$base" "$CLONE/$c" > "$merged" 2>/dev/null; then
      mv -f "$merged" "$f"
    else
      rm -f "$merged"; dispute "$CLONE/$c" "$p" "$(pusher)"
    fi
    rm -f "$base"
  fi
  return 0
}

came_back() {
  # came_back <path>: a storage new to this project here holds a file this machine does not
  # have, though it has the project. It may be news, or deleted here long ago.
  local k
  [[ "$1" == projects/*/* ]] || return 0
  k=$(path_key "$1")
  if [[ -z "${HAD[$k]:-}" ]]; then
    HAD[$k]=n
    if ! printf '%s\n' "${!SEEN[@]}" | grep -qF -- "projects/$k/" && compgen -G "$DATA/projects/$k/@$ME/*" >/dev/null; then HAD[$k]=y; fi
  fi
  [[ "${HAD[$k]}" != y ]] || BACK[$k]+="${1#projects/"$k"/}"$'\n'
}

tell_back() {
  local k n
  for k in "${!BACK[@]}"; do
    n=$(grep -c . <<< "${BACK[$k]}")
    notice "projects/$k/CORE.md" "SYNC: the first sync of this project with $ADDR brought $n files this machine did not have: $(printf '%s' "${BACK[$k]}" | head -n 10 | paste -sd, - | sed 's/,/, /g')$([[ $n -le 10 ]] || printf ' and others'). An old copy can bring back what was deleted long ago: look at them, and delete with the user what is not wanted."
    say "$k: $n files came from $ADDR that this machine did not have"
  done
}

copy_in() {
  # Clone -> data dir, for files routed here. A file held back for a secret keeps its
  # local version, otherwise the older remote copy would overwrite it.
  local addr=$1 pre=$2 p c f old new
  local -A HAD=() BACK=()
  while IFS= read -r c; do
    case "$c" in .gitattributes) continue ;; esac
    p=$(from_clone "$c")
    [[ -n "$p" ]] || continue
    if [[ "$p" == aliases.tsv ]]; then
      mkdir -p "$DATA"
      while IFS=$'\t' read -r old new; do
        [[ -n "$new" ]] || continue
        grep -qxFe "$old"$'\t'"$new" "$DATA/aliases.tsv" 2>/dev/null || printf '%s\t%s\n' "$old" "$new" >> "$DATA/aliases.tsv"
      done < "$CLONE/aliases.tsv"
      continue
    fi
    [[ -n "${SKIPPED[$p]:-}" ]] && continue
    goes_to "$p" "$addr" || continue
    at "$p"; f=$AT
    cmp -s "$CLONE/$c" "$f" 2>/dev/null && continue
    if [[ -f "$f" ]] && disputed "$f"; then
      # What the other side wrote since goes next to the first version, not over the file.
      [[ -z "$pre" || "$(git -C "$CLONE" rev-parse -q --verify "$pre:$c" 2>/dev/null)" == "$(git -C "$CLONE" rev-parse -q --verify "HEAD:$c" 2>/dev/null)" ]] \
        || dispute "$CLONE/$c" "$p" "$(pusher)"
      continue
    fi
    [[ -f "$f" ]] || came_back "$p"
    if [[ -n "$pre" && -f "$f" ]]; then
      keep_local_write "$p" "$c" "$pre" && continue
    fi
    put "$CLONE/$c" "$f"
  done < <(git -C "$CLONE" ls-files)
  if [[ -n "$pre" ]]; then
    while IFS= read -r p; do
      [[ -n "$p" ]] && p=$(from_clone "$p")
      [[ -n "$p" && -z "${SKIPPED[$p]:-}" ]] || continue
      # A client before 8.0.4 takes SESSION archives out of a hub on every sync.
      [[ -n "$HUB_LOGIN" && "$p" == projects/*/SESSION.*.md ]] && continue
      goes_to "$p" "$addr" && at "$p" && ! disputed "$AT" && rm -f "$AT"
    done < <(git -C "$CLONE" diff --name-only --diff-filter=D "$pre" HEAD)
  fi
  tell_back
  return 0
}

first_arrivals() {
  # At the first sync with a storage there is no commit to compare with: what arrives is
  # what the storage holds and this machine does not. Asked before anything is copied.
  local c p
  FIRST_ARRIVED=""
  remote_ref || return 0
  while IFS= read -r c; do
    p=$(from_clone "$c")
    [[ -n "$p" ]] && at "$p" && [[ ! -e "$AT" ]] && FIRST_ARRIVED+="A"$'\t'"$c"$'\n'
  done < <(git -C "$CLONE" ls-tree -r --name-only "origin/$BRANCH")
  return 0
}

note_arrivals() {
  # note_arrivals <addr> <commit before the merge>: tasks the merge brought from another
  # machine. They go to $STATE/arrived, and the client tells the session on that project:
  # its task index is from the session start and would miss them.
  local addr=$1 pre=$2 st p rest kind
  while IFS=$'\t' read -r st p; do
    p=$(from_clone "$p")
    [[ "$p" == projects/*/_tasks/*.md && "$p" != */superseded/* && "$p" != *.files/* ]] || continue
    [[ -z "${SKIPPED[$p]:-}" ]] && goes_to "$p" "$addr" || continue
    case "$p:$st" in
      */_tasks/archive/*:A) kind=closed ;;
      */_tasks/archive/*) continue ;;
      *:A) kind=new ;;
      *) kind=updated ;;
    esac
    rest=${p#projects/}; rest=${rest%%/_tasks/*}
    p=${p##*/}
    ARRIVED+=("$rest"$'\t'"${p%.md}"$'\t'"$kind")
    mkdir -p "$STATE"
    printf '%s\t%s\t%s\n' "$rest" "${p%.md}" "$kind" >> "$STATE/arrived"
  done < <(if [[ -n "$pre" ]]; then git -C "$CLONE" diff --name-status --no-renames --diff-filter=AM "$pre" HEAD
           else printf '%s' "$FIRST_ARRIVED"; fi)
}

tell_held() {
  # What waits for the user's word before its first push to a shared hub.
  [[ -s "$CLONE.held" && $QUIET -eq 0 ]] || return 0
  awk -F'\t' -v a="$ADDR" '{ if (!($1 in w)) k[++n] = $1; w[$1] = w[$1] (w[$1] == "" ? "" : ", ") $2 " " $3 }
    END { for (i = 1; i <= n; i++) printf "%s: not sent to %s yet, files by level: %s. Its members will read it, and it stays in the history. To send: memory-3layer sync --publish %s\n", k[i], a, w[k[i]], k[i] }' "$CLONE.held"
}

# --- other members' memory -----------------------------------------------------
# It lies next to the user's own, projects/<key>/@<person>/, as the hubs have it: laid out
# again when it changes, removed when it is gone there, and never sent anywhere.

hub_name() {
  # hub_name <address>: a short name for a hub, for a person whose name is taken.
  local h
  h=$(printf '%s' "$1" | sed -E 's#^[a-zA-Z][a-zA-Z0-9+.-]*://##; s#^[^/@]*@##; s#[:/].*##; s#\..*##')
  [[ -n "$h" ]] || h=$(basename "$1" .git)
  printf '%s' "$h" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9_-'
}

load_people() {
  # Sets PERSON[<login>] for the current hub from the book of people, and adds the hub's
  # members the book does not have. One login in two hubs may be two people, so the second
  # gets the hub's name added, until the user gives both rows one person.
  local book="$DATA/people.md" p name hub login
  local -A taken=()
  PERSON=(); taken[$ME]=1
  # Alone in the hub: nobody to tell apart.
  if ! book_has_others "$CLONE/contacts.md" && ! git -C "$CLONE" ls-files 'projects/*/@*/*' | grep -vqF "/@$HUB_LOGIN/"; then return 0; fi
  if [[ ! -f "$book" ]]; then
    mkdir -p "$DATA"
    {
      printf '# People\n\nWho is who in the memory hubs: one row per account. Memory of a person lies in `projects/<key>/@<person>/`.\n'
      printf 'The client adds rows and changes none. To say that two accounts are one person, give both rows the same `person`.\n\n'
      printf '| person | name | hub | login |\n|---|---|---|---|\n'
    } > "$book"
  fi
  while IFS=$'\t' read -r p hub login; do
    [[ -n "$p" ]] || continue
    taken[$p]=1
    [[ "$hub" != "$ADDR" ]] || PERSON[$login]=$p
  done < <(awk -F'|' '/^\|-/ { body = 1; next } body && NF >= 5 { for (i = 2; i <= 5; i++) gsub(/^[ \t]+|[ \t\r]+$/, "", $i); if ($2 != "" && $5 != "") print $2 "\t" $4 "\t" $5 }' "$book")
  while IFS=$'\t' read -r login name; do
    [[ -z "${PERSON[$login]:-}" && "$login" =~ ^[a-z0-9][a-z0-9._-]*$ ]] || continue
    if [[ "$login" == "$HUB_LOGIN" ]]; then p=$ME
    else
      p=$login
      [[ -z "${taken[$p]:-}" ]] || p="$login-$(hub_name "$ADDR")"
      [[ -z "${taken[$p]:-}" ]] || p="$login-$(store_id "$ADDR")"
    fi
    PERSON[$login]=$p; taken[$p]=1
    printf '| %s | %s | %s | %s |\n' "$p" "${name:-$login}" "$ADDR" "$login" >> "$book"
  done < <(
    awk -F'|' '/^\|-/ { body = 1; next } body { gsub(/^[ \t]+|[ \t\r]+$/, "", $2); gsub(/^[ \t]+|[ \t\r]+$/, "", $3); if ($2 != "") print $2 "\t" $3 }' "$CLONE/contacts.md" 2>/dev/null
    git -C "$CLONE" ls-files 'projects/*/@*/*' | sed -nE 's#^projects/([^@][^/]*/)*@([^/]+)/.*#\2#p' | sort -u)
}

others_stamp() {
  # What the laid out copy depends on: nothing is done while it is the same.
  { git -C "$CLONE" rev-parse -q --verify HEAD; cat "$DATA/people.md" "$LOCAL_CONF" "$ROUTING_CONF" "$DATA/aliases.tsv"; } 2>/dev/null | cksum
}

lay_others() {
  # $CLONE.others lists what this hub gave, "<path in the data dir><TAB><path in the clone>".
  local c rest key login tail d f o oc person
  local -A PERSON=() KEYS=() NEW=() ELSEWHERE=()
  [[ -n "$HUB_LOGIN" ]] || return 0
  [[ "$(others_stamp)" != "$(cat "$CLONE.laid" 2>/dev/null)" ]] || return 0
  load_people
  for o in "$STORES"/*.others; do
    [[ -f "$o" && "$o" != "$CLONE.others" ]] || continue
    while IFS=$'\t' read -r d c; do ELSEWHERE[$d]="${o%.others}"$'\t'"$c"; done < "$o"
  done
  while IFS= read -r c; do
    rest=${c#projects/}; key=${rest%%/@*}; tail=${rest#"$key"/@}; login=${tail%%/*}; tail=${tail#*/}
    [[ "$login" != "$HUB_LOGIN" ]] || continue
    # Another person's repository: a link in it could name any file of this machine.
    [[ -f "$CLONE/$c" && ! -L "$CLONE/$c" ]] || continue
    case "$tail" in _secrets/*|*.gpg|superseded/*|*/superseded/*|imported/*) continue ;; esac
    if [[ -z "${KEYS[$key]+x}" ]]; then
      KEYS[$key]=""
      if good_key "$key"; then
        o=$(current_key "$key")
        ! read_hubs "$o" | grep -qxF -- "$ADDR" || KEYS[$key]=$o
      fi
    fi
    [[ -n "${KEYS[$key]}" ]] || continue
    person=${PERSON[$login]:-}
    # The user's own memory under another login is not someone else's, and never replaces theirs.
    [[ "$person" =~ ^[a-z0-9][a-z0-9._-]*$ && "$person" != "$ME" ]] || continue
    d="projects/${KEYS[$key]}/@$person/$tail"; f="$DATA/$d"
    NEW[$d]=$c
    cmp -s "$CLONE/$c" "$f" && continue
    if [[ -f "$f" && -n "${ELSEWHERE[$d]:-}" ]]; then
      IFS=$'\t' read -r o oc <<< "${ELSEWHERE[$d]}"
      [[ "$(git -C "$o" log -1 --format=%ct -- "$oc" 2>/dev/null || echo 0)" -le "$(git -C "$CLONE" log -1 --format=%ct -- "$c")" ]] || continue
    fi
    put "$CLONE/$c" "$f"
  done < <(git -C "$CLONE" ls-files 'projects/*/@*/*')
  if [[ -f "$CLONE.others" ]]; then
    while IFS=$'\t' read -r d c; do
      [[ -n "${NEW[$d]:-}" || -n "${ELSEWHERE[$d]:-}" ]] || drop_other "$d"
    done < "$CLONE.others"
  fi
  for d in "${!NEW[@]}"; do printf '%s\t%s\n' "$d" "${NEW[$d]}"; done | sort > "$CLONE.others.tmp" && mv -f "$CLONE.others.tmp" "$CLONE.others"
  others_stamp > "$CLONE.laid"
}

drop_other() {
  # drop_other <path in the data dir>: one file of another person, and what it leaves empty.
  [[ "$1" == projects/*/@*/* && "$1" != projects/*/@"$ME"/* ]] || return 0
  rm -f "$DATA/$1"
  ( cd "$DATA" && rmdir -p "${1%/*}" 2>/dev/null )
  return 0
}

forget_hubs() {
  # What came from a hub no rule names any more goes with it.
  local o addr d
  for o in "$STORES"/*.others; do
    [[ -f "$o" ]] || continue
    IFS=$'\t' read -r _ _ addr _ < "${o%.others}.state" 2>/dev/null || continue
    ! all_stores | grep -qxF -- "$addr" || continue
    while IFS=$'\t' read -r d _; do
      cut -f1 "$STORES"/*.others | grep -xF -- "$d" | sed -n 2p | grep -q . || drop_other "$d"
    done < "$o"
    rm -f "$o" "${o%.others}.laid"
  done
}

write_state() {
  # write_state <clone> <ok|fail> <detail>. Read by `status` and by the session context.
  printf '%s\t%s\t%s\t%s\n' "$2" "$(date +%s)" "$ADDR" "$3" > "$1.state"
}

sync_store() {
  local ADDR=$1 CLONE BRANCH base pre first=0 lock SEAL_BAD=0 p
  HUB_LOGIN=""; HUB_SHARED=0
  local id; id=$(store_id "$ADDR")
  CLONE="$STORES/$id"
  mkdir -p "$STORES"
  if has_password "$ADDR"; then
    # Nothing identifying goes into the state file: the address holds a credential.
    printf 'refused: a storage address has a password in it. Use an ssh key or a credential helper.\n' >&2
    return 1
  fi
  lock="$CLONE.lock"
  if [[ -d "$lock" && -n "$(find "$lock" -maxdepth 0 -mmin +10 2>/dev/null)" ]]; then
    rmdir "$lock" 2>/dev/null
  fi
  if ! mkdir "$lock" 2>/dev/null; then
    # A hook steps aside: the running sync does the work. A person waits for it, or
    # hears that nothing was done, since a quiet exit would look like success.
    [[ $QUIET -eq 1 ]] && return 0
    local waited=0
    printf '%s: another sync is running, waiting\n' "$ADDR" >&2
    while ! mkdir "$lock" 2>/dev/null; do
      if (( waited >= LOCK_WAIT )); then
        printf '%s: another sync is still running, not synced. Try again later\n' "$ADDR" >&2
        return 1
      fi
      sleep 1; waited=$((waited + 1))
    done
  fi

  if [[ ! -d "$CLONE/.git" ]]; then
    first=1
    if ! net_git clone -q -c core.autocrlf=false -c core.safecrlf=false -c core.eol=lf "$ADDR" "$CLONE"; then
      rm -rf "$CLONE"
      write_state "$CLONE" fail "$NET_WHY"
      printf '%s: %s, working on local data\n' "$ADDR" "$NET_WHY" >&2
      rmdir "$lock"; return 1
    fi
  elif ! net_git -C "$CLONE" fetch -q origin; then
    write_state "$CLONE" fail "$NET_WHY"
    printf '%s: %s, working on local data\n' "$ADDR" "$NET_WHY" >&2
    rmdir "$lock"; return 1
  fi

  # A clone is transport, so it must keep bytes as they are, whatever the user's git does.
  git -C "$CLONE" config core.autocrlf false
  git -C "$CLONE" config core.safecrlf false
  git -C "$CLONE" config core.eol lf
  git -C "$CLONE" config core.quotePath false

  BRANCH=$(git -C "$CLONE" symbolic-ref --short HEAD 2>/dev/null || echo main)
  [[ -n "$BRANCH" ]] || BRANCH=main
  git -C "$CLONE" symbolic-ref HEAD "refs/heads/$BRANCH" 2>/dev/null

  # A new machine learns the routing before it decides where anything goes.
  if [[ "$ADDR" == "$(first_rule '|default')" && ! -f "$ROUTING_CONF" ]] && remote_ref; then
    if git -C "$CLONE" cat-file -e "origin/$BRANCH:routing.conf" 2>/dev/null; then
      mkdir -p "$DATA"
      git -C "$CLONE" show "origin/$BRANCH:routing.conf" > "$ROUTING_CONF"
      load_conf
    fi
  fi

  if ! hub_mode; then
    write_state "$CLONE" fail "$NET_WHY"
    printf '%s: %s, not synced\n' "$ADDR" "$NET_WHY" >&2
    rmdir "$lock"; return 1
  fi

  if only_read "$ADDR"; then
    if [[ -z "$HUB_LOGIN" ]]; then
      write_state "$CLONE" fail "read needs a memory hub"
      printf '%s: not a memory hub, nothing to read\n' "$ADDR" >&2
      rmdir "$lock"; return 1
    fi
    if remote_ref; then g reset -q --hard "origin/$BRANCH"; fi
    rm -f "$CLONE.held" "$CLONE.elsewhere"
    lay_others
    write_state "$CLONE" ok ""
    say "$ADDR: read"
    rmdir "$lock"; return 0
  fi
  base=$(cat "$CLONE.base" 2>/dev/null || true)
  [[ -n "$base" ]] || first=1
  SKIPPED=(); SEEN=(); HELD=()
  if [[ -f "$CLONE.seen" ]]; then
    while IFS= read -r p; do [[ -z "$p" ]] || SEEN[$p]=1; done < "$CLONE.seen"
  fi
  contact_row
  load_approved
  [[ -n "$base" ]] || first_arrivals
  drop_stale_journals "$ADDR"
  # Not at the first sync: the password is checked against what the storage already holds.
  [[ -z "$base" ]] || secrets_out "$ADDR"
  load_large
  copy_out "$ADDR" "$first"
  for p in "${!HELD[@]}"; do printf '%s\t%s\n' "$p" "${HELD[$p]}"; done | sort > "$CLONE.held"
  [[ -s "$CLONE.held" ]] || rm -f "$CLONE.held"
  tell_held
  remove_deleted "$ADDR"
  write_aliases "$ADDR"
  commit_local
  pre=$(git -C "$CLONE" rev-parse -q --verify HEAD 2>/dev/null || true)
  [[ -n "$base" ]] || pre=""
  merge_remote
  learn_routes
  copy_in "$ADDR" "$pre"
  note_arrivals "$ADDR" "$pre"
  lay_others

  # What the server refused may be a file over its limit: those stay here, the rest goes.
  if [[ "$MODE" == full && -s "$CLONE.refused" ]] && hold_large; then rm -f "$CLONE.refused"; fi
  # A push the server refused is not repeated until there is something new to send:
  # the answer would be the same, and each try costs the server a check.
  if [[ "$MODE" == full && -s "$CLONE.refused" && "$(head -n1 "$CLONE.refused")" == "$(git -C "$CLONE" rev-parse -q --verify HEAD 2>/dev/null)" ]]; then
    write_seen "$ADDR"
    write_state "$CLONE" fail "push refused: $(sed -n 2p "$CLONE.refused")"
    say "$ADDR: the last push was refused and nothing changed since: $(sed -n 2p "$CLONE.refused")"
    rmdir "$lock"; return 1
  fi
  if [[ "$MODE" == full ]] && git -C "$CLONE" rev-parse -q --verify HEAD >/dev/null 2>&1; then
    if ! net_git -C "$CLONE" push -q origin "$BRANCH"; then
      # Another machine pushed in between: take its changes and try once more.
      pre=$(git -C "$CLONE" rev-parse HEAD)
      if net_git -C "$CLONE" fetch -q origin; then
        merge_remote
        copy_in "$ADDR" "$pre"
        note_arrivals "$ADDR" "$pre"
      fi
      if ! net_git -C "$CLONE" push -q origin "$BRANCH"; then
        git -C "$CLONE" rev-parse HEAD > "$CLONE.base"
        write_seen "$ADDR"
        if [[ "$NET_WHY" == refused ]]; then
          { git -C "$CLONE" rev-parse HEAD; printf '%s\n' "${NET_REMOTE:-no reason given}" | paste -sd' ' -; } > "$CLONE.refused"
          write_state "$CLONE" fail "push refused: $(sed -n 2p "$CLONE.refused")"
          printf '%s: the server refused the push, the data stays here:\n%s\n' "$ADDR" "${NET_REMOTE:-no reason given}" >&2
        else
          write_state "$CLONE" fail "push: $NET_WHY"
          printf '%s: push: %s, will retry at the next sync\n' "$ADDR" "$NET_WHY" >&2
        fi
        rmdir "$lock"; return 1
      fi
    fi
  fi
  secrets_in "$ADDR"
  git -C "$CLONE" rev-parse -q --verify HEAD > "$CLONE.base" 2>/dev/null
  # A pull sends nothing, so a push the server refused is still refused after it.
  [[ "$MODE" != full ]] || rm -f "$CLONE.refused"
  write_seen "$ADDR"
  write_elsewhere "$ADDR"
  if [[ -s "$CLONE.refused" ]]; then
    write_state "$CLONE" fail "push refused: $(sed -n 2p "$CLONE.refused")"
  else
    write_state "$CLONE" ok ""
  fi
  say "$ADDR: synced"
  rmdir "$lock"
  return 0
}

# --- files of projects without code -------------------------------------------

file_repos() {
  # Their repositories, one per space, for the projects projects.conf marks with files = yes.
  local s
  while IFS= read -r s; do [[ -z "$s" || ! -e "$FILES_DIR/$s/.git" ]] || printf '%s\n' "$FILES_DIR/$s"; done < <(files_spaces)
}

sync_all_files() {
  # After the storages: the list of these projects comes with the profile.
  local s rc=0
  while IFS= read -r s; do
    [[ -n "$s" ]] || continue
    if settle_files "$s" </dev/null; then sync_files "$FILES_DIR/$s" </dev/null || rc=1
    else printf 'memory-3layer: cannot set up %s\n' "$FILES_DIR/$s" >&2; rc=1; fi
  done < <(files_spaces)
  return $rc
}

files_state() {
  # files_state <ok|fail> <detail>: succeeds when the answer is another than last time.
  local st="" was=""
  [[ ! -f "$CLONE.state" ]] || IFS=$'\t' read -r st _ _ was < "$CLONE.state"
  write_state "$CLONE" "$1" "$2"
  [[ "$st" != "$1" || "$was" != "$2" ]]
}

sync_files() {
  # sync_files <repository>: commits what changed, and exchanges it with origin when there
  # is one. It is an ordinary repository the agent works in, so what git can't merge is
  # left to the agent, as it was before the merge.
  local R=$1 ADDR CLONE lock rc=0 HELD_FILES=""
  CLONE="$STORES/files-$(store_id "$R")"; lock="$CLONE.lock"; mkdir -p "$STORES"
  if [[ -d "$lock" && -n "$(find "$lock" -maxdepth 0 -mmin +10 2>/dev/null)" ]]; then rmdir "$lock" 2>/dev/null; fi
  mkdir "$lock" 2>/dev/null || return 0
  # Not while the agent is in the middle of something there.
  [[ -e "$R/.git/MERGE_HEAD" || -e "$R/.git/index.lock" || -d "$R/.git/rebase-merge" || -d "$R/.git/rebase-apply" ]] \
    || { commit_files && exchange_files; } || rc=1
  rmdir "$lock"
  return $rc
}

r() { git -C "$R" -c user.name=memory-3layer -c "user.email=memory-3layer@$HOST" -c core.hooksPath=/dev/null -c commit.gpgsign=false "$@"; }

files_done() {
  if [[ -z "$HELD_FILES" ]]; then files_state ok ""; else files_state fail "not committed: $HELD_FILES"; fi
  return 0
}

commit_files() {
  local f rc why
  r add -A 2>/dev/null
  while IFS= read -r -d '' f; do
    # A repository cloned there has a home of its own; git would record a bare pointer to it.
    if [[ -d "$R/$f" && ! -L "$R/$f" ]]; then r rm -q -f --cached -- "$f"; continue; fi
    [[ -f "$R/$f" && ! -L "$R/$f" ]] || continue
    rc=0
    if [[ $FILES_BYTES -gt 0 && $(wc -c < "$R/$f") -gt $FILES_BYTES ]]; then rc=3
    else bash "$SELF_DIR/memory-secrets.sh" scan "$R/$f" >/dev/null 2>&1 || rc=$?; fi
    [[ $rc -ne 0 ]] || continue
    r reset -q -- "$f" 2>/dev/null || r rm -q -f --cached -- "$f"
    case $rc in 1) why="there is a secret in it" ;; 3) why="it is too large" ;; *) why="it could not be checked for secrets" ;; esac
    HELD_FILES+="${HELD_FILES:+; }$f: $why"
    printf '%s: not committed, %s\n' "$R/$f" "$why" >&2
  done < <(r diff --cached --name-only --no-renames --diff-filter=AM -z)
  r diff --cached --quiet 2>/dev/null || r commit -q -m "sync $HOST"
}

exchange_files() {
  local b list k space
  space=${R#"$FILES_DIR"/}
  if ! ADDR=$(r remote get-url origin 2>/dev/null); then ADDR=$R; files_done; return 0; fi
  if has_password "$ADDR"; then ADDR=$R; files_state fail "the address of origin has a password in it"; return 1; fi
  if ! net_git -C "$R" fetch -q origin; then
    files_state fail "$NET_WHY"
    printf '%s: %s, the files stay here for now\n' "$ADDR" "$NET_WHY" >&2; return 1
  fi
  b=$(r symbolic-ref --short HEAD 2>/dev/null) || b=main
  if r rev-parse -q --verify "origin/$b" >/dev/null 2>&1 \
     && ! r merge -q --no-edit --allow-unrelated-histories "origin/$b" >/dev/null 2>&1; then
    list=$(r diff --name-only --diff-filter=U)
    r merge --abort 2>/dev/null
    if files_state fail "changed on two machines, the agent has to merge origin/$b: $(paste -sd, - <<< "${list:-see what git merge says}")"; then
      while IFS= read -r k; do
        [[ -z "$k" ]] || notice "projects/$space/$k/CORE.md" "SYNC CONFLICT in the files of this project: $(grep "^$k/" <<< "$list" | paste -sd, -). In $R run git merge --allow-unrelated-histories origin/$b, put together what the two versions say, and commit; until then the files are not synced."
      done < <(cut -d/ -f1 <<< "$list" | sort -u)
    fi
    printf '%s: changed on two machines, merge origin/%s there: %s\n' "$R" "$b" "$(paste -sd, - <<< "$list")" >&2
    return 1
  fi
  if [[ "$MODE" == full ]] && r rev-parse -q --verify HEAD >/dev/null 2>&1 && ! net_git -C "$R" push -q origin "$b"; then
    files_state fail "push: $NET_WHY"
    printf '%s: push: %s, will retry at the next sync\n' "$ADDR" "$NET_WHY" >&2; return 1
  fi
  files_done
  say "$ADDR: files of $space synced"
  return 0
}

# --- commands -----------------------------------------------------------------

cmd_sync() {
  local failed=0 addr
  [[ "$MODE" == pull ]] || { mkdir -p "$STATE"; touch "$STATE/last-sync"; }
  load_conf
  mapfile -t stores < <(all_stores)
  if [[ ${#stores[@]} -eq 0 ]]; then
    forget_hubs
    sync_all_files || failed=1
    say "No storage configured. Set one with: memory-3layer sync init <address>"
    return $failed
  fi
  # The default storage may bring routing that adds more storages.
  sync_store "${stores[0]}" || failed=1
  load_conf
  mapfile -t stores < <(all_stores)
  for addr in "${stores[@]:1}"; do
    sync_store "$addr" || failed=1
  done
  forget_hubs
  sync_all_files || failed=1
  if [[ $QUIET -eq 0 && ${#ARRIVED[@]} -gt 0 ]]; then
    echo "Tasks changed on another machine:"
    printf '%s\n' "${ARRIVED[@]}" | awk -F'\t' '{ printf "  %s: %s (%s)\n", $1, $2, $3 }'
  fi
  return $failed
}

cmd_tick() {
  # tick [seconds]: for hooks that fire often. Decides quickly and syncs in the background:
  # memory changed and the last sync is at least <seconds> old, or the last sync is older
  # than TICK_SECONDS. Whatever one sync misses, the next full one sends. It runs on every
  # tool call, so the common answer comes before reading the configuration, which is slow.
  local min=${1:-0} stamp="$STATE/last-sync" age
  if [[ -f "$stamp" ]]; then
    age=$(( $(date +%s) - $(mtime "$stamp") ))
    if (( age < TICK_SECONDS )); then
      (( age >= min )) || return 0
      [[ -n "$(find "$DATA" "$FILES_DIR" -name .git -prune -o -newer "$stamp" -print -quit 2>/dev/null)" ]] || return 0
    fi
  fi
  mkdir -p "$STATE"; touch "$stamp"
  load_conf
  [[ -n "$(all_stores)$(file_repos)" ]] || return 0
  nohup bash "$SELF_DIR/memory-sync.sh" --quiet >/dev/null 2>&1 </dev/null &
  disown 2>/dev/null
  return 0
}

cmd_init() {
  [[ $# -eq 1 ]] || { echo "usage: sync init <address>" >&2; return 2; }
  if has_password "$1"; then
    echo "refused: the address has a password in it. Use an ssh key or a credential helper." >&2
    return 2
  fi
  mkdir -p "$CONFIG_DIR"
  if [[ -f "$LOCAL_CONF" ]] && grep -qE '^[[:space:]]*default[[:space:]]*=' "$LOCAL_CONF"; then
    echo "$LOCAL_CONF already has a default storage. Edit it to change that." >&2
    return 2
  fi
  printf 'default = %s\n' "$1" >> "$LOCAL_CONF"
  printf 'Default storage set in %s. Run: memory-3layer sync\n' "$LOCAL_CONF"
}

cmd_route() {
  # route [key]: where each layer of a project goes, and why it can be trusted.
  local key=${1:-} l
  load_conf
  printf 'identity  %s\n' "$(route - identity)"
  if [[ -n "$key" && -n "${WRITE[$key]+x}" ]]; then
    for l in core tasks archive files all; do
      printf '%-9s %s\n' "$l" "$(key_stores "$key" "$l" | paste -sd' ' - | sed 's/^$/none/')"
    done
    [[ -z "${READ[$key]:-}" ]] || printf '%-9s %s\n' read "$(read_hubs "$key" | paste -sd' ' - | sed 's/^$/none/')"
  elif [[ -n "$key" ]]; then
    for l in project session archive; do
      printf '%-9s %s\n' "$l" "$(route "$key" "$l")"
    done
  fi
}

cmd_members() {
  # members <key>: who else's memory of this project is on this machine, for the task index.
  # For each hub it is written to a line "#shared <address> <levels>" when the hub has
  # other members at all, the levels empty for a hub that gets everything by a rule without
  # them, then "<person><TAB><directory><TAB><day of the last change>" per person.
  local key=${1:-} ADDR CLONE BRANCH d a l p
  [[ -n "$key" ]] || return 0
  load_conf
  while IFS= read -r ADDR; do
    CLONE="$STORES/$(store_id "$ADDR")"; [[ -d "$CLONE/.git" ]] || continue
    BRANCH=$(git -C "$CLONE" symbolic-ref --short HEAD 2>/dev/null || echo main)
    hub_mode 2>/dev/null && [[ -n "$HUB_LOGIN" ]] || continue
    book_has_others "$CLONE/contacts.md" && printf '#shared\t%s\t%s\n' "$ADDR" "$(
      while read -r a l; do [[ "$a" != "$ADDR" ]] || printf '%s\n' "$l"; done <<< "${WRITE[$key]:-}" | paste -sd' ' -)"
  done < <(key_stores "$key")
  for d in "$DATA/projects/$key"/@*/; do
    d=${d%/}; p=${d##*/@}
    [[ -d "$d" && "$p" != "$ME" ]] || continue
    printf '%s\t%s\t%s\n' "$p" "$d" "$(
      for a in "$STORES"/*.others; do
        [[ -f "$a" ]] || continue
        l=$(D="projects/$key/@$p/" awk -F'\t' 'index($1, ENVIRON["D"]) == 1 { c = $2; print substr(c, 1, length(c) - length($1) + length(ENVIRON["D"])); exit }' "$a")
        [[ -z "$l" ]] || git -C "${a%.others}" log -1 --format=%cs -- "$l" 2>/dev/null
      done | sort | tail -n 1)"
  done
  return 0
}

cmd_hubs() {
  # hubs [key]: the memory hubs this machine is connected to, or the one that holds a
  # project, for search. One line each: address, clone, this member's login, the search
  # address from the hub's README, the name of the secret with the token; "-" for none.
  local key=${1:-} ADDR CLONE BRANCH url
  local -a list
  load_conf
  if [[ -n "$key" ]]; then mapfile -t list < <(read_hubs "$key"; key_stores "$key"); mapfile -t list < <(printf '%s\n' "${list[@]}" | awk '$0 != "" && !seen[$0]++'); else mapfile -t list < <(all_stores); fi
  for ADDR in ${list[@]+"${list[@]}"}; do
    [[ "$ADDR" != none ]] || continue
    CLONE="$STORES/$(store_id "$ADDR")"; [[ -d "$CLONE/.git" ]] || continue
    BRANCH=$(git -C "$CLONE" symbolic-ref --short HEAD 2>/dev/null || echo main)
    hub_mode 2>/dev/null && [[ -n "$HUB_LOGIN" ]] || continue
    url=$(readme_header search < "$CLONE/README.md" 2>/dev/null)
    printf '%s\t%s\t%s\t%s\t%s\n' "$ADDR" "$CLONE" "$HUB_LOGIN" "${url:--}" "${ACCESS[$ADDR|password]:--}"
  done
}

cmd_spaces() {
  # spaces: the connected hubs that have been synced: address, and the space from the
  # hub's README, "-" for none.
  local addr clone space
  while IFS=$'\t' read -r addr clone _; do
    space=$(readme_header space < "$clone/README.md" 2>/dev/null)
    printf '%s\t%s\n' "$addr" "${space:--}"
  done < <(cmd_hubs)
}

cmd_scope() {
  # scope <address>: what of the data directory a storage holds, for search. Project keys
  # come on stdin; prints "identity" and the keys whose journals go to that storage.
  local addr=$1 key
  load_conf
  [[ "$(route - identity)" != "$addr" ]] || echo identity
  while IFS= read -r key; do
    [[ -z "$key" ]] || ! key_stores "$key" | grep -qxF -- "$addr" || printf '%s\n' "$key"
  done
}

hint() {
  # hint <address> <problem>: what the user can do about it.
  local a=$1 key=${ACCESS[$1|ssh_key]:-} ssh=0
  [[ "$a" == *@*:* || "$a" == ssh://* ]] && ssh=1
  case "$2" in
    *"access denied"*)
      if [[ -n "$key" ]]; then
        if ! ssh-keygen -y -P '' -f "$key" >/dev/null 2>&1; then
          printf 'the key has a passphrase, and nobody can enter it during a sync: use a key without one, or ssh_agent'
        else
          printf 'the server rejected this key: check it is added to the repository, with write access'
        fi
      elif [[ -n "${ACCESS[$a|ssh_agent]:-}" ]]; then
        printf 'the agent has no key this server accepts: check ssh-add -l'
      elif [[ -n "${ACCESS[$a|password]:-}" ]]; then
        printf 'the server rejected the login: check username and the secret, and that it can write'
      elif [[ $ssh -eq 1 ]]; then
        printf 'no usable key. A key with a passphrase needs an agent. Set ssh_key or ssh_agent under [storage %s] in %s' "$a" "$LOCAL_CONF"
      else
        printf 'no credentials. Set up a git credential helper, or username and password = secret://<name> under [storage %s] in %s' "$a" "$LOCAL_CONF"
      fi ;;
    "host key not trusted") printf 'connect once by hand to confirm the server: ssh -T <host>' ;;
    "not found") printf 'check the address. Some servers answer this way when access is missing too' ;;
    unreachable) printf 'no network or VPN, or the server is down' ;;
    "ssh key file"*|"ssh agent"*) printf 'check the path under [storage %s] in %s' "$a" "$LOCAL_CONF" ;;
    "secret "*) printf 'add it: memory-3layer secret put <name>' ;;
    "password in"*) printf 'store the value: memory-3layer secret put <name>, then write password = secret://<name>' ;;
  esac
}

cmd_check() {
  # Tries access with no changes, locally or on the server.
  local ADDR CLONE b failed=0 how id
  load_conf
  mapfile -t stores < <(all_stores)
  [[ ${#stores[@]} -gt 0 ]] || { echo "No storage configured."; return 0; }
  for ADDR in "${stores[@]}"; do
    how="git defaults"
    [[ -z "${ACCESS[$ADDR|ssh_key]:-}" ]] || how="ssh key ${ACCESS[$ADDR|ssh_key]}"
    [[ -z "${ACCESS[$ADDR|ssh_agent]:-}" ]] || how="ssh agent ${ACCESS[$ADDR|ssh_agent]}"
    [[ -z "${ACCESS[$ADDR|password]:-}" ]] || how="login, secret://${ACCESS[$ADDR|password]}"
    printf '%s\n  access: %s\n' "$ADDR" "$how"
    if has_password "$ADDR"; then
      echo "  refused: the address has a password in it"; failed=1; continue
    fi
    if ! net_git ls-remote "$ADDR"; then
      printf '  read: %s\n  fix: %s\n' "$NET_WHY" "$(hint "$ADDR" "$NET_WHY")"; failed=1; continue
    fi
    echo "  read: ok"
    id=$(store_id "$ADDR"); CLONE="$STORES/$id"
    if only_read "$ADDR"; then echo "  write: not needed, it is only read"; continue; fi
    b=$(git -C "$CLONE" symbolic-ref --short HEAD 2>/dev/null)
    if [[ -z "$b" ]] || ! git -C "$CLONE" rev-parse -q --verify HEAD >/dev/null 2>&1; then
      echo "  write: not checked, no local clone yet. The first sync shows it."
    elif net_git -C "$CLONE" push --dry-run origin "HEAD:refs/heads/$b"; then
      echo "  write: ok"
    elif [[ "$NET_WHY" == failed ]]; then
      # Behind the remote is not an access problem.
      echo "  write: ok"
    else
      printf '  write: %s\n  fix: %s\n' "$NET_WHY" "$(hint "$ADDR" "$NET_WHY")"; failed=1
    fi
  done
  for id in "${!ACCESS[@]}"; do
    ADDR=${id%|*}
    case " ${stores[*]} " in *" $ADDR "*) ;; *) printf 'note: no rule uses [storage %s]\n' "$ADDR" ;; esac
  done | sort -u
  return $failed
}

cmd_status() {
  local addr id clone st ts rest ahead moved above p k ADDR CLONE BRANCH
  load_conf
  while IFS= read -r p; do
    st=never; rest=""; id="$STORES/files-$(store_id "$p").state"
    [[ ! -f "$id" ]] || IFS=$'\t' read -r st ts _ rest < "$id"
    printf 'files: %s\n  sent to: %s\n  state: %s%s\n' "$p" "$(git -C "$p" remote get-url origin 2>/dev/null || echo "nowhere, they are on this machine only (memory-3layer project sync <git address>)")" "$st" "${rest:+ ($rest)}"
  done < <(file_repos)
  mapfile -t stores < <(all_stores)
  [[ ${#stores[@]} -gt 0 ]] || { echo "No storage configured."; return 0; }
  for addr in "${stores[@]}"; do
    id=$(store_id "$addr"); clone="$STORES/$id"
    st=never; ts=""; rest=""
    if [[ -f "$clone.state" ]]; then
      IFS=$'\t' read -r st ts _ rest < "$clone.state"
    fi
    ahead=0; moved=0; above=0; HUB_LOGIN=""
    if [[ -d "$clone/.git" ]]; then
      ahead=$(git -C "$clone" rev-list --count '@{u}..HEAD' 2>/dev/null || echo 0)
      ADDR=$addr; CLONE=$clone; BRANCH=$(git -C "$clone" symbolic-ref --short HEAD 2>/dev/null || echo main)
      hub_mode || true
      while IFS= read -r p; do
        p=$(from_clone "$p")
        # Only memory counts: a storage can hold its own README and the like.
        case "$p" in identity/*|projects/*|routing.conf) ;; *) continue ;; esac
        if stray "$p" "$addr"; then moved=$((moved + 1))
        elif [[ "$p" != */superseded/conflict-* ]] && ! goes_to "$p" "$addr"; then above=$((above + 1)); fi
      done < <(git -C "$clone" ls-files)
    fi
    printf '%s\n  state: %s%s%s\n  files here: %s, commits not pushed: %s\n' "$addr" "$st" "${rest:+ ($rest)}" \
      "${ts:+, $(date -d "@$ts" '+%F %T' 2>/dev/null || date -r "$ts" '+%F %T' 2>/dev/null)}" "$(routed_files "$addr" | wc -l | tr -d ' ')" "$ahead"
    CLONE=$clone; ADDR=$addr; tell_held | sed 's/^/  /'
    [[ ! -s "$clone.large" ]] || printf '  %d files are over its size limit and stay on this machine only:\n%s\n' "$(grep -c . "$clone.large")" "$(sed 's/^/    /' "$clone.large")"
    # Not deleted by the client: a machine that takes the whole memory from this storage
    # would read that as a deletion and lose the files.
    [[ $above -eq 0 ]] || printf '  %d files there are of levels this machine does not send to it. They were sent earlier or by another machine, and stay until removed by hand.\n' "$above"
    if [[ $moved -gt 0 ]]; then
      printf '  %d files here are routed elsewhere by this machine. On a new machine that usually means a missing [project] rule in %s; after a deliberate move they stay here and in history until removed by hand.\n' "$moved" "$LOCAL_CONF"
      if [[ -s "$clone.elsewhere" ]]; then
        awk -F'\t' '{ printf "    %s -> %s%s\n", $1, $3, ($4 == "" ? "" : " (here under its old key " $4 ")") }' "$clone.elsewhere"
      fi
    fi
  done
  status_notes
}

status_notes() {
  # What no storage's own lines can show: memory that goes nowhere, and rules for nothing.
  local k id n
  [[ -n "${MEMORY_3LAYER_SCOPE:-}" ]] && return 0
  find "$DATA/identity" "$DATA/projects" -type f -path '*/superseded/conflict-*' ! -name '*.gpg' 2>/dev/null | sed 's/^/not merged, the file is not synced until this copy is merged and deleted: /'
  while IFS= read -r k; do
    n=$(current_key "$k")
    if [[ "$n" != "$k" ]]; then
      printf 'left over: projects/%s is memory under an old key of %s, which sessions use now. Nothing reads or syncs it; compare and remove it by hand.\n' "$k" "$n"
      continue
    fi
    partial "$k" && printf 'not whole: no write line of [project %s] in %s says all, so another machine gets only a part of its memory.\n' "$k" "$LOCAL_CONF"
    unrouted "$k" && printf 'not synced: %s has memory and no rule, so it goes to no storage. Add [project %s] with default = <address> to %s, or default = none there to keep it on this machine.\n' "$k" "$k" "$LOCAL_CONF"
  done < <(memory_keys)
  for id in "${!RULE[@]}" "${!WRITE[@]}"; do
    k=${id%|*}; [[ -n "$k" ]] || continue
    [[ "$id" != *"|"* || -z "${WRITE[$k]+x}" ]] || printf 'note: [project %s] has write lines, so its %s rule is not used\n' "$k" "${id#*|}"
    n=$(current_key "$k")
    if [[ "$n" != "$k" ]]; then
      printf 'note: [project %s] is a rule for an old key: the project is %s now, and the rule does not apply to it\n' "$k" "$n"
    elif [[ ! -d "$DATA/projects/$k" ]]; then
      printf 'note: [project %s] has a rule and no memory on this machine: check the key if that is not expected\n' "$k"
    fi
  done | sort -u
  return 0
}

cmd_notes() {
  # notes <key>: what a session on that project is told about where its memory goes.
  local key=${1:-}
  [[ -n "$key" ]] || return 0
  load_conf 2>/dev/null
  [[ -n "$(all_stores)" ]] || return 0
  ! partial "$key" || printf 'partial\n'
  if unrouted "$key"; then
    compgen -G "$DATA/projects/$key/@$ME/*" >/dev/null && printf 'unrouted\n'
    return 0
  fi
  return 0
}

sub=${1:-}
case "$sub" in
  init) shift; cmd_init "$@" ;;
  status) cmd_status ;;
  route) shift; cmd_route "$@" ;;
  check) cmd_check ;;
  members) shift; cmd_members "$@" ;;
  notes) shift; cmd_notes "$@" ;;
  hubs) shift; cmd_hubs "$@" ;;
  spaces) cmd_spaces ;;
  scope) shift; cmd_scope "$@" ;;
  tick) shift; cmd_tick "$@" ;;
  *)
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --pull) MODE=pull; NET_TIMEOUT=5 ;;
        --quiet) QUIET=1 ;;
        --allow-deletes) ALLOW_DELETES=1 ;;
        --publish)
          [[ -n "${2:-}" ]] || { echo "usage: sync --publish <key>, or identity" >&2; exit 2; }
          PUBLISH=$2; shift ;;
        *) echo "usage: sync [--pull] [--quiet] [--allow-deletes] [--publish <key>] | tick [seconds] | init <address> | status | check | route [key]" >&2; exit 2 ;;
      esac
      shift
    done
    cmd_sync
    ;;
esac
