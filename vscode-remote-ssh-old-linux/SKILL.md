---
name: vscode-remote-ssh-old-linux
description: Fix VS Code Remote-SSH connection failures on old Linux servers (CentOS 7, RHEL 7, similar) where system glibc < 2.28 or libstdc++ missing GLIBCXX >= 3.4.25 cause "The remote host does not meet the prerequisites for running VS Code Server" errors, OR where "Server status check failed" / exitCode==197 loops because the system wget is too old to accept --no-config. Triggers on mentions of "VS Code remote SSH broken", "vscode-server", "GLIBC_2.28 not found", "GLIBCXX_3.4.25 not found", "vscode old linux", "centos 7 vscode", "LinuxPrereqs", "Missing required dependencies. Please refer to our FAQ", "wget --no-config", "exitCode==197", "Server status check failed", or related VS Code Server / glibc compatibility errors when connecting to an old Linux server.
user-invocable: true
disable-model-invocation: false
allowed-tools: Read, Grep, Bash, Edit, Write
---

# Fix VS Code Remote-SSH on Old Linux (glibc < 2.28)

## Problem Summary

VS Code 1.99+ ships a `node` binary in its server tarball that requires:
- `GLIBC >= 2.28`
- `GLIBCXX >= 3.4.25` (libstdc++)

CentOS 7 / RHEL 7 / similar legacy distros only have `glibc 2.17` and old `libstdc++`. When the user connects with VS Code Remote-SSH, the prerequisite check fails and the connection aborts with errors like:

```
Warning: Missing GLIBCXX >= 3.4.25! from /usr/lib64/libstdc++.so.6.0.19
Warning: Missing GLIBC >= 2.28! from /usr/lib64/libc-2.17.so
Error: Missing required dependencies.
The remote host does not meet the prerequisites for running VS Code Server
```

## The Solution (5 minutes, no root needed)

VS Code 1.99+ has **built-in support for a custom glibc** via three environment variables. This skill installs a portable glibc 2.28 (from a Rocky Linux 8 RPM) and libstdc++ (via conda) into the user's home directory, then configures the env vars so VS Code auto-patches the `node` binary on every server install.

**Key insight:** Do NOT downgrade VS Code, do NOT need root, do NOT need to recompile glibc.

---

## Prerequisites Check

Run this on the **remote (old Linux) server** first:

```bash
# Confirm we're on the remote host (not the user's Mac/Windows machine)
hostname
uname -a
cat /etc/os-release | head -5

# Confirm glibc is too old
ldd --version | head -1
# Expected output: "ldd (GNU libc) 2.17" or similar (anything < 2.28)

# Check libstdc++
strings /usr/lib64/libstdc++.so.6 2>/dev/null | grep -E '^GLIBCXX_[0-9]' | sort -V | tail -3
# Expected output: GLIBCXX < 3.4.25
```

If glibc is already >= 2.28 and GLIBCXX >= 3.4.25, this skill is **not needed** — the problem is something else (network, SSH config, etc.).

If you have access to a conda installation OR can install miniconda, proceed. Otherwise this skill cannot run (we need conda for libstdc++ and patchelf).

---

## Step-by-Step Fix

All commands run on the **remote server**. Adjust `$HOME` paths if the user's home is non-standard.

### Step 1: Confirm conda is available

```bash
which conda || echo "no conda — need to install miniconda first"
```

If no conda:
```bash
# Install miniconda to ~/miniconda
curl -O https://repo.anaconda.com/miniconda/Miniconda3-latest-Linux-x86_64.sh
bash Miniconda3-latest-Linux-x86_64.sh -b -p ~/miniconda
source ~/miniconda/bin/activate
conda init bash
```

### Step 2: Create a conda env with newer libstdc++ + patchelf

```bash
conda create -n vscode -c conda-forge libstdcxx-ng patchelf -y
```

If `libstdcxx-ng` is unavailable, try `gcc=12` or `gcc_linux-64` instead.

