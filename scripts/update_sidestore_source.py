#!/usr/bin/env python3
"""Generate or update a SideStore / AltStore v2 source feed (sidestore.json).

Reads bundle metadata, MinimumOSVersion, and all NS*UsageDescription privacy
strings directly from the built .app/Info.plist so SideStore's permission check
matches the packaged .ipa 100%.
"""

from __future__ import annotations

import argparse
import json
import os
import plistlib
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

SCHEMA_URL = "https://github.com/SideStore/SideStore-source-types/raw/main/schema.json"
DEFAULT_SOURCE_NAME = "Koma Repo"
DEFAULT_SOURCE_IDENTIFIER = "com.koma.tracker.source"
DEFAULT_SOURCE_SUBTITLE = "Official SideStore source for Koma — Anime, Manga & Media Tracker"
DEFAULT_APP_NAME = "Koma"
DEFAULT_DEVELOPER = "phkilli"
DEFAULT_APP_SUBTITLE = "Anime, manga & media tracker, player, and reader for iOS."
DEFAULT_APP_DESCRIPTION = (
    "Koma is a native SwiftUI tracker, player, and reader for anime, manga, "
    "manhwa, TV shows, and movies. Sync with AniList, Trakt, TMDB, Seanime, "
    "and Suwayomi with offline chapter and episode downloads."
)
DEFAULT_TINT_COLOR = "#5E5CE6"
DEFAULT_CATEGORY = "entertainment"
DEFAULT_MAX_VERSIONS = 5


def read_info_plist(plist_path: Path) -> dict[str, Any]:
    if not plist_path.is_file():
        raise FileNotFoundError(f"Info.plist not found: {plist_path}")
    with plist_path.open("rb") as fh:
        data = plistlib.load(fh)
    if not isinstance(data, dict):
        raise ValueError(f"Expected dictionary in Info.plist: {plist_path}")
    return data


def extract_plist_metadata(plist: dict[str, Any]) -> dict[str, Any]:
    bundle_id = str(plist.get("CFBundleIdentifier", "")).strip()
    version = str(plist.get("CFBundleShortVersionString", "")).strip()
    build_version = str(plist.get("CFBundleVersion", "")).strip()
    min_os_version = str(plist.get("MinimumOSVersion", "")).strip()

    missing = [
        key
        for key, val in (
            ("CFBundleIdentifier", bundle_id),
            ("CFBundleShortVersionString", version),
            ("CFBundleVersion", build_version),
            ("MinimumOSVersion", min_os_version),
        )
        if not val
    ]
    if missing:
        raise ValueError(
            f"Missing required keys in Info.plist: {', '.join(missing)}"
        )

    privacy: dict[str, str] = {}
    for key in sorted(plist.keys()):
        if key.startswith("NS") and key.endswith("UsageDescription"):
            value = plist[key]
            if isinstance(value, str) and value.strip():
                privacy[key] = value.strip()

    return {
        "bundleIdentifier": bundle_id,
        "version": version,
        "buildVersion": build_version,
        "minOSVersion": min_os_version,
        "privacy": privacy,
    }


def format_release_notes(commit_message: str, commit_sha: str) -> str:
    subject = " ".join(commit_message.strip().splitlines()[:1]).strip()
    sha = commit_sha.strip()
    if subject and sha:
        return f"{subject} ({sha})"
    if subject:
        return subject
    if sha:
        return f"Build {sha}"
    return "Automated CI build."


def load_existing_source(source_path: Path) -> dict[str, Any]:
    if not source_path.is_file():
        return {}
    with source_path.open("r", encoding="utf-8") as fh:
        data = json.load(fh)
    if not isinstance(data, dict):
        raise ValueError(f"Existing source JSON must be an object: {source_path}")
    return data


