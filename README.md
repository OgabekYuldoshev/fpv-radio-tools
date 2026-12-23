# FPV Radio Tools

Lua tools for EdgeTX radios, made for FPV pilots.

## Tools

| Tool | What it does |
|---|---|
| [FPV Finder](fpv-finder/) | Finds a lost drone by the signal strength of its ELRS / Crossfire link. The closer you get, the faster and higher the beeps. No GPS needed. |
| [Flight Report](flight-report/) | Records every flight: lowest link quality and voltage, mAh used, distance. Saves the last GPS position for FPV Finder. |
| [Pocket FPV](pocket-fpv/) | Tiny FPV simulators on the radio's own screen: an open freestyle world with tricks and combos, and gate racing with lap times. |

## Install

1. Connect the radio by USB and choose **USB Storage**.
2. Copy the tool's `.lua` file to `/SCRIPTS/TOOLS/` on the SD card.
   Flight Report goes to `/SCRIPTS/TELEMETRY/` instead, see its README.
3. Eject the drive and unplug the cable.
4. On the radio, press **SYS**, open **Tools** and select the tool.

Each tool has its own README with supported radios, setup, controls and
troubleshooting. Read it before you use the tool.