Verify the libstdc++ has the needed GLIBCXX symbol:
```bash
strings ~/.conda/envs/vscode/lib/libstdc++.so.6 | grep GLIBCXX_3.4.25
# Should print: GLIBCXX_3.4.25 (or higher version)
```

If the user's conda env path differs, find it with `conda env list | grep vscode`.

### Step 3: Download and extract glibc 2.28 from Rocky Linux 8 RPM

```bash
mkdir -p ~/glibc-2.28
cd ~/glibc-2.28
curl -sL -o glibc.rpm "https://download.rockylinux.org/pub/rocky/8/BaseOS/x86_64/os/Packages/g/glibc-2.28-251.el8_10.16.x86_64.rpm"
rpm2cpio glibc.rpm | cpio -idmv
ls usr/lib64/ld-linux-x86-64.so.2 usr/lib64/libc.so.6
# Both files should now exist
```

If the URL 404s (Rocky Linux changes URLs over time), search for "rocky linux 8 glibc rpm" or use this fallback:
```bash
# Find the latest 2.28 RPM in the package directory
curl -s https://download.rockylinux.org/pub/rocky/8/BaseOS/x86_64/os/Packages/g/ | grep -oP 'glibc-2\.28[^"]*\.x86_64\.rpm' | tail -1
```

For other architectures (aarch64), use `aarch64` instead of `x86_64` in the URL and the corresponding `ld-linux-aarch64.so.1` interpreter name.

### Step 4: Prepare a patched libstdc++ + libgcc_s combo

The conda libstdc++ links against the *system* glibc by default. We need it to use the new glibc to avoid mixed-glibc segfaults. Copy them to a separate dir to avoid breaking the conda env:

```bash
mkdir -p ~/glibc-2.28/extra
cp ~/.conda/envs/vscode/lib/libstdc++.so.6.0.* ~/glibc-2.28/extra/
cp ~/.conda/envs/vscode/lib/libgcc_s.so.1 ~/glibc-2.28/extra/

# The conda libstdc++ symlinks need to be recreated in the extra dir
cd ~/glibc-2.28/extra
LIBSTDCPP=$(ls libstdc++.so.6.0.*)
ln -sf $LIBSTDCPP libstdc++.so.6
ln -sf $LIBSTDCPP libstdc++.so

# Patch them to find the new glibc via rpath
PATCHELF=~/.conda/envs/vscode/bin/patchelf
$PATCHELF --set-rpath ~/glibc-2.28/usr/lib64 ~/glibc-2.28/extra/$LIBSTDCPP
$PATCHELF --set-rpath ~/glibc-2.28/usr/lib64 ~/glibc-2.28/extra/libgcc_s.so.1
```

### Step 5: Configure VS Code's custom glibc env vars

VS Code 1.99+ checks three env vars in `bin/code-server` and `bin/helpers/check-requirements.sh`:
- `VSCODE_SERVER_CUSTOM_GLIBC_LINKER` — path to ld-linux
- `VSCODE_SERVER_CUSTOM_GLIBC_PATH` — colon-separated lib path
- `VSCODE_SERVER_PATCHELF_PATH` — path to patchelf binary

When these are set, VS Code:
1. Skips the prerequisite check entirely
2. Runs patchelf on the `node` binary to set rpath + interpreter to our paths

Set them in **three places** to handle all SSH session types:

