#!/bin/zsh
# A quick test of the shader warm-up: compiles every recorded combination (scripts/compile_shaders.sh), then starts
# the game (play.sh, which keeps recording new ones). When you quit the game, it says how many pipelines still had
# to be compiled while you played (each one a stutter) and how long they took.
cd "$(dirname "$0")"
G="/Volumes/Crucial X8/SteamLibraryCross/steamapps/common/Ori and the Will of the Wisps"
pgrep -f "build/boot orig.exe" >/dev/null && { echo "the game is already running: quit it first"; exit 1; }
echo "== compiling the recorded shader combinations"
scripts/compile_shaders.sh build/boot "$G" | grep -v '^==> shaders' || exit 1
echo "== starting the game: play, then quit it (Cmd-Q)"
SIG="$PWD/runs/try-sig.txt"; mkdir -p runs; : > "$SIG"
RT_VK_SIG="$SIG" ./play.sh "$@"
echo
echo "== result"
awk '{ n++; if ($1 > 50) { slow++; t += $1; if ($1 > w) w = $1 } }
     END { printf "pipelines created while playing: %d\ncompiled on the spot (over 50 ms, a stutter): %d", n, slow;
           if (slow) printf ", %.1f s in all, the longest %.0f ms", t / 1000, w; printf "\n" }' "$SIG"
grep '\[fps\]' runs/run.rt.log | tail -5
