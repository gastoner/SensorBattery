# Sensor Battery

[Garmin Connect IQ data field](https://apps.garmin.com/apps/3080c63d-6b93-460b-bfcd-3522a5a2cd20) showing battery levels for connected ANT+ and BLE sensors.

## Set up Sensor Battery

Install the field from the store linked above and sync your Garmin device. Open the data screen settings for your activity profile. Add a screen or edit an existing one, then select **Sensors Battery** from the Connect IQ data fields. A single-field layout gives the battery list the full screen.

![Scan for BLE sensors, select HRM-Dual or an unnamed strap, and return to the activity. The optional ANT+ link changes the displayed row from HRM-Dual at 84% to Custom HRM name at 84%.](docs/images/sensor-battery-guide.png)

**Why “Unnamed HRM #2”?** The strap may omit its name from its Bluetooth broadcast, or Garmin’s API may return the scan result without a name. When the app also has no serial number, it adds a number such as **#2** to distinguish the scan entry.

**Cadence: --** means a battery reading is unavailable. For a fresh reading, select **Refresh battery** in the sensor’s category and return to the activity.

## Supported sensors

Power meter, shifting, Varia rear light, front light, heart rate, cadence, speed, and device battery. Compatible ANT shifting remains independent of BLE Di2 selection.

## Select a BLE sensor

Keep your existing Garmin ANT+ sensor connections. The BLE selector chooses which sensor supplies the battery reading. For a heart-rate monitor (HRM) or power meter (PM), **Link ANT+ sensor** optionally uses the name of the corresponding Garmin-paired sensor in the activity field. Di2 uses its BLE identity. You can read the battery without linking an ANT+ sensor.

Open **Sensor Battery’s on-device data-field settings** from the activity’s Connect IQ settings. Wake your sensors and select **Scan all sensors**. Wait about ten seconds, then select **OK**. Open a category and select a result to save it. Discovered sensors remain available while the app is open. HRM, PM and Di2 scan together, and each BLE identity—including left and right pedals with similar names—remains a separate result. Open **Selected BLE sensor** to inspect its full saved name.

The scan action is global; category menus do not scan. Previously discovered results remain available across categories and rescans until the app session ends. The touch screen and physical buttons use the same actions. In the Connect IQ simulator, use **Settings → Trigger App Settings**. Ordinary simulated heart-rate or power values are not BLE advertisements.

The app no longer participates in **Sensors & Accessories → Add**. Old `SB:` entries can remain in Garmin’s sensor list, but selection is now managed in Sensor Battery’s settings. Saved choices survive this upgrade. You do not need to remove your normal ANT+ connections.

Sensor Battery shows readings for the current connection session. It clears a value when its activity sensor disconnects, its category is disabled, its selection changes, or a refresh fails; saved sensor identities and ANT links remain stored. PM shows only its selected BLE battery. HRM uses its selected BLE battery. Shimano Di2 uses a matching current ANT battery while BLE is unavailable, then its selected BLE battery after a successful read. SRAM/Campagnolo shifting and other ANT sensors use their current ANT battery reports. The short BLE connection intentionally ends after sampling and does not by itself clear a value.

Bonding is separate from selection. The app attempts enrollment for a newly selected sensor only when supported; an approved open connection can provide battery readings when Garmin and the sensor allow it. Garmin controls security warnings. Battery connections and bond requests happen in the activity, not while choosing a sensor.

To forget a preference, open its category in the selector, review the full name, and select **Forget sensor**. **Scan all sensors** retains selections. **Forget all selections** clears app preferences; deletion of Garmin-managed security keys is not promised.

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
