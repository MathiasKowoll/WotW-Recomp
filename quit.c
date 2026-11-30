// Ori and the Will of the Wisps: quitting.
//
// 1. Quitting must not wait forever for a video that failed to open.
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
#include "rt.h"

#define VIDEO_REMOVE_RETURN 0x160a9e7afull   // the instruction after `call *0x108(%rax)` in the manager's removal

void wotw_video_is_prepared(CPU *c) {
    const uint8_t *video = (const uint8_t *)(uintptr_t)c->rcx;
    uint64_t ret = *(const uint64_t *)(uintptr_t)c->rsp;
    int prepared = video[0x7c];
    if (!prepared && ret == VIDEO_REMOVE_RETURN && *(const uint32_t *)(video + 0x170) == 2) prepared = 1;
    c->rax = (uint32_t)prepared;
}

// 2. Quitting from the game's own menu must end the process too. However the game quits (its menu, the window's close
// button, Cmd-Q), Unity shuts IL2CPP down, whose shutdown waits for its GC finalizer thread; that thread is never told
// to stop here (not yet understood), so the process stayed running without a window. The window's close and
// PostQuitMessage start the runtime's quit deadline (rt_game.quit_timeout); the game's menu sends neither, so the
// deadline also starts here, at il2cpp_shutdown (GameAssembly export 0x180277920, rebased to 0x162277920), which then
// runs as before.
void F_162277920__orig(CPU *c);
void wotw_il2cpp_shutdown(CPU *c) {
    rt_log("[quit] the game is shutting IL2CPP down\n");
    rt_quit_started("il2cpp_shutdown");
    F_162277920__orig(c);
    c->rsp -= 8;   // the original did the `ret`, which the native wrapper does again
}