```bash
NEW_GLIBC=~/glibc-2.28/usr/lib64
LIBSTDCXX=~/glibc-2.28/extra
PATCHELF=~/.conda/envs/vscode/bin/patchelf

# 1. ~/.ssh/rc — sshd-level, runs for every SSH session.
# The redirect below OVERWRITES an existing ~/.ssh/rc, and some setups keep
# their own commands there — back it up first and merge the old content back
# in by hand afterwards.
mkdir -p ~/.ssh
if [ -f ~/.ssh/rc ]; then cp ~/.ssh/rc ~/.ssh/rc.pre-vscode-fix.bak; fi
cat > ~/.ssh/rc << EOF
export VSCODE_SERVER_CUSTOM_GLIBC_LINKER="$NEW_GLIBC/ld-linux-x86-64.so.2"
export VSCODE_SERVER_CUSTOM_GLIBC_PATH="$LIBSTDCXX:$NEW_GLIBC"
export VSCODE_SERVER_PATCHELF_PATH="$PATCHELF"
EOF
chmod 600 ~/.ssh/rc

# 2. ~/.bashrc — bash sources this for non-interactive remote shells (SSH)
if ! grep -q "VSCODE_SERVER_CUSTOM_GLIBC_LINKER" ~/.bashrc; then
cat >> ~/.bashrc << EOF

# VS Code Remote-SSH custom glibc (old Linux fix)
export VSCODE_SERVER_CUSTOM_GLIBC_LINKER="$NEW_GLIBC/ld-linux-x86-64.so.2"
export VSCODE_SERVER_CUSTOM_GLIBC_PATH="$LIBSTDCXX:$NEW_GLIBC"
export VSCODE_SERVER_PATCHELF_PATH="$PATCHELF"
EOF
fi

# 3. ~/.bash_profile — login shells
if ! grep -q "VSCODE_SERVER_CUSTOM_GLIBC_LINKER" ~/.bash_profile; then
cat >> ~/.bash_profile << EOF

# VS Code Remote-SSH custom glibc (old Linux fix)
export VSCODE_SERVER_CUSTOM_GLIBC_LINKER="$NEW_GLIBC/ld-linux-x86-64.so.2"
export VSCODE_SERVER_CUSTOM_GLIBC_PATH="$LIBSTDCXX:$NEW_GLIBC"
export VSCODE_SERVER_PATCHELF_PATH="$PATCHELF"
EOF
fi
```

**CRITICAL:** Do **NOT** put the new glibc into `LD_LIBRARY_PATH` globally. System binaries (`/bin/env`, `grep`, etc.) are linked against the system ld-linux 2.17 and will hit relocation errors if they pick up glibc 2.28's `libc.so.6` (which expects glibc 2.28's ld-linux). The custom glibc only works for binaries with the matching interpreter set via patchelf.

### Step 6: Clear any broken existing server install

This deletes every installed VS Code server build, its extensions, and its
cached state under `~/.vscode-server`; everything re-downloads on the next
connection. Confirm nothing irreplaceable lives there first (some extensions
keep local state under `~/.vscode-server/data`).

```bash
rm -rf ~/.vscode-server
```

### Step 7: Verify the setup

Pre-install the server manually and run VS Code's actual scripts to confirm the fix works:

```bash
# Find the commit hash from VS Code's connection error log (line: "Using commit id ...")
# Or extract it from a recent VS Code: it's a 40-char hex matching VS Code's build
COMMIT=<40-char-commit-hash-from-vscode-error-log>

mkdir -p ~/.vscode-server/bin/$COMMIT
cd ~/.vscode-server/bin/$COMMIT
curl -sL -o vscode-server.tar.gz "https://update.code.visualstudio.com/commit:$COMMIT/server-linux-x64/stable"
tar -xzf vscode-server.tar.gz --strip-components=1
rm -f vscode-server.tar.gz
touch vscode-server.tar.gz.done

# Source env vars and run VS Code's own scripts
. ~/.ssh/rc

# This should print "Skipping server pre-requisite check" and exit 0
~/.vscode-server/bin/$COMMIT/bin/helpers/check-requirements.sh
echo "Exit: $?"

# This should print "Patching..." messages and the server version
~/.vscode-server/bin/$COMMIT/bin/code-server --version
```

Expected output of step 2:
```
Patching glibc from .../glibc-2.28/extra:.../glibc-2.28/usr/lib64 with patchelf...
Patching linker from .../ld-linux-x86-64.so.2 with patchelf...
Patching complete.
1.99.0   (or whatever version)
<commit-hash>
```

If you see `1.xx.x` and the commit hash, the fix is working. The user can now reconnect from VS Code.

---

## Critical Gotchas (Don't Skip)

1. **patchelf order matters.** `--set-rpath` MUST be done before `--set-interpreter`. Doing it in reverse order breaks the binary (segfault on startup). VS Code's `code-server` script does this correctly — see https://github.com/NixOS/patchelf/issues/524.

