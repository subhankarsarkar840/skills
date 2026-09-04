---
name: open-claude-session
description: Start a fresh interactive Claude Code session on the Param Pragya host with Remote Control enabled, inside a detached tmux session, and report the claude.ai/code link that reaches it from the researcher's phone. INVOKE ONLY WHEN THE RESEARCHER EXPLICITLY ASKS TO OPEN, START, OR SPAWN A NEW CLAUDE SESSION — for example "please open a claude session". Never load it on your own initiative, and never as a way to hand work to another session.
allowed-tools: [Bash]
---

# Open a new Claude session with Remote Control

The researcher works from a phone. The "+" button in the phone interface calls
`claude --cloud`, which creates a cloud session and never a session on this
server. The only way to obtain a session that runs on Param Pragya, inside a
real project directory, is to run `claude --remote-control` on the host. That is
what this skill does.

## What is assumed without asking

Remote Control is always enabled. tmux is always used, so that the new session
survives the phone disconnecting. The working directory is the directory of the
session that is running this skill, unless the researcher names a different one.
Do not ask about any of these three. Ask only when the researcher's request is
ambiguous about which directory they want.

## Login-node safety

Starting a Claude Code session is not compute. It is a Node process that waits
for input, so it is permitted on a login node and you must not take a compute
node for it. The hard rule against running compute on a login node still binds
the new session itself, exactly as it binds this one.

## Procedure

Run the block below in one Bash call. It creates the tmux session, starts Claude
inside it, and waits for the Remote Control banner to print the session URL.

```bash
DIR="$PWD"                                  # or the directory the researcher named
SUFFIX="$(date +%H%M%S)"
TMUX_NAME="rc-${SUFFIX}"
RC_NAME="$(basename "$DIR")-${SUFFIX}"

tmux new-session -d -s "$TMUX_NAME" -c "$DIR" -x 200 -y 50
tmux send-keys -t "$TMUX_NAME" "claude --remote-control $RC_NAME" Enter

URL=""
for _ in $(seq 1 20); do
  sleep 2
  URL="$(tmux capture-pane -t "$TMUX_NAME" -p \
        | grep -oE 'https://claude\.ai/code/session_[A-Za-z0-9]+' | head -1)"
  [ -n "$URL" ] && break
done

echo "tmux_session=$TMUX_NAME"
echo "rc_name=$RC_NAME"
echo "directory=$DIR"
echo "url=${URL:-NOT_FOUND}"
```

The window is created 200 columns wide on purpose. At the default width the
banner wraps the URL across two lines and the `grep` then returns a truncated
address.

## When no URL appears

`url=NOT_FOUND` means Claude started but something is blocking the banner. Do
not press keys blindly into the new session. Capture the pane and read it
first:

```bash
tmux capture-pane -t "$TMUX_NAME" -p | tail -30
```

The three causes seen so far are a directory-trust prompt on a folder Claude has
not opened before, an authentication prompt after a credential expiry, and an
update prompt. Show the captured text to the researcher and ask which answer
they want, because each of these grants something on their behalf. If instead
the pane is empty or shows a shell error, the `claude` binary did not start, and
the error text is the thing to report.

## Reporting the result

Report in this shape. The link line is the part the researcher acts on, so it
stays on its own line and is never folded into a paragraph.

```
A new Claude session is running on <hostname>, in <directory>.

How to reach it from your phone: open <url>

The session runs inside tmux session `<tmux_name>`, so it survives your phone
disconnecting. Remove it when you have finished with it by running
`tmux kill-session -t <tmux_name>`.
```

Also state the model that the new session started with, which the banner prints,
because it comes from the account default and is not always the one the
researcher expects. If they want a different one, `claude --remote-control
<name> --model <model>` sets it at startup, and `/model` changes it afterwards.

## Existing sessions

Before creating another session, check what is already running, because each one
holds an independent conversation and idle sessions accumulate on the login
node. `ListAgents` shows every session this account can reach and marks the ones
that are offline. `tmux ls` shows the tmux sessions on this host. A session
whose tmux window is gone is dead even if it still appears in `ListAgents`.
