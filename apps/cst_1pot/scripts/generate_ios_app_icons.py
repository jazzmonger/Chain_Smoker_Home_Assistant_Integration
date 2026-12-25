#!/usr/bin/env python3
"""Generate iOS and Android launcher icons from assets/chainsmoker_app_icon.png."""

from __future__ import annotations

import json
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "assets" / "chainsmoker_app_icon.png"
ICON_MARGIN = 0.02
# Android launcher masks crop adaptive-icon edges. Inset the artwork so the
# home-screen glyph reads smaller (about 12% vs the prior 0.133 margin).
ANDROID_ICON_MARGIN = 0.175
IOS_OUT = ROOT / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
IOS_CONTENTS = IOS_OUT / "Contents.json"
ANDROID_RES = ROOT / "android" / "app" / "src" / "main" / "res"

# Legacy launcher icon (px).
ANDROID_LAUNCHER = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}
# Adaptive foreground (108 dp baseline).
ANDROID_FOREGROUND = {
    "mipmap-mdpi": 108,
    "mipmap-hdpi": 162,
    "mipmap-xhdpi": 216,
    "mipmap-xxhdpi": 324,
    "mipmap-xxxhdpi": 432,
}


def square_icon(src: Image.Image, size: int, margin: float = 0.08) -> Image.Image:
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 255))
    inner = int(size * (1.0 - 2 * margin))
    w, h = src.size
    scale = min(inner / w, inner / h)
    nw, nh = max(1, int(w * scale)), max(1, int(h * scale))
    resized = src.resize((nw, nh), Image.Resampling.LANCZOS)
    x = (size - nw) // 2
    y = (size - nh) // 2
    canvas.paste(resized, (x, y), resized if resized.mode == "RGBA" else None)
    return canvas.convert("RGB")


def write_android_icons(src: Image.Image) -> None:
    for folder, px in ANDROID_LAUNCHER.items():
        out_dir = ANDROID_RES / folder
        out_dir.mkdir(parents=True, exist_ok=True)
        icon = square_icon(src, px, margin=ANDROID_ICON_MARGIN)
        path = out_dir / "ic_launcher.png"
        icon.save(path, format="PNG", optimize=True)
        print(f"wrote android/{folder}/ic_launcher.png ({px}x{px})")
    for folder, px in ANDROID_FOREGROUND.items():
        out_dir = ANDROID_RES / folder
        out_dir.mkdir(parents=True, exist_ok=True)
        icon = square_icon(src, px, margin=ANDROID_ICON_MARGIN)
        path = out_dir / "ic_launcher_foreground.png"
        icon.save(path, format="PNG", optimize=True)
        print(f"wrote android/{folder}/ic_launcher_foreground.png ({px}x{px})")


def write_ios_icons(src: Image.Image) -> None:
    spec = json.loads(IOS_CONTENTS.read_text())
    IOS_OUT.mkdir(parents=True, exist_ok=True)
    for entry in spec["images"]:
        name = entry.get("filename")
        if not name:
            continue
        base = float(entry["size"].split("x")[0])
        scale = int(entry["scale"].replace("x", ""))
        px = int(round(base * scale))
        icon = square_icon(src, px, margin=ICON_MARGIN)
        icon.save(IOS_OUT / name, format="PNG", optimize=True)
        print(f"wrote ios/{name} ({px}x{px})")


def main() -> None:
    if not SRC.is_file():
        raise SystemExit(f"Missing logo: {SRC}")
    src = Image.open(SRC).convert("RGBA")
    write_ios_icons(src)
    write_android_icons(src)


if __name__ == "__main__":
    main()
