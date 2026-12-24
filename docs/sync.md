# Sync between machines

Memory syncs through private git repositories you choose, so it can follow you to another machine while work data stays in a work storage. Nothing is sent until a storage is set.

    memory-3layer sync init <git address>     # set the default storage
    memory-3layer sync check                  # test access
    memory-3layer sync                        # sync now; hooks do this on their own
    memory-3layer sync status                 # state of each storage
    memory-3layer sync route [key]            # where a project's data goes

The code is in `bin/memory-sync.sh`.

## Which storage holds what

The user configures storages. Sync runs against every storage in use.

| Data | Storage is set | Notes |
|---|---|---|
| Your profile, `IDENTITY.md` | globally only | one per user, belongs to no project |
| Other files of a project, such as notes imported from a harness (the `project` layer) | by layer, by project | |
| `CORE.md` and the task journals in `_tasks/` (the `session` layer) | by layer, by project | |
| Files kept with a project or an area in `_files/`; over 1 MB they stay on the machine | with `CORE.md` | |
| Closed tasks in `_tasks/archive/`, `CORE.archive.*`, and `SESSION.archive.*` left by version 7 (the `archive` layer) | by layer, by project | defaults to the storage of the `session` layer |

What a repository itself holds (`CLAUDE.md`, `.claude-docs/`) is not memory and is not synced: it travels with the code.

The most specific rule wins:

    project + layer  >  project  >  layer  >  default

A project beats a layer on purpose. If a project is assigned to a corporate storage and the whole `session` layer to a personal one, that project's journals stay corporate. The reverse order would leak work data because of a rule that never mentions the project.

`none` is a valid storage at every level and means the data stays on this machine.

Other rules:

- Credentials are never in the configuration: an ssh key, or `secret://<name>`.
- An unreachable storage doesn't block the others. Each one reports its own state.
- A storage that holds a project this machine routes elsewhere is reported: the session on that project is told, and `sync status` lists it. On a new machine it is usually a `[project]` rule missing from `storage.conf`.
- `sync` from a hook steps aside when another sync is running. Run by hand, it waits up to 30 s (`MEMORY_3LAYER_LOCK_WAIT`), then fails.
- Changing a project's storage copies the data. Removing it from the old storage is done by hand and can't reach git history, so `sync status` warns about that.
- `memory-3layer secret scan` runs before anything is sent. A file with a finding stays local and blocks only itself.
- A deletion is sent only for a file this machine had at its last sync. A file it never laid out (the route came later, another client synced before) is pulled in, not deleted. More than 10 deletions at once (`MEMORY_3LAYER_MAX_DELETES`) look like an accident: they are not sent and the files come back. A task moved to the archive doesn't count. To send such a deletion, delete again and run `memory-3layer sync --allow-deletes`.

## Configuration format

`key = value`, `[section]`, `# comment`.

    default = git@github.com:someone/memory.git
    archive = none

    [project gitlab.example.com/team/app]
    default = git@gitlab.example.com:someone/memory.git
    archive = none

    [project github.com/someone/private-notes]
    default = none

Keys: `default`, `identity` (global only), `project`, `session`, `archive`: the layers of the table above.

Two files. At the same level of the order above, the first one wins:

1. `~/.config/memory-3layer/storage.conf`: this machine only, never synced.
2. `routing.conf` at the root of the data directory: goes to the default storage and travels to a new machine.

A new machine needs one address, the default storage. A rule that must not be visible in that storage, such as a corporate project's name or address, goes in the local file and is set again on each machine.

`aliases.tsv` entries are stored with the project's own storage, for the same reason.

With `default = none` a new project is synced nowhere until it has a section of its own. Its session start and `sync status` say so; `default = none` in the project's section keeps it on the machine without the note. `rekey` and `pin` move a project's section to the new key. `sync status` also reports a section whose key is broken, belongs to a project that was moved to another key, or has no memory on this machine.

## Several hubs for one project

    [project gitlab.example.com/team/app]
    write = git@gitlab.example.com:alice/memory.git all
    write = git@gitlab.example.com:team/memory.git core

Each `write` line names one more hub that gets the user's own memory of the project, and brings back what the user's other machines sent there. After the address come the levels; with none it is `core`:

| Level | What it sends |
|---|---|
| `core` | `CORE.md` |
| `tasks` | open task journals with their files |
| `archive` | closed tasks, `CORE.archive.*`, `SESSION.archive.*`, and `CORE.log.*`, whose diffs hold what `CORE.md` no longer says |
| `files` | `_files/` |
| `all` | all of the above, and what no level names: encrypted secrets, imported notes |

