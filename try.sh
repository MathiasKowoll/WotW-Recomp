#!/bin/zsh
# A quick test of the shader warm-up: compiles every recorded combination (scripts/compile_shaders.sh), then starts
# the game (play.sh, which keeps recording new ones). When you quit the game, it says how many pipelines still had
# to be compiled while you played and how many seconds had a slow frame.
cd "$(dirname "$0")"
# the game folder: ORI_GAME, or the one build.sh (or the installer) recorded
G="${ORI_GAME:-$(cat "$HOME/Library/Application Support/oriwotw-recomp/game-dir.txt" 2>/dev/null)}"
[[ -d "$G" ]] || { echo "set ORI_GAME to the game's folder (steamapps/common/Ori and the Will of the Wisps)"; exit 1; }
pgrep -f "build/boot orig.exe" >/dev/null && { echo "the game is already running: quit it first"; exit 1; }
echo "== compiling the recorded shader combinations"
scripts/compile_shaders.sh build/boot "$G" | grep -v '^==> shaders' || exit 1
echo "== starting the game: play, then quit it (Cmd-Q)"
SIG="$PWD/runs/try-sig.txt"; mkdir -p runs; : > "$SIG"
RT_VK_SIG="$SIG" ./play.sh "$@"
echo
echo "== result"
# Pipelines are compiled beside the game (DXVK's async patch), so a slow compile is no longer a stutter by itself:
# what shows is the frame time. Each [fps] line covers about a second of play.
awk '{ n++; if ($1 > 50) slow++ } END { printf "pipelines created while playing: %d, of them compiled from scratch (over 50 ms): %d\n", n, slow }' "$SIG"
grep '\[fps\]' runs/run.rt.log | awk '{ w = $8 + 0; n++; if (w > 100) big++; else if (w > 50) small++ }
     END { printf "seconds of play: %d; with a frame over 100 ms (a visible hitch): %d; with one of 50-100 ms: %d\n", n, big, small }'
