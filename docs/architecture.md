# Architecture

## Overview

Sensor Battery is a Connect IQ **data field** (`type="datafield"` in `manifest.xml`). It displays battery status for cycling sensors connected via ANT+ and BLE on a single scrolling list.

```mermaid
flowchart TB
  App[SensorBatteryApp] --> View[SensorBatteryView]
  App --> Settings[BleSensorSettings selector]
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
| `SensorBatterySettings.mc` | On-watch grouped selector and BLE scanner |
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

1. `compute()` — run ANT+ battery polling and BLE sampling, then light/device battery polling in separate stages
2. `onUpdate()` / `onUpdateInner()` — build and sort the reused row buffers, measure the actual field bounds, then draw clipped rows using the adaptive font ladder

Row buffers are reused each frame to avoid allocations on constrained devices.
The renderer reduces the shared font size as needed to show every row together.
The “Sensors” label stays at the top in the same font as the rows, which fill the
remaining display height in fixed vertical slots. Text moves left and right only
when it overflows its clipped horizontal area. On round displays, each text
clip follows the available horizontal chord, so rows near the vertical center
get more width. Movement follows the normal redraw cadence and uses no animation
timer.

ANT subscriptions and BLE battery sampling run independently. BLE identities come from an explicit app selection. Optional per-category ANT links store the paired ANT serial and selected BLE identity together, so the user can choose its custom display name without changing Garmin's activity sensor connection. Associations are label metadata only: missing, mismatched or unreadable links do not block selected BLE sampling or invalidate readings. Every BLE category is eligible whenever it is enabled and selected; no live HR, power or ANT connection is required, so batteries can be read when not riding. Di2 is additionally blocked when live ANT shifting is known SRAM/Campagnolo, and has no ANT link: Edge does not share a natively paired Di2 with the data field's ANT channel, so there is no ANT identity to link. A selected Di2 is labelled `DI2:<BLE serial>`.

## BleBatteryManager

Manages BLE battery reads for three selected device types, serializing work through a bounded per-category request queue:

| Slot | Device | Refresh interval |
|------|--------|------------------|
| `DEV_HRM` (1) | Heart rate monitor | 1200 ticks |
| `DEV_PM` (2) | Power meter | 7200 ticks |
| `DEV_DI2` (0) | Shimano Di2 | 7200 ticks |

Manual requests take priority, followed by newly eligible selections in arrival
order. Periodic refreshes and retries follow by due time; simultaneous
eligibility (e.g. at start-up) uses HRM → PM → Di2 as a deterministic tie-break.
A shared presence scan (10 ticks) first finds which due selections are
advertising; seen sensors are sampled one at a time, reusing the seen
advertisement, and unseen ones are marked "Not advertising" and retried.
Duplicate requests promote existing work, while active samples keep their
original deadlines. The queue and its debug display use the same selector.

### Phase state machine

When several slots need sampling, only one runs at a time. A three-tick settling pause follows each attempt. A failed sample is retried once after 30 compute ticks, then at the category's normal refresh interval; the last successful value stays displayed until a new successful read replaces it.

Each phase: scan → pair (deferred to `compute()`, not scan callback — CIQQA-4261) → discover Battery Service → read characteristic → disconnect → next phase. A successful reading is valid only for the current activity sensor session. An intentional BLE disconnect after sampling does not end that session; an ANT disconnect, disablement, replacement or failed refresh clears the value and its source.

Debug rows report manager state (`OFF`, `SCAN`, `RUN`, `ERR`, `IDLE`),
per-device phase (`IDLE`, `PAIR`, `SUB`, `ACT`, `DISC`), operation and queued
categories. `ACT` means the BLE connection is active; battery success is shown
separately. Linked ANT rows use the persisted custom name. Rendering does not
load storage or enumerate registered ANT sensors.

### Manager states

`MGR_OFF` → `MGR_SCANNING` → `MGR_RUNNING` → back to scanning, with `MGR_ERROR` / `MGR_IDLE` for backoff.

Per-device states: `DS_IDLE` → `DS_PAIRING` → `DS_SUBSCRIBING` → `DS_ACTIVE` → `DS_DISCONNECTED`.

### Selection and matching

The on-watch settings selector has one global scan action for HRM, Cycling Power and supported Shimano BLE services. A bounded collection of up to 32 identities lives in memory for the app session; category pages show up to eight results at a time with numeric menu IDs. Saved selections use the existing versioned per-category records. Classification uses advertised service UUID equality, documented HRM appearance, verified Shimano service identifiers, or an already saved BLE identity. Names do not determine the category.

Sampling uses the selected BLE identity and reacquires a fresh matching advertisement; pairDevice() remains in compute() to avoid Garmin VM crash CIQQA-4261. Bonding is independent of selection and battery reads. ANT links associate the registered paired ANT serial with the selected BLE identity; they do not switch Garmin's activity sensor. PM display is BLE-only. Matching current ANT reports can supply Di2, SRAM/Campagnolo shifting and other ANT sensor rows while connected. Old values are cleared when the activity connection ends or a refresh fails.

## Settings integration

`loadSettings()` reads Connect IQ properties and toggles sensor visibility, row positions, text zoom, and debug mode. Changes trigger `syncSensorLifecycle()` to start/stop listeners.

If BLE remains enabled while a category changes, `syncSensorLifecycle()` calls
`BleBatteryManager.configure()` so its per-slot state follows the new settings.
Turning a slot off releases that slot's connection references and discards a
pending pairing attempt. Turning all BLE categories off stops the manager.

Selections are stored as one versioned dictionary per slot under the existing key. Startup still reads earlier formats so existing choices survive. Discovery results live for one app session and are cleared at app startup.

## Permissions

From `manifest.xml`: Ant, BluetoothLowEnergy, Sensor.

### Shifting connection snapshots

ANT shifting counts as connected while broadcasts keep arriving in
`onMessage`/`onShiftingUpdate` (10-second timeout). Device-state callbacks and
the `getDeviceState()` poll only supply the device number: Edge reports `CLOSED`
with no device number for a natively paired Di2 even while the Edge shows it
connected. On timeout the ANT battery parts, serial and manufacturer are
cleared. The manufacturer comes from common page 80 (`0x50`, bytes 4-5), with
`getManufacturerInfo(0)` as a fallback. ANT shifting never gates Di2 BLE
sampling; it only supplies manufacturer evidence for the SRAM/Campagnolo
ANT-only path.
