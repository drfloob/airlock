# airlock

**Quickly spawn [Antigravity CLI (`agy`)](https://antigravity.google) remote sessions in sandboxed containers.**

`airlock` wraps `agy` in a disposable Docker or Podman container that can write to **one project folder** and nothing else on your machine—so you can spin up Remote Control sessions from your terminal, browser, or phone without exposing your home directory or credentials.

<!-- TODO: Replace with a short asciinema / GIF showing:
     1) airlock scanning & masking a .env file
     2) launching a detached Remote Control session (-d) and opening the link -->

## Quickstart

### Install

**Option 1 — Single-file release (no repo checkout needed):**

```bash
curl -fsSL https://github.com/drfloob/airlock/releases/latest/download/airlock \
  -o ~/.local/bin/airlock
chmod +x ~/.local/bin/airlock
```

**Option 2 — Clone and symlink:**

```bash
git clone https://github.com/drfloob/airlock.git
ln -s "$PWD/airlock/airlock" ~/.local/bin/airlock
```

### First-Time Sign In

The first run builds the local `airlock` container image automatically using Google's official installer (with SHA-512 verification):

```bash
airlock login
```

(If you launch a detached session with `-d` before signing in, `airlock` will also run `airlock login` for you automatically.)

### Launch a Session

Start a Remote Control session for the current folder (safe mode: asks before running commands):

```bash
airlock
```

Start in turbo mode (`--dangerously-skip-permissions`) inside the sandbox:

```bash
airlock --turbo ~/projects/my-app
```

Run in the background and print the Remote Control web link:

```bash
airlock -d --turbo ~/projects/my-app
```

Expose a dev server port on localhost only:

```bash
airlock -p 8000 ~/projects/my-app
```

Also expose another folder read-only, and hide a specific file:

```bash
airlock -r ~/docs -m .env.local ~/projects/my-app
```

Pass extra arguments directly to `agy`:

```bash
airlock . -- --continue
```

### Manage Detached Sessions

```bash
airlock ps                  # list running airlock containers
airlock attach [container]  # re-attach (auto-selects if only one is running)
airlock stop [container]    # stop a container (or: airlock stop --all)
```

### Updating `agy`

Inside the container, `/usr/local/bin/agy` is owned by root so the agent cannot overwrite it. To pull the newest `agy` release:

```bash
airlock --build
```

---

## Configuration

Every setting can be passed via CLI flag, environment variable, or `~/.config/airlock/config` (`KEY=VALUE`, no shell execution; environment variables override the config file):

| Variable | CLI Flag | Description |
| --- | --- | --- |
| `DOCKER` | — | Container command (auto-detects `docker` or `podman`) |
| `AIRLOCK_STATE` | — | Login, settings, and history dir (default: `~/.local/share/airlock`) |
| `AIRLOCK_IMAGE` | `--image NAME` | Container image to run (default: `airlock`) |
| `AIRLOCK_TURBO` | `--turbo` / `--ask` | Set to `1` to enable `--dangerously-skip-permissions` by default |
| `AIRLOCK_LOCAL` | `--local` | Set to `1` to disable Remote Control by default |
| `AIRLOCK_NETWORK` | `--network NET` | Container network (e.g., a custom egress-filtered network) |
| `AIRLOCK_DOCKER_ARGS` | — | Extra flags for `docker`/`podman run` (e.g. `"--memory 4g --cpus 2"`) |

### Custom Toolchains

The default [Dockerfile](Dockerfile) includes Node 22, Python 3, `build-essential`, `ripgrep`, `fd`, and `jq`. To add Go, Rust, Playwright, etc. without forking:

```dockerfile
FROM airlock
USER root
RUN apt-get update && apt-get install -y golang-go && rm -rf /var/lib/apt/lists/*
USER node
```

Build it (`docker build -t my-agy-go .`) and run `airlock --image my-agy-go` (or set `AIRLOCK_IMAGE=my-agy-go`).

