---
name: nodejs-glibc-old-linux
description: Fix Node.js (and any npm-installed CLI tool like codex, opencode-ai, etc.) failing with "GLIBC_2.27/2.28 not found" or "GLIBC_2.25 not found" on old Linux servers (CentOS 7, RHEL 7, glibc 2.17). Installs the last Node.js release that ships a glibc-217 prebuilt binary via nvm, reinstalls the broken tool, and sets it as the nvm default. Triggers on: "GLIBC_2.27 not found", "GLIBC_2.28 not found", "GLIBC_2.25 not found", "node glibc error", "codex glibc", "nvm glibc centos 7", "node version too new", or any npm-installed CLI that crashes with glibc errors on CentOS 7 / RHEL 7.
user-invocable: true
disable-model-invocation: false
allowed-tools: Bash, Read, Edit, Write
---

# Fix Node.js glibc Errors on CentOS 7 / RHEL 7

## Problem

On CentOS 7 / RHEL 7 (glibc 2.17), running a Node.js binary or any tool installed via npm fails with:

```
node: /lib64/libm.so.6: version `GLIBC_2.27' not found (required by node)
node: /lib64/libc.so.6: version `GLIBC_2.27' not found (required by node)
node: /lib64/libc.so.6: version `GLIBC_2.28' not found (required by node)
node: /lib64/libc.so.6: version `GLIBC_2.25' not found (required by node)
```

### Root cause

