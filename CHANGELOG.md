# Changelog

## v11.5.0 — 2026-12-25 — Log of sessions

- An optional log of sessions, off by default: what the user said, with the end of the answer they replied to, and which calls failed and what worked instead. A script appends it as the session goes on; it stays on this machine, outside memory, and no agent is given it. Turn it on with `SESSION_LOG=on`: `docs/sessions.md`.
- `sessions show` leaves out a private key whole, not only its first line.

## v11.4.1 — 2026-12-24 — Sessions of Qwen Code

- Fixed: `sessions` named a session of Qwen Code as one that left nothing in memory when its agent had written there from a CodeMode script.

## v11.4.0 — 2026-12-24 — Sessions that left nothing in memory

- `memory-3layer sessions` lists the sessions on this machine that left nothing in memory: Claude Code, Qwen Code, Kimi Code, and under WSL the desktop apps in the Windows profile. `sessions show <id>` gives the talk without lines that hold secrets, `sessions done <id>` takes it off the list.
- A session start says when recent sessions of its project left nothing in memory. The agent goes through them after the user's request, records the outcome and not the talk, and asks before recording anything personal. Sessions of no project are named in the project `misc`.
- Fixed: in task journals all sessions of Kimi Code had the same short id.

## v11.3.0 — 2026-12-24 — Kimi Code

- Memory works in Kimi Code: `/plugins install https://github.com/xchg-app/memory-3layer-kimi-code`. The session starts with the project, its tasks and the profile, a task is bound to the session, and a write of a secret into memory is blocked.
- After a compaction Kimi drops the memory context. The plugin gives it back, with the state of the task, with the user's next message.
- What differs from Claude Code, including what a subagent is not given, is in `docs/kimi.md`.

## v11.2.0 — 2026-12-24 — One list of projects, next to the profile

- `projects.conf` says which directory of which repository is which project, where the git remote alone doesn't. It lies next to the profile and travels with it. The format and the search are the same as in xchg, so mail and memory agree on what project a directory is. Several projects in one repository of code are possible now too.
- A new machine gets the files of projects without code by itself: sync reads the list, makes `~/xchg/files/<space>/` and fetches them. When the repository moves, `project sync <address>` on one machine is enough.
- `pin` writes to the same list, and for a repository with an origin it holds on all machines of the user. A `.memory-3layer-key` file is taken over into the list on first use, and removed.
- The root of a repository of several projects, and a directory in it that is not listed, are no project: the session is told so.
- `project sync off` is gone: the list is common to all machines.
- After an update from 11.1.0, run `project new <name>` once for each project without code: it adds the project to the list.

## v11.1.0 — 2026-12-23 — Projects without code

- `memory-3layer project new <name>` makes a project without code: books and films, purchases, a household. It gets a directory for the user's files, `~/xchg/files/<space>/<name>/`, where its sessions are opened, and memory in a hub, like any project. It takes the place of `area new`, and run for an area made before, it moves the files out of `_files/`.
- The projects of a space share one git repository, `~/xchg/files/<space>/`. Sync commits what changed there, so there is a history without any setup. `memory-3layer project sync <git address>` also sends the files to a repository, `project sync off` stops that.
- What two machines changed in the same place is left as it was, and the session is told to merge it with git. A file with a secret in it, or over 50 MB, is not committed, and the session is told.
- Memory search does not look into these files. `MEMORY_3LAYER_FILES` in the config names another place for them.

## v11.0.0 — 2026-12-23 — Several hubs, and other people's memory

- A project's memory can go to several hubs, each with its own levels: `write = <address> all` in one, `write = <address>` in another for `CORE.md` alone. The levels are `core`, `tasks`, `archive`, `files` and `all`. Rules written before work as they did.
- **A file changed in the same place on two machines waits for the agent.** The newer version no longer wins by itself: the storage keeps its version, the machine keeps its own, and the session is told to merge the two. Until then that file is not synced, and the rest is. Changes in different places are merged as before, and archives keep both sides' parts.
- **The first push of a project to a hub with other members waits for the user's word.** The session and `sync status` show what would go, and `memory-3layer sync --publish <key>` sends it.
- What other members of a hub know about a project now lies beside the user's own memory, in `projects/<key>/@<person>/`, read-only. `read = <address>` brings it from a hub to which nothing is sent. The session gets one line about it, search shows it apart, and the guard blocks writing there. `people.md` says who is who.
- A new machine that finds a project in a shared hub sends there only the levels the hub already has. It used to take that hub for the project's only storage and send it everything.
- A storage connected later no longer has its files overwritten by this machine's, and the session is told which files came from it.
- Fixed: a session was not told that its project's memory is in a shared hub, nor of other members' open tasks.
- Update every computer that shares the storage: a client of version 10 does not know `write` and still settles a conflict by "the newer wins".

## v10.0.0 — 2026-12-23 — Memory is kept by author

- On the machine every file of memory now lies under its author's name, as in a hub: `identity/@<name>/IDENTITY.md`, `projects/<key>/@<name>/CORE.md`. This makes room for other people's memory beside one's own. The name is the login of the first storage, or the system user name, and is kept in `.me`.
- The move happens by itself at the first run, and nothing is overwritten: two versions of a journal are merged, and of any other file both are kept, one under `superseded/`, and the agent is told.
- What storages and hubs hold is unchanged. A computer still on version 9 syncs with one on version 10.
- **Update every agent on a computer together.** After version 10 has run there, a client of version 9 finds no memory and cannot sync. It says `not synced` and changes nothing in the storage.
- A path written down by hand has to be corrected: `identity/IDENTITY.md` is now `identity/@<name>/IDENTITY.md`. `MEMORY_3LAYER_IDENTITY` with an old path still works.

## v9.2.1 — 2026-12-23 — Memory behind a link

- When the memory directory given to the client was a link to the real one, sync reported success and sent no change. It now works on the directory the link leads to.
- After memory is moved and a link is left at the default place, the guard also recognizes that link in shell commands: the limits of `MEMORY_3LAYER_SCOPE` and `MEMORY_3LAYER_IDENTITY` and the ban on writing journals by hand hold for it.

