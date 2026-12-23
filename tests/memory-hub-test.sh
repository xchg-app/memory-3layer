#!/usr/bin/env bash
# Tests for memory hubs, ticks, encrypted secrets, areas and the move from version 9. Machines are temp HOMEs,
# storages are temp bare repositories. No real data, no network. Fake credentials are assembled at runtime.
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$REPO/bin/memory-3layer"
T=$(cd "$(mktemp -d)" && pwd -P)
# Hooks start background syncs, which must finish before the temp dir goes away.
cleanup() { local i; [[ -n "${HTTP_PID:-}" ]] && kill "$HTTP_PID" 2>/dev/null; for i in $(seq 1 50); do [[ -z "$(find "$T" -name '*.lock' 2>/dev/null)" ]] && break; sleep 0.2; done; sleep 0.3; rm -rf "$T"; }
trap cleanup EXIT
unset MEMORY_3LAYER_HOME MEMORY_3LAYER_SECRETS MEMORY_3LAYER_CONFIG XDG_DATA_HOME XDG_CONFIG_HOME XDG_STATE_HOME CLAUDE_HOME
export USER=tester
fail=0; n=0
ok() { n=$((n+1)); if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fail=1; fi; }

# on <machine> <args...>: run memory-3layer on one machine
on() { local m=$1; shift; HOME="$T/$m" bash "$BIN" "$@"; }
data() { printf '%s/%s/.local/share/memory-3layer' "$T" "$1"; }
conf() { printf '%s/%s/.config/memory-3layer/storage.conf' "$T" "$1"; }
bare() { git init -q --bare -b main "$T/$1.git"; printf '%s/%s.git' "$T" "$1"; }
at() { # at <machine> <path without the author>: the file on disk, under the machine's own @<name>
  local d me k rest; d=$(data "$1"); me=$(cat "$d/.me" 2>/dev/null)
  [[ -n "$me" ]] || { printf '%s/%s' "$d" "$2"; return; }  # not laid out yet: as version 9 wrote
  case "$2" in
    identity/*) printf '%s/identity/@%s/%s' "$d" "$me" "${2#identity/}" ;;
    projects/*/*/*)
      k=${2%%/_tasks*}; k=${k%%/_files*}; k=${k%%/_secrets*}; k=${k%%/imported*}; k=${k%%/superseded*}
      [[ "$k" != "$2" || "$k" != projects/*/*/*/* ]] || k=${k%/*}
      rest=${2#"$k"}; printf '%s/%s/@%s%s' "$d" "$k" "$me" "$rest" ;;
    *) printf '%s/%s' "$d" "$2" ;;
  esac
}
mk() { # mk <machine> <path> <content>
  local f; f=$(at "$1" "$2"); mkdir -p "$(dirname "$f")"; printf '%s\n' "$3" > "$f"
}
rd() { cat "$(at "$1" "$2")" 2>/dev/null; }
exists() { test -e "$(at "$1" "$2")"; echo $?; }
session() { printf -- '---\nlast_updated: %s\n---\n%s\n' "$1" "$2"; }
K=projects/github.com/o/r

mkdir -p "$T/a" "$T/b" "$T/c"

# --- memory hub: a namespace per member (docs/hub.md) ---
HB=$(bare hub); HK=projects/github.com/o/hub
git clone -q "$HB" "$T/hubclone" 2>/dev/null
on m1 hub init "$T/hubclone" --search https://hub.example/search >/dev/null
git -C "$T/hubclone" push -q origin main
ok "hub: init writes the contract" "$(git -C "$HB" show main:README.md | sed -n '2p;4p' | tr '\n' ' ')" "contract: 1 search: https://hub.example/search "
on m1 hub init "$T/hubclone" >/dev/null 2>&1; ok "hub: init refuses a hub" $? 1
mkdir -p "$T/m1" "$T/m2" "$T/m3"
on m1 hub add team "$HB" --login alice >/dev/null
on m2 hub add team "$HB" --login alice >/dev/null
on m3 hub add team "$HB" --login bob >/dev/null
mk m1 identity/IDENTITY.md "alice"
mk m1 "$HK/CORE.md" "alice knows"
mk m1 "$HK/_tasks/t1.md" "## 2026-01-01T00:00:00Z-aaaa open s:1"
mk m3 "$HK/CORE.md" "bob knows"
mk m1 "$HK/superseded/old.md" "old"; mk m1 "$HK/imported/claude-code/MEMORY.md" "imp"; mk m1 "$HK/SESSION.archive.2026-09.md" "arc"
r=$(on m1 sync); ok "hub: first member syncs" $? 0
case "$r" in *"another machine"*) x=y ;; *) x=n ;; esac; ok "hub: a first sync does not report the machine's own tasks" $x n
ok "hub: what the layout does not name stays on the machine" "$(git -C "$HB" ls-tree -r --name-only main | grep -cE 'superseded|imported'):$(exists m1 "$HK/superseded/old.md")" "0:0"
ok "hub: a SESSION archive is sent" "$(git -C "$HB" show "main:$HK/@alice/SESSION.archive.2026-09.md")" arc
HR="$T/hubrepo"; git init -q "$HR"; git -C "$HR" remote add origin git@github.com:o/hub.git
case "$(cd "$HR" && on m1 state)" in *"shared hub"*) x=y ;; *) x=n ;; esac; ok "hub: one member is not a shared hub" $x n
on m3 sync --quiet --publish github.com/o/hub; ok "hub: second member syncs" $? 0
ok "hub: files go under the member's login" "$(git -C "$HB" show "main:$HK/@alice/CORE.md"):$(git -C "$HB" show "main:$HK/@bob/CORE.md")" "alice knows:bob knows"
ok "hub: identity is namespaced too" "$(git -C "$HB" show main:identity/@alice/IDENTITY.md)" alice
ok "hub: nothing outside the layout" "$(git -C "$HB" ls-tree -r --name-only main | grep -vE '^(README\.md|contacts\.md|identity/@|projects/.*/@)' | wc -l | tr -d ' ')" 0
ok "hub: both are in the contact book" "$(git -C "$HB" show main:contacts.md | grep -cE '^\| (alice|bob) \|')" 2
on m1 sync --quiet
ok "hub: another member's memory lies beside the own, the profile does not" "$(rd m1 "$HK/CORE.md"):$(cat "$(data m1)/$HK/@bob/CORE.md"):$(test -e "$(data m1)/identity/@bob"; echo $?)" "alice knows:bob knows:1"
on m2 sync --quiet
ok "hub: the member's other machine gets it" "$(rd m2 "$HK/CORE.md"):$(rd m2 identity/IDENTITY.md):$(rd m2 "$HK/_tasks/t1.md" | wc -l | tr -d ' ')" "alice knows:alice:1"
rm "$(at m1 "$HK/_tasks/t1.md")"; on m1 sync --quiet; on m2 sync --quiet
ok "hub: a deletion travels inside the namespace" "$(exists m2 "$HK/_tasks/t1.md"):$(git -C "$HB" show "main:$HK/@bob/CORE.md")" "1:bob knows"
# --- the index counts other members' open tasks ---
mk m3 "$HK/_tasks/bobs.md" "$(printf '## 2026-01-02T00:00:00Z-bbbb open s:2\nbob goal')"; on m3 sync --quiet; on m1 sync --quiet
case "$(cd "$HR" && on m1 state)" in *"Others' memory of this project"*"bob (20"*"open tasks: 1)"*) r=y ;; *) r=n ;; esac; ok "hub: the index counts another member's tasks" $r y
case "$(cd "$HR" && on m1 state --all)" in *"bob:"*"bobs ["*"bob goal"*) r=y ;; *) r=n ;; esac; ok "hub: state --all lists them" $r y
# --- search adds what other members wrote, and not the user's own a second time ---
mk m3 "$HK/CORE.md" "bob knows the zebra crossing"; on m3 sync --quiet; on m1 sync --quiet
r=$(cd "$HR" && PATH="$(dirname "$(command -v bash)"):/usr/bin:/bin" on m1 search --here zebra 2>/dev/null)
case "$r" in *"other members"*"@bob/CORE.md"*zebra*) x=y ;; *) x=n ;; esac; ok "hub: search finds another member's text" $x y
case "$(cd "$HR" && on m1 search --here alice 2>/dev/null)" in *"other members"*"@alice"*) x=y ;; *) x=n ;; esac; ok "hub: own namespace is not searched twice" $x n
r=$(cd "$T" && PATH="$(dirname "$(command -v bash)"):/usr/bin:/bin" on m1 search zebra 2>/dev/null)
ok "hub: another member's text is not shown as the user's own" "$(grep -c "$(data m1)/$HK/@bob" <<< "$r"):$(grep -c '@bob/CORE.md' <<< "$r")" "0:1"
r=$(cd "$T" && MEMORY_3LAYER_SCOPE=github.com/o/ PATH="$(dirname "$(command -v bash)"):/usr/bin:/bin" on m1 search zebra 2>/dev/null)
case "$r" in *"@bob/CORE.md"*) x=y ;; *) x=n ;; esac; ok "hub: a scope keeps other members' text of its projects" $x y
r=$(cd "$T" && MEMORY_3LAYER_SCOPE=elsewhere/ PATH="$(dirname "$(command -v bash)"):/usr/bin:/bin" on m1 search zebra 2>/dev/null)
case "$r" in *"@bob/CORE.md"*) x=y ;; *) x=n ;; esac; ok "hub: and leaves out the rest" $x n
# --- a hub's search answers for the user's own memory too, and the local providers skip it ---
mkdir -p "$T/fake"; printf '%s\n' '#!/bin/sh' "printf '%s\\n200' '{\"indexed\":null,\"results\":[{\"login\":\"alice\",\"path\":\"$HK/@alice/CORE.md\",\"line\":1,\"kind\":\"core\",\"snippet\":\"own zebra\",\"score\":12.345},{\"login\":\"bob\",\"path\":\"$HK/@bob/CORE.md\",\"line\":1,\"kind\":\"core\",\"snippet\":\"bob zebra\"}]}'" > "$T/fake/curl"; chmod +x "$T/fake/curl"
printf 'tok' | on m1 secret put hubtok >/dev/null; cp "$(conf m1)" "$T/conf.m1"; sed -i.bak "s#^\[storage $HB\]#&\npassword = secret://hubtok#" "$(conf m1)"
r=$(cd "$HR" && PATH="$T/fake:$PATH" MEMORY_3LAYER_SEARCH_URL=file:///search on m1 search --here zebra 2>&1)
case "$r" in *"own memory, search of hub"*"$(at m1 "$HK/CORE.md:1")"$'\t'"12.3 [core] own zebra"*"other members"*"@bob/CORE.md:1"*) x=y ;; *) x=n ;; esac; ok "hub search: own results come first, with paths in the data dir" $x y
case "$r" in *"qmd is not installed"*) x=y ;; *) x=n ;; esac; ok "hub search: a project it covers is not searched again" $x n
cp "$T/conf.m1" "$(conf m1)"
git -C "$T/hubclone" pull -q origin main 2>/dev/null; on m1 hub contact rm "$T/hubclone" bob >/dev/null
ok "hub: contact rm takes the row out" "$(grep -c '^| bob |' "$T/hubclone/contacts.md"):$(grep -c '^| alice |' "$T/hubclone/contacts.md")" "0:1"
git -C "$T/hubclone" reset -q --hard origin/main
# --- a machine with another default learns the hub's projects ---
mkdir -p "$T/m4"; on m4 sync init "$(bare other)" >/dev/null; on m4 sync --quiet; ok "an empty storage is not a refusal" $? 0; on m4 hub add team "$HB" --login alice >/dev/null
on m4 sync --quiet
ok "hub: a project found in a hub is kept there" "$(rd m4 "$HK/CORE.md"):$(grep -c "^\[project github.com/o/hub\]" "$(conf m4)")" "alice knows:1"
on m4 sync --quiet; ok "hub: the rule is written once" "$(grep -c "^\[project github.com/o/hub\]" "$(conf m4)")" 1
sed -i.bak '/^login/d' "$(conf m3)"; on m3 sync --quiet 2>/dev/null; ok "hub: no login, no sync" $? 1

