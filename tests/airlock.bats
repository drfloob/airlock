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

@test "embedded lists and Dockerfile stay in sync with source files" {
  out="$TEST_TMP/airlock.standalone"
  run "$BATS_TEST_DIRNAME/../scripts/build-standalone.sh" "$out"
  [ "$status" -eq 0 ]
  run diff -u "$BATS_TEST_DIRNAME/../airlock" "$out"
  [ "$status" -eq 0 ]
}
