#!/usr/bin/env python3
"""Validate RAVEN23's Firebase-independent Android/Google OAuth contract."""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from pathlib import Path
from typing import Any

DEFAULT_METADATA = Path("android/google-oauth-clients.json")
DEFAULT_DART_SOURCE = Path("lib/data/sources/google_identity_client.dart")
DEFAULT_GRADLE_FILE = Path("android/app/build.gradle")
CANONICAL_ANDROID_APPLICATION_ID = "com.m5ham3ds.raven23"


def normalize_sha1(value: str) -> str:
    """Accept a 40-digit SHA-1 with or without colon separators."""
    if not isinstance(value, str):
        raise ValueError("Signing fingerprint must be text.")
    normalized = value.strip().lower().replace(":", "")
    if not re.fullmatch(r"[0-9a-f]{40}", normalized):
        raise ValueError("Signing fingerprint must contain exactly 40 hexadecimal SHA-1 digits.")
    return normalized


def load_contract(
    metadata_path: Path = DEFAULT_METADATA,
    dart_source_path: Path = DEFAULT_DART_SOURCE,
    gradle_file: Path = DEFAULT_GRADLE_FILE,
) -> dict[str, Any]:
    try:
        data = json.loads(metadata_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ValueError(f"Cannot read Google OAuth metadata: {error}") from error

    if not isinstance(data, dict) or type(data.get("schema_version")) is not int:
        raise ValueError("Google OAuth metadata must be an object with integer schema_version.")
    if data["schema_version"] != 1:
        raise ValueError(f"Unsupported Google OAuth metadata schema: {data['schema_version']}.")

    android = data.get("android")
    web = data.get("web")
    if not isinstance(android, dict) or not isinstance(web, dict):
        raise ValueError("Google OAuth metadata must contain android and web objects.")

    application_id = android.get("application_id")
    if not isinstance(application_id, str) or not re.fullmatch(
        r"[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+", application_id
    ):
        raise ValueError("Android application_id is missing or malformed.")

    try:
        gradle_text = gradle_file.read_text(encoding="utf-8")
    except OSError as error:
        raise ValueError(f"Cannot read Android Gradle application ID: {error}") from error
    namespace_match = re.search(
        r"^\s*namespace\s+[\"']([^\"']+)[\"']",
        gradle_text,
        flags=re.MULTILINE,
    )
    if not namespace_match:
        raise ValueError("Could not read namespace from android/app/build.gradle.")

    gradle_match = re.search(
        r"^\s*applicationId\s+[\"']([^\"']+)[\"']",
        gradle_text,
        flags=re.MULTILINE,
    )
    if not gradle_match:
        raise ValueError("Could not read applicationId from android/app/build.gradle.")
    if gradle_match.group(1) != application_id:
        raise ValueError(
            "Google OAuth application_id does not match the Android Gradle applicationId."
        )
    if application_id != CANONICAL_ANDROID_APPLICATION_ID:
        raise ValueError(
            "Google OAuth application_id must remain the original RAVEN23 application ID "
            f"{CANONICAL_ANDROID_APPLICATION_ID}."
        )
    if namespace_match.group(1) != CANONICAL_ANDROID_APPLICATION_ID:
        raise ValueError(
            "Android namespace must remain the original RAVEN23 package "
            f"{CANONICAL_ANDROID_APPLICATION_ID}."
        )

    fingerprints = android.get("sha1_fingerprints")
    if not isinstance(fingerprints, list) or not fingerprints:
        raise ValueError("At least one Android OAuth SHA-1 fingerprint is required.")
    normalized_fingerprints = [normalize_sha1(value) for value in fingerprints]
    if len(normalized_fingerprints) != len(set(normalized_fingerprints)):
        raise ValueError("Google OAuth metadata contains duplicate SHA-1 fingerprints.")

    web_client_id = web.get("server_client_id")
    if not isinstance(web_client_id, str) or not re.fullmatch(
        r"\d+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com", web_client_id
    ):
        raise ValueError("Google Web server_client_id is missing or malformed.")

    try:
        dart_text = dart_source_path.read_text(encoding="utf-8")
    except OSError as error:
        raise ValueError(f"Cannot read Google identity client source: {error}") from error
    dart_client_ids = re.findall(r"defaultValue:\s*'([^']+)'", dart_text)
    if len(dart_client_ids) != 1 or dart_client_ids[0].strip() != web_client_id:
        raise ValueError(
            "Dart GoogleSignIn serverClientId must exactly match the independent Web OAuth metadata."
        )

    return {
        "application_id": application_id,
        "sha1_fingerprints": set(normalized_fingerprints),
        "server_client_id": web_client_id,
    }


def verify_signer(contract: dict[str, Any], fingerprint: str, label: str) -> str:
    actual = normalize_sha1(fingerprint)
    if actual not in contract["sha1_fingerprints"]:
        raise ValueError(
            f"{label} is not registered in the independent Google OAuth metadata for "
            f"{contract['application_id']}."
        )
    return actual


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    signers = parser.add_mutually_exclusive_group(required=True)
    signers.add_argument("--ci-sha1", help="SHA-1 of the CI development signing certificate.")
    signers.add_argument("--apk-sha1", help="SHA-1 extracted from the built APK signer.")
    parser.add_argument("--metadata", type=Path, default=DEFAULT_METADATA)
    parser.add_argument("--dart-source", type=Path, default=DEFAULT_DART_SOURCE)
    parser.add_argument("--gradle-file", type=Path, default=DEFAULT_GRADLE_FILE)
    args = parser.parse_args()

    try:
        contract = load_contract(args.metadata, args.dart_source, args.gradle_file)
        source = args.ci_sha1 if args.ci_sha1 is not None else args.apk_sha1
        label = "CI Android signing SHA-1" if args.ci_sha1 is not None else "Actual APK signing SHA-1"
        actual = verify_signer(contract, source, label)
    except (OSError, ValueError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1

    print(f"Android application ID: {contract['application_id']}")
    print(f"{label}: {actual}")
    print("Repository Google OAuth metadata consistency: matched")
    print("Remote Google Cloud OAuth client registration: not checked by this workflow")
    summary_path = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary_path:
        with open(summary_path, "a", encoding="utf-8") as summary:
            summary.write("### Google Sign-In configuration\n")
            summary.write(f"- Android package: {contract['application_id']}\n")
            summary.write(f"- {label}: {actual}\n")
            summary.write("- Google OAuth SHA-1: matched\n")
            summary.write("- Web OAuth client: matched\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
