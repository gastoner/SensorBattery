# Battery update regression verification

This record covers the repair for light-network reconciliation, ANT link identity matching, and independent update stages.

## Build results

| Target | Result | Artifact |
|---|---|---|
| Forerunner 965 | Build succeeded with the Garmin Connect IQ SDK workflow | `bin/SensorBattery-FR965-restore-battery-updates.prg` |
| Edge 530 | Build succeeded with the Garmin Connect IQ SDK workflow | `bin/SensorBattery-Edge530-restore-battery-updates.prg` |
| Edge 530 unit-test bundle | Build succeeded; this confirms test sources compile | `bin/test_edge530_SensorBattery.prg` |

`git diff --check` passed. The Test Explorer did not produce a fresh runtime result during this run, so no test assertions are reported as passed. The six-device runtime matrix (FR965, Fēnix 7, Fēnix 8, Edge 530, Edge 1040 and Edge 1050) remains to be run.

## Runtime checks still required

- Simulator startup was verified for Edge 530 and FR965. Both displayed the data field without an immediate exception. No BLE or ANT fixture was active, so battery sampling, light modes and custom linked names were not exercised.
- The Edge 530 simulator showed `117.7/124.4 KiB` at startup (about 6.7 KiB remaining), below the 16 KiB target. FR965 showed `92.2/252.4 KiB`. The Edge 530 memory gate is therefore not met, and memory during settings navigation has not been measured.
- Settings return, battery updates after an earlier polling-stage failure, and rear-light mode/battery transitions still need simulator fixtures.
- Hardware: verify `getBikeLights()` behavior for real front/rear lights, live ANT registration IDs versus channel device numbers, selected BLE reads, and ANT/BLE coexistence.

Successful compilation does not establish these simulator or hardware behaviors.
