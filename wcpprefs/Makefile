include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = WCPPrefs
WCPPrefs_FILES = WCPRootListController.m
WCPPrefs_FRAMEWORKS = UIKit Foundation
WCPPrefs_PRIVATE_FRAMEWORKS = Preferences
# The active Xcode SDK does not ship private framework link stubs.
# Use the patched Theos SDK only for the Preferences framework search path.
WCP_PREFS_PRIVATE_SDK ?= $(THEOS)/sdks/iPhoneOS16.5.sdk
WCPPrefs_LDFLAGS += -F"$(WCP_PREFS_PRIVATE_SDK)/System/Library/PrivateFrameworks"
WCPPrefs_INSTALL_PATH = /Library/PreferenceBundles
WCPPrefs_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk
