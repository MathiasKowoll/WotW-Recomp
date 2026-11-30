# Ori and the Will of the Wisps (Steam 1057090, Unity 2018.4 IL2CPP) on Recomp-Framework's Windows x64 target.
#   ln -s "<...>/Ori and the Will of the Wisps/oriwotw.exe" orig.exe
#   ln -s "<...>/UnityPlayer.dll" orig_unityplayer.dll ; ln -s "<...>/GameAssembly.dll" orig_gameassembly.dll
#   make gen gen-unityplayer gen-gameassembly && make -j10 boot
# The framework: the fork's branch wotw-port (../Recomp-Framework-wotw), or framework/ in the installer's copy (FW=framework).
FW       ?= ../Recomp-Framework-wotw
PYTHON    = .venv/bin/python
GAME_EXE  = orig.exe
APP_NAME  = OriWotW
APP_DISPLAY = Ori and the Will of the Wisps
BUNDLE_ID = io.github.mathiaskowoll.oriwotw-recomp
GAME_SRC  = game.c cloud_ori.c quit.c
NATIVE    = native.txt
PATCHES   = patches.txt
BUILD    ?= build
# the app carries DXVK's DLLs (their translated code is linked in; the runtime maps the files for their data):
# Contents/Resources/modules, where the runtime looks when RT_MODULE_DIR is not set
APP_FLAGS = --resource dxvk=modules
# the two translated DLLs below, linked whole (set before recomp.mk: its link rule lists them as prerequisites)
PLUGINS   = akconvolutionreverb akflanger akguitardistortion akharmonizer akpitchshifter akrecorder aksoundengine akstereodelay aksynthone aktimestretch aktremolo xinputinterface msspatial dxgi d3d11 d3d11warm
EXTRA_LIBS_FORCE = $(BUILD)/libunityplayer.a $(BUILD)/libgameassembly.a $(foreach p,$(PLUGINS),$(BUILD)/lib$(p).a)
include $(FW)/recomp.mk

# The game's code is in two DLLs: Unity's player and the game's C# compiled to C++ by IL2CPP. Both prefer
# 0x180000000 (the arm64 shared cache's range): they are translated rebased into the DLL segment. native_*.txt
# replace a few of their functions (quit.c).
$(eval $(call MODULE_RULES,unityplayer,orig_unityplayer.dll,gen_unityplayer,--rebase 160000000 --native native_unityplayer.txt,))
$(eval $(call MODULE_RULES,gameassembly,orig_gameassembly.dll,gen_gameassembly,--rebase 162000000 --native native_gameassembly.txt,))

# The native plugins in oriwotw_Data/Plugins that the game loads: Wwise (the sound engine and the effect plugins it
# loads for the sound banks) and the XInput wrapper. Each is translated rebased after GameAssembly (which ends at
# 0x166d5f000), 64 KB aligned.
$(eval $(call MODULE_RULES,akconvolutionreverb,orig_akconvolutionreverb.dll,gen_akconvolutionreverb,--rebase 167000000,))
$(eval $(call MODULE_RULES,akflanger,orig_akflanger.dll,gen_akflanger,--rebase 167030000,))
$(eval $(call MODULE_RULES,akguitardistortion,orig_akguitardistortion.dll,gen_akguitardistortion,--rebase 167060000,))
$(eval $(call MODULE_RULES,akharmonizer,orig_akharmonizer.dll,gen_akharmonizer,--rebase 167090000,))
$(eval $(call MODULE_RULES,akpitchshifter,orig_akpitchshifter.dll,gen_akpitchshifter,--rebase 1670c0000,))
$(eval $(call MODULE_RULES,akrecorder,orig_akrecorder.dll,gen_akrecorder,--rebase 1670f0000,))
$(eval $(call MODULE_RULES,aksoundengine,orig_aksoundengine.dll,gen_aksoundengine,--rebase 167110000,))
$(eval $(call MODULE_RULES,akstereodelay,orig_akstereodelay.dll,gen_akstereodelay,--rebase 1673c0000,))
$(eval $(call MODULE_RULES,aksynthone,orig_aksynthone.dll,gen_aksynthone,--rebase 1673f0000,))
$(eval $(call MODULE_RULES,aktimestretch,orig_aktimestretch.dll,gen_aktimestretch,--rebase 167420000,))
$(eval $(call MODULE_RULES,aktremolo,orig_aktremolo.dll,gen_aktremolo,--rebase 167450000,))
$(eval $(call MODULE_RULES,xinputinterface,orig_xinputinterface.dll,gen_xinputinterface,--rebase 167480000,))
# Microsoft Spatial Sound, the game's Wwise output device: it fails without Windows Sonic and Wwise falls back to its
# System sink (WASAPI); without the DLL at all, Wwise stays on its silent dummy sink
$(eval $(call MODULE_RULES,msspatial,orig_msspatial.dll,gen_msspatial,--rebase 1674a0000,))
gen-plugins: $(foreach p,$(PLUGINS),gen-$(p))
.PHONY: gen-plugins

