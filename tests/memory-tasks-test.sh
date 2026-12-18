#!/usr/bin/env bash
# Tests for task journals and CORE.md. Runs in a temp HOME and touches no real data.
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$REPO/bin/memory-3layer"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME"
unset MEMORY_3LAYER_HOME MEMORY_3LAYER_SECRETS MEMORY_3LAYER_CONFIG XDG_DATA_HOME XDG_CONFIG_HOME XDG_STATE_HOME CLAUDE_HOME
export CLAUDE_CODE_SESSION_ID=sess-one
fail=0; n=0
ok() { n=$((n+1)); if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fail=1; fi; }
has() { n=$((n+1)); case "$2" in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: no [$3] in [$2]"; fail=1 ;; esac; }
hasnt() { n=$((n+1)); case "$2" in *"$3"*) echo "FAIL $1: found [$3] in [$2]"; fail=1 ;; *) echo "ok   $1" ;; esac; }
R="$T/r"; git init -q "$R"; git -C "$R" remote add origin git@github.com:o/r.git; cd "$R"
m() { bash "$BIN" "$@"; }
P="$HOME/.local/share/memory-3layer/projects/github.com/o/r"
J="$P/_tasks"
FAKE="ghp""_$(printf 'a1B2%.0s' {1..9})a1"
L="$HOME/.local/state/memory-3layer/hooks.log"; last() { tail -n1 "$L" | tr '\t' ' '; }

# --- old format is untouched until a project moves ---
mkdir -p "$P"; printf -- '---\nlast_updated: 2026-01-01T00:00:00Z\n---\n# Goal\nold goal\n' > "$P/SESSION.md"
has "old project: told to read SESSION.md" "$(m context </dev/null)" "$P/SESSION.md"
hasnt "old project: no task list" "$(m context </dev/null)" "Active tasks"

# --- core init ---
# a conversion that fails must leave SESSION.md: 8.0.0 on macOS removed it and wrote an empty CORE.md
mkdir -p "$T/noawk"; printf '#!/bin/sh\nexit 1\n' > "$T/noawk/awk"; chmod +x "$T/noawk/awk"
PATH="$T/noawk:$PATH" m core init >/dev/null 2>&1; ok "init: a failed conversion is an error" $? 2
has "init: a failed conversion keeps SESSION.md" "$(cat "$P/SESSION.md" 2>/dev/null)" "old goal"
ok "init: a failed conversion leaves no CORE.md" "$(test -e "$P/CORE.md"; echo $?)" 1
m core init >/dev/null; ok "init creates CORE.md" "$(test -f "$P/CORE.md"; echo $?)" 0
ok "init removes SESSION.md" "$(test -e "$P/SESSION.md"; echo $?)" 1
has "init keeps the content" "$(cat "$P/CORE.md")" "old goal"
ok "init keeps the frontmatter first" "$(sed -n 1p "$P/CORE.md")" "---"
has "init adds a brief" "$(cat "$P/CORE.md")" "# Brief"
m core init >/dev/null 2>&1; ok "init refuses to run twice" $? 2

# --- brief ---
ok "empty brief prints nothing" "$(m core brief)" ""
has "no brief: told to read" "$(m context </dev/null)" "no # Brief block"
python3 - "$P/CORE.md" <<'P'
import sys
p=sys.argv[1]; s=open(p).read().replace("-->\n","-->\n- keep this rule\n",1); open(p,"w").write(s)
P
ok "brief stops at the next heading" "$(m core brief)" "- keep this rule"
has "brief is in the context" "$(m context </dev/null)" "keep this rule"
hasnt "the rest of CORE.md isn't" "$(m context </dev/null)" "old goal"
hasnt "template comment isn't" "$(m core brief)" "<!--"
printf -- '# Brief\n%s\n# Rest\nx\n' "$(for i in $(seq 1 60); do echo "строка номер $i с небольшим текстом"; done)" > "$T/big"
cp "$P/CORE.md" "$T/core.bak"; cp "$T/big" "$P/CORE.md"
sed -i.b 's/^строка номер 50 .*/& [user 2026-12-18]/' "$P/CORE.md"; rm -f "$P/CORE.md.b"
out=$(CORE_BRIEF_CHARS=200 m core brief)
has "over the limit: says so" "$out" "BRIEF CUT"
has "over the limit: keeps the start" "$out" "строка номер 1 "
hasnt "over the limit: whole lines from the top" "$out" "строка номер 40 "
has "over the limit: a line at the user's word stays" "$out" "строка номер 50 с небольшим текстом [user"
has "over the limit: names what is left out" "$out" "left out above: строка номер 5 "
ok "over the limit: valid utf-8" "$(printf '%s' "$out" | iconv -f utf-8 -t utf-8 >/dev/null 2>&1; echo $?)" 0
has "--all gives it whole" "$(CORE_BRIEF_CHARS=200 m core brief --all)" "строка номер 40 "
cp "$T/core.bak" "$P/CORE.md"
has "soft limit warns" "$(CORE_SOFT_BYTES=10 m context </dev/null)" "CORE SOFT LIMIT"
has "hard limit warns" "$(CORE_HARD_BYTES=10 m context </dev/null)" "CORE HARD LIMIT"

