#!/usr/bin/env bash
# Bundle airlock, Dockerfile, and lists/*.txt into a single self-contained script.
# Usage: scripts/build-standalone.sh [output-path]
set -euo pipefail

root=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
out=${1:-$root/dist/airlock}

mkdir -p "$(dirname -- "$out")"

python3 - "$root" "$out" <<'PY'
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
out = pathlib.Path(sys.argv[2])

src = (root / "airlock").read_text()

def clean_list(path: pathlib.Path) -> str:
    lines = []
    for raw in path.read_text().splitlines():
        line = raw.split("#", 1)[0].strip()
        if line:
            lines.append(line)
    return "\n".join(lines) + "\n"

blocks = {
    "high-risk-home": ("embedded_high_risk_home", clean_list(root / "lists/high-risk-home.txt")),
    "mixed-home": ("embedded_mixed_home", clean_list(root / "lists/mixed-home.txt")),
    "sensitive-dirs": ("embedded_sensitive_dirs", clean_list(root / "lists/sensitive-dirs.txt")),
    "sensitive-files": ("embedded_sensitive_files", clean_list(root / "lists/sensitive-files.txt")),
    "Dockerfile": ("embedded_dockerfile", (root / "Dockerfile").read_text().rstrip("\n") + "\n"),
}

for tag, (fn_name, body) in blocks.items():
    pattern = re.compile(
        rf"# --- BEGIN EMBEDDED {re.escape(tag)} ---\n.*?# --- END EMBEDDED {re.escape(tag)} ---",
        re.DOTALL,
    )
    replacement = (
        f"# --- BEGIN EMBEDDED {tag} ---\n"
        f"{fn_name}() {{\n"
        f"  cat <<'EOF'\n"
        f"{body}"
        f"EOF\n"
        f"}}\n"
        f"# --- END EMBEDDED {tag} ---"
    )
    src, count = pattern.subn(lambda _m: replacement, src)
    if count != 1:
        sys.exit(f"build-standalone: expected 1 marker for {tag}, found {count}")

out.write_text(src)
out.chmod(0o755)
print(f"Wrote standalone script to {out}")
PY