## v9.2.0 — 2026-12-23 — Areas: memory for what is no repository

- `memory-3layer area new <name>` makes a memory for something without a repository: books and films, purchases, a topic several projects share. It lives in a memory hub, its key is `<space>/<name>`, and a session for it is opened in the directory the command prints. When several hubs are connected, the command names them and creates nothing until one is chosen with `--hub`.
- A session opened inside the memory directory now works with the project or area that directory belongs to. Before, it got a key made from the path.
- Files kept in `_files/` next to `CORE.md` are synced with it. A file over 1 MB stays on the machine, and `sync status` names it.
- A hub's README can name its space: `hub init` and `hub upgrade` take `--space <host>/<name>`. Without it the space is the hub's own address. The contract number is still 1, and clients before 9.2.0 keep working with such a hub.
- `hub add` refuses a name whose token another connected hub uses. It used to replace that token.

## v9.1.2 — 2026-12-23 — Links to a closed task's files

- `task close` moves a task's journal and files to the archive, and a line of `CORE.md` that named them by path then pointed nowhere. It now shows such lines with the new path, for the agent to correct. `CORE.md` itself is not changed.

## v9.1.1 — 2026-12-23 — A scan that says what it did not read

- `secret scan` of a path that does not exist, or of a file or directory it may not read, printed nothing and exited 0, as if there were no secrets. It now names what was not checked and exits 2; 1 is still for a finding. Sync keeps such a file local and says why.
- When qmd found nothing, search said that no record has all the words, which was untrue for a file qmd's index did not have yet. The line now says that qmd found none and that the files below come from plain text.

## v9.1.0 — 2026-12-23 — What a closed task leaves undone

- `task close` now answers with one more line: what the result names as undone is shown to no later session, and belongs in `CORE.md` or in a task of its own. A closed task goes to the archive, and later sessions see only the first line of its result.
- The record type `blocker` and the status `blocked` are gone: what a task waits for is its `next`, and that is how agents wrote it, 492 times against 14. `task log <name> blocker` is refused and names the types there are. Journals that have such records are read as before, a `blocker` as a `next`.

## v9.0.8 — 2026-12-23 — More tokens the secret scan knows

- The secret scan, and with it the guard, the journals and sync, now knows more tokens by their form, with no `token=` next to them: Google, npm, DigitalOcean, Stripe, Hugging Face, Telegram bots, Slack `xapp-`, and what follows `Bearer`.

## v9.0.7 — 2026-12-23 — Search that finds more

- To the local search, qmd, `е` and `ё` are different letters: «отчет» found nothing where the notes say «отчёт». A word is now also searched in its other spelling, when memory has it. Plain-text search takes the two as one letter.
- qmd finds only records that hold every word of the query, so a long query often came back empty. When no record has them all, search now gives the files with at least half of the words, the most of them first, and says so in its first line. Such a search is not written to `search --misses`.

## v9.0.6 — 2026-12-23 — A refused push recovers

- A file over a storage's size limit that was deleted, or made smaller, before it was sent still stopped that storage's sync: 9.0.4 looked for such files only among those that exist now, while the server checks every commit. The commits not sent are now looked through as well, and made again without the file. A queue that is stuck goes at the next sync.
- `sync status` and the session start could call such a storage `ok`: a sync that only receives wrote `ok` over the refusal. The refusal now stays until a push goes through.
- The first sync with an empty storage, when there was nothing to send, ended as a refused push with no reason.

## v9.0.5 — 2026-12-22 — What the secret scan reads

- A part of an address was taken for an API key: `sk-` inside a word, as in `…posiluut-tisk-na-…`, followed by a long slug. Such a file was held back from sync as one with a secret. The OpenAI and Anthropic patterns now take `sk-` only at the start of a word.
- `memory-3layer secret scan` over a directory read only `.md` and `.txt` files, while sync checks every file it sends: a password in a task's `.yml` kept the file from syncing, and the scan of the directory said nothing. A directory is now scanned whole, apart from encrypted secrets and git's own files. A scan of all memory takes longer for it.

## v9.0.4 — 2026-12-22 — A sync that does not stop the rest

- One file over a storage's size limit stopped all of that storage's sync: a hub takes 1 MB a file and refused every push, and deleting the file did not help, since it was still in the commits not sent. After a refused push, files over 1 MB among what was not sent now stay on this machine, the commits are made again without them, and the rest goes. The session start and `sync status` name such files. The size is `MEMORY_3LAYER_FILE_BYTES`, and `0` turns this off. A storage that takes large files is not limited.
- In Claude Code a session could start, or come back from a compaction, with no project context at all: the hook gave it only after the sync, and on a slow network the sync outran the hook's 60 seconds, so the harness ended the hook. The context now waits for the sync for at most 15 seconds, and the sync goes on in the background.

## v9.0.3 — 2026-12-21 — Two hints

- `memory-3layer core stash` now says to leave its pointer line below the `# Brief` block: left inside the brief, the pointer went into every session.
- The session start names the limit on the first line of a task's result, 160 characters. An agent learned it only when `task close` refused the text.

## v9.0.2 — 2026-12-21 — Search with qmd 2.9

- With qmd 2.9 `memory-3layer search --here` found nothing, and so did a search limited by `MEMORY_3LAYER_SCOPE`; what a hub's search had covered was listed a second time. qmd before 2.9 gave paths with dots turned into dashes and in lower case, 2.9 gives them as they are, and the client compared them with the older form only. Both sides are now brought to one form, so either version works.

## v9.0.1 — 2026-12-21 — The task in a part of its own

- In Claude Code the state of the task a session works on comes from a hook of its own, `memory-3layer context --part task`, with a limit of its own. It had shared the project part, where after a resume or a compaction it and the brief cut each other: in two projects every such start came with `cut=brief,task`. The project part is now the rules, the active tasks, the brief and the closed tasks. A session with no task gets no such part. Without `--part` the context is one text as before, which is what Qwen Code and Codex get.
- `memory-3layer hooks` counted a compaction as unnoticed when it was not. After a manual compaction Claude Code reports a resume and then, within a minute, the start after a compaction; the report took the first of the two and said `resume (compacted while idle)`. A resume now waits for that start, and a compaction is unnoticed only when none came.
- A `CORE.md` with an empty `# Brief` was said to have none; the session is now told `no # Brief block, or an empty one`.

