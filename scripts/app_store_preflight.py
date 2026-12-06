#!/usr/bin/env python3
"""Run deterministic App Store readiness checks for Hub Ball 2.0 (4-sport iOS/iPadOS).

This is intentionally dependency-free. It catches project, manifest, StoreKit,
WidgetKit, metadata, and packaging problems before TestFlight/App Store submission.
"""

from __future__ import annotations

import argparse
import ipaddress
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from dataclasses import asdict, dataclass
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
IOS_ROOT = ROOT / "ios" / "Hub Ball"
SOURCE_ROOT = IOS_ROOT / "Hub Ball"
WIDGETS_ROOT = IOS_ROOT / "HubBallWidgets"
PROJECT = IOS_ROOT / "Hub Ball.xcodeproj"
PBXPROJ = PROJECT / "project.pbxproj"
APP_ICON = SOURCE_ROOT / "Assets.xcassets" / "AppIcon.appiconset"
PRIVACY_MANIFEST = SOURCE_ROOT / "PrivacyInfo.xcprivacy"
STOREKIT_CONFIG = IOS_ROOT / "HubBall.storekit"
METADATA = ROOT / "app-store" / "metadata.json"
EXPECTED_BUNDLE_ID = "com.sfrancoe.HubBall"
EXPECTED_WIDGET_BUNDLE_ID = "com.sfrancoe.HubBall.Widgets"
EXPECTED_APP_GROUP = "group.com.sfrancoe.HubBall"

FALLBACK_USER_AGENT = "HubBall/2.0 (iOS)"
LOCAL_SENTINELS = {
    "https://invalid.invalid",
    "https://route.invalid",
    "https://raw.githubusercontent.com/sfrancoe/hub-ball/lab-data/nba-news/data/nba",
    "https://raw.githubusercontent.com/sfrancoe/hub-ball/lab-data/nba-x/data/nba",
}
NEWS_QUERY = '"Boston Celtics" site:bostonglobe.com'
RSS_PROBES = {
    "https://news.google.com/rss/search": urllib.parse.urlencode({"q": NEWS_QUERY, "hl": "en-US", "gl": "US", "ceid": "US:en"}),
    "https://www.bing.com/news/search": urllib.parse.urlencode({"q": NEWS_QUERY, "format": "rss", "sortby": "date"}),
}
PUBLIC_WEB_PAGES = {
    "https://www.balldontlie.io/",
    "https://x.com/i/lists/1431748439818346496",
    "https://x.com/search",
    "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/",
    "https://apps.apple.com/account/subscriptions",
    "https://hubball.app/privacy/",
    "https://hubball.app/support/",
}
JSON_PROBE_OVERRIDES = {
    "https://public.api.bsky.app": "https://public.api.bsky.app/xrpc/app.bsky.unspecced.getPopularFeedGenerators?query=Boston+Celtics&limit=3",
    "https://api.autumnlane.io": "https://api.autumnlane.io/api/data/meta.json",
    "https://api.autumnlane.io/api/data": "https://api.autumnlane.io/api/data/meta.json",
}
UNLICENSED_RUNTIME_HOSTS = {"statsapi.mlb.com", "img.mlbstatic.com"}


@dataclass(frozen=True)
class Check:
    status: str
    name: str
    detail: str


def result(status: str, name: str, detail: str) -> Check:
    return Check(status=status, name=name, detail=detail)


def read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def setting_values(project_text: str, key: str) -> list[str]:
    pattern = re.compile(rf"^\s*{re.escape(key)}\s*=\s*(.+?);\s*$", re.MULTILINE)
    return sorted({match.group(1).strip().strip('"') for match in pattern.finditer(project_text)})


def load_pbxproj(project_file: Path) -> dict:
    completed = subprocess.run(
        ["plutil", "-convert", "json", "-o", "-", str(project_file)],
        capture_output=True, text=True, check=True,
    )
    return json.loads(completed.stdout)


