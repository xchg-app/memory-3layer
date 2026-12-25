#!/usr/bin/env python3
"""Sessions of this machine's agents: which left nothing in memory, and the log of what was said
and what failed in them (docs/sessions.md). Called by bin/memory-3layer.

Reads the session records of Claude Code, Qwen Code and Kimi Code, and never changes them. Under
WSL also those of the desktop apps in the Windows profile. A session has left a trace when its agent
ran a task or core command, or wrote a memory file. What was read is cached by size and time: the
records are large, and only what changed is read again.
"""
import datetime, fcntl, glob, json, os, re, subprocess, sys, time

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


def lines(path, start=0):
    """The records of a file from a place in it, and where the next one starts. A line still being written waits."""
    with open(path, "rb") as fh:
        fh.seek(start)
        for line in fh:
            if not line.endswith(b"\n"):
                return
            start += len(line)
            try:
                d = json.loads(line.decode("utf-8", "replace"))
            except ValueError:
                continue
            if isinstance(d, dict):
                yield d, start


def events(path, start=0, seen=None):
    """(kind, text or (tool, input, id), time, cwd): kind is user, agent, tool, failed, passed or title.
    seen, a dict, is told how far the file was read and whether a program ran the session."""
    seen = {} if seen is None else seen
    for d, seen["end"] in lines(path, start):
        t = d.get("type")
        if path.endswith("/wire.jsonl"):
            when = d.get("time")
            if t == "turn.prompt":
                yield "user", re.sub(r"^\s*<meta [^>]*/>\s*", "", texts(d.get("input"))), when, ""
            elif t == "context.append_loop_event":
                e = d.get("event") or {}
                if e.get("type") == "tool.call":
                    yield "tool", (e.get("name"), e.get("args"), e.get("toolCallId")), when, ""
                elif e.get("type") == "tool.result":
                    r = e.get("result") or {}
                    yield "failed" if r.get("isError") else "passed", (e.get("toolCallId"), texts(r.get("output"))), when, ""
                elif e.get("type") == "content.part":
                    yield "agent", texts([e.get("part")]), when, ""
            continue
        if t in ("ai-title", "custom-title"):
            yield "title", d.get("customTitle") or d.get("aiTitle") or d.get("title") or "", None, ""
        m = d.get("message")
        if t not in ("user", "assistant") or not isinstance(m, dict) or d.get("isMeta") or d.get("isSidechain"):
            continue
        c, cwd = m.get("content") or m.get("parts"), d.get("cwd") or ""
        seen["program"] = seen.get("program") or d.get("entrypoint") == "sdk-cli"
        if t == "assistant":
            for p in c if isinstance(c, list) else []:
                call = p.get("functionCall") if isinstance(p, dict) else None
                if call:
                    yield "tool", (call.get("name"), call.get("args"), call.get("id")), d.get("timestamp"), cwd
                elif isinstance(p, dict) and p.get("type") == "tool_use":
                    yield "tool", (p.get("name"), p.get("input"), p.get("id")), d.get("timestamp"), cwd
        for p in c if t == "user" and isinstance(c, list) else []:
            if isinstance(p, dict) and p.get("type") == "tool_result":
                yield "failed" if p.get("is_error") else "passed", (p.get("tool_use_id"), texts(p.get("content"))), d.get("timestamp"), cwd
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
        elif kind == "tool" and not traced and is_trace(*what[:2]):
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


def no_keys(text):
    return re.sub(r"-----BEGIN [A-Z ]*PRIVATE KEY.*?(-----END [A-Z ]*PRIVATE KEY[A-Z ]*-----|\Z)", "[a private key is left out]", text, flags=re.S)


def clean(text):
    """A line with a secret in it is not shown, nor a private key, which is many lines."""
    text = no_keys(text)
    r = subprocess.run(["bash", CLIENT, "secret", "lines"], input=text, capture_output=True, text=True)
    if r.returncode:
        sys.exit("memory-3layer: the check for secrets did not run, nothing is shown or written")
    bad = {int(n) for n in r.stdout.split()}
    return "\n".join("[a line with a secret is left out]" if i in bad else l for i, l in enumerate(text.split("\n"), 1))


