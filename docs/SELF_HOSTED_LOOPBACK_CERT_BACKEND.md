# Local HTTPS installation requirements

This document describes the current server consumer, not the removed shared certificate-pack updater. Older `ServerPackModel` JSON instructions and Backloop/`127-0-0-1.dev` rotation guidance do not apply to this tree.

## Current server identity

`InstallTLSConfiguration` selects `install.0xx.si`. Before starting local HTTPS, the installer reads these files from the app's `Documents/InstallTLS` directory:

- `commonName.txt`, containing exactly the configured hostname after trimming whitespace;
- `server.crt`, a nonempty PEM certificate chain;
- `server.pem`, a nonempty PEM private key matching the certificate.

The hostname must resolve only to `127.0.0.1` and/or `::1`. The server validates that the files can create a TLS context and performs a health check before handoff. iOS also needs to trust the certificate and accept its hostname and validity; file presence or DNS activation alone does not prove the installation route works.

Do not commit or distribute a shared private key. The current app does not include an owner-operated issuance service that automatically provisions this directory. Provisioning and renewal require a separately verified arrangement; changing a hostname or endpoint alone is insufficient.

## Separate local-certificate controls

`LocalCertificate` generates a `batsign.localhost` identity under `Application Support/LocalCertificate`; `LocalTLSIdentity` exposes its issuance and trust state. These controls do not populate the hostname and directory consumed by `ServerInstaller.setupApp`. Trusting this generated certificate does not, by itself, enable fully local OTA installation.

## Compatibility fallback

If configured HTTPS startup or its health check fails, the installer can serve the IPA over HTTP on loopback and use `https://install.0xx.si/genPlist` for the HTTPS manifest. This route needs internet access and the configured service to be available. The signed IPA is served by the local listener; the manifest references that local URL.

The included `worker/` implements the manifest service. Deploying another endpoint is a separate outward-facing action, not part of building this source folder. Verify request validation, manifest metadata, actual local package reachability, and physical-device installation before representing a replacement as working.

## Validation boundary

A successful build, a valid TLS context, a server self-check, or an accepted `itms-services` URL is not confirmed installation. Validate the complete route on a physical device with an appropriate signed package and provisioning profile. Preserve the install receipt and failure reporting rather than converting a timeout or transfer completion into success.