2. **DO NOT set `LD_LIBRARY_PATH` to the new glibc dir globally.** System commands will break with `relocation error: ... symbol _dl_audit_symbind_alt, version GLIBC_PRIVATE not defined`. The new glibc only works for binaries that use the matching new ld-linux as their interpreter. Setting LD_LIBRARY_PATH bypasses this rule and breaks system binaries.

3. **libstdc++ from conda must be patched too.** Without rpathing libstdc++ to the new glibc, you get mixed-glibc segfaults — libstdc++ tries to load symbols from system libc 2.17 while node loads libc 2.28 in the same address space.

4. **Don't use the system's old patchelf if available.** It may be too old (pre-0.10) and produce broken binaries. Use the conda-forge patchelf (0.17+).

5. **Test with the correct commit hash.** The VS Code commit hash changes with every release. Get it from the error log line: `Using commit id "<hash>"`. The pre-install in step 7 only validates the *current* version; new VS Code releases auto-trigger a fresh server install which auto-patches via the env vars.

6. **Verify the fix by sourcing `~/.ssh/rc` in your test shell** before running `check-requirements.sh`. Just having the file isn't enough — sshd sources it for the user's incoming session, but a manual test session won't unless you `. ~/.ssh/rc` yourself.

---

## How It Works (For Debugging)

```
User clicks Connect in VS Code
    ↓
SSH connects → sshd sources ~/.ssh/rc → exports VSCODE_SERVER_CUSTOM_GLIBC_*
    ↓
VS Code SCPs server tarball, extracts to ~/.vscode-server/bin/<commit>/
    ↓
VS Code runs bin/helpers/check-requirements.sh
    ↓ (sees VSCODE_SERVER_CUSTOM_GLIBC_LINKER is set)
Script prints "Skipping server pre-requisite check" and exits 0
    ↓
VS Code runs bin/code-server
    ↓ (sees all 3 VSCODE_SERVER_CUSTOM_GLIBC_* vars)
Script runs:
  patchelf --set-rpath "$LIBSTDCXX:$NEW_GLIBC" node
  patchelf --set-interpreter "$NEW_GLIBC/ld-linux-x86-64.so.2" node
    ↓
node now uses our patched glibc → server starts → connection succeeds
```

The reason this works without breaking system tools: only the patched `node` binary has its interpreter changed. The kernel reads ELF interpreter from each binary individually. System binaries still use `/lib64/ld-linux-x86-64.so.2` (glibc 2.17), node uses `~/glibc-2.28/usr/lib64/ld-linux-x86-64.so.2` (glibc 2.28). They coexist.

---

## Common Failure Modes & Fixes

### "Server status check failed" / exitCode==197 loop (wget --no-config)

**Symptom:** VS Code connects (SSH authenticates fine, server install is found or starts), then immediately prints:
```
Checking server status on port XXXXX with wget
wget: unrecognized option '--no-config'
exitCode==197==
Server status check failed - waiting and retrying
```
VS Code retries 5× and aborts. The user sees repeated password prompts when trying to open a folder.

**Cause:** CentOS 7 ships wget 1.14 (2012). VS Code's server install script uses `wget --no-config` for its status check. `--no-config` was added in wget 1.15 (2014), so 1.14 errors out.

**Diagnosis:**
```bash
wget --version | head -1        # GNU Wget 1.14 = affected
wget --no-config --version      # should now error if not fixed
```

**Fix — create a shim in `~/.local/bin/wget`:**

`~/.local/bin` is prepended to PATH in `~/.bashrc`, and bash sources `~/.bashrc` for SSH sessions (bash detects stdin-from-socket and reads it automatically). So a shim there overrides `/usr/bin/wget` before VS Code's install script sees it.

```bash
mkdir -p ~/.local/bin
cat > ~/.local/bin/wget << 'EOF'
#!/bin/bash
# Strips --no-config before forwarding to system wget (1.14 doesn't know this flag).
# VS Code Remote-SSH's server install script uses `wget --no-config` for status checks.
args=()
for a in "$@"; do
    [[ "$a" != "--no-config" ]] && args+=("$a")
done
exec /usr/bin/wget "${args[@]}"
EOF
chmod +x ~/.local/bin/wget
```

