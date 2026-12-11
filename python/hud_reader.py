"""Read the live values (watts, cadence...) from a picture of the MyWhoosh HUD.

The HUD font is Rubik Italic, so each glyph is isolated and compared with
digits rendered from the font. This replaces macOS OCR, which misses short
numbers. Everything else (icons, "km", "%") matches no digit and is skipped.
"""

import re
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage

FONT_FILE = Path(__file__).parents[1] / "fonts" / "Rubik-Italic.ttf"

# Zones in pixels of a 3024 px wide game picture, measured from the top of the
# game area (below the black notch band): x0, y0, x1, y1, text colour, digit
# height range.
REFERENCE_WIDTH, REFERENCE_HEIGHT = 3024, 1898
ZONES = {
    "time": (1300, 74, 1730, 150, "light", (46, 62)),
    "heart_rate": (1110, 162, 1340, 254, "dark", (46, 62)),
    "power": (1345, 162, 1665, 254, "dark", (54, 74)),
    "cadence": (1670, 162, 1900, 254, "dark", (46, 62)),
    "line": (1225, 266, 1815, 318, "light", (21, 34)),
    "grade": (2790, 334, 2985, 396, "light", (28, 44)),
    "gear": (2460, 1706, 2890, 1796, "light", (50, 76)),
}
# Power zone strip Z1..Z6: the current zone is wider than the five others.
STRIP_LEFT, STRIP_WIDTH, STRIP_EXTRA = 2356, 102, 24
STRIP_ROWS = (*range(397, 408), *range(442, 452))  # above and below the labels
# Elevation profile drawn over the mini map: x0, y0, x1, y1
PROFILE = (2362, 232, 2986, 392)
PROFILE_STEP = 6           # one point every 6 px, the spacing of the dots is about 9 px
PROFILE_MIN_SPAN = 40      # px; keeps small bumps small instead of stretching them
GLYPH_SIZE = (24, 32)
MIN_SCORE = 0.84
MIN_SCORE_SMALL = 0.80  # second line: digits are only 13 px high on a 1512 px wide window


def normalise(mask: np.ndarray) -> np.ndarray:
    picture = Image.fromarray(mask.astype("uint8") * 255).resize(GLYPH_SIZE, Image.BILINEAR)
    return np.asarray(picture).astype(float) / 255


def trim(mask: np.ndarray) -> np.ndarray:
    ys, xs = np.where(mask)
    return mask[ys.min():ys.max() + 1, xs.min():xs.max() + 1]


def build_templates() -> list[tuple[str, float, np.ndarray]]:
    templates = []
    for weight in (400, 500, 700, 800, 900):
        font = ImageFont.truetype(str(FONT_FILE), 100)
        font.set_variation_by_axes([weight])
        for digit in "0123456789":
            picture = Image.new("L", (200, 200), 0)
            ImageDraw.Draw(picture).text((50, 30), digit, font=font, fill=255)
            mask = trim(np.asarray(picture) > 127)
            templates.append((digit, mask.shape[1] / mask.shape[0], normalise(mask)))
    return templates


TEMPLATES = build_templates()


def match_digit(mask: np.ndarray) -> tuple[str, float]:
    ratio = mask.shape[1] / mask.shape[0]
    glyph = normalise(mask)
    best = ("", 0.0)
    for digit, template_ratio, template in TEMPLATES:
        if abs(ratio - template_ratio) > 0.17:
            continue
        score = np.minimum(glyph, template).sum() / np.maximum(glyph, template).sum()
        if score > best[1]:
            best = (digit, score)
    return best


def read_numbers(mask: np.ndarray, heights: tuple[int, int], min_score: float = MIN_SCORE) -> list[tuple[int, str]]:
    """Return (x position, text) for each number found in a text mask."""
    labels, _ = ndimage.label(mask, structure=np.ones((3, 3)))
    glyphs = []  # x0, x1, y0, y1, char
    small = []
    for index, (rows, cols) in enumerate(ndimage.find_objects(labels), 1):
        height, width = rows.stop - rows.start, cols.stop - cols.start
        box = (cols.start, cols.stop, rows.start, rows.stop)
        if heights[0] <= height <= heights[1]:
            digit, score = match_digit(labels[rows, cols] == index)
            if score >= min_score:
                glyphs.append((*box, digit))
        elif height < heights[0] * 0.45 and height * width >= 6:
            small.append(box)
    glyphs.sort()

    numbers: list[list] = []  # first x, last x1, text
    for x0, x1, y0, y1, digit in glyphs:
        size = y1 - y0
        if numbers and x0 - numbers[-1][1] < size * 0.7:
            between = [b for b in small if numbers[-1][1] - size * 0.15 <= (b[0] + b[1]) / 2 <= x0 + size * 0.15
                       and b[2] > y0 + size * 0.6 and b[1] - b[0] < size * 0.4]
            if between or x0 - numbers[-1][1] < size * 0.25:
                numbers[-1][2] += ("." if between else "") + digit
                numbers[-1][1] = x1
                continue
        minus = any(0 <= x0 - b[1] + size * 0.1 < size * 0.45
                    and b[1] - b[0] > 1.4 * (b[3] - b[2])
                    and y0 + size * 0.25 < (b[2] + b[3]) / 2 < y0 + size * 0.75 for b in small)
        numbers.append([x0, x1, ("-" if minus else "") + digit])
    return [(x0, text) for x0, _, text in numbers]