# --- a refused push is shown and not repeated until something changes ---
printf '#!/bin/sh\necho "memory-3layer: over the limit" >&2\nexit 1\n' > "$HB/hooks/pre-receive"; chmod +x "$HB/hooks/pre-receive"
mk m1 "$HK/CORE.md" "alice knows more"
case "$(on m1 sync 2>&1)" in *"memory-3layer: over the limit"*) r=y ;; *) r=n ;; esac; ok "refused: the server's line is shown" $r y
rm "$HB/hooks/pre-receive"
case "$(on m1 sync 2>&1)" in *"nothing changed since"*) r=y ;; *) r=n ;; esac; ok "refused: not repeated" $r y
mk m1 "$HK/CORE.md" "alice knows even more"; on m1 sync --quiet
ok "refused: a change is sent again" "$(git -C "$HB" show "main:$HK/@alice/CORE.md")" "alice knows even more"
# A file over the storage's limit is held back after the refusal, and the rest is sent.
printf '#!/bin/sh\nwhile read o n r; do for c in $(git rev-list "$n" --not --all); do git ls-tree -r --name-only "$c" | grep -q big.txt && { echo "file too large" >&2; exit 1; }; done; done\nexit 0\n' > "$HB/hooks/pre-receive"; chmod +x "$HB/hooks/pre-receive"
mk m1 "$HK/_tasks/x.files/big.txt" "$(printf '%0300d' 0)"; mk m1 "$HK/CORE.md" "alice after big"
export MEMORY_3LAYER_FILE_BYTES=200
on m1 sync >/dev/null 2>&1; mk m1 "$HK/CORE.md" "alice after big 2"; on m1 sync >/dev/null 2>&1; on m1 sync >/dev/null 2>&1
ok "too large: the rest is sent" "$?:$(git -C "$HB" show "main:$HK/@alice/CORE.md")" "0:alice after big 2"
ok "too large: the file stays here" "$(test -s "$(at m1 "$HK/_tasks/x.files/big.txt")"; echo $?)" 0
case "$(on m1 sync status)" in *"over its size limit"*big.txt*) r=y ;; *) r=n ;; esac; ok "too large: status names it" $r y
rm "$(at m1 "$HK/_tasks/x.files/big.txt")"; on m1 sync --quiet
# The same file deleted before the next sync is still in the commits not sent.
mk m1 "$HK/_tasks/x.files/big.txt" "$(printf '%0301d' 0)"; mk m1 "$HK/CORE.md" "alice after big 3"
on m1 sync >/dev/null 2>&1; on m1 sync --pull >/dev/null 2>&1
case "$(on m1 sync status)" in *"push refused"*) r=y ;; *) r=n ;; esac; ok "too large: a pull does not hide the refusal" $r y
rm "$(at m1 "$HK/_tasks/x.files/big.txt")"; on m1 sync >/dev/null 2>&1
ok "too large: deleted before it was sent, the rest is sent" "$?:$(git -C "$HB" show "main:$HK/@alice/CORE.md")" "0:alice after big 3"
unset MEMORY_3LAYER_FILE_BYTES; rm "$HB/hooks/pre-receive"

