"""Build the Windows app icons from logo.png.

Usage (from the repo root):
    python tools/make_icon.py

Writes into flutter_app/windows/runner/resources/:
  app_icon.ico      the normal icon (logo cropped to its shape)
  app_icon_rec.ico  the recording icon (same logo with a red dot at the top
                    right corner; the runner blinks it while recording)

Both files hold 10 sizes (16 to 256 px). Needs Pillow: pip install pillow
"""

from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "logo.png"
OUT_DIR = ROOT / "flutter_app" / "windows" / "runner" / "resources"
SIZES = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256]

PAD = 0.02          # small breathing room around the logo
DOT_X, DOT_Y = 0.76, 0.24   # dot centre (fraction of the icon)
DOT_R = 0.12        # dot radius (small, like an LED)
DOT_RING = 0.025    # thin dark outline so the dot stays crisp on pink
DOT_COLOR = (255, 255, 255, 255)  # white dot
DOT_RING_COLOR = (70, 0, 24, 255)  # dark maroon from the logo


def make_frame(logo: Image.Image, size: int, with_dot: bool) -> Image.Image:
    """One icon frame, drawn at 4x and downsampled for smooth edges."""
    s = size * 4
    pad = round(s * PAD)
    canvas = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    base = logo.resize((s - 2 * pad, s - 2 * pad), Image.LANCZOS)
    canvas.paste(base, (pad, pad), base)
    if with_dot:
        draw = ImageDraw.Draw(canvas)
        cx, cy, r, ring = s * DOT_X, s * DOT_Y, s * DOT_R, s * DOT_RING
        draw.ellipse([cx - r - ring, cy - r - ring, cx + r + ring, cy + r + ring],
                     fill=DOT_RING_COLOR)
        draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=DOT_COLOR)
    return canvas.resize((size, size), Image.LANCZOS)


def write_ico(frames: list[Image.Image], path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    frames[-1].save(path, format="ICO", sizes=[(s, s) for s in SIZES],
                    append_images=frames[:-1])
    print(f"wrote {path.relative_to(ROOT)} ({len(SIZES)} sizes)")


def main() -> None:
    if not SRC.exists():
        raise SystemExit(f"logo not found: {SRC}")
    raw = Image.open(SRC).convert("RGBA")
    # Drop the transparent margin so the icon fills more of the taskbar slot.
    logo = raw.crop(raw.getbbox())
    write_ico([make_frame(logo, s, False) for s in SIZES], OUT_DIR / "app_icon.ico")
    write_ico([make_frame(logo, s, True) for s in SIZES], OUT_DIR / "app_icon_rec.ico")


if __name__ == "__main__":
    main()
