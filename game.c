// Ori and the Will of the Wisps: settings for Recomp-Framework (see runtime/game.h).
#include "game.h"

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
    .windows_env = 1,              // Unity keeps its player log and preferences under %USERPROFILE%\AppData\LocalLow
};
