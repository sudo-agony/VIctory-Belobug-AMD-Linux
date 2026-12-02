#!/usr/bin/env bash
# Sets up VIctory xmem on Linux: build tools, the source, the patched GE-Proton, setup.sh's
# build (Mesa, vkd3d-proton, VIctory), the title's shaders, and a launcher.
# Run it again to update. Installs no game files: it asks where your own copy's executable is.
#   install.sh [path of your own copy's game_scarlett_master.exe]
# Needs an AMD card with resizable BAR on, about 15 GB of disk and an hour on the first run.
set -euo pipefail

# The release pipeline pins these to the commit it was built from (scripts/package-installer.sh).
source_url=https://github.com/4G0NYY/VIctory-Belobug-AMD-Linux
source_ref=main

home=$HOME/.local/share/victory
src=$home/src
bin=$HOME/.local/bin
tools=${STEAM_COMPAT_TOOLS:-$HOME/.local/share/Steam/compatibilitytools.d}

say() { printf '\n== %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
ask() {
    local answer
    read -r -p "$1 [Y/n] " answer < /dev/tty
    [[ -z $answer || $answer == [Yy]* ]]
}

amd_card() {
    local dev
    for dev in /sys/bus/pci/devices/*; do
        [[ $(cat "$dev/vendor") == 0x1002 && $(cat "$dev/class") == 0x03* ]] && return 0
    done
    return 1
}

[[ $(uname -m) == x86_64 ]] || die "VIctory runs on x86-64 only"
grep -qw avx2 /proc/cpuinfo || die "this CPU has no AVX2, which VIctory needs"
((EUID != 0)) || die "run this as your own user; it asks for sudo when it installs packages"
# The title's memory is mapped into the card by a patched RADV: no other driver can run it.
amd_card || die "no AMD graphics card found; this build needs one (for others, see the belobug-linux branch)"

pick_exe() {
    local exe=${1:-}
    if [[ -z $exe && -f $src/run.conf && -f $bin/victory-play ]]; then
        exe=$(sed -n "s/^GAME='\\(.*\\)'$/\\1/p" "$src/run.conf")/game_scarlett_master.exe
        [[ -f $exe ]] && ask "Keep using $exe?" && { echo "$exe"; return; }
        exe=
    fi
    if [[ -z $exe && -n ${DISPLAY:-${WAYLAND_DISPLAY:-}} ]]; then
        if command -v zenity > /dev/null; then
            exe=$(zenity --file-selection --title "Your copy's game_scarlett_master.exe" --file-filter '*.exe' 2> /dev/null || true)
        elif command -v kdialog > /dev/null; then
            exe=$(kdialog --getopenfilename "$HOME" '*.exe' 2> /dev/null || true)
        fi
    fi
    [[ -n $exe ]] || read -r -e -p "Path of your own copy's game_scarlett_master.exe: " exe < /dev/tty
    exe=$(realpath -- "${exe/#\~/$HOME}") || die "no such file: $exe"
    [[ -f $exe ]] || die "no such file: $exe"
    [[ $(basename "$exe") == game_scarlett_master.exe ]] || die "run.sh looks for game_scarlett_master.exe, not $(basename "$exe")"
    # run.conf holds the folder in single quotes, which cannot contain one.
    [[ $exe != *"'"* ]] || die "the path may not contain a ' (rename the folder)"
    echo "$exe"
}

install_packages() {
    if command -v pacman > /dev/null; then
        sudo pacman -S --needed base-devel git curl unzip xz python pkgconf ninja glslang clang lld llvm \
            mingw-w64-gcc wine flex bison autoconf perl \
            libdrm libxcb libx11 libxrandr libxshmfence wayland wayland-protocols
        return
    fi
    # Only Arch's package names are tested; setup.sh names any tool still missing, and the
    # packages for Mesa's libraries on Fedora, Debian and Ubuntu.
    cat << EOF
Not Arch: install these with your package manager, then run this again if setup.sh stops.
  git curl unzip tar xz python3 (with venv) pkg-config ninja glslangValidator clang (clang-cl)
  lld (lld-link) llvm (llvm-lib) mingw-w64 gcc and g++ widl make flex bison autoconf perl
  development files of libdrm, libxcb, libx11, libxrandr, libxshmfence, wayland, wayland-protocols
EOF
    ask "Continue?" || exit 0
}

# run.sh reads GAME and PROTON from run.conf; everything else in it stays the user's.
write_run_conf() {
    local game=$1 proton=$2 conf=$src/run.conf
    if [[ ! -f $conf ]]; then
        sed -E 's/^([A-Za-z0-9_]+=)/#\1/' "$src/run.conf.default" > "$conf"
    fi
    sed -i -e '/^GAME=/d' -e '/^PROTON=/d' "$conf"
    printf "GAME='%s'\nPROTON='%s'\n%s\n" "$game" "$proton" "$(cat "$conf")" > "$conf"
}

cat << EOF
This sets up VIctory xmem, a compatibility layer, in $home:
  1. build tools from your distribution (asks for sudo)
  2. Rust through rustup
  3. VIctory's source ($source_url, $source_ref)
  4. GE-Proton with VIctory's wineserver and ntdll.so, built from source
  5. setup.sh: patched Mesa and vkd3d-proton, and victory.exe (Microsoft's SDK is
     downloaded by xwin under Microsoft's license)
  6. the title's shaders, translated from your copy
  7. a launcher: victory-play, and "VIctory" in your applications menu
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

say "source"
if [[ ! -d $src/.git ]]; then
    mkdir -p "$home"
    git clone "$source_url" "$src"
fi
git -C "$src" fetch --tags --force origin
commit=$(git -C "$src" rev-parse --verify -q "origin/$source_ref^{commit}" ||
    git -C "$src" rev-parse --verify "$source_ref^{commit}")
git -C "$src" checkout --detach "$commit"

say "GE-Proton for VIctory"
"$src/scripts/linux/make-proton.sh"
proton=$(find "$tools" -maxdepth 1 -type d -name '*-victory' | sort -V | tail -n 1)
write_run_conf "$(dirname "$exe")" "$proton"

say "Mesa, vkd3d-proton and victory.exe"
"$src/setup.sh"

say "shaders"
"$src/run.sh" shaders

say "launcher"
mkdir -p "$bin" "$HOME/.local/share/applications"
cat > "$bin/victory-play" << EOF
#!/bin/sh
# Written by VIctory's install.sh. Takes run.sh's settings: victory-play VICTORY_OUTPUT=1920x1080
exec "$src/run.sh" play "\$@"
EOF
chmod +x "$bin/victory-play"
cat > "$HOME/.local/share/applications/victory.desktop" << EOF
[Desktop Entry]
Type=Application
Name=VIctory
Comment=Your own copy, through VIctory xmem and GE-Proton
Exec=$bin/victory-play
Terminal=true
Categories=Game;
EOF

say "done"
echo "Start it with victory-play (or VIctory in your applications menu). The first start prepares"
echo "every pipeline before the game opens: several minutes. Settings: $src/run.conf. Logs: $src/local/run"
[[ :$PATH: == *":$bin:"* ]] || echo "$bin is not in your PATH; add it, or run $bin/victory-play"
