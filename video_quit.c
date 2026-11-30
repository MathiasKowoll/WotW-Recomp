// Ori and the Will of the Wisps: quitting must not wait forever for a video that failed to open.
//
// The game's videos (the studio logos) go through Unity's VideoPlayer, which decodes with Media Foundation. The
// runtime has no Media Foundation yet, so opening a clip fails: the video object is left in its error state
// (+0x170 == 2) and never becomes "prepared" (+0x7c == 0). When the game quits, Unity's video manager destroys its
// videos in a loop that defers any video not yet prepared (an asynchronous prepare could still be running) and
// tries again until none is left: with the failed one it never ends, and the process stays at 100% CPU after the
// window closes.
//
// The video object's "is prepared" method (UnityPlayer 0x180a9a8f0, rebased to 0x160a9a8f0: `movzbl 0x7c(%rcx),
// %eax; ret`) is replaced here. Called from the manager's removal (the call returns to 0x160a9e7af), a video in its
// error state counts as prepared, since no prepare is running for it; every other caller gets the original answer,
// so playback code never takes a failed video for a playable one. On Windows the videos open and this never matters.
#include <stdint.h>
#include "cpu.h"

#define VIDEO_REMOVE_RETURN 0x160a9e7afull   // the instruction after `call *0x108(%rax)` in the manager's removal

void wotw_video_is_prepared(CPU *c) {
    const uint8_t *video = (const uint8_t *)(uintptr_t)c->rcx;
    uint64_t ret = *(const uint64_t *)(uintptr_t)c->rsp;
    int prepared = video[0x7c];
    if (!prepared && ret == VIDEO_REMOVE_RETURN && *(const uint32_t *)(video + 0x170) == 2) prepared = 1;
    c->rax = (uint32_t)prepared;
}
