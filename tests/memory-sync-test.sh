#!/usr/bin/env bash
# Tests for sync. Machines are temp HOMEs, storages are temp bare repositories.
# No real data, no network. Fake credentials are assembled at runtime.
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

# --- nothing configured ---
ok "no storage: nothing happens" "$(on a sync --quiet; echo $?)" 0
case "$(on a sync)" in *"No storage configured"*) r=y ;; *) r=n ;; esac; ok "no storage: says so" $r y
case "$(on a context </dev/null)" in *[Ss]ync*) r=y ;; *) r=n ;; esac; ok "no storage: context has no sync note" $r n

# --- first push, second machine starts empty ---
S=$(bare main)
mk a identity/IDENTITY.md "me"
mk a "$K/CORE.md" "$(session 2026-01-01T00:00:00Z 'from a')"
mk a "$K/project.md" "facts"
mk a "$K/SESSION.archive.2026-01.md" "old"
mk a "$K/imported/claude-code/note.md" "native"
on a sync init "$S" >/dev/null
ok "init writes the local file" "$(cat "$(conf a)")" "default = $S"
on a sync init "$S" >/dev/null 2>&1; ok "init won't replace a default" $? 2
on a sync --quiet; ok "first sync succeeds" $? 0
ok "storage holds the file" "$(git -C "$S" show main:$K/project.md)" facts
on b sync init "$S" >/dev/null
on b sync --quiet
ok "empty machine gets identity" "$(rd b identity/IDENTITY.md)" me
ok "empty machine gets L2" "$(rd b "$K/CORE.md" | tail -1)" "from a"
ok "empty machine gets archive" "$(rd b "$K/SESSION.archive.2026-01.md")" old
ok "empty machine gets imported" "$(rd b "$K/imported/claude-code/note.md")" native
on b sync --quiet
ok "storage intact after the empty machine" "$(git -C "$S" show main:$K/project.md)" facts

# --- changes, deletions ---
# The memory directory may be a link to where it really lives.
mv "$(data a)" "$T/a/real"; ln -s "$T/a/real" "$(data a)"
mk a "$K/linked.md" "via a link"; on a sync --quiet; on b sync --quiet
ok "a linked memory directory: changes still travel" "$(rd b "$K/linked.md")" "via a link"
rm "$(data a)"; mv "$T/a/real" "$(data a)"
mk a "$K/project.md" "facts 2"; on a sync --quiet; on b sync --quiet
ok "change travels" "$(rd b "$K/project.md")" "facts 2"
rm "$(at a "$K/SESSION.archive.2026-01.md")"; on a sync --quiet; on b sync --quiet
ok "deletion travels" "$(exists b "$K/SESSION.archive.2026-01.md")" 1
ok "deletion leaves other files" "$(rd b "$K/project.md")" "facts 2"

# Incident 09.11: the base held files this machine never laid out (another client wrote
# it, or the route came later). Their absence is not a deletion.
SB=$(ls -d "$T/b/.local/state/memory-3layer/storages/"*.seen | head -1)
rm "$SB"; rm -rf "$(at b "$K")"; on b sync --quiet
ok "unseen file: not deleted from the storage" "$(git -C "$S" show main:$K/project.md)" "facts 2"
ok "unseen file: laid out instead" "$(rd b "$K/project.md")" "facts 2"

# Many deletions at once are held back until asked for.
for i in $(seq 1 12); do mk a "$K/bulk/$i.md" "$i"; done; on a sync --quiet; on b sync --quiet
rm -rf "$(dirname "$(at b "$K/bulk/7.md")")"; on b sync --quiet 2>/dev/null
ok "mass deletion: storage keeps the files" "$(git -C "$S" show main:$K/bulk/7.md)" 7
ok "mass deletion: files restored here" "$(rd b "$K/bulk/7.md")" 7
rm -rf "$(dirname "$(at b "$K/bulk/7.md")")"; on b sync --quiet --allow-deletes
ok "mass deletion: applied when asked" "$(git -C "$S" cat-file -e main:$K/bulk/7.md 2>/dev/null; echo $?)" 128

# --- merge and conflict ---
printf 'one\ntwo\nthree\nfour\nfive\nsix\nseven\n' > "$(at a "$K/notes.md")"; on a sync --quiet; on b sync --quiet
sed -i.bak 's/one/ONE/' "$(at a "$K/notes.md")"; rm "$(at a "$K/notes.md.bak")"; sed -i.bak 's/seven/SEVEN/' "$(at b "$K/notes.md")"; rm "$(at b "$K/notes.md.bak")"
on a sync --quiet; on b sync --quiet; on a sync --quiet
ok "git merges different parts" "$(sed -n '1p;7p' "$(at a "$K/notes.md")" | tr '\n' ' ')" "ONE SEVEN "
ok "merge reaches both" "$(md5sum < "$(at a "$K/notes.md")")" "$(md5sum < "$(at b "$K/notes.md")")"
session 2026-03-01T00:00:00Z 'newer from a' > "$(at a "$K/CORE.md")"
session 2026-02-01T00:00:00Z 'older from b' > "$(at b "$K/CORE.md")"
on a sync --quiet; on b sync --quiet; on a sync --quiet
ok "conflict: newer keeps the name" "$(rd b "$K/CORE.md" | tail -1)" "newer from a"
ok "conflict: same on the other machine" "$(rd a "$K/CORE.md" | tail -1)" "newer from a"
L=$(find "$(at a "$K/superseded")" -name CORE.md)
ok "conflict: older version kept" "$(tail -1 "$L")" "older from b"
case "$L" in */superseded/conflict-*/CORE.md) r=y ;; *) r="$L" ;; esac; ok "conflict: kept under superseded" "$r" y
case "$(cd "$T" && mkdir -p r && git -C r init -q 2>/dev/null; git -C r remote add origin git@github.com:o/r.git 2>/dev/null; cd r && HOME="$T/a" bash "$BIN" context </dev/null)" in
  *"superseded"*) r=y ;; *) r=n ;; esac; ok "conflict: context tells the agent" $r y