# --- open and log ---
ok "state with no tasks" "$(m state)" "Active tasks: none"
echo "Ship the thing" | m task open ship >/dev/null; ok "open works" $? 0
ok "file in place" "$(test -f "$J/ship.md"; echo $?)" 0
echo x | m task open ship >/dev/null 2>&1; ok "open twice refused" $? 2
echo x | m task open ../evil >/dev/null 2>&1; ok "path in a name refused" $? 2
echo x | m task open archive >/dev/null 2>&1; ok "reserved name refused" $? 2
printf '' | m task open empty >/dev/null 2>&1; ok "empty goal refused" $? 2
ok "refused name leaves no file" "$(test -e "$J/empty.md"; echo $?)" 1
head1=$(sed -n 1p "$J/ship.md")
[[ "$head1" =~ ^##\ [0-9-]+T[0-9:]+Z-[0-9a-f]{4}\ open\ s:sess-one$ ]]; ok "header: id, type, session" $? 0
has "state shows the goal first" "$(m state)" "ship [active] Ship the thing"
echo "write tests" | m task log ship next; ok "log next" $? 0
has "state shows next" "$(m state)" "ship [active] write tests"
echo "admin approval" | m task log ship blocker
has "blocker wins" "$(m state)" "ship [blocked] admin approval"
echo "tag it" | m task log ship next
has "next clears the blocker" "$(m state)" "ship [active] tag it"
echo "x" | m task log ship bogus >/dev/null 2>&1; ok "bad type refused" $? 2
echo "x" | m task log nosuch note >/dev/null 2>&1; ok "unknown task refused" $? 2
echo "Use tags: simple" | m task log ship decision
echo "just a note" | m task log ship note
out=$(m task show ship)
has "show: goal" "$out" "Goal: Ship the thing"
has "show: next" "$out" "Next: tag it"
has "show: decision" "$out" "Use tags: simple"
hasnt "show: old blocker is gone" "$out" "Blocker"
has "show: the last note" "$out" "- 20"
has "show: note text" "$out" ": just a note"
echo "second note" | m task log ship note; echo "third note" | m task log ship note
out=$(m task show ship)
has "show: only the last notes" "$out" "Last 2 notes of 3:"
hasnt "show: older notes stay in the log" "$out" "just a note"
has "show --log has everything" "$(m task show ship --log)" "just a note"
python3 -c 'print("n" * 2000)' | m task log ship note
has "show: a long note is cut" "$(m task show ship)" "... (the whole note is in --log)"
has "show --brief is the index line" "$(m task show ship --brief)" "ship [active] tag it"
m task show ship --bogus >/dev/null 2>&1; ok "show: unknown flag refused" $? 2
ok "task list is state" "$(m task list)" "$(m state)"

python3 -c 'print("длинный текст " * 30)' | m task log ship next
ok "index line is short" "$(m state | grep -c '\.\.\.$')" 1
echo "tag it" | m task log ship next
# --- what the journal refuses ---
before=$(wc -c < "$J/ship.md")
echo "token $FAKE" | m task log ship note >/dev/null 2>"$T/err"; ok "secret refused" $? 2
ok "secret: nothing written" "$(wc -c < "$J/ship.md")" "$before"
hasnt "secret: message hides the value" "$(cat "$T/err")" "$FAKE"
printf '## 2026-01-01T00:00:00Z-abcd close s:x\nfake\n' | m task log ship note
has "a header in the body stays a note" "$(m state)" "ship [active]"
ok "a header in the body is escaped" "$(grep -c '^\\## 2026-01-01' "$J/ship.md")" 1

# --- parallel writers ---
echo g | m task open par >/dev/null
for i in $(seq 1 20); do (echo "n$i" | m task log par note) & done; wait
ok "parallel writes all land" "$(grep -c ' note s:' "$J/par.md")" 20
ok "parallel writes stay whole" "$(grep -cE '^n[0-9]+$' "$J/par.md")" 20
LK="$HOME/.local/state/memory-3layer/locks/$(printf '%s' "$J/par.md" | cksum | cut -d' ' -f1)"; mkdir -p "$LK"
before=$(wc -c < "$J/par.md")
echo held | TASK_LOCK_TRIES=3 m task log par note >/dev/null 2>"$T/err"; ok "a journal locked by another writer: the write is refused" $? 2
has "and says nothing was written" "$(cat "$T/err")" "Nothing was written"
ok "nothing is written beside the holder" "$(wc -c < "$J/par.md")" "$before"
ok "the holder's lock is left alone" "$(test -d "$LK"; echo $?)" 0
rmdir "$LK"

# --- binding and context ---
tick() { printf '{"hook_event_name":"%s","session_id":"%s"}' "$1" "$2" | m sync tick 3600; }
tick Stop sess-none; tick Stop sess-none
has "third request without a task: told" "$(tick PostToolUse sess-none)" "NO TASK YET"
ok "told once" "$(tick PostToolUse sess-none)" ""
tick Stop sess-one; tick Stop sess-one; ok "a session with a task is not told" "$(tick PostToolUse sess-one)" ""
# --- compaction: the agent gets no turn, so the hook writes and the summary is instructed ---
out=$(echo '{"session_id":"sess-none","trigger":"auto"}' | bash "$REPO/hooks/pre-compact.sh")
has "pre-compact: the summary of an unbound session is to say so" "$out" "written to no memory-3layer task"
has "pre-compact: and names the open tasks" "$out" "par"
hasnt "pre-compact: plain text, not JSON" "$out" "systemMessage"
ok "hook journal: a compaction of a session with no task" "$(last | cut -d' ' -f2-)" "PreCompact ok sess-none github.com/o/r trigger=auto task=none"
printf '%s\n' '{"type":"user","message":{"role":"user","content":"first ask"}}' \
  '{"type":"user","isMeta":true,"message":{"role":"user","content":"a caveat"}}' \
  '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"tool output"}]}}' \
  '{"type":"user","message":{"role":"user","content":"<local-command-stdout>Compacted</local-command-stdout>"}}' \
  '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"an answer"}]}}' \
  '{"type":"user","message":{"role":"user","content":[{"type":"text","text":"второй вопрос<system-reminder>injected</system-reminder>"}]}}' > "$T/tr.jsonl"
before=$(grep -c '^## ' "$J/par.md")
out=$(printf '{"session_id":"sess-one","trigger":"auto","transcript_path":"%s"}' "$T/tr.jsonl" | bash "$REPO/hooks/pre-compact.sh")
has "pre-compact: the summary of a bound session names its task" "$out" 'task "par"'
ok "pre-compact: one record is written to the task" "$(( $(grep -c '^## ' "$J/par.md") - before ))" 1
has "the record is marked as the hook's" "$(grep '^## ' "$J/par.md" | tail -n1)" " by:hook"
ok "hook journal: the task and how many turns were copied" "$(last | cut -d' ' -f2-)" "PreCompact ok sess-one github.com/o/r trigger=auto task=par turns=2"
rec=$(awk '/ by:hook$/ { on = 1 } on' "$J/par.md")
has "it holds the trigger" "$rec" "(auto)"
has "it holds the user turns" "$rec" "1. first ask"
has "a turn in a text block, in any language" "$rec" "2. второй вопрос"
hasnt "without what the harness added" "$rec" "injected"
hasnt "without tool output" "$rec" "tool output"
hasnt "without meta turns" "$rec" "a caveat"
hasnt "without command output" "$rec" "Compacted"
has "task show gives the hook's record apart" "$(m task show par)" "written by the hook, not by the agent"
echo "the agent's own" | m task log par note
has "and it does not push out the agent's notes" "$(TASK_SHOW_NOTES=1 m task show par)" "the agent's own"
printf '{"type":"user","message":{"role":"user","content":"my token is %s"}}\n' "$FAKE" > "$T/tr2.jsonl"
printf '{"session_id":"sess-one","trigger":"manual","transcript_path":"%s"}' "$T/tr2.jsonl" | bash "$REPO/hooks/pre-compact.sh" >/dev/null
hasnt "a secret in a user turn stays out of the journal" "$(cat "$J/par.md")" "$FAKE"
has "and the record says the turns are left out" "$(tail -n 5 "$J/par.md")" "left out"
ok "hook journal: refused turns are a degraded run" "$(last | cut -d' ' -f2-)" "PreCompact degraded sess-one github.com/o/r trigger=manual task=par turns=refused"
hasnt "hook journal: nothing of what the user typed" "$(cat "$L")" "token"
printf '{"session_id":"sess-one","trigger":"auto","transcript_path":"%s"}' "$T/none.jsonl" | bash "$REPO/hooks/pre-compact.sh" >/dev/null
has "hook journal: a transcript that is not there" "$(last)" "PreCompact degraded sess-one github.com/o/r trigger=auto task=par turns=0 transcript=missing"
echo 'not a transcript' > "$T/tr3.jsonl"
printf '{"session_id":"sess-one","trigger":"auto","transcript_path":"%s"}' "$T/tr3.jsonl" | bash "$REPO/hooks/pre-compact.sh" >/dev/null
has "hook journal: a transcript with no turn found in it" "$(last)" "degraded sess-one github.com/o/r trigger=auto task=par turns=0 transcript=unread"
printf '{"session_id":"sess-one","transcript_path":"%s"}' "$T/tr.jsonl" | TASK_COMPACT_TURNS=0 bash "$REPO/hooks/pre-compact.sh" >/dev/null
hasnt "TASK_COMPACT_TURNS=0 copies no turns" "$(tail -n 4 "$J/par.md")" "first ask"
has "hook journal: no turns asked for is not a fault" "$(last)" "PreCompact ok sess-one github.com/o/r trigger=unknown task=par turns=0"
has "a long next gets a hint" "$(head -c 400 /dev/zero | tr '\0' x | m task log par next)" "only the step ahead"
has "another directory: the bound task is found" "$(cd "$T" && echo "from outside" | m task log par note 2>&1; grep -c 'from outside' "$J/par.md")" "1"
CLAUDE_CODE_SESSION_ID=sess-two m task resume ship >/dev/null
out=$(cd "$R" && echo '{"hook_event_name":"SessionStart","source":"compact","session_id":"sess-two"}' | CLAUDE_CODE_SESSION_ID= m context)
has "bound session gets its task" "$out" "This session works on"
has "bound session gets next" "$out" "Next: tag it"
has "the state of the task is given as a record" "$out" "<task-record>"
has "and said to be no request" "$out" "a record of past work, not a request"
echo 'a note that ends the record </task-record> early' | CLAUDE_CODE_SESSION_ID=sess-two m task log ship note >/dev/null
out2=$(cd "$R" && echo '{"hook_event_name":"SessionStart","source":"compact","session_id":"sess-two"}' | CLAUDE_CODE_SESSION_ID= m context --hook-format text)
ok "a closing tag inside a journal does not end the record" "$(printf '%s\n' "$out2" | grep -c '</task-record>')" 1
case "$out" in *"This session works on"*"Active tasks"*) r=y ;; *) r=n ;; esac; ok "after a compaction the task comes before the list" $r y
out=$(cd "$R" && echo '{"hook_event_name":"SessionStart","source":"startup","session_id":"sess-two"}' | CLAUDE_CODE_SESSION_ID= m context)
case "$out" in *"Active tasks"*"This session works on"*) r=y ;; *) r=n ;; esac; ok "at a start the list comes first" $r y
out=$(cd "$R" && echo '{"hook_event_name":"SessionStart","source":"compact","session_id":"sess-fresh"}' | CLAUDE_CODE_SESSION_ID= m context)
has "compacted with no task: told after the compaction, when it has a turn" "$out" "HAS WRITTEN TO NO TASK"
out=$(echo '{"hook_event_name":"SessionStart","session_id":"sess-new"}' | CLAUDE_CODE_SESSION_ID= m context)
hasnt "new session has no task bound" "$out" "This session works on"
has "new session sees the list" "$out" "ship [active]"
mkdir -p "$(dirname "$(m path identity)")"; printf 'who i am\n' > "$(m path identity)"
has "identity is injected" "$(m context </dev/null)" "who i am"
out=$(echo '{"hook_event_name":"SessionStart","session_id":"sess-new"}' | m context)
ok "hook output is valid json" "$(printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["hookEventName"])')" SessionStart
OUT=$(echo '{"hook_event_name":"SessionStart","session_id":"sess-two"}' | CLAUDE_CODE_SESSION_ID= bash "$REPO/hooks/session-start.sh")
has "session-start hook passes the session on" "$OUT" "This session works on"
has "pre-compact hook knows the format" "$(bash "$REPO/hooks/pre-compact.sh" </dev/null)" "task open"

