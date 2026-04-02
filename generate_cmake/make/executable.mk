ifneq ($(strip $(LOCAL_MODULE)),)
$(eval $(call register-module,EXECUTABLES))
endif