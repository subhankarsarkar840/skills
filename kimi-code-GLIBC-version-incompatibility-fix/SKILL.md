---
name: kimi-code-GLIBC-version-incompatibility-fix
description: Fix Moonshot AI's Kimi Code VS Code extension on old Linux servers (CentOS 7, RHEL 7) where the bundled PyInstaller CLI fails with "[PYI-NNNNN:ERROR] Failed to load Python shared library ... libpython3.14.so.1.0: /lib64/libm.so.6: version GLIBC_2.35 not found". The bundled CLI ships libpython3.14 and libgcc_s built against glibc 2.35, which CentOS 7 (glibc 2.17) cannot satisfy. Triggers on mentions of "kimi-code GLIBC", "PYI- ERROR", "libpython3.14.so.1.0", "kimi CLI Not Found", "moonshot-ai.kimi-code", "GLIBC_2.35 not found", or "The bundled CLI is unavailable" in the Kimi Code webview.
user-invocable: true
disable-model-invocation: false
allowed-tools: Read, Grep, Bash, Edit, Write
---

# Fix Kimi Code Extension Bundled CLI on Old Linux (glibc < 2.35)

## Problem Summary

Moonshot AI's `moonshot-ai.kimi-code` VS Code extension ships a bundled PyInstaller CLI at:
```
~/.vscode-server/data/User/globalStorage/moonshot-ai.kimi-code/bin/kimi/
├── kimi                       # the PyInstaller bootloader (needs only glibc 2.14)
└── _internal/
    ├── libpython3.14.so.1.0   # NEEDS GLIBC_2.35
    ├── libgcc_s.so.1          # NEEDS GLIBC_2.35
    └── ... (other bundled .so files, mostly glibc 2.14–2.34)
```

On CentOS 7 / RHEL 7 / similar (glibc 2.17), the PyInstaller bootloader spawns successfully, but immediately fails to `dlopen` libpython3.14:

```
[PYI-12345:ERROR] Failed to load Python shared library
'.../moonshot-ai.kimi-code/bin/kimi/_internal/libpython3.14.so.1.0':
/lib64/libm.so.6: version `GLIBC_2.35' not found (required by .../libpython3.14.so.1.0)
```

The Kimi Code panel in VS Code displays "CLI Not Found — The bundled CLI is unavailable. Please install manually."

## The Solution (4 components, ~10 minutes)

1. **Stage glibc 2.35** from Ubuntu 22.04's `libc6` .deb into `~/glibc-2.35/`.
2. **Build an `LD_PRELOAD` exec scrub** (`~/bin/kimi_exec_scrub.so`) that hooks
   every libc exec/posix_spawn entry point and strips `LD_LIBRARY_PATH` from
   the env passed to children. Required: `LD_LIBRARY_PATH` MUST be exported for
   kimi to load its bundled libpython, but PyInstaller leaves the value in
   `os.environ`, so every system binary kimi's Shell tool spawns inherits the
   poisoned path and the system ld-linux 2.17 dies loading glibc-2.35's
   `libc.so.6` — see "Child-Process LD_LIBRARY_PATH Leak" below.
3. **Write a wrapper script** that re-execs the bundled kimi via the new
   ld-linux 2.35 with `LD_LIBRARY_PATH`, `LD_PRELOAD`, and
   `KIMI_PRELOAD_NOSTRIP_PREFIXES` set.
4. **Point the extension at the wrapper** by setting `kimi.executablePath` in
   **`Machine/settings.json`** (NOT just `User/settings.json` — see Critical
   Gotchas).

The bundled binary files are untouched; the wrapper + scrub survive extension
updates.

---

## Prerequisites Check

Run on the **remote (old Linux) server**:

```bash
# Confirm system glibc is too old
ldd --version | head -1
# Expected: ldd (GNU libc) 2.17 or anything < 2.35

# Confirm the kimi extension is installed
ls -d ~/.vscode-server/extensions/moonshot-ai.kimi-code-*-linux-x64 2>&1
ls ~/.vscode-server/data/User/globalStorage/moonshot-ai.kimi-code/bin/kimi/ 2>&1

# Confirm the error matches: libpython3.14 needs glibc 2.35
objdump -T ~/.vscode-server/data/User/globalStorage/moonshot-ai.kimi-code/bin/kimi/_internal/libpython3.14.so.1.0 \
  | grep -oE 'GLIBC_[0-9]+\.[0-9]+' | sort -uV | tail -3
