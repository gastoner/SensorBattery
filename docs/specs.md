# Functional specification

Detailed behavior of the Sensor Battery Connect IQ data field, derived from `source/SensorBatteryView.mc` and `source/BleBatteryManager.mc`.

## App identity

| Property | Value |
|----------|-------|
| Name | Sensors Battery |
| Type | Data field |
| Entry class | `SensorBatteryApp` |
| View class | `SensorBatteryView` |
| Min API | 3.3.0 |
| App UUID | `d501f5c0-10e0-4870-a4ae-ee095de5c680` |
| Supported devices | 59 products in `manifest.xml` |

### Permissions

Ant, BluetoothLowEnergy, Sensor, SensorHistory, UserProfile

---

## Time base

All timeouts and intervals in `BleBatteryManager` are measured in **ticks**: one tick per `compute()` call from the data field. In an active activity this is typically ~1 Hz, so **45 ticks ≈ 45 seconds** unless the field is paused.

---

## Main loop

Each activity frame:

```mermaid
flowchart TD
  compute[compute] --> ant[Poll ANT+ listeners]
  ant --> bleFeed[Identity feed to BLE mgr]
  bleFeed --> bleTick[BleBatteryManager.compute]
  bleTick --> lights[Poll radar, lights and device battery]
  lights --> onUpdate[onUpdateInner: build rows and draw]
```

1. **`compute`** — call `computeAntBatteries`, `computeBleBatteries`, then `computeLightAndDeviceBatteries` sequentially. Each stage returns before the next begins so ANT+ polling locals are released between stages. Sensor polling order, BLE timing and battery merging are unchanged.
2. **`onUpdateInner`** — build sortable row buffers, pick fonts, draw title + rows.

Row buffers (`mRowSortKeys`, `mRowTexts`, `mRowColors`) are reused every frame to avoid allocations.

---

## Display rows

### Row ordering

Each sensor type has a user-configurable position (1–8). Rows are sorted by `position * 10 + subIndex` so multiple lines from one sensor stay grouped (e.g. debug shift rows).

### Battery status → display

| AntPlus status | Shown text | Color |
|----------------|------------|-------|
| `BATT_STATUS_NEW` | 100% | Green |
| `BATT_STATUS_GOOD` | 75% | Green |
| `BATT_STATUS_OK` | 50% | Green |
| `BATT_STATUS_LOW` | 25% | Orange |
| `BATT_STATUS_CRITICAL` | 10% | Red |
| `BATT_STATUS_INVALID` | `--` | Light gray |

ANT statuses convert to estimated percentages first. One percentage-color function is used for ANT, BLE and device battery rows: 50–100% green, 25–49% orange, 10–24% red, and 0–9% dark red; unknown values are light gray. The same function colors exact BLE/device percentages and estimated ANT percentages. Debug labels show the mapped percentage while their diagnostic row colors remain unchanged.

The percentage conversion for ANT status values is integer-valued (`NEW` 100,
`GOOD` 75, `OK` 50, `LOW` 25, `CRITICAL` 10, invalid -1). BLE percentages
remain exact for color selection; native fractional device battery values and
voltage readings retain their floating-point values.

### Font ladder

Built-in fonts only (`FONT_XTINY` … `FONT_LARGE`). `pickFont()` chooses index from row height and screen width:

| Screen width | Behavior |
|--------------|----------|
| ≥ 400 px (e.g. Edge 1050) | 42/28 px thresholds → MEDIUM/SMALL/TINY baseline |
| ≥ 280 px | 90/55/38 px thresholds |
| &lt; 280 px (e.g. Edge 530 ~246 px) | Earlier downscale: 55/38/26 px |

The adaptive result is floored at `FONT_SMALL`, then `textZoom` (-2 to +2)
selects a visibly distinct size profile. Negative values move upward and cap at
`customFontXL` on screens at least 400 px wide or `FONT_LARGE` elsewhere;
positive values use these reductions:

