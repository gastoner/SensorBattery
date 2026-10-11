# Architecture

## Overview

Sensor Battery is a Connect IQ **data field** (`type="datafield"` in `manifest.xml`). It displays battery status for cycling sensors connected via ANT+ and BLE on a single scrolling list.

```mermaid
flowchart TB
  App[SensorBatteryApp] --> View[SensorBatteryView]
  App --> Pairing[SensorBatteryPairingDelegate on API 5.1+]
  View --> AntListeners[ANT+ Listeners]
  View --> BleMgr[BleBatteryManager]
  AntListeners --> AntPlus[AntPlus APIs]
  BleMgr --> BLE[Toybox.BluetoothLowEnergy]
  View --> onUpdate[onUpdate paint loop]
```

## Source files

| File | Lines | Role |
|------|-------|------|
| `SensorBatteryApp.mc` | ~35 | App entry, creates View, reloads settings |
| `SensorBatteryView.mc` | Data field UI, ANT+ listeners, row rendering |
| `SensorBatteryBackground.mc` | White background drawable |
| `BleBatteryManager.mc` | BLE scan/pair/read state machine and selected-device storage |
| `SensorBatteryPairing.mc` | Garmin native picker delegate and scan adapter |
| `TextOverflow.mc` | Fixed row geometry and horizontal scroll timing helpers |

## SensorBatteryView

Extends `WatchUi.DataField`. Owns all ANT+ sensor subscriptions and the display logic.

### ANT+ listeners (inner classes)

| Listener | AntPlus type | Battery source |
|----------|--------------|----------------|
| `MyShiftingListener` | Shifting | Per-component Di2 battery |
| `MyBikeRadarListener` | BikeRadar | Rear Varia light (same device) |
| `MyLightNetworkListener` | LightNetwork | Front light |
| `MyBikePowerListener` | BikePower | L/R power meter |
| `MyBikeCadenceListener` | BikeCadence | Cadence sensor |
| `MyBikeSpeedListener` | BikeSpeed | Speed sensor |

Lifecycle is managed in `syncSensorLifecycle()` — listeners are created/destroyed based on user settings and activity state.

### Display pipeline

1. `compute()` — run ANT+ battery polling, BLE identity feed and sampling, then light/device battery polling in separate stages
2. `onUpdate()` / `onUpdateInner()` — build and sort the reused row buffers, measure the actual field bounds, then draw clipped rows using the adaptive font ladder

Row buffers are reused each frame to avoid allocations on constrained devices.
The renderer reduces the shared font size as needed to show every row together.
The “Sensors” label stays at the top in the same font as the rows, which fill the
remaining display height in fixed vertical slots. Text moves left and right only
when it overflows its clipped horizontal area. On round displays, each text
clip follows the available horizontal chord, so rows near the vertical center
get more width. Movement follows the normal redraw cadence and uses no animation
timer.

The compute stages return before the next stage runs. This releases ANT+ polling
locals before the nested registry-to-BLE identity feed, avoiding stack exhaustion
on the Edge 530.

### Identity feed (ANT → BLE)

`feedAntIdsToBleMgr()` and related helpers push registered sensor IDs, names, and optional BLE addresses from Garmin's sensor registry into `BleBatteryManager`. This lets BLE scans match the correct HRM, power meter, or Di2 unit when multiple devices are nearby.

Key methods:
- `maybeFeedAntIdsToBleMgr()` — throttled full feed (every 15 ticks)
- `pushLiveHrmAntTarget()` — updates live HRM ANT ID when HR data is active
- `pushLiveAntIdsCheap()` — lightweight live ID updates for PM and Di2

## BleBatteryManager

Manages BLE battery reads for three device types in a round-robin:

| Slot | Device | Refresh interval |
|------|--------|------------------|
| `DEV_HRM` (1) | Heart rate monitor | 1200 ticks |
| `DEV_PM` (2) | Power meter | 7200 ticks |
| `DEV_DI2` (0) | Shimano Di2 | 7200 ticks |

### Phase state machine

When several slots need sampling, phases run in priority order: HRM → HRM_WAIT → PM → PM_WAIT → Di2 → DI2_WAIT → IDLE.

Each phase: scan → pair (deferred to `compute()`, not scan callback — CIQQA-4261) → discover Battery Service → read characteristic → disconnect → next phase. Battery values remain cached for display, but no BLE device intentionally remains connected while the manager is idle.