# Expected: ends in GLIBC_2.35 (or higher; adjust target glibc accordingly)
```

If the highest GLIBC required is something other than 2.35, adjust the `libc6` package version below to a distro whose glibc satisfies it (Ubuntu 24.04 = 2.39, Fedora 40 = 2.39).

---

## Step-by-Step Fix

### Step 1: Confirm outbound HTTP works and find the libc6 .deb

```bash
curl -sI -o /dev/null -w "%{http_code}\n" "http://archive.ubuntu.com/ubuntu/pool/main/g/glibc/" --max-time 10
# Need 200

curl -s --max-time 15 "http://archive.ubuntu.com/ubuntu/pool/main/g/glibc/" \
  | grep -oP 'libc6_2\.35[^"]*_amd64\.deb' | sort -u | tail -2
# Pick the highest patch-level (e.g. libc6_2.35-0ubuntu3.13_amd64.deb)
```

If `curl` fails because of a corporate proxy, set `HTTP_PROXY` / `HTTPS_PROXY` first (the user's existing VS Code `Machine/settings.json` is a good place to look for the proxy URL).

### Step 2: Download and extract libc6 (.deb is `ar` + `tar.zst`)

`tar` on CentOS 7 does NOT understand zstd; we need a `zstd` binary, which conda envs usually ship.

```bash
mkdir -p ~/glibc-2.35
cd ~/glibc-2.35
curl -sL -o libc6.deb "http://archive.ubuntu.com/ubuntu/pool/main/g/glibc/libc6_2.35-0ubuntu3.13_amd64.deb"
ar x libc6.deb               # produces control.tar.zst, data.tar.zst, debian-binary

# Find a zstd binary (any conda env that has libgcc-ng or similar usually has zstd)
ZSTD=$(find ~/.conda/envs -maxdepth 3 -name zstd -type f 2>/dev/null | head -1)
[ -z "$ZSTD" ] && ZSTD=$(which zstd 2>/dev/null)
[ -z "$ZSTD" ] && echo "ERROR: no zstd found — conda install -c conda-forge zstd"

$ZSTD -d data.tar.zst -o data.tar
tar -xf data.tar             # extracts ./lib/x86_64-linux-gnu/{ld-linux-x86-64.so.2,libc.so.6,libm.so.6,libpthread.so.0,...}

# Verify
./lib/x86_64-linux-gnu/ld-linux-x86-64.so.2 --version | head -1
# Expected: ld.so (Ubuntu GLIBC 2.35-...)
```

### Step 3: Verify the new ld-linux actually fixes the bundled kimi

```bash
NEW_GLIBC=~/glibc-2.35/lib/x86_64-linux-gnu
KIMI_DIR=~/.vscode-server/data/User/globalStorage/moonshot-ai.kimi-code/bin/kimi

# IMPORTANT: clear inherited LD_LIBRARY_PATH (might contain stale conda paths).
# IMPORTANT: use LD_LIBRARY_PATH, NOT --library-path (see Critical Gotchas).
env -i HOME=$HOME PATH=$PATH TERM=$TERM \
    LD_LIBRARY_PATH="$NEW_GLIBC:$KIMI_DIR/_internal" \
    $NEW_GLIBC/ld-linux-x86-64.so.2 \
    "$KIMI_DIR/kimi" --version
# Expected: "kimi, version 1.43.0" (or whatever the bundled version is)

# And the JSON probe the extension itself uses:
env -i HOME=$HOME PATH=$PATH TERM=$TERM \
    LD_LIBRARY_PATH="$NEW_GLIBC:$KIMI_DIR/_internal" \
    $NEW_GLIBC/ld-linux-x86-64.so.2 \
    "$KIMI_DIR/kimi" info --json
# Expected: {"kimi_cli_version": "...", "wire_protocol_version": "...", "python_version": "..."}
```

### Step 4: Build the `LD_PRELOAD` exec scrub

This .so is preloaded into kimi and hooks every libc exec/`posix_spawn` entry
point. When kimi spawns a child outside its install dir (e.g., `/bin/bash`),
the hook strips `LD_LIBRARY_PATH` from the env passed to the child so the
system ld-linux 2.17 doesn't see glibc-2.35 in its search path. See the
"Child-Process LD_LIBRARY_PATH Leak" section below for the full mechanism.

```bash
mkdir -p ~/bin
cat > ~/bin/kimi_exec_scrub.c << 'EOF'
// LD_PRELOAD'd into the bundled kimi-code CLI by kimi-glibc-wrap.sh.
// Hooks every libc exec/posix_spawn entry point and strips LD_LIBRARY_PATH
// from the envp passed to the child whenever the target is an ABSOLUTE path
// outside the kimi install dir / glibc-2.35 staging dir. PyInstaller's
// bootloader self-re-execs via execvpe with the new ld-linux as the path,
// which is why we exempt $NEW_GLIBC too; if we stripped from that re-exec,
// the second pass would die in /lib64/libpthread.so.0 (_dl_make_stack_executable,
// GLIBC_PRIVATE). Keep prefixes come from KIMI_PRELOAD_NOSTRIP_PREFIXES (':'-sep).
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <spawn.h>
#include <stdio.h>

