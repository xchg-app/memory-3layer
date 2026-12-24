#!/usr/bin/env python3
"""Sessions of this machine's agents that left nothing in memory. Called by bin/memory-3layer.

Reads the session records of Claude Code, Qwen Code and Kimi Code, and never changes them. Under
WSL also those of the desktop apps in the Windows profile. A session has left a trace when its agent
ran a task or core command, or wrote a memory file. What was read is cached by size and time: the
records are large, and only what changed is read again.
"""
import glob, json, os, re, subprocess, sys, time

HOME = os.path.expanduser("~")
STATE = os.path.join(os.environ["MEMORY_3LAYER_STATE"], "sessions")
CLIENT = os.environ["MEMORY_3LAYER_CLIENT"]
MIN_TURNS = 2          # one question is no work to keep
IDLE = 3600            # a session younger than this may still be going on
RECENT = 14 * 86400    # what a session start speaks of
VERSION = 2           # of the index: raise it when reading changes
TRACE_CMD = re.compile(r"\b(task\s+(open|log|close)|core\s+stash)\s")
TRACE_FILE = re.compile(r"(/CORE[^/]*\.md|/IDENTITY\.md|/SESSION\.md)$")
NOISE = ("<command", "<local-command", "<system-reminder", "<task-notification", "<bash-", "<notification", "<hook_result",
         "This session is being continued", "[Request interrupted", "Caveat:")


def windows_homes():
    users = os.environ.get("MEMORY_3LAYER_WINDOWS_USERS", "/mnt/c/Users")   # empty: leave Windows alone
    return [p for p in glob.glob(users + "/*") if os.path.isdir(p + "/AppData")] if users else []


def files():
    """(app, session id, path of the record)"""
    claude = os.environ.get("CLAUDE_CONFIG_DIR") or HOME + "/.claude"
    kimi = os.environ.get("KIMI_CODE_HOME") or HOME + "/.kimi-code"
    roots = [("claude-code", claude + "/projects/*/*.jsonl"), ("qwen-code", HOME + "/.qwen/projects/*/*.jsonl"),
             ("qwen-code", HOME + "/.qwen/projects/*/chats/*.jsonl"), ("kimi-code", kimi + "/sessions/*/*/agents/main/wire.jsonl")]
    for w in windows_homes():
        roots += [("claude-desktop", w + "/.claude/projects/*/*.jsonl"),
                  ("kimi-desktop", w + "/AppData/Roaming/kimi-desktop/daimon-share/daimon/runtime/kimi-code/home/sessions/*/*/agents/main/wire.jsonl")]
    for app, pattern in roots:
        for f in glob.glob(pattern):
            sid = f.split("/")[-4] if f.endswith("/wire.jsonl") else os.path.basename(f)[:-6]
            if not sid.startswith("ctitle"):   # Kimi Desktop makes a title in a session of its own
                yield app, sid, f


def texts(c):
    if isinstance(c, str):
        return c
    return "\n".join(p["text"] for p in c or [] if isinstance(p, dict) and isinstance(p.get("text"), str) and not p.get("thought"))


def events(path):
    """(kind, text or (tool, input), time, cwd): kind is user, agent, tool or title"""
    with open(path, errors="replace") as fh:
        for line in fh:
            try:
                d = json.loads(line)
            except ValueError:
                continue
            if not isinstance(d, dict):
                continue
            t = d.get("type")
            if path.endswith("/wire.jsonl"):
                when = d.get("time")
                if t == "turn.prompt":
                    yield "user", re.sub(r"^\s*<meta [^>]*/>\s*", "", texts(d.get("input"))), when, ""
                elif t == "context.append_loop_event":
                    e = d.get("event") or {}
                    if e.get("type") == "tool.call":
                        yield "tool", (e.get("name"), e.get("args")), when, ""
                    elif e.get("type") == "content.part":
                        yield "agent", texts([e.get("part")]), when, ""
                continue
            if t in ("ai-title", "custom-title"):
                yield "title", d.get("customTitle") or d.get("aiTitle") or d.get("title") or "", None, ""
            m = d.get("message")
            if t not in ("user", "assistant") or not isinstance(m, dict) or d.get("isMeta") or d.get("isSidechain"):
                continue
            c, cwd = m.get("content") or m.get("parts"), d.get("cwd") or ""
            if t == "assistant":
                for p in c if isinstance(c, list) else []:
                    call = p.get("functionCall") if isinstance(p, dict) else None
                    if call:
                        yield "tool", (call.get("name"), call.get("args")), d.get("timestamp"), cwd
                    elif isinstance(p, dict) and p.get("type") == "tool_use":
                        yield "tool", (p.get("name"), p.get("input")), d.get("timestamp"), cwd
            text = texts(c)
            if t == "user":
                text = re.sub(r"<system-reminder>.*?</system-reminder>", "", text, flags=re.S)
            if text.strip():
                yield ("user" if t == "user" else "agent"), text.strip(), d.get("timestamp"), cwd


def is_user(text):
    return bool(text.strip()) and not text.lstrip().startswith(NOISE)


def is_trace(tool, args):
    if not isinstance(args, dict):
        return False
    if tool in ("Write", "Edit", "MultiEdit", "write_file", "edit"):
        return bool(TRACE_FILE.search(str(args.get("file_path") or args.get("path") or "").replace("\\", "/")))
    code = str(args.get("code") or "")   # Qwen Code's CodeMode: a script that calls the tools
    return bool(TRACE_CMD.search(str(args.get("command") or code))
                or re.search(r"tools\.(Write|Edit)\(\{[^}]*?/(CORE|IDENTITY)\.md", code))


