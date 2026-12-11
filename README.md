# Click Shift

Use Zwift Click v2 controllers with [MyWhoosh](https://mywhoosh.com) on a Mac, and keep your ride data on screen while you watch something else.

![The two Click v2 controllers and the ride data above a full-screen video](docs/hero.png)

*Illustration: drawn controllers and background, real overlay with example values.*

- **Shift gears** in MyWhoosh from the controllers.
- **See your ride data above any app**: power and power zone, heart rate, cadence, speed, distance, time, grade, the elevation ahead and the current gear.
- **Choose what each button does**: gears, volume, play/pause, tracks, the overlay, or any MyWhoosh key.

The app window is in French for now.

## Status

This is a personal project, tested on one MacBook (Apple silicon, macOS 27, 1512 × 982 screen) with MyWhoosh 6.4.0. Reading values while riding, the TV layout and shifting while another app is in front still need real-world testing. Reports are welcome.

## Requirements

- A Mac with macOS 14 or later
- Two Zwift Click v2 controllers
- MyWhoosh, full screen or maximised
- Python 3.12 or later
- Xcode command line tools (`xcode-select --install`)

## Install

1. Get the code and its Python packages:

   ```sh
   git clone https://github.com/paulbouvignies/click-shift.git
   cd click-shift
   python3 -m venv .venv
   .venv/bin/pip install -r requirements.txt
   ```

2. Build the app and open it:

   ```sh
   sh launcher/build.sh
   open "Click Shift.app"
   ```

3. Allow Bluetooth, Screen Recording and Accessibility: the guide in the app shows what is missing and opens the right settings. Then quit and reopen the app.

Keep `Click Shift.app` in the project folder: it runs the files next to it.

## Use

| Connect | Choose the buttons |
| --- | --- |
| ![Connection guide](docs/welcome.png) | ![Button settings](docs/buttons.png) |

The app opens on a guide that follows the connection live. Press a button on each controller to wake it up, open MyWhoosh and start a ride.

The overlay goes to a 16:9 screen, such as a TV, when one is connected. Otherwise it stays on the Mac, on both sides of the notch. It hides while MyWhoosh is in front on the same screen. `Ctrl+Alt+H` turns it on or off.

With a TV, use an extended desktop: keep MyWhoosh active on the Mac and play the video on the TV.

Default buttons:

| Button | Action |
| --- | --- |
| `B` | Harder gear |
| `+` | Easier gear |
| `▲` / `▼` | Volume up / down |
| `−` | Play / pause |

## How it works

```
Click v2 ─────────Bluetooth──> click_shift.py ──┐
                                                ├──> Click Shift.app ──> keys, overlay
MyWhoosh window ──picture──> hud_reader.py ─────┘
```

| File | Role |
| --- | --- |
| `click_shift.py` | Controller connection, button actions, local server for the window |
| `hud_capture.py` | Takes a picture of the MyWhoosh window every second, even when it is hidden |
| `hud_reader.py` | Reads the values by comparing digits with the HUD font |
| `launcher/` | The app, in Swift: window, overlay, keys and permissions. It starts the Python script |
| `ui.html` | Page shown in the window |
| `tools/` | Rebuild the overlay fonts |

Pictures of the game are read in memory and are never saved or sent. The local server only listens on your Mac (port 8787).

Run the tests with:

```sh
.venv/bin/python -m unittest discover tests
```

## Limits

- The reader relies on the place and font of the MyWhoosh HUD. A game update can break it: the zones are at the top of `hud_reader.py`.
- Keep the mini map visible in MyWhoosh. The grade, power zone and elevation are read from there.
- The elevation graph has no scale, because MyWhoosh does not show one.
- The left controller is locked by Zwift and stops after about 50 seconds. Click Shift restarts it every 40 seconds, so its buttons do not answer for a few seconds each time. Keep gear shifting on the right one.
- A controller talks to one app at a time. Close Zwift and BikeControl first.

## Troubleshooting

- **No overlay**: press `Ctrl+Alt+H`, and check that Screen Recording is allowed for Click Shift.
- **Buttons do nothing**: check that Accessibility is allowed for Click Shift.
- **A dash instead of a value**: the value could not be read. Make the MyWhoosh window full screen.
- **macOS asks for permissions after each build**: without an Apple Development certificate, each build counts as a new app.
- **Anything else**: look in `click-shift.log`, in the project folder.

## Credits and license

Click Shift is under the [GNU General Public License v3.0](LICENSE).

The controller protocol, including the workaround for the left controller, comes from the GPL-3.0 versions of [BikeControl](https://github.com/OpenBikeControl/bikecontrol) (tag `gpl3`). The overlay uses the [Rubik](https://github.com/googlefonts/rubik) font, under the [SIL Open Font License](fonts/OFL.txt).

Click Shift is not affiliated with Zwift or MyWhoosh. Their names belong to their owners.