Also clean stale pid/log files from any failed server attempt (otherwise VS Code checks
a dead pid then immediately runs the failing wget):
```bash
# Find the commit hash from the VS Code log: "Using commit id ..."
COMMIT=8b640eef5a6c6089c029249d48efa5c99adf7d51   # example — use actual from log
rm -f ~/.vscode-server/.$COMMIT.pid ~/.vscode-server/.$COMMIT.log
```

**Verify:**
```bash
# Simulate login-bash PATH (same as VS Code's SSH session)
env -i HOME=$HOME TERM=xterm /bin/bash -l -c 'which wget && wget --no-config --version 2>&1 | head -1'
# Expected: ~/.local/bin/wget   then:   GNU Wget 1.14 ... (no error)
```

If `which wget` still shows `/usr/bin/wget`, check that `~/.local/bin` is in PATH via `~/.bashrc`.

**Why `~/.local/bin` and not `~/bin`:** `~/bin` is appended *after* `/usr/bin` in `~/.bash_profile`, so `/usr/bin/wget` wins. `~/.local/bin` is prepended in `~/.bashrc`, so the shim wins.

---

### "Copying VS Code Server to host with scp" hangs forever after a VS Code update

**Symptom:** VS Code Remote-SSH was working fine. After VS Code updates on the user's local machine, reconnecting shows `Setting up SSH Host <host>: Copying VS Code Server to host with scp` and never progresses. A clean reinstall by the user (manual `curl` + `tar` of the new server tarball into `~/.vscode-server/bin/<commit>/`) makes it work again — until the next VS Code update.

**Cause:** scp uses the remote shell's stdout as its binary data channel. Any stray bytes printed by `~/.bashrc` / `~/.bash_profile` / `/etc/bashrc` / `~/.ssh/rc` during the non-interactive SSH session that scp spawns will corrupt the protocol stream and hang the transfer. Typical culprits: HPC login banners echoed unconditionally from `.bashrc`, `cowsay`/`fortune`, `module load` chatter, `conda activate` that prints messages, etc.

This is silent during normal use because interactive shells display the noise as part of the prompt and nobody notices it's also being written for non-interactive sessions.

**Diagnosis (on the remote, simulating what scp sees):**
```bash
# Non-interactive login bash — the exact shell mode scp triggers.
bash -l -c 'true' 2>/dev/null
# Any output here is what's corrupting scp. It MUST be empty.

# Same, separated streams (stderr is fine, only stdout breaks scp):
bash -l -c 'true' >/tmp/scp-stdout 2>/tmp/scp-stderr
wc -c /tmp/scp-stdout    # MUST be 0
cat /tmp/scp-stderr      # informational only
```

If `/tmp/scp-stdout` is non-empty, grep the dotfiles for the offending text to find which file echoes it:
```bash
grep -n "<unique string from the output>" ~/.bashrc ~/.bash_profile ~/.profile ~/.ssh/rc /etc/bashrc /etc/profile 2>/dev/null
```

**Fix — guard the noisy line with an interactive-shell check** (do NOT just delete it; the user may want it in interactive logins):

```bash
# Replace lines like:
#     echo "Welcome to <cluster>..."
# with:
#     [[ $- == *i* ]] && echo "Welcome to <cluster>..."
#
# $- contains 'i' only in interactive shells, so the echo is skipped for scp/sftp
# and for VS Code's non-interactive server-install session.
```

If the noise comes from a `/etc/bashrc` or `/etc/profile` you can't edit (root-owned), put a redirect-to-stderr or interactive guard around the whole sourcing block in your `~/.bashrc`:
```bash
if [[ $- == *i* ]]; then
    [ -f /etc/bashrc ] && . /etc/bashrc
fi
```

