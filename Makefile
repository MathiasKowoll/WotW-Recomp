# Ori and the Will of the Wisps (Steam 1057090, Unity 2018.4 IL2CPP) on Recomp-Framework's Windows x64 target.
#   ln -s "<...>/Ori and the Will of the Wisps/oriwotw.exe" orig.exe
#   ln -s "<...>/UnityPlayer.dll" orig_unityplayer.dll ; ln -s "<...>/GameAssembly.dll" orig_gameassembly.dll
#   make gen gen-unityplayer gen-gameassembly && make -j10 boot
# The framework is the user's fork, branch wotw-port.
FW        = ../Recomp-Framework-wotw
PYTHON    = .venv/bin/python
GAME_EXE  = orig.exe
APP_NAME  = OriWotW
APP_DISPLAY = Ori and the Will of the Wisps
BUNDLE_ID = io.github.mathiaskowoll.oriwotw-recomp
GAME_SRC  = game.c
NATIVE    = native.txt
PATCHES   = patches.txt
BUILD    ?= build
# the two translated DLLs below, linked whole (set before recomp.mk: its link rule lists them as prerequisites)
PLUGINS   = akconvolutionreverb akflanger akguitardistortion akharmonizer akpitchshifter akrecorder aksoundengine akstereodelay aksynthone aktimestretch aktremolo xinputinterface
EXTRA_LIBS_FORCE = $(BUILD)/libunityplayer.a $(BUILD)/libgameassembly.a $(foreach p,$(PLUGINS),$(BUILD)/lib$(p).a)
include $(FW)/recomp.mk

# The game's code is in two DLLs: Unity's player and the game's C# compiled to C++ by IL2CPP. Both prefer
# 0x180000000 (the arm64 shared cache's range): they are translated rebased into the DLL segment.
$(eval $(call MODULE_RULES,unityplayer,orig_unityplayer.dll,gen_unityplayer,--rebase 160000000,))
$(eval $(call MODULE_RULES,gameassembly,orig_gameassembly.dll,gen_gameassembly,--rebase 162000000,))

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
gen-plugins: $(foreach p,$(PLUGINS),gen-$(p))
.PHONY: gen-plugins
