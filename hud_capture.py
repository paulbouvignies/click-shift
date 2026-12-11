"""Capture the MyWhoosh window, even when another app or another space hides it.

ScreenCaptureKit refuses windows of a space that is not shown (error -3811), which is
the normal case here: the game is full screen. The older CGWindowList calls work.
"""

import Quartz
from PIL import Image

OWNER_NAME = "MyWhoosh"  # start of the app name in the window list


def has_permission() -> bool:
    return bool(Quartz.CGPreflightScreenCaptureAccess())


def request_permission() -> None:
    """Show the macOS prompt; the permission belongs to the app running this script."""
    Quartz.CGRequestScreenCaptureAccess()


def find_window() -> int | None:
    """Return the id of the biggest MyWhoosh window."""
    best, best_area = None, 600 * 300
    for window in Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionAll, Quartz.kCGNullWindowID) or ():
        if not str(window.get("kCGWindowOwnerName", "")).startswith(OWNER_NAME):
            continue
        bounds = window["kCGWindowBounds"]
        area = bounds["Width"] * bounds["Height"]
        if area > best_area:
            best, best_area = window["kCGWindowNumber"], area
    return best


def capture() -> Image.Image | None:
    """Return a picture of the game, or None when MyWhoosh has no window."""
    window = find_window()
    if window is None:
        return None
    image = Quartz.CGWindowListCreateImage(
        Quartz.CGRectNull, Quartz.kCGWindowListOptionIncludingWindow, window,
        Quartz.kCGWindowImageBoundsIgnoreFraming | Quartz.kCGWindowImageBestResolution)
    if image is None:
        raise RuntimeError("macOS refused the picture of the MyWhoosh window")
    size = (Quartz.CGImageGetWidth(image), Quartz.CGImageGetHeight(image))
    data = bytes(Quartz.CGDataProviderCopyData(Quartz.CGImageGetDataProvider(image)))
    return Image.frombuffer("RGB", size, data, "raw", "BGRX", Quartz.CGImageGetBytesPerRow(image), 1)
