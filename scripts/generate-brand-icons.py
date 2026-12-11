#!/usr/bin/env python3
"""Generate the Code Particles icon set and README logo.

Art: a small constellation of connected particles (nodes + edges) on a
deep-navy rounded square. Deterministic — no external assets. Run from
the repo root: `python3 scripts/generate-brand-icons.py`.
The .icns bundle needs macOS `iconutil`; it is skipped elsewhere.
"""
import shutil
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent

BG_TOP = (9, 13, 26)
BG_BOTTOM = (20, 27, 51)
CYAN = (34, 211, 238)
VIOLET = (167, 139, 250)
WHITE = (240, 249, 255)

# (x, y, radius, color) in 0..1 coordinates, connected constellation.
NODES = [
    (0.30, 0.62, 0.052, CYAN),
    (0.38, 0.38, 0.045, VIOLET),
    (0.52, 0.28, 0.058, CYAN),
    (0.66, 0.38, 0.044, WHITE),
    (0.73, 0.58, 0.050, VIOLET),
    (0.61, 0.73, 0.046, CYAN),
    (0.42, 0.74, 0.053, VIOLET),
    (0.51, 0.52, 0.038, WHITE),
    (0.35, 0.50, 0.034, CYAN),
]
EDGES = [(0, 1), (0, 7), (0, 8), (1, 2), (1, 8), (2, 3), (2, 7), (3, 4),
         (3, 7), (4, 5), (4, 7), (5, 6), (5, 7), (6, 7), (6, 8)]
STRAYS = [(0.18, 0.30, 0.016), (0.82, 0.28, 0.014), (0.84, 0.74, 0.018),
          (0.20, 0.80, 0.012), (0.58, 0.16, 0.012)]


def vertical_gradient(size, top, bottom):
    img = Image.new("RGB", (1, size))
    for y in range(size):
        t = y / max(size - 1, 1)
        img.putpixel((0, y), tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    return img.resize((size, size))


def draw_constellation(draw, size, alpha=255):
    pts = [(x * size, y * size) for x, y, _, _ in NODES]
    for a, b in EDGES:
        draw.line([pts[a], pts[b]], fill=(56, 189, 248, int(150 * alpha / 255)), width=max(2, size // 90))
    for (x, y, r, color), (px, py) in zip(NODES, pts):
        rad = r * size
        draw.ellipse([px - rad, py - rad, px + rad, py + rad], fill=color + (alpha,))
        core = rad * 0.45
        draw.ellipse([px - core, py - core, px + core, py + core], fill=WHITE + (alpha,))
    for x, y, r in STRAYS:
        rad = r * size
        draw.ellipse([(x * size) - rad, (y * size) - rad, (x * size) + rad, (y * size) + rad],
                     fill=CYAN + (int(120 * alpha / 255),))


def make_master(size=1024):
    img = vertical_gradient(size, BG_TOP, BG_BOTTOM).convert("RGBA")
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([size * 0.18, size * 0.15, size * 0.55, size * 0.52], fill=CYAN + (46,))
    gd.ellipse([size * 0.48, size * 0.48, size * 0.88, size * 0.88], fill=VIOLET + (40,))
    glow = glow.filter(ImageFilter.GaussianBlur(size // 18))
    img.alpha_composite(glow)
    draw_constellation(ImageDraw.Draw(img), size)
    # Rounded-square mask (app-icon style).
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size - 1, size - 1], radius=int(size * 0.22), fill=255)
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.paste(img, (0, 0), mask)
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


def make_logo():
    w, h = 1600, 500
    img = vertical_gradient(h, BG_TOP, BG_BOTTOM).resize((w, h)).convert("RGBA")
    glow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([w * 0.58, -h * 0.4, w * 1.05, h * 0.55], fill=CYAN + (38,))
    gd.ellipse([w * 0.62, h * 0.5, w * 1.12, h * 1.35], fill=VIOLET + (34,))
    img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(60)))
    d = ImageDraw.Draw(img)
    # Constellation mark on the right.
    mark = Image.new("RGBA", (460, 460), (0, 0, 0, 0))
    draw_constellation(ImageDraw.Draw(mark), 460)
    img.alpha_composite(mark, (w - 560, 20))
    d.text((90, 175), "Code Particles", font=font(118), fill=WHITE + (255,))
    d.text((94, 315), "A personal knowledge base that builds itself", font=font(42, bold=False), fill=(148, 163, 184, 255))
    out = ROOT / "logo.png"
    img.convert("RGB").save(out)
    print(f"wrote {out.relative_to(ROOT)} ({w}x{h})")


def main():
    master = make_master()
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
    make_logo()


if __name__ == "__main__":
    main()