# --- tick ---
waitsync() { local i; for i in $(seq 1 50); do [[ -z "$(find "$T/$1" -name '*.lock' 2>/dev/null)" ]] && return; sleep 0.1; done; }
stamp_time() { stat -c %Y "$TL" 2>/dev/null || stat -f %m "$TL"; }
TS=$(bare tick); TK=projects/github.com/o/tick; TL="$T/ta/.local/state/memory-3layer/last-sync"
mkdir -p "$T/ta" "$T/tn"; mkdir -p "$(dirname "$(conf ta)")"; printf 'default = %s\n' "$TS" > "$(conf ta)"
pushed() { git -C "$TS" log --oneline 2>/dev/null | wc -l | tr -d ' '; }
on tn sync tick; ok "tick: no storage does nothing" "$?:$(test -e "$T/tn/.local/state/memory-3layer/storages"; echo $?)" "0:1"
mk ta "$TK/CORE.md" "one"
on ta sync tick; sleep 0.3; waitsync ta
ok "tick: first run syncs" "$(pushed)" 1
sleep 1.1; mk ta "$TK/CORE.md" "two"
on ta sync tick 3600; sleep 0.3; waitsync ta
ok "tick: a recent sync holds it back" "$(pushed)" 1
on ta sync tick; sleep 0.3; waitsync ta
ok "tick: a change goes out" "$(pushed)" 2
sleep 1.1; on ta sync tick; sleep 0.3; waitsync ta; before=$(stamp_time); sleep 1.1
on ta sync tick; sleep 0.2
ok "tick: nothing changed, nothing runs" "$(stamp_time)" "$before"
MEMORY_3LAYER_TICK_SECONDS=0 on ta sync tick; sleep 0.3; waitsync ta
case "$(stamp_time)" in "$before") r=n ;; *) r=y ;; esac; ok "tick: runs anyway when the period is over" $r y
ok "tick: prints nothing" "$(on ta sync tick 2>&1)" ""
sleep 0.3; waitsync ta