## v9.0.0 — 2026-12-18 — One format, for anyone

- A new project starts on task journals and `CORE.md` at once. Until now it started on version 7's `SESSION.md`, and moved only when someone ran `memory-3layer core init` in it: a new user would not. The agent creates `CORE.md` when it has something to keep, and the session start tells it where.
- Removed with the older format: `SESSION.md` and `project.md` in the session context and in the pre-compaction hook, their staleness and size warnings and the `L2_*` settings, `core init`, `migrate` and the `--legacy` mode of the Claude Code importer, `/memory auto` and `/memory rotate`, the installer's check for data of an older version, and `docs/migration.md`. A project still on `SESSION.md` gets the new format's context: move what still holds into `CORE.md` and tasks by hand. `SESSION.archive*` files stay: search finds them and sync carries them. The `session` layer keeps its name in `storage.conf`.
- `/memory auto` said that by default the agent writes memory only when asked, while the protocol has it write `CORE.md` without being asked; nothing read its flag. `/memory` is now `status` and `refresh`.
- The README is written for anyone, not only for programmers: what memory gives, how to install and use it, how it is organized. INSTALL no longer says the tests run on macOS: version 8 has not been checked there.

## v8.4.0 — 2026-12-18 — No rules by file

- Lines of `CORE.md` marked `[path: <glob>, ...]`, added in 8.1.0, are no longer given when such a file is touched, and the protocol no longer asks for them. Run over four weeks of one project's transcripts, the rules would have reached the agent in a minority of the sessions that touched their files: the first touch was mostly through the shell, which the hook did not read, and on a write the rule came with the result, after the write. A rule that matters goes into `# Brief`. A line already marked stays as plain text: move it into the brief, or leave it to search.
- The `hint` hook now only gives the word on writing into the harness's own memory (8.3.0). It no longer runs on Read, and Codex, which keeps no such memory, no longer runs it.
- The fitting of `# Brief` by whole lines within `CORE_BRIEF_CHARS` stays.

## v8.3.0 — 2026-12-18 — A word at the harness's own memory

- An agent that writes into its harness's own memory (Claude Code: `~/.claude/projects/*/memory/`; Qwen Code: `~/.qwen/memory/`, `~/.qwen/projects/*/memory/`) is told once a session, by the `hint` hook, that this memory stays on the machine, and where what must last goes: the `CORE.md` of the session's project, or `IDENTITY.md` at the user's word. The write is not blocked. Found when Claude Code's memory turned out to be on, unnoticed, on a machine where it had been off: 16 notes in five projects stayed outside memory-3layer.

## v8.2.0 — 2026-12-18 — Memory for subagents

- A subagent started with nothing of memory. `SubagentStart` now gives it the profile and the brief, and tells it to write nothing to memory and return what is worth keeping in its report: the agent that started it records it. The tasks are not given. Hooked in all three harnesses. The fault was found live in Claude Code; the fix is checked by tests only.
- A rule for some files was not given to a subagent when the agent that started it had already had it: the subagent's hooks carry that agent's session id. What `hint` said is now kept for each `agent_id`.

## v8.1.0 — 2026-12-18 — A brief that fits

- A rule of `CORE.md` that matters only for some files goes into a line with `[path: <glob>, ...]`, outside `# Brief`. The new `hint` hook gives it to the agent when such a file is read or edited, once a session, marked when the file changed in git after the rule was written. A brief no longer has to hold everything.
- `# Brief` is limited in characters, `CORE_BRIEF_CHARS`, 3500: the 5000 bytes before held about 2,700 Russian characters. `CORE_BRIEF_BYTES` is read as characters.
- Past the limit the brief is fitted by whole lines from the top instead of cut at a byte. A line written at the user's word is kept wherever it stands, and the lines left out are named. `core brief --all` prints it whole.
- When `CORE.md` changes and its brief is over the limit, the agent that changed it is told at once: the session that found it cut at its start was not the one that made it so, and left it. In one month briefs overflowed in four projects of one machine.

## v8.0.11 — 2026-12-17 — Two faults in what `task show` shows

- A task name used again within a month: `task show <name>` gave the first closed journal with that name, not the latest.
- After a checkpoint much smaller than the one before it, the decisions and notes written between the two were shown nowhere: the older checkpoint stayed as the state, and the list started from the smaller one. Only a checkpoint that becomes the state now stands for the records before it.

## v8.0.10 — 2026-12-16 — Two bugs in how journals are written, and tasks nobody closes

- A write that waited five seconds for a journal's lock went on without it, wrote beside the writer that held it, and then removed that writer's lock. It now waits thirty seconds and, without the lock, writes nothing and says so.
- The guard refused a shell command that named a task's files directory without a trailing slash (`cd <task>.files && ...`, `cp x <task>.files`) as a write to the journal. The directory is the agent's, as its contents were.
- Six weeks of journals showed that a task is closed in the session where its work ends or, mostly, never: of 42 open tasks 27 had no record for over a week. The rules now say to close a task in that session, to look at the active ones before opening another, and to close a task whose goal has changed. A session start names the active tasks with no record for 14 days and asks the agent to ask the user which are done, at most once in 7 days for a project (`TASK_IDLE_DAYS`, `TASK_IDLE_ASK_DAYS`; `0` turns it off). Nothing is closed by the client.
- The list of active tasks is ordered by the last record, newest first: cut to fit the context, it used to lose tasks by the alphabet.

## v8.0.9 — 2026-12-16 — Less of it

- `memory-3layer doctor` and `uninstall.sh`, added in 8.0.8, are removed: they are tools about the install, not memory. `/memory status` shows the summary of hook runs, as in 8.0.7.
- The marks `[inferred]` and `[external]` for lines of `CORE.md`, added to protocol rule 7 in 8.0.8, are removed with the check of `# Brief`: a rule nothing checks. A mark already written is plain text and can stay.
- Docs that still described the model before version 8 are corrected: `/memory auto on` no longer sends findings into the repository's `.claude-docs/`, the table of layers in `docs/sync.md` names `CORE.md` and the task journals, `docs/qwen.md` no longer speaks of repo templates, and `docs/tasks.md` names the fork's `main`.

