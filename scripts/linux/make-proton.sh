#!/usr/bin/env bash
# Makes "<tag>-victory" in Steam's compatibility tools: GE-Proton with a wineserver that
# keeps each process's mapped views in a tree (wineserver-views-tree.patch). Without it
# the title's world runs at seconds per frame.
#   scripts/linux/make-proton.sh [GE-Proton tag, default GE-Proton11-14]
# Needs git, curl, gcc, make, flex, bison, autoconf, perl and python3, about 3 GB in
# ~/.cache/victory and 2 GB in compatibilitytools.d (the copy is hard-linked).
set -euo pipefail

tag=${1:-GE-Proton11-14}
tools=${STEAM_COMPAT_TOOLS:-$HOME/.local/share/Steam/compatibilitytools.d}
work=$HOME/.cache/victory/proton-build/$tag
patch_file=$(realpath "$(dirname "$0")/wineserver-views-tree.patch")
ge=https://github.com/GloriousEggroll/proton-ge-custom

for tool in git curl gcc make flex bison autoreconf perl python3; do
    command -v "$tool" > /dev/null || { echo "missing: $tool" >&2; exit 1; }
done
mkdir -p "$tools" "$work"

dist=$(find "$tools" -maxdepth 1 -type d -name "$tag*" ! -name '*-victory' | sort | head -n 1)
if [[ -z $dist ]]; then
    echo "== downloading $tag"
    (
        cd "$work"
        curl -fL --remote-name-all "$ge/releases/download/$tag/$tag-x86_64.tar.gz" \
            "$ge/releases/download/$tag/$tag-x86_64.sha512sum"
        sha512sum -c "$tag-x86_64.sha512sum"
    )
    top=$(tar -tzf "$work/$tag-x86_64.tar.gz" | head -n 1 | cut -d/ -f1)
    tar -xzf "$work/$tag-x86_64.tar.gz" -C "$tools"
    rm "$work/$tag-x86_64.tar.gz"
    dist=$tools/$top
fi

echo "== source of $tag"
src=$work/src
if [[ ! -d $src ]]; then
    git clone --depth 1 --branch "$tag" "$ge" "$src"
    git -C "$src" submodule update --init --depth 1 wine wine-staging wineopenxr
fi
prep=$src/patches/protonprep-valve-staging.sh
# GE's script also prepares dxvk, vkd3d-proton and the rest; only its Wine part is run.
{
    sed -n '1,/^### (1) PREP SECTION/p' "$prep"
    sed -n '/^### (2) WINE PATCHING/,/^### END WINE PATCHING/p' "$prep"
} > "$work/prep-wine.sh"
# A shallow clone lacks the commits the Wine part reverts.
for commit in $(grep -oP 'git revert --no-commit \K[0-9a-f]+' "$work/prep-wine.sh"); do
    git -C "$src/wine" fetch --depth 2 origin "$commit"
done
(cd "$src" && bash "$work/prep-wine.sh") > "$work/prep.log" 2>&1 ||
    { echo "GE's Wine patches did not apply, see $work/prep.log" >&2; exit 1; }

echo "== wineserver"
(
    cd "$src/wine"
    patch -Np1 < "$patch_file"
    # configure's makedep wants every generated source to exist, even the ones the server never uses.
    (cd dlls/winevulkan && python3 ./make_vulkan)
    ./tools/make_specfiles
)
mkdir -p "$work/build"
(
    cd "$work/build"
    "$src/wine/configure" --enable-win64 --disable-tests --without-mingw --without-x \
        --without-wayland --without-freetype --without-pulse --without-gstreamer --without-ffmpeg
    make -j"$(nproc)" server/wineserver
) > "$work/build.log" 2>&1 || { echo "the build failed, see $work/build.log" >&2; exit 1; }

echo "== $tag-victory"
out=$tools/$tag-victory
rm -rf "$out"
cp -al "$dist" "$out"
# Wine starts the wineserver beside its own binary, so the copy's is replaced, not edited
# in place (that would also change the hard-linked original).
rm "$out/files/bin/wineserver" "$out/compatibilitytool.vdf"
install -m 755 "$work/build/server/wineserver" "$out/files/bin/wineserver"
sed -e "s/\"$(basename "$dist")\"/\"$tag-victory\"/" \
    -e "s/\"display_name\" *\"[^\"]*\"/\"display_name\" \"$tag (VIctory wineserver)\"/" \
    "$dist/compatibilitytool.vdf" > "$out/compatibilitytool.vdf"
echo "done: $out"