# --- two machines with the same file on their first sync ---
S2=$(bare first)
mk c "$K/x.md" "from c"
HOME="$T/c" bash "$BIN" sync init "$S2" >/dev/null; on c sync --quiet
mkdir -p "$T/d"; mk d "$K/x.md" "from d"; touch -t 202001010000 "$(at d "$K/x.md")"
on d sync init "$S2" >/dev/null; on d sync --quiet
ok "first sync: newer stays" "$(rd d "$K/x.md")" "from c"
ok "first sync: other version kept" "$(cat "$(find "$(at d "$K/superseded")" -name x.md)")" "from d"

# --- routing ---
mkdir -p "$T/e" "$T/f"
P=$(bare personal); W=$(bare work); A=$(bare arch)
K2=projects/gitlab.example.com/t/app
K3=projects/github.com/o/local-only
mk e identity/IDENTITY.md me
mk e "$K/CORE.md" s1; mk e "$K/SESSION.archive.1.md" a1; mk e "$K/project.md" p1
mk e "$K2/CORE.md" s2; mk e "$K2/SESSION.archive.1.md" a2; mk e "$K2/project.md" p2
mk e "$K3/CORE.md" s3
mkdir -p "$(dirname "$(conf e)")"
cat > "$(conf e)" <<X
default = $P
archive = $A   # a comment
[project gitlab.example.com/t/app]
default = $W
[project github.com/o/local-only]
default = none
X
on e sync --quiet; ok "several storages succeed" $? 0
has() { if git -C "$1" cat-file -e "main:$2" 2>/dev/null; then echo 0; else echo 1; fi; }
ok "default takes identity" "$(has "$P" identity/IDENTITY.md)" 0
ok "default takes L2" "$(has "$P" "$K/CORE.md")" 0
ok "layer rule moves an archive" "$(has "$A" "$K/SESSION.archive.1.md")" 0
ok "archive left the default" "$(has "$P" "$K/SESSION.archive.1.md")" 1
ok "project goes to its storage" "$(has "$W" "$K2/CORE.md")" 0
ok "project beats a layer rule" "$(has "$W" "$K2/SESSION.archive.1.md")" 0
ok "work data not in default" "$(has "$P" "$K2/CORE.md")" 1
ok "work data not in layer storage" "$(has "$A" "$K2/SESSION.archive.1.md")" 1
ok "none stays local: default" "$(has "$P" "$K3/CORE.md")" 1
ok "none file still on disk" "$(rd e "$K3/CORE.md")" s3
ok "route: project" "$(on e sync route gitlab.example.com/t/app | sed -n 3p | awk '{print $2}')" "$W"
ok "route: identity is global" "$(on e sync route x/y/z | sed -n 1p | awk '{print $2}')" "$P"

# project + layer is the most specific
cat >> "$(conf e)" <<X
[project github.com/o/r]
session = $W
X
mk e "$K/CORE.md" s1b; on e sync --quiet
ok "project + layer wins" "$(git -C "$W" show main:$K/CORE.md)" s1b
case "$(on e sync status)" in *"routed elsewhere"*) r=y ;; *) r=n ;; esac; ok "status warns about the old storage" $r y
ok "old storage keeps it, no deletion" "$(has "$P" "$K/CORE.md")" 0

# A new machine uses the work storage, but has no rule for one of its projects yet.
mkdir -p "$T/nr"; mkdir -p "$(dirname "$(conf nr)")"
printf 'default = %s\n[project github.com/o/r]\ndefault = %s\n' "$P" "$W" > "$(conf nr)"
on nr sync --quiet
ok "missing route: the project is not laid out" "$(exists nr "$K2/project.md")" 1
mkdir -p "$T/nr2"; git -C "$T/nr2" init -q; git -C "$T/nr2" remote add origin git@gitlab.example.com:t/app.git
case "$(cd "$T/nr2" && HOME="$T/nr" bash "$BIN" context </dev/null)" in *"SYNC ROUTE"*"[project gitlab.example.com/t/app]"*) r=y ;; *) r=n ;; esac
ok "missing route: the session on that project is told" $r y
case "$(cd "$T"; HOME="$T/nr" bash "$BIN" context </dev/null)" in *"SYNC ROUTE"*) r=y ;; *) r=n ;; esac
ok "missing route: other sessions are not" $r n

# --- routing travels, local rule wins ---
S3=$(bare routed); W3=$(bare routedwork)
mkdir -p "$T/g" "$T/h"
mk g routing.conf "default = $S3
[project gitlab.example.com/t/app]
default = $W3"
mk g "$K2/CORE.md" w1; mk g "$K/project.md" p1
mkdir -p "$(dirname "$(conf g)")"; printf 'default = %s\n' "$S3" > "$(conf g)"
on g sync --quiet
ok "routing goes to the default storage" "$(has "$S3" routing.conf)" 0
on h sync init "$S3" >/dev/null; on h sync --quiet
ok "new machine learns routing and pulls the other storage" "$(rd h "$K2/CORE.md")" w1
mkdir -p "$T/i"; mkdir -p "$(dirname "$(conf i)")"
printf 'default = %s\n[project gitlab.example.com/t/app]\ndefault = none\n' "$S3" > "$(conf i)"
on i sync --quiet
ok "local rule beats routing" "$(exists i "$K2/CORE.md")" 1

