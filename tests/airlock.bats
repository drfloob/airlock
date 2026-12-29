#!/usr/bin/env bats

setup() {
  TEST_TMP=$(mktemp -d)
  export HOME="$TEST_TMP/home"
  mkdir -p "$HOME"
  export AIRLOCK_STATE="$HOME/.local/share/airlock"
  export XDG_CONFIG_HOME="$HOME/.config"

  # Source airlock functions without invoking main.
  # shellcheck disable=SC1091
  source "$BATS_TEST_DIRNAME/../airlock"
  here=$(resolve_existing "$BATS_TEST_DIRNAME/..")
  state="$AIRLOCK_STATE"
  allow_sensitive=0
  allow_secure=0
  mask_paths=()
}

teardown() {
  rm -rf "$TEST_TMP"
}

@test "resolve_existing resolves files, dirs, and symlinks" {
  mkdir -p "$TEST_TMP/real/sub"
  touch "$TEST_TMP/real/sub/file.txt"
  ln -s "$TEST_TMP/real/sub" "$TEST_TMP/link_dir"
  ln -s "$TEST_TMP/real/sub/file.txt" "$TEST_TMP/link_file"

  real_dir=$(resolve_existing "$TEST_TMP/real/sub")
  [ "$(resolve_existing "$TEST_TMP/link_dir")" = "$real_dir" ]
  [ "$(resolve_existing "$TEST_TMP/link_file")" = "$real_dir/file.txt" ]
}

@test "resolve_existing fails on nonexistent path" {
  run resolve_existing "$TEST_TMP/does-not-exist"
  [ "$status" -ne 0 ]
}

@test "resolve_missing resolves existing prefix and keeps missing suffix" {
  real_tmp=$(resolve_existing "$TEST_TMP")
  [ "$(resolve_missing "$TEST_TMP/a/b/c")" = "$real_tmp/a/b/c" ]
}

@test "check_folder rejects root, HOME, and system folders" {
  run check_folder /
  [ "$status" -ne 0 ]

  run check_folder "$HOME"
  [ "$status" -ne 0 ]

  run check_folder /etc
  [ "$status" -ne 0 ]
}

@test "check_folder rejects high-risk home directories (.ssh, .aws, state)" {
  mkdir -p "$HOME/.ssh" "$HOME/.aws" "$AIRLOCK_STATE"

  run check_folder "$HOME/.ssh"
  [ "$status" -ne 0 ]

  run check_folder "$HOME/.aws"
  [ "$status" -ne 0 ]

  run check_folder "$AIRLOCK_STATE"
  [ "$status" -ne 0 ]
}

@test "check_folder allows high-risk dir with --really-allow-access-to-secure-files" {
  mkdir -p "$HOME/.aws"
  allow_secure=1
  run check_folder "$HOME/.aws"
  [ "$status" -eq 0 ]
}

@test "check_folder rejects mixed-risk dir non-interactively unless allow_sensitive=1" {
  mkdir -p "$HOME/.config/mytool"
  run bash -c "source '$BATS_TEST_DIRNAME/../airlock'; here='$here'; state='$state'; allow_sensitive=0; allow_secure=0; mask_paths=(); check_folder '$HOME/.config/mytool' </dev/null"
  [ "$status" -ne 0 ]

  allow_sensitive=1
  run check_folder "$HOME/.config/mytool"
  [ "$status" -eq 0 ]
}

@test "scan_sensitive finds secrets, ignores examples and public keys, respects masks" {
  proj="$HOME/proj"
  mkdir -p "$proj/node_modules" "$proj/.aws" "$proj/sub"
  touch "$proj/.env" "$proj/.env.local" "$proj/.env.example"
  touch "$proj/id_ed25519" "$proj/id_ed25519.pub" "$proj/id_utils.py"
  touch "$proj/kubeconfig" "$proj/my-kubeconfig.yaml"
  touch "$proj/sub/cert.pem" "$proj/node_modules/.env"

  run scan_sensitive "$proj"
  [ "$status" -eq 0 ]

  [[ "$output" == *"$proj/.env"* ]]
  [[ "$output" == *"$proj/.env.local"* ]]
  [[ "$output" == *"$proj/id_ed25519"* ]]
  [[ "$output" == *"$proj/kubeconfig"* ]]
  [[ "$output" == *"$proj/my-kubeconfig.yaml"* ]]
  [[ "$output" == *"$proj/sub/cert.pem"* ]]
  [[ "$output" == *"$proj/.aws"* ]]

  [[ "$output" != *".env.example"* ]]
  [[ "$output" != *"id_ed25519.pub"* ]]
  [[ "$output" != *"id_utils.py"* ]]
  [[ "$output" != *"node_modules"* ]]

  # Masking .env hides it from scan_sensitive
  mask_paths=("$(resolve_existing "$proj/.env")")
  run scan_sensitive "$proj"
  [ "$status" -eq 0 ]
  [[ "$output" != *"$proj/.env"$'\n'* ]]
}