# The log of sessions: what the person said, the end of the answer they replied to, and what failed.
# It lies beside the store of secrets and not in memory: sync of any version sends what is in memory.

LOG = os.environ.get("MEMORY_3LAYER_SESSION_LOG_DIR", "")
CUT = {"said": 6000, "to": 1200, "call": 400, "error": 600}
LOOK = 12              # a failed call is followed for this many calls
PATHS = ("file_path", "path", "notebook_path")
REFUSED = (("person", re.compile(r"The user doesn't want to|user (rejected|declined|denied)", re.I)),
           ("guard", re.compile(r"Permission for this action was denied|auto mode classifier|blocked by classifier|hook error|BLOCKED", re.I)))
# People write a password in plain words, which the common check does not take for a secret.
WORDS = re.compile(r"((?<![^\W_])(?:парол\w{0,9}|\w{0,20}passw\w{0,9}|pwd|токен\w{0,9}|token|секрет\w{0,9}|secret|api[ _-]?key)(?!://)[\"'`*]{0,4}(?:\s{1,4}[^\s:=]{1,20}){0,2}?\s{0,4}[:=—–-]{0,3}\s{0,4}[\"'`*]{0,4})"
                   r"(?!secret://|//|\$)(?=[^\s\"'`]{0,80}[A-Za-z])(?=[^\s\"'`]{0,80}[\d!@#%^&])([^\s\"'`]{6,})"
                   r"|((?<![^\W_])(?:парол\w{0,9}|\w{0,20}passw\w{0,9}|pwd)[\"'`*]{0,4}\s{0,4}[:=—–-]{0,3}\s{0,4}[\"'`])(?!secret://|\$)([^\s\"'`]{4,})", re.I)


