#!/usr/bin/env bash
# Container entrypoint for the published airlock image (Docker Compose / standalone).
set -euo pipefail

if [[ -n ${AIRLOCK_BIN_DIR:-} ]]; then
  BIN_DIR=$AIRLOCK_BIN_DIR
  export PATH="$BIN_DIR:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
else
  BIN_DIR="/config/.local/bin"
  export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$BIN_DIR"
fi
LISTS_DIR="${AIRLOCK_LISTS_DIR:-/usr/local/share/airlock}"

die() { echo "airlock: $*" >&2; exit 1; }

install_agy() {
  mkdir -p "$BIN_DIR"
  local tmp_dir
  tmp_dir=$(mktemp -d "$BIN_DIR/.install.XXXXXX")
  echo "airlock: downloading latest agy into $BIN_DIR..." >&2
  if curl -fsSL https://antigravity.google/cli/install.sh -o "$tmp_dir/install.sh" \
    && bash "$tmp_dir/install.sh" --dir "$tmp_dir" \
    && chmod 755 "$tmp_dir/agy" \
    && mv -f "$tmp_dir/agy" "$BIN_DIR/agy"; then
    rm -rf "$tmp_dir"
  else
    rm -rf "$tmp_dir"
    die "failed to download/install agy"
  fi
}

ensure_agy() {
  if ! command -v agy >/dev/null 2>&1; then
    install_agy
  fi
}

read_list() {
  local file=$1 line
  [[ -f $file ]] || return 0
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%%#*}
    line=$(printf '%s' "$line" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    [[ -n $line ]] && printf '%s\n' "$line"
  done <"$file"
}

# Check /workspace for non-empty sensitive files or dirs (empty files and empty
# dirs are skipped so /dev/null and empty tmpfs masks pass).
check_sensitive() {
  [[ ${AIRLOCK_ALLOW_SENSITIVE:-0} == 1 ]] && return 0
  local root="${AIRLOCK_WORKSPACE:-/workspace}"
  [[ -d $root ]] || return 0

  local pat p found=()
  local dir_expr=() file_inc=() file_exc=()

  while IFS= read -r pat; do
    [[ -n $pat ]] || continue
    ((${#dir_expr[@]})) && dir_expr+=(-o)
    dir_expr+=(-name "$pat")
  done < <(read_list "$LISTS_DIR/sensitive-dirs.txt")

  while IFS= read -r pat; do
    [[ -n $pat ]] || continue
    if [[ $pat == !* ]]; then
      file_exc+=(! -name "${pat#!}")
    else
      ((${#file_inc[@]})) && file_inc+=(-o)
      file_inc+=(-name "$pat")
    fi
  done < <(read_list "$LISTS_DIR/sensitive-files.txt")

  ((${#dir_expr[@]} && ${#file_inc[@]})) || return 0

  while IFS= read -r p; do
    [[ -n $p && $p != "$root" ]] || continue
    if [[ -d $p ]]; then
      if [[ -n $(find "$p" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null) ]]; then
        found+=("$p")
      fi
    elif [[ -s $p ]]; then
      found+=("$p")
    fi
  done < <(
    find "$root" -maxdepth 5 \
      \( -name .git -o -name node_modules -o -name .venv -o -name venv -o -name __pycache__ -o -name target -o -name dist -o -name build \) -prune -o \
      \( \
        \( -type d \( "${dir_expr[@]}" \) -print -prune \) -o \
        \( -type f \( "${file_inc[@]}" \) ${file_exc[@]+"${file_exc[@]}"} -print \) \
      \) 2>/dev/null | sort -u
  )

  ((${#found[@]})) || return 0

  echo "airlock: found unmasked sensitive paths in $root:" >&2
  for p in "${found[@]}"; do
    printf '  - %s\n' "${p#"$root"/}" >&2
  done
  cat >&2 <<'EOF'
airlock: mask them in compose.yaml (e.g. "- /dev/null:/workspace/.env:ro" for files
         or a read-only tmpfs for directories), or set AIRLOCK_ALLOW_SENSITIVE=1.
EOF
  exit 1
}

check_login() {
  local out rc=0
  out=$(agy login --status </dev/null 2>&1) || rc=$?
  ((rc == 0)) && return 0
  if grep -qiE 'unknown flag|flag provided but not defined|unknown command' <<<"$out"; then
    return 0
  fi
  echo "airlock: not signed in to agy. Sign in first with:" >&2
  echo "  docker compose run --rm <service> login" >&2
  exit 1
}

register_project() {
  local raw_name name safe_name project projects
  raw_name=${AIRLOCK_PROJECT:-$(hostname 2>/dev/null || echo workspace)}
  name=${raw_name#airlock-}
  safe_name=$(printf '%s' "$name" | LC_ALL=C tr -c 'a-zA-Z0-9_-' '-' | sed 's/^-*//; s/-*$//')
  [[ -n $safe_name ]] || safe_name=workspace
  project="airlock-$safe_name"
  projects="$HOME/.gemini/config/projects"
  mkdir -p "$projects"

  write_project() {
    grep -qs '"file:///workspace"' "$projects/$1.json" && return
    printf '{"id": "%s", "name": "%s", "projectResources": {"resources": [{"folderUri": "file:///workspace"}]}}\n' \
      "$1" "$2" >"$projects/$1.json"
  }
  write_project default-cli-project "CLI Project"
  write_project "$project" "$name"
  printf '%s\n' "$project"
}

main() {
  # Explicit update subcommand: `docker compose run --rm <service> update`
  if [[ ${1:-} == "update" ]]; then
    install_agy
    agy --version
    exit 0
  fi

  ensure_agy

  # When launched by the host `airlock` CLI, pass arguments straight through.
  if [[ ${AIRLOCK_HOST_CLI:-0} == 1 ]]; then
    exec agy "$@"
  fi

  # Login subcommand: default to --no-browser unless overridden.
  if [[ ${1:-} == "login" ]]; then
    shift
    local add_no_browser=1 arg
    for arg in "$@"; do
      case $arg in
        --no-browser|--status|-h|--help) add_no_browser=0 ;;
      esac
    done
    if ((add_no_browser)); then
      exec agy login --no-browser "$@"
    fi
    exec agy login "$@"
  fi

  # Any other agy subcommand (does not start with '-') runs directly.
  if (($#)) && [[ $1 != -* ]]; then
    exec agy "$@"
  fi

  check_login
  check_sensitive
  local project
  project=$(register_project)

  local defaults=(--project "$project")
  if [[ ${AIRLOCK_LOCAL:-0} != 1 ]]; then
    defaults+=(--remote-control)
  fi
  if [[ ${AIRLOCK_TURBO:-0} == 1 ]]; then
    defaults+=(--dangerously-skip-permissions)
  fi

  exec agy "${defaults[@]}" "$@"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
