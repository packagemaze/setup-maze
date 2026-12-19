#!/usr/bin/env bash
set -euo pipefail

# Pin a reviewed maze-cli release version and its archive SHA-256 checksums
# into setup-maze. Pass either a local maze_checksums.txt file or omit the
# second argument to fetch the release's maze_checksums.txt via gh for review.
#
# Usage:
#   scripts/update-maze-pin.sh v0.0.23 [path/to/maze_checksums.txt]

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  printf 'Usage: %s <version> [checksums-file]\n' "$0" >&2
  exit 2
fi

version="$1"
checksums_file="${2:-}"
repo_root="${SETUP_MAZE_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

if [[ ! "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  printf 'version must match vX.Y.Z, got: %s\n' "$version" >&2
  exit 1
fi

tmp_dir=""
cleanup() {
  if [ -n "$tmp_dir" ] && [ -d "$tmp_dir" ]; then
    rm -rf "$tmp_dir"
  fi
}
trap cleanup EXIT

if [ -z "$checksums_file" ]; then
  tmp_dir="$(mktemp -d)"
  checksums_file="${tmp_dir}/maze_checksums.txt"
  gh release download "$version" \
    --repo packagemaze/maze-cli \
    --pattern maze_checksums.txt \
    --output "$checksums_file"
fi

if [ ! -f "$checksums_file" ]; then
  printf 'checksums file not found: %s\n' "$checksums_file" >&2
  exit 1
fi

required_archives=(
  maze_darwin_arm64.tar.gz
  maze_linux_amd64.tar.gz
  maze_linux_arm64.tar.gz
  maze_windows_amd64.zip
)

new_lines=()
for archive in "${required_archives[@]}"; do
  hash="$(awk -v target="$archive" '$2 == target { print $1 }' "$checksums_file")"
  count="$(printf '%s\n' "$hash" | awk 'NF > 0 { n++ } END { print n + 0 }')"
  if [ "$count" != "1" ] || [[ ! "$hash" =~ ^[0-9a-f]{64}$ ]]; then
    printf 'Expected exactly one valid SHA-256 entry for %s in %s\n' "$archive" "$checksums_file" >&2
    exit 1
  fi
  new_lines+=("${version}  ${hash}  ${archive}")
done

pinned_file="${repo_root}/maze-checksums.txt"
action_file="${repo_root}/action.yml"

filtered="$(mktemp)"
awk -v ver="$version" '$1 != ver' "$pinned_file" > "$filtered"
for line in "${new_lines[@]}"; do
  printf '%s\n' "$line" >> "$filtered"
done
mv "$filtered" "$pinned_file"

python3 - "$action_file" "$version" <<'PY'
import re
import sys
from pathlib import Path

action_path = Path(sys.argv[1])
version = sys.argv[2]
content = action_path.read_text(encoding="utf-8")
pattern = re.compile(
    r"(^  version:\n(?:    [^\n]+\n)*?    default: )v[0-9]+\.[0-9]+\.[0-9]+$",
    re.MULTILINE,
)
updated, count = pattern.subn(rf"\g<1>{version}", content, count=1)
if count != 1:
    sys.stderr.write("Could not locate inputs.version.default in action.yml\n")
    sys.exit(1)
action_path.write_text(updated, encoding="utf-8")
PY

printf 'Pinned %s in %s and %s\n' "$version" "$pinned_file" "$action_file"