## v8.0.8 — 2026-12-16 — A record is framed, a fact says how it is known, and the install can be checked

- The state of a task given to a session stands between `<task-record>` tags, under a line saying it is a record of past work and not a request. A journal quotes the user, and the pre-compaction hook copies the last user turns into it: unframed, a turn already answered read like a new one.
- Protocol rule 7: a line of `CORE.md` says how it is known. `[inferred]` is deduced from reading and not run, `[external]` came from a web page, a tool's output or another person's note and was not reproduced here. A line of `# Brief` ending in `[external]` is named at every session start.
- `memory-3layer doctor` checks the install in one call: tools, the profile, the secret store, hooks set once and not twice in Claude Code, the faults in the journal of hook runs, the storages, the search. `/memory status` runs it.
- A search that finds nothing says so in words, where it printed nothing, and the query is kept: `memory-3layer search --misses`.
- `uninstall.sh` removes a manual install. It shows the plan by default, never touches memory, secrets or the config, and removes nothing while `settings.json` still runs the hooks.

## v8.0.7 — 2026-12-16 — A journal of hook runs

A hook that fails says so to nobody: the harness goes on without it. 8.0.6 was found by reading transcripts after the fact; this is the record to read instead.

- Each session start, compaction, session end and index refresh is a line of `hooks.log` in the state directory: the time, the event, the outcome, the session, the project and facts as `key=value`. A run that did its work in part is `degraded`: a context that was cut, a compaction with no user turn found in the transcript, turns refused as holding a secret. A run that did not do it is `failed`: a compaction record that was not written, an index refresh that broke. The journal stays on the machine and holds no text of the user's.
- `memory-3layer hooks [--days N]` sums it up: runs by event and outcome, the degraded and failed ones, and for each compaction what the next session start of the same session said. A compaction followed by `resume` and not `compact` is a session compacted while it was idle, which is not told that its context was compacted. Whether Claude Code does that here, and how often, is not known yet: this count is how it will be.
- `/memory status` shows the same summary.
- The `SessionEnd` hook records the end of the session before it syncs.

## v8.0.6 — 2026-12-16 — What reaches the agent at a session start and around a compaction

A check of one machine's Claude Code transcripts, 125 compactions and 396 session starts, found that two things the design relied on mostly did not reach the agent.

- Claude Code gives an agent a hook's context whole only up to 10,000 characters; of a longer one it gives the first 2,000 and the path of a file, and does not ask to read it. The session context was longer at 106 of 120 compactions, 87 of 110 resumes and 79 of 166 starts, so the brief of `CORE.md` and the state of the session's task were usually cut off. The context now has two parts, the profile and the project, each from a hook of its own and each within `CONTEXT_CHARS` (9500). What does not fit is cut at a line end, in order of need, and names the command that prints the rest.
- After a compaction and at a resume the state of the session's task comes first in the context. A task's state that is too long loses older notes and decisions, then the end of its checkpoint, never `next`.
- The pre-compaction hook printed a reminder to log the work. An agent gets no turn before a compaction and the hook's output goes to the summarizer, so the reminder became a line of the summary and no record. The hook now writes the record itself, to the task the session is bound to: the trigger, the position in git and the last five user turns as typed (`TASK_COMPACT_TURNS`, `0` for none). It is a `note` marked `by:hook`, shown apart from the agent's notes in `task show`. The summarizer gets plain instructions: name the task, keep the next step, the decisions, changes outside the repository.
- A session compacted with no task is told so at the session start after the compaction, where it has a turn.
- Protocol rule 11 no longer promises a warning before a compaction: the journal is kept current as the work goes.
- Qwen Code and Codex keep one hook and an uncut context: whether they cut a long one is not known.
- Manual install: replace the `SessionStart` entry in `settings.json` with the one from `settings.snippet.json`. See `docs/migration.md`.

## v8.0.5 — 2026-12-16 — File names outside ASCII, and a regression of 8.0.4

- A file whose name has non-ASCII characters, such as a task's file with a Cyrillic name, was sent to a storage and never laid out on another machine: git prints such a path quoted and escaped, and the client read the list as plain paths. Paths are read unquoted now.
- The same quoted path made the client write a `[project "projects/…]` section into `storage.conf` when it learned a hub's projects. 8.0.4 reported that section and ignored it, and so wrote it again at every sync. It is no longer written; remove the ones already there by hand.
- A project that a hub holds under an old key, one moved with `rekey`, no longer gets a rule for that key written back into `storage.conf`.
- `sync status` calls memory left on the machine under an old key a leftover of the project it became, not a project that is not synced.

## v8.0.4 — 2026-12-16 — Memory that reaches no storage is named

A check of one machine found six projects out of 35 whose memory went to no storage, with nothing said about it. Each way that happened is closed or reported now.

- `rekey` and `pin` move the project's `[project <key>]` rule in `storage.conf` and `routing.conf` to the new key. Before, the rule stayed on the old key, and with `default = none` the memory under the new key was synced nowhere. When both keys have a rule, the old one is left and reported.
- A storage that holds a project under its old key is recognised through `aliases.tsv`: the `SYNC ROUTE` note at session start and `sync status` name the project by its current key and say which old key the copy is under. `sync status` also names a rule written for an old key.
- A project that has memory and no rule, where the general rule is `none`, is named at its session start and in `sync status`. `default = none` in the project's own section is a decision and ends the note.
- A project still on `SESSION.md` whose storage is a memory hub is named the same way: a hub does not hold `SESSION.md`, so nothing of the project is there until `core init`.
- `SESSION.archive*.md` files are sent to a memory hub. A project moved to `CORE.md` keeps them, and they existed on one machine only. The hub's search does not index them, so `search` still reads them on the machine. A client before 8.0.4 on another machine removes them from the hub at its sync; this client does not take that for a deletion and sends them again, so update every machine.
- A `[project …]` section whose key cannot be a project key is reported and its rules ignored, as an unknown section already was. `sync status` names a rule for a key that has no memory on this machine.

