TARGET := iphone:clang:latest:15.0
ARCHS = arm64e
include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = AGAODPrefs

AGAODPrefs_FILES = AGAShared.m AGARootController.m AGACanvas.m AGAThemeController.m AGAThemeList.m AGALog.m AGAInspector.m
AGAODPrefs_FRAMEWORKS = UIKit PhotosUI AVFoundation CoreMedia ImageIO QuartzCore
AGAODPrefs_PRIVATE_FRAMEWORKS = Preferences
AGAODPrefs_INSTALL_PATH = /Library/PreferenceBundles
AGAODPrefs_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk
