// Steam Cloud saves shared with the Windows version (after DOOM-Recomp's cloud_doom.c, MIT).
//
// Ori and the Will of the Wisps syncs its saves with Steam Auto-Cloud from Windows' %LOCALAPPDATA%\Ori and the Will of
// The Wisps (saveFile<N>.uberstate, their _bkup<M> copies, settings.bin, key and button remaps). Steam for Mac resolves
// that root, for a game started through a compatibility tool whose name contains "proton", into the tool's prefix:
//   <library>/steamapps/compatdata/1057090/pfx/drive_c/users/steamuser/AppData/Local/Ori and the Will of The Wisps
// and syncs it there before launch and after exit, in both directions. NSR (framework/tools/nsr.py, tool ID
// "nsr_proton") is such a tool. When the game is registered with NSR, the guest's
// C:\users\Player\AppData\Local\Ori and the Will of The Wisps is a link into that prefix, so the game reads and writes
// the very files Steam syncs with Windows. Without NSR nothing changes: saves stay in the app's folder.
//
// The first time, the app's earlier saves are merged in file by file: the newer file wins, a Steam file replaced by a
// newer Mac one is kept in "Ori and the Will of The Wisps.steam-<date>", and the app's earlier folder is kept as
// "Ori and the Will of The Wisps.local-<date>". Nothing is deleted. WOTW_LOCAL_SAVES=1 keeps saves in the app's folder.
#include <copyfile.h>
#include <crt_externs.h>
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include "game.h"
#include "rt.h"

#define SAVE_DIR "Ori and the Will of The Wisps"

// The constructor runs before boot points stderr at the log, so its messages wait here and are written a moment later.
static char msgs[8192];
static void say(const char *fmt, ...) {
    size_t n = strlen(msgs);
    va_list ap; va_start(ap, fmt); vsnprintf(msgs + n, sizeof msgs - n, fmt, ap); va_end(ap);
}
static void *log_later(void *p) { (void)p; sleep(3); if (*msgs) rt_log("%s", msgs); return NULL; }

static void mkdir_p(const char *path) {
    char t[PATH_MAX]; snprintf(t, sizeof t, "%s", path);
    for (char *p = t + 1; *p; p++) if (*p == '/') { *p = 0; mkdir(t, 0755); *p = '/'; }
    mkdir(t, 0755);
}
static int is_dir(const char *p) { struct stat st; return stat(p, &st) == 0 && S_ISDIR(st.st_mode); }
static int exists(const char *p) { struct stat st; return lstat(p, &st) == 0; }

// Merge the app's earlier save folder into Steam's, file by file: the newer one wins.
static void merge_local(const char *local, const char *steam, const char *backup) {
    DIR *d = opendir(local); if (!d) return;
    struct dirent *e;
    while ((e = readdir(d))) {
        if (e->d_name[0] == '.') continue;
        char lp[PATH_MAX], sp[PATH_MAX]; struct stat ls, ss;
        snprintf(lp, sizeof lp, "%s/%s", local, e->d_name);
        snprintf(sp, sizeof sp, "%s/%s", steam, e->d_name);
        if (lstat(lp, &ls) || !S_ISREG(ls.st_mode)) continue;
        int have = lstat(sp, &ss) == 0;
        if (have && ss.st_mtime >= ls.st_mtime) { say("[cloud] %s: Steam's file is as new or newer, kept\n", e->d_name); continue; }
        if (have) {
            char bp[PATH_MAX]; snprintf(bp, sizeof bp, "%s/%s", backup, e->d_name);
            mkdir_p(backup);
            if (copyfile(sp, bp, NULL, COPYFILE_ALL)) { say("[cloud] %s: could not back up Steam's file, kept it\n", e->d_name); continue; }
        }
        // copy beside the file first, then swap, so an interrupted run never leaves a half-copied save in its place
        char inc[PATH_MAX + 16]; snprintf(inc, sizeof inc, "%s/.%s.incoming", steam, e->d_name);
        if (copyfile(lp, inc, NULL, COPYFILE_ALL) || rename(inc, sp)) { say("[cloud] %s: could not copy the Mac file (%s)\n", e->d_name, strerror(errno)); unlink(inc); continue; }
        say("[cloud] %s: the Mac file is newer, now in Steam Cloud%s\n", e->d_name, have ? " (Steam's kept as a backup)" : "");
    }
    closedir(d);
}

// the game is registered with NSR (in its games.conf), or this launch came through a compatibility tool
static int nsr_in_use(const char *home) {
    if (getenv("STEAM_COMPAT_DATA_PATH")) return 1;
    char p[PATH_MAX], line[4096], id[16];
    snprintf(p, sizeof p, "%s/Library/Application Support/Steam/compatibilitytools.d/nsr_proton/games.conf", home);
    snprintf(id, sizeof id, "%u\t", rt_game.steam_app_id);
    FILE *f = fopen(p, "r"); if (!f) return 0;
    int found = 0;
    while (!found && fgets(line, sizeof line, f)) found = !strncmp(line, id, strlen(id));
    fclose(f); return found;
}