@test "load_config reads config file and preserves env precedence" {
  mkdir -p "$XDG_CONFIG_HOME/airlock"
  cat >"$XDG_CONFIG_HOME/airlock/config" <<'EOF'
# comment
AIRLOCK_TURBO=1
AIRLOCK_IMAGE="custom-img"
EOF

  unset AIRLOCK_TURBO AIRLOCK_IMAGE
  load_config
  [ "$AIRLOCK_TURBO" = "1" ]
  [ "$AIRLOCK_IMAGE" = "custom-img" ]

  # Env var overrides config
  AIRLOCK_TURBO=0
  unset AIRLOCK_IMAGE
  load_config
  [ "$AIRLOCK_TURBO" = "0" ]
  [ "$AIRLOCK_IMAGE" = "custom-img" ]
}

@test "CLI --version and --help work without docker" {
  run "$BATS_TEST_DIRNAME/../airlock" --version
  [ "$status" -eq 0 ]
  [[ "$output" == airlock\ * ]]

  run "$BATS_TEST_DIRNAME/../airlock" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"--turbo"* ]]
}

@test "airlock login mounts only state and passes --no-browser by default" {
  log_calls="$TEST_TMP/docker-calls.log"
  mock_docker="$TEST_TMP/mock-docker"
  cat >"$mock_docker" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$log_calls"
case "\$1" in
  --version) echo "Docker version 27.0.0"; exit 0 ;;
  image) exit 0 ;;
  run) exit 0 ;;
esac
EOF
  chmod +x "$mock_docker"

  run env DOCKER="$mock_docker" "$BATS_TEST_DIRNAME/../airlock" login
  [ "$status" -eq 0 ]
  grep -q -- "dst=/config" "$log_calls"
  ! grep -q -- "/workspace" "$log_calls"
  grep -q -- "login --no-browser" "$log_calls"

  : >"$log_calls"
  run env DOCKER="$mock_docker" "$BATS_TEST_DIRNAME/../airlock" login --status
  [ "$status" -eq 0 ]
  grep -q -- "login --status" "$log_calls"
  ! grep -q -- "--no-browser" "$log_calls"
}

@test "check_login fails with airlock login hint non-interactively when not signed in" {
  mock_docker="$TEST_TMP/mock-docker"
  cat >"$mock_docker" <<'EOF'
#!/usr/bin/env bash
echo "Error: not signed in; run 'agy login' to sign in" >&2
exit 1
EOF
  chmod +x "$mock_docker"

  docker=("$mock_docker")
  is_podman=0
  network=""
  image="airlock"

  run bash -c "source '$BATS_TEST_DIRNAME/../airlock'; docker=('$mock_docker'); is_podman=0; network=''; image='airlock'; state='$state'; check_login </dev/null"
  [ "$status" -ne 0 ]
  [[ "$output" == *"not signed in"* ]]
  [[ "$output" == *"airlock login"* ]]
}

@test "check_login succeeds when agy login --status returns 0" {
  mock_docker="$TEST_TMP/mock-docker"
  cat >"$mock_docker" <<'EOF'
#!/usr/bin/env bash
echo "Signed in as user@example.com (Google OAuth)."
exit 0
EOF
  chmod +x "$mock_docker"

  docker=("$mock_docker")
  is_podman=0
  network=""
  image="airlock"

  run check_login
  [ "$status" -eq 0 ]
}

@test "check_login ignores unsupported --status flag and surfaces runtime errors" {
  mock_docker="$TEST_TMP/mock-docker"
  cat >"$mock_docker" <<'EOF'
#!/usr/bin/env bash
echo "flag provided but not defined: -status" >&2
exit 2
EOF
  chmod +x "$mock_docker"

  docker=("$mock_docker")
  is_podman=0
  network=""
  image="airlock"

  run check_login
  [ "$status" -eq 0 ]

  cat >"$mock_docker" <<'EOF'
#!/usr/bin/env bash
echo "docker: Cannot connect to the Docker daemon" >&2
exit 125
EOF
  chmod +x "$mock_docker"

  run check_login
  [ "$status" -ne 0 ]
  [[ "$output" == *"Cannot connect to the Docker daemon"* ]]
  [[ "$output" != *"not signed in"* ]]
}

