<div align="center">

<img title="BatSign" alt="BatSign" height="180" src="BatSign/Resources/Assets.xcassets/AppIcon.appiconset/batsign.png">

# BatSign

**0.0.5** — sign, install, and manage iOS apps on your device.

[![Release](https://img.shields.io/github/v/release/8yy/BatSign?style=for-the-badge)](https://github.com/8yy/BatSign/releases)
[![Downloads](https://img.shields.io/github/downloads/8yy/BatSign/total?style=for-the-badge)](https://github.com/8yy/BatSign/releases)
[![Platform](https://img.shields.io/badge/iOS-16.0%2B-grey?style=for-the-badge)](https://github.com/8yy/BatSign/releases)
[![License](https://img.shields.io/badge/License-GPL--3.0-lightgrey?style=for-the-badge)](LICENSE)
[![Telegram](https://img.shields.io/badge/Telegram-batsigner-26A5E4?style=for-the-badge)](https://t.me/batsigner)

[Releases](https://github.com/8yy/BatSign/releases) · [Telegram](https://t.me/batsigner) · [Report a bug](https://github.com/8yy/BatSign/issues)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/promo/readme-dark.png">
    <source media="(prefers-color-scheme: light)" srcset=".github/promo/readme-light.png">
    <img alt="BatSign — Your apps. Your way." src=".github/promo/readme-light.png">
  </picture>
</p>

</div>

BatSign is an on-device iOS signing workspace. It keeps your app sources, imported packages, signing certificates, and installation activity in one place — browse a source or import an IPA, review its install options, and sign it with your own certificate.

## Screenshots

<p align="center">
  <img src=".github/promo/01-catalog.png" width="32%" alt="Browse and search app sources">
  <img src=".github/promo/02-install-options.png" width="32%" alt="Set app icon, name, bundle ID, and install options">
  <img src=".github/promo/03-certificates.png" width="32%" alt="Import a certificate and provisioning profile">
</p>

<details>
<summary><b>Full overview</b></summary>
<br>
<p align="center">
  <img src=".github/promo/overview.png" alt="BatSign overview">
</p>
</details>

## Features

- **App sources** — browse and search repository catalogs, with cached listings kept visible while sources refresh.
- **Sign with your own certificate** — import a `.p12` and its matching provisioning profile; BatSign validates the password and profile before saving the identity.
- **Import anything** — open an IPA from Files, a share sheet, a download link, or a source page.
- **Install options** — change the app icon, display name, bundle identifier, or copy behavior per download without touching global defaults.
- **Activity & Library** — track downloads, install status, signed packages, and imports from one screen.
- **Automation** — update checks, automatic signing, certificate renewal, and per-app update controls.
- **Live Activities** — follow supported progress from the Lock Screen and Dynamic Island when the widget extension is included in the signed app.
- **Settings** — certificates, sources, installation, appearance, updates, automation, storage, files, backup, and reset.

Availability depends on your certificate, provisioning profile, network, installation method, and iOS permissions.

## Installation

Grab an IPA from the [latest release](https://github.com/8yy/BatSign/releases), then sign and install it with a compatible sideloading tool.

Device signing requires a valid certificate and provisioning profile covering the device and app identifiers, including the Live Activity extension when it is retained.

Installation methods have different requirements:

- The public-manifest path needs internet access.
- Fully local HTTPS installation needs a usable matching identity in `Documents/InstallTLS` and compatible loopback name resolution.

BatSign cannot override certificate revocation, provisioning restrictions, or iOS installation rules.

## Build from source

Requirements: macOS, full Xcode 26 or newer, and the command-line tools selected for that Xcode installation.

```sh
git clone https://github.com/8yy/BatSign.git
cd BatSign
make iphoneos
```

The device packaging target produces `packages/BatSign-QA-AdHoc-IPA.ipa`. It is an ad-hoc package for local testing or subsequent signing, not a distribution-signed release.

The Xcode workspace is `BatSign.xcworkspace`, its shared scheme is `BatSign`, and every package it uses is in-tree: `BatSignEngine/`, `IDeviceKitten/`, `NimbleKit/`, and `AltSourceKit/`. Nothing needs to be fetched separately.

## App source

Copy this URL into BatSign to follow official updates:

```text
https://raw.githubusercontent.com/8yy/BatSign/main/app-repo.json
```

The feed describes published release assets and is updated automatically when a new release goes live.

## Community and license

Join the [BatSign Telegram channel](https://t.me/batsigner) for discussion and updates.

BatSign is distributed under [GPL-3.0](LICENSE). Bundled components retain their own license and copyright notices. Those notices and the repository's existing authorship history are preserved.
