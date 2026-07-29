"""
Erzeugt assets/solidtime.icns aus dem Solidtime-Logo (assets/solidtime-512.png).

Rundet die Ecken zu einem macOS-typischen Squircle ab und rendert alle für ein
.icns benötigten Größen. Danach wird per `iconutil` das Bundle-Icon gebaut.

Neu ziehen bei Logo-Änderung:
    curl -s https://<instanz>/favicons/android-chrome-512x512.png -o assets/solidtime-512.png
    .venv/bin/python make_icon.py
"""

import subprocess
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent
SRC = ROOT / "assets" / "solidtime-512.png"
ICONSET = ROOT / "assets" / "solidtime.iconset"
ICNS = ROOT / "assets" / "solidtime.icns"

# macOS-Squircle-Annäherung: Eckenradius ~22,37 % der Kantenlänge.
CORNER_RATIO = 0.2237


def rounded(img: Image.Image, radius_ratio: float = CORNER_RATIO) -> Image.Image:
    """Gibt das Bild mit abgerundeten, transparenten Ecken zurück."""
    img = img.convert("RGBA")
    w, h = img.size
    radius = int(min(w, h) * radius_ratio)
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, w - 1, h - 1], radius=radius, fill=255)
    out = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    out.paste(img, (0, 0), mask)
    return out


def main() -> None:
    # 512 -> 1024 hochskalieren, dann abrunden: der 1024-Master ist die Quelle
    # für alle Downscales, damit die Rundung überall proportional & antialiased ist.
    master = Image.open(SRC).convert("RGBA").resize((1024, 1024), Image.LANCZOS)
    master = rounded(master)

    ICONSET.mkdir(parents=True, exist_ok=True)
    # (Basisgröße, @2x?) -> Dateiname laut Apple-iconset-Konvention
    specs = [
        (16, 1), (16, 2), (32, 1), (32, 2), (128, 1),
        (128, 2), (256, 1), (256, 2), (512, 1), (512, 2),
    ]
    for base, scale in specs:
        px = base * scale
        name = f"icon_{base}x{base}{'@2x' if scale == 2 else ''}.png"
        master.resize((px, px), Image.LANCZOS).save(ICONSET / name)

    subprocess.run(
        ["iconutil", "-c", "icns", str(ICONSET), "-o", str(ICNS)], check=True
    )
    print(f"Fertig: {ICNS.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