@test "detached mode aborts non-interactively when not signed in" {
  proj="$HOME/proj"
  mkdir -p "$proj"
  log_calls="$TEST_TMP/docker-calls.log"
  mock_docker="$TEST_TMP/mock-docker"
  cat >"$mock_docker" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$log_calls"
case "\$1" in
  --version) echo "Docker version 27.0.0"; exit 0 ;;
  image) exit 0 ;;
  run)
    if [[ " \$* " == *" login --status"* ]]; then
      echo "Error: not signed in; run 'agy login' to sign in" >&2
      exit 1
    fi
    exit 0
    ;;
esac
EOF
  chmod +x "$mock_docker"

  run bash -c "DOCKER='$mock_docker' '$BATS_TEST_DIRNAME/../airlock' --turbo -d '$proj' </dev/null"
  [ "$status" -ne 0 ]
  [[ "$output" == *"not signed in"* ]]
  [[ "$output" == *"airlock login"* ]]
  ! grep -q -- "--detach" "$log_calls"
}

@test "detached mode automatically runs login on a TTY then starts container" {
  proj="$HOME/proj"
  mkdir -p "$proj"
  log_calls="$TEST_TMP/docker-calls.log"
  mock_docker="$TEST_TMP/mock-docker"
  cat >"$mock_docker" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$log_calls"
case "\$1" in
  --version) echo "Docker version 27.0.0"; exit 0 ;;
  image) exit 0 ;;
  ps) echo "container-id"; exit 0 ;;
  run)
    if [[ " \$* " == *" login --status"* ]]; then
      echo "Error: not signed in; run 'agy login' to sign in" >&2
      exit 1
    elif [[ " \$* " == *" login --no-browser"* ]]; then
      echo "Signed in!"
      exit 0
    elif [[ " \$* " == *" --detach "* ]]; then
      mkdir -p "$AIRLOCK_STATE/.gemini/antigravity-cli/log"
      proj_id=""
      prev=""
      for a in "\$@"; do
        [[ \$prev == "--project" ]] && proj_id=\$a
        prev=\$a
      done
      printf 'project=%s\n[remote-control-11111111-2222-3333-4444-555555555555-v2] Connection status: Connected\n' "\$proj_id" \
        >"$AIRLOCK_STATE/.gemini/antigravity-cli/log/cli-new.log"
      exit 0
    fi
    exit 0
    ;;
esac
EOF
  chmod +x "$mock_docker"

  run python3 - "$mock_docker" "$BATS_TEST_DIRNAME/../airlock" "$proj" <<'PY'
import os, pty, select, subprocess, sys
mock_docker, airlock, proj = sys.argv[1:4]
env = dict(os.environ, DOCKER=mock_docker)
master, slave = pty.openpty()
p = subprocess.Popen([airlock, "--turbo", "-d", proj], stdin=slave, stdout=slave, stderr=slave, env=env, close_fds=True)
os.close(slave)
out = bytearray()
while True:
    r, _, _ = select.select([master], [], [], 0.2)
    if r:
        try:
            chunk = os.read(master, 4096)
            if not chunk: break
            out.extend(chunk)
        except OSError:
            break
    if p.poll() is not None:
        while True:
            r, _, _ = select.select([master], [], [], 0.1)
            if not r: break
            try:
                chunk = os.read(master, 4096)
                if not chunk: break
                out.extend(chunk)
            except OSError:
                break
        break
os.close(master)
sys.stdout.write(out.decode("utf-8", "replace"))
sys.exit(p.wait())
PY
  [ "$status" -eq 0 ]
  [[ "$output" == *"launching login"* ]]
  [[ "$output" == *"https://antigravity.google.com/r/11111111-2222-3333-4444-555555555555-v2"* ]]
  grep -q -- "login --no-browser" "$log_calls"
  grep -q -- "--detach" "$log_calls"
}

@test "detached mode aborts if interactive auto-login is cancelled" {
  proj="$HOME/proj"
  mkdir -p "$proj"
  log_calls="$TEST_TMP/docker-calls.log"
  mock_docker="$TEST_TMP/mock-docker"
  cat >"$mock_docker" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$log_calls"
case "\$1" in
  --version) echo "Docker version 27.0.0"; exit 0 ;;
  image) exit 0 ;;
  run)
    if [[ " \$* " == *" login --status"* ]]; then
      echo "Error: not signed in; run 'agy login' to sign in" >&2
      exit 1
    elif [[ " \$* " == *" login --no-browser"* ]]; then
      echo "Error: login cancelled: no authorization code was entered" >&2
      exit 1
    fi
    exit 0
    ;;