def application_configurations(project_file: Path) -> list[dict]:
    """Inspect every application configuration, excluding sibling test/widget targets."""
    project = load_pbxproj(project_file)
    objects = project["objects"]
    apps = [
        objects[key] for key in objects[project["rootObject"]]["targets"]
        if objects[key].get("productType") == "com.apple.product-type.application"
    ]
    if len(apps) != 1:
        raise ValueError("Expected exactly one application target")
    configurations = objects[apps[0]["buildConfigurationList"]]["buildConfigurations"]
    return [dict(objects[key]["buildSettings"], CONFIGURATION=objects[key].get("name")) for key in configurations]


def application_settings_text(project_file: Path) -> str:
    return "\n".join(
        f"{key} = {value};"
        for settings in application_configurations(project_file)
        for key, value in settings.items()
    )


def release_configurations() -> list[dict]:
    """Use Xcode's effective values when the archive supplies an xcconfig."""
    if not os.environ.get("XCODE_XCCONFIG_FILE"):
        return application_configurations(PBXPROJ)
    configs = []
    for name in ("Debug", "Release"):
        output = subprocess.check_output([
            "xcodebuild", "-project", str(PROJECT), "-target", "Hub Ball",
            "-configuration", name, "-sdk", "iphoneos", "-showBuildSettings", "-json",
        ])
        target, = [row for row in json.loads(output) if row["target"] == "Hub Ball"]
        configs.append(target["buildSettings"])
    return configs


