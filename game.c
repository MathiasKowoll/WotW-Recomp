// Ori and the Will of the Wisps: settings for Recomp-Framework (see runtime/game.h).
#include "game.h"

// PlayerSettings.gpuSkinning (the byte after macAppStoreCategory) off: on D3D11 Unity skins with stream output,
// which KosmicKrisp does not have (no VK_EXT_transform_feedback), so Ori and every skinned character were not drawn.
// Unity then skins on the CPU.
static const RtFilePatch file_patches[] = {
    { "oriwotw_Data/globalgamemanagers", "public.app-category.games", 1, 0, 0x01, 0x00, "PlayerSettings.gpuSkinning off" },
    { 0 }
};

// DXVK, for the app as for play.sh (the environment can override each):
//   - no log files (DXVK writes them into the game's folder otherwise);
//   - the pipeline recorder on: the combinations this player meets go to %LOCALAPPDATA%\dxvk\warm-plan.txt, which
//     scripts/compile_shaders.sh compiles ahead of the next session;
//   - at most 8 pipelines compiled at once: new pipelines are compiled beside the game (patches/dxvk/0002) and what
//     uses them is not drawn until they are ready. 16 (DXVK's default here) took the CPU from the game, which dropped
//     frames; 4 left the ground missing for seconds in a new area. 8 is between the two.
static const char *const env_defaults[] = {
    "DXVK_LOG_PATH=none",
    "DXVK_WARM_RECORD=1",
    "DXVK_CONFIG=dxvk.numCompilerThreads = 8",
    0
};

const RtGame rt_game = {
    .name = "Ori and the Will of the Wisps",
    .exe = "oriwotw.exe",
    .win_dir = "C:\\Games\\Ori and the Will of the Wisps",
    .data_name = "oriwotw-recomp",
    .log_name = "OriWotW-recomp",
    .env_prefix = "WOTW",
    .steam_folder = "Ori and the Will of the Wisps",
    .steam_app_id = 1057090,
    .relaunch_prefix = "oriwotw",
    .computer_name = "MAC",
    .windows_env = 1,
    .win32_cursors = 1,                        // Unity hides the cursor with SetCursor(NULL) in play
    .quit_timeout = 20,                        // the game's IL2CPP shutdown can wait forever on its GC finalizer thread
    .env_defaults = env_defaults,
    .file_patches = file_patches,              // Unity keeps its player log and preferences under %USERPROFILE%\AppData\LocalLow
};
