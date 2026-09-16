---
name: pro
description: Restore the saved Pro login for the next main-profile Claude Code launch. INVOKE ONLY when the user explicitly types /pro or requests this billing switch. This command does not purchase or change a subscription.
disable-model-invocation: true
allowed-tools: Bash(/home/scai/phd/aiz228171/bin/claude-billing pro)
---

The local billing command runs before this message reaches the model:

!`/home/scai/phd/aiz228171/bin/claude-billing pro`

Report the command result briefly. Tell the user to run **Developer: Reload Window**
in VS Code, or restart terminal Claude, to apply the selected billing mode.
The current process keeps its original billing mode until restarted.
Do not log out, change credentials, or restart VS Code yourself.
