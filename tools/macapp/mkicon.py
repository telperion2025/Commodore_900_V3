#!/usr/bin/env python3
"""mkicon.py OUT.png - draw the 1024x1024 app icon for Commodore 900.app.

House artwork (no Commodore logo or trademark art): a cream workstation
monitor on a dark tile, its white hi-res screen showing a Coherent
root prompt and "900" in a hand-drawn 5x7 pixel font.  Needs Pillow.
The committed icon-1024.png is this script's output, so building the
app does not need Pillow.
"""
import sys

from PIL import Image, ImageDraw

S = 1024
GLYPHS = {   # 5x7, rows top to bottom, '#' = ink
    '9': [" ### ", "#   #", "#   #", " ####", "    #", "   # ", " ##  "],
    '0': [" ### ", "#   #", "#  ##", "# # #", "##  #", "#   #", " ### "],
    '#': [" # # ", " # # ", "#####", " # # ", "#####", " # # ", " # # "],
    '_': ["     ", "     ", "     ", "     ", "     ", "     ", "#####"],
    ' ': ["     "] * 7,
}


def text(d, x, y, s, px, ink):
    for ch in s:
        for r, row in enumerate(GLYPHS[ch]):
            for c, v in enumerate(row):
                if v == '#':
                    d.rectangle([x + c * px, y + r * px,
                                 x + (c + 1) * px - 1, y + (r + 1) * px - 1],
                                fill=ink)
        x += 6 * px
    return x


def main(out):
    im = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    # macOS-style rounded tile (824 px body on the 1024 canvas)
    d.rounded_rectangle([100, 100, 924, 924], radius=185,
                        fill=(38, 44, 52, 255))
    # monitor case, bezel, screen
    d.rounded_rectangle([170, 190, 854, 720], radius=40,
                        fill=(222, 214, 192, 255))
    d.rounded_rectangle([212, 228, 812, 676], radius=18,
                        fill=(60, 60, 60, 255))
    d.rectangle([236, 250, 788, 654], fill=(250, 250, 246, 255))
    # stand and keyboard
    d.polygon([(452, 720), (572, 720), (600, 780), (424, 780)],
              fill=(200, 192, 170, 255))
    d.rounded_rectangle([250, 790, 774, 850], radius=14,
                        fill=(222, 214, 192, 255))
    for k in range(9):
        x = 274 + k * 54
        d.rounded_rectangle([x, 804, x + 42, 836], radius=5,
                            fill=(186, 178, 158, 255))
    # screen text: "900" big, a root prompt below
    ink = (16, 16, 16, 255)
    text(d, 312, 300, '900', 22, ink)
    text(d, 268, 560, '# _', 10, ink)
    # power LED
    d.ellipse([786, 690, 800, 704], fill=(90, 200, 110, 255))
    im.save(out)


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else 'icon-1024.png')
