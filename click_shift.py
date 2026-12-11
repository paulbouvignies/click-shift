#!/usr/bin/env python3
"""Zwift Click v2 -> MyWhoosh gear shifting.

Connects to the Zwift Click v2 pucks over BLE, decodes button presses and reads
the MyWhoosh HUD. It is started by the Click Shift app (launcher/), which sends
the keys and draws the overlay: see emit(). Mapping: buttons.json, written by
the app window (defaults: DEFAULT_MAPPING).

Protocol notes come from OpenBikeControl/bikecontrol (lib/bluetooth/devices/zwift):
- pucks advertise manufacturer id 0x094A, first byte 0x0A = right, 0x0B = left
- write "RideOn" to the sync RX characteristic to start the session
- button frames arrive with opcode 0x23 followed by a protobuf message whose
  field 1 is a bitmap; a cleared bit means the button is pressed
- the left puck is locked by Zwift. Workaround from the GPL-era BikeControl
  code (tag gpl3): after RideOn send FF 04 00; when the puck answers
  "ff 05 00 .." (stopped) send RESET (opcode 0x18) so it reboots, then
  reconnect and handshake again
"""

import asyncio
import json
import logging
import os
import re
import subprocess
import sys
import threading
import time
from pathlib import Path

from bleak import BleakClient, BleakScanner

import hud_capture
import hud_reader

ZWIFT_MANUFACTURER_ID = 0x094A
DEVICE_TYPES = {0x0A: "right", 0x0B: "left"}
SIDE_TYPES = {side: code for code, side in DEVICE_TYPES.items()}

ASYNC_CHAR = "00000002-19ca-4651-86e5-fa29dcdd09d1"
SYNC_RX_CHAR = "00000003-19ca-4651-86e5-fa29dcdd09d1"
SYNC_TX_CHAR = "00000004-19ca-4651-86e5-fa29dcdd09d1"
RIDE_ON = b"RideOn"
START_CLICK_V2 = RIDE_ON + bytes([0x02, 0x03])
VENDOR_START = bytes([0xFF, 0x04, 0x00])
STOPPED_PREFIX = bytes([0xFF, 0x05, 0x00])
OPCODE_RESET = bytes([0x18])
# Reset the left puck this often (seconds, 0 = off). It goes silent about 50 s
# after connecting, without any "stopped" frame, so reset before that.
LEFT_RESET_INTERVAL = 40

OPCODE_CONTROLLER_NOTIFICATION = 0x23
OPCODE_BATTERY = 0x19

BUTTONS = {
    0x00001: "left",
    0x00002: "up",
    0x00004: "right",
    0x00008: "down",
    0x00010: "a",
    0x00020: "b",
    0x00040: "y",
    0x00080: "z",
    0x00100: "minus",  # left puck shift button
    0x01000: "plus",   # right puck shift button
}

# The left puck also relays the right puck's buttons: keep each side to its own
# buttons, or every right-side press would be sent twice.
SIDE_BUTTONS = {
    "left": {"up", "down", "left", "right", "minus"},
    "right": {"a", "b", "y", "z", "plus"},
}

# Action run by the app (launcher/Keys.swift) -> label shown in the window.
# "key:x" sends the key x to MyWhoosh.
ACTION_LABELS = {
    "shift_up": "Vitesse +",     # MyWhoosh key K
    "shift_down": "Vitesse −",   # MyWhoosh key I
    "volume_up": "Volume +",
    "volume_down": "Volume −",
    "mute": "Couper le son",
    "play_pause": "Lecture / pause",
    "next_track": "Piste suivante",
    "previous_track": "Piste précédente",
    "hud_toggle": "Afficher / masquer le HUD",
}
KEY_ACTION = re.compile(r"key:([a-z0-9]|up|down|left|right|space)")
DEFAULT_MAPPING = {
    "b": "shift_up",
    "plus": "shift_down",
    "up": "volume_up",
    "down": "volume_down",
    "minus": "play_pause",
}
# Choices made in the window; DEFAULT_MAPPING is used while this file does not exist.
MAPPING_FILE = Path(__file__).with_name("buttons.json")