#define MAX_KEEP_PREFIXES 8
static const char *keep_prefixes[MAX_KEEP_PREFIXES];
static size_t keep_lens[MAX_KEEP_PREFIXES];
static int keep_count = -1;

static void init_keep_prefixes(void) {
    if (keep_count >= 0) return;
    keep_count = 0;
    char *raw = getenv("KIMI_PRELOAD_NOSTRIP_PREFIXES");
    if (!raw) return;
    static char buf[4096];
    size_t rl = strlen(raw);
    if (rl >= sizeof(buf)) return;
    memcpy(buf, raw, rl + 1);
    char *p = buf;
    while (p && *p && keep_count < MAX_KEEP_PREFIXES) {
        char *colon = strchr(p, ':');
        if (colon) *colon = '\0';
        if (*p) {
            keep_prefixes[keep_count] = p;
            keep_lens[keep_count] = strlen(p);
            keep_count++;
        }
        p = colon ? colon + 1 : NULL;
    }
}

static int should_scrub(const char *path) {
    if (!path || path[0] != '/') return 0;
    init_keep_prefixes();
    for (int i = 0; i < keep_count; ++i) {
        size_t kl = keep_lens[i];
        if (strncmp(path, keep_prefixes[i], kl) == 0 &&
            (path[kl] == '/' || path[kl] == '\0')) return 0;
    }
    return 1;
}

static char **strip_ld_library_path(char *const envp[]) {
    if (!envp) return NULL;
    size_t n = 0; while (envp[n]) ++n;
    int touched = 0;
    for (size_t i = 0; i < n; ++i)
        if (strncmp(envp[i], "LD_LIBRARY_PATH=", 16) == 0) { touched = 1; break; }
    if (!touched) return NULL;
    char **out = malloc(sizeof(char*)*(n+1));
    if (!out) return NULL;
    size_t k = 0;
    for (size_t i = 0; i < n; ++i)
        if (strncmp(envp[i], "LD_LIBRARY_PATH=", 16) != 0) out[k++] = envp[i];
    out[k] = NULL;
    return out;
}

// Diagnostic so the user can confirm the scrub fired after a reload.
static void log_scrub(const char *fn, const char *path) {
    char *log = getenv("KIMI_PRELOAD_LOG");
    if (!log) return;
    FILE *f = fopen(log, "a");
    if (!f) return;
    fprintf(f, "[SCRUB] %s(%s)\n", fn, path ? path : "(null)");
    fclose(f);
}

typedef int (*fn_exec)(const char *, char *const[], char *const[]);
typedef int (*fn_spawn)(pid_t *, const char *,
                       const posix_spawn_file_actions_t *,
                       const posix_spawnattr_t *,
                       char *const[], char *const[]);

int execve(const char *path, char *const argv[], char *const envp[]) {
    static fn_exec real = NULL;
    if (!real) real = (fn_exec) dlsym(RTLD_NEXT, "execve");
    int s = should_scrub(path); if (s) log_scrub("execve", path);
    char **o = s ? strip_ld_library_path(envp) : NULL;
    int rc = real(path, argv, o ? o : envp);
    if (o) free(o);
    return rc;
}
int execvpe(const char *file, char *const argv[], char *const envp[]) {
    static fn_exec real = NULL;
    if (!real) real = (fn_exec) dlsym(RTLD_NEXT, "execvpe");
    int s = should_scrub(file); if (s) log_scrub("execvpe", file);
    char **o = s ? strip_ld_library_path(envp) : NULL;
    int rc = real(file, argv, o ? o : envp);
    if (o) free(o);
    return rc;
}
int execv(const char *path, char *const argv[]) { return execve(path, argv, environ); }
int execvp(const char *file, char *const argv[]) { return execvpe(file, argv, environ); }
int posix_spawn(pid_t *pid, const char *path,
                const posix_spawn_file_actions_t *fa,
                const posix_spawnattr_t *attr,
                char *const argv[], char *const envp[]) {
    static fn_spawn real = NULL;
    if (!real) real = (fn_spawn) dlsym(RTLD_NEXT, "posix_spawn");
    int s = should_scrub(path); if (s) log_scrub("posix_spawn", path);
    char **o = s ? strip_ld_library_path(envp) : NULL;
    int rc = real(pid, path, fa, attr, argv, o ? o : envp);
    if (o) free(o);
    return rc;
}
int posix_spawnp(pid_t *pid, const char *file,
                 const posix_spawn_file_actions_t *fa,
                 const posix_spawnattr_t *attr,
                 char *const argv[], char *const envp[]) {
    static fn_spawn real = NULL;
    if (!real) real = (fn_spawn) dlsym(RTLD_NEXT, "posix_spawnp");
    int s = should_scrub(file); if (s) log_scrub("posix_spawnp", file);
    char **o = s ? strip_ld_library_path(envp) : NULL;
    int rc = real(pid, file, fa, attr, argv, o ? o : envp);
    if (o) free(o);
    return rc;
}
EOF