# --- one storage down doesn't stop the others ---
mkdir -p "$T/j"; G=$(bare good)
mk j "$K/project.md" p; mk j "$K2/project.md" q
mkdir -p "$(dirname "$(conf j)")"
printf 'default = %s\n[project github.com/o/r]\ndefault = %s/gone.git\n' "$G" "$T" > "$(conf j)"
printf 'default = %s/gone.git\n[project gitlab.example.com/t/app]\ndefault = %s\n' "$T" "$G" > "$(conf j)"
on j sync --quiet 2>/dev/null; ok "unreachable storage is reported" $? 1
ok "the other storage still synced" "$(has "$G" "$K2/project.md")" 0
ok "local data untouched" "$(rd j "$K/project.md")" p
case "$(on j sync status)" in *"fail (not found)"*) r=y ;; *) r=n ;; esac; ok "status shows the failed storage" $r y
mkdir -p "$T/r2"; git -C "$T/r2" init -q; git -C "$T/r2" remote add origin git@github.com:o/r.git
case "$(cd "$T/r2" && HOME="$T/j" bash "$BIN" context </dev/null)" in *"not found"*) r=y ;; *) r=n ;; esac; ok "context says a storage is down" $r y

# --- secrets ---
mkdir -p "$T/k" "$T/l"; X=$(bare secrets)
FAKE="ghp""_$(printf 'a1B2%.0s' {1..10})"
mk k "$K/ok.md" "clean"; mk k "$K/CORE.md" "state 1"
on k sync init "$X" >/dev/null; on k sync --quiet
mk k "$K/CORE.md" "token $FAKE"; mk k "$K/leak.md" "token $FAKE"; mk k "$K/ok.md" "clean 2"
out=$(on k sync 2>&1)
case "$out" in *"$FAKE"*) r=leak ;; *) r=clean ;; esac; ok "output hides the secret" $r clean
ok "new file with a secret stays local" "$(has "$X" "$K/leak.md")" 1
case "$(git -C "$X" show main:$K/CORE.md)" in *"$FAKE"*) r=leak ;; *) r=clean ;; esac; ok "changed file with a secret stays out" $r clean
case "$(git -C "$X" log --all -p)" in *"$FAKE"*) r=leak ;; *) r=clean ;; esac; ok "nothing in storage history" $r clean
ok "other files still go" "$(git -C "$X" show main:$K/ok.md)" "clean 2"
ok "local version not overwritten" "$(rd k "$K/CORE.md")" "token $FAKE"
PW="Pr0d-Pa55-Word"
on l sync init "https://u:$PW@example.com/x.git" >/dev/null 2>&1; ok "init refuses a password in the address" $? 2
mkdir -p "$(dirname "$(conf l)")"; printf 'default = https://u:%s@example.com/x.git\n' "$PW" > "$(conf l)"
out=$(on l sync 2>&1); rc=$?; ok "sync refuses a password in the address" $rc 1
case "$out" in *"$PW"*) r=leak ;; *) r=clean ;; esac; ok "refusal hides the password" $r clean
ok "no state file for a refused address" "$(find "$T/l" -name '*.state' | wc -l | tr -d ' ')" 0

# --- aliases follow the project's storage ---
mkdir -p "$T/m" "$T/n"; Y=$(bare al1); Z=$(bare al2)
mk m aliases.tsv "$(printf 'old/personal\tgithub.com/o/r\nold/work\tgitlab.example.com/t/app')"
mkdir -p "$(dirname "$(conf m)")"
printf 'default = %s\n[project gitlab.example.com/t/app]\ndefault = %s\n' "$Y" "$Z" > "$(conf m)"
mk m "$K2/project.md" q
on m sync --quiet
ok "alias goes to the project's storage" "$(git -C "$Z" show main:aliases.tsv)" "$(printf 'old/work\tgitlab.example.com/t/app')"
ok "work alias not in the default" "$(git -C "$Y" show main:aliases.tsv)" "$(printf 'old/personal\tgithub.com/o/r')"
on n sync init "$Y" >/dev/null; on n sync --quiet
ok "alias reaches a new machine" "$(rd n aliases.tsv)" "$(printf 'old/personal\tgithub.com/o/r')"

# a key that starts with a dash, as the old layout made them, must not repeat
mkdir -p "$T/da" "$T/db"; D=$(bare dash)
mk da aliases.tsv "$(printf -- '-home-x-old\tgithub.com/o/r')"
on da sync init "$D" >/dev/null; on da sync --quiet; on da sync --quiet
ok "dash alias isn't duplicated" "$(rd da aliases.tsv | wc -l | tr -d ' ')" 1
ok "dash alias once in storage" "$(git -C "$D" show main:aliases.tsv | wc -l | tr -d ' ')" 1
on db sync init "$D" >/dev/null; on db sync --quiet
ok "dash alias reaches a new machine" "$(rd db aliases.tsv)" "$(printf -- '-home-x-old\tgithub.com/o/r')"