# Seconds between two readings of the MyWhoosh HUD .
HUD_INTERVAL = 1.0
# After a gear change, read again this soon: MyWhoosh needs a moment to show the new gear.
HUD_SHIFT_DELAY = 0.25
# Keep the last good value this long (seconds) when a reading fails.
HUD_HOLD = 4
# None of these can be read: no ride is running.
HUD_KEYS = ("power", "cadence", "speed", "time")

UI_PORT = 8787
UI_FILE = Path(__file__).with_name("ui.html")

log = logging.getLogger("click-shift")


class Hub:
    """Shared state pushed to the web UI over server-sent events."""

    def __init__(self) -> None:
        self.pucks: dict[str, dict] = {
            side: {
                "side": side,
                "status": "scanning",
                "battery": None,
                "pressed": [],
                "presses": 0,
                "resets": 0,
                "last": None,
                "last_at": None,
                "connected_at": None,
            }
            for side in ("left", "right")
        }
        self.clients: set[asyncio.Queue] = set()
        self.game = "closed"  # what the HUD reader sees, shown in the window

    def update(self, side: str, **fields) -> None:
        self.pucks[side].update(fields)
        self.send({"type": "state", "puck": self.pucks[side]})

    def set_game(self, state: str) -> None:
        if state != self.game:
            self.game = state
            self.send({"type": "game", "state": state})

    def press(self, side: str, button: str, key: str | None) -> None:
        puck = self.pucks[side]
        puck["presses"] += 1
        puck["last"] = button
        puck["last_at"] = time.time()
        self.send({"type": "press", "side": side, "button": button, "key": key, "at": time.time()})
        self.send({"type": "state", "puck": puck})

    def event(self, side: str, text: str) -> None:
        self.send({"type": "log", "side": side, "text": text, "at": time.time()})

    def send(self, message: dict) -> None:
        line = f"data: {json.dumps(message)}\n\n".encode()
        for queue in self.clients:
            queue.put_nowait(line)


hub = Hub()


def valid_mapping(data) -> dict[str, str]:
    """Keep only known buttons and actions."""
    if not isinstance(data, dict):
        raise ValueError("mapping must be an object")
    return {button: action for button, action in data.items()
            if button in BUTTONS.values() and isinstance(action, str)
            and (action in ACTION_LABELS or KEY_ACTION.fullmatch(action))}


def load_mapping() -> dict[str, str]:
    try:
        return valid_mapping(json.loads(MAPPING_FILE.read_text()))
    except FileNotFoundError:
        return dict(DEFAULT_MAPPING)
    except ValueError as exc:
        log.warning("%s ignored: %s", MAPPING_FILE.name, exc)
        return dict(DEFAULT_MAPPING)


mapping = load_mapping()


def config_message() -> dict:
    return {"type": "config", "mapping": mapping, "defaults": DEFAULT_MAPPING, "actions": ACTION_LABELS}


def save_mapping(body: bytes) -> None:
    global mapping
    mapping = valid_mapping(json.loads(body))
    MAPPING_FILE.write_text(json.dumps(mapping, indent=2) + "\n")
    log.info("mapping saved: %s", mapping)
    hub.send(config_message())


async def open_game() -> None:
    """Open MyWhoosh, or bring it to the front."""
    process = await asyncio.create_subprocess_exec("open", "-b", "com.whoosh.whooshgame")
    if await process.wait() != 0:
        raise OSError("MyWhoosh not found")


