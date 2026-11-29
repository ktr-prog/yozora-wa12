"""the icons of the whatsapp fork (wa/icons): a white speech bubble with three dots on green. needs Pillow"""
import os
import sys

from PIL import Image, ImageDraw

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "wa", "icons")
SIZES = {"Icon-60@2x.png": 120, "Icon-60@3x.png": 180, "Icon-76.png": 76, "Icon-76@2x.png": 152, "Icon-83.5@2x.png": 167,
         "Icon-40@2x.png": 80, "Icon-40@3x.png": 120, "Icon-29@2x.png": 58, "Icon-29@3x.png": 87}
TOP = (0, 168, 132)
BOTTOM = (0, 92, 75)
DOTS = (0, 110, 90)


def icon(side):
    # drawn four times larger, then reduced: smooth edges without antialiased primitives
    big = side * 4
    image = Image.new("RGB", (big, big))
    pixels = image.load()
    for y in range(big):
        t = y / (big - 1)
        color = tuple(round(a + (b - a) * t) for a, b in zip(TOP, BOTTOM))
        for x in range(big):
            pixels[x, y] = color
    draw = ImageDraw.Draw(image)
    left, top, right, bottom = big * 0.2, big * 0.24, big * 0.8, big * 0.7
    draw.rounded_rectangle((left, top, right, bottom), radius=big * 0.13, fill="white")
    # the tail at the lower left
    draw.polygon([(left + big * 0.08, bottom - big * 0.04), (left + big * 0.04, bottom + big * 0.12), (left + big * 0.24, bottom - big * 0.02)], fill="white")
    r = big * 0.045
    cy = (top + bottom) / 2
    for cx in (big * 0.37, big * 0.5, big * 0.63):
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=DOTS)
    return image.resize((side, side), Image.LANCZOS)


def main():
    os.makedirs(ROOT, exist_ok=True)
    for name, side in SIZES.items():
        icon(side).save(os.path.join(ROOT, name), optimize=True)


if __name__ == "__main__":
    sys.exit(main())
