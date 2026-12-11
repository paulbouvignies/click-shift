"""Read numbers drawn with the HUD font. Run: python -m unittest discover python/tests"""

import sys
import unittest
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, str(Path(__file__).parents[1]))
import hud_reader  # noqa: E402

BACKGROUND = (22, 29, 46)


def font(weight: int, size: int) -> ImageFont.FreeTypeFont:
    result = ImageFont.truetype(str(hud_reader.FONT_FILE), size)
    result.set_variation_by_axes([weight])
    return result


def read(text: str, weight: int, size: int, heights: tuple[int, int]) -> list[str]:
    picture = Image.new("L", (500, 150), 0)
    ImageDraw.Draw(picture).text((60, 20), text, font=font(weight, size), fill=255)
    return [number for _, number in hud_reader.read_numbers(np.asarray(picture) > 200, heights)]


def ride(half_size: bool) -> Image.Image:
    """A fake game picture with every value the reader knows, except the elevation."""
    picture = Image.new("RGB", (3024, 1898), BACKGROUND)
    draw = ImageDraw.Draw(picture)
    draw.rectangle((1060, 157, 1970, 262), fill="white")

    def write(text, x, y, weight, size, colour="white"):
        draw.text((x, y), text, font=font(weight, size), fill=colour, anchor="lm")

    write("1:02:33", 1380, 112, 700, 76)
    write("142", 1180, 209, 400, 76, (60, 67, 80))
    write("215", 1420, 209, 800, 90, (60, 67, 80))
    write("88", 1750, 209, 400, 76, (60, 67, 80))
    for text, x, weight in (("34", 1290, 700), ("km/h", 1345, 400), ("198", 1450, 700),
                            ("W(Avg)", 1530, 400), ("12.4", 1680, 700), ("km", 1765, 400)):
        write(text, x, 292, weight, 36)
    write("-3", 2850, 366, 700, 50)
    write("15", 2620, 1752, 800, 88)
    # power zone strip, zone 3 is the wide one
    colours = ((130, 135, 140), (76, 104, 120), (53, 181, 106), (121, 111, 77), (117, 89, 79), (95, 60, 61))
    x = hud_reader.STRIP_LEFT
    for number, colour in enumerate(colours, 1):
        width = hud_reader.STRIP_WIDTH + (hud_reader.STRIP_EXTRA if number == 3 else 0)
        draw.rectangle((x, 396, x + width - 1, 453), fill=colour)
        x += width
    return picture.resize((1512, 949), Image.BOX) if half_size else picture


class ReaderTest(unittest.TestCase):
    def test_whole_numbers(self):
        for value in range(0, 1300, 7):
            with self.subTest(value=value):
                self.assertEqual(read(str(value), 800, 90, (54, 74)), [str(value)])

    def test_decimals_and_negative_grades(self):
        for tenths in range(0, 200, 3):
            for text in (f"{tenths / 10:.1f}", f"-{tenths / 10:.1f}"):
                with self.subTest(text=text):
                    self.assertEqual(read(text, 700, 50, (28, 44)), [text])

    def test_full_picture(self):
        expected = {"time": "1:02:33", "heart_rate": "142", "power": "215", "cadence": "88", "speed": "34",
                    "distance": "12.4", "grade": "-3", "gear": "15", "zone": "3", "profile": None}
        for half_size in (False, True):
            with self.subTest(half_size=half_size):
                self.assertEqual(hud_reader.read_hud(ride(half_size)), expected)

    def test_menu_has_no_values(self):
        values = hud_reader.read_hud(Image.new("RGB", (1512, 949), (240, 242, 245)))
        self.assertFalse(any(values.values()))


if __name__ == "__main__":
    unittest.main()
