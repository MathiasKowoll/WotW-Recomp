# WotW-Recomp

Ori and the Will of the Wisps for the Mac, running natively on Apple silicon.

The game is a Windows program (Unity 2018.4, its C# compiled to C++ by IL2CPP). This project is a static
recompilation, built on [Recomp-Framework](https://github.com/MathiasKowoll/Recomp-Framework): the game's own code
(`UnityPlayer.dll`, `GameAssembly.dll`, the Wwise sound engine and its plugins) is translated to C and compiled for
arm64. Direct3D 11 goes through DXVK, translated the same way, to Vulkan on Metal (KosmicKrisp). No Wine, no CrossOver,
no x86 emulation at run time.

**Nothing of the game is here.** Not its code, not the C generated from it, not its shaders. You build the port on
your Mac from your own copy.

## What you need

- An Apple silicon Mac with macOS 26 or later.
- The **Windows** version of the game from Steam (app 1057090), installed anywhere: with
  [NotProton](https://github.com/MathiasKowoll/NotProton) in Mac Steam, in a CrossOver bottle or on an external disk.
- Apple's command line tools (`xcode-select --install`), about 10 GB of free disk space for the build, and an
  internet connection the first time.

## Install

Download `WotW-Recomp-macOS.dmg` from [Releases](https://github.com/MathiasKowoll/WotW-Recomp/releases), open it and
run **Install WotW Recomp**. The DMG is not notarized by Apple yet, so macOS refuses to open the installer the first
time. Either allow it in System Settings › Privacy & Security (Open Anyway), or clear the download's quarantine before
opening the DMG: `xattr -d com.apple.quarantine ~/Downloads/WotW-Recomp-macOS.dmg`.

The installer asks:

- **where to install** the app;
- **components:** a Desktop shortcut; *Add to Steam Library*, a separate Steam entry for the app; and *Steam Play:
  NSR*, for NotProton users. With NSR, the Play button on the game's own Steam entry starts this port, and saves go to
  the folder Steam Cloud syncs with the Windows version, so progress carries over both ways. After installing, choose
  NightSight Recomp (NSR) under the game's Properties › Compatibility;
- **where your copy of the game is.** It finds Mac Steam libraries and CrossOver bottles by itself.

Then it builds the app on your Mac, in seven steps: translating about 240,000 functions, compiling them (15 to 40
minutes), and compiling the game's shaders (5 to 15 minutes, see below). Setup asks before it quits a running copy of
the game or Steam. Run the installer again to update or uninstall.

## Shaders

Metal compiles a pipeline the first time a combination of shaders and render state is drawn, which takes 150 to
700 ms: on its own, the game stutters every time something new comes on screen. Three things prevent that:

- **At install**, `scripts/compile_shaders.sh` compiles every combination in `plan/wotw-plan.txt` (about 3,200,
  recorded while playing this port: shader names and state only, no shader code). The shaders themselves are read out
  of your copy of the game by the extractor of macprotips'
  [Ori Shader Warmer](https://github.com/macprotips/ori-shader-warmer), downloaded at install time and checked by its
  SHA-256 (nothing of it ships here).
- **While playing**, DXVK compiles pipelines it has not seen before on background threads (patch
  `0002-async-pipelines` in the framework). The game skips those draws until they are ready, a few frames at most,
  instead of stopping.
- **At every start**, the pipelines of earlier sessions are recreated from Metal's cache in about half a second.
  New combinations are also recorded (`warm-plan.txt` in the app's C: drive). Running `scripts/compile_shaders.sh`
  again adds them ahead of play.

## State

Playable, with sound, through the prologue and the first areas (so far tested no further). On an M4 Max it runs at
about 80 to 110 frames a second at the display's full resolution.

Known issues:
- The logo videos at start are not shown (no Media Foundation yet). The game skips them itself.
- Quitting can take up to 20 seconds. The game's IL2CPP shutdown waits for its garbage collector's finalizer thread,
  which never finishes, so the port ends the process 20 s after quitting starts.
- Some areas drop below 60 fps.

## Building from the sources

```sh
git clone https://github.com/MathiasKowoll/Recomp-Framework.git -b wotw-port Recomp-Framework-wotw
git clone https://github.com/MathiasKowoll/WotW-Recomp.git
cd WotW-Recomp
scripts/build.sh "/path/to/steamapps/common/Ori and the Will of the Wisps"
```

`scripts/build.sh` is what the installer runs. For development, the Makefile's header and `NOTES.md` explain how
`build/boot` is built from links to the game's files. `./play.sh` runs it against your copy, and `./try.sh` compiles the
shaders first, then reports the stutters it still saw. `setup/macos/build_installer.sh` makes the DMG.

## How it is put together

- `Makefile`: the translated modules and where each is rebased; DXVK cross-built with MinGW and translated.
- `game.c`: the game's settings for the runtime (window, cursors, environment defaults, quit deadline).
- `quit.c`: native replacements that let the game quit (`native_*.txt` list them).
- `cloud_ori.c`: saves in the Steam Cloud folder when started through NSR.
- `tools/d3d11warm`: the shader warm-up, a small Windows DLL translated like DXVK and run inside the app.
- `setup/macos`: the installer (after [DOOM-Recomp](https://github.com/NightSightProductions/DOOM-Recomp)'s, MIT).

## Licence

GPL-3.0-or-later (see `LICENSE`). It covers these sources only: the game belongs to Moon Studios and Xbox Game
Studios, and none of it is distributed here. The DMG also carries DXVK (zlib) and KosmicKrisp from Mesa (MIT), each
with its licence.
