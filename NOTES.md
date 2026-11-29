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

## Next
1. Play: input (keyboard, XInput pad), audio (Wwise -> WASAPI), menus, save files; frame rate and frame pacing.
   A native DXVK with a COM bridge stays an option if the translated one is too slow.
2. The GC under load: SuspendThread/GetThreadContext are in place; watch for objects freed too early.
3. Installer like DOOM-Recomp (the user asked for one): build on the user's Mac from their own copy.