# the user's own git settings must not change the bytes
mkdir -p "$T/ca" "$T/cb"; CR=$(bare crlf)
for m in ca cb; do git config --file "$T/$m/.gitconfig" core.autocrlf true; done
mk ca "$K/project.md" "line one"; on ca sync init "$CR" >/dev/null
out=$(on ca sync 2>&1); case "$out" in *CRLF*) r=warn ;; *) r=clean ;; esac; ok "autocrlf: no warning" "$r" clean
on cb sync init "$CR" >/dev/null; on cb sync --quiet; on cb sync --quiet; on ca sync --quiet
ok "autocrlf: new machine keeps LF" "$(grep -c $'\\r' "$(at cb "$K/project.md")")" 0
ok "autocrlf: origin machine keeps LF" "$(grep -c $'\\r' "$(at ca "$K/project.md")")" 0
ok "autocrlf: storage keeps LF" "$(git -C "$CR" show main:$K/project.md | grep -c $'\\r')" 0

# --- access: ssh, through a stub that logs what it is given ---
A1=$T/sshroot; mkdir -p "$A1" "$T/sa" "$T/bin"; git init -q --bare -b main "$A1/x.git"
cat > "$T/bin/stub-ssh" <<X
#!/bin/bash
printf 'SOCK=%s ARGS=%s\n' "\${SSH_AUTH_SOCK:-}" "\$*" >> "$T/ssh.log"
[[ -f "$T/deny" ]] && { echo 'Permission denied (publickey).' >&2; exit 255; }
[[ -f "$T/hostkey" ]] && { echo 'Host key verification failed.' >&2; exit 255; }
cmd="\${*: -1}"
[[ -f "$T/ro" && "\$cmd" == git-receive-pack* ]] && { echo 'ERROR: This deploy key does not have write access. You are not allowed to push.' >&2; exit 1; }
cd "$A1" && exec sh -c "\$cmd"
X
chmod +x "$T/bin/stub-ssh"
export GIT_SSH_COMMAND="$T/bin/stub-ssh" GIT_SSH_VARIANT=ssh
SA=git@fake.invalid:x.git
ssh-keygen -q -t ed25519 -N '' -f "$T/k1"; ssh-keygen -q -t ed25519 -N 'phrase' -f "$T/k2"
mkdir -p "$(dirname "$(conf sa)")"; mk sa "$K/project.md" viakey
printf 'default = %s\n[storage %s]\nssh_key = %s\n' "$SA" "$SA" "$T/k1" > "$(conf sa)"
on sa sync --quiet; ok "ssh_key: syncs" $? 0
ok "ssh_key: reached the storage" "$(git -C "$A1/x.git" show main:$K/project.md)" viakey
case "$(cat "$T/ssh.log")" in *"-i $T/k1 -o IdentitiesOnly=yes"*) r=y ;; *) r=n ;; esac; ok "ssh_key: passed alone" $r y
case "$(on sa sync check)" in *"read: ok"*"write: ok"*) r=y ;; *) r=n ;; esac; ok "check: read and write ok" $r y
before=$(git -C "$A1/x.git" rev-parse main); on sa sync check >/dev/null; ok "check: changes nothing" "$(git -C "$A1/x.git" rev-parse main)" "$before"
touch "$T/ro"; out=$(on sa sync check); rc=$?; rm "$T/ro"
case "$out" in *"read: ok"*"write: access denied"*) r=y ;; *) r="$out" ;; esac; ok "check: finds a read-only key" "$r" y; ok "check: read-only is a failure" $rc 1
touch "$T/deny"; out=$(on sa sync check); rm "$T/deny"
case "$out" in *"read: access denied"*"rejected this key"*) r=y ;; *) r="$out" ;; esac; ok "check: rejected key" "$r" y
touch "$T/deny"; printf 'default = %s\n[storage %s]\nssh_key = %s\n' "$SA" "$SA" "$T/k2" > "$(conf sa)"; out=$(on sa sync check); rm "$T/deny"
case "$out" in *"has a passphrase"*) r=y ;; *) r="$out" ;; esac; ok "check: explains a passphrase" "$r" y
touch "$T/hostkey"; out=$(on sa sync check); rm "$T/hostkey"
case "$out" in *"host key not trusted"*) r=y ;; *) r="$out" ;; esac; ok "check: host key" "$r" y
touch "$T/deny"; printf 'default = %s\n' "$SA" > "$(conf sa)"; on sa sync --quiet 2>/dev/null; rm "$T/deny"
case "$(on sa sync status)" in *"fail (access denied)"*) r=y ;; *) r=n ;; esac; ok "status names the reason" $r y
python3 -c "import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind('$T/ag.sock')"
: > "$T/ssh.log"; printf 'default = %s\n[storage %s]\nssh_agent = %s\n' "$SA" "$SA" "$T/ag.sock" > "$(conf sa)"
SSH_AUTH_SOCK= on sa sync --quiet; ok "ssh_agent: syncs" $? 0
case "$(cat "$T/ssh.log")" in *"SOCK=$T/ag.sock"*) r=y ;; *) r=n ;; esac; ok "ssh_agent: socket reaches ssh" $r y
printf 'default = %s\n[storage %s]\nssh_agent = %s/nope\n' "$SA" "$SA" "$T" > "$(conf sa)"
case "$(on sa sync check)" in *"agent socket is not running"*) r=y ;; *) r=n ;; esac; ok "check: dead agent" $r y
printf 'default = %s\n[storage %s]\nssh_key = %s/nope\n' "$SA" "$SA" "$T" > "$(conf sa)"
case "$(on sa sync check)" in *"key file is missing"*) r=y ;; *) r=n ;; esac; ok "check: missing key" $r y
mkdir -p "$T/sb" "$(dirname "$(conf sb)")"; mk sb routing.conf "default = $SA
[storage $SA]
ssh_key = $T/k1"
printf 'default = %s\n' "$SA" > "$(conf sb)"; : > "$T/ssh.log"
out=$(on sb sync --quiet 2>&1); case "$out" in *"read only from"*) r=y ;; *) r=n ;; esac; ok "[storage] ignored in routing.conf" $r y
case "$(cat "$T/ssh.log")" in *"-i "*) r=y ;; *) r=n ;; esac; ok "that key isn't used" $r n
unset GIT_SSH_COMMAND GIT_SSH_VARIANT

