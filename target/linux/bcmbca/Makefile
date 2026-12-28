# SPDX-License-Identifier: GPL-2.0-or-later
include $(TOPDIR)/rules.mk

ARCH:=aarch64
BOARD:=bcmbca
BOARDNAME:=Broadcom BCMBCA (ARM64)
SUBTARGETS:=generic
FEATURES:=audio fpu nand ramdisk separate_ramdisk squashfs
CPU_TYPE:=cortex-a53

KERNEL_PATCHVER:=7.4

include $(INCLUDE_DIR)/target.mk
DEFAULT_PACKAGES += ubi-utils nand-utils ucode-mod-uci kmod-gpio-button-hotplug fitblk kmod-nft-bridge

define Target/Description
  Pure-source OpenONU (Linux 7.4) support for Broadcom BCMBCA ARM64 (BCM68560_B1 / TEWA-1108V) routers
endef

$(eval $(call BuildTarget))