esac
EOF
  chmod +x "$mock_docker"

  run python3 - "$mock_docker" "$BATS_TEST_DIRNAME/../airlock" "$proj" <<'PY'
import os, pty, select, subprocess, sys
mock_docker, airlock, proj = sys.argv[1:4]
env = dict(os.environ, DOCKER=mock_docker)
master, slave = pty.openpty()
p = subprocess.Popen([airlock, "--turbo", "-d", proj], stdin=slave, stdout=slave, stderr=slave, env=env, close_fds=True)
os.close(slave)
out = bytearray()
while True:
    r, _, _ = select.select([master], [], [], 0.2)
    if r:
        try:
            chunk = os.read(master, 4096)
            if not chunk: break
            out.extend(chunk)
        except OSError:
            break
    if p.poll() is not None:
        while True:
            r, _, _ = select.select([master], [], [], 0.1)
            if not r: break
            try:
                chunk = os.read(master, 4096)
                if not chunk: break
                out.extend(chunk)
            except OSError:
                break
        break
os.close(master)
sys.stdout.write(out.decode("utf-8", "replace"))
sys.exit(p.wait())
PY
  [ "$status" -ne 0 ]
  [[ "$output" == *"login did not complete"* ]]
  grep -q -- "login --no-browser" "$log_calls"
  ! grep -q -- "--detach" "$log_calls"
}

@test "docker entrypoint blocks unmasked non-empty secrets, allows empty masks, and registers project" {
  ws="$TEST_TMP/ws"
  bin_dir="$TEST_TMP/bin"
  mkdir -p "$ws/.aws" "$bin_dir"
  cat >"$bin_dir/agy" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "login" && "$2" == "--status" ]]; then
  exit 0
fi
printf 'AGY_ARGS:%s\n' "$*"
EOF
  chmod +x "$bin_dir/agy"

  # Non-empty .env should be blocked
  echo "SECRET=1" >"$ws/.env"
  run env \
    HOME="$AIRLOCK_STATE" \
    AIRLOCK_BIN_DIR="$bin_dir" \
    AIRLOCK_LISTS_DIR="$here/lists" \
    AIRLOCK_WORKSPACE="$ws" \
    AIRLOCK_PROJECT="my-app" \
    AIRLOCK_TURBO=1 \
    "$here/docker/entrypoint.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *".env"* ]]

  # Empty .env (simulating /dev/null mask) and empty .aws (simulating tmpfs mask) should pass
  : >"$ws/.env"
  run env \
    HOME="$AIRLOCK_STATE" \
    AIRLOCK_BIN_DIR="$bin_dir" \
    AIRLOCK_LISTS_DIR="$here/lists" \
    AIRLOCK_WORKSPACE="$ws" \
    AIRLOCK_PROJECT="my-app" \
    AIRLOCK_TURBO=1 \
    "$here/docker/entrypoint.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"AGY_ARGS:--project airlock-my-app --remote-control --dangerously-skip-permissions"* ]]
  [ -f "$AIRLOCK_STATE/.gemini/config/projects/airlock-my-app.json" ]
  grep -q '"file:///workspace"' "$AIRLOCK_STATE/.gemini/config/projects/airlock-my-app.json"
}

@test "docker entrypoint passes --no-browser on login and respects AIRLOCK_HOST_CLI" {
  bin_dir="$TEST_TMP/bin"
  mkdir -p "$bin_dir"
  cat >"$bin_dir/agy" <<'EOF'
#!/usr/bin/env bash
printf 'AGY_ARGS:%s\n' "$*"
EOF
  chmod +x "$bin_dir/agy"

  run env HOME="$AIRLOCK_STATE" AIRLOCK_BIN_DIR="$bin_dir" "$here/docker/entrypoint.sh" login
  [ "$status" -eq 0 ]
  [[ "$output" == *"AGY_ARGS:login --no-browser"* ]]

  run env HOME="$AIRLOCK_STATE" AIRLOCK_BIN_DIR="$bin_dir" AIRLOCK_HOST_CLI=1 "$here/docker/entrypoint.sh" --custom-flag
  [ "$status" -eq 0 ]
  [[ "$output" == *"AGY_ARGS:--custom-flag"* ]]
}

@test "embedded lists and Dockerfile stay in sync with source files" {
  out="$TEST_TMP/airlock.standalone"
  run "$BATS_TEST_DIRNAME/../scripts/build-standalone.sh" "$out"
  [ "$status" -eq 0 ]
  run diff -u "$BATS_TEST_DIRNAME/../airlock" "$out"
  [ "$status" -eq 0 ]
}