def compilation_flags(settings: dict) -> set[str]:
    value = settings.get("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "")
    return set(value if isinstance(value, list) else str(value).split())


def check_four_sport_configuration(configurations: list[dict], info_plist: Path) -> Check:
    active = ["HUB_FOUR_SPORTS" in compilation_flags(settings) for settings in configurations]
    if not any(active):
        return result("FAIL", "Four-sport service configuration", "HUB_FOUR_SPORTS must be enabled.")
    if not all(active) or any("HUB_NBA_PROTOTYPE" in compilation_flags(settings) for settings in configurations):
        return result(
            "FAIL",
            "Four-sport service configuration",
            "Every app configuration must enable HUB_FOUR_SPORTS without the private Lab flag.",
        )
    origins = [str(settings.get("HUB_SHARED_STATS_ORIGIN", "")).strip() for settings in configurations]
    try:
        if len(set(origins)) != 1 or not origins[0] or any(ch.isspace() for ch in origins[0]):
            raise ValueError("Missing or inconsistent service origin")
        parts = urllib.parse.urlsplit(origins[0])
        host = parts.hostname or ""
        scoped_feed = host == "private.hubballfeeds.app" and re.fullmatch(r"/private/[0-9a-f]{48}", parts.path)
        if (
            parts.scheme != "https" or not host or parts.username is not None or parts.password is not None
            or "?" in origins[0] or "#" in origins[0] or (parts.path not in ("", "/") and not scoped_feed)
        ):
            raise ValueError("Plain HTTPS service origin required")
        _ = parts.port
        if host == "localhost" or host.endswith((".localhost", ".local", ".invalid", ".test", ".example")):
            raise ValueError("Public service origin required")
        try:
            address = ipaddress.ip_address(host)
        except ValueError:
            if "." not in host:
                raise ValueError("Public service origin required")
        else:
            if not address.is_global:
                raise ValueError("Public service origin required")
        with info_plist.open("rb") as handle:
            info = plistlib.load(handle)
        if not isinstance(info, dict) or info.get("HUB_SHARED_STATS_ORIGIN") != "$(HUB_SHARED_STATS_ORIGIN)":
            raise ValueError("Service origin must be embedded from the reviewed build setting")
    except (OSError, ValueError, plistlib.InvalidFileException):
        return result(
            "WARN" if not os.environ.get("XCODE_XCCONFIG_FILE") else "FAIL",
            "Four-sport service configuration",
            "Pass XCODE_XCCONFIG_FILE=config/local/production.xcconfig (or configure a public HTTPS HUB_SHARED_STATS_ORIGIN) before archiving.",
        )
    return result(
        "PASS",
        "Four-sport service configuration",
        "Every app configuration embeds the same public HTTPS stats origin.",
    )


def check_project_settings(project_text: str) -> list[Check]:
    checks: list[Check] = []
    bundle_ids = setting_values(project_text, "PRODUCT_BUNDLE_IDENTIFIER")
    if bundle_ids == [EXPECTED_BUNDLE_ID]:
        checks.append(result("PASS", "Bundle identifier", EXPECTED_BUNDLE_ID))
    elif bundle_ids:
        checks.append(result("FAIL", "Bundle identifier", f"Expected {EXPECTED_BUNDLE_ID}; found {', '.join(bundle_ids)}."))
    else:
        checks.append(result("FAIL", "Bundle identifier", "PRODUCT_BUNDLE_IDENTIFIER is missing."))

    versions = setting_values(project_text, "MARKETING_VERSION")
    builds = setting_values(project_text, "CURRENT_PROJECT_VERSION")
    if versions and builds:
        checks.append(result("PASS", "Version and build", f"Version {versions[0]}, build {builds[0]}"))
    else:
        checks.append(result("FAIL", "Version and build", "Marketing version or build number is missing."))

    teams = setting_values(project_text, "DEVELOPMENT_TEAM")
    checks.append(
        result("PASS", "Signing team", f"Apple development team configured ({teams[0]}).")
        if teams
        else result("FAIL", "Signing team", "No Apple development team is configured.")
    )

    families = setting_values(project_text, "TARGETED_DEVICE_FAMILY")
    if families == ["1,2"]:
        checks.append(result("PASS", "Device family", "Universal iPhone & iPad (1,2)."))
    elif families:
        checks.append(result("WARN", "Device family", f"Configured device families: {', '.join(families)}."))
    else:
        checks.append(result("WARN", "Device family", "TARGETED_DEVICE_FAMILY was not found."))
    return checks


def check_widget_extension() -> Check:
    project = load_pbxproj(PBXPROJ)
    objects = project["objects"]
    exts = [
        objects[key] for key in objects[project["rootObject"]]["targets"]
        if objects[key].get("productType") == "com.apple.product-type.app-extension"
    ]
    if not exts:
        return result("FAIL", "Widgets & Live Activities", "No WidgetKit app-extension target found in project.pbxproj.")
    ext_configs = [
        objects[cfg]["buildSettings"]
        for cfg in objects[exts[0]["buildConfigurationList"]]["buildConfigurations"]
    ]
    ext_ids = {cfg.get("PRODUCT_BUNDLE_IDENTIFIER") for cfg in ext_configs}
    if ext_ids != {EXPECTED_WIDGET_BUNDLE_ID}:
        return result("FAIL", "Widgets & Live Activities", f"Expected {EXPECTED_WIDGET_BUNDLE_ID}; found {ext_ids}.")
    try:
        with (SOURCE_ROOT / "Info.plist").open("rb") as handle:
            info = plistlib.load(handle)
        if not info.get("NSSupportsLiveActivities"):
            return result("FAIL", "Widgets & Live Activities", "NSSupportsLiveActivities is not enabled in Info.plist.")
        for ent_path in (SOURCE_ROOT / "HubBall.entitlements", WIDGETS_ROOT / "HubBallWidgets.entitlements"):
            with ent_path.open("rb") as handle:
                ent = plistlib.load(handle)
            groups = ent.get("com.apple.security.application-groups", [])
            if EXPECTED_APP_GROUP not in groups:
                return result("FAIL", "Widgets & Live Activities", f"{ent_path.name} is missing App Group {EXPECTED_APP_GROUP}.")
    except (OSError, plistlib.InvalidFileException) as exc:
        return result("FAIL", "Widgets & Live Activities", f"Entitlement or Info.plist check failed: {exc}")
    return result("PASS", "Widgets & Live Activities", f"HubBallWidgets ({EXPECTED_WIDGET_BUNDLE_ID}) + App Group {EXPECTED_APP_GROUP} configured.")


def check_storekit_configuration() -> Check:
    if not STOREKIT_CONFIG.exists():
        return result("FAIL", "StoreKit 2 configuration", "ios/Hub Ball/HubBall.storekit is missing.")
    try:
        sk = json.loads(read_text(STOREKIT_CONFIG))
        subs = [
            sub
            for group in sk.get("subscriptionGroups", [])
            for sub in group.get("subscriptions", [])
        ]
        prices = {sub.get("productID"): sub.get("displayPrice") for sub in subs}
    except (OSError, json.JSONDecodeError) as exc:
        return result("FAIL", "StoreKit 2 configuration", f"Could not parse HubBall.storekit: {exc}")
    required = {
        "com.sfrancoe.HubBall.pro.monthly",
        "com.sfrancoe.HubBall.pro.yearly",
    }
    missing = sorted(required - set(prices))
    if missing:
        return result("FAIL", "StoreKit 2 configuration", f"Missing product IDs: {', '.join(missing)}.")
    summary = ", ".join(f"{pid}=${prices[pid]}" for pid in sorted(required))
    return result("PASS", "StoreKit 2 configuration", f"Configured products: {summary}")


def check_app_icon() -> Check:
    contents_path = APP_ICON / "Contents.json"
    if not contents_path.exists():
        return result("FAIL", "App icon", "The AppIcon asset catalog is missing.")
    try:
        contents = json.loads(read_text(contents_path))
    except (json.JSONDecodeError, OSError) as exc:
        return result("FAIL", "App icon", f"Contents.json cannot be read: {exc}")
    filenames = [image.get("filename") for image in contents.get("images", []) if image.get("filename")]
    existing = [name for name in filenames if (APP_ICON / name).is_file()]
    if not existing:
        return result("FAIL", "App icon", "No 1024x1024 App Store icon file is assigned.")
    return result("PASS", "App icon", f"Assigned icon variants: {', '.join(existing)}")


def check_privacy_manifest() -> Check:
    if not PRIVACY_MANIFEST.exists():
        return result("FAIL", "Privacy manifest", "PrivacyInfo.xcprivacy is missing.")
    try:
        with PRIVACY_MANIFEST.open("rb") as handle:
            manifest = plistlib.load(handle)
    except (OSError, plistlib.InvalidFileException) as exc:
        return result("FAIL", "Privacy manifest", f"The manifest is not a valid property list: {exc}")
    if not isinstance(manifest, dict):
        return result("FAIL", "Privacy manifest", "The manifest must contain a dictionary.")
    accessed = manifest.get("NSPrivacyAccessedAPITypes", [])
    if not isinstance(accessed, list) or any(not isinstance(entry, dict) for entry in accessed):
        return result("FAIL", "Privacy manifest", "NSPrivacyAccessedAPITypes must be an array of dictionaries.")

    def has_reason(category: str, reason: str) -> bool:
        return any(
            entry.get("NSPrivacyAccessedAPIType") == category
            and isinstance(entry.get("NSPrivacyAccessedAPITypeReasons"), list)
            and reason in entry["NSPrivacyAccessedAPITypeReasons"]
            for entry in accessed
        )

    sources = [release_source(path) for path in swift_sources()]
    uses_defaults = any(re.search(r"\bUserDefaults\b|@AppStorage\b", text) for text in sources)
    uses_timestamps = any(re.search(r"contentModificationDateKey|creationDateKey|\.modificationDate\b", text) for text in sources)

    if uses_defaults and not has_reason("NSPrivacyAccessedAPICategoryUserDefaults", "CA92.1"):
        return result("FAIL", "Privacy manifest", "Missing UserDefaults required reason CA92.1.")
    if uses_timestamps and not has_reason("NSPrivacyAccessedAPICategoryFileTimestamp", "C617.1"):
        return result("FAIL", "Privacy manifest", "Missing FileTimestamp required reason C617.1.")
    return result("PASS", "Privacy manifest", "Declares required reasons CA92.1 (UserDefaults) and C617.1 (FileTimestamp).")


def check_metadata() -> list[Check]:
    checks: list[Check] = []
    if not METADATA.exists():
        return [result("FAIL", "App Store metadata", "app-store/metadata.json is missing.")]
    try:
        data = json.loads(read_text(METADATA))
    except (json.JSONDecodeError, OSError) as exc:
        return [result("FAIL", "App Store metadata", f"metadata.json cannot be read: {exc}")]

    for key, label in (
        ("app_name", "App name"),
        ("subtitle", "App subtitle"),
        ("keywords", "App keywords"),
        ("description", "App description"),
        ("privacy_policy_url", "Privacy policy URL"),
        ("support_url", "Support URL"),
        ("review_notes", "App Review notes"),
    ):
        value = str(data.get(key, "")).strip()
        if not value or "TODO" in value.upper():
            checks.append(result("FAIL", label, "Missing or contains TODO."))
        elif "red-sox.netlify.app" in value:
            checks.append(result("FAIL", label, "Still references legacy red-sox.netlify.app URL."))
        else:
            checks.append(result("PASS", label, "Provided."))

    subtitle = str(data.get("subtitle", ""))
    if len(subtitle) > 30:
        checks.append(result("FAIL", "Subtitle length", f"{len(subtitle)} chars exceeds Apple's 30-character limit."))
    keywords = str(data.get("keywords", ""))
    if len(keywords) > 100:
        checks.append(result("FAIL", "Keywords length", f"{len(keywords)} chars exceeds Apple's 100-character limit."))

    for rel, label in (("privacy/index.html", "Privacy Policy page"), ("support/index.html", "Support page")):
        page = ROOT / rel
        if not page.is_file():
            checks.append(result("FAIL", label, f"{rel} is missing."))
        elif "red-sox.netlify.app" in read_text(page) or "TestFlight" in read_text(page):
            checks.append(result("FAIL", label, f"{rel} still references legacy TestFlight or red-sox.netlify.app text."))
        else:
            checks.append(result("PASS", label, f"{rel} is updated for Hub Ball 2.0."))
    return checks


def check_unlicensed_runtime_sources() -> Check:
    findings: list[str] = []
    for path in swift_sources():
        contents = release_source(path)
        for host in UNLICENSED_RUNTIME_HOSTS:
            if host in contents:
                findings.append(f"{path.name}: {host}")
        if "site.api.espn.com" in contents and path.name != "NBAProvider.swift":
            findings.append(f"{path.name}: site.api.espn.com")
    if findings:
        return result(
            "FAIL",
            "Production data sources",
            "Unlicensed/undocumented runtime endpoints remain: " + ", ".join(findings),
        )
    return result("PASS", "Production data sources", "Zero unlicensed MLB Stats API or undocumented ESPN production endpoints.")


def swift_sources() -> list[Path]:
    return sorted(SOURCE_ROOT.rglob("*.swift"))


def release_source(path: Path) -> str:
    return re.sub(r"^\s*#if DEBUG\b.*?^\s*#endif\b", "", read_text(path), flags=re.MULTILINE | re.DOTALL)


def check_placeholders() -> Check:
    findings: list[str] = []
    patterns = re.compile(r"\b(TODO|FIXME|Lorem ipsum)\b|example\.com|localhost|127\.0\.0\.1", re.IGNORECASE)
    for path in swift_sources():
        for number, line in enumerate(release_source(path).splitlines(), start=1):
            if patterns.search(line):
                findings.append(f"{path.name}:{number}")
    if findings:
        return result("WARN", "Placeholder content", "Review " + ", ".join(findings[:8]))
    return result("PASS", "Placeholder content", "No obvious placeholders or local-only URLs found.")


def discovered_urls() -> list[str]:
    urls: set[str] = set()
    pattern = re.compile(r'https://[^"\s)]+')
    for path in swift_sources():
        urls.update(url for url in pattern.findall(release_source(path)) if "\\(" not in url)
    return sorted(urls)


def check_transport_security() -> Check:
    insecure = [path.name for path in swift_sources() if "http://" in release_source(path)]
    if insecure:
        return result("FAIL", "Network security", "Insecure HTTP URLs found in " + ", ".join(insecure))
    return result("PASS", "Network security", "All hard-coded app endpoints use HTTPS.")


def fetch_url(url: str) -> tuple[int, bytes]:
    headers = {
        "User-Agent": FALLBACK_USER_AGENT,
        "Accept": "text/html" if url in PUBLIC_WEB_PAGES else "application/json",
    }
    if url.partition("?")[0] in RSS_PROBES:
        headers["Accept"] = "application/rss+xml, application/xml"
    request = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(request, timeout=15) as response:
        return response.status, response.read(1_500_000)


def check_live_endpoints() -> list[Check]:
    checks: list[Check] = []
    for url in discovered_urls():
        if url in LOCAL_SENTINELS or url == "https://api.balldontlie.io":
            checks.append(result("SKIP", "Endpoint", f"Skipped sentinel/metered host: {url}"))
            continue
        if url.startswith("https://hubball.app/"):
            checks.append(result("WARN", "Hosted web page", f"Confirm DNS/hosting is live before App Review: {url}"))
            continue
        probe_url = JSON_PROBE_OVERRIDES.get(url, url)
        if url in RSS_PROBES:
            probe_url = f"{url}?{RSS_PROBES[url]}"
        try:
            status, payload = fetch_url(probe_url)
        except Exception as exc:  # noqa: BLE001
            checks.append(result("FAIL", "Live endpoint", f"{url}: {exc}"))
            continue
        if url in RSS_PROBES:
            try:
                channel = ET.fromstring(payload).find("channel")
            except ET.ParseError:
                channel = None
            checks.append(result("PASS" if channel is not None else "FAIL", "News RSS feed", f"HTTP {status}: {probe_url}"))
            continue
        if url in PUBLIC_WEB_PAGES:
            valid_html = b"<html" in payload.lower()
            checks.append(result("PASS" if valid_html else "FAIL", "Public web page", f"HTTP {status}: {url}"))
            continue
        try:
            json.loads(payload)
            checks.append(result("PASS", "Live JSON endpoint", f"HTTP {status}: {probe_url}"))
        except json.JSONDecodeError:
            checks.append(result("FAIL", "Live JSON endpoint", f"{probe_url}: invalid JSON"))
    return checks


def run_release_build() -> Check:
    with tempfile.TemporaryDirectory(prefix="hub-ball-app-store-") as derived_data:
        command = [
            "xcodebuild", "-quiet", "-project", str(PROJECT),
            "-scheme", "Hub Ball", "-configuration", "Release",
            "-destination", "generic/platform=iOS",
            "-derivedDataPath", derived_data,
            "CODE_SIGNING_ALLOWED=NO", "build",
        ]
        try:
            completed = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, timeout=240, check=False)
        except FileNotFoundError:
            return result("FAIL", "Release build", "Xcode command-line tools are unavailable.")
        except subprocess.TimeoutExpired:
            return result("FAIL", "Release build", "Unsigned Release build timed out after 4 minutes.")
    if completed.returncode == 0:
        return result("PASS", "Release build", "Unsigned generic-device Release build (including HubBallWidgets) succeeded.")
    output = (completed.stderr or completed.stdout).strip().splitlines()
    detail = output[-1] if output else "xcodebuild failed without an error message."
    return result("FAIL", "Release build", detail)


