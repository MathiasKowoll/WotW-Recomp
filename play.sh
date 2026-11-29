#!/bin/zsh
# Play: start the port against the Steam copy with no time limit and the frame rate in the runtime log
# (~/Library/Logs/OriWotW-recomp.log). Extra arguments go to the game. Close the window (or Cmd-Q) to quit.
cd "$(dirname "$0")"
export RT_FPS=${RT_FPS:-1}
exec ./run.sh 86400 -force-d3d11 "$@"
