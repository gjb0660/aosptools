ifneq ($(strip $(LOCAL_MODULE)),)
$(eval $(call register-module,STATIC_LIBRARIES))
endif