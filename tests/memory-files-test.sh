#!/usr/bin/env bash
# Tests for projects without code: their files in one repository per space. Machines are temp
# HOMEs, hubs and repositories are temp and local. No real data, no network.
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
export GIT_CONFIG_NOSYSTEM=1
F() { printf '%s/%s/xchg/files/hub.example/alice/%s' "$T" "$1" "$2"; }
mem() { printf '%s/%s/.local/share/memory-3layer/projects/hub.example/alice/%s/@alice/%s' "$T" "$1" "$2" "$3"; }
log() { git -C "$(F "$1" .)" log --all --format= --name-only | sort -u | tr '\n' ' '; }
mkdir -p "$T"/{init,a,b}
git init -q --bare -b main "$T/hub.git"; git clone -q "$T/hub.git" "$T/clone" 2>/dev/null
on init hub init "$T/clone" --space hub.example/alice >/dev/null; git -C "$T/clone" push -q origin main
for m in a b; do mkdir -p "$(dirname "$(conf $m)")"; printf 'default = none\nidentity = %s\n[storage %s]\nlogin = alice\n' "$T/hub.git" "$T/hub.git" > "$(conf $m)"; on $m sync --quiet; done

r=$(on a project new culture); has "new: says where to work" "$r" "open sessions here: $T/a/xchg/files/hub.example/alice/culture"
has "new: memory begins with a brief" "$(cat "$(mem a culture CORE.md)")" 'Project "culture", not set up yet'
mkdir -p "$(F a culture)/films"; echo Stalker > "$(F a culture)/films/seen.md"
ok "key: from any directory of the project" "$(cd "$(F a culture)/films" && on a key)" hub.example/alice/culture
on a project new books >/dev/null; ok "key: two projects of one repository" "$(cd "$(F a books)" && on a key)" hub.example/alice/books
git init -q "$(F a culture)/lib"; git -C "$(F a culture)/lib" remote add origin git@github.com:o/lib.git
ok "key: a repository inside keeps its own" "$(cd "$(F a culture)/lib" && on a key)" github.com/o/lib
echo x > "$(F a culture)/lib/x"; git -C "$(F a culture)/lib" add x; git -C "$(F a culture)/lib" -c user.name=t -c user.email=t@t commit -qm x
echo "key ghp_$(printf 'a%.0s' $(seq 1 36))" > "$(F a culture)/token.txt"
on a sync --quiet 2>/dev/null
ok "commit: files, without a secret and a repository inside" "$(log a)" "culture/films/seen.md "
c=$(cd "$(F a culture)" && on a context </dev/null)
has "session: where the files are" "$c" "The files of this project are in $T/a/xchg/files/hub.example/alice/culture/"
has "session: what was not committed" "$c" "culture/token.txt: there is a secret in it"
rm "$(F a culture)/token.txt"; on a sync --quiet; ok "nowhere to send is no failure" $? 0
has "status: they are only here" "$(on a sync status)" "on this machine only"

# Sent to a repository, and taken from it on another machine.
git init -q --bare -b main "$T/files.git"
on a project sync "https://u:p@h/x.git" >/dev/null 2>&1; ok "sync: no password in the address" $? 2
on a project sync "$T/files.git" >/dev/null; on a sync --quiet
ok "sync: sent" "$(git -C "$T/files.git" show main:culture/films/seen.md)" Stalker
on b sync --quiet
ok "sync: the other machine gets files and memory by itself" "$(cat "$(F b culture)/films/seen.md"):$(test -f "$(mem b culture CORE.md)"; echo $?)" Stalker:0
echo Mirror >> "$(F b culture)/films/seen.md"; rm -f "$(F b culture)/none"; on b sync --quiet; on a sync --quiet
ok "sync: an edit comes back" "$(tr '\n' ' ' < "$(F a culture)/films/seen.md")" "Stalker Mirror "
echo "from a" > "$(F a culture)/films/seen.md"; echo "from b" > "$(F b culture)/films/seen.md"
on a sync --quiet; on b sync --quiet 2>/dev/null; ok "conflict: reported" $? 1
ok "conflict: the file is as it was, with no marks" "$(cat "$(F b culture)/films/seen.md"):$(git -C "$(F b .)" status --porcelain | wc -l | tr -d ' ')" "from b:0"
has "conflict: the session is told what to run" "$(cd "$(F b culture)" && printf '{"hook_event_name":"PostToolUse","session_id":"s"}' | on b sync tick 9999)" "git merge --allow-unrelated-histories origin/main"
( cd "$(F b .)" && git merge -q --allow-unrelated-histories origin/main >/dev/null 2>&1; on b sync --quiet; printf 'both\n' > culture/films/seen.md; git add -A; git -c user.name=t -c user.email=t@t commit -qm merged )
on b sync --quiet; on a sync --quiet; ok "conflict: merged by hand, it travels" "$(cat "$(F a culture)/films/seen.md")" both
ok "key: on the other machine" "$(cd "$(F b culture)" && on b key)" hub.example/alice/culture
on b key "$(F b .)" >/dev/null 2>&1; ok "key: the root is no project" $? 2
on b project new music >/dev/null; echo Bach > "$(F b music)/m.md"; on b sync --quiet; on a sync --quiet
ok "new on one machine reaches the other" "$(cat "$(F a music)/m.md"):$(on a key "$(F a music)")" Bach:hub.example/alice/music
git clone -q --bare "$T/files.git" "$T/moved.git"; on a project sync "$T/moved.git" >/dev/null; on a sync --quiet; on b sync --quiet
ok "moved: the other machine follows" "$(git -C "$(F b .)" remote get-url origin):$(on b key "$(F b culture)")" "$T/moved.git:hub.example/alice/culture"
echo "only a" > "$(F a culture)/a.md"

# Files kept in _files by 9.2 move out, and nothing there is overwritten.
mkdir -p "$(mem a culture _files)"; echo works > "$(mem a culture _files/works.md)"; echo other > "$(mem a culture _files/a.md)"
on a project new culture >/dev/null 2>&1
ok "_files: moved, a name that is taken stays" "$(cat "$(F a culture)/works.md" "$(F a culture)/a.md" "$(mem a culture _files/a.md)" | tr '\n' ';')" "works;only a;other;"
on a area new x >/dev/null 2>&1; ok "area new names its successor" $? 2

echo; [[ $fail -eq 0 ]] && echo "all $n passed" || echo "FAILED"
exit $fail