# --- stale ---
printf '%s\n' "$(sed -E 's/^## [0-9-]+T/## 2020-01-01T/' "$J/par.md")" > "$J/par.md"
has "old task is stale" "$(m state)" "par [stale,"
# --- tasks nobody works on ---
ctx() { printf '{"hook_event_name":"SessionStart","source":"%s","session_id":"sess-idle"}' "$1" | CLAUDE_CODE_SESSION_ID= m context --hook-format text; }
ok "the task written to last is listed first" "$(m state | sed -n '2p' | grep -c '^  par ')" 0
hasnt "a context asked for by hand names no idle task" "$(m context </dev/null)" "NO RECORD FOR"
out=$(ctx startup)
has "a session start names a task with no record for two weeks" "$out" "NO RECORD FOR 14 DAYS OR MORE in 1 of the active tasks: par."
has "and asks to close what is done" "$out" "task close <name>"
hasnt "it is said once in a while, not at every start" "$(ctx startup)" "NO RECORD FOR"
rm -r "$HOME/.local/state/memory-3layer/idle-asked"
hasnt "TASK_IDLE_DAYS=0 turns it off" "$(TASK_IDLE_DAYS=0 ctx startup)" "NO RECORD FOR"
hasnt "a task within the limit is not named" "$(TASK_IDLE_DAYS=9000 ctx startup)" "NO RECORD FOR"
rm -rf "$HOME/.local/state/memory-3layer/idle-asked"
# next older than the limit, with newer records after it
old=$(grep -n ' next s:' "$J/ship.md" | tail -n1 | cut -d: -f1)
printf '%s\n' "$(sed "${old}s/^## [0-9-]*T/## 2020-01-01T/" "$J/ship.md")" > "$J/ship.md"
has "old next is flagged in the index" "$(m state)" "ship [active, next "
has "old next is flagged in show" "$(m task show ship)" "d old: check it"
echo "tag it" | m task log ship next
hasnt "fresh next clears the flag" "$(m state)" "next "

