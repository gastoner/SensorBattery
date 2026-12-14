## October 22: successful Di2 read discarded by activity gate

The user confirmed `READ OK · activity session unavailable` while Garmin itself
shows the Di2 connected. This proves that the app's battery callback accepted a
valid percentage but the activity-session gate rejected publication. It does
not establish whether the installed binary lacked the ANT-label fix, the app
missed a state callback, or Garmin did not expose the connection/manufacturer.

Source changes:
- Poll `Shifting.getDeviceState()` before ANT/BLE scheduling and before offering
  the connected shifter in the ANT-link menu. Reconcile it through the same
  listener state handling as callbacks without requesting a redraw from polling.
- Preserve clearing on searching/closed/dead states. Never infer current
  connection from a saved registration or serial.
- Replace generic discarded-read text with the specific eligibility reason, or
  `Activity connection changed` for an invalidated session that is eligible again.
- Add tests for same-identity serial metadata reload retaining a Di2 battery,
  discarded-read diagnostics, and listener reconciliation of state snapshots.

Validation: the first two added tests compiled on Edge 530 before the diagnostic
change. Simulator execution and the subsequent release build were declined;
these final changes have not been compiled or run. `git diff --check` passes.
The provided PRGs remain older builds. Do not treat the callback-recovery
hypothesis as a confirmed hardware repair. A snapshot still reporting searching,
or missing Shimano manufacturer evidence, needs hardware investigation.

The SDK documents `Device.getDeviceState()` since API 2.2.0. Its
`Shifting.getShiftingStatus()` explicitly does not provide Shimano shifting
status, so gear status is not used as connection evidence.

---

## October 22: ANT links are labels only (latest revision)

User clarification supersedes earlier matching-link eligibility requirements.
Automatic selected BLE reads now depend on the activity category: connected PM,
confirmed live Shimano shifting, or live HR. Missing, mismatched or unreadable
ANT label associations no longer block sampling. Link edits/load failures no
longer clear readings or reset the reconnect cooldown. BLE identity matching,
security restrictions and activity-session invalidation remain intact. Current
ANT shifting battery fallback no longer requires a label association either.

The Di2 ANT menu now tolerates missing optional registration metadata and tries
the connected shifter candidate even when registration enumeration fails.
Duplicated `PAIR · PAIR` is reduced to `PAIR`.

Verification for this revision:
- New label-only tests reproduced five assertion exceptions before the gate fix
  (runner: 50 passed, 0 failed, 5 errors).
- Both FR965 and Edge 530 unit-test builds succeeded after the production fix.
- Edge 530 then reported 54 passed, 0 failed, 1 error. The remaining assertion
  expected a label-link change to reset the reconnect cooldown; that obsolete
  expectation was updated to preserve the cooldown.
- Final rebuild approval was declined. The last test edit is not rerun; FR965
  runtime and release builds for this label-only revision are not verified.
- The earlier 54/54 results and PRGs under `bin/di2-link-fix/` predate the
  label-only clarification. Do not deliver them as containing this revision.
- `git diff --check` passed. Compiler type warnings remain; this was not a
  warning-cleanup change. Other products were not rerun for this focused fix.
- Visual verification and the 30-cycle memory gate remain open. Hardware must
  verify actual Di2 connection/battery callbacks and registration visibility.
  The reported physical `Connection failed` has not been reproduced or proven
  repaired by removing the ANT-link gate.

---

# BLE queue and ANT-link verification

## Di2 manufacturer-report regression — 2026-10-22

A new regression test reproduced loss of automatic Di2 eligibility when a
later poll omitted manufacturer information for the same connected ANT identity.
The manager now retains confirmed live manufacturer evidence until the ANT
identity changes or disconnects; a positive new manufacturer report still
replaces it. Previously unknown connections remain ineligible.

After the fix, Edge 530 and FR965 each report 53 passed, 0 failed, 0 errors,
and both release builds succeed. The four other products below were not rerun
for this focused fix. Whether this caused the reported hardware symptom
(`READ OK` plus serial but no percentage) remains unconfirmed: the same display
gate also rejects missing/mismatched ANT links and disconnected activity sessions.

## Automated matrix

The Garmin Test Explorer suite reports 52 passing tests and zero assertion
failures or test errors on each configured product:

| Product | Tests | Result |
|---------|------:|--------|
| FR965 | 52 | Pass |
| Fēnix 7 | 52 | Pass |
| Fēnix 8 47 mm | 52 | Pass |
| Edge 530 | 52 | Pass |
| Edge 1040 | 52 | Pass |
| Edge 1050 | 52 | Pass |

The Edge 530 suite was run again after the final debug-row formatting change:
52 passed, 0 failed, 0 errors. The `monkeydo` runner returned exit code 1
after printing the complete `PASSED (passed=52, failed=0, errors=0)` summary;
the verification wrapper accepts the reported test result. The runner shutdown
status remains unexplained.

The tests cover queue priority and ordering, duplicate request promotion,
delayed Shimano identification, ANT-link matching and persistence across
simulated manager instances, failed-save rollback, activity-session invalidation,
late callbacks, manual refresh, debug label formatting, colors, font zoom,
selector paging and row geometry. Stored ANT metadata is simulated in tests;
this does not verify Garmin's on-device storage or BLE identity serialization.

## Builds and memory

Explicit release builds succeeded for FR965 and Edge 530:

- `bin/memory-work/optimized-release-fr965.prg` — 97 KB
- `bin/memory-work/optimized-release-edge530.prg` — 115 KB

An Edge 530 simulator screenshot showed 104.2/124.4 KiB in use in the data
field (20.2 KiB free), above the 16 KiB checkpoint. That snapshot predates the
final debug-row text consolidation; the change keeps the same number of rows.
Repeated settings navigation, a full discovery scan and the 30-cycle Edge 530
memory test have not been completed, so the memory acceptance gate remains
open.

One attempt to push a release to the simulator reported `Symbol Not Found` and
the simulator then stopped accepting CLI connections. A later simulator view
showed the data field rendering again, but the release push could not be
confirmed after that recovery. A clean release-runtime launch and visual check
of the final inline `L:` label are still needed.

## Hardware-only checks

Real sensor selection, saved ANT-link persistence across watch restart, BLE
bond reuse, Shimano/other-shifter manufacturer evidence, battery callbacks,
and ANT+/BLE coexistence remain hardware checks. No hardware result is inferred
from compilation or simulator fixtures.

## Di2 gated by BLE selection only — 2026-10-25

Hardware debug on Edge 1050 with a natively paired Di2: `ANT: Search NoIds rx0`,
shifting `DeviceState` `CLOSED` with device number 0, no state callback, and no
manufacturer info. The data field's `AntPlus.Shifting` channel never receives
the Di2, so every BLE read was discarded as `READ OK · ANT disconnected` and the
ANT link list had no shifting candidate.

- Di2 BLE sampling is gated by the BLE selection alone; ANT shifting only blocks
  it when the live manufacturer is known SRAM/Campagnolo. ANT state changes no
  longer invalidate or requeue a Di2 reading.
- Shifting `getDeviceState()` polls may only upgrade to connected; disconnects
  come from the state callback (the per-tick poll was overriding live data).
- The Di2 category has no ANT link entry; a stale `antBleLinkDi2` is deleted at
  startup. The Di2 is matched by its saved `ScanResult` (`isSameDevice`) and
  labelled `DI2:<serial>` from Device Info `0x2A25`.
