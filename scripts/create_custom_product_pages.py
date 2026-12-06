#!/usr/bin/env python3
"""Create or update Two Cents' custom product pages in App Store Connect.

Reads fastlane/custom_product_pages.json and, for each page:
  1. creates the custom product page if it doesn't exist (matched by name),
  2. sets its deep link and en-US promotional text,
  3. replaces its screenshots (6.9" iPhone, 6.3" iPhone and 13" iPad) with the ones
     the Screenshots workflow captured,
and prints each page's App Store URL. Pages still have to be submitted for review
(App Store Connect → Custom Product Pages → the page → Add for Review).

Apple only allows custom product pages once the app is Ready for Distribution.

Usage:
  python3 scripts/create_custom_product_pages.py <bundle-id> <screenshots-dir> [--dry-run]

<screenshots-dir> is the unzipped Screenshots artifact: it holds en-US/ (with
iMessage/) and custom-product-pages/. Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8.
"""
import glob
import hashlib
import json
import os
import sys

import requests
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from upload_imessage_screenshots import call  # noqa: E402  (shared JWT + request helper)

LOCALE = "en-US"
# Portrait (width, height) → App Store display type. Pages show the same sizes as the
# default product page.
DISPLAY_TYPES = {
    (1320, 2868): "APP_IPHONE_67",
    (1290, 2796): "APP_IPHONE_67",
    (1206, 2622): "APP_IPHONE_61",
    (1179, 2556): "APP_IPHONE_61",
    (2064, 2752): "APP_IPAD_PRO_3GEN_129",
    (2048, 2732): "APP_IPAD_PRO_3GEN_129",
}
DEVICES = ["large", "medium", "ipad"]


def find_screenshot(root, device, name):
    """'01-Budget' → <root>/…/<device>-01-Budget.jpg, wherever the workflow put it."""
    for pattern in (f"**/{device}-{name}.jpg", f"**/{device}-{name}.png"):
        matches = sorted(glob.glob(os.path.join(root, pattern), recursive=True))
        if matches:
            return matches[0]
    return None


def display_type(path):
    with Image.open(path) as image:
        return DISPLAY_TYPES.get(tuple(sorted(image.size)))


def upload_set(localization_id, display, paths, dry_run):
    sets = call("GET", f"/appCustomProductPageLocalizations/{localization_id}/appScreenshotSets")["data"]
    existing = next((s for s in sets if s["attributes"]["screenshotDisplayType"] == display), None)
    if dry_run:
        print(f"    would upload {len(paths)} × {display}")
        return
    if existing:
        for old in call("GET", f"/appScreenshotSets/{existing['id']}/appScreenshots")["data"]:
            call("DELETE", f"/appScreenshots/{old['id']}")
        set_id = existing["id"]
    else:
        set_id = call("POST", "/appScreenshotSets", json={"data": {
            "type": "appScreenshotSets",
            "attributes": {"screenshotDisplayType": display},
            "relationships": {"appCustomProductPageLocalization": {
                "data": {"type": "appCustomProductPageLocalizations", "id": localization_id}}},
        }})["data"]["id"]

    for path in paths:
        data = open(path, "rb").read()
        reservation = call("POST", "/appScreenshots", json={"data": {
            "type": "appScreenshots",
            "attributes": {"fileName": os.path.basename(path), "fileSize": len(data)},
            "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}},
        }})["data"]
        for op in reservation["attributes"]["uploadOperations"]:
            chunk = data[op["offset"]:op["offset"] + op["length"]]
            headers = {h["name"]: h["value"] for h in op.get("requestHeaders", [])}
            r = requests.request(op["method"], op["url"], data=chunk, headers=headers, timeout=120)
            if r.status_code >= 400:
                sys.exit(f"Uploading {path} failed ({r.status_code}): {r.text[:400]}")
        call("PATCH", f"/appScreenshots/{reservation['id']}", json={"data": {
            "type": "appScreenshots", "id": reservation["id"],
            "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()},
        }})
    print(f"    uploaded {len(paths)} × {display}")