- CentOS 7 ships glibc **2.17**; upgrading it system-wide requires root and is risky.
- Node.js v18+ requires glibc ≥ 2.28. Node.js v17 requires ≥ 2.17 but the official prebuilt binaries for v18+ still hardwire the newer glibc.
- The unofficial-builds project (https://unofficial-builds.nodejs.org) produced glibc-217 prebuilt variants up to **Node v23.7.0** (released January 2025). Starting with Node v24, glibc-217 builds were dropped.
- nvm by default downloads official Node binaries, which fail on glibc 2.17 for v18+.

### Why nvm's `npm` wrapper also fails

Many npm CLI binaries use `#!/usr/bin/env node` in their shebang. If the user's `$PATH` still lists the broken Node first, even a correct `npm install -g` under a working Node will produce wrapper scripts that invoke the broken Node. The fix is to ensure the working Node directory is first in PATH before installing or running anything.

---

## Diagnosis

Run these checks first:

```bash
# 1. Confirm glibc version
ldd --version | head -1
# Expected on CentOS 7: ldd (GNU libc) 2.17

# 2. Confirm the failing binary and where it lives
which node && node --version 2>&1
which codex 2>&1  # or whichever tool is failing

# 3. Confirm nvm is managing node
nvm --version && nvm current

# 4. Check available nvm node versions
ls ~/.nvm/versions/node/
```

If glibc is ≥ 2.28, this skill does not apply — look elsewhere (missing tool install, PATH issue, etc.).

---

## Solution: Install Node v23.7.0 glibc-217 Build

Node **v23.7.0** is the latest version with an official glibc-217 prebuilt binary. It satisfies most tools' `engines: { node: ">=16" }` requirement.

### Step 1 — Download and extract

```bash
# Download the glibc-217 tarball (no root needed). Keep the upstream filename
# so the checksum line below matches it.
curl -fsSL "https://unofficial-builds.nodejs.org/download/release/v23.7.0/node-v23.7.0-linux-x64-glibc-217.tar.gz" \
  -o /tmp/node-v23.7.0-linux-x64-glibc-217.tar.gz

# Verify against the project's published checksums BEFORE extracting — a
# truncated or tampered tarball fails here instead of failing mysteriously later
curl -fsSL "https://unofficial-builds.nodejs.org/download/release/v23.7.0/SHASUMS256.txt" \
  -o /tmp/node-shasums.txt
(cd /tmp && grep "node-v23.7.0-linux-x64-glibc-217.tar.gz" node-shasums.txt | sha256sum -c -)

# Extract directly into nvm's version directory so nvm can manage it
mkdir -p ~/.nvm/versions/node/v23.7.0
tar -xzf /tmp/node-v23.7.0-linux-x64-glibc-217.tar.gz \
  -C ~/.nvm/versions/node/v23.7.0 \
  --strip-components=1

# Verify it works
~/.nvm/versions/node/v23.7.0/bin/node --version
# Expected: v23.7.0  (with no glibc errors)
```

### Step 2 — Reinstall the broken tool

Use the working node/npm directly (via PATH prefix) so shebang wrappers point to the right binary:

```bash
# Reinstall the tool — replace @openai/codex with whatever package failed
PATH=~/.nvm/versions/node/v23.7.0/bin:$PATH npm install -g @openai/codex

# Verify the tool runs
PATH=~/.nvm/versions/node/v23.7.0/bin:$PATH codex --version
```

### Step 3 — Set v23.7.0 as the nvm default

```bash
# Source nvm first if needed
source ~/.nvm/nvm.sh

nvm alias default 23.7.0
```

nvm is already loaded in `~/.bashrc` (via `[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"`), so new shells will automatically use v23.7.0.

### Step 4 — Verify in a new shell

Open a new terminal and run:

```bash
node --version   # should print v23.7.0
codex --version  # or your tool — should work without glibc errors
```

---

## Environment-specific Notes (IIT Delhi HPC)

This fix was developed and validated on the IIT Delhi HPC login nodes (`login03`), which run CentOS 7.9 with glibc 2.17. The same approach applies to any CentOS 7 / RHEL 7 node.

**Remember:** Do not run compute jobs on login nodes. This fix only enables CLI tools (like `codex`) that perform lightweight operations. If the tool needs to run heavy inference, follow the PBS job submission workflow in AGENTS.md.

---

## Common Failure Modes

### "Still getting glibc errors after installing v23.7.0"

The tool's wrapper script has `#!/usr/bin/env node` and `env` is resolving to the old broken node because `~/.nvm/versions/node/v25.x.x/bin` (or similar) is still first in PATH.

Fix: make sure `nvm alias default 23.7.0` is set and open a fresh shell. Or run with the explicit PATH prefix:
```bash
PATH=~/.nvm/versions/node/v23.7.0/bin:$PATH <your-tool>
```

### "node --version prints v23.7.0 but npm --version fails"

npm's shebang is `#!/usr/bin/env node`. If called without the PATH prefix, `env` finds the wrong node. Always either:
- Use the full PATH prefix: `PATH=~/.nvm/versions/node/v23.7.0/bin:$PATH npm ...`
- Or open a fresh shell after `nvm alias default 23.7.0`

### "curl: (60) SSL certificate problem" when downloading tarball

The HPC login nodes may have outdated CA certs. Do **not** bypass verification
with `-k` — the checksum step catches a corrupted download, not a redirected
one. Point curl at a current CA bundle instead; any recent conda env carries
one:
```bash
CA_BUNDLE=$(ls ~/.conda/envs/*/ssl/cacert.pem 2>/dev/null | head -1)
curl --cacert "$CA_BUNDLE" -fsSL "https://unofficial-builds.nodejs.org/..." -o /tmp/node-...tar.gz
```
If no bundle exists, download the tarball on a machine with current CA
certificates and copy it over — the SHASUMS check in Step 1 still verifies it.

### "The tool requires Node ≥ 24 (or higher)"

Node v23.7.0 is the highest version with a glibc-217 build. If the tool hard-requires Node ≥ 24:

1. Check if a musl (Alpine Linux) binary of the tool exists — musl statically links libc so glibc version is irrelevant.
2. Use the tool inside a Singularity/Apptainer container (available on many HPC systems) with a modern OS image.
3. Check if the tool has a pure-Python or pure-binary alternative that doesn't need Node.

### "v23.7.0 doesn't appear in `nvm ls`"

That's fine — nvm discovers versions by scanning `~/.nvm/versions/node/`. As long as the directory exists and the binary works, `nvm alias default 23.7.0` will register it.

---

## Checking the glibc-217 Build Index

The full list of Node versions that have glibc-217 builds is at:

```
https://unofficial-builds.nodejs.org/download/release/index.tab
```

Filter for lines containing `linux-x64-glibc-217` in the `files` column. As of May 2026, the latest is **v23.7.0**. If a newer glibc-217 build is released, substitute that version number throughout this skill.

To check programmatically:
```bash
curl -sSL https://unofficial-builds.nodejs.org/download/release/index.tab \
  | awk '$3 ~ /glibc-217/ {print $1, $3}' \
  | head -5
```

---

## Cleanup / Rollback

To undo everything and go back to the previous state:

```bash
# Restore the old default (replace v25.0.0 with whatever was default before)
source ~/.nvm/nvm.sh
nvm alias default 25.0.0  # or whichever version was default

# Remove the v23.7.0 installation
rm -rf ~/.nvm/versions/node/v23.7.0

# Reinstall the tool under the old node (will fail again on glibc 2.17, but reverts state)
# PATH=~/.nvm/versions/node/v25.0.0/bin:$PATH npm install -g @openai/codex
```

---

## References

- Unofficial Node.js builds index: https://unofficial-builds.nodejs.org/download/release/
- Node.js platform support policy: https://github.com/nodejs/node/blob/main/BUILDING.md#platform-list
- nvm (Node Version Manager): https://github.com/nvm-sh/nvm