# --- secrets travel encrypted ---
if command -v gpg >/dev/null; then
  mkdir -p "$T/s1" "$T/s2"
  # The identity storage is a plain repository, the project's is a hub.
  SS=$(bare sec); SP=$(bare secproj); KS=github.com/o/sec
  git clone -q "$SP" "$T/secclone" 2>/dev/null; on s1 hub init "$T/secclone" >/dev/null; git -C "$T/secclone" push -q origin main
  for m in s1 s2; do
    mkdir -p "$(dirname "$(conf $m)")"
    printf 'default = none\nidentity = %s\n\n[project %s]\ndefault = %s\n\n[storage %s]\nlogin = alice\n' "$SS" "$KS" "$SP" "$SP" > "$(conf $m)"
  done
  sec() { local m=$1; shift; HOME="$T/$m" MEMORY_3LAYER_KEY=$KS bash "$BIN" secret "$@"; }
  val() { cat "$T/$1/.local/share/memory-3layer-secrets/$2" 2>/dev/null; }
  mk s1 identity/IDENTITY.md "me"; mk s1 "projects/$KS/CORE.md" "core"
  on s1 sync --quiet
  printf 'user-value' | sec s1 put mine >/dev/null
  printf 'proj-value' | sec s1 put api --project >/dev/null
  ok "secrets: a project's secret comes before the user's" "$(printf 'x' | sec s1 put api >/dev/null; sec s1 run V=api -- sh -c 'printf %s "$V"'; sec s1 rm api)" proj-value
  on s1 sync --quiet
  ok "secrets: nothing is sent without a password" "$(git -C "$SS" ls-tree -r --name-only main | grep -c _secrets)" 0
  printf 'pass one' | sec s1 sync on "$SS" >/dev/null; printf 'pass two' | sec s1 sync on "$SP" >/dev/null
  on s1 sync --quiet
  ok "secrets: the user's goes to the identity storage" "$(git -C "$SS" ls-tree -r --name-only main | grep _secrets)" "identity/_secrets/mine.gpg"
  ok "secrets: the project's goes to its storage" "$(git -C "$SP" ls-tree -r --name-only main | grep _secrets)" "projects/$KS/@alice/_secrets/api.gpg"
  ok "secrets: the storage holds no value" "$(git -C "$SS" show main:identity/_secrets/mine.gpg | grep -c user-value)" 0
  h=$(git -C "$SS" rev-parse main); on s1 sync --quiet
  ok "secrets: an unchanged secret is not sent again" "$(git -C "$SS" rev-parse main)" "$h"
  case "$(on s2 sync 2>&1)" in *"secret sync on $SS"*) r=y ;; *) r=n ;; esac; ok "secrets: a new machine is told to give the password" $r y
  printf 'wrong' | sec s2 sync on "$SS" >/dev/null
  case "$(on s2 sync 2>&1)" in *"does not open"*) r=y ;; *) r=n ;; esac; ok "secrets: a wrong password is reported" $r y
  printf 'pass one' | sec s2 sync on "$SS" >/dev/null; printf 'pass two' | sec s2 sync on "$SP" >/dev/null
  on s2 sync --quiet
  ok "secrets: the user's secret arrives" "$(val s2 mine)" user-value
  ok "secrets: the project's secret arrives" "$(val s2 ".projects/$KS/api")" proj-value
  sleep 1; printf 'user-value-2' | sec s2 put mine >/dev/null; on s2 sync --quiet; on s1 sync --quiet
  ok "secrets: a change travels back" "$(val s1 mine)" user-value-2
  sec s1 rm api --project; on s1 sync --quiet; on s2 sync --quiet
  ok "secrets: a deletion travels" "$(val s2 ".projects/$KS/api")" ""
  ok "secrets: the other secret stays" "$(val s2 mine)" user-value-2
fi

# --- memory that goes to no storage, and nothing said so (16.12) ---
U=$(bare unrouted); KO=github.com/o/old; KN=github.com/o/new
repo() { mkdir -p "$T/$1"; git -C "$T/$1" init -q; git -C "$T/$1" remote add origin "git@github.com:$2.git"; }
ctx() { (cd "$T/$2" && HOME="$T/$1" bash "$BIN" context </dev/null); }
mkdir -p "$(dirname "$(conf u)")"
printf 'default = none\n[project %s]\ndefault = %s\n[project "o/broken]\ndefault = %s\n' "$KO" "$U" "$U" > "$(conf u)"
mk u "projects/$KO/CORE.md" v1; mk u projects/github.com/o/lone/CORE.md x
on u sync --quiet 2>/dev/null
on u rekey "$KO" "$KN" >/dev/null
ok "rekey: the storage rule follows the key" "$(grep -c "^\[project $KN\]" "$(conf u)"):$(grep -c "^\[project $KO\]" "$(conf u)")" "1:0"
mk u "projects/$KN/CORE.md" v2; on u sync --quiet 2>/dev/null
ok "rekey: memory under the new key is synced" "$(git -C "$U" show "main:projects/$KN/CORE.md")" v2
r=$(on u sync status 2>&1)
case "$r" in *"not synced: github.com/o/lone"*) x=y ;; *) x=n ;; esac; ok "status: names a project that goes to no storage" $x y
case "$r" in *"not synced: $KN"*) x=y ;; *) x=n ;; esac; ok "status: not a project that has a rule" $x n
case "$r" in *"bad project key"*broken*) x=y ;; *) x=n ;; esac; ok "status: a broken [project] section is reported" $x y
repo ulone o/lone
case "$(ctx u ulone)" in *"goes to no storage"*) x=y ;; *) x=n ;; esac; ok "no route: the session on that project is told" $x y
printf '[project github.com/o/lone]\ndefault = none\n' >> "$(conf u)"
case "$(ctx u ulone)$(on u sync status 2>&1)" in *"goes to no storage"*|*"not synced: github.com/o/lone"*) x=y ;; *) x=n ;; esac; ok "no route: none set for the project is a decision" $x n
# The rule stayed on the old key, as it does on a machine that only received the alias.
U2=$(bare oldkey); mkdir -p "$(dirname "$(conf u3)")" "$(dirname "$(conf u2)")"
printf 'default = %s\n' "$U2" > "$(conf u3)"; mk u3 "projects/$KO/CORE.md" old; on u3 sync --quiet
printf 'default = none\n[project %s]\ndefault = %s\n' "$KO" "$U2" > "$(conf u2)"
mk u2 "projects/$KN/CORE.md" new; printf '%s\t%s\n' "$KO" "$KN" > "$(at u2 "aliases.tsv")"
on u2 sync --quiet
repo unew o/new
case "$(ctx u2 unew)" in *"SYNC ROUTE"*"under its old key $KO"*) x=y ;; *) x=n ;; esac; ok "old key: the session hears where its memory was left" $x y
case "$(on u2 sync status 2>&1)" in *"[project $KO] is a rule for an old key"*) x=y ;; *) x=n ;; esac; ok "old key: status names the rule" $x y
case "$(on u2 sync status 2>&1)" in *"left over: projects/$KO"*) x=y ;; *) x=n ;; esac; ok "old key: its folder is a leftover, not an unsynced project" $x y
# git prints a non-ASCII file name quoted unless told not to.
mk m1 "$HK/_tasks/t1.files/груз.txt" cargo; on m1 sync --quiet; on m2 sync --quiet
ok "hub: a non-ASCII file name arrives" "$(rd m2 "$HK/_tasks/t1.files/груз.txt")" cargo

