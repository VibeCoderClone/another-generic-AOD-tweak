TARGET := iphone:clang:latest:15.0
INSTALL_TARGET_PROCESSES = SpringBoard
ARCHS = arm64e
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AnotherGenericAODTweak

AnotherGenericAODTweak_FILES = Tweak.x Prefs/AGACanvas.m Prefs/AGAGroups.m Prefs/AGALog.m
AnotherGenericAODTweak_FRAMEWORKS = UIKit CoreGraphics QuartzCore AVFoundation CoreMedia ImageIO
AnotherGenericAODTweak_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += Prefs
include $(THEOS_MAKE_PATH)/aggregate.mk
