#!/usr/bin/env bash
# Sets up VIctory on Linux: build tools, the source, the patched GE-Proton, a build, and a launcher.
# Run it again to update. Installs no game files: it asks where your own copy's executable is.
#   install.sh [path of your own copy's executable]
# Needs about 8 GB of disk and an hour on the first run (Proton's source and the Rust build).
set -euo pipefail

# The release pipeline pins these to the commit it was built from (scripts/package-installer.sh).
source_url=https://github.com/4G0NYY/VIctory-Belobug-AMD-Linux
source_ref=belobug-linux

# play.sh keeps its prefix and logs here too.
home=$HOME/.local/share/victory
src=$home/src
bin=$HOME/.local/bin

say() { printf '\n== %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
ask() {
    local answer
    read -r -p "$1 [Y/n] " answer < /dev/tty
    [[ -z $answer || $answer == [Yy]* ]]
}

[[ $(uname -m) == x86_64 ]] || die "VIctory runs on x86-64 only"
grep -qw avx2 /proc/cpuinfo || die "this CPU has no AVX2, which VIctory needs"
((EUID != 0)) || die "run this as your own user; it asks for sudo when it installs packages"

pick_exe() {
    local exe=${1:-}
    if [[ -z $exe && -f $src/victory.toml && -f $bin/victory-play ]]; then
        exe=$(sed -n "s/^exe='\\(.*\\)'$/\\1/p" "$bin/victory-play")
        [[ -f $exe ]] && ask "Keep using $exe?" && { echo "$exe"; return; }
        exe=
    fi
    if [[ -z $exe && -n ${DISPLAY:-${WAYLAND_DISPLAY:-}} ]]; then
        if command -v zenity > /dev/null; then
            exe=$(zenity --file-selection --title "Your copy's executable" --file-filter '*.exe' 2> /dev/null || true)
        elif command -v kdialog > /dev/null; then
            exe=$(kdialog --getopenfilename "$HOME" '*.exe' 2> /dev/null || true)
        fi
    fi
    [[ -n $exe ]] || read -r -e -p "Path of your own copy's executable (.exe): " exe < /dev/tty
    exe=$(realpath -- "${exe/#\~/$HOME}") || die "no such file: $exe"
    [[ -f $exe ]] || die "no such file: $exe"
    # victory.toml holds the paths as TOML literal strings, which cannot contain a quote.
    [[ $exe != *"'"* ]] || die "the path may not contain a ' (rename the folder)"
    echo "$exe"
}

install_packages() {
    local packages
    if command -v pacman > /dev/null; then
        packages=(base-devel git curl clang lld llvm flex bison autoconf perl python winetricks)
        sudo pacman -S --needed "${packages[@]}"
    elif command -v apt-get > /dev/null; then
        packages=(build-essential git curl clang lld llvm flex bison autoconf perl python3 winetricks)
        sudo apt-get update && sudo apt-get install "${packages[@]}"
    elif command -v dnf > /dev/null; then
        packages=(gcc gcc-c++ make git curl clang lld llvm flex bison autoconf perl python3 winetricks)
        sudo dnf install "${packages[@]}"
    elif command -v zypper > /dev/null; then
        packages=(gcc gcc-c++ make git curl clang lld llvm flex bison autoconf perl python3 winetricks)
        sudo zypper install "${packages[@]}"
    else
        die "no pacman, apt, dnf or zypper here. Install by hand: git curl gcc make clang lld llvm flex bison autoconf perl python3 winetricks"
    fi
}

windows_path() { printf 'Z:%s' "${1//\//\\}"; }

cat << EOF
This sets up VIctory, a compatibility layer, in $home:
  1. build tools from your distribution (asks for sudo)
  2. Rust through rustup, and cargo-xwin
  3. VIctory's source ($source_url, $source_ref)
  4. GE-Proton with VIctory's wineserver and ntdll.so, built from source
  5. victory.exe, built here (Microsoft's C runtime and SDK libraries are downloaded by cargo-xwin under Microsoft's license)
  6. a launcher: victory-play, and "VIctory" in your applications menu
It installs no game files: you need your own copy.
EOF
ask "Continue?" || exit 0

exe=$(pick_exe "${1:-}")

say "build tools"
install_packages

say "Rust"
if ! command -v rustup > /dev/null && [[ ! -x $HOME/.cargo/bin/rustup ]]; then
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
fi
export PATH=$HOME/.cargo/bin:$PATH
cargo xwin --version > /dev/null 2>&1 || cargo install --locked cargo-xwin

say "source"
if [[ ! -d $src/.git ]]; then
    mkdir -p "$home"
    git clone "$source_url" "$src"
fi
git -C "$src" fetch --tags origin
commit=$(git -C "$src" rev-parse --verify -q "origin/$source_ref^{commit}" ||
    git -C "$src" rev-parse --verify "$source_ref^{commit}")
git -C "$src" checkout --detach "$commit"

say "GE-Proton for VIctory"
"$src/scripts/linux/make-proton.sh"

say "victory.exe"
(cd "$src" && rustup toolchain install && cargo xwin build --locked --profile diag -p victory --features diagnostics --target x86_64-pc-windows-msvc)

say "settings and launcher"
cat > "$src/victory.toml" << EOF
# Written by scripts/linux/install.sh. Paths as Wine sees them: / is Z:\\.
[paths]
game_dir = '$(windows_path "$(dirname "$exe")")'
cache_dir = '$(windows_path "$home/cache")'
data_dir = '$(windows_path "$home/data")'
test_titles = []
EOF
mkdir -p "$bin" "$HOME/.local/share/applications"
cat > "$bin/victory-play" << EOF
#!/bin/sh
# Written by VIctory's install.sh. Takes play.sh's options: --safe, --ray-tracing, --set NAME=VALUE.
exe='$exe'
exec "$src/scripts/linux/play.sh" "\$@" "\$exe"
EOF
chmod +x "$bin/victory-play"
cat > "$HOME/.local/share/applications/victory.desktop" << EOF
[Desktop Entry]
Type=Application
Name=VIctory
Comment=Your own copy, through VIctory and GE-Proton
Exec=$bin/victory-play
Terminal=true
Categories=Game;
EOF

say "done"
echo "Start it with victory-play (or VIctory in your applications menu). Logs: $home/logs"
[[ :$PATH: == *":$bin:"* ]] || echo "$bin is not in your PATH; add it, or run $bin/victory-play"
