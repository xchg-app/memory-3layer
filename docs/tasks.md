# Task journals and CORE.md

Status: an experiment, developed on `main` of the fork `xchg-app/memory-3layer` and published as version 8.

## Why

One `SESSION.md` per repository mixes everything: parallel tasks overwrite one `State`, permanent rules sit next to the next step, and the whole file loads at every start. A file edited by hand also can't be rotated or queried mechanically.

The split:

| | Task journal | `CORE.md` |
|---|---|---|
| Holds | one piece of work: progress, next step, blockers | live extracts the agent wants to keep: decisions, rules, findings |
| Written | only through the client, append-only | freely by the agent, rewritten when out of date |
| Rotated | mechanically, when the task closes | by the agent, when the size warning fires |
| Loaded | index line at start; the rest on request | the `# Brief` block at start; the rest on request |

`project.md` held what changes only at the user's word. That now lives in `CORE.md` as lines ending in `[user YYYY-MM-DD]`, which the agent does not remove, change or archive without permission. The rest of `CORE.md` is the agent's own judgment.

## Files

    projects/<key>/
      CORE.md                        replaces SESSION.md
      CORE.archive.YYYY-MM.md        parts moved out of CORE.md, search only
      _tasks/<slug>.md               active and blocked tasks
      _tasks/<slug>.files/           files the task needs beyond the session, written freely
      _tasks/archive/YYYY-MM/<slug>.md  closed tasks, complete, search only
      _tasks/archive/YYYY-MM/<slug>.files/  their files

`SESSION.archive*` files stay where they are, and search still finds them. The directory is `_tasks` because routing works from the path, and a repository can well be called `tasks`.

## Journal format

Markdown, so a person can read it and search can index it. The header line is strict, the body is free:

    ## 2026-10-31T20:07:29Z-a3f1 next s:53e2b2ce
    Tag v7.1.0 on origin/main and watch the release run.

The header holds a UTC time with a random suffix (the record's id; two machines can't collide), the type, and the session. The client writes all of it.

Types: `open`, `note`, `decision`, `next`, `blocker`, `checkpoint`, `close`. Task state is computed from the records:

- status: `done` after `close`; `blocked` if a `blocker` is the latest of `blocker` and `next`; otherwise `active`;
- stale: no record for `TASK_STALE_DAYS`, 7 by default;
- next step: the latest `next`. When it is older than `TASK_NEXT_STALE_DAYS`, 3 by default, the index says so (`next 4d old`) and `task show` asks to check it: an agent that did the work and did not log it is the common case.

## Commands

The body always comes through stdin, so an agent can't trip over quoting. That holds for a quoted heredoc (`<<'EOF'`), which the session context shows. In `echo "..." |` the shell still runs backticks and expands `$`, and the record is saved changed without an error: over half of the records in the first weeks were written that way.

    memory-3layer task open <slug>              # stdin: the goal
    memory-3layer task log <slug> <type>        # stdin: the record
    memory-3layer task resume <slug>            # bind this session, print the task's state
    memory-3layer task show <slug>              # state: goal, the last checkpoint whole, next, and after that checkpoint the last TASK_SHOW_DECISIONS decisions (5), the last TASK_SHOW_NOTES notes (2), each cut at TASK_SHOW_NOTE_CHARS (1500)
    memory-3layer task show <slug> --log        # the whole journal
    memory-3layer task show <slug> --brief      # one line, as in the index
    memory-3layer task files <slug>             # prints the task's files directory, creating it
    memory-3layer task close <slug>             # stdin: the result, required
    memory-3layer state                         # index: active and recent tasks (task list is the same)
    memory-3layer core stash <title>            # stdin: text to archive; prints a link to leave in its place

Each write takes a lock, scans the body for secrets, and refuses the whole record on a finding.

The session id comes from `CLAUDE_CODE_SESSION_ID`, with `--session` for harnesses that don't set one. Bindings live in `$STATE_DIR`, since they belong to one machine.

