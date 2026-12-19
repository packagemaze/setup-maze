#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

cp "${repo_root}/action.yml" "${work_dir}/action.yml"
cp "${repo_root}/maze-checksums.txt" "${work_dir}/maze-checksums.txt"

checksums="${work_dir}/release-checksums.txt"
cat > "$checksums" <<'EOF'
1111111111111111111111111111111111111111111111111111111111111111  maze_darwin_arm64.tar.gz
2222222222222222222222222222222222222222222222222222222222222222  maze_linux_amd64.tar.gz
3333333333333333333333333333333333333333333333333333333333333333  maze_linux_arm64.tar.gz
4444444444444444444444444444444444444444444444444444444444444444  maze_windows_amd64.zip
EOF

SETUP_MAZE_REPO_ROOT="$work_dir" bash "${repo_root}/scripts/update-maze-pin.sh" v9.9.9 "$checksums"

grep -qx '    default: v9.9.9' "${work_dir}/action.yml"
for archive in maze_darwin_arm64.tar.gz maze_linux_amd64.tar.gz maze_linux_arm64.tar.gz maze_windows_amd64.zip; do
  test "$(grep -c "^v9\.9\.9  [0-9a-f]\{64\}  ${archive}\$" "${work_dir}/maze-checksums.txt")" = "1"
done

# Running twice for the same version must remain idempotent.
SETUP_MAZE_REPO_ROOT="$work_dir" bash "${repo_root}/scripts/update-maze-pin.sh" v9.9.9 "$checksums"
test "$(grep -c '^v9\.9\.9  ' "${work_dir}/maze-checksums.txt")" = "4"

printf 'update-maze-pin.sh contract tests passed\n'