async def handle_http(reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
    try:
        request = await reader.readline()
        headers = {}
        while (line := await reader.readline()) not in (b"\r\n", b"\n", b""):
            name, _, value = line.decode("latin-1").partition(":")
            headers[name.strip().lower()] = value.strip()
        path = request.split(b" ")[1].decode() if request.count(b" ") >= 2 else "/"
        if path == "/events":
            writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n"
                         b"Cache-Control: no-cache\r\nConnection: keep-alive\r\n\r\n")
            queue: asyncio.Queue = asyncio.Queue()
            hub.clients.add(queue)
            try:
                queue.put_nowait(f"data: {json.dumps(config_message())}\n\n".encode())
                queue.put_nowait(f"data: {json.dumps({'type': 'game', 'state': hub.game})}\n\n".encode())
                for puck in hub.pucks.values():
                    queue.put_nowait(f"data: {json.dumps({'type': 'state', 'puck': puck})}\n\n".encode())
                while True:
                    try:
                        writer.write(await asyncio.wait_for(queue.get(), timeout=15))
                    except asyncio.TimeoutError:
                        writer.write(b": ping\n\n")
                    await writer.drain()
            finally:
                hub.clients.discard(queue)
        elif path in ("/mapping", "/open-game"):
            # the origin check keeps other web pages from using these
            status = "403 Forbidden"
            length = int(headers.get("content-length") or 0)
            if (request.startswith(b"POST ") and length <= 4096
                    and headers.get("origin") == f"http://127.0.0.1:{UI_PORT}"):
                body = await reader.readexactly(length)
                try:
                    if path == "/mapping":
                        save_mapping(body)
                    else:
                        await open_game()
                    status = "204 No Content"
                except (ValueError, OSError) as exc:
                    log.error("%s failed: %s", path, exc)
                    status = "400 Bad Request"
            writer.write(f"HTTP/1.1 {status}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".encode())
            await writer.drain()
        else:
            body = UI_FILE.read_bytes()
            writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n"
                         + f"Content-Length: {len(body)}\r\n\r\n".encode() + body)
            await writer.drain()
    except (ConnectionError, asyncio.CancelledError):
        pass
    finally:
        writer.close()


emit_lock = threading.Lock()
shifted = asyncio.Event()  # a gear change was sent: read the HUD without waiting


def emit(message: dict) -> None:
    """Send one message to the app: a JSON line on the standard output (the log uses stderr)."""
    with emit_lock:
        print(json.dumps(message), flush=True)


def run_action(button: str) -> str | None:
    action = mapping.get(button)
    if action is None:
        return None
    emit({"action": action})
    if action in ("shift_up", "shift_down"):
        shifted.set()
    return ACTION_LABELS.get(action, action)


def read_varint(data: bytes, pos: int) -> tuple[int, int]:
    result = shift = 0
    while pos < len(data):
        byte = data[pos]
        pos += 1
        result |= (byte & 0x7F) << shift
        if not byte & 0x80:
            return result, pos
        shift += 7
    raise ValueError("truncated varint")


def parse_button_map(payload: bytes) -> int | None:
    """Return protobuf field 1 (the button bitmap) of a RideKeyPadStatus."""
    pos = 0
    while pos < len(payload):
        tag, pos = read_varint(payload, pos)
        field, wire = tag >> 3, tag & 7
        if wire == 0:
            value, pos = read_varint(payload, pos)
            if field == 1:
                return value
        elif wire == 2:
            length, pos = read_varint(payload, pos)
            pos += length
        else:
            return None
    return None


