# memory-3layer

Memory for AI agents: Claude Code, Qwen Code, Kimi Code, Codex. The agent remembers what you work on together: decisions, rules, unfinished work. It keeps that memory after a long conversation, the next day, on another computer, and with a different agent. The memory is plain text files that you own and can read. It works for any kind of work: code, texts, research, analytics.

[Русская версия](README.ru.md)

## What you get

- **The work continues where it stopped.** In a new session the agent already knows who you are, what the project is about and what is unfinished.
- **The agent keeps memory itself.** It keeps a journal for each unfinished piece of work and writes down what it learned about the project: a pitfall, a decision and its reason. You don't have to ask.
- **"Remember" is yours.** What you ask it to remember is marked as yours, and the agent doesn't change it without your permission.
- **Files you own.** Memory is markdown in `~/.local/share/memory-3layer`. Keep it on one computer, or sync it through a private git repository.
- **Secrets stay out.** Passwords and tokens are never written into memory: it holds only a reference to a value stored on your computer.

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

Kimi Code:

```
/plugins install https://github.com/xchg-app/memory-3layer-kimi-code
```

Restart the session. Nothing leaves your computer until you set up a storage. You need bash 4 or newer, git and python3: Linux and WSL have them; macOS needs `brew install bash`. Codex, a manual install and the settings: [INSTALL.md](INSTALL.md).

## Use

Just talk to the agent. For example:

- "Remember: reports go out on Mondays." The agent puts the rule into the project's memory as your line.
- "Remember that I answer briefly and in Russian." This goes into your profile and holds for every project.
- "What did we decide about the database?" The agent searches its memory before it answers.
- "Let's continue yesterday's work." The agent opens the journal of that work.

Commands, for when you need them:

| Command | What it does |
|---|---|
| `/recall <words>` | Search memory across all projects |
| `/memory` | How memory is doing: sync, hooks, errors |
| `/memory refresh` | Rebuild the search index |
| `/codemap def\|callers\|outline <name>` | For code: where a function is defined and who calls it |

In Claude Code and Qwen Code these are named `/memory-3layer:recall` and so on, in Kimi Code `/skill:memory-3layer:recall`.

## On another computer

Memory moves through a private git repository: an empty repository on GitHub, GitLab or your own server will do. On each computer:

```bash
memory-3layer sync init <repository address>
memory-3layer sync
```

After that, sync runs by itself: at the start and end of a session, and while you work. Separate storages for work and personal projects: [docs/sync.md](docs/sync.md). A team can share one memory hub, where each member writes under their own name and reads everyone's: [docs/hub.md](docs/hub.md).

## How it is organized

Memory has three layers, by how long a fact lives:

| Layer | File | When the agent sees it | What it holds |
|---|---|---|---|
| Profile | `identity/@<you>/IDENTITY.md` | every session | who you are, how you like to work; 25 lines at most |
| Project knowledge | `projects/<project>/@<you>/CORE.md` | its `# Brief` every session, the rest when needed | decisions, rules, pitfalls |
| Work in progress | `projects/<project>/@<you>/_tasks/` | a line per task every session, a task when needed | a journal for each unfinished piece of work |

Closed tasks and old parts of `CORE.md` go to an archive, which the agent finds by search. A project is a git repository, named by its address (`github.com/owner/repo`), so it has the same memory on every computer. A folder without git is named by its path.

The agent writes the memory. Hooks, small scripts the agent runs at certain moments, do the mechanical part:

| When | What happens |
|---|---|
| A session starts | Sync, then give the agent your profile, the project's brief and the list of tasks |
| A helper agent starts | Give it the profile and the brief, and tell it to report back instead of writing memory |
| Before a file is written | Stop a secret from getting into memory; warn when the agent writes into its harness's own memory, which stays on this computer |
| After a step | Sync in the background when memory changed; tell the agent about tasks another computer brought |
| Before a long conversation is compressed | Log it into the task's journal with your last requests, and tell the summary what to keep |
| A session ends | Sync in the background |

What a project learns is kept apart from the project itself. Notes in a repository fall behind it, so they live in memory, where the agent rewrites them when they go stale. The rules the agent follows: [CLAUDE.md](CLAUDE.md).

## Secrets

Memory holds `secret://<name>`, never the value. The value stays on your computer in `~/.local/share/memory-3layer-secrets`, protected by file permissions, not encrypted. Store one with `memory-3layer secret put <name>` in your terminal. A storage can keep encrypted copies for your other computers: [docs/sync.md](docs/sync.md).

## Development

This repository is a fork of [openronin/memory-3layer](https://github.com/openronin/memory-3layer) and carries its version 8: task journals, `CORE.md` and memory hubs. Version 7 is published from the original repository. The design: [docs/tasks.md](docs/tasks.md). An optional log of what was said and what failed in sessions: [docs/sessions.md](docs/sessions.md).

Everything is bash: the client is `bin/memory-3layer`, with `bin/memory-*.sh` beside it; `hooks/` and `harness/<name>/` wire it into each agent, and `CLAUDE.md` is the protocol. Tests also run in CI:

```bash
for t in tests/*-test.sh; do bash "$t"; done
```

An annotated tag `vX.Y.Z` releases everything: the tests run, the packages `memory-3layer-claude-code`, `-codex`, `-qwen-code` and `-kimi-code` are published, and a GitHub release is made from the tag. The package repositories are generated, so changes go here.

## License

[MIT](LICENSE). Search is built on [qmd](https://github.com/tobi/qmd), the symbol map on [universal-ctags](https://github.com/universal-ctags/ctags).
