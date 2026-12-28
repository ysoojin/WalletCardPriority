ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:17.0
THEOS_PACKAGE_SCHEME ?= roothide
INSTALL_TARGET_PROCESSES = Passbook PassbookUIService Preferences SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = WalletCardPriority
WalletCardPriority_FILES = Tweak.xm
WalletCardPriority_CFLAGS = -fobjc-arc
WalletCardPriority_FRAMEWORKS = Foundation UIKit

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += wcpprefs
include $(THEOS_MAKE_PATH)/aggregate.mk