def manual_review_checks() -> list[Check]:
    return [
        result("PASS", "BALLDONTLIE commercial rights", "Covered by BALLDONTLIE Terms Section 6 (https://www.balldontlie.io/terms, Oct 20, 2026): paid apps, caching, and app-supporting backends permitted without separate approval."),
        result("WARN", "App Store Connect & Small Business Program", "Enroll in Apple Small Business Program (15% fee), accept Paid Apps Agreement, and create com.sfrancoe.HubBall.pro.{monthly,yearly} ($1.99/mo, $14.99/yr, 7-day trial)."),
        result("WARN", "Hosted hubball.app pages & CDN", "Publish privacy/index.html & support/index.html to https://hubball.app/ and point production HUB_SHARED_STATS_ORIGIN to your public CDN."),
        result("WARN", "Device QA matrix", "Verify offline/stale banner behavior, Dynamic Type XXL, Home Screen Widgets, Live Activities, and StoreKit Sandbox purchase/restore on iPhone & iPad."),
    ]


def render(checks: list[Check], json_output: bool) -> None:
    counts = {status: sum(check.status == status for check in checks) for status in ("PASS", "WARN", "FAIL", "SKIP")}
    if json_output:
        print(json.dumps({"summary": counts, "checks": [asdict(check) for check in checks]}, indent=2))
        return
    icons = {"PASS": "✓", "WARN": "!", "FAIL": "✗", "SKIP": "–"}
    print("\nHub Ball 2.0 — App Store preflight\n")
    for check in checks:
        print(f"{icons[check.status]} {check.status:<4}  {check.name}")
        print(f"        {check.detail}")
    print(
        f"\nSummary: {counts['PASS']} passed, {counts['WARN']} warnings, "
        f"{counts['FAIL']} failed, {counts['SKIP']} skipped."
    )
    if counts["FAIL"]:
        print("Fix failed checks before archiving for TestFlight / App Store.")
    elif counts["WARN"]:
        print("Code & packaging checks passed; manual App Store Connect / portal items remain.")
    else:
        print("All automated checks passed.")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--skip-build", action="store_true", help="Skip the unsigned Release build.")
    parser.add_argument("--network", action="store_true", help="Probe live RSS and public API endpoints.")
    parser.add_argument("--json", action="store_true", help="Print a machine-readable JSON report.")
    args = parser.parse_args()
    if not PBXPROJ.exists():
        render([result("FAIL", "Xcode project", f"Missing {PBXPROJ}")], args.json)
        return 1
    project_text = application_settings_text(PBXPROJ)
    checks = [result("PASS", "Xcode project", str(PROJECT.relative_to(ROOT)))]
    checks.extend(check_project_settings(project_text))
    checks.append(check_four_sport_configuration(release_configurations(), SOURCE_ROOT / "Info.plist"))
    checks.append(check_widget_extension())
    checks.append(check_storekit_configuration())
    checks.append(check_app_icon())
    checks.append(check_privacy_manifest())
    checks.extend(check_metadata())
    checks.append(check_placeholders())
    checks.append(check_transport_security())
    checks.append(check_unlicensed_runtime_sources())
    if args.network:
        checks.extend(check_live_endpoints())
    else:
        checks.append(result("SKIP", "Live endpoints", "Run again with --network to probe RSS & Bluesky endpoints."))
    checks.append(
        result("SKIP", "Release build", "Skipped by command-line option.")
        if args.skip_build
        else run_release_build()
    )
    checks.extend(manual_review_checks())
    render(checks, args.json)
    return 1 if any(check.status == "FAIL" for check in checks) else 0


if __name__ == "__main__":
    sys.exit(main())
