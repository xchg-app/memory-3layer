# memory-3layer

Memory for coding agents that lives in plain markdown files, outside any agent. Move to a new machine or another agent, connect your storage, and the work continues where it stopped.

[Русская версия](README.ru.md)

This repository is a fork of [openronin/memory-3layer](https://github.com/openronin/memory-3layer) and carries its experimental line, version 8: task journals, `CORE.md` and memory hubs. Version 7 is published from the original repository.

## Why

An agent loses its context on every compaction, new session and new machine. A harness's built-in memory stays with that harness on that machine. This tool keeps the memory in files you can read, diff and sync with git.

The agent writes the memory, not the hooks: actions aren't recorded mechanically. The one exception is a compaction, before which an agent gets no turn: the hook then logs the position in git and the last user turns to the session's task. Without being asked, it keeps a journal for each piece of work in flight and a file of what it has learned about the project, so work continues after a compaction, in a new session and on another machine. What you ask it to remember is marked as yours, and the agent doesn't change it without your permission.

Knowledge about code is kept apart from the code. Notes written into a repository lag behind it, so what an agent learns about a project goes into that project's memory, where it is rewritten as it goes stale, and every record carries the code revision it was written at.

## How it works

Each fact goes in the layer that matches how long it lives:

| Layer | File | Loaded | Holds |
|---|---|---|---|
| L0 Identity | `<data>/identity/IDENTITY.md` | every session | who you are, hard preferences; 25 lines at most |
| L1 Knowledge | `<data>/projects/<key>/CORE.md` | its `# Brief` every session (up to 5 KB), the rest on demand | decisions, rules and pitfalls of the project |
| L2 Tasks | `<data>/projects/<key>/_tasks/` | one line per task every session, a task on demand | work in flight, one append-only journal per task |
| Archive | `CORE.archive.*`, `_tasks/archive/` | only through search | closed tasks and parts moved out of `CORE.md` |

`<data>` is `~/.local/share/memory-3layer`. A journal is written only through the client (`memory-3layer task open|log|close`), so its format holds and a session can be given the state of a task instead of a file to read. Design: [docs/tasks.md](docs/tasks.md).

A project that still has `SESSION.md` from version 7 keeps working as before. `memory-3layer core init` moves it to the layout above, one project at a time.

`<key>` is the project's git remote, such as `github.com/owner/repo`, so a project has the same memory on every machine, worktree and branch. A project with no remote uses its path under `$HOME`, or a key you set with `memory-3layer pin`.

Hooks do the mechanical part:

| Event | What happens |
|---|---|
| Session start | Pull from storages, give the agent `IDENTITY.md`, the brief of `CORE.md` and the list of tasks, warn if `CORE.md` is too large. In Claude Code the profile and the project come from two hooks, each kept under the 10,000 characters a hook's context is given whole |
| Before a tool runs | Block a secret from being written to memory, allow writes to the memory directory |
| End of a turn, after a tool call | Sync in the background if memory changed, or every 5 minutes; tell the session about tasks another machine brought |
| Before compaction | Log the compaction to the session's task, tell the summarizer what to keep, push in the background; after it, the state of the session's task comes back first |
| Session end | Push in the background |

Secret values never enter memory. Memory holds `secret://<name>`, and the value stays in `~/.local/share/memory-3layer-secrets` on that machine, protected by file permissions, not encrypted. A storage can keep encrypted copies for your other machines: `memory-3layer secret sync on <address>`, see `docs/sync.md`.

The full rules the agent follows are in [CLAUDE.md](CLAUDE.md).

## Install

Claude Code:

```
/plugin marketplace add xchg-app/memory-3layer-claude-code
/plugin install memory-3layer@memory-3layer
```

Qwen Code:

```bash
qwen plugins marketplace add xchg-app/memory-3layer-qwen-code
qwen plugins install memory-3layer@memory-3layer
```

Restart the session. Nothing leaves the machine until you set a storage.

Other routes and optional tools: [INSTALL.md](INSTALL.md). Qwen Code: [docs/qwen.md](docs/qwen.md). Codex CLI, not yet run on a real Codex: [docs/codex.md](docs/codex.md). Coming from an older version: [docs/migration.md](docs/migration.md).

## Use

In a session you mostly talk to the agent. "запомни" or "remember" puts a fact about the project into `CORE.md` as your line, and a fact about you into `IDENTITY.md`.

| Command | What it does |
|---|---|
| `/recall <query>` | Search memory across projects |
| `/codemap def\|callers\|callees\|outline <symbol>` | Symbol map of the current repo |
| `/memory status\|auto on\|auto off\|refresh\|rotate` | Memory controls; `rotate` is for projects still on `SESSION.md` |
| `/memstat` | Search processes and index progress |

In Claude Code and Qwen Code, plugin skills are named `/memory-3layer:recall` and so on. The client:

```bash
memory-3layer state                     # tasks of this project: active and closed
memory-3layer task show <name>          # the state of one task
memory-3layer core init                 # move a project from SESSION.md to CORE.md and tasks
memory-3layer sync init <git address>   # set the default storage
memory-3layer sync status               # state of each storage
memory-3layer hooks                     # what the hooks did on this machine, and what failed
memory-3layer doctor                    # is this install in working order
memory-3layer secret put <name>         # store a secret, then write secret://<name> in memory
memory-3layer key                       # this project's key
memory-3layer                           # all commands
```

Syncing between machines, with separate storages for work and personal projects: [docs/sync.md](docs/sync.md). A memory hub is a git repository a team shares, where each member writes under their own login and reads everyone's: [docs/hub.md](docs/hub.md).

## Development

```
bin/memory-3layer     client: paths, keys, session context, migrate, import, search
bin/memory-tasks.sh   task journals and CORE.md
bin/memory-sync.sh    sync and routing
bin/memory-hub.sh     memory hubs
bin/memory-secrets.sh secret store, scanner, write guard
bin/codemap.sh        symbol map
bin/memstat.sh        search process monitor
hooks/                hook scripts, the same for every harness
commands/             slash commands; the package turns them into skills
CLAUDE.md             the protocol; the package turns it into the protocol skill
harness/<name>/       manifests, hook wiring and the memory importer of one harness
templates/, memory/   templates for IDENTITY.md and a memory hub's README
tools/package.sh      builds a package for one harness
tools/publish.sh      publishes a package to its repository
install.sh            manual install into ~/.claude
uninstall.sh          removes a manual install; memory stays
```

Tests, in bash, also run in CI:

```bash
for t in tests/*-test.sh; do bash "$t"; done
```

An annotated tag `vX.Y.Z` releases everything. The workflow runs the tests, publishes `memory-3layer-claude-code`, `memory-3layer-codex` and `memory-3layer-qwen-code` under the owner of this repository, and creates a GitHub release from the tag's body. Package repositories are generated, so changes go here.

## License

[MIT](LICENSE). Search is built on [qmd](https://github.com/tobi/qmd), the symbol map on [universal-ctags](https://github.com/universal-ctags/ctags).
