#!/usr/bin/env python3
"""Generate the macOS AppIcon asset catalog from the brand artwork.

Source: repo-root assets/brand/particles-source.png (supplied artwork).
Writes PNGs + Contents.json into Resources/Assets.xcassets/AppIcon.appiconset.
Run from repo root: python3 native/CodeParticles/script/generate-icon.py
"""
import json
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent.parent.parent
SOURCE = ROOT / "assets/brand/particles-source.png"
OUT = ROOT / "native/CodeParticles/Resources/Assets.xcassets/AppIcon.appiconset"

SLOTS = [
    ("16x16", "1x", 16), ("16x16", "2x", 32),
    ("32x32", "1x", 32), ("32x32", "2x", 64),
    ("128x128", "1x", 128), ("128x128", "2x", 256),
    ("256x256", "1x", 256), ("256x256", "2x", 512),
    ("512x512", "1x", 512), ("512x512", "2x", 1024),
]


def main():
    art = Image.open(SOURCE).convert("RGB")
    # Pad to square (source already square; keep generic) then white bg.
    side = max(art.size)
    canvas = Image.new("RGB", (side, side), (255, 255, 255))
    canvas.paste(art, ((side - art.width) // 2, (side - art.height) // 2))
    OUT.mkdir(parents=True, exist_ok=True)
    images = []
    for size_label, scale, px in SLOTS:
        name = f"Icon-{px}.png"
        canvas.resize((px, px), Image.LANCZOS).save(OUT / name)
        images.append({
            "filename": name,
            "idiom": "mac",
            "scale": scale,
            "size": size_label,
        })
    contents = {
        "images": images,
        "info": {"author": "xcode", "version": 1},
    }
    (OUT / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")
    print(f"wrote {len(images)} icons to {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
