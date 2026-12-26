<div align="center">

<img title="BatSign" alt="BatSign" height="180" src="BatSign/Resources/Assets.xcassets/AppIcon.appiconset/batsign.png">

# BatSign

**0.0.5** — sign, install, and manage iOS apps on your device.

[![Release](https://img.shields.io/github/v/release/8yy/BatSign?style=for-the-badge)](https://github.com/8yy/BatSign/releases)
[![Platform](https://img.shields.io/badge/iOS-16.0%2B-grey?style=for-the-badge)](https://github.com/8yy/BatSign/releases)
[![License](https://img.shields.io/badge/License-GPL--3.0-lightgrey?style=for-the-badge)](LICENSE)
[![Telegram](https://img.shields.io/badge/Telegram-batsigner-26A5E4?style=for-the-badge)](https://t.me/batsigner)

[Releases](https://github.com/8yy/BatSign/releases) · [Telegram](https://t.me/batsigner) · [Report a bug](https://github.com/8yy/BatSign/issues)

</div>

BatSign brings your app sources, imported packages, signing certificates, and installation activity into one place. Browse a source or import an IPA, review its install options, and sign it with your own certificate.

## Inside the app

### Apps

Browse the newest apps from your visible sources and search their loaded catalogs. Cached listings stay available while sources refresh. If a source is still loading or cannot be reached, BatSign shows that instead of treating its missing apps as an empty result.

App pages include screenshots, descriptions, version information, and a Get action. The install-options button lets you change the app icon, display name, bundle identifier, or copy-install setting for that download without changing global defaults.

### Activity and Library

Activity contains downloads, installation status, and your signed and imported apps. Use All, Signed, and Imports to find a package. Imported apps retain their editing and signing actions; signed packages can be installed or exported.

Files imports and incoming shared packages use a common import path. The import-choice sheet offers a signing handoff for the exact imported package. Background work and pending choices have recovery state, but iOS still decides when an app can run after suspension or termination.

### Certificates and automation

Import a P12 certificate with its matching provisioning profile. Password and profile checks run before the identity is saved.

BatSign includes update checks, automatic signing, renewal settings, and per-app update controls. Availability depends on your certificate, provisioning profile, network, installation method, and iOS permissions. Live Activities show supported progress on the Lock Screen and Dynamic Island when the widget extension is included in the signed app.

### Settings

Certificates, Sources, Installation, General, Appearance, Updates, Automation, Storage, Files, and Reset are grouped in Settings. The app supports light and dark appearance, source management, and storage controls.

## Installation

Use an IPA from a published [release](https://github.com/8yy/BatSign/releases), then sign and install it with a compatible sideloading tool. Device signing requires a valid certificate and provisioning profile covering the device and app identifiers, including the Live Activity extension when it is retained.

Installation methods have different requirements. The public-manifest path needs internet access; fully local HTTPS installation needs a usable matching identity in `Documents/InstallTLS` and compatible loopback name resolution. The separate local-certificate trust controls do not provision that server identity. This app tree no longer includes the earlier pairing-tunnel installer. BatSign cannot override certificate revocation, provisioning restrictions, or iOS installation rules.

Only install packages you trust and have permission to use.

## Build from source

Requirements: macOS, full Xcode 26 or newer, and the command-line tools selected for that Xcode installation.

```sh
git clone https://github.com/8yy/BatSign.git
cd BatSign
make iphoneos
```

The device packaging target produces `packages/BatSign-QA-AdHoc-IPA.ipa`. It is an ad-hoc package for local testing or subsequent signing, not a ready-to-install distribution-signed release.

The Xcode project is `BatSign.xcodeproj`, its shared scheme is `BatSign`, and the local signing-engine package is in `BatSignEngine/`. `IDeviceKitten`, `NimbleKit`, and `AltSourceKit` are in-tree packages; nothing needs to be fetched separately.

### Releases

The current GitHub Actions workflow builds a QA artifact. Tagged public releases remain blocked until distribution signing is configured and `scripts/check-release-signing.sh` accepts the signed app. Do not rename a QA artifact to imply it passed that gate.

Signing credentials, private keys, local TLS identities, generated build trees, and Cloudflare local state do not belong in source control. Repository metadata must be updated from the actual published `BatSign.ipa`, not a guessed file size or date.

## Performance and verification

Catalogs load progressively with bounded requests and cached content kept visible. Obsolete searches stop their workers, icon views request thumbnails, Live Activity cadence waits are event-driven, and first-byte download diagnostics have a bounded retry budget. These controls reduce unnecessary work; they do not guarantee a particular battery life, temperature, or network speed. Large signing, extraction, and transfer jobs still use device resources.

The repository includes extracted-production Swift regressions and native simulator UI tests. With a Debug app already installed on a test simulator, run the local artwork and delayed-refresh checks with:

```sh
bash tests/ui/refresh/run.sh <booted-simulator-udid>
```

This runner needs Python 3, XcodeGen, and full Xcode. It adds synthetic sources to the simulator and leaves existing app data intact. `bash tests/ui/refresh/run.sh --check` checks its local fixture and generated project without running a simulator. Physical-device energy, thermal behavior, signing, and installation still require device validation.

## App source

```text
https://raw.githubusercontent.com/8yy/BatSign/main/app-repo.json
```

This feed describes published release assets. The source version in this tree is 0.0.5; a local source version alone does not mean its IPA has been published.

## Community and license

Join [BatSign Telegram channel](https://t.me/batsigner) for discussion and updates.

BatSign is distributed under [GPL-3.0](LICENSE). Bundled components retain their own license and copyright notices. Those notices and the repository's existing authorship history are preserved.
