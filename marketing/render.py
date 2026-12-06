"""Renders the App Store header and search results images from asset.html.

  python3 marketing/render.py

Writes marketing/out/*.jpg at Apple's exact sizes (no transparency).
"""
import os
import pathlib

from PIL import Image
from playwright.sync_api import sync_playwright

HERE = pathlib.Path(__file__).parent
OUT = HERE / "out"

# (file name, width, height, layout, variant)
ASSETS = [
    ("header-main", 3840, 1646, "header", "main"),          # product page header, 21:9
    ("search-main", 3840, 2560, "search", "main"),          # search results, 3:2
    ("header-imessage", 3840, 1646, "header", "imessage"),  # custom product pages
    ("header-giving", 3840, 1646, "header", "giving"),
    ("header-import", 3840, 1646, "header", "import"),
    ("header-goals", 3840, 1646, "header", "goals"),
]


def main():
    OUT.mkdir(exist_ok=True)
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path="/usr/bin/google-chrome")
        for name, w, h, layout, variant in ASSETS:
            page = browser.new_page(viewport={"width": w, "height": h}, device_scale_factor=1)
            page.goto(f"file://{HERE / 'asset.html'}?w={w}&h={h}&layout={layout}&variant={variant}")
            page.wait_for_timeout(400)
            png = OUT / f"{name}.png"
            page.screenshot(path=str(png))
            page.close()
            # Apple doesn't accept transparency: flatten to an RGB JPEG.
            Image.open(png).convert("RGB").save(OUT / f"{name}.jpg", quality=92)
            png.unlink()
            print(f"{name}.jpg {w}x{h}")
        browser.close()


if __name__ == "__main__":
    main()