// The game's compatdata folder, in the Steam library that holds the game:
//   1. STEAM_COMPAT_DATA_PATH, which Steam sets for a compatibility tool (a launch from Steam);
//   2. next to the game folder: a development launch's own argument (boot orig.exe <game dir>), else the folder the app
//      remembered (<data>/game-dir.txt, <library>/steamapps/common/<game>);
//   3. the default library.
static int compat_from(const char *game_dir, char *out, size_t n) {
    char g[PATH_MAX]; snprintf(g, sizeof g, "%s", game_dir);
    char *common = strstr(g, "/steamapps/common/");
    if (!common) return 0;
    *common = 0;
    snprintf(out, n, "%s/steamapps/compatdata/%u", g, rt_game.steam_app_id);
    return is_dir(out);
}
static void compat_data(const char *home, const char *data, char *out, size_t n) {
    const char *env = getenv("STEAM_COMPAT_DATA_PATH");
    if (env && *env) { snprintf(out, n, "%s", env); return; }
    int argc = *_NSGetArgc(); char **argv = *_NSGetArgv();
    if (argc >= 3 && argv[1][0] != '-' && argv[1][0] != '+' && compat_from(argv[2], out, n)) return;
    char p[PATH_MAX], line[PATH_MAX];
    snprintf(p, sizeof p, "%s/game-dir.txt", data);
    FILE *f = fopen(p, "r");
    if (f) {
        int ok = fgets(line, sizeof line, f) != NULL; fclose(f);
        line[strcspn(line, "\n")] = 0;
        if (ok && compat_from(line, out, n)) return;
    }
    snprintf(out, n, "%s/Library/Application Support/Steam/steamapps/compatdata/%u", home, rt_game.steam_app_id);
}

static void setup(void) {
    const char *home = getenv("HOME");
    const char *local = rt_game_env("LOCAL_SAVES");
    if (!home) return;
    if (local && *local && strcmp(local, "0")) { say("[cloud] WOTW_LOCAL_SAVES: saves stay in the app's folder\n"); return; }
    if (!nsr_in_use(home)) return;

    // the guest's C:\users\Player\AppData\Local, under the data folder exactly as runtime/files.c maps drive C:
    char data[PATH_MAX], appdata[PATH_MAX], link[PATH_MAX], cdata[PATH_MAX], target[PATH_MAX];
    const char *dd = rt_game_env("DATA_DIR");
    if (dd && *dd) snprintf(data, sizeof data, "%s", dd);
    else snprintf(data, sizeof data, "%s/Library/Application Support/%s", home, rt_game.data_name);
    snprintf(appdata, sizeof appdata, "%s/c/users/Player/AppData/Local", data);
    snprintf(link, sizeof link, "%s/" SAVE_DIR, appdata);
    compat_data(home, data, cdata, sizeof cdata);
    snprintf(target, sizeof target, "%s/pfx/drive_c/users/steamuser/AppData/Local/" SAVE_DIR, cdata);
    mkdir_p(target);
    mkdir_p(appdata);
    char stamp[32]; time_t now = time(NULL); strftime(stamp, sizeof stamp, "%Y%m%d-%H%M%S", localtime(&now));

    struct stat st;
    if (lstat(link, &st) == 0) {
        if (S_ISLNK(st.st_mode)) {
            char cur[PATH_MAX]; ssize_t r = readlink(link, cur, sizeof cur - 1);
            if (r > 0) { cur[r] = 0; if (!strcmp(cur, target)) goto linked; }
            unlink(link);   // an older target (the game moved to another library): Steam's copy there is the same saves
        } else {
            // the app's earlier saves: merge them into Steam's folder, then keep the folder as it was
            char backup[PATH_MAX + 64]; snprintf(backup, sizeof backup, "%s.steam-%s", link, stamp);
            merge_local(link, target, backup);
            char keep[PATH_MAX + 64]; snprintf(keep, sizeof keep, "%s.local-%s", link, stamp);
            if (rename(link, keep)) { say("[cloud] could not move %s aside (%s): saves stay local\n", link, strerror(errno)); return; }
            say("[cloud] earlier saves kept in %s\n", keep);
        }
    }
    if (symlink(target, link)) { say("[cloud] could not link %s (%s): saves stay local\n", link, strerror(errno)); return; }
linked:
    say("[cloud] saves: Steam Cloud, shared with Windows (%s)\n", target);
    // The runtime re-executes itself once at startup, so the merge usually happens in the first pass, whose messages
    // are never logged: list the kept folders every time instead.
    DIR *d = opendir(appdata);
    if (d) {
        struct dirent *e;
        size_t k = strlen(SAVE_DIR ".");
        while ((e = readdir(d))) if (!strncmp(e->d_name, SAVE_DIR ".", k))
            say("[cloud] %s saves kept in %s/%s\n", e->d_name[k] == 'l' ? "earlier Mac" : "replaced Steam", appdata, e->d_name);
        closedir(d);
    }
}

__attribute__((constructor)) static void ori_cloud_init(void) {
    setup();
    if (*msgs) { pthread_t t; if (!pthread_create(&t, NULL, log_later, NULL)) pthread_detach(t); }
}