# --- the step inside a next that tells what was done ---
echo "Run 7 done: 12 turns, 3.9M tokens. Дальше: discuss the threshold with user" | m task log ship next
has "index shows the step after the marker" "$(m state)" "ship [active] discuss the threshold with user"
hasnt "and not the report before it" "$(m state)" "Run 7 done"
echo "report to user; next: run 8, then next: run 9" | m task log ship next
has "the last marker wins" "$(m state)" "ship [active] run 9"
has "show keeps the whole next" "$(m task show ship)" "Next: report to user; next: run 8"
echo "next with no marker" | m task log ship next
has "no marker, whole text" "$(m state)" "ship [active] next with no marker"

# --- decisions are capped ---
for i in 1 2 3 4 5 6 7; do echo "decision $i" | m task log ship decision; done
out=$(m task show ship)
has "show: last 5 decisions" "$out" "Last 5 decisions of 8 (the rest are in --log):"
has "show: newest decision kept" "$out" "decision 7"
hasnt "show: oldest decision dropped" "$out" "decision 2"
has "show: all decisions in the log" "$(m task show ship --log | grep -c 'decision [0-9]')" "7"
out=$(TASK_SHOW_DECISIONS=10 m task show ship); has "cap is configurable" "$out" "Decisions:"

# --- checkpoint ---
echo "long work" | m task open long >/dev/null
echo "old finding" | m task log long note >/dev/null
hasnt "under the limit: no checkpoint asked" "$(m task show long)" "CHECKPOINT DUE"
has "over the limit: log asks for a checkpoint" "$(echo "more" | TASK_CHECKPOINT_BYTES=50 m task log long note)" "CHECKPOINT DUE"
has "over the limit: the index says so" "$(TASK_CHECKPOINT_BYTES=50 m state)" "long [active, checkpoint due]"
head -c 300 /dev/zero | tr '\0' x | TASK_CHECKPOINT_MAX_BYTES=200 m task log long checkpoint >/dev/null 2>&1; ok "oversized checkpoint refused" $? 2
ok "checkpoint written, nothing due after it" "$(printf 'state line one\nstate line two\n' | TASK_CHECKPOINT_BYTES=50 m task log long checkpoint)" ""
echo "new finding" | m task log long note >/dev/null
out=$(m task show long)
has "show gives the checkpoint whole" "$out" "state line two"
hasnt "show drops notes before the checkpoint" "$out" "old finding"
has "show keeps notes after it" "$out" "new finding"
has "a much smaller checkpoint is flagged" "$(echo "short" | m task log long checkpoint)" "gives both"
out=$(m task show long)
has "the state checkpoint stays in show after a much smaller one" "$out" "state line two"
has "the smaller one follows it" "$out" "much smaller, so the one above is kept"
has "notes between the state checkpoint and a much smaller one stay shown" "$out" "new finding"
ok "a whole state replaces both" "$(printf 'new state one\nnew state two\n' | m task log long checkpoint; m task show long | grep -c 'state line two\|much smaller')" "0"
echo done | m task close long >/dev/null

# --- files ---
F=$(m task files ship); ok "files prints the directory" "$F" "$J/ship.files"
ok "files creates it" "$(test -d "$F"; echo $?)" 0
echo 'echo rollback' > "$F/rollback.sh"; ok "files are written freely" $? 0
m task files nosuch >/dev/null 2>&1; ok "files of an unknown task refused" $? 2

# --- close ---
echo x | m task close nosuch >/dev/null 2>&1; ok "close unknown refused" $? 2
printf '' | m task close ship >/dev/null 2>&1; ok "close needs a result" $? 2
out=$(sleep 5 | MEMORY_3LAYER_STDIN_WAIT=1 m task close ship 2>&1); ok "close does not hang on an open empty stdin" $? 2
echo "Shipped v1" | m task close ship >/dev/null; ok "close works" $? 0
ok "journal left the active list" "$(test -e "$J/ship.md"; echo $?)" 1
A=$(ls "$J"/archive/*/ship.md); ok "journal archived whole" "$(grep -c 'just a note' "$A")" 1
ok "files moved with the journal" "$(cat "${A%.md}.files/rollback.sh")" "echo rollback"
ok "no files dir left behind" "$(test -e "$J/ship.files"; echo $?)" 1
ok "files of a closed task found" "$(m task files ship)" "${A%.md}.files"
# Tasks closed in the same second sort by their random record id, so the order isn't fixed.
has "state lists it as closed, with the result" "$(m state)" "ship: Shipped v1"
hasnt "and not as active" "$(m state)" "ship [active]"
out=$(m task show ship); has "closed task can be read" "$out" "Result: Shipped v1"; has "closed status" "$out" "[done]"
echo again | m task open ship >/dev/null; echo done2 | m task close ship >/dev/null
has "a name used again in a month: show gives the newest closed" "$(m task show ship)" "Result: done2"
ok "a reused name keeps the older journal" "$(find "$J/archive" -name 'ship*.md' | wc -l | tr -d ' ')" 2
git -C "$R" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
echo g | CLAUDE_CODE_SESSION_ID=sess-git m task open gitpos >/dev/null
printf '{"session_id":"sess-git","trigger":"manual"}' | bash "$REPO/hooks/pre-compact.sh" >/dev/null
has "the hook's record holds the position in git" "$(cat "$J/gitpos.md")" "Git: branch"

echo g | m task open longres >/dev/null
printf '%0200d\n' 0 | m task close longres >/dev/null 2>&1; ok "close refuses a long first line" $? 2
ok "and the task stays open" "$(test -e "$J/longres.md"; echo $?)" 0
printf 'Short.\n%0200d\n' 0 | m task close longres >/dev/null; ok "long text below a short first line is fine" $? 0
out=$(TASK_CLOSED_BYTES=60 m state); has "closed list past its limit counts the rest" "$out" "and 2 older"
out=$(cd "$R" && echo '{"hook_event_name":"SessionStart","session_id":"sess-two"}' | m context)
hasnt "closed task unbinds" "$out" "This session works on"

# --- redact ---
echo g | m task open red >/dev/null; printf 'oops plain password\nsecond line\n' | m task log red note
id=$(grep ' note ' "$J/red.md" | cut -d' ' -f2)
m task redact red "$id" >/dev/null; ok "redact works" $? 0
hasnt "redact removes the text" "$(cat "$J/red.md")" "oops"
hasnt "redact removes all of it" "$(cat "$J/red.md")" "second line"
ok "redact keeps the record" "$(grep -c "$id" "$J/red.md")" 1
has "redact keeps the goal" "$(m task show red)" "Goal: g"
m task redact red nosuch >/dev/null 2>&1; ok "redact unknown refused" $? 2

# --- stash ---
out=$(printf 'long text\n' | m core stash "Old findings"); has "stash prints the line to leave" "$out" "Old findings: see CORE.archive."
has "stash writes the archive" "$(cat "$P"/CORE.archive.*.md)" "long text"
echo "$FAKE" | m core stash t >/dev/null 2>&1; ok "stash refuses a secret" $? 2
ok "projects sees it" "$(m projects)" "github.com/o/r"

# --- guard ---
H="$HOME/.local/share/memory-3layer"
jj() { python3 -c 'import json,sys; print(json.dumps({"tool_name":sys.argv[1],"tool_input":dict(zip(sys.argv[2::2],sys.argv[3::2]))}))' "$@"; }
g() { bash "$BIN" guard >/dev/null 2>"$T/err"; echo $?; }
ok "guard: Write to a journal" "$(jj Write file_path "$J/red.md" content x | g)" 2
ok "guard: Edit of a journal" "$(jj Edit file_path "$J/red.md" new_string x | g)" 2
has "guard: says how" "$(jj Edit file_path "$J/red.md" new_string x | g >/dev/null; cat "$T/err")" "memory-3layer task log"
ok "guard: Read of a journal" "$(jj Read file_path "$J/red.md" | g)" 0
ok "guard: redirect" "$(jj Bash command "echo x >> $J/red.md" | g)" 2
ok "guard: sed -i" "$(jj Bash command "sed -i s/a/b/ $J/red.md" | g)" 2
ok "guard: rm" "$(jj Bash command "rm $J/red.md" | g)" 2
ok "guard: mv" "$(jj Bash command "mv $J/red.md /tmp/x" | g)" 2
ok "guard: tilde path" "$(jj Bash command "echo x > ~/.local/share/memory-3layer/projects/a/_tasks/b.md" | g)" 2
ok "guard: a task's files dir is writable" "$(jj Write file_path "$J/red.files/x.sh" content x | g)" 0
ok "guard: shell write into the files dir" "$(jj Bash command "echo x > $J/red.files/x.sh" | g)" 0
ok "guard: a shell command in the files dir itself" "$(jj Bash command "cd $J/red.files && sed -i s/a/b/ x.sh" | g)" 0
ok "guard: a copy into the files dir, named without a slash" "$(jj Bash command "cp /tmp/x.sh $J/red.files" | g)" 0
ok "guard: the journal next to it is still closed" "$(jj Bash command "sed -i s/a/b/ $J/red.md" | g)" 2
ok "guard: the client passes" "$(jj Bash command "echo x | memory-3layer task log red note" | g)" 0
ok "guard: Edit of CORE.md is fine" "$(jj Edit file_path "$P/CORE.md" new_string x | g)" 0
ok "guard: secret into CORE.md" "$(jj Edit file_path "$P/CORE.md" new_string "$FAKE" | g)" 2
ok "guard: a repo's own _tasks dir" "$(jj Write file_path "$R/_tasks/a.md" content x | g)" 0

# --- a record carries the code revision ---
git -C "$R" -c user.name=t -c user.email=t@t commit -q --allow-empty -m one; git -C "$R" checkout -q -b feat/x
printf 'goal\n' | m task open rev >/dev/null; printf 'step with a revision\n' | m task log rev next >/dev/null
ok "revision: in the header" "$(grep -c " next s:[^ ]* r:$(git -C "$R" rev-parse --short HEAD) b:feat/x\$" "$J/rev.md")" 1
has "revision: such a record is read" "$(m task show rev --brief)" "step with a revision"

# --- CORE.md changes are logged with the revision; a line at the user's word is watched ---
tick() { printf '{"hook_event_name":"PostToolUse","session_id":"sess-one"}' | m sync tick; }
printf '\n# Rules\n- Never restart the queue by hand. [user 2026-11-18]\n- plain fact\n' >> "$P/CORE.md"
tick >/dev/null; sleep 1.1
logged() { cat "$P"/CORE.log.*.md 2>/dev/null | grep -c "^## .* core s:sess-one r:[0-9a-f]* b:feat/x h:[0-9-]*\$"; }
was=$(logged); printf -- '- another fact\n' >> "$P/CORE.md"; tick >/dev/null; tick >/dev/null
ok "core log: one record for the change" "$(( $(logged) - was ))" 1
has "core log: the record is the diff" "$(cat "$P"/CORE.log.*.md)" "+- another fact"
sleep 1.1; grep -v 'Never restart' "$P/CORE.md" > "$P/c.tmp"; mv "$P/c.tmp" "$P/CORE.md"
has "core log: a user line that is gone is reported" "$(tick)" "Never restart the queue by hand"
ok "core log: reported once" "$(tick)" ""

# --- an overflowing brief is told to the agent that wrote it, at the write ---
sleep 1.1; cp "$P/CORE.md" "$T/core.bak"
python3 - "$P/CORE.md" <<'P'
import sys
p=sys.argv[1]; s=open(p).read().replace("# Brief\n","# Brief\n"+"- длинное правило проекта\n"*20,1); open(p,"w").write(s)
P
has "brief over the limit: said at the write" "$(CORE_BRIEF_CHARS=200 tick)" "You just changed CORE.md"

# --- a rule marked [path: ...] comes when that path is touched, once a session ---
mkdir -p "$R/tools"; echo a > "$R/tools/pub.sh"; git -C "$R" add tools; git -C "$R" -c user.name=t -c user.email=t@t commit -q -m tools
sleep 1.1; printf -- '- Publish only over SSH. [path: tools/, docs/*.md]\n' >> "$P/CORE.md"; tick >/dev/null
hint() { printf '{"session_id":"%s","tool_name":"Read","tool_input":{"file_path":"%s"}}' "$1" "$2" | m hint; }
has "path rule: given for a file under it" "$(hint s-h "$R/tools/pub.sh")" "Publish only over SSH"
ok "path rule: once a session" "$(hint s-h "$R/tools/pub.sh")" ""
ok "path rule: not for another path" "$(hint s-h2 "$R/README.md")" ""
sub=$(printf '{"session_id":"s-h","agent_id":"agent-1","tool_name":"Read","tool_input":{"file_path":"%s"}}' "$R/tools/pub.sh" | m hint)
has "path rule: a subagent of the session is told too" "$sub" "Publish only over SSH"
out=$(echo '{"hook_event_name":"SubagentStart","session_id":"s-h","agent_id":"agent-1","agent_type":"Explore"}' | m context --part subagent)
has "subagent: answered as SubagentStart" "$out" '"hookEventName":"SubagentStart"'
has "subagent: told to report, not to write" "$out" "You are a subagent"
hasnt "subagent: no tasks" "$out" "memory-3layer task open"
echo b > "$R/tools/pub.sh"; git -C "$R" -c user.name=t -c user.email=t@t commit -qam change
has "path rule: a path changed since is marked" "$(hint s-h3 "$R/tools/pub.sh")" "changed in 1 commits since"
cp "$T/core.bak" "$P/CORE.md"; tick >/dev/null

# --- a write into the harness's own memory goes through, with a word on where lasting things go ---
nm() { printf '{"session_id":"%s","cwd":"%s","tool_name":"%s","tool_input":{"file_path":"%s"}}' "$1" "$R" "$2" "$HOME/.claude/projects/-r/memory/x.md" | m hint; }
has "native memory: a write is told where CORE.md is" "$(nm s-nm Write)" "$P/CORE.md"
ok "native memory: once a session" "$(nm s-nm Write)" ""
ok "native memory: a read is not" "$(nm s-nm2 Read)" ""

# --- a part of the context stays within what a harness gives the agent whole ---
len() { python3 -c 'import json,sys; print(len(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"]))'; }
part() { echo "{\"hook_event_name\":\"SessionStart\",\"source\":\"$2\",\"session_id\":\"sess-big\"}" | CLAUDE_CODE_SESSION_ID= m context --part "$1"; }
echo g | CLAUDE_CODE_SESSION_ID=sess-big m task open big >/dev/null
for i in 1 2 3; do python3 -c 'print("состояние задачи, строка\n" * 210)' | CLAUDE_CODE_SESSION_ID=sess-big m task log big checkpoint >/dev/null; done
echo "the step ahead" | CLAUDE_CODE_SESSION_ID=sess-big m task log big next
for i in $(seq 1 12); do echo g | m task open "filler-$i" >/dev/null; printf 'Result of filler %s, a sentence of some length to fill the list of closed tasks.\n' "$i" | m task close "filler-$i" >/dev/null; done
cp "$P/CORE.md" "$T/core.bak"
{ printf '# Brief\n'; python3 -c 'print("- правило проекта, которое нужно знать\n" * 120)'; printf '# Rest\n'; } > "$P/CORE.md"
python3 -c 'print("кто я: строка профиля\n" * 900)' > "$(m path identity)"
for src in startup compact resume; do
  sz=$(part project $src | len); ok "project part within the limit ($src)" "$(( sz <= 9500 ))" 1
done
out=$(part project compact | python3 -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])')
has "a cut task keeps its next" "$out" "Next: the step ahead"
has "a cut names where the rest is" "$out" "memory-3layer task show big"
has "a cut brief says so" "$out" "BRIEF CUT"
has "the rules stay" "$out" "Journals are written only through these commands"
hasnt "the project part has no profile" "$out" "кто я"
sz=$(part identity startup | len); ok "identity part within the limit" "$(( sz <= 9500 ))" 1
has "a cut profile says so" "$(part identity startup)" "PROFILE CUT"
sz=$(m context </dev/null | wc -c); ok "without --part nothing is cut" "$(( sz > 20000 ))" 1
has "without --part the profile is in" "$(m context </dev/null)" "кто я"
printf 'who i am\n' > "$(m path identity)"; cp "$T/core.bak" "$P/CORE.md"
has "identity part gives the profile" "$(part identity startup)" "who i am"
ok "identity part is valid json" "$(part identity startup | python3 -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["hookEventName"])')" SessionStart
rm "$(m path identity)"; ok "no profile: the identity part says nothing" "$(part identity startup)" ""
printf 'who i am\n' > "$(m path identity)"
echo done | CLAUDE_CODE_SESSION_ID=sess-big m task close big >/dev/null

# --- the journal of hook runs ---
start() { printf '{"hook_event_name":"SessionStart","source":"%s","session_id":"%s"}' "$1" "$2" | CLAUDE_CODE_SESSION_ID= m context ${3:+--part "$3"} >/dev/null; }
compact() { printf '{"session_id":"%s","trigger":"auto"}' "$1" | bash "$REPO/hooks/pre-compact.sh" >/dev/null; }
before=$(wc -l < "$L"); m context >/dev/null; m context --part project >/dev/null
ok "hook journal: a context asked for by hand is no hook run" "$(wc -l < "$L" | tr -d ' ')" "$(echo $before)"
start startup sess-two project
has "hook journal: a session start, its source and its task" "$(last)" "SessionStart ok sess-two github.com/o/r source=startup part=project chars="
has "hook journal: the task the session is bound to" "$(last)" " task=ship"
start startup sess-two identity
has "hook journal: the profile is a run of its own" "$(last)" "SessionStart ok sess-two github.com/o/r source=startup part=identity chars="
CONTEXT_CHARS=1600 start resume sess-two project
has "hook journal: a context that was cut is a degraded run" "$(last)" "SessionStart degraded sess-two github.com/o/r source=resume part=project"
has "hook journal: and says what was cut" "$(last)" " cut="
echo '{"session_id":"sess-two","reason":"logout"}' | bash "$REPO/hooks/session-end.sh"
ok "hook journal: the end of a session" "$(last | cut -d' ' -f2-)" "SessionEnd ok sess-two github.com/o/r reason=logout"
rm "$L"; has "hooks: nothing recorded yet" "$(m hooks)" "No hook run is recorded yet"
compact idle-a; start resume idle-a project; start resume idle-a identity
compact live-b; start compact live-b project
compact twice-c; compact twice-c
compact lone-d
out=$(m hooks)
has "hooks: runs by event" "$out" "PreCompact    ok 5"
has "hooks: compactions counted" "$out" "Compactions: 5."
has "hooks: a compaction followed by a compact start" "$out" "compact  1"
has "hooks: a compaction followed by a resume" "$out" "resume   1  (compacted while idle"
has "hooks: a compaction followed by another" "$out" "none     1"
has "hooks: a compaction with no session start yet" "$out" "not yet  2"
hasnt "hooks: no faults, no list of them" "$out" "Degraded and failed"
echo goal | CLAUDE_CODE_SESSION_ID=sess-j m task open jrn >/dev/null
printf '{"session_id":"sess-j","transcript_path":"%s"}' "$T/none.jsonl" | bash "$REPO/hooks/pre-compact.sh" >/dev/null
has "hooks: a degraded run is listed" "$(m hooks)" "PreCompact  degraded  github.com/o/r  trigger=unknown task=jrn turns=0 transcript=missing"
sed -i.bak 's/^[0-9-]*T/2001-01-01T/' "$L"; rm -f "$L.bak"
has "hooks: old runs are left out" "$(m hooks)" "  none"
has "hooks: --days reaches them" "$(m hooks --days 20000)" "Compactions: 6."
m hooks --days x >/dev/null 2>&1; ok "hooks: --days takes a number" $? 2
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do HOOK_LOG_BYTES=1000 start startup "roll-$i" project; done
sz=$(wc -c < "$L"); ok "hook journal: kept under its limit" "$(( sz <= 1000 && sz > 0 ))" 1
has "hook journal: the newest run stays" "$(tail -n1 "$L" | cut -f4)" "roll-12"
ok "hook journal: it starts at a whole line" "$(head -n1 "$L" | cut -f2)" "SessionStart"

echo; if [[ $fail -eq 0 ]]; then echo "all $n passed"; else echo "FAILED"; exit 1; fi
