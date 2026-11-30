#!/bin/bash
#
# Builds "Ori and the Will of the Wisps.app" from YOUR copy of the game (the Windows version from Steam), then
# compiles its shaders.
#
# Nothing from the game is stored in this repository: the game's code (UnityPlayer.dll, GameAssembly.dll and the
# Wwise and input plugins) is translated to C on this machine and compiled for Apple Silicon, and the app reads the
# game data from your install at run time. DXVK (D3D11 on Vulkan) and the shader warm-up module come prebuilt as
# Windows DLLs (open source, built from framework/third_party/dxvk and tools/d3d11warm) and are translated here too.
#
# Usage: scripts/build.sh [path/to/Ori and the Will of the Wisps]   (the folder that contains oriwotw.exe)
#
# Requirements: Apple's Command Line Tools (xcode-select --install), about 10 GB of free disk space for the build,
# and an internet connection the first time (Capstone and LIEF for the translator; the shader list, see
# scripts/compile_shaders.sh).
#
# Progress lines start with "==> [n/7]" so the installer can follow along; the shader step adds "==> shaders d n".

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STEPS=7
die() { echo "error: $*" >&2; exit 1; }
step() { echo "==> [$1/$STEPS] $2"; }
FOLDER="Ori and the Will of the Wisps"

# The game folder: the argument, else Mac Steam's libraries (NotProton installs the Windows release there), else
# CrossOver's and Whisky's bottles.
find_game() {
    local c b lib
    local libs=("$HOME/Library/Application Support/Steam")
    local vdf="$HOME/Library/Application Support/Steam/steamapps/libraryfolders.vdf"
    if [[ -f "$vdf" ]]; then
        while IFS= read -r lib; do libs+=("$lib"); done < <(sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)"/\1/p' "$vdf")
    fi
    for lib in "${libs[@]}"; do
        c="$lib/steamapps/common/$FOLDER"; [[ -f "$c/oriwotw.exe" ]] && { echo "$c"; return; }
    done
    for b in "$HOME/Library/Application Support/CrossOver/Bottles/"*/drive_c \
             "$HOME/Library/Containers/com.isaacmarovitz.Whisky/Bottles/"*/drive_c; do
        for c in "$b/Program Files (x86)/Steam/steamapps/common/$FOLDER" "$b/Program Files/Steam/steamapps/common/$FOLDER"; do
            [[ -f "$c/oriwotw.exe" ]] && { echo "$c"; return; }
        done
    done
}
GAME="${1:-$(find_game)}"
[[ -n "$GAME" ]] || die "the game was not found. Pass the folder that contains oriwotw.exe: scripts/build.sh /path/to/game"

# The release this project was made and tested with (the Steam build of November 2026). Another build of the game's
# code would need the project checked against it first; WOTW_ANY_RELEASE=1 builds anyway.
SHA_UNITYPLAYER="2b3fb84a9af767dd126ec484e61c1178f3ab5ba8952474c49467d5b0be7b2c0c"
SHA_GAMEASSEMBLY="475827a37396bdfbc6678b8c430f02bcfb6fcae47162d570266911647a341a89"

step 1 "Checking requirements"
for t in clang make python3 codesign ar; do
    command -v "$t" >/dev/null 2>&1 || die "'$t' was not found. Install Apple's Command Line Tools: xcode-select --install"
done
[[ "$(uname -m)" == "arm64" ]] || die "this build targets Apple Silicon Macs"

step 2 "Verifying your copy of the game"
P="$GAME/oriwotw_Data/Plugins"
PLUGINS=(AkConvolutionReverb AkFlanger AkGuitarDistortion AkHarmonizer AkPitchShifter AkRecorder AkSoundEngine
         AkStereoDelay AkSynthOne AkTimeStretch AkTremolo XInputInterface MSSpatial)
for f in oriwotw.exe UnityPlayer.dll GameAssembly.dll; do [[ -f "$GAME/$f" ]] || die "$f was not found in: $GAME"; done
for p in "${PLUGINS[@]}"; do [[ -f "$P/$p.dll" ]] || die "$p.dll was not found in: $P"; done
sha_of() { shasum -a 256 "$1" | awk '{print $1}'; }
if [[ "${WOTW_ANY_RELEASE:-0}" != 1 ]]; then
    [[ "$(sha_of "$GAME/UnityPlayer.dll")" == "$SHA_UNITYPLAYER" && "$(sha_of "$GAME/GameAssembly.dll")" == "$SHA_GAMEASSEMBLY" ]] ||
        die "this copy of the game is not the release this project supports (UnityPlayer.dll or GameAssembly.dll differ). Make sure it is the current Steam version and not modified."
fi

step 3 "Preparing the translator"
[[ -x "$ROOT/.venv/bin/python" ]] || python3 -m venv "$ROOT/.venv"
"$ROOT/.venv/bin/python" -m pip install --quiet --disable-pip-version-check "capstone==5.0.6" "lief==0.16.6"

cd "$ROOT"
[[ -d framework/runtime ]] && export FW=framework   # the installer's copy carries the framework there
ln -sf "$GAME/oriwotw.exe" orig.exe
ln -sf "$GAME/UnityPlayer.dll" orig_unityplayer.dll
ln -sf "$GAME/GameAssembly.dll" orig_gameassembly.dll
for p in "${PLUGINS[@]}"; do ln -sf "$P/$p.dll" "orig_$(echo "$p" | tr 'A-Z' 'a-z').dll"; done
# DXVK and the warm-up module: prebuilt (make dxvk-win64 / make dxvk/d3d11warm.dll need MinGW and meson)
mkdir -p dxvk
[[ -d prebuilt/dxvk ]] && cp prebuilt/dxvk/*.dll dxvk/
for f in dxgi d3d11 d3d11warm; do [[ -f "dxvk/$f.dll" ]] || die "dxvk/$f.dll is missing"; done
touch dxvk/*.dll   # newer than nothing make would rebuild them from

step 4 "Translating the game's code to C (about 240,000 functions)"
make -s gen
make -s gen-unityplayer gen-gameassembly
make -s gen-plugins

step 5 "Compiling (this takes 15 to 40 minutes)"
make -s -j"$(sysctl -n hw.ncpu)" boot

step 6 "Packaging the app"
# The KosmicKrisp Vulkan driver: prebuilt in the installer (prebuilt/kosmickrisp), or built from Mesa source with
# `make kosmickrisp` (needs Homebrew's llvm, libclc and spirv-llvm-translator).
if [[ -d "$ROOT/prebuilt/kosmickrisp" ]]; then
    rm -rf build/kosmickrisp && cp -R "$ROOT/prebuilt/kosmickrisp" build/kosmickrisp
elif [[ ! -d build/kosmickrisp ]]; then
    die "no KosmicKrisp: run make kosmickrisp"
fi
make -s app
# remember the game folder, so the app does not have to ask
mkdir -p "$HOME/Library/Application Support/oriwotw-recomp"
printf '%s\n' "$GAME" > "$HOME/Library/Application Support/oriwotw-recomp/game-dir.txt"
APP="$(ls -d "$ROOT"/build/*.app | head -1)"
echo "Built: $APP"

step 7 "Compiling the shaders (5 to 15 minutes: every combination the game is known to draw)"
if [[ "${WOTW_SKIP_SHADERS:-0}" == 1 ]]; then
    echo "    skipped (WOTW_SKIP_SHADERS=1): the game compiles shaders as it goes"
else
    "$ROOT/scripts/compile_shaders.sh" "$APP" "$GAME"
fi