| Default | Smaller | Smaller (2x) |
|---------|---------|--------------|
| `FONT_SMALL` | `FONT_TINY` | `FONT_XTINY` |
| `FONT_MEDIUM` | `FONT_SMALL` | `FONT_TINY` |
| `FONT_LARGE` | `FONT_MEDIUM` | `FONT_TINY` |
| `customFontXL` | `FONT_LARGE` | `FONT_MEDIUM` |

This follows the ColoredHR/ColoredPower corner-text principle: compact displays
retain adjacent steps, while a large baseline makes the second reduction larger
enough to remain visibly different.

On screens at least 400 px wide with a `FONT_MEDIUM` baseline, the five settings
map to `customFontXL`, `FONT_LARGE`, `FONT_MEDIUM`, `FONT_SMALL`, and `FONT_TINY`
from largest to smallest. The custom font's 90 px line height includes lowercase
descenders. Smaller devices do not load the bitmap resource and remain capped at
`FONT_LARGE`.

Title font: `FONT_MEDIUM` on wide screens, `FONT_SMALL` otherwise.

---

## ANT+ sensors

Created in `syncSensorLifecycle()` when the corresponding setting is enabled and the AntPlus API exists on the device.

| Setting | AntPlus class | Display label | Data source |
|---------|---------------|---------------|-------------|
| `showPmBattery` | `BikePower` | PM (or BLE name) | L/R `getBatteryStatus()`; probes IDs 0–7 for missing right |
| `showShiftingBattery` | `Shifting` | Shift | Per-component labels (FD, RD, L, R, S…); up to 6 components by ID, else probe 0–7 |
| `showVaria` | `BikeRadar` + `LightNetwork` | R. Light | Radar battery; fallback to light network rear index |
| `showVariaMode` | (appended to rear row) | — | Rear light mode string |
| `showFrontLight` | `LightNetwork` | F. Light | Front light battery via network |
| `showFrontLightMode` | (appended) | — | Front light mode |
| `showHrm` | Activity/ANT+ targeting + BLE | HR | BLE battery percent; live heart-rate data remains on Activity/ANT+ |
| `showCadence` | `BikeCadence` | Cadence | `getBatteryStatus()` on first component |
| `showSpeed` | `BikeSpeed` | Speed | Same pattern as cadence |
| `showDeviceBattery` | `System.getSystemStats()` | Device | Watch/head-unit battery %; charging indicator |

### PM display priority

1. BLE power meter percent (if `BleBatteryManager` has a reading)
2. While BLE PM not exhausted (`retryCount < 5`): show `--`
3. When BLE exhausted: fall back to ANT+ L/R or single PM percent

### Shifting display priority

1. Current connected ANT+ per-component parts from `Shifting.getBatteryStatus()`
2. Current connected ANT raw battery page 0x52 parsed in `MyShiftingListener` (up to 4 batteries)
3. Current connected listener `onBatteryStatusUpdate`
4. Cached BLE Di2 percentage when no current ANT battery value is available

When ANT shifting data is present and Di2 BLE name is known, `setDi2NotNeeded()` skips BLE Di2 sampling.

### MyShiftingListener internals

- Listens for `COMMON_BATTERY_PAGE` (0x52) raw ANT messages
- Tracks up to `MAX_BATTERIES` (4) raw voltage/status entries
- Exposes device number, serial number and connection state for ANT battery diagnostics

---

## BLE manager overview

`BleBatteryManager` handles **one BLE device at a time** across three independently scheduled slots:

| Slot | Index | Device | Enabled when |
|------|-------|--------|--------------|
| Di2 | 0 | Shimano electronic shifting | `showShiftingBattery` |
| HRM | 1 | Heart rate strap | `showHrm` |
| PM | 2 | Power meter | `showPmBattery` |

Only one slot is actively pairing/connected during a sample cycle. The manager disconnects links it opens after a battery read or timeout. For HRM, it first looks for an already connected device accessible through `getPairedDevices()` with the exact nonempty BLE name saved in settings. A single matching device with Battery Level available can be read directly. The manager leaves that connection open. Missing or ambiguous matches use the ordinary scan and pair path.

### BLE services used