# gcc 4.8.5 (CentOS 7) needs -std=gnu99 for in-loop declarations.
# -static is NOT available without glibc-static; -shared is fine.
# On a cluster whose login nodes ban compute (Param Pragya), run this gcc line
# from a compute allocation, not the login shell — writing the .c above is
# fine anywhere, compiling is not.
gcc -std=gnu99 -O2 -fPIC -shared -Wall -o ~/bin/kimi_exec_scrub.so \
    ~/bin/kimi_exec_scrub.c -ldl

# Sanity: 6 hooks defined, NEEDED libs only libc.so.6 + libdl.so.2
nm -D --defined-only ~/bin/kimi_exec_scrub.so | grep -E ' T (execve?|execvpe?|posix_spawnp?)$'
readelf -d ~/bin/kimi_exec_scrub.so | grep NEEDED
```

### Step 5: Install the wrapper script

```bash
cat > ~/bin/kimi-glibc-wrap.sh << 'EOF'
#!/bin/bash
# Wrapper: launch Moonshot kimi-code's bundled CLI with glibc 2.35.
# CentOS 7 ships glibc 2.17; kimi's libpython3.14 + libgcc_s need >= 2.35.
#
# LD_LIBRARY_PATH MUST be exported -- PyInstaller re-reads it for the
# libpython3.14 dlopen mid-process; --library-path alone is lost at that
# point (see Critical Gotchas #2). PyInstaller then leaves LD_LIBRARY_PATH
# in os.environ, so every /bin/bash kimi's Shell tool spawns inherits the
# path and dies with:
#   /bin/bash: relocation error: .../glibc-2.35/.../libc.so.6:
#   symbol _dl_audit_preinit, version GLIBC_PRIVATE not defined ...
# The kimi CLI hardcodes /bin/bash (does NOT honor $SHELL), so the child
# shell can't be redirected. Instead we LD_PRELOAD a tiny .so that hooks
# every libc exec/posix_spawn entry and strips LD_LIBRARY_PATH from the
# envp passed to children outside the install dir. See "Child-Process
# LD_LIBRARY_PATH Leak" below.
NEW_GLIBC="$HOME/glibc-2.35/lib/x86_64-linux-gnu"
KIMI_DIR="$HOME/.vscode-server/data/User/globalStorage/moonshot-ai.kimi-code/bin/kimi"
echo "[$(date '+%H:%M:%S')] kimi-glibc-wrap pid=$$ args=$*" >> "$HOME/.kimi-wrap.log"
exec env LD_LIBRARY_PATH="$NEW_GLIBC:$KIMI_DIR/_internal" \
    LD_PRELOAD="$HOME/bin/kimi_exec_scrub.so" \
    KIMI_PRELOAD_NOSTRIP_PREFIXES="$KIMI_DIR:$NEW_GLIBC" \
    KIMI_PRELOAD_LOG="$HOME/.kimi-wrap.log" \
    "$NEW_GLIBC/ld-linux-x86-64.so.2" \
    "$KIMI_DIR/kimi" "$@"
EOF
chmod +x ~/bin/kimi-glibc-wrap.sh

# Smoke test (must NOT crash on libpthread -- PyInstaller's self-re-exec is
# exempt because $NEW_GLIBC is in KIMI_PRELOAD_NOSTRIP_PREFIXES).
~/bin/kimi-glibc-wrap.sh --version
~/bin/kimi-glibc-wrap.sh info --json
```

### Step 6: Point the extension at the wrapper via `Machine/settings.json`

**This is where the typical mistake happens.** On VS Code Remote-SSH, settings cascade is:
```
Default < User (~/.vscode-server/data/User/settings.json)
       < Machine (~/.vscode-server/data/Machine/settings.json)   ← higher priority
       < Workspace < Folder
