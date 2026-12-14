# Development guide

Local development uses the Garmin Connect IQ SDK, the Monkey C VS Code extension,
and a local `developer_key` for signed builds. The current verified setup is SDK
9.2.0 with JDK 17.0.20.1; the project manifest remains at API 3.3.0.

## Build and run

Use the Monkey C extension's **Build for Device**, **Run**, and **Build for Testing**
commands to select devices and test builds. The Garmin Dev skill's `build.sh`,
`run.sh`, `release.sh`, and `package.sh` helpers are also supported when that
skill is installed; run them from the repository root. `build.sh` uses the first
product in `manifest.xml` (`d2mach1` today). Choose other targets through the
extension, or build the full manifest product set with the skill's package
workflow. Do not edit the manifest just to select a build target.

The extension's Testing view builds and runs the `(:test)` fixtures. The
workspace Test Explorer matrix covers `fr965`, `fenix7`, `fenix847mm`,
`edge530`, `edge1040`, and `edge1050`. Run targets sequentially when the Garmin
simulator is unstable, and report compile errors, assertion failures, simulator
exceptions, and simulator-process crashes separately. Simulator fakes cannot
validate real sensor timing, BLE identity serialization, or bond-key persistence.

Core tests cover BLE selection and sampling state, battery percentage/color
mapping, font sizing, and scrolling/layout helpers. Device builds and visual
inspection are still required for pixel-level layout and font-resource checks.

## Refresh the English visual guide

The README embeds one [workflow image](images/sensor-battery-guide.png).
Use an Edge 1040 single-field layout with **Text Size** set to **Larger** (−1) and **Debug Mode (raw sensor data)** off.
The [source captures](guide/captures/) are native 282 × 470 PNGs from **File → Save Screen Capture** in Connect IQ Simulator.

For repeatable sample readings without cycling hardware, create a fresh local
copy from the release revision. Run these commands from the repository root on
macOS or Linux. The fixture has a separate app ID and supplies example display
data to the simulator. The selected example and link last until the app exits.

```sh
mkdir -p bin
preview_dir=$(mktemp -d "$PWD/bin/guide-preview.XXXXXX")
cp -R source resources tests manifest.xml monkey.jungle "$preview_dir/"
ln -s "$PWD/developer_key" "$preview_dir/developer_key"
(cd "$preview_dir" && patch -p1 < ../../docs/guide/example-data.patch)
```

Open that copy in the Monkey C extension and run it on **Edge 1040**. Keep the
original project as the source for the store build. Save the following screens
into the original repository’s `docs/guide/captures/` folder.

| Capture | Action |
|---|---|
| `settings.png` | Open **Settings → Trigger App Settings** before selecting a sensor. |
| `selection.png` | Select **Scan all sensors**, wait for **Scan complete**, then select **OK → HRM → HRM-Dual**. Keep both the selected strap and **Unnamed HRM #2** visible. |
| `before-link.png` | Back out to the activity. Capture **HRM-Dual: 84%**. |
| `ant-sensor.png` | Reopen settings, then **HRM → Link ANT+ sensor**. Capture the paired **Custom HRM name** entry. If **Trigger App Settings** is disabled, use **Settings → Timeout App Settings**, then trigger it again. |
| `linked-settings.png` | Select **Custom HRM name**. Capture the HRM menu with both the selected BLE name and the linked ANT+ name. |
| `after-link.png` | Return to the activity and capture the scrolling **Custom HRM name: 84%** row. |

With Python 3, Pillow, and Arial or DejaVu Sans installed, run
`python3 docs/guide/render.py` from the repository root. Open the resulting PNG
and check the names, arrows and three bottom crops against the new screens.
The crop coordinates and English captions are in [the renderer](guide/render.py).

## Conventions

- Keep BLE `pairDevice()` calls in `compute()`, not inside scan callbacks
  (Garmin VM crash CIQQA-4261).
- Keep compute work split into stages so polling locals are released before the
  nested sensor work on Edge 530.
- Reuse bounded row buffers and keep animation on the normal data-field redraw
  cadence; do not add a per-row timer.
- Make changes focused and preserve existing retry, scan, and refresh timing
  unless a reviewed plan explicitly changes it.

## Important paths

