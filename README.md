# fmctl — Universal File Manager CLI for macOS

A standalone, zero-dependency macOS CLI (written in Swift) that extracts active directory, selection, open windows, and full context from macOS file managers. Designed as a shared foundation for **Alfred 6**, **Hammerspoon**, shell scripts, and AI agents.

## Supported File Managers

| App | `--app` value | Bundle ID | Verification Status |
|---|---|---|---|
| **Finder** | `finder` | `com.apple.finder` | Tested (no-window & `CreateDesktop=0` verified; active window/selection pending live GUI test) |
| **QSpace Pro** | `qspace-pro` | `com.jinghaoshe.qspace.pro` | Tested live (`cwd`, `selection`, `windows`, `context`, `--json`, `--null`) |
| **QSpace** (standard) | `qspace` | `com.jinghaoshe.qspace` | Implemented (shared adapter), **untested** (not installed on test machine) |

> `fmctl` checks running applications via `NSWorkspace` before sending Apple Events and **never launches** an app that is not running.

## Installation

### One-line install (prebuilt universal macOS binary)

```sh
curl -fsSL https://raw.githubusercontent.com/cage1016/fmctl/master/scripts/install.sh | sh
```

Installs the universal (`arm64` + `x86_64`) binary to `~/.local/bin/fmctl` and verifies its SHA-256 checksum.

Optional environment overrides:
- `FMCTL_VERSION=v0.1.0` — install a specific release tag (default: `latest`)
- `FMCTL_INSTALL_DIR=/usr/local/bin` — change installation directory (default: `~/.local/bin`)

### Build from source

```bash
make install
```

This builds the release binary and installs it to `~/.local/bin/fmctl`.

```bash
"$HOME/.local/bin/fmctl" --version
```

### Releasing (Maintainers)

Tagging and pushing a version tag triggers `.github/workflows/release.yml`, which runs tests, builds a universal macOS binary, generates `checksums.txt`, and publishes a GitHub Release:

```bash
git tag v0.1.0
git push origin v0.1.0
```

> **Optional Homebrew Tap**: If you create `cage1016/homebrew-tap` and add a Personal Access Token as repository secret `HOMEBREW_TAP_TOKEN`, the release workflow will automatically update `Formula/fmctl.rb` so users can install via `brew install cage1016/tap/fmctl`.

## Commands (P0)

