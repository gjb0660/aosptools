ifneq ($(strip $(LOCAL_MODULE)),)
$(eval $(call register-module,SHARED_LIBRARIES))
endif