def read_zone(game: np.ndarray) -> str | None:
    """Find the current power zone from the position of the five colour borders."""
    columns = game[list(STRIP_ROWS)].astype(float).mean(axis=0)

    def border(x: int) -> float:
        return float(np.abs(columns[x - 6:x - 1].mean(axis=0) - columns[x + 2:x + 7].mean(axis=0)).sum())

    plain = [border(STRIP_LEFT + STRIP_WIDTH * i) for i in range(1, 6)]
    moved = [border(STRIP_LEFT + STRIP_WIDTH * i + STRIP_EXTRA) for i in range(1, 6)]
    # borders to the right of the current zone are moved by its extra width
    scores = [sum(plain[:zone]) + sum(moved[zone:]) for zone in range(6)]
    best, second = sorted(scores, reverse=True)[:2]
    if best < 120 or best - second < 15:
        return None
    return str(scores.index(best) + 1)


def read_profile(game: np.ndarray) -> dict | None:
    """Follow the dotted orange elevation line.

    Returns the heights (0 to 100, left to right) and the rider position (0 to 1).
    """
    x0, y0, x1, y1 = PROFILE
    zone = game[y0:y1, x0:x1].astype(int)
    red, green, blue = zone[..., 0], zone[..., 1], zone[..., 2]
    yellow = (red > 200) & (green > 160) & (blue < 130)
    marker = np.where(yellow.mean(axis=0) > 0.6)[0]
    if not len(marker):
        return None

    orange = (red > 150) & (red - blue > 75) & (red - green > 50) & ~yellow
    orange[y1 - y0 - 50:, 2795 - x0:2845 - x0] = False  # triangle next to the grade
    steps = orange.shape[1] // PROFILE_STEP
    hits = orange[:, :steps * PROFILE_STEP].reshape(orange.shape[0], steps, PROFILE_STEP).sum(axis=2)
    hits = np.minimum(ndimage.uniform_filter1d(hits.astype(float), 3, axis=0), 3)
    if (hits.max(axis=0) > 0.5).mean() < 0.6:
        return None

    # smoothest path through the orange dots (other riders are orange spots too)
    rows = np.arange(hits.shape[0])
    jump = 0.12 * np.abs(rows[:, None] - rows[None, :])
    score = hits[:, 0]
    origins = []
    for step in range(1, steps):
        total = score[None, :] - jump
        origin = total.argmax(axis=1)
        origins.append(origin)
        score = total[rows, origin] + hits[:, step]
    path = [int(score.argmax())]
    for origin in reversed(origins):
        path.append(int(origin[path[-1]]))
    heights = -ndimage.uniform_filter1d(np.array(path[::-1], float), 3)

    low, high = heights.min(), heights.max()
    span = max(high - low, PROFILE_MIN_SPAN)
    return {"heights": [round(float(h - low) / span * 100) for h in heights],
            "position": round(float(marker.mean()) / (x1 - x0), 3)}


def band_height(picture: Image.Image) -> int:
    """Height of a possible window title bar or black notch band at the top, 0 if none."""
    grey = np.asarray(picture.convert("L")).astype(int)
    # both are plain on the right side (the title is on the left), then the game starts abruptly
    side = grey[:, round(picture.width * 0.6):round(picture.width * 0.95)]
    top = 0
    while top < picture.height // 12 and np.ptp(side[top]) < 12 and abs(side[top].mean() - side[0].mean()) < 6:
        top += 1
    if top < 10 or np.abs(side[top + 1] - side[top - 1]).mean() < 8:
        return 0
    return top


def game_area(picture: Image.Image, top: int) -> np.ndarray:
    """Remove the top rows and scale to the reference width."""
    picture = picture.crop((0, top, picture.width, picture.height))
    if picture.width != REFERENCE_WIDTH:
        height = round(picture.height * REFERENCE_WIDTH / picture.width)
        picture = picture.resize((REFERENCE_WIDTH, height), Image.BICUBIC)
    return np.asarray(picture)


def read_hud(picture: Image.Image) -> dict:
    """Return the HUD values as text, plus the elevation profile; None for a value that cannot be read."""
    picture = picture.convert("RGB")
    # a plain sky looks like a title bar too: keep the reading that finds the most values
    readings = [read_game(game_area(picture, top)) for top in sorted({0, band_height(picture)}, reverse=True)]
    return max(readings, key=lambda values: sum(value is not None for value in values.values()))


def read_game(game: np.ndarray) -> dict:
    found = {}
    for name, (x0, y0, x1, y1, colour, heights) in ZONES.items():
        if name == "gear":  # the only zone attached to the bottom of the window
            y0, y1 = (y + game.shape[0] - REFERENCE_HEIGHT for y in (y0, y1))
        zone = game[y0:y1, x0:x1]
        mask = zone.max(axis=2) < 150 if colour == "dark" else zone.min(axis=2) > 200
        found[name] = [text for _, text in read_numbers(mask, heights, MIN_SCORE_SMALL if name == "line" else MIN_SCORE)]
        if name == "line" and len(found[name]) != 3:  # digits cut in two: accept greyer pixels
            mask = zone.min(axis=2) > 170
            found[name] = [text for _, text in read_numbers(mask, heights, MIN_SCORE_SMALL)]
    values = {name: found[name][0] if len(found[name]) == 1 else None
              for name in ("heart_rate", "power", "cadence", "grade", "gear")}
    # second line: speed, average watts, distance
    line = found["line"] if len(found["line"]) == 3 else [None] * 3
    values["speed"], _, values["distance"] = line
    # the reader sees the colons as dots
    clock = found["time"][0].replace(".", ":") if len(found["time"]) == 1 else ""
    values["time"] = clock if re.fullmatch(r"(\d+:)?\d{1,2}:\d\d", clock) else None
    values["zone"] = read_zone(game)
    values["profile"] = read_profile(game)
    return values


if __name__ == "__main__":
    import sys
    print(read_hud(Image.open(sys.argv[1])))
