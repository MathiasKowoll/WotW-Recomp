#!/bin/bash
#
# Compiles every pipeline combination of Ori and the Will of the Wisps into the app's shader caches, so the game
# does not stop to compile shaders while it is played.
#
# A D3D11 game does not declare its shader/state combinations; the driver (KosmicKrisp, on Metal) learns each one
# when it is first drawn and compiles it then (150-700 ms each: a stutter). This script draws them all once, ahead
# of play, inside the app itself (its d3d11warm module, run instead of the game), so the compiled Metal functions
# land in the app's own caches:
#   1. macprotips' Ori Shader Warmer (github.com/macprotips/ori-shader-warmer) is fetched once: its list of about
#      90,000 combinations recorded from the whole game, and its tool that reads the game's shaders out of its files.
#      Nothing of it ships with this project (it has no licence); it is downloaded on this Mac, checked by SHA-256.
#   2. The shaders are read out of YOUR copy of the game.
#   3. The app compiles the list on every core (Metal's compiler service does the work).
#
# Usage: scripts/compile_shaders.sh <the app> <the game folder>
# Progress lines: "==> shaders <done> <total>". Takes about 30 to 60 minutes; it can be run again at any time.

set -euo pipefail
APP="${1:?usage: compile_shaders.sh <app> <game folder>}"
GAME="${2:?usage: compile_shaders.sh <app> <game folder>}"
die() { echo "error: $*" >&2; exit 1; }

TOOLS_URL="https://github.com/macprotips/ori-shader-warmer/releases/download/v1.1/Ori-Shader-Warmer.zip"
TOOLS_SHA256="dd23eab5741baf9b5f1136a53c238f90bcb2ae7d9a0ba1ffe4e73697bada2fd2"
STORE="$HOME/Library/Caches/oriwotw-recomp/ori-shader-warmer-${TOOLS_SHA256:0:12}"
# The app reads files through its virtual C: drive (~/Library/Application Support/oriwotw-recomp/c)
DATA="${WOTW_DATA_DIR:-$HOME/Library/Application Support/oriwotw-recomp}"
WORK="$DATA/c/warm"
BIN="$APP/Contents/MacOS/$(defaults read "$APP/Contents/Info" CFBundleExecutable)"
[[ -x "$BIN" ]] || die "no app at $APP"
pgrep -f "$BIN" >/dev/null && die "the game is running: quit it first"

if [[ ! -x "$STORE/extract" || ! -s "$STORE/plan.txt.gz" ]]; then
    echo "    fetching the list of combinations (7 MB, once) from github.com/macprotips/ori-shader-warmer"
    tmp="$(mktemp -d)"
    curl -fsSL --retry 2 -o "$tmp/tools.zip" "$TOOLS_URL" || die "could not download it; check the connection"
    got="$(shasum -a 256 "$tmp/tools.zip" | cut -d' ' -f1)"
    [[ "$got" == "$TOOLS_SHA256" ]] || die "the download is not the expected file (SHA-256 $got)"
    ditto -x -k "$tmp/tools.zip" "$tmp/x"
    res="$(find "$tmp/x" -maxdepth 4 -type d -name Resources -path '*.app/Contents/*' | head -1)"
    [[ -n "$res" && -f "$res/extract" && -f "$res/plan.txt.gz" ]] || die "the download does not hold the expected files"
    mkdir -p "$STORE"
    cp "$res/extract" "$res/plan.txt.gz" "$STORE/"
    chmod 755 "$STORE/extract"
    rm -rf "$tmp"
fi

echo "    reading the shaders out of your copy of the game"
rm -rf "$WORK"
mkdir -p "$WORK/dxbc"
"$STORE/extract" "$GAME" "$WORK/dxbc" > "$WORK/extract.out" 2>&1 || die "could not read the game's files (if macOS asked for access to the disk the game is on, allow it)"
gunzip -c "$STORE/plan.txt.gz" > "$WORK/plan.txt"
# Lines whose shaders this copy has; a game version the list was not made for has few.
ls "$WORK/dxbc" | sed 's/\.dxbc$//' > "$WORK/have.txt"
awk 'NR == FNR { have[$1] = 1; next } ($1 in have) && ($2 == "-" || ($2 in have))' "$WORK/have.txt" "$WORK/plan.txt" > "$WORK/plan-here.txt"
total=$(wc -l < "$WORK/plan-here.txt" | tr -d ' '); listed=$(wc -l < "$WORK/plan.txt" | tr -d ' ')
(( total * 10 >= listed * 9 )) || die "this version of the game is not the one the list was recorded from ($total of $listed combinations)"
echo "    $(wc -l < "$WORK/have.txt" | tr -d ' ') shaders, $total combinations"

echo "    compiling: the Mac works hard meanwhile"
threads=$(sysctl -n hw.ncpu)
# RT_VK_WARM=0: the app's own list of pipelines is not written for these (it would hold them all a second time)
RT_VK_WARM=0 RT_RUN_MODULE="d3d11warm!WarmMain C:\\warm\\dxbc C:\\warm\\plan-here.txt $threads" DXVK_LOG_PATH=none \
    "$BIN" "$GAME/oriwotw.exe" "$GAME" 2>/dev/null | while read -r tag done all rest; do
        [[ "$tag" == "RT-PROGRESS" ]] && echo "==> shaders $done $all"
        [[ "$tag" == "d3d11warm:" ]] && echo "    d3d11warm: $done $all $rest"
    done
status=${PIPESTATUS[0]}
rm -rf "$WORK"
[[ $status -eq 0 ]] || die "compiling the shaders stopped (status $status); the game still works and compiles what is missing as it goes"
date +%s > "$DATA/shaders-compiled.txt"
echo "    done"