# --- areas: memory for something that is no repository ---
AH=$(bare areahub); git clone -q "$AH" "$T/areaclone" 2>/dev/null
on m1 hub init "$T/areaclone" --space hub.example/alice >/dev/null; on m1 hub upgrade "$T/areaclone" --search https://hub.example/s >/dev/null
git -C "$T/areaclone" push -q origin main
ok "area: the hub names its space, and an upgrade keeps it" "$(git -C "$AH" show main:README.md | grep -c '^space: hub.example/alice$')" 1
mkdir -p "$T/ar1" "$T/ar2" "$T/ar3"
for m in ar1 ar2; do on $m sync init "$(bare "other-$m")" >/dev/null; on $m hub add mine "$AH" --login alice >/dev/null; done
on ar1 project new culture >/dev/null 2>&1; ok "area: a hub never synced is not guessed at" $? 2
on ar1 sync --quiet; on ar2 sync --quiet
AK=projects/hub.example/alice/culture; 
on ar1 project new culture >/dev/null; ok "area: created" "$?:$(exists ar1 "$AK/CORE.md")" 0:0
AD="$(at ar1 "$AK")"
echo mine >> "$AD/CORE.md"; on ar1 project new culture >/dev/null; ok "area: a second time changes nothing" "$?:$(tail -1 "$AD/CORE.md")" 0:mine
mkdir -p "$AD/_files/films"; echo "Stalker" > "$AD/_files/films/seen.md"; head -c 1100000 /dev/zero | tr '\0' a > "$AD/_files/big.txt"
ok "area: a session in its directory has its key" "$(cd "$AD/_files/films" && on ar1 key)" hub.example/alice/culture
git init -q "$AD/_files/repo"; git -C "$AD/_files/repo" remote add origin git@github.com:o/inner.git
ok "area: a repository inside keeps its own key" "$(cd "$AD/_files/repo" && on ar1 key)" github.com/o/inner
rm -rf "$AD/_files/repo"
(cd "$AD" && echo goal | on ar1 task open first >/dev/null)
on ar1 sync --quiet 2>/dev/null; on ar2 sync --quiet
ok "area: its files and tasks reach the other machine" "$(rd ar2 "$AK/_files/films/seen.md"):$(exists ar2 "$AK/_tasks/first.md")" Stalker:0
ok "area: a large file stays, before any push is refused" "$(exists ar1 "$AK/_files/big.txt"):$(git -C "$AH" log --all --format= --name-only | grep -c big.txt)" 0:0
case "$(on ar1 sync status)" in *big.txt*) x=y ;; *) x=n ;; esac; ok "area: status names the large file" $x y
ok "area: nothing of it in the default storage" "$(git -C "$T/other-ar1.git" log --all --format= --name-only | grep -c culture)" 0
rm "$AD/_files/films/seen.md"; on ar1 sync --quiet 2>/dev/null; on ar2 sync --quiet
ok "area: a deleted file goes on the other machine too" "$(exists ar2 "$AK/_files/films/seen.md")" 1
on ar1 hub add second "$HB" --login alice >/dev/null; on ar1 sync --quiet 2>/dev/null
on ar1 project new books >/dev/null 2>&1; ok "area: several hubs, the user is asked" "$?:$(find "$(data ar1)" -name books | wc -l | tr -d ' ')" 2:0
on ar1 project new books --hub hub.example/alice >/dev/null; ok "area: --hub names one" "$(exists ar1 projects/hub.example/alice/books/CORE.md)" 0
mkdir -p "$T/hn/.config/memory-3layer"; printf '[storage %s]\nlogin = alice\npassword = secret://hub-memory\n' "$AH" > "$(conf hn)"
on hn hub add memory "$HB" --login alice >/dev/null 2>&1; ok "hub: a name that holds another hub's token is not taken over" "$?:$(grep -c '^\[storage' "$(conf hn)")" 1:1