The guard blocks direct writes to `_tasks/`, including shell redirects. A mistake is corrected with a new record. The one exception is a `task redact` command for a secret that got through.

A command that names a task takes it from the project of the current directory. When the task isn't there and the session is bound to a task of that name in another project, that one is used, and the command says so: an agent that stepped into a scratch directory still means the task it works on.

The index shows the start of the last `next`. A `next` longer than `TASK_NEXT_CHARS` (300, `0` for never) is saved, and the answer asks for a note and a short next: in the first weeks a third to a half of them were reports on what was done. When that record first tells what was done and the step comes after a `next:` or `Дальше:` marker, the index shows the step. The session context says what each record type is for, because a long session loses the convention after a compaction: `note` is what was done and learned, `decision` a choice and why, `next` the step ahead.

Files a task needs beyond the session, such as scripts for a later rollback, go into the directory `task files <slug>` prints: `_tasks/<slug>.files/`. The guard lets those be written directly, and `task close` moves the directory to the archive with the journal.

## Checkpoints

Distillation is tied to `close`, and a long task doesn't close. Its journal grows (187 KB and 215 records in nine days on one real task), `task show` keeps giving the last five decisions and two notes, and the rest is reachable only through `--log`, which nobody reads at that size. The file's size itself costs nothing: the context gets the same 12 KB.

So a task gets a `checkpoint` record: the state of the whole task, written by the agent for one that sees nothing else. `task show` prints the latest checkpoint whole and lists only the decisions and notes after it. A checkpoint is limited to `TASK_CHECKPOINT_MAX_BYTES`, 10000 by default, and a larger one is refused, because it is shown every time.

Only the latest checkpoint is shown, so a later one written as a report on the last stretch hides the whole state an earlier one held. This happened on the same task within a day: a 6 KB state with the deploy commands and the production rules, then two 1.4 KB run reports. So a checkpoint under half the size of the one that holds the state does not replace it: `task show` prints the state checkpoint first and the latest smaller one after it, and the write says so. A checkpoint of at least half the size replaces both. Nothing is refused.

A checkpoint may be written before it is due. Agents do so when a task is handed over (a stage is done, the user ends the session, a deploy went out), and that is a good moment for one, as long as it is the whole state.

When the records after the last checkpoint pass `TASK_CHECKPOINT_BYTES`, 40000 by default and `0` for never, the index marks the task `checkpoint due`, and `task log` and `task show` ask for one on every call. Nothing is refused: a refused record is a lost record. Nothing asks before a compaction: an agent gets no turn there.

Records stay in the journal. Moving the older ones out would need a rule for sync, where another machine's copy brings them back, and the file's size has shown no cost.

## Closing a task

`task close` needs the result and moves the journal, complete, to `_tasks/archive/`, with its files directory. Before closing, the agent moves what must outlive the task into `CORE.md`. The session context says that a task whose work is done is closed, because an agent left to itself keeps finished tasks open. There are no separate stubs: the list of closed tasks is computed from the archive's `close` records, so nothing else grows.

The first line of the result is what a later session sees of the task: the list of closed tasks shows the day, the name and that line. So `close` refuses a first line over 160 characters (`TASK_CLOSED_CHARS`), and asks for one sentence on what now exists or is known. The list holds every closed task, newest first, up to 3 KB (`TASK_CLOSED_BYTES`); the older ones are counted. It used to be the last five names, and an agent that saw only names did not look into memory: it told the user nothing had been done. Under the list the context says that memory holds more than is shown, and to search before answering that something was not done or is not known.

## What a session gets