def update_source_payload(
    *,
    existing: dict[str, Any],
    meta: dict[str, Any],
    ipa_size: int,
    repo: str,
    branch: str,
    download_url: str,
    date_iso: str,
    version_notes: str,
    source_url: str | None = None,
    icon_url: str | None = None,
    max_versions: int = DEFAULT_MAX_VERSIONS,
) -> dict[str, Any]:
    if ipa_size <= 0:
        raise ValueError(f"IPA file size must be a positive integer, got {ipa_size}")
    if max_versions < 1:
        raise ValueError(f"max_versions must be >= 1, got {max_versions}")

    resolved_source_url = (
        source_url
        or f"https://raw.githubusercontent.com/{repo}/{branch}/sidestore.json"
    )
    resolved_icon_url = (
        icon_url or f"https://raw.githubusercontent.com/{repo}/{branch}/icon.png"
    )

    new_version_entry: dict[str, Any] = {
        "version": meta["version"],
        "buildVersion": meta["buildVersion"],
        "date": date_iso,
        "localizedDescription": version_notes,
        "downloadURL": download_url,
        "size": int(ipa_size),
        "minOSVersion": meta["minOSVersion"],
    }

    existing_apps = existing.get("apps", [])
    if not isinstance(existing_apps, list):
        existing_apps = []

    bundle_id = meta["bundleIdentifier"]
    prior_versions: list[dict[str, Any]] = []
    other_apps: list[dict[str, Any]] = []

    for app in existing_apps:
        if not isinstance(app, dict):
            continue
        if app.get("bundleIdentifier") == bundle_id:
            raw_versions = app.get("versions", [])
            if isinstance(raw_versions, list):
                prior_versions = [v for v in raw_versions if isinstance(v, dict)]
        else:
            other_apps.append(app)

    deduped_prior = [
        v
        for v in prior_versions
        if not (
            (
                str(v.get("version", "")) == meta["version"]
                and str(v.get("buildVersion", "")) == meta["buildVersion"]
            )
            or v.get("downloadURL") == download_url
        )
    ]

    versions = [new_version_entry, *deduped_prior][:max_versions]

    app_entry: dict[str, Any] = {
        "name": DEFAULT_APP_NAME,
        "bundleIdentifier": bundle_id,
        "developerName": DEFAULT_DEVELOPER,
        "subtitle": DEFAULT_APP_SUBTITLE,
        "localizedDescription": DEFAULT_APP_DESCRIPTION,
        "iconURL": resolved_icon_url,
        "tintColor": DEFAULT_TINT_COLOR,
        "category": DEFAULT_CATEGORY,
        "appPermissions": {
            "entitlements": [],
            "privacy": meta["privacy"],
        },
        "versions": versions,
    }

    existing_news = existing.get("news", [])
    if not isinstance(existing_news, list):
        existing_news = []

    return {
        "$schema": SCHEMA_URL,
        "name": DEFAULT_SOURCE_NAME,
        "identifier": DEFAULT_SOURCE_IDENTIFIER,
        "subtitle": DEFAULT_SOURCE_SUBTITLE,
        "sourceURL": resolved_source_url,
        "apps": [app_entry, *other_apps],
        "news": existing_news,
    }


