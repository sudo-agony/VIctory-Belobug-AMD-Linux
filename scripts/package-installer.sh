#!/usr/bin/env bash
# Makes the installer a release hands out, pinned to one commit of one repository.
# Run by .github/workflows/installer.yml and .gitlab-ci.yml.
#   scripts/package-installer.sh <repository url> <commit> <output directory>
#   -> victory-install-linux.sh (the Windows installer is released from the belobug-linux branch)
set -euo pipefail

url=$1 commit=$2 out=$3
here=$(realpath "$(dirname "$0")")
[[ $commit =~ ^[0-9a-f]{40}$ ]] || { echo "the commit must be a full SHA, not $commit" >&2; exit 1; }

mkdir -p "$out"
sed -e "s|^source_url=.*|source_url=$url|" -e "s|^source_ref=.*|source_ref=$commit|" \
    "$here/linux/install.sh" > "$out/victory-install-linux.sh"
chmod +x "$out/victory-install-linux.sh"

# A pin that did not take would install whatever main is on the day.
grep -qx "source_ref=$commit" "$out/victory-install-linux.sh"
ls -l "$out"