| Path | Purpose |
|------|---------|
| `source/SensorBatteryView.mc` | Main UI, ANT+ listeners, layout and rendering |
| `source/BleBatteryManager.mc` | BLE state machine and stored sensor selections |
| `source/SensorBatterySettings.mc` | On-watch BLE sensor selector |
| `source/TextOverflow.mc` | Fixed row layout and horizontal scroll helpers |
| `resources/settings/` | User-facing properties and defaults |
| `manifest.xml` | API level, products and permissions |
| `monkey.jungle` | Source paths and build entry point |

## Generated and private files

Build outputs under `bin/`, generated SDK folders, `.iq`/`.prg` files, settings
exports, and `developer_key` are ignored. Never commit `developer_key`.

## BLE selector verification

Use **Settings → Trigger App Settings** in the simulator to open the app-owned
selector. Manage Sensors is no longer used. Verify Scan, Back/cancel, a silent
scan deadline, the main menu and inline category sensor lists, immediate
selection feedback, and return to the field. Timers are forbidden
for data fields even in settings (confirmed by a simulator Permission Required
error); compute is suspended in settings too. The scan view requests redraws during
its bounded ten-second window and checks elapsed time on each redraw.

The main menu contains one global scan action, HRM, PM, Di2, refresh-all, and
forget-all. Category menus show the selected BLE name, ANT link, refresh, and Forget sensor,
followed by two inline discoveries per page. Selecting a discovery saves it and
updates the current category screen immediately. ANT pages show four paired sensors,
with custom names as labels and an ANT number only when needed to distinguish entries. Full device names are submitted to Menu2, with the trailing
identity repeated in the subtitle so similar pedal names remain distinguishable
if Garmin clips a label.

Real ScanResult persistence, sensor names/identities, bonding and ANT+ coexistence
remain hardware checks. The selector never opens a BLE connection; normal
compute sampling reacquires an advertisement after a selection is saved.

## Device diagnostic log

Like BreakLight, SensorBattery writes timestamped `SB` messages with
`System.println()`. On the Garmin USB drive, create an empty file at
`GARMIN/APPS/LOGS/<installed PRG basename>.txt` before reproducing the issue.
For `SensorBattery.prg`, use `GARMIN/APPS/LOGS/SensorBattery.txt`.
Safely disconnect, open the activity field, reproduce the scan or battery-read
failure, then reconnect and collect that file. Remove the TXT file when done.
Logging is independent of the on-screen debug setting.

The log records app and settings lifecycle, sample start/finish, pairing attempts,
connection and encryption callbacks, battery reads and pairing timeouts. Settings
scans include names and advertised UUIDs for up to the first 32 new/unclassified
results per scanner instance, plus a received/accepted summary. This cap avoids
unbounded advertisement logging. Sensor names may identify your equipment.
BLE tick counters count compute calls; log timestamps are milliseconds.
The on-screen sample denominator follows the category timeout: 45 ticks for HRM,
PM and Di2.

Diagnostic version 2 adds selected sensor names, stored security state, advertised
UUIDs at pairing, available BLE connections and security API capabilities. It
records `isConnected()` and (where supported) `isBonded()` after pairing, on
connection callbacks, and every ten pairing ticks. Shared HRM link reuse,
app-requested disconnects, unexpected/late callbacks and battery service/characteristic
availability are logged. These queries do not change pairing or bonding policy.
For comparison, collect a manual refresh for HRM-Dual and HRM 200 separately.

Diagnostic version 3 adds selected pairing-candidate RSSI, appearance and up to
64 raw advertisement bytes; profile-registration results; pair-call duration;
and available connection counts plus up to four app-visible paired devices
before/after pairing and before timeout cleanup. These snapshots are not Garmin's
native ANT sensor inventory. The sample deadline also logs the preceding error
before the generic timeout replaces it. HRM uses plain pairing; PM/Di2 bonding
remains enabled where supported. Logs cannot reveal a controller-level failure
reason if Garmin delivers no connection or encryption callback.

Diagnostic version 4 restores active-sample HRM reuse and permits pending HRM
connections to finish until the original 45-tick sample deadline. It logs the
30-tick pending notice, polling-detected connections, reuse and rejected duplicate
or retired callbacks. Device tests must compare HRM-Dual and HRM 200 with the same
native ANT+ pairing and strap state; simulator success alone does not establish
that the hardware regression is fixed.
