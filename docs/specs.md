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

1. **`compute`** — call `computeAntBatteries`, `computeBleBatteries`, then `computeLightAndDeviceBatteries` sequentially. Each stage returns before the next begins so ANT+ polling locals do not remain on the stack during the nested BLE identity feed. Sensor polling order, BLE timing and battery merging are unchanged.
2. **`onUpdateInner`** — build sortable row buffers, pick fonts, draw title + rows.

Row buffers (`mRowSortKeys`, `mRowTexts`, `mRowColors`) are reused every frame to avoid allocations.

---

## Display rows

### Row ordering

Each sensor type has a user-configurable position (1–8). Rows are sorted by `position * 10 + subIndex` so multiple lines from one sensor stay grouped (e.g. debug shift rows).

### Battery status → display

| AntPlus status | Shown text | Color |
|----------------|------------|-------|
| `BATT_STATUS_NEW` | 100% | Dark green |
| `BATT_STATUS_GOOD` | 75% | Dark green |
| `BATT_STATUS_OK` | 50% | Dark green |
| `BATT_STATUS_LOW` | 25% | Orange |
| `BATT_STATUS_CRITICAL` | 10% | Red |
| `BATT_STATUS_INVALID` | `--` | Light gray |

ANT statuses convert to their estimated percentages first. All normal ANT and BLE battery rows use the same color bands: 50–100% dark green, 25–49% orange, and 0–24% red; unknown values are light gray. Di2 uses its exact BLE percentage for color when ANT shifting data is unavailable. Debug rows keep their diagnostic colors.

The percentage conversion for ANT status values is integer-valued (`NEW` 100,
`GOOD` 75, `OK` 50, `LOW` 25, `CRITICAL` 10, invalid -1). BLE percentages
remain exact integers for color selection; native fractional battery values and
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

1. ANT+ per-component parts from `Shifting.getBatteryStatus()`
2. Raw ANT battery page 0x52 parsed in `MyShiftingListener` (up to 4 batteries)
3. Single listener `onBatteryStatusUpdate`
4. BLE Di2 percent from `BleBatteryManager` (when ANT parts empty)

When ANT shifting data is present and Di2 BLE name is known, `setDi2NotNeeded()` skips BLE Di2 sampling.

### MyShiftingListener internals

- Listens for `COMMON_BATTERY_PAGE` (0x52) raw ANT messages
- Tracks up to `MAX_BATTERIES` (4) raw voltage/status entries
- Exposes device number, serial number, connection state for BLE identity feed

---

## BLE manager overview

`BleBatteryManager` handles **one BLE device at a time** in a round-robin across three slots:

| Slot | Index | Device | Enabled when |
|------|-------|--------|--------------|
| Di2 | 0 | Shimano electronic shifting | `showShiftingBattery` |
| HRM | 1 | Heart rate strap | `showHrm` |
| PM | 2 | Power meter | `showPmBattery` |

Only one slot is actively pairing/connected during a sample cycle. Every slot disconnects after its battery read or timeout, so no BLE device intentionally remains connected while the manager is idle.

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

### Refresh intervals (ticks)

| Slot | Interval | Approx. time at 1 Hz |
|------|----------|----------------------|
| HRM | 1200 | ~20 min |
| PM | 7200 | ~2 h |
| Di2 | 7200 | ~2 h |

Enabled HRM/PM slots use service-compatible discovery without requiring live
activity data or an ANT connection flag. Signal-fallback readings use the normal
refresh interval. After five failed samples, a slot waits its normal refresh
interval before starting another retry cycle.

---

## BLE phase state machine

### Native sensor selection and bonding

On devices with native Connect IQ sensor selection, `SensorBatteryApp.getSensorDelegate()` provides the Garmin sensor-picker integration. The picker scans for HRM (`0x180D`), Cycling Power (`0x1818`) and Shimano Di2 advertisements, reports each sensor once with a Sensor Battery label, and keeps scanning for 10 seconds after the first result so all active categories can be offered together. If a HRM or Assioma/Favero advertisement omits its standard service UUID, the picker can also classify the explicit advertised name. During sampling, an exact match to the selected BLE identity is accepted even if the fresh advertisement omits that service UUID. Advertisement callbacks check the time budget; a scan with no callbacks must be stopped by Garmin. Data fields cannot use Toybox.Timer, and the headless picker has no compute heartbeat. Selecting a result stores its category, BLE scan identity, raw advertised name and security state in Application Storage. The pairing and removal callbacks derive the category from documented SensorInfo fields and the raw name from its ScanResult, without requiring custom keys in SensorInfo.data. The native pairing callback does not connect; the normal battery sample establishes the BLE connection later. On these devices, no selection means no BLE connection attempt. Available ANT+ battery readings remain visible, including power-meter readings; the display says “Select BLE sensor” only when no usable reading is available.

