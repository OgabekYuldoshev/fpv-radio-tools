# Pocket FPV

Tiny FPV simulators that run on the radio itself. Fly with the real sticks, no
drone or computer needed. There are two separate tools:

| File | Name in the Tools menu | What it is |
|---|---|---|
| `pocket-freestyle.lua` | Pocket Freestyle | Open world with buildings, gaps, tricks and combos |
| `pocket-fpv.lua` | Pocket FPV | Racing: laps through gates, saves your best lap |

## Safety

**Unplug your real drone first.** The radio keeps transmitting while the
simulators run, so a powered drone would follow your sticks and switches.

The simulators refuse to start when they see a telemetry link. They cannot detect
a drone without telemetry, or one that you plug in later.

## Requirements

An EdgeTX radio with a 128x64 black-and-white screen, such as the RadioMaster
Pocket. Color-screen radios are not supported.

## Install

1. Connect the radio by USB and choose **USB Storage**.
2. Copy one or both `.lua` files to `/SCRIPTS/TOOLS/` on the SD card.
3. When updating, delete the `.luac` file with the same name if it exists.
   Otherwise the radio may keep running the old version.
4. Eject the drive and unplug the cable.

## Freestyle

1. Press **SYS**, open **Tools**, then **Pocket Freestyle**.
2. Move the throttle all the way down, select **START** and press **ENTER**.
3. Raise the throttle to take off. The drone hovers at about 25 %.

`ACRO` is the default and is needed for rolls and flips. Use `ANGLE` to look
around the world first.

| Trick | Points | How |
|---|---|---|
| `ROLL`, `FLIP` | 100 | One full turn |
| `LOOP` | 200 | A flip that also moves more than 6 m up or down |
| `SPIN` | 80 | One full yaw turn |
| `DIVE` | 250 | Fall more than 20 m, pull out below 15 m |
| `WINDOW`, `TUNNEL` | 250 | Fly through the wall window or the container tunnel |
| `BANDO` | 200 | Fly through the abandoned building |
| `HANGAR`, `ALLEY`, `CHIMNEYS` | 150 | Fly through or between them |
| `BRIDGE`, `ARCH` | 100 | Fly under them |

Do the next trick within 3 seconds to build a combo. A combo is worth its points
times the number of tricks, and each gap counts once per combo. A crash loses the
current combo. The best combo is saved.

You can land on the ground and on roofs. Slow wall hits bounce, fast ones crash,
and so do trees. An arrow shows the way back when you are far from the city.

The keys are the same as in the racing tool below. The world is in the `BOXES`,
`TREES` and `GAPS` lists at the top of the file, so you can build your own.

## Racing

1. Press **SYS**, open **Tools**, then **Pocket FPV**.
2. Turn the wheel to select a setting and press **ENTER** to change it.
3. Move the throttle all the way down, select **START** and press **ENTER**.
4. Raise the throttle to take off. The drone hovers at about 40 %.
5. Fly through the solid gate. The dotted one comes after it.

The lap time starts at the first gate and stops when you pass that gate again.
You can fly as many laps as you like. An arrow shows where to turn when the gate
is out of view. If you miss a gate, go around and fly through it from the front.

Hitting a gate frame or the ground hard ends the run.

| Key | Menu | Flight |
|---|---|---|
| **Wheel** | Select | - |
| **ENTER** | Change the setting, or start | Restart (throttle down first) |
| **RTN** | Exit | Back to the menu |

### Settings in the menu

| Setting | Values |
|---|---|
| Track | `OVAL` is the easiest, `SLALOM` has more turns, `TOWER` climbs to 10 m, `ENDLESS` never repeats a lap and counts gates |
| Mode | `ANGLE` levels itself when you release the stick, good for beginners. `ACRO` does not, like real FPV flying. |
| Camera | Camera angle. Higher suits faster flying. |

Each track keeps a separate record for ANGLE and ACRO. Records and settings are
saved in `/SCRIPTS/TOOLS/pocket-fpv.dat`. Delete that file to reset them.

Leave with a short press of **RTN**. A long press can close the simulator before
it saves. This applies to both tools.

## Advanced settings

Edit these values at the top of either file. The defaults below are for racing,
freestyle is faster and stronger:

| Name | Default | Effect |
|---|---|---|
| `RATE_RP` | 400 | Roll and pitch speed at full stick, degrees per second |
| `RATE_YAW` | 250 | Yaw speed at full stick, degrees per second |
| `EXPO` | 0.6 | Higher is softer around the stick centre |
| `MAX_ANGLE` | 50 | Largest tilt in ANGLE mode, degrees |
| `THRUST` | 25 | Full throttle power. Higher is stronger. |

You can also add your own tracks to the `TRACKS` list. Records are stored by
position in the list, so delete the `.dat` file afterwards.

## Status

The racing tool has been run on a radio at 20 fps, the most the radio allows. The
freestyle tool has so far been tested only on a computer with a simulated radio.
It draws much more, so the `fps` number at the bottom right can be lower. Below 14
both tools draw less detail to stay smooth.