| UUID / service | Purpose |
|----------------|---------|
| `0x180F` Battery | Read `0x2A19` battery level |
| `0x180A` Device Info | Read `0x2A25` serial (Di2 verification) |
| `0x180D` Heart Rate | Identify HRM advertisements during scanning |
| `0x18EF` Shimano BLE | Di2 service UUID in scan |
| `0x18FF` Shimano ADV | Di2 advertisement UUID |
| `0x1818` Cycling Power | PM service UUID in scan |
| Manufacturer ID 1098 | Shimano manufacturer data |

Connect IQ exposes no ANT+ battery profile: `AntPlus.BatteryStatus` has no heart-rate
consumer, and there is no `AntPlus.HeartRate` API. HRM battery is therefore **BLE-only** and
the strap must advertise the Battery Service; an ANT-only HRM model shows the not-advertising
state below rather than a value. Power, shifting, lights, radar, speed and cadence can still
read battery over ANT+.

### Refresh intervals (ticks)

| Slot | Interval | Approx. time at 1 Hz |
|------|----------|----------------------|
| HRM | 1200 | ~20 min |
| PM | 7200 | ~2 h |
| Di2 | 7200 | ~2 h |

All BLE categories wait for an explicit selection and are otherwise eligible without live data or an ANT connection (Di2 is blocked only by known SRAM/Campagnolo shifting). For selections that need a new connection, one shared ten-tick presence scan looks for due sensors at once and ends early when all are seen. Seen sensors are sampled one at a time in queue order. The presence scan only proves a sensor is advertising: each sample starts its own scan session one tick after the presence scan stops and pairs from a fresh advertisement of the selected sensor, as 1.4.0 did. On Edge 530 an HRM paired from the presence-scan result never completes its connection, and a scan session left running from the presence scan does not report the strap again. Pairing still happens in `compute()`; if no fresh advertisement arrives within the ten-tick scan window the sample fails as `Advertisement lost`; unseen ones fail the attempt as "Not advertising" (asleep, out of range, or held by another BLE connection such as the Edge itself). Connection, bonding and reading remain bounded by a 45-tick attempt for every category. A failed sample gets one automatic retry after 30 ticks; a newly eligible selection cannot re-trigger within 60 ticks. A failed or missed attempt keeps the last successful battery value; only a new successful read replaces it (forgetting or disabling the sensor clears it). If that retry fails, the next automatic attempt waits for that category's normal interval (1200 ticks for HRM; 7200 ticks for PM and Di2). A successful sample uses the normal category interval. Only one category is sampled at a time. The bounded per-category request states are scheduled in this order: manual requests FIFO; newly eligible selections FIFO; periodic refreshes and retries by due time. If multiple selections become eligible in one compute tick (e.g. at start-up), HRM → PM → Di2 is the deterministic tie-break. Repeated requests do not duplicate work, and an active deadline is never extended. The scheduler inserts a three-tick settling pause after an attempt. A manual refresh selected in settings is queued and begins on a later activity `compute()` tick.

Selections are loaded from Storage on explicit events only — start-up, a settings selection change, a manual refresh, or resuming after the settings scanner — not on every compute tick. Reloading every tick meant six dictionary and `ScanResult` deserializations per second and, on firmware where a persisted `ScanResult` does not compare equal after deserialization, restarted the active phase forever (the sensor was never paired). A reload that finds the same name, serial and security treats the stored result as unchanged and keeps the running sample.

### When a selected sensor is not seen

The row explains why, using the presence scan's own evidence (debug builds also show `seen N/M`, matched advertisements out of results inspected):

| Text | Meaning |
|------|---------|
| `BLE profile unavailable` | No BLE profile registered for that category (or the scan returned nothing at all) |
| `No BLE match - reselect sensor` | Advertisements arrived but none matched the saved identity; reselect in settings |
| `Not advertising (ANT-only or in use)` | Other advertisements matched, but not this sensor: asleep, out of range, an ANT-only model, or its BLE connection is held by another device |

A sensor that fails consecutive presence scans without a single advertisement backs off to that category's normal refresh interval instead of retrying every 30 ticks, so an ANT-only strap does not keep the radio busy.

