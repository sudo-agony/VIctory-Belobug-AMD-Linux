#!/usr/bin/env bash
# Starts the title under GE-Proton's Wine with the settings scripts/play.ps1 uses (README.md, "Linux").
#   scripts/linux/play.sh [options] <path of your own copy's executable>
# Each run's output is also kept in ~/.local/share/victory/logs/play-<date>.log.
# --safe                 without the newer, faster ways (the first thing to try when something is wrong)
# --ray-tracing          the title's own ray-traced indirect light
# --build diag|release   target/x86_64-pc-windows-msvc/diag (the default) or .../release
# --set NAME=VALUE       another setting, e.g. --set VICTORY_D3D12_ADAPTER=7800 (repeatable)
# VICTORY_PROTON         the Proton to use (default: the newest *-victory from make-proton.sh)
# VICTORY_PREFIX         the Wine prefix (default: ~/.local/share/victory/prefix)
set -euo pipefail

repo=$(realpath "$(dirname "$0")/../..")
tools=${STEAM_COMPAT_TOOLS:-$HOME/.local/share/Steam/compatibilitytools.d}
build=diag safe=0 ray_tracing=0 exe=
extra=()
while (($#)); do
    case $1 in
        --safe) safe=1 ;;
        --ray-tracing) ray_tracing=1 ;;
        --build) build=$2; shift ;;
        --set) extra+=("$2"); shift ;;
        -*) echo "unknown option $1" >&2; exit 1 ;;
        *) exe=$1 ;;
    esac
    shift
done
[[ $build == diag || $build == release ]] || { echo "--build is diag or release" >&2; exit 1; }
[[ -f $exe ]] || { echo "usage: $0 [options] <the title's executable>" >&2; exit 1; }

victory=$repo/target/x86_64-pc-windows-msvc/$build/victory.exe
[[ -f $victory ]] || { echo "No $victory. Build it first (README.md, \"Linux\")." >&2; exit 1; }
proton=${VICTORY_PROTON:-$(find "$tools" -maxdepth 1 -type d -name '*-victory' | sort -V | tail -n 1)}
[[ -x $proton/files/bin/wine ]] ||
    { echo "No GE-Proton with the VIctory wineserver. Run scripts/linux/make-proton.sh first." >&2; exit 1; }
wine=$proton/files/bin/wine
export WINEPREFIX=${VICTORY_PREFIX:-$HOME/.local/share/victory/prefix}

if [[ ! -f $WINEPREFIX/system.reg ]]; then
    echo "making the prefix $WINEPREFIX"
    mkdir -p "$WINEPREFIX"
    WINEDEBUG=-all "$wine" wineboot -i
fi
# Proton's own script would install these, but it hides a console program's output.
system32=$WINEPREFIX/drive_c/windows/system32
cp "$proton"/files/lib/wine/vkd3d-proton/x86_64-windows/{d3d12,d3d12core}.dll "$system32/"
cp "$proton"/files/lib/wine/dxvk/x86_64-windows/dxgi.dll "$system32/"
# Wine's own compiler refuses the runtime's HLSL (InterlockedMax on a RWByteAddressBuffer):
# indirect draws are then dropped and the world stays black.
if ! grep -q '"\*d3dcompiler_47"="native"' "$WINEPREFIX/user.reg"; then
    command -v winetricks > /dev/null || { echo "missing: winetricks" >&2; exit 1; }
    WINE=$wine WINESERVER=$proton/files/bin/wineserver WINEDEBUG=-all winetricks -q d3dcompiler_47
fi

declare -A settings=(
    [VICTORY_TEXTURE_NO_WAIT]=1 [VICTORY_RELAY]=2 [VICTORY_WIDE_BACK]=1 [VICTORY_CARD_REHASH_RUNS]=1
    [VICTORY_JOIN_COPIES]=1 [VICTORY_INDIRECT_WINDOW]=1 [VICTORY_RELAY_COPY]=1 [VICTORY_CARD_STEPS]=2
    [VICTORY_INDIRECT_BATCH]=2 [VICTORY_MAP_THREADS]=1 [VICTORY_TITLE_PRIORITIES]=0 [VICTORY_CARD_AWAKE]=1
    [VICTORY_SHOW_AFTER]=1 [VICTORY_AMBIENT]=0.8
    # Wine refuses write watches on views, and each refusal takes its memory lock.
    [VICTORY_VIEWS_KNOWN]=1
    # The card looks for shader writes in buffers of 1-4 MiB too, not the submitting thread.
    [VICTORY_CARD_BUFFERS_MIN_MB]=1
)
[[ $build == diag ]] && settings[VICTORY_D3D12_DRED]=light
if ((safe)); then
    settings[VICTORY_UNDER_WIDE]=0 settings[VICTORY_LAND_ECHO]=0
else
    settings[VICTORY_THIN]=1 settings[VICTORY_JOIN_PARTS]=8 settings[VICTORY_UPLOAD_AHEAD]=1
fi
((ray_tracing)) && settings[VICTORY_BVH_BUILDER]=1
for pair in "${extra[@]}"; do settings[${pair%%=*}]=${pair#*=}; done

# As play.ps1: settings left over in this shell go, where your files are stays.
for name in $(compgen -e | grep '^VICTORY_' || true); do
    case $name in
        VICTORY_CONFIG | VICTORY_GAME_DIR | VICTORY_CACHE_DIR | VICTORY_DATA_DIR | VICTORY_FIDELITYFX_DIR | \
            VICTORY_PROTON | VICTORY_PREFIX) ;;
        *) unset "$name" ;;
    esac
done
for name in "${!settings[@]}"; do export "$name=${settings[$name]}"; done

# vkd3d-proton caps the view heap at 1,000,000 slots without this; the title asks for 1,245,184.
export VKD3D_CONFIG=${VKD3D_CONFIG:+$VKD3D_CONFIG,}descriptor_heap
# Its default is the working directory, which is the repository (derived data stays outside it).
export VKD3D_SHADER_CACHE_PATH=${VKD3D_SHADER_CACHE_PATH:-$HOME/.cache/victory/vkd3d-proton}
mkdir -p "$VKD3D_SHADER_CACHE_PATH"
export WINEDLLOVERRIDES=${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}d3d12,d3d12core,dxgi=n
export WINEDEBUG=${WINEDEBUG:--all}

exe_windows=Z:$(realpath "$exe" | tr / '\\')
# A crash report names only addresses; what led up to it is in this log.
logs=$HOME/.local/share/victory/logs
mkdir -p "$logs"
log=$logs/play-$(date +%Y%m%d-%H%M%S).log
echo "logging to $log"
cd "$repo" # victory.toml is looked for here
exec "$wine" "$victory" run "$exe_windows" --execute > >(tee "$log") 2>&1