### Manager states

`MGR_OFF` → `MGR_SCANNING` → `MGR_RUNNING` → back to scanning, with `MGR_ERROR` / `MGR_IDLE` for backoff.

Per-device states: `DS_IDLE` → `DS_PAIRING` → `DS_SUBSCRIBING` → `DS_ACTIVE` → `DS_DISCONNECTED`.

### Matching

Legacy BLE discovery matches scan results against ANT candidate IDs and Garmin-stored sensor names using:
- `MATCH_ID` — ANT ID match
- `MATCH_STRICT` — ID + name match
- Optional BLE address from `SensorInfo`

### Native selection and bonding

`SensorBatteryApp.getSensorDelegate()` exposes Garmin's native sensor picker where supported. `SensorBatteryPairingDelegate` scans once for all supported HRM, Cycling Power and Shimano Di2 devices, reporting every supported identity from its live advertisement callback and keeping the scan open for 10 seconds so more devices can appear in the same pass. It deduplicates by BLE identity and does not hold a `ScanResult` for later notification after the scan callback returns. Picker labels put the full BLE name first and append `SB`, because Garmin clips long labels from the end; a selected Di2 can use its observed serial before the marker after that serial has been read and cached. Category remains in `SensorInfo.type`, not in the label. Each distinct result gets a scan-local `partNumber` so identical advertised names do not collapse to the same picker metadata; actual pairing identity remains the BLE scan result. If a Di2 has no advertised name or cached serial, the label starts with `unnamed` or its advertised BLE name. Advertisement callbacks enforce the time budget; an empty scan relies on Garmin to stop it. Pairing stores the selected scan identity, raw advertised name and security state; the activity manager matches a fresh advertisement before connecting. That identity match is sufficient for an explicit selection even when its advertisement omits the expected service UUID or Shimano metadata. On picker-capable devices the manager never connects without a selection and never falls back to another sensor. It gives the selection 45 ticks per sample, then keeps the cached reading and retries on the normal refresh schedule. A new selection may start one bonding attempt; an open read remains usable and is remembered as open. Older devices retain legacy discovery and fallback.

Legacy HRM and PM discovery uses the original 45-tick sample phases, 10-tick scan
windows, and scan pauses starting at 20 ticks and capped at 120. Each callback
filters advertisements by category, compares compatible BLE names against ANT
candidate IDs, and selects the active-ID match first, another registered-ID
match second, or otherwise the strongest compatible signal. Garmin display
names do not affect that identity matching. Discovery does not require activity
heart-rate data or a connected ANT power listener. Refresh intervals remain
1200 ticks for HRM and 7200 for PM/Di2, including readings obtained through
legacy signal fallback.

A callback hands its fresh winner to the next `compute()` tick. It does not wait
through identity-ranking windows or retain native results across scan restarts.
`pairDevice()` stays in `compute()` rather than a scan callback. Null returns and
pairing exceptions discard the failed result and return the slot to discovery;
connection failures release the pairing slot. A successful connection clears a
previous transient pairing error. Debug rows show Garmin sensor names under `A:`
and the pairing target under `P:`.

Battery percentage and source name are cached together only after a successful
read. Legacy ID matches can resolve to their Garmin display name; a selected
sensor or legacy signal fallback uses the actual BLE-advertised name. Failed
attempts do not rename a cached reading. Selected Di2 is trusted by its saved BLE
identity and does not compare its serial with ANT IDs; legacy Di2 keeps Shimano
filtering and ANT/serial verification.

## Settings integration

`loadSettings()` reads Connect IQ properties and toggles sensor visibility, row positions, text zoom, debug mode, and BLE rescan flag. Changes trigger `syncSensorLifecycle()` to start/stop listeners.

If BLE remains enabled while a category changes, `syncSensorLifecycle()` calls
`BleBatteryManager.configure()` so its per-slot state follows the new settings.
Turning a slot off releases that slot's connection references and discards a
pending pairing attempt. Turning all BLE categories off stops the manager.

Native picker selections are stored as one versioned dictionary per slot under
the existing selection key. Startup still reads the prior two-key format so
existing user selections survive the storage change.

## Permissions

From `manifest.xml`: Ant, BluetoothLowEnergy, Sensor.
