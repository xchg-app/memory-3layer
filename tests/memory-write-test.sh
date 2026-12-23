#!/usr/bin/env bash
# Tests for `write`: one project's memory in several hubs, by levels. Machines are temp
# HOMEs, hubs are temp bare repositories. No real data, no network.
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$REPO/bin/memory-3layer"
T=$(cd "$(mktemp -d)" && pwd -P)
cleanup() { local i; for i in $(seq 1 50); do [[ -z "$(find "$T" -name '*.lock' 2>/dev/null)" ]] && break; sleep 0.2; done; rm -rf "$T"; }
trap cleanup EXIT
unset MEMORY_3LAYER_HOME MEMORY_3LAYER_SECRETS MEMORY_3LAYER_CONFIG XDG_DATA_HOME XDG_CONFIG_HOME XDG_STATE_HOME CLAUDE_HOME
export USER=alice
fail=0; n=0
ok() { n=$((n+1)); if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fail=1; fi; }
has() { case "$2" in *"$3"*) ok "$1" y y ;; *) ok "$1" "$2" "...$3..." ;; esac; }
on() { local m=$1; shift; HOME="$T/$m" bash "$BIN" "$@"; }
conf() { printf '%s/%s/.config/memory-3layer/storage.conf' "$T" "$1"; }
KEY=github.com/o/r; P=projects/$KEY
f() { printf '%s/%s/.local/share/memory-3layer/%s/@alice/%s' "$T" "$1" "$P" "$2"; }
mk() { mkdir -p "$(dirname "$(f "$1" "$2")")"; printf '%s\n' "$3" > "$(f "$1" "$2")"; }
hub() { # hub <name>: an empty memory hub
  git init -q --bare -b main "$T/$1.git"; git clone -q "$T/$1.git" "$T/$1.init" 2>/dev/null
  on init hub init "$T/$1.init" >/dev/null; git -C "$T/$1.init" push -q origin main
}
inhub() { git -C "$T/$1.git" ls-tree -r --name-only main "$P/@alice" | sed "s#^$P/@alice/##" | tr '\n' ' '; }
join() { mkdir -p "$(dirname "$(conf "$1")")"; printf 'default = none\n[storage %s]\nlogin = alice\n[storage %s]\nlogin = alice\n' "$T/own.git" "$T/team.git" > "$(conf "$1")"; }
rule() { printf '[project %s]\n%s\n' "$KEY" "$2" >> "$(conf "$1")"; }

mkdir -p "$T"/{init,a,b,c,d,e}; hub own; hub team
# The team hub has another member.
printf '| bob | bob |  |  |\n' >> "$T/team.init/contacts.md"; git -C "$T/team.init" add -A
grep -q '^|-' "$T/team.init/contacts.md" || printf '# Contacts\n\n| login | name | aliases | contact |\n|---|---|---|---|\n| bob | bob |  |  |\n' > "$T/team.init/contacts.md"
git -C "$T/team.init" -c user.name=t -c user.email=t@t commit -qam bob; git -C "$T/team.init" push -q origin main

join a; rule a "write = $T/own.git all
write = $T/team.git"
mk a CORE.md "$(printf 'one\n\n\n\n\nend')"
mk a CORE.log.2026-01.md log; mk a CORE.archive.2026-01.md arc; mk a _files/list.md list
mk a _tasks/t1.md "## 2026-01-01T00:00:00Z-aaaa open s:1"
mk a _tasks/archive/2026-01/t0.md "## 2026-01-01T00:00:00Z-bbbb open s:1"
on a sync --quiet; ok "two hubs: sync succeeds" $? 0
ok "a shared hub gets nothing before the user's word" "$(inhub team 2>/dev/null)" ""
git init -q "$T/repo"; git -C "$T/repo" remote add origin git@github.com:o/r.git
has "the session is told what waits" "$(cd "$T/repo" && on a context </dev/null)" "files by level: core 1."
has "and so is the user" "$(on a sync status)" "sync --publish $KEY"
on a sync --quiet --publish "$KEY"
ok "all: the hub has every level" "$(inhub own)" "CORE.archive.2026-01.md CORE.log.2026-01.md CORE.md _files/list.md _tasks/archive/2026-01/t0.md _tasks/t1.md "
ok "no level: only CORE.md is published" "$(inhub team)" "CORE.md "
has "route names the hubs of a level" "$(on a sync route "$KEY" | grep '^core')" "own.git $T/team.git"
ok "route: a level only one hub gets" "$(on a sync route "$KEY" | grep '^tasks' | tr -s ' ')" "tasks $T/own.git"

# A machine with both hubs and no rules learns both, and a shared hub gets no more than it had.
join b; on b sync --quiet
ok "learned: the memory is whole" "$(cat "$(f b _tasks/t1.md)" 2>/dev/null | wc -l | tr -d ' ')" 1
ok "learned: levels per hub" "$(grep '^write' "$(conf b)" | sed "s#$T/##" | sort | tr '\n' ';')" "write = own.git all;write = team.git core;"
mk b _tasks/t2.md "## 2026-01-02T00:00:00Z-cccc open s:2"; on b sync --quiet
ok "learned: a new journal stays out of the shared hub" "$(inhub team)" "CORE.md "