Injected, so it can't be skipped:

    Memory: github.com/openronin/memory-3layer
    Active tasks:
      release-v7.1 [blocked] waiting for the admin's approval
      docs-rewrite [active] commit the README
      search-rework [stale, 12d]
    Closed tasks, newest first (task show <name> gives the journal):
      2026-11-02 sync-setup: Two machines sync through one git storage; conflicts keep both copies.
      2026-10-28 codex-package: The Codex package builds and installs; hooks are not supported there.
    This is not all of memory: ... search it: memory-3layer search [--here] <words>.
    <IDENTITY.md>
    <# Brief from CORE.md>
    Commands: memory-3layer task show <slug>, state. Rules: the protocol skill.

Not every session needs a task: work finished and committed within one is held by git. What is lost is work with steps still ahead and changes outside the repository, and commits don't show either: of five sessions without a record, the one that lost the most made no commit at all. So the signal is the session's length. A session that reaches its third request (`TASK_NUDGE_TURNS`, `0` for never) without writing to a task is told so once, after a tool call, with the open tasks named; the Stop hook counts the turns. A session that is compacted while still unbound is told so after the compaction. Neither blocks anything.

After a compaction, and when a session is resumed, the state of the task bound to this session comes first. An unbound session picks a task with `task resume`, or opens one.

Claude Code gives an agent a hook's context whole only up to 10,000 characters. A longer one is saved to a file, and the agent gets the path and the first 2,000 characters, with no request to read the rest. On one machine the context was over the limit at 106 of 120 compactions, 87 of 110 resumes and 79 of 166 starts, and the file was read after 2, 0 and 20 of them: the brief and the task's state, which stood last, mostly did not arrive. The limit is counted for each hook, so the context has two parts, each from a hook of its own and each kept within `CONTEXT_CHARS` (9500, `0` for no limit): `context --part identity` is the profile, `context --part project` is everything above. In the project part the rules and notes are counted first, and the rest is given out in order: the task's state after a compaction or a resume (at least six tenths), the active tasks, the brief, the task's state at a plain start, the closed tasks. What does not fit is cut at a line end and names the command that prints the rest. A task's state loses its older notes and decisions first, then the end of its checkpoint; `next` and the blocker stay. Without `--part` the context is one text and nothing is cut, which is what Qwen Code and Codex get: their limit is not known.

`# Brief` runs from that heading to the next first-level heading. It is limited to `CORE_BRIEF_CHARS`, 3500 characters by default: characters, so a brief in Russian gets the room one in English does (the 5000 bytes of 8.0 held about 2,700 Russian characters). Past the limit the brief is fitted by whole items, an item being a line with the indented lines under it: items are kept from the top while they fit, as the most important go first, and a line written at the user's word is kept wherever it stands. The lines left out are named, and `core brief --all` prints the brief whole. If there is no brief, the agent is asked to read the file.

A brief overflowed in four projects of one machine within a month of 8.0. The session that found it cut was not the one that made it so, had other work, and left it. So the overflow is now also told at the write: when `CORE.md` changes and its brief is over the limit, the next tool-call hook tells the agent that changed it, while the change is fresh.

Much of what a brief held mattered only for some files: how a release bumps the manifests, which shell constructs the scripts may use. Such a rule goes into a line anywhere in `CORE.md` that carries `[path: <glob>, ...]`, usually under a `# Paths` heading after the brief. The `hint` hook (PreToolUse on reading and editing a file) gives the agent the rules whose globs match the file, once a session. A glob is matched against the path from the repository root; `*` crosses `/`, and a glob ending in `/` takes everything under it. The project is the one of the file's repository, not of the session's directory. The code revision a rule was written at is taken from `CORE.log`; when its file changed in git after that, the rule comes marked with the number of commits, for the agent to check it against the code. Shell commands and Codex patches are not read for paths.

A subagent started with an empty history got nothing of memory: the session start is not run for it, and the rules for files it read were not given if the agent that started it had them, since its hooks carry that agent's session id. Now `SubagentStart` runs `context --part subagent`: the profile and the brief, which keep it from going wrong, and one line saying it writes nothing to memory and returns what is worth keeping in its report, for the agent that started it to record. The tasks are left out: a subagent is started for one goal, and two of them writing one journal would race. `hint` keeps what it said apart for each `agent_id`. On this project the part is about 7,400 characters, some 2,000 tokens beside the 75,000 a subagent starts with. A forked subagent, which starts from a copy of its parent's history, gets the part again.

