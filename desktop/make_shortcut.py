"""Draws ORBIT Desk's icon (desktop/orbit.ico: a thin cyan ring around a dark orb, with Pillow) and puts an
"ORBIT Desk" shortcut on the Windows Desktop. The shortcut starts orbit_desktop.py with pythonw, so no console opens.

    python make_shortcut.py              icon + Desktop shortcut
    python make_shortcut.py --icon       only the icon
    python make_shortcut.py --to <dir>   the shortcut goes in <dir> instead of the Desktop
"""
from __future__ import annotations

import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ICON = HERE / "orbit.ico"
SIZES = (16, 20, 24, 32, 40, 48, 64, 128, 256)
CYAN = (89, 217, 255)


def _frame(size: int):
    """One icon size, drawn 4x larger and scaled down so the thin ring stays smooth (and at least ~1 px wide)."""
    from PIL import Image, ImageDraw, ImageFilter
    k = 4
    S = size * k
    c = S / 2
    orb_r, ring_r = S * 0.335, S * 0.44
    ring_w = max(S * 0.019, k * 1.1)

    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    for i in range(72):                                   # the orb: obsidian, lit softly from the upper left
        t = i / 71
        r = orb_r * (1 - t * 0.985)
        ox, oy = -orb_r * 0.30 * t, -orb_r * 0.34 * t
        col = tuple(int(a + (b - a) * t ** 1.7) for a, b in zip((3, 5, 9), (36, 50, 68)))
        d.ellipse((c + ox - r, c + oy - r, c + ox + r, c + oy + r), fill=col + (255,))
    rim = Image.new("RGBA", (S, S), (0, 0, 0, 0))         # a faint cyan edge on the orb
    ImageDraw.Draw(rim).ellipse((c - orb_r, c - orb_r, c + orb_r, c + orb_r), outline=CYAN + (110,),
                                width=max(1, int(S * 0.009)))
    im = Image.alpha_composite(im, rim)

    ring = Image.new("RGBA", (S, S), (0, 0, 0, 0))        # the thin ring and its satellite
    rd = ImageDraw.Draw(ring)
    rd.ellipse((c - ring_r, c - ring_r, c + ring_r, c + ring_r), outline=CYAN + (255,), width=int(round(ring_w)))
    sx, sy, sr = c + ring_r * 0.766, c - ring_r * 0.643, ring_w * 1.7          # 40 degrees up and to the right
    rd.ellipse((sx - sr, sy - sr, sx + sr, sy + sr), fill=(225, 248, 255, 255))
    glow = ring.filter(ImageFilter.GaussianBlur(S * 0.022))
    glow.putalpha(glow.getchannel("A").point(lambda a: int(a * 0.75)))
    im = Image.alpha_composite(Image.alpha_composite(im, glow), ring)
    return im.resize((size, size), Image.LANCZOS)


def draw_icon() -> Path:
    frames = {s: _frame(s) for s in SIZES}
    frames[256].save(ICON, format="ICO", sizes=[(s, s) for s in SIZES],
                     append_images=[frames[s] for s in SIZES if s != 256])
    return ICON


def make_shortcut(folder: Path | None = None) -> Path:
    try:
        import win32com.client
    except ImportError:
        sys.exit("pywin32 is needed for the shortcut: python -m pip install pywin32")
    shell = win32com.client.Dispatch("WScript.Shell")
    dest = Path(folder) if folder else Path(shell.SpecialFolders("Desktop"))      # follows a OneDrive Desktop too
    pyw = Path(sys.executable).with_name("pythonw.exe")
    if not pyw.exists():
        pyw = Path(shutil.which("pythonw") or "pythonw.exe")
    path = dest / "ORBIT Desk.lnk"
    lnk = shell.CreateShortCut(str(path))
    lnk.TargetPath = str(pyw)
    lnk.Arguments = f'"{HERE / "orbit_desktop.py"}"'
    lnk.WorkingDirectory = str(HERE)
    lnk.IconLocation = f"{ICON},0"
    lnk.Description = "ORBIT Desk: Ethan's intelligence OS on the big screen"
    lnk.Save()
    return path


if __name__ == "__main__":
    args = sys.argv[1:]
    print("icon:", draw_icon())
    if "--icon" not in args:
        to = Path(args[args.index("--to") + 1]) if "--to" in args and args.index("--to") + 1 < len(args) else None
        print("shortcut:", make_shortcut(to))