## v8.0.3 — 2026-12-09 — A session limited to some projects

- `MEMORY_3LAYER_SCOPE` in the environment of a session's process limits what that session reaches of the owner's memory: project keys and groups of them, comma-separated, such as `gitlab.example.com/team,github.com/owner/repo`. An entry matches by whole path components: `github.com/owner/repo` is that project and not `repo-2`, `gitlab.example.com/team` is every project under it. The session's own project, the one of its directory, is always in scope. Without the variable nothing changes.
- In such a session `search` keeps to those projects, in the local providers and in hubs, other members' memory included, and leaves the profile out; `projects` lists only them; `MEMORY_3LAYER_KEY` and `path project <dir>` refuse a project outside the scope; the guard blocks `Read`, `Write` and `Edit` in the memory of other projects, and a command that names a path there. The session start says what the session is limited to.
- A hub is asked for the projects in scope that this machine or the hub's clone knows of. A hub with none of them is not asked.
- Like `MEMORY_3LAYER_IDENTITY`, this keeps memory out of a session's context and is not an access boundary: a command can still reach a file by a path the guard does not recognise.

## v8.0.2 — 2026-12-09 — Another profile for one session

- `MEMORY_3LAYER_IDENTITY` in the environment of a session's process gives that session another profile: an absolute path to a file shown in place of `identity/IDENTITY.md`, or `off` for none. For a session whose answers reach people the owner's profile is not for, such as an agent answering in a team chat. Without the variable nothing changes.
- In such a session the session start does not show the owner's profile or offer to read it, `search` leaves the identity directory out, `path identity` names the given file, and the guard blocks `Read`, `Write` and `Edit` of the identity directory, writes to the given profile, and a command that names the directory. A missing file or a relative path gives no profile, never the owner's.
- This keeps the profile out of the session's context; it is not an access boundary. An agent that can run commands can still reach any file of its OS user by a path the guard does not recognise.

## v8.0.1 — 2026-11-27 — macOS fixes for version 8

The macOS fixes below come from the failures of 8.0.0 in CI and have not been run on macOS: GitHub had no free macOS runners, so CI tests on Linux only for now.

- macOS: the session-start hook answered with nothing, because it read the harness's input through `timeout`, which macOS lacks. A session started without its memory context.
- macOS: `core init` lost the content of `SESSION.md` instead of moving it into `CORE.md`. If you ran 8.0.0 `core init` on macOS, restore `SESSION.md` from your storage's git history before running it again.
- `core init` removes `SESSION.md` only after its content is in `CORE.md`; a conversion that fails leaves both as they were.
- macOS: a task's age was always 0 days, so a stale task or an old `next` was never flagged.
- The guard let `Write` and `Edit` reach a task journal when the data directory sat behind a symlink, as a temporary directory does on macOS.
- macOS: `tools/package.sh --dev` failed on a GNU-only `sed`.

## v8.0.0 — 2026-11-27 — Task journals, CORE.md, memory hubs

Published from the fork `xchg-app/memory-3layer`; packages are in `xchg-app/memory-3layer-claude-code`, `-codex` and `-qwen-code`. Upgrade steps: `docs/migration.md`.

- Task journals: each piece of work in flight is a task with an append-only journal, written only through the client (`task open`, `log`, `show`, `close`, `files`, `list`). A session starts with one line per task and reads a task on demand; closed tasks are listed with the first line of their result. See `docs/tasks.md`.
- `CORE.md` replaces `SESSION.md` and `project.md`: what the agent has learned about the project, with a `# Brief` of up to 5 KB injected into every session. Lines the user asked to remember end in `[user <date>]`, and the client reports one that is gone. Each change is logged with the code revision. `core stash` moves a part to the archive.
- Knowledge about a project lives in its memory, not in the repository: the protocol no longer writes `CLAUDE.md` or `.claude-docs/`, and the repo templates are removed.
- Projects move one at a time with `memory-3layer core init`. A project without `CORE.md` keeps working on `SESSION.md`.
- Memory hubs: a git repository a team shares, where each member writes under their own login and reads everyone's (`hub init`, `upgrade`, `add`). The task index counts other members' open tasks, and `state --all` lists them. See `docs/hub.md`.
- Search: `memory-3layer search` runs a chain of providers, a hub's search service first, then qmd, then plain text, and also shows what other members of a hub wrote. `-n N` sets the number of results, `--here` limits them to the current project.
- Secrets have two levels, the user's and a project's (`secret put --project`). A storage keeps gpg-encrypted copies for other machines once `secret sync on` gives it a password; the password stays on the machine.
- The guard scans only the command that writes to memory, and does not take a code expression for a secret value.
- Sync runs at the end of each turn, keeps writes made while it runs, and tells the running session about tasks another machine brought.
- Qwen Code plugin: `harness/qwen-code`, run on Qwen Code 1.0.0-preview.1. The protocol and the repo templates target `AGENTS.md`, the file Qwen Code auto-loads; `.claude-docs/` keeps its name, so a repo used by both harnesses shares one L1b. The guard also covers Qwen Code's own memory directories. See `docs/qwen.md`.
- Task journals: a `checkpoint` record holds the state of a long task. `task show` prints the latest one whole and only the decisions and notes after it. The client asks for one once 40 KB is logged since the last (`TASK_CHECKPOINT_BYTES`). A checkpoint less than half the size of the previous one is flagged: it replaces the previous one in `task show`.
- Sync drops an active journal whose every record is already archived: a copy from before the close that another machine brought back, which showed the task as active again.
- `search` without qmd falls back to plain-text matching instead of failing: archives are reached only through search.
- Fixed: sync could delete from a storage files this machine never laid out (a base left by another client, a route added later), and the deletion reached the other machines. Now only a file this machine had at its last sync counts as deleted, and more than 10 deletions at once wait for `sync --allow-deletes`.
- Sync tells the session on a project when a storage holds its memory but this machine routes it elsewhere, usually a `[project]` rule missing on a new machine. `sync status` lists such projects.
- `sync` run by hand waits up to 30 s for a running sync, then fails instead of reporting success. Hooks still step aside.
- `secret put` with no terminal (a `!` command in Claude Code) says what to do instead of "empty value", and takes `--from-file <path>[:<line>]`. The protocol no longer suggests `!` for it.
- `install-cli` puts `memory-3layer` on the terminal's `PATH` through a shim that follows the enabled plugin; a local marketplace runs from its folder, not from its stale copy. The shim serves other plugins' commands too.
- `MEMORY_3LAYER_KEY` names the project for a command run outside it.