- A project with a `write` line uses only its `write` lines: `default`, `project`, `session` and `archive` do not apply to it. `write = none` keeps it on the machine. Without one the rules above work as before.
- An unknown level is reported and sends nothing. `write` is not allowed outside a `[project]` section.
- One hub should get `all`, or another machine receives only a part. `sync status` and the session start say when none does.
- A hub with other members gets nothing of a project before the user says so, since what entered it stays in its history. The session start and `sync status` show how many files of each level wait, and `memory-3layer sync --publish <key>` sends them (`identity` instead of a key for the profile). A level added later waits for the same word.
- A narrower level does not remove what was sent: a machine that takes everything from that hub would read it as a deletion. `sync status` counts such files.
- A new machine writes the lines itself for the projects it finds in the connected hubs: `all` for a hub with no other members, and for a shared one only the levels it already holds.

## Files of projects without code

    memory-3layer project new culture                 # a directory for files, and memory
    memory-3layer project sync <git address>          # keep the files in that repository

- `~/xchg/files/<space>/` (`MEMORY_3LAYER_FILES` in the config for another place than `~/xchg/files`) is one git repository for all projects of a space, and each project is a directory in it. A repository per project does not have to be made by hand, and private and work files stay apart as their spaces do.
- Sync commits what changed, so there is a history even with nowhere to send it. `project sync <address>` names a repository, and from then on sync fetches, merges and pushes as well. The address is written to `projects.conf` (below), so it is named once: the user's other machines make the directory, and follow when the address changes. Access to it is each machine's own, by ssh key or credential helper.
- It is an ordinary repository. When two machines changed the same place, sync leaves it as it was and tells the session, which merges it with git.
- A file with a secret in it, or over 50 MB (`MEMORY_3LAYER_FILES_BYTES`), is not committed, and the session is told. A repository cloned inside is left out: it has its own home.
- A project that several people work on needs a repository of its own: move the files there and the memory with `rekey`.
- `_files/`, where 9.2 to 11.0 kept such files inside memory, is still synced. `project new <name>` moves it out.

## projects.conf: which directory is which project

A project's key is its git remote. What a remote doesn't say is listed in `projects.conf`:

    [project xchg.app/alice/culture]
    repository = https://github.com/alice/files.git
    directory  = culture
    files      = yes

- `<home>/identity/@<me>/projects.conf` travels with the profile, to every machine of its user. `~/.config/memory-3layer/projects.conf` is for this machine only and comes first. There `path = <absolute path>` stands in place of `repository`, for a repository with no origin or a directory outside git.
- `repository` is compared with `origin` without the scheme, login, port, `.git` and letter case. `directory` is counted from the root of the repository; without it the entry is about the whole repository.
- A directory below a listed one belongs to that project, and the longest entry wins. A repository split into directories is no project itself, nor is a directory in it that is not listed. A repository cloned inside keeps its own key.
- `files = yes` marks a project without code: sync keeps its repository in `~/xchg/files/<space>/` and commits there. It never commits in any other repository.
- `project new`, `project sync`, `pin` and `unpin` write the file. Several projects in one repository of code are added by hand.
- Repositories themselves hold no settings, so a foreign one can't pass for a project of the user's.
- xchg has the same format and the same search, with a list of its own in its hub: a project added or moved here is to be added there too.

## Other people's memory

    [project github.com/owner/lib]
    write = git@gitlab.example.com:alice/memory.git all
    read = git@gitlab.example.com:other-team/memory.git

- What other members of a hub know about a project lies next to the user's own memory, in `projects/<key>/@<person>/`. It comes from every hub the project is written to, and from the hubs of its `read` lines, to which nothing is sent, not even a row in `contacts.md`. `read = none` turns it off for a project.
- It is a copy: laid out again when the hub changes, removed when it is gone there or the rule is. Their profiles, encrypted secrets and symbolic links are never laid out.
- A session gets one line: whose memory is there and how fresh it is. The guard blocks writing into it.
- `people.md` in the data directory says who is who, one row per account in a hub. The client adds rows and changes none. The same login in two hubs is taken for two people, and the second is named `<login>-<hub>`; to say it is one person, give both rows the same `person`. When two hubs hold one file of a person, the one changed last is shown. The file stays on this machine: it names every hub.

## Access

