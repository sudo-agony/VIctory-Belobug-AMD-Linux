#!/usr/bin/env bash
# Makes the installers a release hands out, pinned to one commit of one repository.
# Run by .github/workflows/installer.yml and .gitlab-ci.yml.
#   scripts/package-installer.sh <repository url> <commit> <output directory>
#   -> victory-install-linux.sh, victory-install-windows.zip (install.cmd and install.ps1)
set -euo pipefail

url=$1 commit=$2 out=$3
here=$(realpath "$(dirname "$0")")
[[ $commit =~ ^[0-9a-f]{40}$ ]] || { echo "the commit must be a full SHA, not $commit" >&2; exit 1; }

mkdir -p "$out/windows"
sed -e "s|^source_url=.*|source_url=$url|" -e "s|^source_ref=.*|source_ref=$commit|" \
    "$here/linux/install.sh" > "$out/victory-install-linux.sh"
chmod +x "$out/victory-install-linux.sh"
sed -e "s|^\$SourceUrl = '[^']*'|\$SourceUrl = '$url'|" -e "s|^\$SourceRef = '[^']*'|\$SourceRef = '$commit'|" \
    "$here/install.ps1" > "$out/windows/install.ps1"
cp "$here/install.cmd" "$out/windows/install.cmd"
(cd "$out/windows" && zip -q ../victory-install-windows.zip install.cmd install.ps1)
rm -r "$out/windows"

# A pin that did not take would install whatever belobug-linux is on the day.
grep -qx "source_ref=$commit" "$out/victory-install-linux.sh"
unzip -p "$out/victory-install-windows.zip" install.ps1 | grep -q "^\$SourceRef = '$commit'"
ls -l "$out"