## v7.1.2 — 2026-11-02 — Shorter SESSION.md, fewer needless questions

- Rotation keeps one line per archive file in `SESSION.md` instead of a stub per arc, and folds existing stubs at the next `/memory rotate`.
- The stale `SESSION.md` warning no longer makes the agent ask "continue or reset" before answering a question unrelated to it.

## v7.1.1 — 2026-11-02 — macOS support

- macOS: dates, timeouts and `/memstat` work without GNU tools. Sync and `migrate` need bash 4 (`brew install bash`), find it by themselves, and say so when it is missing. Based on a report and fixes by @gorlitsyn.
- Fixed: when the home directory went through a symlink, the guard missed a secret in an `apply_patch` to a data directory file with no standard memory name, and a project with no remote got a different key.

## v7.1.0 — 2026-10-31 — Codex package

- Codex CLI plugin, built from its documentation. Not yet run on a real Codex: see `docs/codex.md`.
- The guard reads `apply_patch` patches.
- Documentation rewritten for the current layout. Upgrade steps are in `docs/migration.md`.
- Fixed: the guard missed a secret appended with `>>` to a data directory file with no standard memory name.
- Fixed: a write to memory made while a sync was running could be overwritten.

## v7.0.0 — 2026-10-31 — Harness-independent memory, sync, plugin

- Data moves out of the harness to `~/.local/share/memory-3layer`, keyed by the git remote, not by the directory. `memory-3layer migrate` and `import` bring older data and native notes.
- Sync through git storages the user chooses, routed by layer and project, with per-storage access and `sync check`.
- Installs as a Claude Code plugin, built and published from a release tag.
- Removed: `migrate.sh`, `/migrate-legacy-memory`.

## v6.4.0 — 2026-10-31 — Local secret store

Memory may end up synced, so it must never hold secret values. It now holds `secret://<name>` references, and the values stay on the machine.

**Added**
- **`bin/memory-secrets.sh`.** One mode-600 file per secret in `${MEMORY_SECRETS_DIR:-${XDG_DATA_HOME:-~/.local/share}/agent-secrets}`, outside `~/.claude`. Commands: `put`, `list`, `has`, `rm`, `run`, `get`, `scan`, `adopt`, `guard`. Values come in through stdin only and are never printed to a pipe. They are protected by file permissions and are not encrypted at rest.
- **`scan`** reports `file:line` and kind without the value. **`adopt`** moves a found value into the store and leaves a reference.
- **`guard` PreToolUse hook** blocks Write, Edit, MultiEdit and redirecting Bash commands that would put a secret into a memory file. Detection is pattern-based, so a short or plain-word password can get through; the protocol rule still applies. Merge it from `settings.snippet.json`: `install.sh` warns if it is missing and never edits an existing `settings.json`.
- **Protocol rule 9:** secrets never enter memory, in any layer.
- **`tests/memory-secrets-test.sh`.**

## v6.3.0 — 2026-06-30 — L2 size guardrail + rotation (state-driven distillation)

The L2 distillation guarantee in the protocol was **event-driven**: it fired on a "task done" signal that, in real journaling use, never arrives — so `SESSION.md` grew without bound (observed: 280 KB / 1081 lines over a month), and since it's re-injected every session start and after every compact, that's a recurring ~70–90k-token tax. The only existing guardrail was time-based (`last_updated` staleness >24h), which a continuously-updated journal sidesteps by construction. This adds the missing **size axis** and makes distillation **state-driven** (triggered by a threshold checked mechanically every session) instead of event-driven.

