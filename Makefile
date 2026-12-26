SHELL := /bin/bash

NAME := BatSign
SCHEME := BatSign
PLATFORMS := iphoneos maccatalyst
BATSIGN_PROJECT_VERSION ?= $(shell sed -n 's/^BATSIGN_PROJECT_VERSION=//p' BatSign.xcconfig | head -1)

TMP := $(TMPDIR)/$(NAME)

.PHONY: all clean $(PLATFORMS)

all: $(PLATFORMS)

clean:
	rm -rf $(TMP)
	rm -rf packages
	rm -rf Payload

$(PLATFORMS):
	@if [ "$@" = "iphoneos" ]; then \
		./scripts/make-ipa.sh packages/BatSign-QA-AdHoc-IPA.ipa; \
	else \
		rm -rf _build; \
		xcodebuild \
			-project BatSign.xcodeproj \
			-scheme $(SCHEME) \
			-configuration Release \
			-destination "generic/platform=macOS,variant=Mac Catalyst" \
			-derivedDataPath $(TMP)/$@ \
			-skipPackagePluginValidation \
			BATSIGN_PROJECT_VERSION="$(BATSIGN_PROJECT_VERSION)" \
			CODE_SIGNING_ALLOWED=NO \
			ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES=NO; \
		APP="$$(find _build/Applications -maxdepth 1 -name '*.app' -print -quit)"; \
		test -n "$$APP"; \
		if find "$$APP" -type f \( -name '*.pem' -o -name '*.key' -o -name '*.p12' -o -name '*.pfx' \) -print -quit | grep -q .; then echo 'Private key material found in Catalyst app' >&2; exit 1; fi; \
		mkdir -p packages; \
		ditto -c -k --sequesterRsrc --keepParent "$$APP" packages/BatSign_Catalyst.zip; \
	fi
