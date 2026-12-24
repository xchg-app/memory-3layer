#!/usr/bin/env bash
# Tests for `sessions`: records of three harnesses in a temp home.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$T"' EXIT
export HOME=$T/h MEMORY_3LAYER_WINDOWS_USERS=; unset XDG_STATE_HOME XDG_DATA_HOME XDG_CONFIG_HOME CLAUDE_CONFIG_DIR KIMI_CODE_HOME CLAUDE_CODE_SESSION_ID MEMORY_3LAYER_HOME
fail=0; n=0
ok() { n=$((n+1)); if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fail=1; fi; }
m() { bash "$ROOT/bin/memory-3layer" "$@"; }
has() { case "$1" in *"$2"*) echo y ;; *) echo n ;; esac; }
mkdir -p "$T/r" "$HOME"; git -C "$T/r" init -q; git -C "$T/r" remote add origin git@github.com:o/r.git
FAKE="ghp""_$(printf 'a1B2%.0s' 1 2 3 4 5 6 7 8 9)a1"
python3 - "$HOME" "$T/r" "$FAKE" <<'PY'
import json, os, sys, time
home, repo, fake = sys.argv[1:]
def put(p, rows):
    p = os.path.join(home, p); os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w") as f: f.write("".join(json.dumps(r) + "\n" for r in rows))
    old = time.time() - 7200; os.utime(p, (old, old))
def u(t): return {"type": "user", "cwd": repo, "message": {"role": "user", "content": t}}
def a(*c): return {"type": "assistant", "cwd": repo, "message": {"role": "assistant", "content": list(c)}}
run = lambda c: {"type": "tool_use", "name": "Bash", "input": {"command": c}}
put(".claude/projects/x/aaaaaaaa-1.jsonl", [u("choose a database"), a({"type": "text", "text": "sqlite\ntoken " + fake}), u("agreed")])
put(".claude/projects/x/bbbbbbbb-1.jsonl", [u("do it"), a(run("memory-3layer task open x")), u("go on")])
put(".qwen/projects/x/ffffffff-1.jsonl", [u("mail"), a({"type": "tool_use", "name": "CodeMode", "input": {"code": "await tools.Bash({command: `memory-3layer task open y <<'EOF'`})"}}), u("go on")])
put(".claude/projects/x/cccccccc-1.jsonl", [u("one question")])
put(".qwen/projects/x/chats/dddddddd-1.jsonl", [{"type": "user", "cwd": repo, "message": {"parts": [{"text": q}]}} for q in ("first", "second")])
k = ".kimi-code/sessions/w/session_eeeeeeee-1/"
put(k + "agents/main/wire.jsonl", [{"type": "turn.prompt", "input": [{"type": "text", "text": q}]} for q in ("one", "two")])
put(k + "state.json", [{"cwd": repo, "title": "kimi talk"}])
PY
out=$(m sessions)
ok "a session with no trace is listed" "$(has "$out" aaaaaaaa)" y
ok "one that opened a task is not" "$(has "$out" bbbbbbbb)" n
ok "nor one that did it from a script of its harness" "$(has "$out" ffffffff)" n
ok "nor one with a single question" "$(has "$out" cccccccc)" n
ok "qwen's and kimi's are read" "$(has "$out" dddddddd)$(has "$out" eeeeeeee)" yy
ok "the project is known" "$(printf '%s\n' "$out" | grep -c 'github.com/o/r')" 3
out=$(m sessions show aaaa)
ok "the talk is shown without the secret" "$(has "$out" sqlite)$(has "$out" "$FAKE")" yn
ok "a session start speaks of them" "$(has "$(cd "$T/r" && m context </dev/null)" '3 recent sessions of this project')" y
m sessions done aaaa dddd eeee
ok "done takes them off the list" "$(m sessions)" "0 sessions left nothing in memory."
ok "and out of the session start" "$(has "$(cd "$T/r" && m context </dev/null)" 'left nothing')" n
echo; [[ $fail -eq 0 ]] && echo "all $n passed" || echo "FAILED"
exit $fail