class Puck:
    def __init__(self, device, side: str):
        self.device = device
        self.side = side
        self.pressed: set[str] = set()
        self.last_press_at = 0.0
        self.client: BleakClient | None = None
        self.needs_reset = asyncio.Event()

    def on_data(self, _char, data: bytearray) -> None:
        data = bytes(data)
        log.debug("%s raw %s", self.side, data.hex(" "))
        if not data:
            return
        if data.startswith(STOPPED_PREFIX):
            log.info("%s: stopped frame %s (locked)", self.side, data.hex(" "))
            hub.update(self.side, status="locked")
            hub.event(self.side, "locked")
            if self.side == "left":
                self.needs_reset.set()
            return
        if data[0] == OPCODE_CONTROLLER_NOTIFICATION:
            button_map = parse_button_map(data[1:])
            if button_map is None:
                return
            now = {name for mask, name in BUTTONS.items()
                   if not button_map & mask and name in SIDE_BUTTONS[self.side]}
            if now:
                self.last_press_at = time.monotonic()
            for name in now - self.pressed:
                label = run_action(name)
                log.info("%s: %s%s", self.side, name, f" -> {label}" if label else "")
                hub.press(self.side, name, label)
            if now != self.pressed:
                self.pressed = now
                hub.update(self.side, pressed=sorted(now))
        elif data[0] == OPCODE_BATTERY:
            log.debug("%s battery frame %s", self.side, data.hex(" "))
            try:
                # protobuf field 2 (tag 0x10) holds the battery percentage
                level, _ = read_varint(data, 2) if len(data) > 2 and data[1] == 0x10 else (None, 0)
            except ValueError:
                level = None
            if level is not None and 0 <= level <= 100:
                hub.update(self.side, battery=level)

    async def rescan(self) -> bool:
        """Find this puck again by its advertised side; a reset puck may come back as a new peripheral."""
        hub.update(self.side, status="scanning")
        device = await BleakScanner.find_device_by_filter(
            lambda _d, adv: (adv.manufacturer_data.get(ZWIFT_MANUFACTURER_ID) or b"\0")[0] == SIDE_TYPES[self.side],
            timeout=15,
        )
        if device is None:
            log.info("%s: not advertising, press a button on it", self.side)
            return False
        if device.address != self.device.address:
            log.info("%s: new address %s (was %s)", self.side, device.address, self.device.address)
        self.device = device
        return True

    async def run(self) -> None:
        first = True
        while True:
            if not first:
                try:
                    if not await self.rescan():
                        continue
                except Exception as exc:  # noqa: BLE001
                    log.warning("%s: scan failed: %s", self.side, exc)
                    await asyncio.sleep(2)
                    continue
            first = False
            try:
                log.info("%s: connecting %s", self.side, self.device.address)
                hub.update(self.side, status="connecting")
                async with BleakClient(self.device, timeout=15) as client:
                    self.needs_reset.clear()
                    await client.start_notify(ASYNC_CHAR, self.on_data)
                    await client.start_notify(SYNC_TX_CHAR, self.on_data)
                    if self.side == "left":
                        await client.write_gatt_char(SYNC_RX_CHAR, START_CLICK_V2, response=False)
                        await client.write_gatt_char(SYNC_RX_CHAR, VENDOR_START, response=False)
                    else:
                        await client.write_gatt_char(SYNC_RX_CHAR, RIDE_ON, response=False)
                    log.info("%s: connected", self.side)
                    hub.update(self.side, status="connected", connected_at=time.time())
                    hub.event(self.side, "connected")
                    elapsed = 0
                    while client.is_connected:
                        try:
                            await asyncio.wait_for(self.needs_reset.wait(), timeout=1)
                        except asyncio.TimeoutError:
                            elapsed += 1
                            if not (self.side == "left" and LEFT_RESET_INTERVAL
                                    and elapsed >= LEFT_RESET_INTERVAL
                                    and time.monotonic() - self.last_press_at > 1.5):
                                continue
                        log.info("%s: sending reset", self.side)
                        hub.update(self.side, status="resetting", resets=hub.pucks[self.side]["resets"] + 1)
                        hub.event(self.side, "reset")
                        await client.write_gatt_char(SYNC_RX_CHAR, OPCODE_RESET, response=False)
                        await asyncio.sleep(1)
                        break
                log.warning("%s: disconnected", self.side)
                if hub.pucks[self.side]["status"] != "resetting":
                    hub.update(self.side, status="disconnected", pressed=[])
                    hub.event(self.side, "disconnected")
            except Exception as exc:  # noqa: BLE001 - keep reconnecting whatever happens
                log.warning("%s: %s", self.side, exc)
                hub.update(self.side, status="disconnected", pressed=[])
                hub.event(self.side, f"error: {exc}")
            self.pressed = set()
            await asyncio.sleep(1)