During a selected sensor's 45-tick sample window, the manager only accepts a fresh advertisement matching the stored selection. A newly selected sensor gets one secure pairing/bonding attempt when supported; existing selections reuse a saved bond or remembered open connection without prompting for enrollment again. Bonding failure does not prevent an ordinary Battery Service read when security permits. If the selected sensor does not respond, the manager disconnects, keeps the last successful battery value and its source, and retries the same selection on the next normal refresh. It does not run discovery fallback on native-picker devices. Turning on **Rescan and Forget BLE Sensors** clears all Sensor Battery selection/security records and attempts to unpair bonded BLE devices available through `getPairedDevices()`, then refreshes discovery. Garmin documents removal from the paired-device store but does not promise that the operation erases system security keys. Forgetting one native Sensor Battery entry clears only its matching app selection.

Older devices retain the existing scan, matching and fallback path. Picker and bonding capabilities are checked independently. Bond-key retention across `unpairDevice()` and behavior across device restart require hardware validation because the API documentation does not specify those details.

When multiple slots need a sample, the manager prioritizes HRM, then PM, then Di2:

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
  HRM_WAIT --> PM: PM needs sample
  HRM_WAIT --> DI2: only Di2 needs sample
  HRM_WAIT --> HRM: HRM retry needed
  HRM_WAIT --> IDLE: done
  PM --> PM_WAIT
  PM_WAIT --> DI2: Di2 needs sample
  PM_WAIT --> HRM: HRM retry needed
  PM_WAIT --> PM: PM retry needed
  PM_WAIT --> IDLE: done
  DI2 --> DI2_WAIT
  DI2_WAIT --> HRM: HRM needs sample
  DI2_WAIT --> PM: PM needs sample
  DI2_WAIT --> DI2: Di2 retry needed
  DI2_WAIT --> IDLE: done
  IDLE --> HRM: HRM refresh due
  IDLE --> PM: PM refresh due
  IDLE --> DI2: Di2 refresh due
```

### Per-phase behavior

**PHASE_HRM / PHASE_PM / PHASE_DI2**:
- Pair/connect via scan or reclaim a compatible paired device
- Discover the Battery service and issue one Battery Level characteristic read
- Disconnect after a successful read or the slot timeout (45 ticks for each category)
- On timeout without a read, increment `retryCount`
- Cache successful battery values for display while disconnected

**PHASE_HRM_WAIT / PM_WAIT / DI2_WAIT**:
- Wait `UNPAIR_WAIT` (3 ticks) after disconnect before next slot

**PHASE_IDLE**:
- Check `needsRefresh()` for each slot
- Start a fresh connect/read/disconnect sample phase when an interval elapses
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
| `PAIR_TIMEOUT` | 30 | Abandon pairing attempt |
| `UNPAIR_WAIT` | 3 | Pause between round-robin slots |
| `SCAN_WINDOW` | 10 | Max scan duration per window |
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

  Scan->>Scan: Rank candidates by match tier + RSSI
  Scan->>Compute: Set mPendingPairSlot/Result
  Compute->>BLE: pairDevice()
  BLE->>Compute: onConnectionChanged CONNECTED
  Compute->>BLE: discover services, requestRead
  BLE->>Compute: onCharacteristicRead battery %
  Compute->>BLE: unpairDevice
```

### Scan candidate ranking

HRM and PM apply the same selection rules within each received scan batch:

1. Filter advertisements by Heart Rate or Cycling Power service UUID.
2. Compare each compatible BLE name against every ANT candidate ID in its category.
3. Prefer a match to the active ANT ID, then any registered ANT ID; break ties by RSSI.
4. If none matches, select the strongest compatible signal, including unnamed advertisements.

Garmin user-defined names remain display-only. A fresh compatible batch replaces
the pending native result before `compute()` calls `pairDevice()`. Native results
are discarded when scanning stops/restarts or the sample phase ends. Null pairing
returns and exceptions such as `Candidate disappeared` return the slot to discovery.
Only a non-null device enters pairing state; a disconnect releases that slot.

### Signal fallback rules