A harness may keep a memory of its own beside this one (Claude Code in `~/.claude/projects/*/memory/`, Qwen Code in `~/.qwen/memory/` and `~/.qwen/projects/*/memory/`), and an agent with both writes there by habit: what it learned then stays on one machine, unseen by another agent. `hint` lets such a write through and tells the agent once a session that it is a local cache, and that what must last goes into the `CORE.md` of the session's project, or into `IDENTITY.md` at the user's word. Nothing is blocked: a user may keep that memory on. Codex keeps no such files and is not covered.

Size warnings on `CORE.md` fire at 40 KB and 80 KB. Only `# Brief` is injected, so the size costs nothing by itself; the limits keep the file one an agent still rewrites. They were 20 KB and 40 KB until `CORE.md` took in what `project.md` held.

## Tasks nobody works on

Six weeks of journals on one machine showed where tasks go wrong. Of 98 closed tasks 68 were closed on the day they were opened and 84 within a week; none lived a month. Of 42 open ones 27 had no record for over a week, 22 of them in one project. So a task is closed in the session where its work ends or, mostly, never; and the `stale` mark in the list closes nothing.

Three things follow, none of them automatic: only the agent closes a task.

- The rules say to close a task in the session where the work ends, to look at the active tasks before opening one, and to close a task whose goal has changed and open another.
- The list of active tasks is ordered by the time of the last record, newest first, so a list cut to fit the context loses the tasks nobody works on, not the one in work.
- A session start names the active tasks with no record for `TASK_IDLE_DAYS` (14) and asks the agent to ask the user once which are done. It is said at most once in `TASK_IDLE_ASK_DAYS` (7) for a project, and only by the hook: a context asked for by hand does not use the turn up.

## Compaction

An agent gets no turn before a compaction: it starts as soon as the PreCompact hook returns, and what the hook prints goes to the summarizer as instructions for the summary. Until 8.0.6 the hook printed a reminder to log the work. Of 125 compactions on one machine, the agent saw it before none; in 95 the summarizer turned it into a line of the summary, "pre-compact flush, could not be done without tools".

So `memory-3layer precompact` does what needs no agent. For a session bound to a task it appends a `note` whose header carries `by:hook`: the trigger, the branch, `HEAD` and the number of uncommitted files, and the last `TASK_COMPACT_TURNS` user turns (5, `0` for none) as typed, each cut at `TASK_COMPACT_TURN_CHARS` (600). The turns are read from the harness's transcript with python3; without it, or with a transcript in another format, the record has the rest. A record with a secret in it is refused like any other, and is then written without the turns. `task show` gives the latest such record apart from the agent's notes, so it does not push them out, and a checkpoint written after it stands for it too. The summarizer is told to name the task and to keep the next step, the decisions with their reasons, changes outside the repository, and what was done after the last record.

A session bound to no task has no journal to write to, and the hook does not open one: a task's name and goal need judgment. Its summary is told to keep the work as pending, and the session start that follows the compaction tells the agent to record it.

This is the one place where a hook writes memory. The turns go where the journal goes: in a shared hub the other members read them.

## Hook runs

A hook that fails says so to nobody: the harness goes on without it, and the session looks like one where there was nothing to say. So the client keeps a journal of what its hooks did, `hooks.log` in the state directory (`memory-3layer path state`), one line a run: the time, the event, the outcome, the session, the project, and facts as `key=value`. It stays on the machine and holds no text of the user's and nothing from memory.

