# SMB-Vanilla iOS 6 (32-bit armv7 / armv7s) Theos Makefile
# Targets legacy 32-bit devices running iOS 6.0 - 6.1.6+
# (iPhone 3GS, iPhone 4, iPhone 4S, iPhone 5, iPod touch 4G/5G, iPad 1/2/3/4/mini 1)

# 32-bit ARM architectures:
#   armv7  -> universal 32-bit baseline (A4/A5/S5PC100 + A6)
#   armv7s -> A6/A6X optimization slice (iPhone 5, iPhone 5c, iPad 4)
ARCHS = armv7 armv7s

# Target iOS 6.1 SDK with minimum deployment target iOS 6.1.
# Note: If your $THEOS/sdks only has iOS 7.1, 8.4, 9.3, or 10.3 SDKs (which still
# include 32-bit armv7 slices), change 6.1 below to e.g. 9.3 or `latest`.
TARGET = iphone:clang:6.1:5.0
IPHONEOS_DEPLOYMENT_TARGET = 5.0

INSTALL_TARGET_PROCESSES = SpringBoard
THEOS_PACKAGE_DIR_NAME = packages

# Use existing $THEOS if already set; otherwise auto-detect installed Theos paths
ifeq ($(strip $(THEOS)),)
  THEOS := $(firstword $(foreach dir,$(HOME)/theos /opt/theos /usr/local/theos /var/theos,$(if $(wildcard $(dir)/makefiles/common.mk),$(dir),)))
endif
ifeq ($(wildcard $(THEOS)/makefiles/common.mk),)
  $(error Theos not found. Set $$THEOS to your existing installation (e.g. export THEOS=/opt/theos))
endif

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = SMBVanilla

SMBVanilla_FILES = \
	src_ios6/main.m \
	src_ios6/SMBAppDelegate.m \
	src_ios6/SMBViewController.m \
	src_ios6/SMBRenderView.m \
	src_ios6/SMBAudioEngine.mm \
	src_ios6/smb_ios_bridge.c \
	upstream/src/platform/render_raster.c \
	upstream/src/smbcore/smbcore.c \
	upstream/src/smbcore/detectrom.c \
	upstream/src/smbcore/deserialize.c \
	upstream/src/smbcore/ram_6502_serialization.c \
	upstream/src/smbcore/areadata.c \
	upstream/src/smbcore/common.c \
	upstream/src/smbcore/common_sound.c \
	upstream/src/smbcore/smb2j_altsound.c \
	upstream/src/smbcore/area.c \
	upstream/src/smbcore/smb2jonly.c \
	upstream/Nes_Snd_Emu/nes_apu/Blip_Buffer.cpp \
	upstream/Nes_Snd_Emu/nes_apu/Nes_Apu.cpp \
	upstream/Nes_Snd_Emu/nes_apu/Nes_Oscs.cpp \
	upstream/Nes_Snd_Emu/nes_apu/Nes_Fds_Apu.cpp

# Frameworks present in iOS 6.1 SDK
SMBVanilla_FRAMEWORKS = \
	UIKit \
	Foundation \
	CoreGraphics \
	QuartzCore \
	OpenGLES \
	AudioToolbox \
	CoreAudio \
	AVFoundation

# Shared flags safe for C, Objective-C, C++, and Objective-C++:
# -fwrapv is REQUIRED by smbcore for defined signed integer wraparound.
# THREAD_LOCAL_SMBSTATE is intentionally omitted because iOS 6 dyld/clang
# does not support C11 _Thread_local on armv7.
SMBVanilla_CFLAGS = \
	-O2 \
	-fwrapv \
	-miphoneos-version-min=5.0 \
	-DPRINT_WARNINGS_AND_ERRORS \
	-DUSE_FDS_AUDIO \
	-Iupstream/include \
	-Iupstream/include/smbcore \
	-Iupstream/src/smbcore \
	-Iupstream/src/platform \
	-Iupstream/Nes_Snd_Emu \
	-Isrc_ios6 \
	-Wno-deprecated-declarations \
	-Wno-unused-function

# Objective-C (.m) uses ARC (supported on iOS 5.0+ via libarclite)
SMBVanilla_OBJCFLAGS = -fobjc-arc -std=gnu99

# Nes_Snd_Emu requires <system_error> (std::error_condition), which is provided
# by libc++ on iOS 5.0+ (not legacy libstdc++).
SMBVanilla_CCFLAGS = -std=c++11 -stdlib=libc++
SMBVanilla_OBJCCFLAGS = -std=c++11 -stdlib=libc++ -fobjc-arc

SMBVanilla_LDFLAGS = \
	-stdlib=libc++ \
	-miphoneos-version-min=5.0 \
	-Wl,-dead_strip

SMBVanilla_CODESIGN_FLAGS = -Sentitlements.plist
SMBVanilla_CCFLAGS += -Wno-delete-non-abstract-non-virtual-dtor
SMBVanilla_OBJCCFLAGS += -Wno-delete-non-abstract-non-virtual-dtor

include $(THEOS_MAKE_PATH)/application.mk

after-install::
	install.exec "uicache" || true