def read(app, path):
    turns, traced, title, first, cwd = 0, 0, "", "", ""
    for kind, what, _, where in events(path):
        cwd = cwd or where
        if kind == "title":
            title = what or title
        elif kind == "user" and is_user(what):
            turns += 1
            first = first or what
        elif kind == "tool" and not traced and is_trace(*what):
            traced = 1
    if path.endswith("/wire.jsonl"):
        try:
            with open(os.path.join(os.path.dirname(path), "../../state.json")) as fh:
                s = json.load(fh)
            cwd, title = s.get("cwd") or "", re.sub(r"^\s*<meta [^>]*/>\s*", "", s.get("title") or "")
        except (OSError, ValueError):
            pass
    return {"turns": turns, "traced": traced, "title": " ".join((title or first).split())[:100], "cwd": cwd}


def project(cwd, known):
    """The project of a directory; "" where there is none: a scratch directory of an app, a removed one."""
    if cwd not in known:
        d = re.sub(r"^[\\/]{2}wsl(\.localhost|\$)[\\/][^\\/]+", "", cwd, flags=re.I).replace("\\", "/")
        known[cwd] = ""
        if d.startswith("/") and os.path.isdir(d) and d != HOME:
            r = subprocess.run(["bash", CLIENT, "key", d], capture_output=True, text=True, stdin=subprocess.DEVNULL)
            known[cwd] = r.stdout.strip() if r.returncode == 0 else ""
    return known[cwd]


def load(name, default):
    try:
        with open(os.path.join(STATE, name)) as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return default


def save(name, data):
    os.makedirs(STATE, mode=0o700, exist_ok=True)
    tmp = os.path.join(STATE, "%s.%d" % (name, os.getpid()))
    with open(os.open(tmp, os.O_WRONLY | os.O_CREAT, 0o600), "w") as fh:
        json.dump(data, fh, ensure_ascii=False)
    os.replace(tmp, os.path.join(STATE, name))


def scan():
    old = load("index.json", {})
    old = old.get("files", {}) if old.get("version") == VERSION else {}
    new, known = {}, {}
    for app, sid, path in files():
        try:
            st = os.stat(path)
        except OSError:
            continue
        r = old.get(path)
        if not r or (r["size"], r["mtime"]) != (st.st_size, int(st.st_mtime)):
            r = read(app, path)
            r.update(app=app, id=sid, size=st.st_size, mtime=int(st.st_mtime), key=project(r["cwd"], known))
        new[path] = r
    save("index.json", {"version": VERSION, "files": new})
    return new


def missed(index):
    done, now = load("done.json", {}), time.time()
    rows = [dict(r, path=p) for p, r in index.items()
            if not r["traced"] and r["turns"] >= MIN_TURNS and now - r["mtime"] > IDLE and r["id"] not in done]
    return sorted(rows, key=lambda r: -r["mtime"])


def find(sid):
    hits = [(p, r) for p, r in scan().items() if r["id"].replace("session_", "").startswith(sid.replace("session_", ""))]
    if len(hits) != 1:
        sys.exit("memory-3layer: %s session starts with %s" % ("no" if not hits else "more than one", sid))
    return hits[0]


def clean(text):
    """A line with a secret in it is not shown."""
    r = subprocess.run(["bash", CLIENT, "secret", "lines"], input=text, capture_output=True, text=True)
    if r.returncode:
        sys.exit("memory-3layer: the check for secrets did not run, nothing is shown")
    bad = {int(n) for n in r.stdout.split()}
    return "\n".join("[a line with a secret is left out]" if i in bad else l for i, l in enumerate(text.split("\n"), 1))


def main(argv):
    cmd = argv[0] if argv else "list"
    if cmd == "scan":
        scan()
    elif cmd == "hint":
        # from the index alone: a session start does not wait for the records to be read
        index, now = load("index.json", {}).get("files", {}), time.time()
        n = [r for r in missed(index) if now - r["mtime"] < RECENT and r["key"] in (argv[1:] or [""])]
        if n:
            print("%d recent session%s of this project left nothing in memory, the last on %s. When the user's request is done, or if it bears on it: memory-3layer sessions lists them, sessions show <id> gives the talk. Record what must last (decisions, facts, unfinished work, not the talk), then sessions done <id>. Ask the user before recording anything personal."
                  % (len(n), "" if len(n) == 1 else "s", time.strftime("%Y-%m-%d", time.localtime(n[0]["mtime"]))))
    elif cmd == "list":
        key = argv[argv.index("--project") + 1] if "--project" in argv else None
        rows = [r for r in missed(scan()) if key is None or r["key"] == key]
        for r in rows:
            print("%s  %s  %-14s %3d turns  %s\n    %s" % (r["id"].replace("session_", "")[:13], time.strftime("%Y-%m-%d", time.localtime(r["mtime"])),
                  r["app"], r["turns"], r["key"] or "no project", clean(r["title"])))
        print("%d sessions left nothing in memory." % len(rows))
    elif cmd == "show" and len(argv) == 2:
        path, r = find(argv[1])
        out = ["%s, %d turns, %s" % (r["app"], r["turns"], r["key"] or r["cwd"])]
        for kind, what, _, _ in events(path):
            if kind == "agent" or kind == "user" and is_user(what):
                out.append("\n[%s]\n%s" % (kind, what))
        print(clean("\n".join(out)))
    elif cmd == "done" and len(argv) >= 2:
        done = load("done.json", {})
        for sid in argv[1:]:
            done[find(sid)[1]["id"]] = int(time.time())
        save("done.json", done)
    else:
        sys.exit("usage: memory-3layer sessions [--here] | show <id> | done <id>...")


main(sys.argv[1:])
