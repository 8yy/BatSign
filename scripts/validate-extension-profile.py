#!/usr/bin/env python3
"""Validate the separately provisioned widget before signing an IPA."""
import datetime
import hashlib
import plistlib
import sys
from pathlib import Path


def extension_entitlements(main, extension, bundle_id, now=None):
    now = now or datetime.datetime.now(datetime.timezone.utc)
    team = (main.get("TeamIdentifier") or [None])[0]
    prefix = (extension.get("ApplicationIdentifierPrefix") or [None])[0]
    entitlements = extension.get("Entitlements", {})
    if not team or extension.get("TeamIdentifier") != main.get("TeamIdentifier"):
        raise ValueError("Live Activity profile must use the main app's signing team")
    if not prefix or entitlements.get("com.apple.developer.team-identifier") != team:
        raise ValueError("Live Activity profile has incomplete team entitlements")
    expiry = extension.get("ExpirationDate")
    if not isinstance(expiry, datetime.datetime):
        raise ValueError("Live Activity profile is missing its expiration date")
    if expiry.replace(tzinfo=datetime.timezone.utc) <= now:
        raise ValueError("Live Activity profile has expired")
    allowed = entitlements.get("application-identifier", "")
    expected = prefix + "." + bundle_id
    if allowed != expected:
        if not allowed.endswith(".*") or allowed.count("*") != 1 or not expected.startswith(allowed[:-1]) or expected == allowed[:-1]:
            raise ValueError("Live Activity profile does not cover " + bundle_id)
    main_devices = set(main.get("ProvisionedDevices", []))
    if main.get("ProvisionsAllDevices") and not extension.get("ProvisionsAllDevices"):
        raise ValueError("Live Activity profile does not match main app distribution coverage")
    if main_devices and not extension.get("ProvisionsAllDevices") and not main_devices.issubset(set(extension.get("ProvisionedDevices", []))):
        raise ValueError("Live Activity profile does not cover the main app's devices")
    certificates = set(main.get("DeveloperCertificates", [])) & set(extension.get("DeveloperCertificates", []))
    if not certificates:
        raise ValueError("Main and Live Activity profiles have no shared signing certificate")
    result = dict(entitlements)
    result["application-identifier"] = expected
    if "keychain-access-groups" in result:
        result["keychain-access-groups"] = [expected if group == prefix + ".*" else group for group in result["keychain-access-groups"]]
    return result, {hashlib.sha1(cert).hexdigest().upper() for cert in certificates}


if __name__ == "__main__":
    try:
        main = plistlib.loads(Path(sys.argv[1]).read_bytes())
        extension = plistlib.loads(Path(sys.argv[2]).read_bytes())
        entitlements, hashes = extension_entitlements(main, extension, sys.argv[3])
        Path(sys.argv[4]).write_bytes(plistlib.dumps(entitlements))
        Path(sys.argv[5]).write_text("\n".join(sorted(hashes)) + "\n")
    except (ValueError, KeyError, IndexError, OSError, plistlib.InvalidFileException) as error:
        raise SystemExit("BLOCKED: " + str(error))
