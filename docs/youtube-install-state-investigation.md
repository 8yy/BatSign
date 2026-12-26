# YouTube storefront state investigation

Observed device build: BatSign 39. Device control lists YouTube `com.google.ios.youtube`, marketing/build `21.47.6`. User reports storefront still says Install.

Runtime log copied read-only on 2026-11-27 from BatSign Documents/Logs/batsign.log shows local server health GET, manifest GET, IPA HEAD and IPA GET at 14:42:53–55Z. This establishes that a local handoff fetched the package, not independently that installation completed; device inventory separately confirms YouTube exists.

Current BSStoreDeviceState idle Open requires positive registry and no install object. `BSAppReading.isInstalling` treats any non-nil private install progress as installing, including potentially stale/completed objects. BSDeviceApps.read currently asks applicationIsInstalled before installedApplication proxy when not in broad snapshot, so a denied/false workspace answer can prevent consulting stronger proxy path/build metadata.

A scoped agent is investigating exact source/effective identifier, stale progress and controlled lifecycle refresh. Do not hardcode YouTube or manufacture successful replacement from registry presence during active updates. Parent has not changed verdict logic in this investigation. Latest installed build remains 39.
