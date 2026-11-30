#!/bin/bash
#
# Compiles every pipeline combination of Ori and the Will of the Wisps into the app's shader caches, so the game
# does not stop to compile shaders while it is played.
#
# A D3D11 game does not declare its shader/state combinations; the driver (KosmicKrisp, on Metal) learns each one
# when it is first drawn and compiles it then (150-700 ms each: a stutter). This script draws them all once, ahead
# of play, inside the app itself (its d3d11warm module, run instead of the game), so the compiled Metal functions
# land in the app's own caches. The combinations come from:
#   - plan/wotw-plan.txt, recorded from this port by DXVK's pipeline recorder (DXVK_WARM_RECORD: shader names and
#     state only, no game code), shipped with the project;
#   - the player's own recording, %LOCALAPPDATA%\dxvk\warm-plan.txt in the app's C: drive (play.sh records).
# The shaders themselves are read out of YOUR copy of the game by the extractor of macprotips' Ori Shader Warmer
# (github.com/macprotips/ori-shader-warmer), fetched once and checked by SHA-256; nothing of it ships with this
# project (it has no licence).
#
# Usage: scripts/compile_shaders.sh <the app, or a binary such as build/boot> <the game folder>
# Progress lines: "==> shaders <done> <total>". It can be run again at any time (after a new recording, a macOS
# update, or a game update).

set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TARGET="${1:?usage: compile_shaders.sh <app or binary> <game folder>}"
GAME="${2:?usage: compile_shaders.sh <app or binary> <game folder>}"
die() { echo "error: $*" >&2; exit 1; }

TOOLS_URL="https://github.com/macprotips/ori-shader-warmer/releases/download/v1.1/Ori-Shader-Warmer.zip"
TOOLS_SHA256="dd23eab5741baf9b5f1136a53c238f90bcb2ae7d9a0ba1ffe4e73697bada2fd2"
STORE="$HOME/Library/Caches/oriwotw-recomp/ori-shader-warmer-${TOOLS_SHA256:0:12}"
# The app reads files through its virtual C: drive (~/Library/Application Support/oriwotw-recomp/c)
DATA="${WOTW_DATA_DIR:-$HOME/Library/Application Support/oriwotw-recomp}"
WORK="$DATA/c/warm"
RECORDED="$DATA/c/users/Player/AppData/Local/dxvk/warm-plan.txt"
if [[ -d "$TARGET" ]]; then BIN="$TARGET/Contents/MacOS/$(defaults read "$TARGET/Contents/Info" CFBundleExecutable)"; else BIN="$TARGET"; fi
[[ -x "$BIN" ]] || die "nothing to run at $TARGET"
pgrep -f "$(basename "$BIN") .*oriwotw" >/dev/null && die "the game is running: quit it first"

if [[ ! -x "$STORE/extract" ]]; then
    echo "    fetching the shader extractor (7 MB, once) from github.com/macprotips/ori-shader-warmer"
    tmp="$(mktemp -d)"
    curl -fsSL --retry 2 -o "$tmp/tools.zip" "$TOOLS_URL" || die "could not download it; check the connection"
    got="$(shasum -a 256 "$tmp/tools.zip" | cut -d' ' -f1)"
    [[ "$got" == "$TOOLS_SHA256" ]] || die "the download is not the expected file (SHA-256 $got)"
    ditto -x -k "$tmp/tools.zip" "$tmp/x"
    res="$(find "$tmp/x" -maxdepth 4 -type d -name Resources -path '*.app/Contents/*' | head -1)"
    [[ -n "$res" && -f "$res/extract" ]] || die "the download does not hold the extractor"
    mkdir -p "$STORE"
    cp "$res/extract" "$STORE/"
    chmod 755 "$STORE/extract"
    rm -rf "$tmp"
fi

mkdir -p "$WORK"
echo "    reading the shaders out of your copy of the game"
if [[ ! -s "$WORK/dxbc.stamp" || "$(cat "$WORK/dxbc.stamp")" != "$(stat -f %m "$GAME/oriwotw_Data/globalgamemanagers")" ]]; then
    rm -rf "$WORK/dxbc"; mkdir -p "$WORK/dxbc"
    "$STORE/extract" "$GAME" "$WORK/dxbc" > "$WORK/extract.out" 2>&1 || die "could not read the game's files (if macOS asked for access to the disk the game is on, allow it)"
    stat -f %m "$GAME/oriwotw_Data/globalgamemanagers" > "$WORK/dxbc.stamp"
fi

# the combinations: the project's list and this player's recording, each line once
: > "$WORK/plan.txt"
[[ -f "$ROOT/plan/wotw-plan.txt" ]] && cat "$ROOT/plan/wotw-plan.txt" >> "$WORK/plan.txt"
[[ -f "$RECORDED" ]] && cat "$RECORDED" >> "$WORK/plan.txt"
awk '!seen[$0]++' "$WORK/plan.txt" > "$WORK/plan-here.txt"
total=$(wc -l < "$WORK/plan-here.txt" | tr -d ' ')
(( total > 0 )) || { echo "    no combinations recorded yet: play once with play.sh (it records them)"; exit 0; }
echo "    $(ls "$WORK/dxbc" | wc -l | tr -d ' ') shaders, $total combinations"

echo "    compiling: the Mac works hard meanwhile"
threads=$(sysctl -n hw.ncpu)
# RT_VK_WARM=0, DXVK_WARM_RECORD=0: neither the app's list of Vulkan pipelines nor the player's recording takes
# the warm-up's own draws
RT_VK_WARM=0 DXVK_WARM_RECORD=0 RT_RUN_MODULE="d3d11warm!WarmMain C:\\warm\\dxbc C:\\warm\\plan-here.txt $threads" DXVK_LOG_PATH=none \
    "$BIN" "$GAME/oriwotw.exe" "$GAME" 2>/dev/null | while read -r tag done all rest; do
        if [[ "$tag" == "RT-PROGRESS" ]]; then echo "==> shaders $done $all"; fi
        if [[ "$tag" == "d3d11warm:" ]]; then echo "    d3d11warm: $done $all $rest"; fi
    done || true
status=${PIPESTATUS[0]}
[[ $status -eq 0 ]] || die "compiling the shaders stopped (status $status); the game still works and compiles what is missing as it goes"
date +%s > "$DATA/shaders-compiled.txt"
echo "    done"