# --- access: https with a secret, through a real smart-http server ---
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY
TOK="tok-$(printf 'Fake%.0s' 1 2 3)-value"; H=$T/httproot; mkdir -p "$H"; git init -q --bare -b main "$H/m.git"
cat > "$T/bin/srv.py" <<'X'
import base64,http.server,os,subprocess,sys
root,token,portfile=sys.argv[1:4]
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def go(self):
        a=self.headers.get('Authorization','')
        if a!='Basic '+base64.b64encode(('oauth2:'+token).encode()).decode():
            self.send_response(401); self.send_header('WWW-Authenticate','Basic realm="x"'); self.send_header('Content-Length','0'); self.end_headers(); return
        n=int(self.headers.get('Content-Length',0) or 0); body=self.rfile.read(n)
        path,_,q=self.path.partition('?')
        e=dict(os.environ,GIT_PROJECT_ROOT=root,GIT_HTTP_EXPORT_ALL='1',PATH_INFO=path,QUERY_STRING=q,REQUEST_METHOD=self.command,REMOTE_USER='oauth2',CONTENT_TYPE=self.headers.get('Content-Type',''),CONTENT_LENGTH=str(n),HTTP_CONTENT_ENCODING=self.headers.get('Content-Encoding',''))
        out=subprocess.run(['git','http-backend'],input=body,env=e,capture_output=True).stdout
        head,_,data=out.partition(b'\r\n\r\n'); code=200; hs=[]
        for l in head.decode().split('\r\n'):
            k,_,v=l.partition(': ')
            if k=='Status': code=int(v.split()[0])
            elif k: hs.append((k,v))
        self.send_response(code)
        for k,v in hs: self.send_header(k,v)
        self.send_header('Content-Length',str(len(data))); self.end_headers(); self.wfile.write(data)
    do_GET=do_POST=go
s=http.server.HTTPServer(('127.0.0.1',0),H); open(portfile,'w').write(str(s.server_port)); s.serve_forever()
X
python3 "$T/bin/srv.py" "$H" "$TOK" "$T/port" >/dev/null 2>&1 & HTTP_PID=$!
for _ in $(seq 1 50); do [[ -s "$T/port" ]] && break; sleep 0.1; done
HA="http://127.0.0.1:$(cat "$T/port")/m.git"
mkdir -p "$T/ha" "$(dirname "$(conf ha)")"; mk ha "$K/project.md" viatoken
printf 'default = %s\n' "$HA" > "$(conf ha)"
out=$(on ha sync check); case "$out" in *"read: access denied"*"no credentials"*) r=y ;; *) r="$out" ;; esac; ok "https: no credentials explained" "$r" y
printf 'default = %s\n[storage %s]\nusername = oauth2\npassword = %s\n' "$HA" "$HA" "$TOK" > "$(conf ha)"
out=$(on ha sync 2>&1); rc=$?; ok "https: literal password refused" $rc 1
case "$out" in *"$TOK"*) r=leak ;; *) r=clean ;; esac; ok "https: refusal hides it" $r clean
printf 'default = %s\n[storage %s]\nusername = oauth2\npassword = secret://mem\n' "$HA" "$HA" > "$(conf ha)"
case "$(on ha sync check)" in *"secret mem is missing"*) r=y ;; *) r=n ;; esac; ok "https: missing secret explained" $r y
printf '%s' "wrong" | on ha secret put mem >/dev/null
out=$(on ha sync check); case "$out" in *"read: access denied"*"rejected the login"*) r=y ;; *) r="$out" ;; esac; ok "https: wrong secret explained" "$r" y
printf '%s' "$TOK" | on ha secret put mem >/dev/null
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s/argv.log"\nexec %s "$@"\n' "$T" "$(command -v git)" > "$T/bin/git"; chmod +x "$T/bin/git"
out=$(PATH="$T/bin:$PATH" on ha sync 2>&1); rc=$?; ok "https: syncs with the secret" $rc 0
ok "https: reached the storage" "$(git -C "$H/m.git" show "$(git -C "$H/m.git" for-each-ref --format='%(refname)' | head -1):$K/project.md")" viatoken
out2=$(on ha sync check); case "$out2" in *"read: ok"*"write: ok"*) r=y ;; *) r="$out2" ;; esac; ok "https: check ok" "$r" y
case "$out$out2" in *"$TOK"*) r=leak ;; *) r=clean ;; esac; ok "secret not in output" $r clean
case "$(cat "$T/argv.log")" in *"$TOK"*) r=leak ;; *) r=clean ;; esac; ok "secret not in git arguments" $r clean
ok "secret not in clone or state" "$(grep -rl -- "$TOK" "$T/ha/.local/state" "$T/ha/.config" "$(data ha)" 2>/dev/null | wc -l | tr -d ' ')" 0
case "$(git -C "$(ls -d "$T/ha/.local/state/memory-3layer/storages/"*/ | head -1)" remote get-url origin)" in "$HA") r=y ;; *) r=n ;; esac; ok "clone url stays clean" $r y

