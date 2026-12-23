# Flight Report

A telemetry script for EdgeTX radios with a 128x64 black-and-white screen and an
ELRS or Crossfire receiver. It runs in the background, records every flight and
shows the last five.

It also saves the last GPS position when the link is lost or the drone is
disarmed. [FPV Finder](../fpv-finder/) uses it to show where a lost drone is.

## Install

1. Copy `flight.lua` to `/SCRIPTS/TELEMETRY/` on the SD card.
2. In the model, open the **Display** page and set a screen to **Script**,
   **flight**. Do this for every model that you want to record.
3. The telemetry sensors must be discovered, see the FPV Finder README.

The arm switch is `SA`, armed when it is down. If you use another switch, change
`ARM_SWITCH` at the top of the file.

## Use

Fly as usual. Open the telemetry screen after landing to see the report. Turn the
wheel for older flights.

| Item | Meaning |
|---|---|
| `Time` | From arming to disarming |
| `Min LQ`, `dBm` | Weakest link quality and signal that the drone received |
| `Min V` | Lowest battery voltage under load |
| `mAh` | Used in this flight |
| `Max A`, `km/h` | Highest current and GPS speed |
| `Far` | Largest distance from takeoff, needs GPS |
| `Lost` | How many times telemetry was lost |

Values stay 0 when the drone has no sensor for them. Flights shorter than 10
seconds are not recorded.

Every flight is also added to `/LOGS/flights.csv`, which opens in Excel.

## Limits

- Nothing is recorded while a script from the **Tools** menu is open.
- Disarm before you turn the radio off, otherwise that flight is not recorded.
  The last GPS position is saved as soon as the link is lost.
- The takeoff point is known only if GPS has at least 5 satellites within 10
  seconds after arming.
- `Lost` counts lost telemetry. The drone may still have had control.

Tested with simulated flights on a computer, not yet with a real drone.
