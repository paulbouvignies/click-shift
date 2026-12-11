# Click Shift

Use Zwift Click v2 controllers with [MyWhoosh](https://mywhoosh.com) on a Mac, and keep your ride data on screen while you watch something else.

![The two Click v2 controllers and the ride data above a full-screen video](docs/hero.png)

*Illustration: drawn controllers and made-up series, real overlay with example values.*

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
- Xcode command line tools (`xcode-select --install`)

## Install

1. Get the code, build the app and open it:

   ```sh
   git clone https://github.com/paulbouvignies/click-shift.git
   cd click-shift
   sh app/build.sh
   open "Click Shift.app"
   ```

2. Allow Bluetooth, Screen Recording and Accessibility: the guide in the app shows what is missing and opens the right settings. Then quit and reopen the app.

You can move `Click Shift.app` to your Applications folder.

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

One native Swift app, with no other program to install.

| File, in `app/` | Role |
| --- | --- |
| `Controllers.swift`, `Protocol.swift` | Bluetooth connection and controller messages |
| `Game.swift` | Takes a picture of the MyWhoosh window every second, even when it is hidden |
| `Reader.swift` | Reads the values by comparing digits with the HUD font |
| `Overlay.swift` | Draws the ride data above the other apps |
| `Keys.swift` | Sends the keys |
| `Settings.swift` | Button choices and log |
| `main.swift`, `ui.html` | App window |

Pictures of the game are read in memory and are never saved or sent. The app does not use the network.

Run the tests with:

```sh
sh tests/run.sh
```

`python/` holds the first version of the controller and reader code. It no longer runs as an app. It is kept as a starting point for a Windows version.

## Limits

- The reader relies on the place and font of the MyWhoosh HUD. A game update can break it: the zones are at the top of `Reader.swift`.
- Keep the mini map visible in MyWhoosh. The grade, power zone and elevation are read from there.
- The elevation graph has no scale, because MyWhoosh does not show one.
- The left controller is locked by Zwift and stops after about 50 seconds. Click Shift restarts it every 40 seconds, so its buttons do not answer for a few seconds each time. Keep gear shifting on the right one.
- A controller talks to one app at a time. Close Zwift and BikeControl first.

## Troubleshooting

- **No overlay**: press `Ctrl+Alt+H`, and check that Screen Recording is allowed for Click Shift.
- **Buttons do nothing**: check that Accessibility is allowed for Click Shift.
- **A dash instead of a value**: the value could not be read. Make the MyWhoosh window full screen.
- **macOS asks for permissions after each build**: without an Apple Development certificate, each build counts as a new app.
- **Anything else**: look in `~/Library/Logs/Click Shift.log`.

## Credits and license

Click Shift is under the [GNU General Public License v3.0](LICENSE).

The controller protocol, including the workaround for the left controller, comes from the GPL-3.0 versions of [BikeControl](https://github.com/OpenBikeControl/bikecontrol) (tag `gpl3`). The overlay uses the [Rubik](https://github.com/googlefonts/rubik) font, under the [SIL Open Font License](fonts/OFL.txt).

Click Shift is not affiliated with Zwift or MyWhoosh. Their names belong to their owners.
