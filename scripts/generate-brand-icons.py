#!/usr/bin/env python3
"""Generate the Code Particles icon set and README logo from the artwork.

Source art: `assets/brand/particles-source.png` (black particle splatter
on opaque white, supplied by the brand owner). The white background is
keyed out, the artwork is trimmed and placed on a white rounded square
for app icons. Run from the repo root: `python3 scripts/generate-brand-icons.py`.
The .icns bundle needs macOS `iconutil`; it is skipped elsewhere.
"""
import shutil
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, ImageOps

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "assets/brand/particles-source.png"
INK = (12, 25, 21)


def load_art():
    """Return the particle artwork as transparent RGBA, trimmed to content."""
    src = Image.open(SOURCE).convert("RGB")
    gray = src.convert("L")
    alpha = ImageOps.invert(gray).point(lambda v: min(255, int(v * 1.6)))
    art = Image.new("RGBA", src.size, INK + (255,))
    art.putalpha(alpha)
    bbox = alpha.getbbox()
    if bbox:
        art = art.crop(bbox)
    # Pad to square with a small margin so edges keep breathing room.
    pad = int(max(art.size) * 0.04)
    square = Image.new("RGBA", (art.width + pad * 2, art.height + pad * 2), (0, 0, 0, 0))
    square.paste(art, (pad, pad), art)
    side = max(square.size)
    canvas = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    canvas.paste(square, ((side - square.width) // 2, (side - square.height) // 2), square)
    return canvas


def make_master(art, size=1024):
    base = Image.new("RGBA", (size, size), (255, 255, 255, 255))
    inset = int(size * 0.92)
    resized = art.resize((inset, inset), Image.LANCZOS)
    base.alpha_composite(resized, ((size - inset) // 2, (size - inset) // 2))
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size - 1, size - 1], radius=int(size * 0.22), fill=255)
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.paste(base, (0, 0), mask)
    return out


def save_size(master, path, px):
    path.parent.mkdir(parents=True, exist_ok=True)
    master.resize((px, px), Image.LANCZOS).save(path)
    print(f"wrote {path.relative_to(ROOT)} ({px}x{px})")


def make_icns(master):
    if not shutil.which("iconutil"):
        print("iconutil not found — skipping .icns (build on macOS to regenerate)")
        return
    specs = [("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
             ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
             ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
             ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
             ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)]
    with tempfile.TemporaryDirectory() as td:
        iconset = Path(td) / "code-particles.iconset"
        iconset.mkdir()
        for name, px in specs:
            master.resize((px, px), Image.LANCZOS).save(iconset / name)
        out = ROOT / "src-tauri/icons/icon.icns"
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(out)], check=True)
        print(f"wrote {out.relative_to(ROOT)}")


def font(size, bold=True):
    names = ["Arial Bold.ttf" if bold else "Arial.ttf", "Helvetica.ttc", "DejaVuSans-Bold.ttf"]
    candidates = [Path("/System/Library/Fonts/Supplemental"), Path("/System/Library/Fonts"),
                  Path("/usr/share/fonts/truetype/dejavu")]
    for base in candidates:
        for name in names:
            p = base / name
            if p.exists():
                return ImageFont.truetype(str(p), size)
    return ImageFont.load_default()


def make_logo(art):
    w, h = 1600, 500
    img = Image.new("RGBA", (w, h), (250, 250, 247, 255))
    mark = art.resize((440, 440), Image.LANCZOS)
    img.alpha_composite(mark, (w - 530, 30))
    d = ImageDraw.Draw(img)
    d.text((90, 175), "Code Particles", font=font(118), fill=(13, 22, 32, 255))
    d.text((94, 315), "A personal knowledge base that builds itself", font=font(42, bold=False), fill=(91, 100, 114, 255))
    out = ROOT / "logo.png"
    img.convert("RGB").save(out)
    print(f"wrote {out.relative_to(ROOT)} ({w}x{h})")


def main():
    art = load_art()
    master = make_master(art)
    icons = ROOT / "src-tauri/icons"
    save_size(master, icons / "32x32.png", 32)
    save_size(master, icons / "128x128.png", 128)
    save_size(master, icons / "128x128@2x.png", 256)
    save_size(master, icons / "icon.png", 512)
    make_icns(master)
    ico_path = icons / "icon.ico"
    master.save(ico_path, format="ICO",
                sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
    print(f"wrote {ico_path.relative_to(ROOT)}")
    ext = ROOT / "extension"
    for px in (16, 48, 128):
        save_size(master, ext / f"icon{px}.png", px)
    save_size(master, ROOT / "public/favicon.png", 64)
    save_size(master, ROOT / "src/assets/logo.png", 256)
    make_logo(art)


if __name__ == "__main__":
    main()
