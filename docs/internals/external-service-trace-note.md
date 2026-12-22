# Tracing two independent GMS clients (#1026 / #1054)

Design note backed by live traces in `apksim` for two independent unmodified public clients, both running on top of [`ExternalBinders`](external-binders.md) without a general plugin loader or vendor dependencies.

## Clients traced

1. **Client A — GMS Wearable (`com.google.android.gms:play-services-wearable:18.2.0`)**
   - Fixture: `testapks/wearable-fixture` (`NodeClient.getConnectedNodes()`, `MessageClient.sendMessage()`, live `MessageClient.OnMessageReceivedListener`)
   - Verification script: `scripts/wearable-pilot-check.sh`
   - Opt-in flag: `--experimental-gms-wearable` (cold-only, `WearablePilot.java`)
2. **Client B — GMS Fused Location (`com.google.android.gms:play-services-location:21.3.0`)**
   - Fixture: `testapks/fusedloc-fixture` (`FusedLocationProviderClient.getLastLocation()`, branch `fused-location-pilot`, issue `#1011`)
   - Verification script: `scripts/fused-location-pilot-check.sh`
   - Opt-in flag: `--experimental-gms-location` (cold-only, `FusedLocationPilot.java`)

## Entry points, first missing operations, and baselines (adapter OFF)

Both clients perform an **in-APK** availability check (`GoogleApiAvailability` / `GoogleSignatureVerifier`) before ever attempting a `Context.bindService`:

| Stage | Where it runs | Client A (`play-services-wearable:18.2.0`) | Client B (`play-services-location:21.3.0`) |
|---|---|---|---|
| 1. Availability check | Inside APK (`PackageManager.getPackageInfo` for `com.google.android.gms` & `com.android.vending` + X.509 signature check) | Fails first when GMS package or valid Google X.509 cert is missing → `avail=9` (`SERVICE_INVALID`) | Identical → `avail=9` (`SERVICE_INVALID`) |
| 2. Baseline (adapter OFF) | Inside APK (`GoogleApiManager`) | `ApiException(17): 17: API: Wearable.API is not available on this device. Connection failed with: ConnectionResult{statusCode=SERVICE_INVALID}` | `ApiException(17): 17: API: LocationServices.API is not available on this device. Connection failed with: ConnectionResult{statusCode=SERVICE_INVALID}` |
| 3. Service discovery & bind | `PackageManager.resolveService` + `Context.bindService` | Action `com.google.android.gms.wearable.BIND` (`WearableService`) | Action `com.google.android.location.internal.GoogleLocationManagerService.START` (`GoogleLocationManagerService`) |
| 4. Broker handshake | Binder `onTransact` | `IGmsServiceBroker.getService` (tx 46) → `IGmsCallbacks.onPostInitComplete(0, binder, null)` | Identical (tx 46 → `onPostInitComplete(0, binder, null)`) |
| 5. Service-specific IPC | Binder `onTransact` | `IWearableService` (tx 12/14/15/16/17) + `IWearableCallbacks` + oneway `IWearableListener` (tx 2) | `IGoogleLocationManagerService` (`getLastLocation` tx 7/80/82) + `ILocationStatusCallback` |

## Comparison: inputs, callbacks, failures, and reset

| Dimension | Client A (Wearable) | Client B (Fused Location) |
|---|---|---|
| **Inputs** | Paired peer over Unix domain socket (`listen:` / `connect:`) or unpaired; `targetNode`, `path`, `byte[]` payload | Existing `location LAT LNG` / `location none` control commands via `LocationSim` observer |
| **Success callback** | Async Binder callback (`IWearableCallbacks` tx 7/9/10/11) + unsolicited oneway push to registered `IWearableListener` (tx 2) | Async Binder callback (`ILocationStatusCallback`) returning `Status.RESULT_SUCCESS` + nullable `Location` |
| **Failure path** | Unpaired `sendMessage` returns `WearableStatusCodes.TARGET_NODE_NOT_CONNECTED` (4000) → client surfaces `ApiException(4000)` | Revoked `ACCESS_FINE_LOCATION` & `ACCESS_COARSE_LOCATION` → client surfaces `SecurityException` |
| **Reset / isolation** | Per-process in-memory peer/listener state; Unix socket cleaned up on shutdown; fresh launch sees `count=0 []` and `INBOX empty` | Per-process `lastLocation = null` on launch; fresh launch sees `null` with no leaked fix |