A sensor that *was* seen is no longer stuck on `Waiting for scan` when the next step fails: the row names it — `Pair failed` (the firmware refused to create a device), `Pair error` (the pairing call threw), `Bond failed` (secure enrollment failed) or `Identity mismatch` (the advertisement no longer matches the saved identity). In particular, a sensor already held by another connection (for example the Edge's own sensor link) shows `Pair failed` rather than an unexplained scan wait. A connect callback for the slot being paired is accepted even when its `Device` handle differs from the one `pairDevice()` returned (Edge 530 does this for an HRM; 1.4.0 accepted it too), and the overview line notes `E:conn:new handle`. The `SCAN_STATE_OFF` callback that follows the end of a presence scan does not cancel the queued pair; Edge 530 delivers it after the first seen sensor's pair is queued, which used to leave that sensor (HRM on ties) waiting out its whole sample window.

### Identity repair

If a saved identity matches nothing for two presence scans in a row, the manager may adopt a conservative fallback match: the stored name is non-empty and equal to the advertisement's device name **and**, when the stored result exposes service UUIDs, at least one of them is present on the advertisement. On adoption the live result replaces the stored one, is re-saved with its security value kept, and the row reports `Re-matched by name`. This recovers a saved identity that a firmware update or serialization change made stale; two identically named sensors are still separated by service UUIDs, and a name-only match is refused. The fallback is only available while the saved identity has never matched since the manager started, so a working selection cannot be swapped for a look-alike.


---

## BLE phase state machine

### On-watch sensor selection and bonding

The shifting ANT association menu enumerates all registered ANT sensors using
`Sensor.getRegisteredSensors(null)` because the API has no dedicated shifting
category. Its entries retain Garmin's custom names; the user chooses their
shifter from this list. HRM and PM still use their category filters. Registered
does not mean currently connected, and Garmin may omit a sensor from its API.

For selected Di2 sensors, the battery request completes before the optional BLE
Device Information serial request starts. Both remain bounded by the same sample
deadline. A serial is shown as `DI2:<serial>` only after it has actually been read
and saved against that BLE identity. Settings scans do not connect to retrieve
serials: an unseen, unnamed device initially remains `Unnamed Di2 #n`. Returning
to a category refreshes existing scan labels from the saved serial without
requiring another scan. The category menu keeps the selected name, ANT link,
refresh and forget controls above its inline discovery results. Selecting a
discovery updates that menu immediately; the selected-name row is informational.
With no battery reading, the normal shifting row shows the selected device and
sampling outcome instead of an unexplained `Shifting: --`.

`SensorBatteryApp.getSettingsView()` provides the on-watch BLE selector. There is no native SensorDelegate. The main menu has one global scan action and one entry for each category. One scan collects up to 16 distinct supported BLE identities (when full, a stronger advertisement replaces the weakest entry that is not a saved selection) across HRM, PM and Di2, using service UUID equality, HRM appearance, Shimano service identifiers and saved identity. Shimano manufacturer ID 1098 allows unnamed Di2 advertisements to appear. Brand names do not classify devices; equal names do not merge identities. Discoveries remain in one in-memory list until settings closes, then are released. Category menus show the selected BLE name, ANT link, refresh and forget actions, followed by two inline BLE results per page. The selected-name row is informational, selection updates immediately, and forgetting uses one confirmation. ANT choices use four registrations per page, tolerate individual malformed records, and keep generic shifting candidates while excluding positively unrelated types. Menu item IDs are stable numeric discovery indexes, not full records. Later scans update existing identities. Only one scanner may own the radio: `BleSensorSelection.beginScanner()` refuses a second scanner while one is active, and `endScanner()` only lets the current owner turn scanning off, so a re-shown scan view or a settings dismissal that bypasses `onHide` cannot leave an orphan scanner to stop a newer scan. `SensorBatteryApp.finishSettings()` releases the app's scanner reference before entries are cleared. The visible scan view requests redraws and checks a ten-second elapsed deadline; Toybox.Timer is unavailable and compute is suspended in data-field settings. Scan callbacks never pair. On completion, OK returns to the main menu; choosing a result saves and verifies it immediately, then updates the existing category menu. Existing versioned selection storage remains valid. Settings temporarily owns the BLE delegate; sampling is suspended with pending work invalidated, and the manager delegate is restored synchronously on completion. ANT processing continues. ANT links are matching metadata, not a change to Garmin's activity sensor choice. A selected HRM, PM or Di2 (Di2 unless live shifting is known SRAM/Campagnolo) queues its BLE read regardless of the saved ANT label association. ANT links supply display names only; changing or failing to load a link does not invalidate readings or restart a sample. Di2 eligibility needs no ANT connection; only live SRAM/Campagnolo manufacturer evidence blocks it. The Di2 category has no ANT link entry (a stale Di2 link is deleted at startup); the Di2 is identified by its saved BLE identity and labelled with its BLE serial. Stored label metadata cannot establish the connected brand.

When opening a connection during a sample window (45 ticks for every category), the manager only accepts a fresh advertisement matching the stored selection. A newly selected PM or Di2 gets one secure pairing/bonding attempt when supported (an HRM never bonds: it pairs with a plain `pairDevice()` as in 1.4.0, because straps expose battery level unencrypted and can drop the link when asked to bond); existing selections reuse a saved bond or remembered open connection without prompting for enrollment again. Bonding failure does not prevent an ordinary Battery Service read when security permits. A failed refresh clears the displayed battery and source, then retries on the bounded policy. The intentional short BLE disconnect after sampling does not end the activity sensor session. An ANT searching/closed/dead state, disablement or selection replacement clears the associated current-session reading. Forgetting a sensor through app settings clears only its matching app selection; Garmin-managed security keys are not promised to be removed.

Bonding capability remains independent of selection support. Selected-only BLE matching applies to older devices as well. Bond-key retention across `unpairDevice()` and behavior across device restart require hardware validation because the API documentation does not specify those details.

The queue chooses the next eligible slot. The fixed HRM → PM → Di2 order applies only to same-tick ties:

```mermaid
stateDiagram-v2
  direction LR
  HRM: PHASE_HRM
  HRM_WAIT: PHASE_HRM_WAIT
  PM: PHASE_PM
  PM_WAIT: PHASE_PM_WAIT
  DI2: PHASE_DI2
  DI2_WAIT: PHASE_DI2_WAIT
  IDLE: PHASE_IDLE

  HRM --> HRM_WAIT
  HRM_WAIT --> PM: PM queued next
  HRM_WAIT --> DI2: Di2 queued next
  HRM_WAIT --> IDLE: no eligible request
  PM --> PM_WAIT
  PM_WAIT --> HRM: HRM queued next
  PM_WAIT --> DI2: Di2 queued next
  PM_WAIT --> IDLE: no eligible request
  DI2 --> DI2_WAIT
  DI2_WAIT --> HRM: HRM queued next
  DI2_WAIT --> PM: PM queued next
  DI2_WAIT --> IDLE: no eligible request
  IDLE --> HRM: highest-priority request
  IDLE --> PM: highest-priority request
  IDLE --> DI2: highest-priority request
```

### Per-phase behavior

**PHASE_HRM / PHASE_PM / PHASE_DI2**:
- Pair/connect via scan or reclaim a compatible paired device
- Discover the Battery service and issue one Battery Level characteristic read
- Disconnect after a successful read or the slot timeout (45 ticks for every category)
- On timeout without a read, increment `retryCount`
- Keep a successful value only while its matching activity-sensor connection remains active; intentional BLE disconnection after sampling does not clear it

**PHASE_HRM_WAIT / PM_WAIT / DI2_WAIT**:
- Wait `UNPAIR_WAIT` (3 ticks) after disconnect before selecting the next request from the live queue

**PHASE_IDLE**:
- Select the next request using the scheduler priority above
- Start a fresh connect/read/disconnect sample phase for that request
- Keep all BLE slots disconnected between refreshes

### Per-device states

| State | Meaning |
|-------|---------|
| `DS_IDLE` | Not connected |
| `DS_PAIRING` | `pairDevice()` in progress |
| `DS_SUBSCRIBING` | Discovering services and requesting the battery read |
| `DS_ACTIVE` | Connected briefly while the sample phase awaits completion |
| `DS_DISCONNECTED` | Unpaired / lost |

### Manager states

| State | Meaning |
|-------|---------|
| `MGR_OFF` | Stopped |
| `MGR_SCANNING` | BLE scan active |
| `MGR_RUNNING` | Connected or between scan windows |
| `MGR_IDLE` | All slots satisfied until next refresh |
| `MGR_ERROR` | Failure; retries with backoff |

---

## Timing and retry constants

| Constant | Value (ticks) | Purpose |
|----------|---------------|---------|
| `HRM_TIMEOUT` | 45 | Max time in HRM connect/read phase |
| `PM_TIMEOUT` | 45 | Max time for PM sample |
| `DI2_TIMEOUT` | 45 | Max time for Di2 sample |
| `PAIR_TIMEOUT` | 30 | Cancel PM/Di2 pairing; HRM logs once and waits until its sample deadline |
| `UNPAIR_WAIT` | 3 | Pause between serial sample attempts |
| `SCAN_WINDOW` | 10 | Max scan duration per window |
| `RETRY_AFTER_FAILURE` | 30 | First retry after a failed or unmatched sample |
| `IDENTITY_REPAIR_MISSES` | 2 | Consecutive unmatched scans before a name+UUID identity repair |
| `SCAN_PAUSE` | 20 | Initial pause between scan windows |
| `MAX_SCAN_BACKOFF` | 120 | Cap on scan pause backoff |
| `MAX_RETRIES` | 5 | Per-slot failures before giving up |
| `HRM_REFRESH_INTERVAL` | 1200 | ~20 min between HRM battery reads |
| `PM_REFRESH_INTERVAL` | 7200 | ~2 h between PM reads |
| `DI2_REFRESH_INTERVAL` | 7200 | ~2 h between Di2 reads |
| `DI2_SERIAL_READ_MAX` | 5 | Max serial characteristic read attempts |
| `DI2_REJECTED_SCAN_MAX` | 10 | Rejected Di2 scan results remembered |

### Scan backoff

All categories use the original 10-tick scan windows and exponential scan-pause
backoff, starting at 20 ticks and capped at 120. HRM/PM select a compatible winner
from each callback immediately; there is no additional two-window ID search or
winner-reacquisition scan. Pairing runs at the next compute tick using that fresh
result. A failed pairing resumes discovery and does not reuse the failed result.

### Error recovery

On `MGR_ERROR`, retry after `mErrorBackoff` ticks (starts at 30, doubles up to 120), then call `startScanning()` again.

---

## BLE pairing workflow

**Critical constraint:** `pairDevice()` must run from `compute()` via `processPendingPair()`, **not** from `onScanResults` (Garmin VM crash CIQQA-4261).

```mermaid
sequenceDiagram
  participant Scan as onScanResult
  participant Compute as computeTick
  participant BLE as BluetoothLowEnergy

  Scan->>Scan: Keep only the selected BLE identity
  Scan->>Compute: Set mPendingPairSlot/Result
  Compute->>BLE: pairDevice()
  BLE->>Compute: onConnectionChanged CONNECTED
  Compute->>BLE: discover services, requestRead
  BLE->>Compute: onCharacteristicRead battery %
  Compute->>BLE: unpairDevice
```

### Selected-device matching

Each scan batch is checked against the saved BLE identity for the active slot. Advertisements from other devices are ignored even if they have a matching name or service. The winner is handed to the next compute tick; only that fresh result can be passed to pairDevice(). A selected advertisement remains eligible if it omits the category UUID on a later scan.

There is no automatic ANT-ID ranking or BLE signal fallback. PM displays only its selected BLE battery. HRM uses its selected BLE battery while live activity heart rate is present. Shimano Di2 displays matching current ANT battery data until a selected BLE read succeeds; SRAM and Campagnolo shifting remain ANT-only. Other ANT sensors display only current connection readings. Di2 selection uses its saved BLE identity and does not compare the observed BLE serial with an ANT identifier.

### Successful-source naming

The battery percentage and its source name are stored together after a successful BLE read, then invalidated together on disconnect, disablement, selection replacement or failed refresh. Debug output shows `S:` for the saved BLE selection, `P:` for the advertisement actually attempted, and observed BLE serials separately; invalid readings are not shown as cached activity values.

---

BLE selection is independent of ANT sensor registration. The on-watch selector groups supported identities by advertised service, keeps the full BLE name for the user, and records one selected identity per category. Selection records retain the existing versioned format and legacy readers.

## User settings

Defined in `resources/settings/settings.xml`, defaults in `resources/settings/properties.xml`.

| Setting | Type | Default | Effect |
|---------|------|---------|--------|
| `showPmBattery` | bool | true | PM row + BLE PM slot |
| `showShiftingBattery` | bool | true | Shifting row + BLE Di2 slot |
| `showVaria` | bool | true | Rear light row |
| `showVariaMode` | bool | true | Append rear mode |
| `showFrontLight` | bool | true | Front light row |
| `showFrontLightMode` | bool | true | Append front mode |
| `showHrm` | bool | true | HR row + BLE HRM slot |
| `showCadence` | bool | true | Cadence row |
| `showSpeed` | bool | true | Speed row |
| `showDeviceBattery` | bool | true | Device battery row |
| `textZoom` | -2…2 | 0 | Font ladder offset |
| `debugMode` | bool | false | Raw diagnostic rows (properties default) |
| `*Position` | 1–8 | see properties | Row sort order per sensor |

The property file contains production defaults. The activity field uses the
normal battery rows by default. Enabling **Debug Mode (raw sensor data)** in
the app settings switches the field to diagnostic rows.

## Text overflow

Rows remain sorted by their configured positions and are rendered inside clipped
bands beneath a fixed “Sensors” label. The label and rows use the same adaptive
font. The rows fill the remaining display height, stay visible together, and
retain fixed vertical positions.
Short strings stay centered. Text that overflows horizontally moves left and
right, holding for two seconds at each endpoint at 12 pixels per second. A long
title uses the same one-line movement.

The field uses the `Dc` dimensions for the current layout and accounts for
obscured edges horizontally. It shrinks the preferred font until every row fits;
if needed, it then hides the title. On round displays, each row's text clip uses the
available width at that vertical position, so rows near the center are wider
than rows near the edge. Timing uses `System.getTimer()` and ordinary field
redraws; there is no high-frequency animation timer.

### BLE lifecycle gating

`BleBatteryManager` is created when any of `showShiftingBattery`, `showHrm`, or `showPmBattery` is true. Stopped when all three are false.

`LightNetwork` + `BikeRadar` are created when `showVaria` or `showFrontLight` is true.

---

## Debug mode

BLE rows show `S:` for the saved selection, `P:` for the latest BLE attempt, and a separate observed serial when available.

When enabled, rows show raw diagnostics instead of formatted labels:

- ANT device numbers, serials, voltages, status codes
- BLE manager scan info, battery-read results, service discovery
- Listener call counts and raw battery page data (shifting)

Use for troubleshooting sensor matching on the bike.

---

## Persistence (Application Storage)

| Key | Purpose |
|-----|---------|
| `bleDi2Serial` | Verified Di2 ANT/BLE serial |
| `bleDi2Name` | Di2 display name (cleared on rescan) |
| `bleHrmName` | HRM BLE name cache |
| `blePmName` | PM BLE name cache |
| `bleSensorsScanned` | Legacy scan flag |

### HRM connection reuse and late connections

Every active HRM sample checks for a newly available, uniquely named selected
connection before opening its own connection, provided no read or app-owned pair
is already underway. A reused connection is borrowed and is never disconnected
by sample cleanup. A pending app-owned HRM handle is polled with `isConnected()`;
polling and its subsequent connected callback must produce only one battery read.
At 30 pairing ticks the HRM logs a pending notice but retains its pairing state.
The original 45-tick sample deadline (including scanning) still cancels owned
work. PM/Di2 retain the 30-tick pairing timeout. Settings, selection replacement,
disablement and app shutdown cancel pending owned HRM connections immediately.
Callbacks for the last retired HRM handle cannot attach to a subsequent sample.
HRM sample expiry preserves a specific error, or reports `No connection` if it
was still pairing. The plain-pairing and selected-identity policies are unchanged.
