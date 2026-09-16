---
name: api
description: Select Experiential Labs API billing for the next main-profile Claude Code launch. INVOKE ONLY when the user explicitly types /api or requests this billing switch. This command does not configure APIs in a project.
disable-model-invocation: true
allowed-tools: Bash(/home/scai/phd/aiz228171/bin/claude-billing api)
---

The local billing command runs before this message reaches the model:

!`/home/scai/phd/aiz228171/bin/claude-billing api`

Report the command result briefly. Tell the user to run **Developer: Reload Window**
in VS Code, or restart terminal Claude, to apply the selected billing mode.
The current process keeps its original billing mode until restarted.
Do not log out, change credentials, or restart VS Code yourself.
