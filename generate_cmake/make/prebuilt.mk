ifneq ($(strip $(LOCAL_MODULE)),)
$(eval $(call register-module,PREBUILTS))
endif