# Ori and the Will of the Wisps on Recomp-Framework: working notes

Framework: the fork's branch `wotw-port`, worktree `../Recomp-Framework-wotw`. Study: FEASIBILITY.md (in
`~/Development/Vp9/session-work/wotw-port`).

## Running
`make dxvk-win64` cross-builds DXVK (MinGW) into dxvk/; `make gen-dxgi gen-d3d11` translates it. `make kosmickrisp`
builds the Vulkan driver into build/kosmickrisp (the recipe copies the loader from /usr/local, which this Mac does not
have: copy /opt/homebrew/lib/libvulkan.1.dylib there by hand and write kosmickrisp_icd.json; the driver links
Homebrew's SPIRV-Tools dylibs, fine for a dev build, not for a package).
`./run.sh <seconds> -force-d3d11 -logFile -` starts the game with graphics; `-batchmode -nographics` without.
`./run.sh <seconds> ...` starts `build/boot` against the Steam copy and stops it after
the given time. Unity's log goes to `runs/<RUN_NAME>.out`; the runtime's log is copied to `runs/<RUN_NAME>.rt.log`.
`RT_WATCHDOG=<s>` logs every guest thread's native and guest stack every s seconds (SIGUSR2 to each thread).
`RT_FIXED_LAYOUT=1` skips the runtime's re-exec (for a debugger).

## What was needed so far (framework changes on wotw-port)
- DLL segment 64 MB -> 256 MB (UnityPlayer 24 MB at 0x160000000, GameAssembly 77 MB at 0x162000000).
- Translator: psadbw (MMX), mpsadbw, ffree; exception-table funclets without .pdata (catch handlers, unwind
  actions) are function starts; the mid-instruction start filter decodes from the last kept start and drops a start
  inside a function's last instruction.
- Runtime: win_extra.c (~190 Windows functions: time, environment, locale, files, pipes, thread-pool waits, timer
  queues, completion ports, CryptoAPI hashes, BSTR, CommandLineToArgvW, shell32 DllGetVersion, stubs for HID / IME /
  certificates / waveIn); VirtualQuery from the real memory map (Boehm walks the whole address space); real
  SuspendThread / GetThreadContext for the GC (host registers and stack copied below the guest rsp);
  RtlCaptureContext fills the registers; RaiseException(0xE06D7363) dispatches as a C++ throw (GameAssembly links
  the MSVC runtime statically); LocalFree of a pointer that is no block's start is ignored (Unity frees argv + 1);
  SIGTRAP is reported; crash and watchdog reports show the native frame chain.

- Plugins: Wwise (AkSoundEngine + 10 effect DLLs) and XInputInterface translated as modules after GameAssembly;
  SetDllDirectory is honoured (Unity points it at oriwotw_Data\Plugins) for bare DLL names.
- shell32: DllGetVersion; FOLDERID_LocalAppDataLow (Unity's persistentDataPath).

## Where it stands
**First picture (2026-11-29):** D3D11 through DXVK 3.1.1 (third_party/dxvk) cross-built with MinGW as Windows DLLs
and translated as modules (dxgi at 0x167600000, d3d11 at 0x168600000); its Vulkan calls go to the runtime's
vulkan-1.dll on KosmicKrisp. The intro scene renders in a window and the game runs 90 s without a fault. The runtime
needed MinGW's UCRT imports, D3DKMT / display-config "not supported", and PEB ProcessParameters (MSVC's CRT reads
its Flags in _beginthreadex). MinGW C++ exceptions (RtlUnwindEx) are not supported: if DXVK throws, it aborts.

Before that, without graphics:
Boots with -batchmode -nographics into Unity 2018.4.24f1 with the null graphics device: IL2CPP starts, the GC
starts, the job system's threads run, the first scenes load and managed code runs (exceptions thrown and caught).
grdkWrapper.dll (Xbox GDK) is missing and the game disables that path itself. Wwise loads. After about 10 s
the game calls a Unity binding (UnityPlayer 0x16094e770: get a subsystem, call a virtual on it) whose subsystem is
null with -nographics; the game was not made to run without graphics. lib_burst_generated.dll does not exist in
this build (Burst falls back to the IL2CPP code). WMI (CoCreateInstance WbemLocator) is refused; Unity takes its
fallback for the hardware description.

**Input, audio, frame rate (2026-11-29):** keyboard drives the menus and moves the character (WASD; the arrow
keys only work in menus). Audio plays: the game's Wwise output device is Microsoft Spatial Sound (MSSpatial.dll,
plugin 0xAA1137), now translated; it fails without Windows Sonic and Wwise falls back to its System sink on WASAPI
(without the DLL Wwise stayed on a silent dummy sink). Frame rate at 4114x2408 (fullscreen-size window, no vsync):
intro ~110 fps, main menu and prologue ~63, Inkwater Marsh gameplay ~100-110. RT_INPUT_SCRIPT + shot= drives it
without a person (timing-sensitive: a slower start shifts every key).
Ori was not drawn: with PlayerSettings.gpuSkinning on, Unity's D3D11 player skins with stream output (point-list
draws into a stream-out buffer; no extra compute shaders run), DXVK needs VK_EXT_transform_feedback for that and
KosmicKrisp does not expose it, so every skinned mesh came out empty. game.c turns gpuSkinning off as the game reads
globalgamemanagers (rt_game.file_patches, anchored on the string before it; the Steam copy is untouched) and Unity
skins on the CPU: Ori is drawn. (-disable-gpu-skinning is not a flag this Unity knows.) Transform feedback in
KosmicKrisp would bring GPU skinning back. The "referenced script is missing" warnings are components whose script
is null in the data itself (same on Windows), not lookup failures (checked with RT_IL2CPP_TRACE).
The prologue's first scene did not advance in 90 s once (with an empty slot); later runs loaded the save that
"skip prologue" made.
The Moon Studios logo is an MP4 (Media Foundation is missing: Unity logs it and skips it).

