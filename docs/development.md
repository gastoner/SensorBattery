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

The extension's Testing view builds and runs the `(:test)` fixtures. Select the
representative `d2mach1`, `edge530`, and `edge1050` targets. Some tests exercise
native BLE/ANT behavior; simulator failures must be separated from compile
failures, and simulator fakes cannot validate real sensor timing or bond-key
persistence.

## Conventions

- Keep BLE `pairDevice()` calls in `compute()`, not inside scan callbacks
  (Garmin VM crash CIQQA-4261).
- Keep compute work split into stages so polling locals are released before the
  registry-to-BLE identity feed on Edge 530.
- Reuse bounded row buffers and keep animation on the normal data-field redraw
  cadence; do not add a per-row timer.
- Keep the test-only values in `SensorBatteryView.loadSettings()` visibly
  distinct from the defaults in `resources/settings/properties.xml`.
- Make changes focused and preserve existing retry, scan, and refresh timing
  unless a reviewed plan explicitly changes it.

## Important paths

| Path | Purpose |
|------|---------|
| `source/SensorBatteryView.mc` | Main UI, ANT+ listeners, layout and rendering |
| `source/BleBatteryManager.mc` | BLE state machine and stored sensor selections |
| `source/SensorBatteryPairing.mc` | Native sensor picker delegate |
| `source/TextOverflow.mc` | Fixed row layout and horizontal scroll helpers |
| `resources/settings/` | User-facing properties and defaults |
| `manifest.xml` | API level, products and permissions |
| `monkey.jungle` | Source paths and build entry point |

## Generated and private files

Build outputs under `bin/`, generated SDK folders, `.iq`/`.prg` files, settings
exports, and `developer_key` are ignored. Never commit `developer_key`.