# a storage's own README isn't memory, so it isn't "routed elsewhere"
mkdir -p "$T/ra" "$T/rb"; RS=$(bare readme); git clone -q "$RS" "$T/rc" 2>/dev/null; echo hi > "$T/rc/README.md"; git -C "$T/rc" add -A 2>/dev/null; git -C "$T/rc" -c user.name=t -c user.email=t@t commit -qm i; git -C "$T/rc" push -q origin HEAD:main
mk ra identity/IDENTITY.md me; on ra sync init "$RS" >/dev/null; on ra sync --quiet
case "$(on ra sync status)" in *"routed elsewhere"*) r=y ;; *) r=n ;; esac; ok "status ignores a README" $r n
ok "README stays out of memory" "$(exists ra README.md)" 1

# --- pull mode, lock, hooks ---
mkdir -p "$T/o"; Q=$(bare pull)
mk o "$K/project.md" p1; on o sync init "$Q" >/dev/null; on o sync --quiet
mk o "$K/project.md" p2; on o sync --pull --quiet
ok "pull mode doesn't push" "$(git -C "$Q" show main:$K/project.md)" p1
on o sync --quiet; ok "next sync pushes" "$(git -C "$Q" show main:$K/project.md)" p2
L2=$(ls -d "$T/o/.local/state/memory-3layer/storages/"*/ | head -1); mkdir "${L2%/}.lock"
case "$(MEMORY_3LAYER_LOCK_WAIT=1 on o sync 2>&1)" in *"still running, not synced"*) r=y ;; *) r=n ;; esac; ok "a second sync by hand says it did nothing" $r y
MEMORY_3LAYER_LOCK_WAIT=1 on o sync >/dev/null 2>&1; ok "a second sync by hand fails" $? 1
on o sync --quiet; ok "a second sync from a hook steps aside" $? 0
rmdir "${L2%/}.lock"
mkdir -p "$T/p"; V=$(bare hook)
mk p "$K/project.md" h1
mkdir -p "$T/rp"; git -C "$T/rp" init -q; git -C "$T/rp" remote add origin git@github.com:o/r.git
on p sync init "$V" >/dev/null
out=$(cd "$T/rp" && echo '{"hook_event_name":"SessionStart"}' | HOME="$T/p" bash "$REPO/hooks/session-start.sh")
ok "session hook still answers in JSON" "$(printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["hookEventName"])')" SessionStart
(cd "$T/rp" && HOME="$T/p" bash "$REPO/hooks/session-end.sh" </dev/null)
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do git -C "$V" cat-file -e main:$K/project.md 2>/dev/null && break; sleep 0.3; done
ok "session end pushes in the background" "$(has "$V" "$K/project.md")" 0
# A sync that outruns the hook's time limit must not cost the session its context.
mk sl "$K/project.md" s1; on sl sync init "$(bare slow)" >/dev/null; on sl sync --quiet
mkdir -p "$T/slow"; printf '#!/bin/sh\ncase " $* " in *" fetch "*) sleep 6 ;; esac\nexec %s "$@"\n' "$(command -v git)" > "$T/slow/git"; chmod +x "$T/slow/git"
s0=$(date +%s)
out=$(cd "$T/rp" && echo '{"hook_event_name":"SessionStart"}' | HOME="$T/sl" PATH="$T/slow:$PATH" MEMORY_3LAYER_START_WAIT=1 bash "$REPO/hooks/session-start.sh")
ok "session hook does not wait for a slow sync" "$(( $(date +%s) - s0 < 4 ))$(printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["hookEventName"])')" 1SessionStart

