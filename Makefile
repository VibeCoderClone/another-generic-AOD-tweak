TARGET := iphone:clang:latest:7.0
INSTALL_TARGET_PROCESSES = SpringBoard
ARCHS = arm64e
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AnotherGenericAODTweak

AnotherGenericAODTweak_FILES = Tweak.x
AnotherGenericAODTweak_FRAMEWORKS = UIKit
AnotherGenericAODTweak_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += Prefs
include $(THEOS_MAKE_PATH)/aggregate.mk
