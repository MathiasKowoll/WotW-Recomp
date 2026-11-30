#!/bin/zsh
# Play: start the port against the Steam copy with no time limit and the frame rate in the runtime log
# (~/Library/Logs/OriWotW-recomp.log). Extra arguments go to the game. Close the window (or Cmd-Q) to quit.
cd "$(dirname "$0")"
export RT_FPS=${RT_FPS:-1}
# DXVK's pipeline recorder: every new shader/state combination goes to the warm-up list
# (C:\users\Player\AppData\Local\dxvk\warm-plan.txt); scripts/compile_shaders.sh compiles it ahead of play
export DXVK_WARM_RECORD=${DXVK_WARM_RECORD:-1}
exec ./run.sh 86400 -force-d3d11 "$@"
