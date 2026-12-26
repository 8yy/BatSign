# How BatSign works

BatSign combines source catalogs, imported IPA packages, on-device signing, and installation status. Signing uses the included BatSign engine with a certificate and provisioning profile supplied by the user. iOS still controls which signed apps it will accept and when background work can run.

## Catalogs and imports

Source catalogs are cached and published progressively. A slow or unavailable source does not remove already available catalog content. Source failures remain visible; a source that could not load is not treated as an empty catalog. Search indexes loaded offerings without a display-result cap.

Incoming shared packages are copied into app-owned staging before import. Delivery records and exact imported UUIDs support replay after interruption. Install choices and accepted signing jobs have durable records. Files are retired only after the required persistent records exist; this is a replay protocol, not an atomic transaction across every store.

## Signing

Per-install options carry the selected name, identifier, copy setting, and icon with the job. They do not change global defaults. Signing results are matched by the UUID returned by that attempt, not by an app's name or apparent recency. Certificate validity, provisioning coverage, app entitlements, and iOS restrictions remain relevant.

## Server installation

`ServerInstaller` serves the signed IPA from this device. It first attempts the configured local HTTPS route:

- `InstallTLSConfiguration.hostname` is `install.0xx.si`.
- `Documents/InstallTLS` must contain nonempty `server.crt`, `server.pem`, and a matching `commonName.txt`.
- The hostname must resolve only to loopback addresses. The certificate, private key, hostname, and system trust must be usable together.
- A server self-check runs before handoff. This is not proof that iOS will complete installation.

If local HTTPS cannot start or fails its self-check, the compatibility route serves the IPA over HTTP on `127.0.0.1`. It obtains the HTTPS installation manifest from the configured `https://install.0xx.si/genPlist` endpoint. The manifest contains the local package URL; this route requires internet access and the endpoint's availability.

The validated manifest is handed to iOS through `itms-services`. A successful URL-open request or completed IPA transfer is not reported as confirmed installation. Device observations and the installation receipt determine the outcome.

### Local certificate controls

The separate `LocalCertificate` / `LocalTLSIdentity` controls generate a `batsign.localhost` identity and expose a trust-profile flow. That identity is not the `Documents/InstallTLS` identity consumed by the current OTA server. Trusting it alone does not enable fully local OTA installation. No shared private identity belongs in a public source folder.

## Retained dependency and older installation guidance

The repository keeps the `IDeviceKitten` package as in-tree source, but this app tree no longer implements the earlier pairing-tunnel installer. Old pairing-file/VPN instructions are not a current BatSign installation route. The retained dependency does not by itself expose that capability.

## Background work and limits

Download, signing, and install coordination use separate ownership and recovery records. Background execution is still scheduled by iOS, and a terminated app cannot promise immediate UI presentation. Live Activities describe observed work and outcomes; progress alone is never installation proof.

Compilation, extracted-production regression tests, and simulator UI tests cover different parts of this system. Distribution signing, physical-device installation, battery consumption, and temperature require separate device validation.