# --- memory as version 9 kept it, without the author's name in the path ---
UP=$(bare up); UK=projects/github.com/u/r; U="$(data up1)"; ST="$T/up1/.local/state/memory-3layer/storages"
rec() { printf '## 2026-01-0%sT00:00:00Z-%s note s:1\n%s\n' "$1" "$2" "$3"; }
mkdir -p "$U/$UK/_tasks/t.files/@x" "$U/identity"; echo me > "$U/identity/IDENTITY.md"; echo core > "$U/$UK/CORE.md"
echo f > "$U/$UK/_tasks/t.files/@x/f.md"; rec 1 aaaa one > "$U/$UK/_tasks/t.md"
on up1 sync init "$UP" >/dev/null; on up1 sync --quiet 2>/dev/null
ok "from 9: every file is under the author" "$(cd "$U" && find . -type f | LC_ALL=C sort | tr '\n' ' ')" \
  "./.me ./identity/@tester/IDENTITY.md ./$UK/@tester/CORE.md ./$UK/@tester/_tasks/t.files/@x/f.md ./$UK/@tester/_tasks/t.md "
ok "from 9: the storage keeps its paths" "$(git -C "$UP" ls-tree -r --name-only main | grep -c "^$UK/CORE.md$\|^$UK/_tasks/t.files/@x/f.md$")" 2
# A client of 9 left on the machine writes its own way again.
mkdir -p "$U/$UK/_tasks"; echo core > "$U/$UK/CORE.md"; { rec 1 aaaa one; rec 2 bbbb two; } > "$U/$UK/_tasks/t.md"; echo old > "$U/$UK/x.md"; echo new > "$U/$UK/@tester/x.md"

on up1 sync --quiet 2>/dev/null
ok "from 9: what it wrote since is taken in" "$(grep -c '^## ' "$U/$UK/@tester/_tasks/t.md"):$(cat "$U/$UK/@tester/x.md"):$(cat "$U/$UK/@tester/superseded/conflict-version-9/x.md"):$(ls -A "$U/$UK")" "2:new:old:@tester"
ok "from 9: its sync has no place to start" "$(mkdir -p "${ST%/*}/stores/x" 2>/dev/null; echo $?):$(ls "$ST" | grep -c seen)" 1:1
rm "$U/$UK/@tester/CORE.md"; on up1 sync --quiet 2>/dev/null
ok "from 9: a deletion still reaches the storage" "$(git -C "$UP" cat-file -e "main:$UK/CORE.md" 2>/dev/null; echo $?)" 128

echo; [[ $fail -eq 0 ]] && echo "all $n passed" || echo "FAILED"
exit $fail
