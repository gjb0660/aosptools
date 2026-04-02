BUILD_SYSTEM := build/make/core
BUILD_SYSTEM_COMMON := build/make/common
BUILD_SYSTEM_LOCAL := $(WD)/make

include $(BUILD_SYSTEM_COMMON)/core.mk

# Set up efficient math functions which are used in make.
# Here since this file is included by envsetup as well as during build.
include $(BUILD_SYSTEM_COMMON)/math.mk

include $(BUILD_SYSTEM_COMMON)/strings.mk

include $(BUILD_SYSTEM_COMMON)/json.mk

# ###############################################################
# Build system environment variables
# ###############################################################

DEFAULT_JACK_ENABLED :=
PLATFORM_SDK_VERSION := 31
HOST_ARCH := x86_64
HOST_OS := linux
TARGET_ARCH := arm64
TARGET_OS := linux
OUT_DIR := out

# ###############################################################
# Build system internal files
# ###############################################################

CLEAR_VARS := $(BUILD_SYSTEM)/clear_vars.mk

BUILD_STATIC_LIBRARY := $(BUILD_SYSTEM_LOCAL)/static_library.mk
BUILD_HEADER_LIBRARY := $(BUILD_SYSTEM_LOCAL)/header_library.mk
BUILD_SHARED_LIBRARY := $(BUILD_SYSTEM_LOCAL)/shared_library.mk
BUILD_EXECUTABLE := $(BUILD_SYSTEM_LOCAL)/executable.mk
BUILD_PREBUILT := $(BUILD_SYSTEM_LOCAL)/prebuilt.mk

# ###############################################################
# Build system target-specific variables
# ###############################################################

PRIVATE_MODULE_IDS :=

###########################################################
## Retrieve the directory of the current makefile
## Must be called before including any other makefile!!
###########################################################

# Figure out where we are.
define my-dir
$(strip \
  $(eval LOCAL_MODULE_MAKEFILE := $$(lastword $$(MAKEFILE_LIST))) \
  $(if $(filter $(BUILD_SYSTEM)/% $(OUT_DIR)/%,$(LOCAL_MODULE_MAKEFILE)), \
    $(error my-dir must be called before including any other makefile.) \
   , \
    $(patsubst %/,%,$(dir $(LOCAL_MODULE_MAKEFILE))) \
   ) \
 )
endef

define register-module
__mod_id := $(words $(PRIVATE_MODULE_IDS) x)
PRIVATE_MODULE_IDS += $$(__mod_id)
PRIVATE_MODULE.$$(__mod_id).name := $(strip $(LOCAL_MODULE))
PRIVATE_MODULE.$$(__mod_id).class := $(strip $(1))
PRIVATE_MODULE.$$(__mod_id).path := $(strip $(LOCAL_PATH))
PRIVATE_MODULE.$$(__mod_id).srcs := $(strip $(LOCAL_SRC_FILES))
PRIVATE_MODULE.$$(__mod_id).cflags := $(strip $(LOCAL_CFLAGS))
PRIVATE_MODULE.$$(__mod_id).cppflags := $(strip $(LOCAL_CPPFLAGS))
PRIVATE_MODULE.$$(__mod_id).include_dirs := $(strip $(LOCAL_C_INCLUDES))
PRIVATE_MODULE.$$(__mod_id).export_include_dirs := $(strip $(LOCAL_EXPORT_C_INCLUDE_DIRS))
PRIVATE_MODULE.$$(__mod_id).shared_libs := $(strip $(LOCAL_SHARED_LIBRARIES))
PRIVATE_MODULE.$$(__mod_id).static_libs := $(strip $(LOCAL_STATIC_LIBRARIES))
PRIVATE_MODULE.$$(__mod_id).header_libs := $(strip $(LOCAL_HEADER_LIBRARIES))
PRIVATE_MODULE.$$(__mod_id).ldflags := $(strip $(LOCAL_LDFLAGS))
PRIVATE_MODULE.$$(__mod_id).whole_static_libs := $(strip $(LOCAL_WHOLE_STATIC_LIBRARIES))
endef