async def discover_and_run() -> None:
    """Scan until both pucks are found, starting each one as soon as it shows up."""
    tasks: dict[str, asyncio.Task] = {}

    def on_adv(device, adv) -> None:
        data = adv.manufacturer_data.get(ZWIFT_MANUFACTURER_ID)
        if not data:
            return
        side = DEVICE_TYPES.get(data[0])
        if side and side not in tasks:
            log.info("found %s puck: %s (%s)", side, device.name, device.address)
            hub.event(side, "found")
            tasks[side] = asyncio.ensure_future(Puck(device, side).run())

    async with BleakScanner(on_adv):
        while len(tasks) < 2:
            await asyncio.sleep(0.5)
    await asyncio.gather(*tasks.values())


hud_last: dict[str, tuple] = {}  # name -> value, time of reading


def send_hud() -> dict | None:
    """Read the HUD once and send the values to the overlay."""
    picture = hud_capture.capture()
    if picture is None:
        return None
    values = hud_reader.read_hud(picture)
    if not any(values[name] for name in HUD_KEYS):
        return values  # menu or loading screen: the overlay hides by itself
    now = time.monotonic()
    for name, value in values.items():
        if value is not None:
            hud_last[name] = (value, now)
        elif name in hud_last and now - hud_last[name][1] < HUD_HOLD:
            values[name] = hud_last[name][0]
    emit({"hud": values})
    return values


async def run_hud() -> None:
    if not hud_capture.has_permission():
        log.warning("HUD overlay off: allow Screen Recording for Click Shift, then reopen it")
        hub.set_game("permission")
        return
    last_error = None
    while True:
        try:
            values = await asyncio.to_thread(send_hud)
            log.debug("hud %s", values)
            riding = values and any(values[name] for name in HUD_KEYS)
            hub.set_game("reading" if riding else "waiting" if values else "closed")
            last_error = None
        except Exception as exc:  # noqa: BLE001 - the overlay must never stop the shifting
            if str(exc) != last_error:
                log.warning("hud: %s", exc)
            last_error = str(exc)
            hub.set_game("error")
        try:
            await asyncio.wait_for(shifted.wait(), timeout=HUD_INTERVAL)
            await asyncio.sleep(HUD_SHIFT_DELAY)
        except asyncio.TimeoutError:
            pass
        shifted.clear()


async def stop_with_app() -> None:
    """Quit when the app is gone, even after a crash, so that the controllers and the port are free."""
    parent = os.getppid()
    while os.getppid() == parent:
        await asyncio.sleep(1)
    log.info("the app is closed, stopping")
    os._exit(0)


async def main() -> None:
    server = await asyncio.start_server(handle_http, "127.0.0.1", UI_PORT)
    url = f"http://127.0.0.1:{UI_PORT}"
    log.info("UI on %s", url)
    if "--no-open" not in sys.argv:
        subprocess.Popen(["open", url])
    log.info("scanning: press a button on each Click to wake it up")
    async with server:
        await asyncio.gather(discover_and_run(), run_hud(), stop_with_app())


if __name__ == "__main__":
    file_handler = logging.FileHandler(Path(__file__).with_name("click-shift.log"), mode="w")
    file_handler.setLevel(logging.DEBUG)
    console = logging.StreamHandler()
    console.setLevel(logging.DEBUG if "-v" in sys.argv else logging.INFO)
    logging.basicConfig(
        level=logging.DEBUG,
        format="%(asctime)s %(message)s",
        datefmt="%H:%M:%S",
        handlers=[console, file_handler],
    )
    for noisy in ("bleak", "asyncio", "PIL"):
        logging.getLogger(noisy).setLevel(logging.INFO)
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
