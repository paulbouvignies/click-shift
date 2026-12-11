"""Cut the two static fonts used by the overlay out of Rubik Italic (needs fonttools)."""

from pathlib import Path

from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

FOLDER = Path(__file__).parents[1] / "fonts"

if __name__ == "__main__":
    for weight, name in ((600, "HudSemiBold"), (800, "HudExtraBold")):
        font = instancer.instantiateVariableFont(TTFont(FOLDER / "Rubik-Italic.ttf"), {"wght": weight})
        for record in font["name"].names:
            if record.nameID in (1, 3, 4, 6, 16):
                record.string = name
            elif record.nameID in (2, 17):
                record.string = "Regular"
        font["OS/2"].usWeightClass = weight
        font.save(FOLDER / f"{name}.ttf")
