"""Build the app icon from controller.png (right Click v2, drawn as in ui.html)."""

import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

FOLDER = Path(__file__).parent
SIZE, SCALE = 1024, 3
CONTROLLER = Image.open(FOLDER / "controller.png").convert("RGBA")


def draw_icon() -> Image.Image:
    full = SIZE * SCALE
    # macOS icon shape: 824 px rounded square inside 1024 px
    shape = Image.new("L", (full, full), 0)
    ImageDraw.Draw(shape).rounded_rectangle([100 * SCALE] * 2 + [924 * SCALE] * 2, 186 * SCALE, fill=255)
    shape = shape.resize((SIZE, SIZE), Image.LANCZOS)
    gradient = Image.linear_gradient("L").resize((SIZE, SIZE))
    plate = Image.composite(Image.new("RGB", (SIZE, SIZE), "#ffab1f"), Image.new("RGB", (SIZE, SIZE), "#ffdc5a"), gradient)

    controller = CONTROLLER.resize((750, 750), Image.LANCZOS)
    place = ((SIZE - 750) // 2, (SIZE - 750) // 2)
    shade = Image.new("L", (SIZE, SIZE), 0)
    shade.paste(controller.getchannel("A"), (place[0], place[1] + 18))
    shade = shade.filter(ImageFilter.GaussianBlur(16)).point(lambda v: v * 0.4)
    plate.paste(Image.new("RGB", plate.size, "#5a3200"), (0, 0), shade)
    plate.paste(controller, place, controller)

    icon = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    shadow = shape.filter(ImageFilter.GaussianBlur(12)).point(lambda v: v * 0.35)
    icon.putalpha(ImageChops.offset(shadow, 0, 10))
    icon.paste(plate, (0, 0), shape)
    return icon


if __name__ == "__main__":
    icon = draw_icon()
    with tempfile.TemporaryDirectory(suffix=".iconset") as folder:
        for size in (16, 32, 128, 256, 512):
            for factor, suffix in ((1, ""), (2, "@2x")):
                icon.resize((size * factor,) * 2, Image.LANCZOS).save(f"{folder}/icon_{size}x{size}{suffix}.png")
        subprocess.run(["iconutil", "-c", "icns", folder, "-o", str(FOLDER / "AppIcon.icns")], check=True)
