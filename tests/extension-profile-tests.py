import datetime
import importlib.util
import pathlib
import unittest

path = pathlib.Path(__file__).resolve().parents[1] / "scripts/validate-extension-profile.py"
spec = importlib.util.spec_from_file_location("profile_validator", path)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class ProfileTests(unittest.TestCase):
    def setUp(self):
        self.main = {"TeamIdentifier": ["TEAM"], "ProvisionedDevices": ["phone"], "DeveloperCertificates": [b"cert"]}
        self.profile = {
            "TeamIdentifier": ["TEAM"], "ApplicationIdentifierPrefix": ["TEAM"],
            "ProvisionedDevices": ["phone"], "DeveloperCertificates": [b"cert"],
            "ExpirationDate": datetime.datetime(2030, 1, 1),
            "Entitlements": {"application-identifier": "TEAM.app.batsign.status", "com.apple.developer.team-identifier": "TEAM"},
        }

    def validate(self):
        return module.extension_entitlements(self.main, self.profile, "app.batsign.status")

    def test_exact_and_wildcard(self):
        self.assertEqual(self.validate()[0]["application-identifier"], "TEAM.app.batsign.status")
        self.profile["Entitlements"]["application-identifier"] = "TEAM.app.batsign.*"
        self.assertEqual(self.validate()[0]["application-identifier"], "TEAM.app.batsign.status")

    def test_reject_main_only_profile(self):
        self.profile["Entitlements"]["application-identifier"] = "TEAM.app.batsign"
        with self.assertRaises(ValueError): self.validate()

    def test_reject_team_device_certificate_and_expiry_mismatches(self):
        for key, value in [("TeamIdentifier", ["OTHER"]), ("ProvisionedDevices", ["different"]), ("DeveloperCertificates", [b"different"]), ("ExpirationDate", datetime.datetime(2020, 1, 1))]:
            with self.subTest(key=key):
                held = self.profile[key]
                self.profile[key] = value
                with self.assertRaises(ValueError): self.validate()
                self.profile[key] = held


if __name__ == "__main__": unittest.main()