def ensure_page(app_id, page, dry_run):
    """Returns (page, editable version, en-US localization) ids, creating what's missing."""
    pages = call("GET", f"/apps/{app_id}/appCustomProductPages", params={"limit": 200})["data"]
    existing = next((p for p in pages if p["attributes"]["name"] == page["name"]), None)
    if dry_run:
        print(f"  {'update' if existing else 'create'} “{page['name']}”")
        return None, None, None

    if not existing:
        existing = call("POST", "/appCustomProductPages", json={
            "data": {
                "type": "appCustomProductPages",
                "attributes": {"name": page["name"]},
                "relationships": {
                    "app": {"data": {"type": "apps", "id": app_id}},
                    "appCustomProductPageVersions": {"data": [{"type": "appCustomProductPageVersions", "id": "${v}"}]},
                },
            },
            "included": [
                {
                    "type": "appCustomProductPageVersions", "id": "${v}",
                    "attributes": {"deepLink": page.get("deepLink")},
                    "relationships": {"appCustomProductPageLocalizations": {
                        "data": [{"type": "appCustomProductPageLocalizations", "id": "${l}"}]}},
                },
                {
                    "type": "appCustomProductPageLocalizations", "id": "${l}",
                    "attributes": {"locale": LOCALE, "promotionalText": page["promotionalText"]},
                },
            ],
        })["data"]
        print(f"  created “{page['name']}”")

    versions = call("GET", f"/appCustomProductPages/{existing['id']}/appCustomProductPageVersions")["data"]
    editable = next((v for v in versions if v["attributes"].get("state") in
                     ("PREPARE_FOR_SUBMISSION", "REJECTED", "DEVELOPER_REJECTED")), None)
    if not editable:
        # Everything is approved or in review: start a new version to edit.
        editable = call("POST", "/appCustomProductPageVersions", json={"data": {
            "type": "appCustomProductPageVersions",
            "attributes": {"deepLink": page.get("deepLink")},
            "relationships": {"appCustomProductPage": {
                "data": {"type": "appCustomProductPages", "id": existing["id"]}}},
        }})["data"]
    elif page.get("deepLink") and editable["attributes"].get("deepLink") != page["deepLink"]:
        call("PATCH", f"/appCustomProductPageVersions/{editable['id']}", json={"data": {
            "type": "appCustomProductPageVersions", "id": editable["id"],
            "attributes": {"deepLink": page["deepLink"]}}})

    localizations = call("GET", f"/appCustomProductPageVersions/{editable['id']}/appCustomProductPageLocalizations")["data"]
    localization = next((l for l in localizations if l["attributes"]["locale"] == LOCALE), None)
    if localization:
        call("PATCH", f"/appCustomProductPageLocalizations/{localization['id']}", json={"data": {
            "type": "appCustomProductPageLocalizations", "id": localization["id"],
            "attributes": {"promotionalText": page["promotionalText"]}}})
    else:
        localization = call("POST", "/appCustomProductPageLocalizations", json={"data": {
            "type": "appCustomProductPageLocalizations",
            "attributes": {"locale": LOCALE, "promotionalText": page["promotionalText"]},
            "relationships": {"appCustomProductPageVersion": {
                "data": {"type": "appCustomProductPageVersions", "id": editable["id"]}}},
        }})["data"]
    return existing, editable["id"], localization["id"]


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    dry_run = "--dry-run" in sys.argv
    if len(args) != 2:
        sys.exit(__doc__)
    bundle_id, root = args
    config = json.load(open(os.path.join(os.path.dirname(__file__), "..", "fastlane", "custom_product_pages.json")))

    # Check every screenshot exists before touching App Store Connect.
    plan = []
    for page in config["pages"]:
        if len(page["promotionalText"]) > 170:
            sys.exit(f"{page['name']}: promotional text is over 170 characters")
        groups = {}
        for device in DEVICES:
            files = [find_screenshot(root, device, name) for name in page["screenshots"]]
            missing = [n for n, f in zip(page["screenshots"], files) if not f]
            if missing:
                print(f"  {page['name']}: no {device} screenshots for {', '.join(missing)}; skipping {device}")
                continue
            display = display_type(files[0])
            if not display:
                sys.exit(f"{files[0]}: unsupported size")
            groups[display] = files
        if "APP_IPHONE_67" not in groups:
            sys.exit(f"{page['name']}: the 6.9-inch iPhone screenshots are required")
        plan.append((page, groups))

    app = call("GET", "/apps", params={"filter[bundleId]": bundle_id})["data"][0]
    for page, groups in plan:
        print(page["name"])
        page_record, _, localization_id = ensure_page(app["id"], page, dry_run)
        for display, files in groups.items():
            upload_set(localization_id, display, files, dry_run)
        if page_record:
            print(f"  URL: {page_record['attributes'].get('url', '(shown in App Store Connect)')}")
    print("\nDone. Submit each page for review in App Store Connect → Custom Product Pages.")


if __name__ == "__main__":
    main()