**Shader stutter and the warm-up (2026-11-29 night).** KosmicKrisp compiles a pipeline when a draw first needs it:
~0.7 ms when Metal's shader cache already holds its functions, 150-700 ms cold (a 35 s freeze entering a new area with
cold caches). KK bakes the vertex layout into the vertex function and blending + render-target formats into the
fragment function, so the cost is per combination, not per shader: a D3D11 game does not declare its combinations
(a DX12/Vulkan game like DOOM does), so a list is needed. Two layers:
- Framework vkwarm.c records every Vulkan pipeline the game creates (data folder vk-pipelines.bin) and creates them
  again at each start on background threads, inside the game's process (Metal's cache is per bundle id).
- tools/d3d11warm: our own Windows DLL, translated like DXVK, run instead of the game (RT_RUN_MODULE): it draws every
  line of a D3D11 combination plan on 16 devices, so DXVK + KK compile them all ahead of play. The plan is
  macprotips' Ori Shader Warmer list (89,859 combinations from the whole game), fetched at install with its DXBC
  extractor (no licence: never shipped); scripts/compile_shaders.sh does it (step 7 of scripts/build.sh). Metal's
  compiler service is the bottleneck (~13 cores busy): about 45 combinations/s on an M4 Max.
- Saves with NSR: cloud_ori.c links C:\users\Player\AppData\Local\Ori and the Will of The Wisps to the NotProton
  prefix Steam syncs with Windows (compatdata/1057090/pfx/.../AppData/Local), only when the game is registered with
  NSR (`make steam-play`, or the installer's option); earlier local saves are merged file by file (newer wins,
  replaced ones kept). Not yet tried: this Mac's local saves are test saves from scripted runs, which would win.
- Installer: setup/macos (Installer.swift, build_installer.sh: adapted from DOOM-Recomp's, MIT), scripts/build.sh
  (7 steps), prebuilt/ in the DMG (KosmicKrisp via `make kosmickrisp-stage`, which bundles Homebrew's
  libSPIRV-Tools when the SDK's static one is missing; DXVK and d3d11warm DLLs).

## Next
1. Play: input (keyboard, XInput pad), audio (Wwise -> WASAPI), menus, save files; frame rate and frame pacing.
   A native DXVK with a COM bridge stays an option if the translated one is too slow.
2. The GC under load: SuspendThread/GetThreadContext are in place; watch for objects freed too early.
3. Installer like DOOM-Recomp (the user asked for one): build on the user's Mac from their own copy.