Sync runs plain git, so what already works for git works here: `~/.ssh/config`, an agent, credential helpers. For one storage, add a section to `storage.conf`:

    [storage git@gitlab.example.com:someone/memory.git]
    ssh_key = ~/.ssh/memory_key        # used alone, without the agent or other keys

    [storage git@other.example.com:someone/memory.git]
    ssh_agent = ~/.ssh/agent.sock

    [storage https://gitlab.example.com/someone/memory.git]
    username = oauth2
    password = secret://gitlab-memory

- `[storage]` is read only from `storage.conf`. Paths belong to one machine, and `routing.conf` travels.
- `password` is only ever `secret://<name>`. A literal value, or a password inside the address, is refused.
- Sync never prompts. A key with a passphrase and no agent can't work in the background, so hooks need a key without one (limited to this repository), a token, or a running agent.
- `memory-3layer sync check` tests read and write access, changes nothing, and says what to fix.

## Secrets

Secret values stay out of memory, and by default out of every storage: a new machine gets `secret://<name>` references with nothing behind them. A storage can also keep the values, encrypted:

    memory-3layer secret sync on <address>      # asks for a password, kept only on this machine

- A secret has a level, like memory. The user's own (`secret put <name>`) goes to the storage that holds identity, as `identity/_secrets/<name>.gpg`. A project's (`secret put <name> --project`) goes to that project's storage, as `projects/<key>/_secrets/<name>.gpg`. A reference `secret://<name>` is looked up in the project first, then among the user's own.
- Each storage has its own password. It is stored in the secret store on the machine and is never sent. A secret routed to a storage without a password, or to `none`, stays on the machine.
- A file is one secret, encrypted with `gpg --symmetric` (AES-256, the key derived from the password with the highest iteration count). Names are not hidden.
- On another machine: connect the storage, sync, give the same password with `secret sync on <address>`, sync again. A password that does not open what the storage holds is reported, and nothing is encrypted with it.
- A changed value replaces its file, and `secret rm` deletes the file on every machine. When two machines change one secret, the newer wins and the other encrypted copy is kept under `superseded/`.
- What it does not protect from: everything stays in git history, so whoever gets a copy of the storage can try passwords offline for as long as they like, and a leaked password means every secret kept there is reissued. The password is as strong as the protection gets.
- The credential of a storage itself can't come from that storage: it is entered by hand on a new machine.

## Mechanics

Each storage is a private git repository, cloned to `~/.local/state/memory-3layer/storages/<id>/`. The data directory stays a single plain tree, so agents, hooks and search don't know about storages. Clones are only transport.

On the machine a file lies under its author, `projects/<key>/@<me>/CORE.md`. In a hub it lies under the login the user has there, and in a storage that is no hub under no name, as before version 10: machines with version 9 and version 10 can share a storage.

Version 9 kept the clones in `stores/`. Version 10 moves them and leaves a file there. A client of version 9 on the same machine would take `@<me>` for a project and send memory to wrong paths; with the file in place it cannot start a sync, and answers `not synced`.

    sync, for each storage:
      fetch
      for each file routed here: three-way compare of data dir, clone, remote
      scan what is going out
      commit, push

Triggers:

| When | What | If it fails |
|---|---|---|
| Session start | sync; the context waits for it at most 15 seconds | start with local data, say so |
| End of each agent turn | in the background, if memory changed or the last sync is over 5 minutes old | retried at the next trigger |
| After a tool call | the same, at most once a minute, for long turns | retried at the next trigger |
| Before compaction, session end | commit and push in the background | retried at the next trigger |
| `memory-3layer sync` | everything, in the foreground | reported per storage |

A harness with no suitable hook relies on the session start of the next session, or on the command.

A running session sees another machine's changes when it next reads a file. The context injected at its start isn't refreshed, with one exception: tasks. A sync notes in `~/.local/state/memory-3layer/arrived` every journal it brought (new, updated, closed), and the next hook after a tool call in that project tells the agent their names. Only one session hears of them: the first one in the project to run a tool, or to start. `memory-3layer sync` prints them as well.

A session can write while a sync runs. A write made after the sync copied the file out stays in the data directory and goes out with the next sync.

## Conflicts

Two machines can change the same `CORE.md`.

- Git merges changes in different parts of a file.
- If it can't, the file is disputed. The storage keeps the version it had, this machine keeps its own, and the other one is put next to it, in `superseded/conflict-<host>/CORE.md`.
- While that copy is there, the file goes to no storage, and no storage replaces it. What the other machine writes meanwhile is put next to it too. Everything else syncs as usual.
- The agent is told after its next tool call and at every session start: merge the two into the file, then delete the copy. The next sync sends the result to every hub.
- Only the machine that came second has something to merge, and the copy never leaves it.

The same happens at the first sync with a storage, and after a rule is added for one that already holds the project: a file that differs is disputed, not overwritten. Files that such a storage has and this machine does not are laid out, and the session is told their names, since an old copy can bring back what was deleted long ago.

An encrypted secret can't be merged: the newer version wins, and the other is kept in `superseded/`.

`IDENTITY.md` follows the same rule. Archives are append-only in practice: both sides' parts are kept. Task journals are joined record by record instead.