def cut(text, n):
    """The beginning says what it is about, the end what came of it."""
    text = text.strip()
    return text if len(text) <= n else text[:n // 3].rstrip() + "\n[...]\n" + text[-(n - n // 3):].lstrip()


def call_text(args):
    if not isinstance(args, dict):
        return str(args or "")
    for k in ("command", "code") + PATHS:     # what is written to a file is not logged, only which file
        if args.get(k):
            return str(args[k])
    return json.dumps(args, ensure_ascii=False)


def alike(a, b):
    a, b = (set(re.findall(r"[\w./-]{2,}", x)) for x in (a, b))
    return bool(a and b) and len(a & b) >= 0.6 * min(len(a), len(b))


def stamp(when):
    if isinstance(when, (int, float)):
        return datetime.datetime.fromtimestamp(when / 1000, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    return re.sub(r"\.\d+", "", str(when or ""))


def collect(app, sid, path, skip, known):
    """Writes to the log what is new in one session's record since the last time."""
    name = "log/" + re.sub(r"[^\w-]", "_", app + "-" + sid) + ".json"
    st = load(name, {"end": 0, "path": path})
    size = os.path.getsize(path)
    if size <= st["end"] or st.get("skip"):
        return
    seen = {"end": st["end"], "program": st.get("program")}
    new = list(events(path, st["end"], seen))
    st.update(end=seen["end"], program=seen["program"])
    if "key" not in st:
        where = next((w for *_, w in new if w), "") or read(app, path)["cwd"]
        if not where:
            return
        st["key"] = project(where, known)
    # Nobody spoke in a session that a program ran, nor in a directory some program keeps for itself.
    key = st["key"]
    if not key or st["program"] or key.startswith(("local/.", "local/tmp")):
        return save(name, dict(st, skip=True))
    if key in skip:
        return            # may be allowed later, then it is read from where the log stopped
    # One check for secrets for all the text; cut after it, as half a secret is not recognized.
    text = [clean_part(call_text(w[1]) if k == "tool" else w[1] if k == "failed" else "" if k == "passed" else w) for k, w, *_ in new]
    whole = clean("\n\x1e\n".join(text)).split("\n\x1e\n") if text else []
    if len(whole) != len(new):
        sys.exit("memory-3layer: the session log could not be checked for secrets, nothing is written")
    calls, opened, rows, count = st.get("calls", {}), st.get("open", []), [], st.get("count", 0)
    for (kind, what, when, _), t in zip(new, whole):
        if kind == "agent":
            st["tail"] = cut(t, CUT["to"])
        elif kind == "user" and is_user(t):
            rows.append({"at": stamp(when), "said": cut(t, CUT["said"]), "to": st.pop("tail", "")})
        elif kind == "tool":
            calls[str(what[2])] = [what[0], cut(t, CUT["call"])]
        elif kind in ("failed", "passed"):
            tool, call = calls.pop(str(what[0]), ("", ""))
            if not tool:
                continue
            if kind == "failed":
                error = re.sub(r"</?tool_use_error>", "", t).strip()
                if re.fullmatch(r"(Exit code \d+)?", error) or error.startswith("Cancelled"):
                    continue        # a search that found nothing, a call dropped with its neighbour
                count += 1
                row = {"at": stamp(when), "n": count, "tool": tool, "call": call, "error": cut(error, CUT["error"])}
                by = next((who for who, sign in REFUSED if sign.search(error[:400])), None)
                if by:
                    row["refused"] = by
                rows.append(row)
                opened.append([count, tool, call, 0])
            else:
                for o in opened:
                    o[3] += 1
                fixed = next((o for o in reversed(opened) if o[1] == tool and alike(o[2], call)), None)
                if fixed:
                    if fixed[2] != call:
                        rows.append({"at": stamp(when), "n": fixed[0], "then": call})
                    opened.remove(fixed)
                opened = [o for o in opened if o[3] < LOOK]
    st.update(calls=dict(list(calls.items())[-20:]), open=opened, count=count)
    if rows:
        if "file" not in st:
            st["file"] = os.path.join(key, "%s-%s-%s.jsonl" % ((rows[0]["at"] or time.strftime("%Y-%m-%d"))[:10], app, sid.replace("session_", "")[:13]))
            rows.insert(0, {"session": sid, "app": app, "project": key})
        out = os.path.join(LOG, st["file"])
        os.makedirs(os.path.dirname(out), mode=0o700, exist_ok=True)
        with open(os.open(out, os.O_RDWR | os.O_CREAT, 0o600), "r+b") as fh:
            # A run cut off between the two writes left rows the state does not know of.
            fh.truncate(min(st.get("size", 0), os.path.getsize(out)))
            fh.seek(0, 2)
            fh.write("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows).encode())
            st["size"] = fh.tell()
    save(name, st)


def clean_part(text):
    """The mark between the texts must not come from a text, and a huge output is not all read."""
    text = WORDS.sub(lambda m: (m[1] or m[3]) + "[left out]", no_keys(text.replace("\x1e", " ")))
    return text if len(text) <= 60000 else text[:20000] + "\n[...]\n" + text[-40000:]


def collect_all(sid, skip, days):
    os.umask(0o077)
    os.makedirs(os.path.join(STATE, "log"), exist_ok=True)
    known = {}
    with open(os.path.join(STATE, "log.lock"), "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        for app, s, path in files():
            if not sid or s == sid:
                try:
                    collect(app, s, path, skip, known)
                except OSError as e:
                    print("memory-3layer: session %s: %s" % (s, e), file=sys.stderr)
        if sid:
            return
        for f in glob.glob(STATE + "/log/*.json"):
            if not os.path.exists(load("log/" + os.path.basename(f), {}).get("path", "")):
                os.remove(f)
        for f in glob.glob(LOG + "/**/*.jsonl", recursive=True) if days > 0 else []:
            if time.time() - os.path.getmtime(f) > days * 86400:
                os.remove(f)


def main(argv):
    cmd = argv[0] if argv else "list"
    if cmd == "scan":
        scan()
    elif cmd == "log":
        collect_all(argv[1] if len(argv) > 1 else "", os.environ.get("SESSION_LOG_SKIP", "").replace(",", " ").split(), int(os.environ.get("SESSION_LOG_DAYS") or 365))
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