---

## Platform Support

- **Linux (Docker & rootless Podman):** Supported natively. When Podman is detected, `airlock` automatically uses `--userns=keep-id` and `--security-opt label=disable`.
- **macOS (Docker Desktop, OrbStack, Colima, Podman):** Compatible with stock macOS Bash 3.2 and BSD utilities (no GNU `coreutils` required).
- **Windows (WSL2 with Ubuntu):** Works inside WSL2 with Docker Desktop's WSL2 backend or native Docker/Podman in WSL2. Keep your project and `AIRLOCK_STATE` on the Linux filesystem (`~/...`) rather than `/mnt/c/...` for fast I/O and proper POSIX permissions.

---

## Best-Effort Sandbox & Limitations

> **Disclaimer:** `airlock` is a **best-effort container sandbox**, not a hardened security boundary or a replacement for a VM. Always commit your work in `git` before running an agent with `--turbo` so you can inspect diffs and roll back easily.

### What `airlock` tries to protect against

- **Filesystem blast radius:** Only your target folder is mounted writable at `/workspace` (plus `$AIRLOCK_STATE` at `/config`). Everything else on your host is invisible.
- **Inherited host secrets:** Host environment variables (such as `GITHUB_TOKEN`, `AWS_*`, etc.) and SSH agent sockets are **not** forwarded into the container.
- **Accidental mounting of sensitive folders:** Refuses system directories, `/`, `$HOME`, and paths in [lists/high-risk-home.txt](lists/high-risk-home.txt) (unless `--really-allow-access-to-secure-files` is passed). Prompts before entering [lists/mixed-home.txt](lists/mixed-home.txt).
- **Project secrets:** Recursively scans mounted folders for [lists/sensitive-dirs.txt](lists/sensitive-dirs.txt) and [lists/sensitive-files.txt](lists/sensitive-files.txt) (`.env`, private keys, cloud credentials, etc.) and offers to mask them with empty read-only overlays (`tmpfs` / `/dev/null`).
- **Host `.git` hook persistence:** Mounts `.git/hooks` and `.git/config` read-only so code written inside the container cannot plant hooks that execute on your next host `git` command.
- **Container hardening:** Drops all Linux capabilities (`--cap-drop ALL`), sets `no-new-privileges`, caps PIDs (`--pids-limit 2048`), and binds `-p` ports to `127.0.0.1` only.

### What `airlock` does **not** protect against

- **Outbound network exfiltration:** The container has normal internet access so `agy` can reach Google's APIs. A prompt-injected agent could still send unmasked files from `/workspace` over the network. (Power users can attach a restricted egress proxy network via `--network`.)
- **Malicious edits inside `/workspace`:** Any project file you later execute on your host (`Makefile`, `package.json` scripts, `.envrc`, `.vscode/tasks.json`, git submodule configs) can be modified by the agent. Review diffs before running host commands.
- **Git worktrees & submodules:** When `.git` is a file (worktree/submodule) rather than a directory, `.git/hooks` and `.git/config` are not separately mounted read-only.
- **Shared kernel:** Containers share the host OS kernel. If you need stronger isolation against hostile code, use a VM or microVM.
- **Deeply nested or custom secret names:** The sensitive-file scan checks up to depth 5 against known filename patterns in [lists/sensitive-files.txt](lists/sensitive-files.txt).

---

## Development

```bash
# Build a single-file standalone script in dist/airlock
scripts/build-standalone.sh

# Run tests (requires bats)
bats tests/airlock.bats
```

### Cutting a Release

Update `VERSION` in [airlock](airlock), commit, and push a matching `v*` tag—GitHub Actions ([.github/workflows/release.yml](.github/workflows/release.yml)) will run tests, build the standalone `airlock` binary + `airlock.sha256`, and publish the GitHub Release automatically:

```bash
git tag v0.2.0
git push origin v0.2.0
```

## License

[MIT](LICENSE) © 2026 Adam Heller