| Command | Description |
|---|---|
| `fmctl detect` | Detect target file manager (`finder` / `qspace` / `qspace-pro`) |
| `fmctl cwd` | Active window/pane directory path |
| `fmctl selection` | Selected file/folder paths (**no implicit fallback to `cwd`**) |
| `fmctl windows` | Directory paths of open windows (for QSpace, each window's **activated pane**) |
| `fmctl context` | Full file manager context as JSON |

### Options

- `--app <auto|all|finder|qspace|qspace-pro>` — Target file manager (default: `auto`). When `auto` is used and the frontmost app is not a supported file manager, `fmctl` exits with code `3` instead of guessing. `all` is valid for `windows` and lists windows across all currently running file managers (frontmost first).
- `--all`, `-a` — (`windows` only) Shorthand for `--app all`.
- `--frontmost-bundle-id <bundle_id>` — Override frontmost app bundle ID (also reads `FMCTL_FRONTMOST_BUNDLE_ID`). Useful when invoked from launchers in Compatibility Mode or Hammerspoon.
- `--json`, `-j` — Output structured JSON.
- `--null`, `-0` — Output NUL-delimited (`\0`) paths (safe for filenames containing newlines).
- `--fallback-cwd` — (`selection` only) Explicit opt-in fallback to `cwd` when nothing is selected.
- `--timeout <ms>` — Apple Event timeout in milliseconds (default: `3000`).

### Exit Codes

| Code | Meaning |
|---|---|
| `0` | Success |
| `2` | Empty result (no selection / no open window / no active desktop) |
| `3` | Frontmost app is unsupported or not a file manager |
| `4` | Target file manager is not running |
| `5` | Automation / TCC permission denied (`-1743`) |
| `6` | Execution failure or Apple Event timeout (`-1712`) |
| `64` | Invalid CLI arguments |

## JSON Schema (`fmctl context`)

```json
{
  "app": "qspace-pro",
  "bundle_id": "com.jinghaoshe.qspace.pro",
  "cwd": "/Users/user/Downloads",
  "selection": [
    "/Users/user/Downloads/example.pdf"
  ],
  "source": "window",
  "windows": [
    "/Users/user/Downloads",
    "/Users/user/Pictures/Screenshots"
  ]
}
```

When no window or desktop is active (e.g., Finder with `CreateDesktop=0` and 0 open windows), `"cwd"` is `null` and `"source"` is `"none"`.

## Alfred 6 Integration Examples

Always call `fmctl` by absolute path inside Alfred Run Script actions, because Alfred's GUI environment does not inherit interactive shell `PATH`.

| Alfred Automation Task | `fmctl` Equivalent |
|---|---|
| Path to Front Finder Window | `"$HOME/.local/bin/fmctl" cwd` |
| Selection in Finder | `"$HOME/.local/bin/fmctl" selection` |
| Paths to Finder Windows | `"$HOME/.local/bin/fmctl" windows` |

### Single Path (e.g. `cwd` → Open in Terminal / Copy Path)

```zsh
"$HOME/.local/bin/fmctl" cwd
```

### Passing Multiple Selected Files to Downstream Alfred Actions

Alfred's **Run Script** passes stdout as a single string (`{query}`), not a native multi-file array. To pass multiple paths safely into downstream Alfred objects (e.g. **Open File**, **File Action**, or **Split Arg to Vars**):

1. **Tab-delimited** (works with Alfred's **Split Arg** utility set to Tab, or JSON `alfredworkflow.arg` array):
   ```zsh
   python3 -c '
   import json, subprocess, sys
   p = subprocess.run([sys.argv[1], "selection", "--json"], capture_output=True, text=True)
   if p.returncode != 0:
       sys.exit(p.returncode)
   paths = json.loads(p.stdout)["selection"]
   print(json.dumps({"alfredworkflow": {"arg": paths}}))
   ' "$HOME/.local/bin/fmctl"
   ```
   Returning `{"alfredworkflow": {"arg": ["/path/a", "/path/b"]}}` passes a **native multi-argument array** directly to downstream Alfred actions (such as Open File, Reveal in Finder, Universal Actions) without newline splitting issues.

2. **List all open windows across Finder & QSpace Pro (Alfred Script Filter)**:
   ```zsh
   python3 -c '
   import json, subprocess, sys
   p = subprocess.run([sys.argv[1], "windows", "--all", "--json"], capture_output=True, text=True)
   if p.returncode != 0:
       print(json.dumps({"items": [{"title": "No open file manager windows", "valid": False}]}))
       sys.exit(0)
   data = json.loads(p.stdout)
   # Omit "uid" so Alfred preserves fmctl front-to-back window order instead of re-sorting by Knowledge.
   items = [
       {
           "title": f"{w[\"app_name\"]} - {w[\"name\"]}",
           "subtitle": w["path"],
           "arg": w["path"],
           "type": "file",
       }
       for w in data.get("items", [])
   ]
   print(json.dumps({"items": items}))
   ' "$HOME/.local/bin/fmctl"
   ```

3. **From `source2target` or custom scripts** (prefer QSpace Pro if frontmost, or explicit `--app`):
   ```zsh
   "$HOME/.local/bin/fmctl" cwd --app qspace-pro
   ```

> **Note on Alfred Focusing Mode**: In Alfred's default **Standard Mode**, Alfred does not steal `frontmostApplication`, so `fmctl cwd` / `fmctl selection` detects Finder or QSpace Pro automatically. In **Compatibility Mode**, pass `--frontmost-bundle-id` from your trigger or specify `--app`.

## Development & Testing

```bash
make test
make build
make release
```

## References & Attribution

Design and AppleScript edge-case handling were informed by:
- [INCHMAN1900/universal-selection](https://github.com/INCHMAN1900/universal-selection) (MIT License) — multi-file-manager adapter architecture and bundle IDs.
- [raycast/extensions — copy-path](https://github.com/raycast/extensions/tree/ba5b0fbf1cb775165a1ef3e98c4945f86ae0b318/extensions/copy-path) (MIT License) — QSpace unified `selection` vs legacy `selected items` / `qs desktops` handling.
