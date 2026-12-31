TARGET := iphone:clang:latest:15.0
INSTALL_TARGET_PROCESSES = SpringBoard
ARCHS = arm64e
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AnotherGenericAODTweak

AnotherGenericAODTweak_FILES = Tweak.x Prefs/AGACanvas.m Prefs/AGAGroups.m Prefs/AGAEffects.m Prefs/AGAAudioFX.m Prefs/AGALog.m Prefs/AGAScript.m Prefs/AGALua.c
AnotherGenericAODTweak_FRAMEWORKS = UIKit CoreGraphics QuartzCore AVFoundation CoreMedia ImageIO CoreMotion CoreImage CoreVideo MediaToolbox
AnotherGenericAODTweak_CFLAGS = -fobjc-arc -Ivendor/luajit/include
AnotherGenericAODTweak_LDFLAGS = vendor/luajit/lib/libluajit.a

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += Prefs
include $(THEOS_MAKE_PATH)/aggregate.mk

# fetches and builds LuaJIT the first time, the tweak links it too
before-all::
	@bash scripts/build-luajit.sh