**Verify (must produce zero stdout AND still export VS Code env vars):**
```bash
bash -l -c 'true' 2>/dev/null                                # MUST be empty
bash -l -c 'echo $VSCODE_SERVER_CUSTOM_GLIBC_LINKER' 2>/dev/null   # MUST print the linker path
bash -ic 'true' 2>/dev/null | tail -1                        # interactive — banner OK here
```

Once stdout is clean, the next VS Code update will scp the new server through successfully. No need to wipe `~/.vscode-server` — VS Code will install the new commit into a new subdirectory on its own.

**Why this only shows up *after* updates:** between updates, VS Code reuses the already-installed server in `~/.vscode-server/bin/<commit>/` and never invokes scp. The scp step only runs when the local extension sees a new commit hash it hasn't pushed to the remote yet — which is on every VS Code release.

---

### "Still seeing GLIBC error in VS Code log"
- Check env vars are actually exported during SSH: `ssh user@host 'env | grep VSCODE'`. If empty, sshd isn't sourcing `~/.ssh/rc` (rare — check `/etc/ssh/sshd_config` for `PermitUserRC yes`). Workaround: rely on `~/.bashrc` instead.

### "node segfaults when run manually"
- Wrong patchelf order. Re-extract the tarball and let VS Code's `code-server` script do the patching (not manual patchelf).
- Or: rpath set without interpreter — fixable with `patchelf --set-interpreter $NEW_GLIBC/ld-linux-x86-64.so.2 node`.

### "relocation error: symbol _dl_audit_symbind_alt"
- LD_LIBRARY_PATH is pointing to the new glibc globally. Remove it from `~/.bashrc` / `~/.bash_profile` / shell. The new glibc must only be reachable via the patched binary's rpath, not via env.

### "patchelf: cannot find section .interp"
- The binary was already statically linked or pre-patched. Re-extract the tarball fresh.

### "rpm2cpio: not found"
- Install via conda: `conda install -c conda-forge rpm-tools` or use 7zip alternative: `7z x glibc.rpm`.

### CPU/architecture mismatch (rare)
- aarch64 / arm64: use `ld-linux-aarch64.so.1` and download the aarch64 RPM.

### Lustre / NFS home dir issues
- Some parallel filesystems (Lustre) reject mmap of certain executables. Symptoms: SIGSEGV with `SEGV_ACCERR` immediately on execve. Workaround: install the patched server in a local-disk path instead of `~/.vscode-server`. See VS Code's `remote.SSH.serverInstallPath` setting.

---

## Cleanup / Uninstall

If the user later wants to remove the fix:

```bash
# Remove env vars from dotfiles
sed -i '/VSCODE_SERVER_CUSTOM_GLIBC/d' ~/.bashrc ~/.bash_profile
rm -f ~/.ssh/rc  # ONLY if it has nothing else in it

# Remove the glibc + conda env (saves ~500MB)
rm -rf ~/glibc-2.28
conda env remove -n vscode -y

# Remove the patched server
rm -rf ~/.vscode-server
```

---

## When NOT to Use This Skill

- User is on a modern Linux (Ubuntu 20.04+, RHEL 8+, CentOS Stream 8+, Fedora 30+) — the system already has glibc >= 2.28. The error must be something else.
- User has root and can upgrade the OS — that's a better long-term fix.
- User wants `code-server` (browser-based VS Code) instead — different problem; see code-server docs.
- User's distro is too old even for this (RHEL 6, etc., glibc < 2.12) — Rocky 8 RPM may not work; consider Rocky 9 RPM or compile glibc.
- Microsoft has removed `VSCODE_SERVER_CUSTOM_GLIBC_*` support — verify the env var names exist in `bin/code-server` and `bin/helpers/check-requirements.sh` before trusting this skill.

---

## References

- Microsoft VS Code FAQ: https://aka.ms/vscode-remote/faq/old-linux
- patchelf interpreter+rpath ordering bug: https://github.com/NixOS/patchelf/issues/524
- Rocky Linux 8 BaseOS RPMs: https://download.rockylinux.org/pub/rocky/8/BaseOS/x86_64/os/Packages/g/
- VS Code Remote-SSH GitHub issues tracker: https://github.com/microsoft/vscode-remote-release/issues
