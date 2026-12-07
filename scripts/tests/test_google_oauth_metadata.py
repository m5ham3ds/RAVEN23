import json
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPTS_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS_DIR))

from verify_google_oauth_metadata import load_contract, verify_signer


class GoogleOAuthMetadataTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.metadata = self.root / "google-oauth-clients.json"
        self.dart_source = self.root / "google_identity_client.dart"
        self.gradle = self.root / "app.gradle"
        self.data = {
            "schema_version": 1,
            "android": {
                "application_id": "com.m5ham3ds.raven23",
                "sha1_fingerprints": [
                    "4b8e3ecff57393a396e14fd842d1a4e293a687d0",
                    "5f5910d24c0328b2ae71ab4ec4c24340fd961610",
                ],
            },
            "web": {
                "server_client_id":
                    "1021333219041-pvcdfbbia4qm8auut13usj6sf329ebb3.apps.googleusercontent.com"
            },
        }
        self.write_fixtures()

    def tearDown(self):
        self.temp.cleanup()

    def write_fixtures(self):
        self.metadata.write_text(json.dumps(self.data), encoding="utf-8")
        self.dart_source.write_text(
            "GoogleSignIn(serverClientId: String.fromEnvironment("
            "'RAVEN23_GOOGLE_SERVER_CLIENT_ID', defaultValue: "
            f"'{self.data['web']['server_client_id']}'))",
            encoding="utf-8",
        )
        self.gradle.write_text(
            'android {\n'
            '    namespace "com.m5ham3ds.raven23"\n'
            '    defaultConfig {\n'
            '        applicationId "com.m5ham3ds.raven23"\n'
            '    }\n'
            '}\n',
            encoding="utf-8",
        )

    def test_accepts_matching_package_dart_client_and_registered_signer(self):
        contract = load_contract(self.metadata, self.dart_source, self.gradle)
        self.assertEqual(contract["application_id"], "com.m5ham3ds.raven23")
        self.assertEqual(
            verify_signer(
                contract,
                "5F:59:10:D2:4C:03:28:B2:AE:71:AB:4E:C4:C2:43:40:FD:96:16:10",
                "APK signer",
            ),
            "5f5910d24c0328b2ae71ab4ec4c24340fd961610",
        )

    def test_rejects_package_mismatch_with_gradle(self):
        self.data["android"]["application_id"] = "com.example.other"
        self.write_fixtures()
        self.gradle.write_text(
            'android {\n'
            '    namespace "com.m5ham3ds.raven23"\n'
            '    defaultConfig {\n'
            '        applicationId "com.m5ham3ds.raven23"\n'
            '    }\n'
            '}\n',
            encoding="utf-8",
        )
        with self.assertRaisesRegex(ValueError, "does not match"):
            load_contract(self.metadata, self.dart_source, self.gradle)

    def test_rejects_noncanonical_package_even_if_gradle_and_metadata_match(self):
        self.data["android"]["application_id"] = "com.m5ham3d.raven23"
        self.write_fixtures()
        self.gradle.write_text(
            'android {\n'
            '    namespace "com.m5ham3d.raven23"\n'
            '    defaultConfig {\n'
            '        applicationId "com.m5ham3d.raven23"\n'
            '    }\n'
            '}\n',
            encoding="utf-8",
        )
        with self.assertRaisesRegex(ValueError, "original RAVEN23 application ID"):
            load_contract(self.metadata, self.dart_source, self.gradle)

    def test_rejects_noncanonical_android_namespace(self):
        self.write_fixtures()
        self.gradle.write_text(
            'android {\n'
            '    namespace "com.m5ham3d.raven23"\n'
            '    defaultConfig {\n'
            '        applicationId "com.m5ham3ds.raven23"\n'
            '    }\n'
            '}\n',
            encoding="utf-8",
        )
        with self.assertRaisesRegex(ValueError, "namespace must remain"):
            load_contract(self.metadata, self.dart_source, self.gradle)

    def test_rejects_malformed_sha1(self):
        self.data["android"]["sha1_fingerprints"] = ["not-a-sha1"]
        self.write_fixtures()
        with self.assertRaisesRegex(ValueError, "40 hexadecimal"):
            load_contract(self.metadata, self.dart_source, self.gradle)

    def test_rejects_duplicate_sha1(self):
        value = self.data["android"]["sha1_fingerprints"][0]
        self.data["android"]["sha1_fingerprints"] = [value, value]
        self.write_fixtures()
        with self.assertRaisesRegex(ValueError, "duplicate"):
            load_contract(self.metadata, self.dart_source, self.gradle)

    def test_rejects_dart_web_client_mismatch(self):
        self.dart_source.write_text(
            "GoogleSignIn(serverClientId: String.fromEnvironment("
            "'RAVEN23_GOOGLE_SERVER_CLIENT_ID', defaultValue: "
            "'different.apps.googleusercontent.com'))",
            encoding="utf-8",
        )
        with self.assertRaisesRegex(ValueError, "must exactly match"):
            load_contract(self.metadata, self.dart_source, self.gradle)

    def test_rejects_unregistered_actual_signer(self):
        contract = load_contract(self.metadata, self.dart_source, self.gradle)
        with self.assertRaisesRegex(ValueError, "not registered"):
            verify_signer(contract, "0000000000000000000000000000000000000000", "APK signer")


if __name__ == "__main__":
    unittest.main()