# --- task journals and CORE.md: routing and merging ---
JS=$(bare journals); JK=projects/github.com/j/r
mkdir -p "$T/ja" "$T/jb"
for m in ja jb; do mkdir -p "$(dirname "$(conf $m)")"; printf 'default = %s\nsession = none\n' "$JS" > "$(conf $m)"; done
mk ja "$JK/CORE.md" "core"
mk ja "$JK/_tasks/t.md" "x"
mk ja "$JK/_tasks/archive/2026-01/o.md" "x"
mk ja "$JK/CORE.archive.2026-01.md" "x"
mk ja "$JK/project.md" "facts"
on ja sync --quiet
J=$T/jc; git clone -q "$JS" "$J" 2>/dev/null
ok "routing: project.md goes" "$(test -e "$J/$JK/project.md"; echo $?)" 0
ok "routing: session = none holds CORE.md" "$(test -e "$J/$JK/CORE.md"; echo $?)" 1
ok "routing: session = none holds a journal" "$(test -e "$J/$JK/_tasks/t.md"; echo $?)" 1
ok "routing: session = none holds the archives too" "$(test -e "$J/$JK/_tasks/archive/2026-01/o.md"; echo $?)" 1
ok "routing: no stray project key" "$(git -C "$J" ls-files | grep -c '_tasks')" 0
# a repo called tasks keeps its own key
for m in ja jb; do printf 'default = %s\n' "$JS" > "$(conf $m)"; done
mk ja "projects/github.com/j/tasks/project.md" "facts"
rm -f "$(at ja "$JK/_tasks/t.md")"
rec() { printf '## %s %s s:x\n%s\n\n' "$1" "$2" "$3"; }
{ rec 2026-01-01T00:00:00Z-aaaa open goal; } > "$(at ja "$JK/_tasks/m.md")"
on ja sync --quiet; on jb sync --quiet
ok "a repo called tasks keeps its key" "$(exists jb "projects/github.com/j/tasks/project.md")" 0
ok "journal reaches the other machine" "$(exists jb "$JK/_tasks/m.md")" 0
ok "archive reaches the other machine" "$(exists jb "$JK/_tasks/archive/2026-01/o.md")" 0
{ rec 2026-01-01T00:00:01Z-bbbb note "from a"; } >> "$(at ja "$JK/_tasks/m.md")"
{ rec 2026-01-01T00:00:02Z-cccc next "from b"; } >> "$(at jb "$JK/_tasks/m.md")"
on ja sync --quiet; on jb sync --quiet; on ja sync --quiet
ok "merge: both machines agree" "$(cmp -s "$(at ja "$JK/_tasks/m.md")" "$(at jb "$JK/_tasks/m.md")"; echo $?)" 0
ok "merge: no record lost" "$(grep -c '^## ' "$(at jb "$JK/_tasks/m.md")")" 3
ok "merge: in order of id" "$(grep '^## ' "$(at jb "$JK/_tasks/m.md")" | cut -d' ' -f3 | paste -sd, -)" "open,note,next"
ok "merge: no conflict file" "$(find "$(at jb "$JK")" -path '*superseded*' | wc -l | tr -d ' ')" 0
ok "merge: no markers" "$(grep -c '<<<<' "$(at jb "$JK/_tasks/m.md")")" 0
# first sync of a machine that already has its own copy
mkdir -p "$T/jd"; mkdir -p "$(dirname "$(conf jd)")"; printf 'default = %s\n' "$JS" > "$(conf jd)"
mk jd "$JK/_tasks/m.md" "$(rec 2026-01-01T00:00:03Z-dddd note 'from d')"
on jd sync --quiet
ok "first sync joins a journal" "$(grep -c '^## ' "$(at jd "$JK/_tasks/m.md")")" 4
# tasks from another machine reach the session working on the project, once
on jb sync --quiet
{ rec 2026-01-01T00:00:05Z-eeee open "new goal"; } > "$(at ja "$JK/_tasks/fresh.md")"
on ja sync --quiet
case "$(on jb sync)" in *"github.com/j/r: fresh (new)"*) r=y ;; *) r=n ;; esac; ok "arrivals: sync prints them" $r y
mkdir -p "$T/jr"; git -C "$T/jr" init -q; git -C "$T/jr" remote add origin git@github.com:j/r.git
hook() { (cd "$T/jr" && printf '{"hook_event_name":"PostToolUse","session_id":"s"}' | HOME="$T/jb" bash "$BIN" sync tick 3600); }
case "$(hook)" in *additionalContext*"fresh (new)"*) r=y ;; *) r=n ;; esac; ok "arrivals: the hook tells the agent" $r y
ok "arrivals: only once" "$(hook)" ""
# a closed task whose old journal came back: the copy goes, on both machines
mkdir -p "$(at ja "$JK/_tasks/archive/2026-01")"
{ cat "$(at ja "$JK/_tasks/fresh.md")"; rec 2026-01-01T00:00:06Z-ffff close done; } > "$(at ja "$JK/_tasks/archive/2026-01/fresh.md")"
on ja sync --quiet; on jb sync --quiet; on jb sync --quiet
ok "stale copy of a closed journal dropped" "$(exists ja "$JK/_tasks/fresh.md")$(exists jb "$JK/_tasks/fresh.md")" 11
cp "$(at ja "$JK/_tasks/m.md")" "$(at ja "$JK/_tasks/archive/2026-01/m.md")"
{ rec 2026-01-01T00:00:08Z-acac note "new work"; } >> "$(at ja "$JK/_tasks/m.md")"
on ja sync --quiet
ok "a journal with records after the close stays" "$(exists ja "$JK/_tasks/m.md")" 0