# D3D11: DXVK (the framework's third_party/dxvk) cross-built as Windows x64 DLLs and translated like the game's own
# DLLs; its Vulkan calls go to the runtime's vulkan-1.dll (KosmicKrisp). Unity loads d3d11.dll and dxgi.dll by bare
# name, and the runtime finds them in RT_MODULE_DIR (run.sh points it at dxvk/).
DXVK_W64 = $(BUILD)/dxvk-win64
# The framework's DXVK patches for Windows builds are applied to its submodule first: the pipeline recorder and
# asynchronous pipeline compilation (patches/dxvk also holds the win32 target's native macOS build patch, not for this)
DXVK_PATCHES = 0001-d3d11-pipeline-recorder.patch 0002-async-pipelines.patch
dxvk-win64:
	@for p in $(addprefix $(abspath $(FW))/patches/dxvk/,$(DXVK_PATCHES)); do \
	    git -C $(FW)/third_party/dxvk apply --reverse --check "$$p" 2>/dev/null && continue; \
	    git -C $(FW)/third_party/dxvk apply "$$p" && echo "applied $$(basename $$p)" || exit 1; \
	done
	@test -d $(DXVK_W64) || meson setup $(DXVK_W64) $(FW)/third_party/dxvk --cross-file $(FW)/third_party/dxvk/build-win64.txt \
	    --buildtype=release -Denable_d3d8=false -Denable_d3d9=false -Denable_d3d10=false
	ninja -C $(DXVK_W64)
	mkdir -p dxvk && cp $(DXVK_W64)/src/dxgi/dxgi.dll $(DXVK_W64)/src/d3d11/d3d11.dll dxvk/
.PHONY: dxvk-win64
$(eval $(call MODULE_RULES,dxgi,dxvk/dxgi.dll,gen_dxgi,--rebase 167600000,))
$(eval $(call MODULE_RULES,d3d11,dxvk/d3d11.dll,gen_d3d11,--rebase 168600000,))

# The shader warm-up (tools/d3d11warm): our own Windows DLL, translated like DXVK and run inside the app instead of
# the game (RT_RUN_MODULE), so the pipelines it compiles land in the app's own Metal shader cache.
dxvk/d3d11warm.dll: tools/d3d11warm/d3d11warm.c
	@mkdir -p dxvk
	x86_64-w64-mingw32-gcc -O2 -Wall -Wno-missing-braces -shared -static-libgcc -o $@ $<
$(eval $(call MODULE_RULES,d3d11warm,dxvk/d3d11warm.dll,gen_d3d11warm,--rebase 169800000,))

# Steam Play: Play on the game's own Steam entry starts the app (framework/tools/nsr.py, NightSight Recomp); saves then
# go to the folder Steam syncs with the Windows release (cloud_ori.c)
APP_PATH ?= $(CURDIR)/$(BUILD)/$(APP_NAME).app
steam-play:
	python3 $(FW)/tools/nsr.py install
	python3 $(FW)/tools/nsr.py add --appid 1057090 --app "$(APP_PATH)" --pass-paths --exe 'oriwotw*.exe' \
	    --force-exe oriwotw.exe --name "Ori and the Will of the Wisps"
.PHONY: steam-play
