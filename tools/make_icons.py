"""Render the overlay icons (macOS SF Symbols) to PNG files. Run again after editing ICONS."""

from pathlib import Path

from AppKit import (NSBitmapImageRep, NSColor, NSCompositingOperationSourceOver, NSDeviceRGBColorSpace,
                    NSGraphicsContext, NSImage, NSImageSymbolConfiguration)
from Foundation import NSMakeRect, NSZeroRect

ICONS = {
    "distance": "point.topleft.down.to.point.bottomright.curvepath.fill",
    "speed": "gauge.with.dots.needle.67percent",
    "time": "stopwatch.fill",
    "grade": "mountain.2.fill",
    "gear": "gearshape.fill",
    "cadence": "arrow.trianglehead.2.clockwise.rotate.90",
    "power": "bolt.circle.fill",
    "heart_rate": "heart.fill",
}
COLOURS = {"white": (1, 1, 1), "dark": (0.12, 0.14, 0.19)}
SIZE = 160
FOLDER = Path(__file__).parents[1] / "icons"

if __name__ == "__main__":
    FOLDER.mkdir(exist_ok=True)
    for name, symbol in ICONS.items():
        for label, rgb in COLOURS.items():
            # two-tone symbols: the bolt takes the first colour, its disc the second
            inner = COLOURS["dark" if label == "white" else "white"] if symbol == "bolt.circle.fill" else rgb
            first = NSColor.colorWithSRGBRed_green_blue_alpha_(*inner, 1)
            colour = NSColor.colorWithSRGBRed_green_blue_alpha_(*rgb, 1)
            config = NSImageSymbolConfiguration.configurationWithPointSize_weight_(120, 0.4)
            config = config.configurationByApplyingConfiguration_(
                NSImageSymbolConfiguration.configurationWithPaletteColors_([first, colour]))
            image = NSImage.imageWithSystemSymbolName_accessibilityDescription_(symbol, None)
            if image is None:
                raise SystemExit(f"unknown symbol: {symbol}")
            image = image.imageWithSymbolConfiguration_(config)
            width, height = image.size()
            scale = SIZE / max(width, height)
            width, height = width * scale, height * scale
            bitmap = NSBitmapImageRep.alloc().initWithBitmapDataPlanes_pixelsWide_pixelsHigh_bitsPerSample_samplesPerPixel_hasAlpha_isPlanar_colorSpaceName_bytesPerRow_bitsPerPixel_(
                None, SIZE, SIZE, 8, 4, True, False, NSDeviceRGBColorSpace, 0, 0)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.setCurrentContext_(NSGraphicsContext.graphicsContextWithBitmapImageRep_(bitmap))
            image.drawInRect_fromRect_operation_fraction_(
                NSMakeRect((SIZE - width) / 2, (SIZE - height) / 2, width, height),
                NSZeroRect, NSCompositingOperationSourceOver, 1)
            NSGraphicsContext.restoreGraphicsState()
            bitmap.representationUsingType_properties_(4, None).writeToFile_atomically_(
                str(FOLDER / f"{name}-{label}.png"), True)