```

The Kimi Code extension is `extensionKind: ["workspace"]` (runs on the remote, reads remote-merged config). Putting `kimi.executablePath` only in `User/settings.json` does NOT work reliably — the Machine layer wins on a remote SSH host. **Always put it in `Machine/settings.json`.**

```bash
SETTINGS=~/.vscode-server/data/Machine/settings.json
mkdir -p "$(dirname $SETTINGS)"
[ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"

# Add/update kimi.executablePath while preserving other keys
python3 - << EOF
import json, pathlib
p = pathlib.Path("$SETTINGS")
data = json.loads(p.read_text() or "{}")
data["kimi.executablePath"] = "$HOME/bin/kimi-glibc-wrap.sh"
p.write_text(json.dumps(data, indent=4) + "\n")
print("Updated:", p)
print("Value:", data["kimi.executablePath"])
EOF
```

### Step 7: Reload VS Code

The user must run `Ctrl+Shift+P` → **"Developer: Reload Window"** so the extension re-reads config. After reload, opening the Kimi Code panel should bypass the bundled-binary direct spawn and call our wrapper.

To confirm the wrapper is being called, add a logging line to the wrapper temporarily:
```bash
echo "[$(date '+%H:%M:%S')] kimi-glibc-wrap pid=$$ args=$*" >> "$HOME/.kimi-wrap.log"
```
After triggering the panel, `cat ~/.kimi-wrap.log` should show one or more entries (the extension typically calls `info --json` first, then `kimi ...` for actual sessions).

---

## Critical Gotchas (Don't Skip)

1. **Machine settings > User settings on remote.** The kimi-code extension's `kimi.executablePath` is read from the merged remote config. Setting it only in `User/settings.json` *appears* to be silently ignored when there is non-trivial Machine-level config (proxy entries, env vars, etc.) — the user will see no change after reload. **Always edit `Machine/settings.json`**. If both files exist, both can hold the key, but Machine is authoritative.

2. **Use `LD_LIBRARY_PATH`, NOT `ld-linux --library-path`.** `--library-path` is only honored for the initial executable load. As soon as something `dlopen`s a library (which the PyInstaller bootloader does immediately for `libpython3.14.so.1.0`), the linker switches to `LD_LIBRARY_PATH` + `RUNPATH` + `ld.so.cache`. With only `--library-path`, the second resolution finds system `/lib64/libpthread.so.0` and you get a `_dl_make_stack_executable, version GLIBC_PRIVATE` symbol-lookup error.

3. **You MUST use the new ld-linux as the interpreter.** Setting only `LD_LIBRARY_PATH=~/glibc-2.35/...` without invoking the new ld-linux fails with `GLIBC_PRIVATE` errors. The system ld-linux 2.17 cannot drive a libc.so.6 from 2.35 — the libc ↔ ld-linux contract uses `GLIBC_PRIVATE` symbols that match versions tightly. Always `exec $NEW_GLIBC/ld-linux-x86-64.so.2 <real-binary>`.

4. **`exec env LD_LIBRARY_PATH=... ld-linux kimi`, not `LD_LIBRARY_PATH=... exec ld-linux kimi`.** The latter sets the variable in the parent shell only; the former overrides for the exec'd process (cleanly, ignoring any inherited stale LD_LIBRARY_PATH like `~/.conda/envs/vscode/lib`).

5. **Don't patchelf the bundled `kimi` executable — it corrupts the PyInstaller overlay.** Empirically verified: a copy of `kimi` with `patchelf --set-rpath` (or `--set-interpreter`) segfaults at startup. PyInstaller appends a CArchive (PYZ + TOC) after the ELF sections; patchelf adds a PT_LOAD by growing the file, which shifts/breaks the overlay the bootloader reads from the end. Plain shared libs in `_internal/*.so` are safe to patchelf (no overlay), but the wrapper + LD_PRELOAD approach already solves the problem without touching them.

6. **Don't put `~/glibc-2.35/...` in global `LD_LIBRARY_PATH`** (e.g., in `.bashrc`). System binaries that link against system ld-linux 2.17 will then load glibc 2.35's libc.so.6 — same `GLIBC_PRIVATE` mismatch in the other direction. Keep the new glibc reachable ONLY through the wrapper.

7. **The PYI error PID changes on every spawn.** `[PYI-12345:ERROR]` and `[PYI-67890:ERROR]` are the same failure on different invocations — don't chase the PID as if it were meaningful.

8. **If `objdump -T libpython3.14.so.1.0` shows GLIBC > 2.35**, the bundled CLI was rebuilt against a newer base; bump to Ubuntu 24.04's libc6 (glibc 2.39) and update `~/glibc-2.39/`.

9. **VS Code remote settings UI: pick the right scope.** If guiding the user through the GUI, tell them: open `Ctrl+,`, switch to the **"Remote [SSH: <host>]"** tab (NOT "User"), and add `kimi.executablePath` there. That tab writes to `Machine/settings.json`.

10. **`$SHELL` redirection does NOT work to redirect kimi's child shell.** Tempting because `_internal/kimi_cli/tools/shell/bash.md` opens with "Execute a `${SHELL}` command" — but that placeholder is only used in the tool description shown to the model. The Shell tool spawns `/bin/bash` directly (verified empirically: a `$SHELL` set to a sanitizing wrapper was never invoked; 0 lines in the `BASH_ENV`-sourced log). Use the `LD_PRELOAD` scrub.

11. **The `LD_PRELOAD` scrub MUST exempt the new ld-linux path, not just `$KIMI_DIR`.** PyInstaller's bootloader self-re-execs via `execvpe` with the full path to `$NEW_GLIBC/ld-linux-x86-64.so.2`. If you only exempt `$KIMI_DIR`, the re-exec's `LD_LIBRARY_PATH` gets stripped, the second pass loses glibc-2.35, and kimi dies at startup with `_dl_make_stack_executable, GLIBC_PRIVATE`. Pass both prefixes via `KIMI_PRELOAD_NOSTRIP_PREFIXES="$KIMI_DIR:$NEW_GLIBC"`.

12. **Only scrub ABSOLUTE paths in the preload — relative paths must pass through.** PyInstaller may exec with relative `argv[0]` for internal flows; you don't have enough information to know whether a relative path resolves into kimi's tree. `should_scrub("foo") -> 0` is the safe default. kimi's Shell tool uses absolute `/bin/bash`, so the scrub still fires where it needs to.

13. **Build the preload with `gcc -std=gnu99` on CentOS 7.** The default C89 mode rejects in-loop variable declarations. `-static` is unavailable without `glibc-static`, but `-shared` works fine. Don't add `-pthread` — it isn't needed and may interfere with symbol resolution inside the glibc-2.35 kimi process.

---

## How It Works (For Debugging)

```
User opens Kimi Code panel
    ↓
Extension calls workspace.getConfiguration("kimi").get("executablePath")
    ↓ reads merged remote config (User + Machine settings.json)
Extension gets our wrapper path → spawns wrapper via execFile(path, ["info","--json"])
    ↓
Wrapper bash script does:
  exec env LD_LIBRARY_PATH=$NEW_GLIBC:$KIMI_INTERNAL \
       LD_PRELOAD=$HOME/bin/kimi_exec_scrub.so \
       KIMI_PRELOAD_NOSTRIP_PREFIXES=$KIMI_DIR:$NEW_GLIBC \
       $NEW_GLIBC/ld-linux-x86-64.so.2 \
       $KIMI_DIR/kimi info --json
    ↓
New ld-linux 2.35 loads kimi + preloads kimi_exec_scrub.so
    ↓
PyInstaller bootloader self-re-execs via execvpe($NEW_GLIBC/ld-linux..., ...)
    ↓ should_scrub() sees $NEW_GLIBC prefix → pass-through, env preserved
    ↓
Second pass loads libpython3.14 (LD_LIBRARY_PATH resolves libm.so.6 → 2.35)
    ↓
Python starts; kimi runs. Shell tool spawns execve("/bin/bash", argv, env-with-LLP)
    ↓ should_scrub("/bin/bash") = 1 → strip LD_LIBRARY_PATH from envp
    ↓
Real execve called with clean envp → /bin/bash loads system glibc 2.17 → runs
```

### Child-Process LD_LIBRARY_PATH Leak

This is the issue the LD_PRELOAD scrub exists to solve. It's the most
counter-intuitive part of the fix — read this before changing any of the env
variables in the wrapper.

**LD_LIBRARY_PATH must be exported for kimi.** Once PyInstaller's bootloader
finishes its C bootstrap, it dlopens `libpython3.14.so.1.0` by absolute path.
The loader resolves libpython's NEEDED libs (`libm.so.6`, `libpthread.so.0`,
`libc.so.6`) by re-reading `LD_LIBRARY_PATH` from `os.environ` at dlopen
time — `--library-path` is no longer consulted. If `$NEW_GLIBC` isn't in
`LD_LIBRARY_PATH`, the dlopen finds `/lib64/libpthread.so.0` (system) and
crashes the process under the new ld-linux 2.35 with `_dl_make_stack_executable,
GLIBC_PRIVATE`. Confirmed via `LD_DEBUG=libs`: the second resolution literally
prints `(LD_LIBRARY_PATH)` next to its search path.

**PyInstaller leaves `LD_LIBRARY_PATH` in `os.environ`.** When kimi's Python
subprocess code spawns `/bin/bash` (via `subprocess.Popen` → libc `execve` or
`posix_spawn`), `os.environ` is inherited. The child `/bin/bash` is loaded by
the system ld-linux 2.17, which honors `LD_LIBRARY_PATH` ahead of the cache,
finds glibc-2.35's `libc.so.6`, and dies with:

```
/bin/bash: relocation error:
  /home/.../glibc-2.35/.../libc.so.6: symbol _dl_audit_preinit,
  version GLIBC_PRIVATE not defined in file ld-linux-x86-64.so.2
  with link time reference
```

`_dl_audit_preinit@GLIBC_PRIVATE` is a glibc-internal symbol added in 2.35,
absent from the 2.17 ld-linux that's driving the child process — the
`GLIBC_PRIVATE` contract is loader↔libc and version-tight.

**Why neither `$SHELL` nor a `bash` PATH-shim works:**

- `$SHELL`: `_internal/kimi_cli/tools/shell/bash.md` opens with "Execute a
  `${SHELL}` command" — a template substituted before sending the tool
  description to the model. The actual spawn site hardcodes `/bin/bash`.
  Empirically verified: a `$SHELL` redirected to a `BASH_ENV`-sourcing wrapper
  never logged a single source.
- PATH shim: the relocation error message prints `/bin/bash` (absolute path),
  consistent with kimi spawning via the absolute path; even if a relative
  spawn were used, `~/bin` typically lives at the end of PATH after `/usr/bin`.

**Why patchelf doesn't help either:**

- patchelf-ing the `kimi` bootloader corrupts its PyInstaller overlay
  (segfault — see Gotcha #5).
- patchelf-ing `libpython3.14.so.1.0`'s RUNPATH is safe but insufficient:
  the kimi BOOTLOADER also NEEDs `libpthread.so.0` etc., and the bootloader
  has no RUNPATH. Without `LD_LIBRARY_PATH` set in the env, the bootloader's
  own glibc resolves to `/lib64` and the whole process loads system glibc.

**The scrub solves it cleanly.** `LD_PRELOAD=$HOME/bin/kimi_exec_scrub.so` hooks
the libc exec entry points; on every `execve`/`execvpe`/`posix_spawn`/
`posix_spawnp` to an absolute path outside the keep-prefix list, the hook
strips `LD_LIBRARY_PATH` from the `envp` it forwards to the real call. The
preload itself is inherited by children (`LD_PRELOAD` propagates), and the
.so was built against glibc 2.17 so it loads cleanly inside system
`/bin/bash` too — grandchildren get the same scrubbing.

**Verifying the scrub is live.** The wrapper exports `KIMI_PRELOAD_LOG`, so
each scrubbed exec writes a line to `~/.kimi-wrap.log`. After a reload + a
Shell command from the panel, `tail ~/.kimi-wrap.log` should show entries
like `[SCRUB] execve(/bin/bash)`. No `[SCRUB]` lines = the scrub didn't fire
and either kimi changed its spawn mechanism or the preload didn't load.

---

## Common Failure Modes & Fixes

### "Wrapper log stays empty after reload" → setting not being read
Cause: edited only `User/settings.json` when `Machine/settings.json` exists with conflicting/proxy keys. Fix: add `kimi.executablePath` to `Machine/settings.json` (see Step 6). Verify with:
```bash
python3 -c 'import json; print(json.load(open("/home/$USER/.vscode-server/data/Machine/settings.json")).get("kimi.executablePath"))'
```

### "CLI error output: GLIBC_2.35 not found" still appears after wrapper is configured
Cause: the user clicked the Kimi panel before our `Machine/settings.json` change took effect, or the panel is showing cached state from a prior failed `checkCLI()`. Fix: force a fresh reload — `Ctrl+Shift+P` → "Developer: Reload Window" — and reopen the panel. If still failing, the `~/.kimi-wrap.log` debug line will confirm whether the wrapper was invoked.

### "symbol lookup error: undefined symbol: _dl_make_stack_executable, version GLIBC_PRIVATE"
Cause depends on WHEN it happens.
- At kimi startup (panel shows "CLI Not Found" or similar; `kimi --version` via the wrapper crashes): invoking the bundled kimi with `LD_LIBRARY_PATH` set to the new glibc but using the OLD ld-linux. Fix: invoke the NEW ld-linux explicitly (Step 3 / Step 5 wrapper). OR: the `LD_PRELOAD` scrub is stripping `LD_LIBRARY_PATH` from PyInstaller's self-re-exec because `KIMI_PRELOAD_NOSTRIP_PREFIXES` is missing `$NEW_GLIBC` — see Gotcha #11.
- When kimi spawns a child (panel command fails with `/bin/bash: relocation error: ...`): the child-process LD_LIBRARY_PATH leak. The scrub isn't loaded or its hook didn't fire. Check `~/.kimi-wrap.log` for `[SCRUB] execve(/bin/bash)` lines; absent = scrub isn't loaded. Verify `LD_PRELOAD` in `kimi-glibc-wrap.sh` points to the built `.so`, and `KIMI_PRELOAD_LOG` is set.

### "kimi --version works but panel Shell tool fails with `/bin/bash: relocation error`"
The scrub isn't hooking kimi's spawn path. Diagnose:
```bash
ls -la ~/bin/kimi_exec_scrub.so          # is it built?
readelf -d ~/bin/kimi_exec_scrub.so | grep NEEDED  # libc.so.6 + libdl.so.2
tail -20 ~/.kimi-wrap.log                # any [SCRUB] lines from a recent panel run?
```
If `~/bin/kimi_exec_scrub.so` is missing, rebuild via Step 4. If `[SCRUB]` lines are absent for a panel run that just failed, the kimi spawn path bypassed the libc exec hooks (rare — would imply a direct syscall). Widen the hook set or escalate.

### "Extension shows 'configured CLI path is invalid'" (not the bundled-CLI error)
Now we're on the right code path — extension found `kimi.executablePath` but our wrapper failed when run as `info --json`. Debug by running `~/bin/kimi-glibc-wrap.sh info --json` directly and checking stderr. Common causes:
- Wrapper not executable: `chmod +x ~/bin/kimi-glibc-wrap.sh`
- `$HOME` expansion failed because shebang found wrong shell — confirm `#!/bin/bash` works in this environment.
- The bundled kimi was wiped (extension reset). Reinstall the extension or re-extract.

### "Wrapper works manually but VS Code shows different stderr"
The extension might pass extra env vars from `kimi.environmentVariables` (e.g., proxy settings). If your wrapper is wiping env with `env -i`, you'll lose them. The recommended wrapper (Step 5) uses `env LD_LIBRARY_PATH=...` which preserves the rest of the env — keep it that way.

### Extension updates and the bundled binary path changes
The bundled CLI lives under `globalStorage/moonshot-ai.kimi-code/bin/kimi/` regardless of extension version (the path is tied to `globalStorage`, not to the extension version dir). The wrapper keeps working across extension updates. If the directory structure changes in a future kimi-code release, update `KIMI_DIR` in the wrapper.

---

## Cleanup / Uninstall

```bash
# Remove the kimi.executablePath line(s)
python3 - << 'EOF'
import json, pathlib
for p in (pathlib.Path.home()/".vscode-server/data/Machine/settings.json",
          pathlib.Path.home()/".vscode-server/data/User/settings.json"):
    if not p.exists(): continue
    data = json.loads(p.read_text() or "{}")
    if "kimi.executablePath" in data:
        del data["kimi.executablePath"]
        p.write_text(json.dumps(data, indent=4) + "\n")
        print("Cleaned:", p)
EOF

# Remove wrapper + scrub + staged glibc
rm -f ~/bin/kimi-glibc-wrap.sh
rm -f ~/bin/kimi_exec_scrub.so ~/bin/kimi_exec_scrub.c
rm -rf ~/glibc-2.35
rm -f ~/.kimi-wrap.log

# Reload VS Code window; the extension falls back to the bundled CLI
# (which will fail again on glibc 2.17 — that's expected, the user signed up for it)
```

---

## When NOT to Use This Skill

- The user's system glibc is already ≥ the version the bundled libpython needs (`objdump -T .../libpython3.14.so.1.0 | grep GLIBC` ≤ system `ldd --version`). The problem must be something else.
- The user is on Windows or macOS — this skill is Linux-only.
- The kimi-code extension has changed its config key away from `kimi.executablePath`. Verify with:
  ```bash
  grep -oE 'kimi\.[a-zA-Z]+' ~/.vscode-server/extensions/moonshot-ai.kimi-code-*/package.json | sort -u
  ```

---

## References

- VS Code Remote-SSH settings precedence: https://code.visualstudio.com/docs/remote/ssh#_settings-and-extensions
- PyInstaller frozen-app library loading: https://pyinstaller.org/en/stable/runtime-information.html
- Companion skill for VS Code Server glibc issue: `vscode-remote-ssh-old-linux`
- Companion skill for npm-installed CLIs on old glibc: `nodejs-glibc-old-linux`
