# FPV Finder

A lost-drone finder for EdgeTX radios with a black-and-white screen. It works
like a Geiger counter: the stronger the signal from your drone's receiver, the
faster and higher the beeps.

It uses the ELRS / Crossfire link you already fly with, so the drone needs no
GPS and no extra hardware. If the drone does have GPS, an extra page shows its
last position.

## Requirements

- A 128x64 black-and-white EdgeTX radio. Used on a RadioMaster Pocket with
  EdgeTX 2.12.4. Similar radios (Boxer, Zorro, TX12) should work but are
  untested. Color-screen radios are not supported.
- An ELRS or Crossfire receiver with telemetry enabled.
- A drone that still has battery power. If the battery is empty or unplugged,
  the receiver is silent and the finder cannot help.
- For the VTX page only: Betaflight, with a VTX it controls (SmartAudio, Tramp
  or MSP).

## Install

1. Connect the radio by USB and choose **USB Storage**.
2. Copy `fpv-finder.lua` to `/SCRIPTS/TOOLS/` on the SD card.
3. When updating, delete `/SCRIPTS/TOOLS/fpv-finder.luac` if it exists.
   Otherwise the radio may keep running the old version.
4. Eject the drive and unplug the cable.

Copy only the `.lua` file. The radio compiles it by itself.

### Discover the sensors (once per model)

1. Power the drone and wait for the radio to connect.
2. Open **Model > Telemetry**. If `TRSS`, `1RSS` and `RQly` are listed, you are
   done.
3. If not, choose **Discover new**, wait about 10 seconds, then stop it.

Do this for every model before you need it. It cannot be done once the link is
completely lost.

## Find your drone

1. Select the drone's model on the radio.
2. Press **SYS**, open **Tools**, then **FPV Finder**.
3. If the screen shows `NO SIGNAL`, walk toward the place where you last saw
   the drone until the beeping starts.
4. Walk slowly and follow the text on the screen:
   - `GETTING CLOSER`: keep going.
   - `TURN AROUND`: the signal is dropping, go back.
   - `No change`: try another direction.
5. When the beeps are very fast, the drone is close. Search with your eyes.

The finder shows signal **strength**, not direction. To guess the direction,
hold the radio against your chest and turn slowly on the spot. Your body blocks
some of the signal, so it is usually strongest when you face the drone.

## Controls

| Key | Finder page | VTX page |
|---|---|---|
| **PAGE** | Next page: finder, GPS, VTX | Next page |
| **ENTER** | Sound on / off | VTX off / back on |
| **RTN** | Exit (turns the VTX back on first) | Back to the finder |
| **Wheel** | Switch signal source, TX / RX | - |

## Finder page

| Item | Meaning |
|---|---|
| Large number | Signal strength in dBm. Closer to 0 is stronger: about -40 is near, about -100 is far. |
| `LQ` | Link quality in percent |
| `Max` | Strongest signal since start, or since the source was switched |
| Bar and graph | Signal strength now and over about the last 25 seconds |
| `TX` / `RX` | Selected signal source |
| `SND` / `---` | Sound on / off |
| `VOFF`, `VLOW`, `V...`, `V ??` | VTX off, low power, busy, not confirmed |

**TX** (`TRSS`) is how well the radio hears the drone. It is the default,
because the radio's dynamic power does not change it.

**RX** (`1RSS` / `2RSS`) is how well the drone hears the radio. Use it if TX
gives strange readings.

## GPS page (optional)

Needs a GPS on the drone. Press **PAGE** once to open it. It shows:

- the distance and compass direction from the **takeoff point** to the drone
- the coordinates, and whether they are `LIVE`, `LAST SEEN` or saved earlier
- a QR code: scan it with your phone to open the position in Google Maps

The radio has no GPS or compass, so it does not know where you are now. Go back to
the takeoff point and use your phone's compass, or scan the QR code and let the
phone guide you. The phone needs internet or an offline map.

For a drone that is already out of range, install
[Flight Report](../flight-report/) before you fly. It saves the position when the
link is lost. Without it, only a live position can be shown.

## VTX page (optional)

A VTX is cooled by moving air, so it can overheat while the drone lies on the
ground. Turning it off also saves battery, which gives you more time to search.

If your goggles still show a picture, look at it before turning the VTX off. It
may show where the drone is.

1. Press **PAGE** twice to open the VTX page.
2. Press **ENTER**. If `Armed? ... ENTER=yes` appears, make sure the drone is
   disarmed, then press **ENTER** again within 5 seconds.
3. Wait for the result:

| Status | Meaning |
|---|---|
| `VTX ON` | The script has not changed the VTX, or has turned it back on |
| `WAIT...` | Waiting for the drone to answer |
| `VTX OFF` | The VTX is in pit mode |
| `LOW POWER` | Pit mode did not work, so the lowest power level is used |
| `NOT SURE` | The drone did not confirm. Press **ENTER** to turn the VTX back on. |

Press **ENTER** again to turn the VTX back on.

### Safety

- **Never use this page while flying.** You would lose your video.
- Leave with a short press of **RTN**, so the VTX is turned back on. A long
  press can close the script immediately and leave the VTX off.
- If the VTX stays off, unplug the drone's battery and plug it in again. The
  script does not save anything to the flight controller.
- Do not save settings in Betaflight while the VTX is turned down. That could
  make the low power level permanent.

## Troubleshooting

| Message or problem | What to do |
|---|---|
| `No sensors found` | Run **Discover new** for this model, see above |
| `NO SIGNAL` | Move closer. Check that the correct model is selected. |
| `No reply from Betaflight` | Move closer and try again. Check that telemetry is enabled in Betaflight. |
| `FC can't control VTX` | Set up SmartAudio, Tramp or MSP for the VTX in the Betaflight **Ports** tab |
| `No pit, already min power` | This VTX cannot be turned down further |
| `VTX STILL OFF?` | The drone did not confirm. Press **ENTER** to go back and retry, or replug the battery. |
| An old version still opens | Delete `fpv-finder.luac` from `/SCRIPTS/TOOLS/` |

## Settings

Edit these values at the top of `fpv-finder.lua`:

| Name | Default | Effect |
|---|---|---|
| `DBM_MIN` | -110 | Signal shown as 0 % |
| `DBM_MAX` | -30 | Signal shown as 100 % |
| `SMOOTH` | 0.25 | Higher reacts faster but jitters more |
| `TREND_UP` | 3 | dB gained in 3 seconds to show `GETTING CLOSER` |
| `TREND_DOWN` | -4 | dB lost in 3 seconds to show `TURN AROUND` |

## Status

The finder page has been run on a RadioMaster Pocket. The GPS page has been tested
only with simulated flights, its QR codes with a decoder. The VTX page has been
tested only against a simulated Betaflight, not yet confirmed on a real drone.
Try it on the bench, with the propellers off, before you rely on it.
