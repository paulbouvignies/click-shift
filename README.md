# Click Shift

Use Zwift Click v2 controllers with [MyWhoosh](https://mywhoosh.com) on a Mac, and keep your ride data on screen while you watch something else.

![The two Click v2 controllers and the ride data above a full-screen video](docs/hero.png)

*Illustration: drawn controllers and made-up match, real overlay with example values.*

- **Shift gears** in MyWhoosh from the controllers.
- **See your ride data above any app**: power and power zone, heart rate, cadence, speed, distance, time, grade, the elevation ahead and the current gear.
- **Choose what each button does**, with a simple, a double and a long press: gears, moving left and right, volume, play/pause, tracks, the overlay, or any MyWhoosh key.

The app speaks English, French, Spanish, German and Italian. It follows the language of your Mac, and you can change it at the top of the window.

## Status

Early version (0.x): it works, but expect rough edges and changes. This is a personal project, tested on one MacBook (Apple silicon, macOS 27, 1512 × 982 screen) with MyWhoosh 6.4.0. Reading values while riding, the TV layout and shifting while another app is in front still need real-world testing. So do the double and long presses and the steering, new in 0.2.0. Reports are welcome.

## Requirements

- A Mac with macOS 14 or later
- Two Zwift Click v2 controllers
- MyWhoosh, full screen or maximised

Nothing else to install. The app is built for Apple silicon and Intel, but has only run on Apple silicon so far.

## Install

1. Download the `.dmg` file from the [latest release](https://github.com/paulbouvignies/click-shift/releases/latest), open it and drag Click Shift to Applications.
2. Open Click Shift. macOS blocks it, because the app is not registered with Apple. Close the message.
3. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**. This is needed once per version.
4. Allow Bluetooth, Screen Recording and Accessibility: the guide in the app shows what is missing and opens the right settings. Then quit and reopen the app.

The app tells you at the bottom of its window when a new version is out. After an update, macOS can ask for the three permissions again. If a permission looks allowed but does not work, remove Click Shift from that list and add it again.

### Build it yourself

An app built on your own Mac is not blocked. You need the Xcode command line tools (`xcode-select --install`).

```sh
git clone https://github.com/paulbouvignies/click-shift.git
cd click-shift
sh app/build.sh
open "Click Shift.app"
```

`sh app/package.sh` builds the `.dmg` file.

### Windows

An experimental version for 64-bit Windows 10 and 11 is in the [latest release](https://github.com/paulbouvignies/click-shift/releases/latest): download the `.exe` file and open it. It opens and shows the overlay, but it has never been tried with the controllers or with MyWhoosh. Windows can show a warning, because the file is not signed: choose **More info**, then **Run anyway**. The log is in `%AppData%\Click Shift\log.txt`.

The code is in `windows/`. To build it with the [.NET 10 SDK](https://dotnet.microsoft.com/download), on a Mac or on Windows:

```sh
sh windows/build.sh
```

This makes `dist/windows/Click Shift.exe`.

### Versions

The changes are listed in [CHANGELOG.md](CHANGELOG.md), and the version is shown at the bottom of the app window. To prepare a new version, describe the changes under "Unreleased", then run `sh app/release.sh 0.2.0`.

## Use

| Connect | Choose the buttons |
| --- | --- |
| ![Connection guide](docs/welcome.png) | ![Button settings](docs/buttons.png) |

The app opens on a guide that follows the connection live. Press a button on each controller to wake it up, open MyWhoosh and start a ride. Then choose **Set up the buttons** to change what each button does. Changes are saved at once.

The overlay goes to a 16:9 screen, such as a TV, when one is connected. Otherwise it stays on the Mac, on both sides of the notch. It hides while MyWhoosh is in front on the same screen. `Ctrl+Alt+H` turns it on or off.

With a TV, use an extended desktop: keep MyWhoosh active on the Mac and play the video on the TV.

Default buttons:

| Button | Action |
| --- | --- |
| `B` | Harder gear |
| `+` | Easier gear |
| `◀` / `▶` | Move left / right, while the button is held |
| `▲` / `▼` | Volume up / down |
| `−` | Play / pause |

Each button can also have an action for a double press and for a long press (half a second): the settings show one card for each button, with its three actions. Press a button on the controller to see its card light up. A button with a double press waits 0.3 seconds before it runs its simple press, so avoid it on the gears.

Tick **Open MyWhoosh at launch** in the button settings to start both apps with one click. During a ride, a message on screen warns you when a controller is lost or its battery is low.

## How it works

One native Swift app.

| File, in `app/` | Role |
| --- | --- |
| `Controllers.swift`, `Protocol.swift` | Bluetooth connection and controller messages |
| `Game.swift` | Takes a picture of the MyWhoosh window every second, even when it is hidden |
| `Reader.swift` | Reads the values by comparing digits with the HUD font |
| `Overlay.swift` | Draws the ride data above the other apps |
| `Presses.swift` | Tells simple, double and long presses apart |
| `Keys.swift` | Sends the keys |
| `Settings.swift` | Button choices, language and log |
| `Updates.swift` | Looks for a new version on GitHub |
| `strings.json` | Texts in each language. To add a language, copy a block and translate it |
| `main.swift`, `ui.html` | App window |

Pictures of the game are read in memory and are never saved or sent. The only network request asks GitHub for the latest version number, at launch and then once a day. To turn it off: `defaults write local.click-shift checkUpdates -bool NO`.

Run the tests with:

```sh
sh tests/run.sh
```

`python/` holds the first version of the controller and reader code. It no longer runs as an app.

## Limits

- The reader relies on the place and font of the MyWhoosh HUD. A game update can break it: the zones are at the top of `Reader.swift`.
- Keep the MyWhoosh window at least 1280 pixels wide. Below that, the small numbers cannot always be read.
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
