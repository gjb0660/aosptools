include $(WD)/make/configs.mk
include $(MK)

.PHONY: emit

emit:
	@$(foreach mod_id,$(PRIVATE_MODULE_IDS), \
		echo "__MODULE_BEGIN__"; \
		echo "name=$(PRIVATE_MODULE.$(mod_id).name)"; \
		echo "class=$(PRIVATE_MODULE.$(mod_id).class)"; \
		echo "path=$(PRIVATE_MODULE.$(mod_id).path)"; \
		echo "srcs=$(PRIVATE_MODULE.$(mod_id).srcs)"; \
		echo "cflags=$(PRIVATE_MODULE.$(mod_id).cflags)"; \
		echo "cppflags=$(PRIVATE_MODULE.$(mod_id).cppflags)"; \
		echo "include_dirs=$(PRIVATE_MODULE.$(mod_id).include_dirs)"; \
		echo "export_include_dirs=$(PRIVATE_MODULE.$(mod_id).export_include_dirs)"; \
		echo "shared_libs=$(PRIVATE_MODULE.$(mod_id).shared_libs)"; \
		echo "static_libs=$(PRIVATE_MODULE.$(mod_id).static_libs)"; \
		echo "header_libs=$(PRIVATE_MODULE.$(mod_id).header_libs)"; \
		echo "ldflags=$(PRIVATE_MODULE.$(mod_id).ldflags)"; \
		echo "whole_static_libs=$(PRIVATE_MODULE.$(mod_id).whole_static_libs)"; \
		echo "__MODULE_END__"; \
	)