On legacy devices without the native picker, HRM/PM use the old
service-compatible strongest-signal fallback when no name contains a candidate
ANT ID. Neither activity heart-rate data nor an ANT power connection flag is
required. Legacy Di2 discovery retains Shimano filtering and serial verification.
Explicitly selected Di2 uses the selected BLE identity directly; its BLE serial
does not need to equal an ANT device number or component serial.

### HRM live targeting

When activity reports `currentHeartRate`, `setHrDataLive(true)` and
`pushLiveHrmAntTarget()` feed the single enabled HRM's ANT serial into candidate
IDs to disambiguate multiple straps. This prioritizes identity matches; it does not gate discovery or fallback.

### Successful-source naming

The battery percentage and its source name are cached together only after a successful
BLE read. When an ANT-ID match exists, the name is the Garmin name associated with that
matched ANT ID; otherwise the name is the actual BLE-advertised source. Failed scans,
pairing attempts, and reads do not relabel a cached battery. Debug output keeps ANT
IDs and observed BLE serials separate; `P:` always refers to the BLE advertisement
that was actually attempted.

---

## Identity feed (ANT → BLE)

The view pushes Garmin sensor registry data into `BleBatteryManager` so BLE scans match the correct physical device.

### Feed modes

| Mode | Trigger | Action |
|------|---------|--------|
| Full feed | `mNeedFullIdentityFeed`, connection change, `rescanSensors` intent | `feedAntIdsToBleMgr()` — all registered sensors |
| Periodic full | `needsIdentityRefresh()` and every `FEED_IDENTITY_INTERVAL` (15) compute ticks | Same as full |
| Cheap live | Every compute tick | `pushLiveAntIdsCheap()` — Di2/PM device numbers and serials without clearing candidates |

### Candidate storage per slot

| Limit | Value |
|-------|-------|
| `MAX_CAND_IDS` | 12 ANT IDs per slot (full + 16-bit forms) |
| `MAX_GARM_NAMES` | 3 Garmin display names per slot |

### Digit-run ID matching

BLE names like `HRM-Dual:014117` are matched against ANT IDs (e.g. `1014117`) by:
- Exact string match
- Suffix match (min 4 digits)
- Modulo match for leading-zero runs
- 16-bit truncated ID forms

### Di2 identity

1. Scan for Shimano manufacturer data (1098) or ADV UUID `0x18FF`
2. Pair deferred to `compute()`
3. Read Device Info serial (`0x2A25`); compare to ANT serial candidates
4. Up to `DI2_SERIAL_READ_MAX` (5) read attempts
5. On match: persist serial to `Storage` key `bleDi2Serial`
6. Rejected probes stored in `mDi2RejectedScans` (max 10)

Legacy Di2 discovery uses fresh scan results and verifies the device by ANT identity or Device Info serial. A picker-selected Di2 is accepted by matching the saved BLE scan identity, regardless of serial formatting. Legacy stored MAC addresses are ignored and removed during identity cleanup.

---

## User settings

Defined in `resources/settings/settings.xml`, defaults in `resources/settings/properties.xml`.

| Setting | Type | Default | Effect |
|---------|------|---------|--------|
| `showPmBattery` | bool | true | PM row + BLE PM slot |
| `showShiftingBattery` | bool | true | Shift row + BLE Di2 slot |
| `showVaria` | bool | true | Rear light row |
| `showVariaMode` | bool | true | Append rear mode |
| `showFrontLight` | bool | true | Front light row |
| `showFrontLightMode` | bool | true | Append front mode |
| `showHrm` | bool | true | HR row + BLE HRM slot |
| `showCadence` | bool | true | Cadence row |
| `showSpeed` | bool | true | Speed row |
| `showDeviceBattery` | bool | true | Device battery row |
| `textZoom` | -2…2 | 0 | Font ladder offset |
| `rescanSensors` | bool | false | Clear app BLE selections, attempt to unpair bonded devices visible to the app, then refresh discovery and re-feed identities |
| `debugMode` | bool | false | Raw diagnostic rows (properties default) |
| `*Position` | 1–8 | see properties | Row sort order per sensor |

The property file contains production defaults. `SensorBatteryView.loadSettings()`
currently keeps the intentional test overrides `debugMode = true`,
`rescan = true`, and `textZoom` default `-2` with a lower clamp of `-2`;
`showPmBattery` uses property default `false`. These source values are kept
separate from the property defaults while the user tests the app.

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

BLE rows include `A:` Garmin names and `P:` the pairing name.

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