| Event | Recorded | `degraded` | `failed` |
|---|---|---|---|
| `SessionStart` | `source`, the part, its size in characters, the task the session is bound to | the context was cut (`cut=context,profile,brief,task`) | the project part came out empty |
| `SubagentStart` | its size in characters, the task of the session that started it | the part was cut | |
| `PreCompact` | `trigger`, the task, how many user turns were copied | no turn found in a transcript that was given (`transcript=missing\|unread`, `python3=missing`), the turns refused as holding a secret, no session id from the harness | the record was not written |
| `SessionEnd` | `reason` | | |
| `Refresh` | the index refresh of a session start, when it ran | | `qmd update` failed |

The guard and the sync tick run at every tool call and are not recorded; sync has `sync status`.

`memory-3layer hooks [--days N]` sums up the last 7 days: runs by event and outcome, the degraded and failed ones line by line, and for each compaction what the next session start of the same session said. `compact` is the usual order. `resume` is a session compacted while it was idle: the harness compacts in the background and reports no start after a compaction, so the session is given its task's state as at any resume and is not told that its context was compacted. Whether that happens, and how often, is what this count is for. The journal is cut to its newer half when it passes `HOOK_LOG_BYTES` (1000000).

## What comes back, and what is not found

The state of a task that a session is given stands between `<task-record>` tags, under a line saying it is a record of past work and not a request. A journal quotes the user, and since 8.0.6 the hook copies the last user turns into it: without the frame a turn answered an hour ago reads like one asked now. A closing tag inside a journal is defused, so a record cannot end itself early.

A search that finds nothing now says so in words, where it used to print nothing, and the query goes to `search-misses.log` in the state directory: `memory-3layer search --misses` lists them. They are where memory has a gap or its search does.

## Sync

`bin/memory-sync.sh` routes by file name, and today anything unknown becomes the `project` layer with the parent directory taken as the key. So this has to change before any of it reaches a storage:

| File | Layer |
|---|---|
| `CORE.md`, `_tasks/*.md` | `session` |
| `CORE.archive*`, `_tasks/archive/**` | `archive` |

The layer keys in `storage.conf` and `routing.conf` keep their names: they name a layer, not a file.

Conflicts in a journal don't use "newer wins", which would lose records. Both sides' records are joined and sorted by id. `CORE.md` conflicts work like `SESSION.md` today.

A machine that still has a closed task's journal can bring it back, and the task shows as active next to its archive. This happened during a move to a new PC: a closed journal came back six minutes after the close. So sync drops an active journal whose every record is already in the project's archive. Record ids are unique, so this needs no name matching.

## Migration

`memory-3layer core init` renames this project's `SESSION.md` to `CORE.md` and adds an empty `# Brief`. The agent moves active work into tasks by hand: nothing can tell a task from a note automatically. The client keeps reading `SESSION.md` for a project without `CORE.md`, so projects move one at a time.

## The experiment

The experiment is published as version 8 from the fork `xchg-app/memory-3layer`, with packages in `xchg-app/memory-3layer-<harness>`. Version 7 stays published and unchanged in `openronin`. If the experiment is accepted there, releases move back.

- **Plugin.** Installed from the fork's package repository: see [migration.md](migration.md#7x-to-80). Only one memory-3layer plugin can be enabled, or hooks run twice. A build from a working copy stands beside it as a local marketplace: `tools/package.sh <harness> <dir> --dev`.
- **Data.** A project uses tasks and `CORE.md` after `memory-3layer core init`. Other projects keep `SESSION.md`, read as before.

## What decides it

After two weeks of real work on this repository:

1. The agent keeps journals on its own, without reminders.
2. The context at session start is smaller than today.
3. Nothing is lost across compactions.
4. Work doesn't drift into `CORE.md` because writing there is easier. If it does, the scheme gets simpler rather than gaining rules.

## Open

- Search over tasks and archives: a separate review after the first version. Journals and archives are plain markdown, so qmd indexes them as they are.
- Codex: session id and hook behaviour are unverified.
- A task closed on one machine while another keeps logging to it comes back as active, with the archive beside it. That copy holds records written after the close, so it stays and shows as active.