# An edit made on one machine reaches the other through either hub and settles in both.
sed -i.bak 's/^one$/two/' "$(f b CORE.md)"; rm -f "$(f b CORE.md).bak"; on b sync --quiet
sed -i.bak 's/^end$/fin/' "$(f a CORE.md)"; rm -f "$(f a CORE.md).bak"; on a sync --quiet; on b sync --quiet; on a sync --quiet
ok "edits in different places merge on both machines" "$(tr -d '\n' < "$(f a CORE.md)"):$(tr -d '\n' < "$(f b CORE.md)")" "twofin:twofin"
ok "and both hubs agree" "$(git -C "$T/own.git" rev-parse "main:$P/@alice/CORE.md")" "$(git -C "$T/team.git" rev-parse "main:$P/@alice/CORE.md")"
ok "with no conflict copies" "$(find "$T/a" "$T/b" -path '*superseded*' -type f | wc -l | tr -d ' ')" 0

# The same line on both: neither hub gets the second version until it is merged.
sed -i.bak 's/^two$/from b/' "$(f b CORE.md)"; sed -i.bak 's/^two$/from a/' "$(f a CORE.md)"; rm -f "$(f a CORE.md).bak" "$(f b CORE.md).bak"
printf 'part b\n' >> "$(f b CORE.archive.2026-01.md)"; printf 'part a\n' >> "$(f a CORE.archive.2026-01.md)"
on b sync --quiet; on a sync --quiet 2>/dev/null; on a sync --quiet
core() { git -C "$T/$1.git" show "main:$P/@alice/CORE.md" | head -1; }
ok "disputed: both hubs keep the first version" "$(core own):$(core team):$(head -1 "$(f a CORE.md)")" "from b:from b:from a"
ok "disputed: one copy, not one per hub" "$(find "$T/a" -path '*superseded/conflict-*' -type f | wc -l | tr -d ' ')" 1
ok "archives: both parts are kept" "$(sort "$(f a CORE.archive.2026-01.md)" | tr '\n' ' ')" "arc part a part b "
sed -i.bak 's/^from a$/merged/' "$(f a CORE.md)"; rm -rf "$(f a CORE.md).bak" "$(f a superseded)"; on a sync --quiet; on b sync --quiet
ok "merged: it reaches both hubs and the other machine" "$(core own):$(core team):$(head -1 "$(f b CORE.md)")" "merged:merged:merged"

# A narrower level is not a deletion.
sed -i.bak "s#^write = .*own.git all#write = $T/own.git core#" "$(conf a)"; on a sync --quiet; on b sync --quiet
ok "narrower level: nothing is deleted" "$(inhub own | wc -w | tr -d ' '):$(test -e "$(f b _tasks/t1.md)"; echo $?):$(test -e "$(f a _tasks/t1.md)"; echo $?)" "7:0:0"
r=$(on a sync status); has "status: what stayed there" "$r" "6 files there are of levels"
has "status: no hub has it whole" "$r" "not whole: no write line of [project $KEY]"
has "the session is told too" "$(cd "$T/repo" && on a context </dev/null)" "gets only a part of this memory"
has "the session knows what the shared hub gets" "$(cd "$T/repo" && on b state)" "a part of this project's memory (core)"

# Mistakes send less, never more.
join c; rule c "write = $T/own.git al"; mk c CORE.md x; mk c _tasks/x.md "## 2026-01-03T00:00:00Z-dddd open s:3"
r=$(on c sync route "$KEY" 2>&1); has "an unknown level is named" "$r" "unknown level"
ok "and sends nothing" "$(grep -c "own.git" <<< "$r")" 0
join d; rule d "write = none"; ok "none: written nowhere" "$(on d sync route "$KEY" | grep -v ^identity | awk '{print $2}' | sort -u)" none
# The rules of before keep their meaning.
join e; rule e "default = $T/own.git"; ok "an old rule still sends everything" "$(on e sync route "$KEY" | grep -v ^identity | awk '{print $2}' | sort -u)" "$T/own.git"

# A hub added later, with an old copy: nothing is overwritten, and what comes back is named.
mkdir -p "$T"/{g,h}; join g; rule g "write = $T/own.git all"; on g sync --quiet
hub old; printf '[storage %s]\nlogin = alice\n[project %s]\nwrite = %s all\n' "$T/old.git" "$KEY" "$T/old.git" > "$T/old.conf"
mkdir -p "$(dirname "$(conf h)")"; cp "$T/old.conf" "$(conf h)"; mk h CORE.md ancient; mk h notes.md "deleted long ago"; on h sync --quiet
cat "$T/old.conf" >> "$(conf g)"; on g sync --quiet 2>/dev/null
ok "old hub: neither side is overwritten" "$(head -1 "$(f g CORE.md)"):$(git -C "$T/old.git" show "main:$P/@alice/CORE.md")" "merged:ancient"
has "old hub: what came back is named" "$(cat "$T"/g/.local/state/memory-3layer/notices/*)" "brought 1 files this machine did not have: notes.md"

echo; [[ $fail -eq 0 ]] && echo "all $n passed" || echo "FAILED"
exit $fail
