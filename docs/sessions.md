# The log of sessions

Memory holds what an agent chose to write down. What it did not choose is lost: how the user says things, what they correct, which calls fail again and again. The log keeps that, for a program that looks for patterns over many sessions (Hypnos). It is raw material and not a layer of memory: no agent is given it, and search does not find it.

It is off until turned on, in `~/.config/memory-3layer/config`:

    SESSION_LOG=on
    SESSION_LOG_SKIP="github.com/owner/repo gitlab.example.com/team/app"   # projects left out
    SESSION_LOG_DAYS=365                                                   # a file not written to for so long is removed, 0 for never

## What is in it

`~/.local/share/memory-3layer-sessions/<key>/<date>-<app>-<session>.jsonl` (`MEMORY_3LAYER_SESSION_LOG_DIR` for another place), a JSON object a line:

| Row | Fields |
|---|---|
| the first | `session`, `app`, `project` |
| the user spoke | `at`, `said`, and `to`: the end of the agent's message they replied to |
| a call failed | `at`, `n`, `tool`, `call`, `error`, and `refused`: `person` when the user said no, `guard` when a permission check did |
| what worked instead | `at`, `n` of the failed call, `then`: a like call of the same tool among the next 12 |

Long texts keep their beginning and end. The output of calls that worked, and what is written to files, are not in it. A search that found nothing is no failure. Sessions that a program ran, and those of no project, are left out.

## How it is written

By a script, with no model, from the harness's own record of the session (Claude Code, Qwen Code, Kimi Code): in the background, at the end of each answer and before a compaction, from where it stopped the last time. Rows are only added. The end of a session would be too late: sessions live for days, and some never end. What a crash left unwritten is taken at the next session start. `memory-3layer sessions log` does it at once. It needs python3.

## Why it lies outside memory

- A line with a secret, a private key, and a password said in plain words are left out before writing. No filter knows them all, and calls and errors hold more of them than memory does.
- Sync sends every file it finds in memory, and a client older than this log would send it as it is. So it lies beside memory, as the store of secrets does, and stays on this machine.
