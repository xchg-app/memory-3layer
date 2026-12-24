# Kimi Code

Status: run on Kimi Code 2.10.2 (Linux, WSL2) against a stub model. The events, the JSON on stdin and the `hookSpecificOutput` on stdout are Claude Code's, exit 2 blocks a tool call.

## Install

In a session:

    /plugins install https://github.com/xchg-app/memory-3layer-kimi-code

Or from this repository, before a release:

    tools/package.sh kimi-code /tmp/memory-3layer-kimi

and `/plugins install /tmp/memory-3layer-kimi`. Then `/reload` or a new session. Kimi keeps a copy of the package, so after another build install it again.

## What differs from Claude Code

- A plugin's hook runs in the plugin's directory. The project's directory comes in the JSON, so all hooks go through `hooks/kimi.sh`, which moves there first.
- Only `SessionStart` and `UserPromptSubmit` give text to the agent. What other harnesses say after a tool call (tasks from another machine, no task yet) is said with the user's next message.
- A compaction drops the memory context, and no session start follows it. The context, with the state of the session's task, comes back with the user's next message. If the agent goes on by itself after an automatic compaction, it has only the summary until then.
- The record of a compaction in the task's journal has no user turns: Kimi gives the hook no transcript.
- A subagent is not given the profile and the brief.
- A hook can block a call but not approve one, so Kimi may ask before a write to the memory directory.
- `bin/` isn't on `PATH`. The session context names the client, and skills use that path.
- Skills are named `/skill:memory-3layer:recall`, and so on. The repo entry file is `AGENTS.md`.
- There is no importer for sessions or memory of Kimi yet.
