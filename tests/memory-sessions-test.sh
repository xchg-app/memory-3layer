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

# The log: what was said and what failed, appended as the session goes on.
export SESSION_LOG=on; L=$HOME/.local/share/memory-3layer-sessions/github.com/o/r
S=$HOME/.claude/projects/x/99999999-1.jsonl
say() { python3 - "$S" "$T/r" "$FAKE" "$@" <<'PY'
import json, sys
path, repo, fake, part = sys.argv[1:]
def row(t, c, **k): return dict({"type": t, "cwd": repo, "timestamp": "2026-12-25T10:00:00.000Z", "message": {"role": t, "content": c}}, **k)
call = lambda i, c: row("assistant", [{"type": "tool_use", "id": i, "name": "Bash", "input": {"command": c}}])
back = lambda i, c, bad=False: row("user", [{"type": "tool_result", "tool_use_id": i, "content": c, "is_error": bad}])
rows = {"one": [row("user", "deploy it, the password is Autumn2024x"), call("1", "make deploy HOST=a KEY=x"), back("1", "Exit code 2\nno such host\n" + fake, True),
                call("2", "grep nothing file"), back("2", "Exit code 1", True), row("assistant", [{"type": "text", "text": "shall I use host b?"}])],
        "two": [row("user", "yes, always b"), call("3", "make deploy HOST=b KEY=x")],
        "three": [back("3", "deployed")]}[part]
with open(path, "a") as f: f.write("".join(json.dumps(r) + "\n" for r in rows))
PY
}
say one; m sessions log 99999999-1; F=$(ls "$L"/*99999999* 2>/dev/null)
ok "the log takes what was said and what failed" "$(grep -c '"said"' "$F")$(grep -c '"error"' "$F")" 11
ok "without the token and the password in plain words" "$(grep -cE "$FAKE|Autumn2024x" "$F")" 0
say two; say three; printf '{"type":"user","cwd":"x","mess' >> "$S"; m sessions log 99999999-1; m sessions log 99999999-1
ok "the rest is appended once, the reply with the question before it" "$(grep -c '"to": "shall I use host b?"' "$F")$(wc -l < "$F" | tr -d ' ')" 15
ok "a call that worked points at the one that failed" "$(grep -c '"n": 1, "then": "make deploy HOST=b KEY=x"' "$F")" 1
rm -rf "$L"; SESSION_LOG=off m sessions log 2>/dev/null; SESSION_LOG=off m sync tick <<< '{"hook_event_name":"Stop","session_id":"aaaaaaaa-1"}'
SESSION_LOG_SKIP=github.com/o/r m sessions log
ok "nothing is written when it is off or the project is left out" "$(ls "$L" 2>/dev/null | wc -l | tr -d ' ')" 0
(cd "$T/r" && m sync tick <<< '{"hook_event_name":"Stop","session_id":"aaaaaaaa-1"}'); for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -d "$L" ]] && ls "$L" | grep -q . && break; sleep 0.3; done
ok "the end of a turn writes its session" "$(ls "$L" | grep -c aaaaaaaa)" 1
echo; [[ $fail -eq 0 ]] && echo "all $n passed" || echo "FAILED"
exit $fail
