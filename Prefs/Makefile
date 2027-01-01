TARGET := iphone:clang:latest:15.0
ARCHS = arm64e
include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = AGAODPrefs

AGAODPrefs_FILES = AGAShared.m AGARootController.m AGACanvas.m AGAGroups.m AGAThemeController.m AGAThemeList.m AGALog.m AGAInspector.m AGALua.c AGAScript.m AGAScriptPage.m AGACredits.m AGAControls.m AGAPanel.m AGATimeline.m AGAGraphPage.m AGAEffects.m AGAAudioFX.m AGAEffectsPage.m AGAPSD.c AGAPresetsPage.m
AGAODPrefs_FRAMEWORKS = UIKit PhotosUI AVFoundation CoreMedia ImageIO QuartzCore UniformTypeIdentifiers CoreImage CoreVideo MediaToolbox
AGAODPrefs_PRIVATE_FRAMEWORKS = Preferences
AGAODPrefs_INSTALL_PATH = /Library/PreferenceBundles
AGAODPrefs_CFLAGS = -fobjc-arc -I../vendor/luajit/include
AGAODPrefs_LDFLAGS = ../vendor/luajit/lib/libluajit.a

include $(THEOS_MAKE_PATH)/bundle.mk

# fetches and builds LuaJIT the first time
before-all::
	@bash ../scripts/build-luajit.sh
