#!/bin/zsh
# Start the port from the build folder against the Steam copy, for at most $1 seconds (default 90); extra arguments
# go to the game. Output: runs/<name>.out (stdout and stderr) and ~/Library/Logs/OriWotW-recomp.log (runtime log).
cd "$(dirname "$0")"
# the game folder: ORI_GAME, or the one build.sh (or the installer) recorded
G="${ORI_GAME:-$(cat "$HOME/Library/Application Support/oriwotw-recomp/game-dir.txt" 2>/dev/null)}"
[[ -d "$G" ]] || { echo "set ORI_GAME to the game's folder (steamapps/common/Ori and the Will of the Wisps)"; exit 1; }
limit=${1:-90}; shift; name=${RUN_NAME:-run}
mkdir -p runs
export DXVK_LOG_PATH="${DXVK_LOG_PATH:-none}"   # DXVK writes its logs next to the exe otherwise: the Steam folder
export RT_MODULE_DIR="${RT_MODULE_DIR:-$PWD/dxvk}"   # DXVK d3d11.dll and dxgi.dll (make dxvk-win64)
build/boot orig.exe "$G" "$@" > runs/$name.out 2>&1 &
pid=$!; n=0
while kill -0 $pid 2>/dev/null && [ $n -lt $limit ]; do sleep 1; n=$((n+1)); done
if kill -0 $pid 2>/dev/null; then echo "still running after ${n}s: stopped"; kill $pid; sleep 2; kill -9 $pid 2>/dev/null; else wait $pid; echo "exit $? after ${n}s"; fi
cp ~/Library/Logs/OriWotW-recomp.log runs/$name.rt.log 2>/dev/null
