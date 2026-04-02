ifneq ($(strip $(LOCAL_MODULE)),)
$(eval $(call register-module,HEADER_LIBRARIES))
endif