**Added**
- **L2 size guardrail in `hooks/session-start.sh`.** Reads soft/hard byte limits from the new `~/.claude/.memory-config` and injects an escalating recommendation when `SESSION.md` crosses them: soft → "rotate at the next pause", hard → "rotate before continuing". The trigger is deterministic (in the hook); the action stays model-driven. Both tiers are nudges, not gates — neither evicts active state.
- **`~/.claude/.memory-config`** (template `.memory-config.template`). Shell-sourced runtime config: `L2_SOFT_BYTES` (default 40000), `L2_HARD_BYTES` (default 80000), `L2_KEEP_ARCS` (default 2), `L2_ARCHIVE_BY_MONTH` (default 1). `0` disables a limit. Installed by `install.sh` and **preserved on upgrade** like `IDENTITY.md` (user data).
- **`/memory rotate [--dry-run]`.** Lossless relocation of CLOSED dated arcs out of `SESSION.md` into a recallable archive (`SESSION.archive.YYYY-MM.md`, alongside `SESSION.md` so qmd indexes it), leaving a one-line stub + pointer. Structural sections (Goal/State/Open questions/Blockers) and active arcs are never moved; the most recent `L2_KEEP_ARCS` closed arcs stay inline. Model-driven (no brittle shell regex over the user's arc/status convention); refuses to truncate live state when nothing is eligible.

**Fixed**
- **Project-slug derivation was wrong on native Unix paths**, so the staleness check (and now the size guardrail) never found `SESSION.md` on Linux/macOS/WSL2. `hooks/session-start.sh` stripped the leading dash and left `.` unreplaced, computing `home-u-src-github.com-x` where Claude Code's real dir is `-home-u-src-github-com-x`. Now keeps the leading dash and replaces both `/` and `.` with `-` (matching the observed `~/.claude/projects/` naming); the Git-Bash drive-letter branch also replaces `.` now.

## v6.2.4 — 2026-05-28 — Cross-platform portability (installer ships what's actually in the tree)

**Fixed**
- **`install.sh` was silently dropping files.** The script enumerated `hooks/`, `commands/` and `bin/` members by hardcoded name (`backup_and_install "$SRC/hooks/session-start.sh" ...` × N). Anything added to the tree later was never copied on a fresh install or upgrade — at v6.2.3 three files were affected. Replaced the per-file lists with directory-walk loops over `"$SRC/hooks/"*.sh`, `"$SRC/commands/"*.md`, `"$SRC/bin/"*.sh`, so `install.sh` now ships whatever is actually in the source tree, no list to forget to update.
- **`bin/memstat.sh` PROCESSES and HEALTH were Windows-only.** `get_procs()` and `get_cpu_time()` shelled out to `powershell.exe` unconditionally; on Linux/macOS the section always reported "idle" even while qmd was running, and HEALTH could never sample a CPU-time delta to detect stall. Added `uname -s` platform detection with a `ps`-based fallback for non-Windows. Affects `bin/memstat.sh`.
- **Hardcoded maintainer paths.** `hooks/session-start.sh` had two `/c/Users/greev/.claude/...` literals, and `commands/{codemap,memory,memstat,recall}.md` had `bash /c/Users/greev/.claude/bin/...` examples — copy-paste landmines for anyone who isn't the maintainer. Hook switched to the portable `$CLAUDE_HOME` (already defined as `${CLAUDE_HOME:-$HOME/.claude}`); docs switched to `bash ~/.claude/bin/...`.
- **CRLF on shell scripts under Windows Git defaults.** Added `.gitattributes` enforcing LF for `*.sh`, `hooks/*`, `bin/*`, `install.sh`, `migrate.sh`. Without it, any Windows Git client with `core.autocrlf=true` (the default on Git for Windows) silently converts shell scripts to CRLF on checkout, which breaks the `#!/usr/bin/env bash` shebang on WSL/Linux (`/usr/bin/env: 'bash\r': No such file or directory`). Existing checkouts with CRLF need a re-checkout (`git rm --cached -r . && git reset --hard HEAD`) for the rule to take effect.

**Added**
- **`README.ru.md`** — Russian-language overview of the 3-layer protocol: why it exists, layer-by-layer walkthrough (L0/L1a/L1b/L1-fallback/L2), install + upgrade flow, retrieval tools (`/recall`, `/codemap`, `/memstat`, `/memory`), Obsidian-vault use, and what does NOT go into memory.
- **INSTALL.md: nvm gotcha callout.** Claude Code's `Bash` tool runs a **non-interactive** shell that does not source `~/.bashrc`, so nvm's PATH injection is invisible — `node --version` works in your terminal but `qmd` (shebanged `#!/usr/bin/env node`) fails with `node: not found` inside Claude Code sessions. Documented in the qmd install section and in Troubleshooting, with the recommended fix: drop stable symlinks for `node`/`npm`/`npx` into `~/.local/bin` (on PATH unconditionally on Ubuntu 17.10+, Fedora, Arch), or install Node system-wide via NodeSource.

## v6.2.3 — 2026-05-21 — memstat process detection actually works

**Fixed**
- **`/memstat` couldn't see running processes** (always showed "idle" even while `node`/qmd was pegging CPU). Root cause: the PowerShell command was passed inside a bash single-quoted string containing `''node.exe''` — the embedded `''` silently terminates bash quoting, so PowerShell received a mangled command and returned nothing. Rewrote the process query using bash double-quotes with `\"`/`\$` escaping.
- **`running -1s`** — `Get-CimInstance` returns `CreationDate` already as a `[DateTime]`; the code called `ToDateTime()` (a WMI/`Get-WmiObject` idiom) which threw, yielding age -1. Now uses `CreationDate` directly.
- **False "possible stall" warning during model load.** The stall heuristic (>2min running, 0 vector delta) fired during the normal ~30-60s model-load / batch-compute phase when vectors haven't committed yet. Added a CPU-time delta as a second signal: if vectors aren't moving but the process is burning CPU → "working (vectors commit per-batch), not hung"; only flags a real stall when vectors are static AND CPU is idle.

## v6.2.2 — 2026-05-21 — Portable PATH fix (Git Bash) + memstat hardening

**Fixed**
- **PATH normalization on Git Bash.** The portable `_add_path` helper now converts Windows-style paths (`C:\Users\...\npm` with backslashes from `$APPDATA`/`$USERPROFILE`) to unix form before prepending to PATH. Previously these poisoned PATH and `qmd` resolved to a mangled, non-executable path — meaning the SessionStart hook's background `qmd update` and `/memstat`'s status query silently did nothing on a fresh install. Switched from empty `$USER` to `$USERPROFILE`. Affects `hooks/session-start.sh` and `bin/memstat.sh`.
- **`/memstat` honesty when qmd status is unavailable.** Retries once (transient SQLite lock during concurrent `qmd update`), and if still no data, HEALTH reports "index status unknown" instead of falsely claiming "fully embedded".

## v6.2.1 — 2026-05-21 — Hook does FTS-only refresh (no surprise CPU)

**Changed**
- SessionStart hook now runs **only** the lightweight `qmd update` (BM25/FTS rebuild, seconds) in its 6h-debounced background refresh. The heavy `qmd embed` (CPU-bound GGUF vector generation, minutes-long) is **no longer auto-run** — it's manual via `/memory refresh`.
- Rationale: on machines without working GPU acceleration, the background embed pegged CPU for ~30min and surprised users. BM25 (the `/recall` default) doesn't need vectors, so FTS-only auto-refresh keeps search fresh without the CPU cost. Run `/memory refresh` (or `/recall --hybrid` workflows) when you actually want fresh vectors.
- Removed `QMD_LLAMA_GPU` export from the hook (no longer loads models in background).

## v6.2.0 — 2026-05-21 — Memory dispatcher

**Added**
- `bin/memstat.sh` + `/memstat` slash command — a "task manager" for the memory subsystem. Shows:
  - **Processes** — running qmd/ctags processes with PID, RAM, runtime (yellow flag if >30min)
  - **Index** — vectors embedded vs pending, % coverage, per-collection file counts
  - **Refresh** — when the SessionStart hook last refreshed, whether next auto-refresh is due (6h debounce)
  - **Activity** — last line + age of each qmd log
  - **Health** — if an embed is running, samples vector delta over 3s to confirm forward progress; flags possible stall (>2min running, 0 delta) with the PID to kill
  - `--watch [seconds]` for a live auto-refreshing view
- Answers the recurring "why is node.exe eating my CPU and is it stuck?" question. The CPU spikes are the background `qmd embed` launched by the SessionStart hook (6h debounce); on machines without working GPU acceleration it runs CPU-only (~1-3s/chunk, ~30min full re-embed).

## v6.1.0 — 2026-05-19 — Migration tools

**Added**
- `migrate.sh` — mechanical migration of HTML-comment `<!-- last_updated: ISO -->` markers to YAML frontmatter (with `tags:` derived from filename). Auto-detects pre-2026-04-30 legacy directories (`MEMORY.md`, `feedback_*.md`, `project_*.md`, `reference_*.md`) and prints guidance for the AI-synthesis step. `--dry-run` flag for safe preview. Writes `.bak-<timestamp>` for every touched file.
- `commands/migrate-legacy-memory.md` — Claude Code slash command. Spawns an Agent that reads each legacy project directory, synthesizes a single new-format `project.md` per project preserving verbatim technical specificity (reviewer quotes, exact paths, error messages, port/version numbers), and moves originals into `<slug>/memory/legacy/`. Skips projects that already have new-format `project.md`. Non-destructive: only `mv`, never `rm`.
- INSTALL.md: new "Migrating older data" section explaining the two-step path (mechanical → AI synthesis) and when to use each.

## v6.0.1 — 2026-05-19 — Upgrade-safe installer

**Added**
- `install.sh` — idempotent installer. Detects first-install vs upgrade, backs up changed files with `.bak-<timestamp>`, **never overwrites** your `IDENTITY.md` (L0 user data) or `projects/` tree (L1-fallback + L2 sessions). `--dry-run` flag previews changes without writing.
- INSTALL.md: new "Install (or upgrade)" section explaining behaviour per file/dir, rollback recipe, format-compat notes for older installs (HTML-comment `last_updated` markers still work).

**Fixed**
- Manual install path in INSTALL.md guards `cp memory/IDENTITY.md` with a `[ ! -f ... ]` check to prevent silent L0 data loss on upgrade.

**Changed**
- `/recall` default mode flipped to BM25 (`qmd search`), with `--hybrid` flag opt-in for full BM25+vector+rerank. Hybrid requires the full GGUF model bundle loaded and a complete embed index — BM25 covers ~80% of recall queries with zero loading cost.

## v6.0.0 — 2026-05-19 — Initial public release

First public release. Hand-curated, in-repo memory protocol with hybrid retrieval and on-demand symbol map. 100% local. MIT.

## v6 — 2026-05-19 — Retrieval tools (pre-release development log)

**Added**
- `/recall <query>` slash command — hybrid search (BM25 + GGUF embeddings + LLM rerank) over all memory files, backed by [qmd](https://github.com/tobi/qmd)
- `/codemap def|callers|callees|outline <symbol>` — on-demand symbol map for the current repo via universal-ctags + ripgrep; cache in `<repo>/.codemap.tags`
- `/memory status | auto on|off | refresh` — protocol controls and optional auto-capture toggle (off by default)
- `bin/codemap.sh` — portable ctags+rg wrapper, self-locates binaries on Windows (winget paths) / macOS (brew) / Linux (apt)
- SessionStart hook now auto-refreshes the qmd retrieval index in background, debounced 6h

**Changed**
- Knowledge store organization: flat-only rule softened to allow shallow (1-level) folder grouping when a category has 5+ peer files — `protocols/`, `formats/`, `handoffs/` OK; deeper nesting still forbidden. Obsidian tags continue to do the primary categorization.
- Karpathy "LLM-OS" framing added to CLAUDE.md (context = RAM, file system = disk, tools = peripherals)

## v5 — 2026-05-13 — Knowledge store conventions

**Added**
- "Knowledge store organization" section in CLAUDE.md codifying flat + tags + filename-prefix conventions (`protocol_<name>.md`, `format_<name>.md`, `handoff_<topic>.md`)
- `index.md` as the routing source for multi-file knowledge stores
- `raw/` subdirectory convention for non-markdown data dumps
- Rule for when to split single `project.md` into multi-file (>200 lines, ≥3 distinct categories, or cross-file refs needed)

## v4 — 2026-05-07 — In-repo L1 pivot

**Changed**
- L1 split into **L1a** (`<repo>/CLAUDE.md`, thin entry, git-tracked, auto-loaded) + **L1b** (`<repo>/.claude-docs/*.md`, thick lazy-loaded, git-tracked)
- Old account-local `project.md` renamed to **L1-fallback** for repos where in-repo isn't appropriate
- Adopted "midnight server agent test" as the explicit decision rule for layer placement
- Added templates: `templates/repo/CLAUDE.md`, `templates/repo/.claude-docs/{index,gotchas,architecture,conventions}.md`

## v3 — 2026-05-07 — Obsidian compatibility

**Changed**
- HTML-comment `<!-- last_updated: ... -->` migrated to YAML frontmatter with `tags: [memory/l0|l1|l2|repo, ...]`
- StalenessHook regex stays compatible with both formats — no migration needed for existing files

## v2 — 2026-05-05 — Workflow patterns + L1 templates

**Added**
- Workflow patterns: pre-compact checkpoint, post-compact recovery, multi-session handoff, distillation on task wrap-up, bootstrapping in-repo L1
- L1-fallback template with structured sections (Repository, Layout, Stack, Endpoints, Conventions, Known gotchas, Roadmap)
- Rule: "L1 is where grabli live" — non-obvious footguns are the highest-leverage memory

## v1 — 2026-05-05 — Staleness detection + portability

**Added**
- `bin/session-start.sh` staleness check: if `SESSION.md` is >24h old, the hook injects a STALENESS WARNING so the model surfaces it to the user before silently continuing
- Portable hooks (use `$HOME`/`$CLAUDE_HOME` instead of hardcoded paths)
- `templates/` directory with separate `IDENTITY.md`, `project.md` templates for new installs
- Friend-shareable zip packaging