def validate_source_payload(payload: dict[str, Any]) -> None:
    for key in ("$schema", "name", "identifier", "subtitle", "sourceURL", "apps", "news"):
        if key not in payload:
            raise ValueError(f"Generated source missing top-level key: {key}")
    if not isinstance(payload["apps"], list) or not payload["apps"]:
        raise ValueError("Generated source must contain at least one app entry")
    app = payload["apps"][0]
    for key in (
        "name",
        "bundleIdentifier",
        "developerName",
        "subtitle",
        "localizedDescription",
        "iconURL",
        "tintColor",
        "category",
        "appPermissions",
        "versions",
    ):
        if key not in app:
            raise ValueError(f"Generated app entry missing key: {key}")
    if not isinstance(app["versions"], list) or not app["versions"]:
        raise ValueError("Generated app entry must contain at least one version")
    latest = app["versions"][0]
    for key in (
        "version",
        "buildVersion",
        "date",
        "localizedDescription",
        "downloadURL",
        "size",
        "minOSVersion",
    ):
        if key not in latest:
            raise ValueError(f"Generated version entry missing key: {key}")
    if not isinstance(latest["size"], int) or latest["size"] <= 0:
        raise ValueError("Version size must be a positive integer")


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Update SideStore / AltStore v2 sidestore.json from built Koma.app/Info.plist and Koma.ipa."
    )
    parser.add_argument(
        "--plist",
        required=True,
        type=Path,
        help="Path to built Koma.app/Info.plist",
    )
    parser.add_argument(
        "--ipa",
        required=True,
        type=Path,
        help="Path to built Koma.ipa",
    )
    parser.add_argument(
        "--source",
        required=True,
        type=Path,
        help="Path to sidestore.json to create or update",
    )
    parser.add_argument(
        "--repo",
        default=os.environ.get("GITHUB_REPOSITORY", "phkilli/KOMA-IOS"),
        help="GitHub repository in owner/name format (default: phkilli/KOMA-IOS)",
    )
    parser.add_argument(
        "--branch",
        default="sidestore",
        help="Branch hosting sidestore.json and icon.png (default: sidestore)",
    )
    parser.add_argument(
        "--tag",
        default="",
        help="GitHub Release tag (used to build default downloadURL when --download-url is omitted)",
    )
    parser.add_argument(
        "--asset-name",
        default="Koma.ipa",
        help="Release asset filename (default: Koma.ipa)",
    )
    parser.add_argument(
        "--download-url",
        default="",
        help="Explicit direct download URL for the .ipa asset",
    )
    parser.add_argument(
        "--source-url",
        default="",
        help="Explicit raw URL to sidestore.json",
    )
    parser.add_argument(
        "--icon-url",
        default="",
        help="Explicit raw URL to icon.png",
    )
    parser.add_argument(
        "--commit-message",
        default="",
        help="Git commit subject for version localizedDescription",
    )
    parser.add_argument(
        "--commit-sha",
        default="",
        help="Short Git SHA for version localizedDescription",
    )
    parser.add_argument(
        "--date",
        default="",
        help="ISO-8601 UTC timestamp override (defaults to current UTC time)",
    )
    parser.add_argument(
        "--max-versions",
        type=int,
        default=DEFAULT_MAX_VERSIONS,
        help=f"Maximum number of builds to keep in versions array (default: {DEFAULT_MAX_VERSIONS})",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)

    if not args.ipa.is_file():
        raise FileNotFoundError(f"IPA file not found: {args.ipa}")
    ipa_size = args.ipa.stat().st_size

    plist = read_info_plist(args.plist)
    meta = extract_plist_metadata(plist)

    if args.download_url:
        download_url = args.download_url
    elif args.tag:
        download_url = (
            f"https://github.com/{args.repo}/releases/download/"
            f"{args.tag}/{args.asset_name}"
        )
    else:
        raise ValueError("Either --download-url or --tag must be provided")

    date_iso = (
        args.date.strip()
        if args.date.strip()
        else datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    )
    version_notes = format_release_notes(args.commit_message, args.commit_sha)

    existing = load_existing_source(args.source)
    payload = update_source_payload(
        existing=existing,
        meta=meta,
        ipa_size=ipa_size,
        repo=args.repo,
        branch=args.branch,
        download_url=download_url,
        date_iso=date_iso,
        version_notes=version_notes,
        source_url=args.source_url or None,
        icon_url=args.icon_url or None,
        max_versions=args.max_versions,
    )
    validate_source_payload(payload)

    args.source.parent.mkdir(parents=True, exist_ok=True)
    rendered = json.dumps(payload, indent=2, ensure_ascii=False) + "\n"
    # Round-trip sanity check before writing.
    json.loads(rendered)
    args.source.write_text(rendered, encoding="utf-8")

    print(
        f"Updated {args.source} -> {meta['bundleIdentifier']} "
        f"v{meta['version']} (build {meta['buildVersion']}, {ipa_size} bytes, "
        f"{len(meta['privacy'])} privacy keys, "
        f"{len(payload['apps'][0]['versions'])} retained builds)"
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(1)