# --- a session writes while a sync runs ---
# A git shim makes the write land between copy_out and copy_in.
RS=$(bare race); RK=projects/github.com/o/race
mkdir -p "$T/ra" "$T/rb" "$T/shim"; for m in ra rb; do mkdir -p "$(dirname "$(conf $m)")"; printf 'default = %s\n' "$RS" > "$(conf $m)"; done
REAL_GIT=$(command -v git)
{
  printf '#!/usr/bin/env bash\n'
  printf 'if [[ " $* " == *" merge "* && -n "${RACE_FILE:-}" && ! -e "$RACE_FILE.done" ]]; then\n'
  printf '  : > "$RACE_FILE.done"; printf "%%s\\n" "$RACE_TEXT" >> "$RACE_FILE"\nfi\n'
  printf 'exec "%s" "$@"\n' "$REAL_GIT"
} > "$T/shim/git"
chmod +x "$T/shim/git"
raced() { RACE_FILE="$(at ra "$1")" RACE_TEXT="$2" PATH="$T/shim:$PATH" on ra sync --quiet; rm -f "$(at ra "$1.done")"; }
mk ra "$RK/_tasks/t.md" "$(rec 2026-01-01T00:00:01Z-aaaa open 'goal')"
mk ra "$RK/CORE.md" "core one"
on ra sync --quiet
raced "$RK/_tasks/t.md" "$(rec 2026-01-01T00:00:02Z-bbbb note 'written during sync')"
ok "race: journal record survives" "$(grep -c 'written during sync' "$(at ra "$RK/_tasks/t.md")")" 1
on ra sync --quiet; on rb sync --quiet
ok "race: it reaches the other machine" "$(grep -c 'written during sync' "$(at rb "$RK/_tasks/t.md")")" 1
raced "$RK/CORE.md" "edit during sync"
ok "race: CORE edit survives" "$(grep -c 'edit during sync' "$(at ra "$RK/CORE.md")")" 1
on ra sync --quiet; on rb sync --quiet
# Both sides changed: the other machine's record and a record written during the sync.
printf '%s\n' "$(rec 2026-01-01T00:00:03Z-cccc note 'from b')" >> "$(at rb "$RK/_tasks/t.md")"; on rb sync --quiet
raced "$RK/_tasks/t.md" "$(rec 2026-01-01T00:00:04Z-dddd note 'local during merge')"
ok "race: remote record arrives" "$(grep -c 'from b' "$(at ra "$RK/_tasks/t.md")")" 1
ok "race: local record kept beside it" "$(grep -c 'local during merge' "$(at ra "$RK/_tasks/t.md")")" 1
on ra sync --quiet; on rb sync --quiet
printf 'core from b\n' > "$(at rb "$RK/CORE.md")"; on rb sync --quiet
raced "$RK/CORE.md" "core local during merge"
ok "race: local CORE keeps the name" "$(grep -c 'core local during merge' "$(at ra "$RK/CORE.md")")" 1
ok "race: remote CORE kept beside it" "$(cat "$(at ra "$RK/superseded/conflict-remote/CORE.md")")" "core from b"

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
on m3 sync --quiet; ok "hub: second member syncs" $? 0
ok "hub: files go under the member's login" "$(git -C "$HB" show "main:$HK/@alice/CORE.md"):$(git -C "$HB" show "main:$HK/@bob/CORE.md")" "alice knows:bob knows"
ok "hub: identity is namespaced too" "$(git -C "$HB" show main:identity/@alice/IDENTITY.md)" alice
ok "hub: nothing outside the layout" "$(git -C "$HB" ls-tree -r --name-only main | grep -vE '^(README\.md|contacts\.md|identity/@|projects/.*/@)' | wc -l | tr -d ' ')" 0
ok "hub: both are in the contact book" "$(git -C "$HB" show main:contacts.md | grep -cE '^\| (alice|bob) \|')" 2
on m1 sync --quiet
ok "hub: another member's memory stays out of the data dir" "$(rd m1 "$HK/CORE.md"):$(test -e "$(data m1)/identity/@bob"; echo $?):$(test -e "$(data m1)/$HK/@bob"; echo $?)" "alice knows:1:1"
on m2 sync --quiet
ok "hub: the member's other machine gets it" "$(rd m2 "$HK/CORE.md"):$(rd m2 identity/IDENTITY.md):$(rd m2 "$HK/_tasks/t1.md" | wc -l | tr -d ' ')" "alice knows:alice:1"
rm "$(at m1 "$HK/_tasks/t1.md")"; on m1 sync --quiet; on m2 sync --quiet
ok "hub: a deletion travels inside the namespace" "$(exists m2 "$HK/_tasks/t1.md"):$(git -C "$HB" show "main:$HK/@bob/CORE.md")" "1:bob knows"
# --- the index counts other members' open tasks ---
mk m3 "$HK/_tasks/bobs.md" "$(printf '## 2026-01-02T00:00:00Z-bbbb open s:2\nbob goal')"; on m3 sync --quiet; on m1 sync --quiet
case "$(cd "$HR" && on m1 state)" in *"Other members' open tasks: 1 (bob 1)"*) r=y ;; *) r=n ;; esac; ok "hub: the index counts another member's tasks" $r y
case "$(cd "$HR" && on m1 state --all)" in *"bob:"*"bobs ["*"bob goal"*) r=y ;; *) r=n ;; esac; ok "hub: state --all lists them" $r y
# --- search adds what other members wrote, and not the user's own a second time ---
mk m3 "$HK/CORE.md" "bob knows the zebra crossing"; on m3 sync --quiet; on m1 sync --quiet
r=$(cd "$HR" && PATH="$(dirname "$(command -v bash)"):/usr/bin:/bin" on m1 search --here zebra 2>/dev/null)
case "$r" in *"other members"*"@bob/CORE.md"*zebra*) x=y ;; *) x=n ;; esac; ok "hub: search finds another member's text" $x y
case "$(cd "$HR" && on m1 search --here alice 2>/dev/null)" in *"other members"*"@alice"*) x=y ;; *) x=n ;; esac; ok "hub: own namespace is not searched twice" $x n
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
on ar1 area new culture >/dev/null 2>&1; ok "area: a hub never synced is not guessed at" $? 2
on ar1 sync --quiet; on ar2 sync --quiet
AK=projects/hub.example/alice/culture; 
on ar1 area new culture >/dev/null; ok "area: created" "$?:$(exists ar1 "$AK/CORE.md")" 0:0
AD="$(at ar1 "$AK")"
on ar1 area new culture >/dev/null 2>&1; ok "area: not created twice" $? 2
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
on ar1 area new books >/dev/null 2>&1; ok "area: several hubs, the user is asked" "$?:$(find "$(data ar1)" -name books | wc -l | tr -d ' ')" 2:0
on ar1 area new books --hub hub.example/alice >/dev/null; ok "area: --hub names one" "$(exists ar1 projects/hub.example/alice/books/CORE.md)" 0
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