## Smallest common boundary

Both unmodified clients need **only** what [`ExternalBinders`](external-binders.md) already provides:
1. Synthetic `PackageInfo` registration with multi-caller merging (signatures + highest `versionCode`) for `com.google.android.gms` and `com.android.vending`.
2. `PackageManager.resolveService` / `queryIntentServices` visibility for registered service `ComponentName` / `IntentFilter`s.
3. Lazy `Context.bindService` / `unbindService` interception (invoking the Binder factory only on bind, honoring null-binder refusal).
4. Per-launch / opt-in cold gating so ordinary launches and standbys load **0** pilot classes (`-Xlog:class+load` verified for both pilots).

Neither client required per-frame callbacks, framework shadow overrides, or exposing any apksim/plugin classes to APK classloaders.

## Measured overhead (Linux Ubuntu 24.04, JDK 24, headless cold launches, 4x interleaved)

| Fixture | Disabled median `first-frame` | Enabled median `first-frame` | Disabled median idle RSS | Enabled median idle RSS | Pilot classes loaded when disabled |
|---|---|---|---|---|---|
| `wearable-fixture` (`play-services-wearable:18.2.0`) | 2570 ms | 2468 ms | 220.0 MiB | 219.9 MiB | 0 |
| `fusedloc-fixture` (`play-services-location:21.3.0`) | 2708 ms | 2659 ms | 221.3 MiB | 200.8 MiB | 0 |

## Proposed tests & limits

- **Packaging outside the default runtime JAR:** `WearablePilot` lives under
  `experimental/gms-wearable/` and builds into `work/experimental/gms-wearable.jar` (never inside
  `work/apksim.jar`, and not staged in Docker/release packages), appended to `-cp` only when
  `--experimental-gms-wearable` is passed. (Sibling PR #1065 uses the same layout for
  `--experimental-gms-location` on the `fused-location-pilot` branch.)
- **Client A test (`scripts/wearable-pilot-check.sh`):** out-of-JAR verification; disabled baseline
  + 0-classload check; unpaired empty nodes + `ApiException(4000)`; 3-node targeted routing
  (`phone-1` with `watch-1` and `watch-2`, space-containing `/sync today` round-trip + follow-up
  `/ping` over the same connection, broker disconnect clearing stale peers, and socket cleanup +
  rebind on normal `quit`); two simultaneous paired instances on distinct sockets plus
  existing-socket refusal; fresh-launch isolation; a client called from `Application.onCreate`;
  `WearableInstrumentTest` under `--instrument`; and data between a phone and a watch (`PairedTest`).
- **Client B test (sibling PR #1065, `scripts/fused-location-pilot-check.sh`):** out-of-JAR
  verification; disabled baseline + 0-classload check; fine, coarse-only, date-line, revoked,
  cleared, and fresh-launch cases; plus an `--instrument` journey.
- **Limits:** `WearablePilot` answers `NodeClient`, `MessageClient`, `DataClient` and `CapabilityClient` with live
  listeners ([wearable.md](wearable.md); no `ChannelClient` or `WearableListenerService` cold wake). It installs before the app's content providers and `Application.onCreate`
  (`TestActivities.callApplicationOnCreate`, as the location pilot does), in running instances and
  under `--instrument`, where a run's tests share one service, as on a device. Normal exits (`quit`, window close, relaunch) unlink the owned Unix socket via
  `Standby.onHalt`, but `SIGKILL` can still leave a stale socket file on disk. Both pilots are
  cold-only so standbys stay untouched.
