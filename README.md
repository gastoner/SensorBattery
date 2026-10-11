# Sensor Battery

[Garmin Connect IQ data field](https://apps.garmin.com/apps/3080c63d-6b93-460b-bfcd-3522a5a2cd20) showing battery levels for connected ANT+ and BLE sensors.

## Supported sensors

Power meter, Di2/shifting, Varia rear light, front light, heart rate, cadence, speed, and device battery.

## Select a BLE sensor

Keep your existing Garmin ANT+ sensor connections. ANT+ battery readings do not require a BLE selection. The BLE picker is a separate setup for battery reads over Bluetooth; pairing the same physical sensor over ANT+ does not select its BLE identity. In this app, HRM battery percentage is read over BLE; power meters and shifting can also report battery information over ANT+.

On Garmin devices that support Connect IQ sensor pairing (API 5.1 or later), wake the sensor and open **Sensors & Accessories → Add New → Search All**. Choose the result showing the full BLE name followed by `SB`. A previously selected Di2 may show its observed serial first. The app entry itself is not a physical sensor: setup is complete when you have selected a result naming your sensor. Return to an activity containing the Sensor Battery data field to take the battery sample. If a Di2 does not advertise a name, its serial can be read only after the activity connects to it; later picker scans can use that serial for the same saved sensor.

Only supported BLE advertisements appear in this picker. An ANT+ connection alone does not make a sensor appear here; it must also advertise its supported BLE service. If the picker remains on “Connecting to Sensor Battery” without any named results, no BLE selection has been completed. Do not remove your working ANT+ connections to try to fix that screen.

On supported devices, Sensor Battery connects only to the selected sensor. It waits up to about 45 seconds for that sensor during a refresh, then keeps the last successful reading and tries the selection again at the next normal refresh. It does not search for a substitute sensor. On older devices without native sensor selection, including Edge 530, the existing automatic discovery behavior remains in use.

Bonding is attempted once for a newly selected sensor when supported. Sensors that do not bond can still be read over an open connection when Garmin and the sensor allow it. To remove one preference, open **Sensors & Accessories**, choose the Sensor Battery entry, and select **Forget/Remove**. The **Rescan and Forget BLE Sensors** setting clears all Sensor Battery selections and asks Garmin to unpair bonded BLE devices available to the app before rescanning. Garmin documents removal from its paired-device store, but does not guarantee that this also erases system security keys.

## Build & run

Requires [Connect IQ SDK](https://developer.garmin.com/connect-iq/sdk/) 9.1.0 and a local `developer_key` (gitignored — never commit it).

### VS Code (recommended)

Use the [Monkey C](https://developer.garmin.com/connect-iq/) extension:

1. Open this folder in VS Code
2. **Monkey C: Build for Device** (or Run) — pick your device
3. Sideload via Garmin Express or copy the `.prg` to `GARMIN/APPS/` on the device

### Text that does not fit

The data field reduces the preferred font as needed to keep all enabled rows
visible together on one screen. The “Sensors” label stays at the top and uses
the same adaptive font as the rows, which fill the remaining display height in
fixed vertical positions. Text
that exceeds its available width scrolls left and right inside the row. On
round displays, text bands widen toward the center to use the available screen
area. Movement follows normal field redraws and needs no button or swipe.

## Docs

- [CLAUDE.md](CLAUDE.md) — project overview for contributors and AI tools
- [docs/architecture.md](docs/architecture.md) — class design and data flow
- [docs/specs.md](docs/specs.md) — behavior, timings, and state machines
- [docs/development.md](docs/development.md) — conventions and local setup
