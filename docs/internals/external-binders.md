# External Bound Services (`dev.apksim.ExternalBinders`)

`ExternalBinders` is a small, zero-overhead seam for registering external bound services and
synthetic package/service visibility on `PackageManager`:

- **Lazy binding (`ExternalBinders.register`):** records a `ComponentName`, an `Intent` matcher,
  and a `Function<Intent, IBinder>` factory. The factory is invoked only when `Context.bindService`
  matches — never at registration or during `PackageManager.resolveService` / `queryIntentServices`.
  Returning `null` from the factory causes `bindService` to return `false` cleanly without invoking
  `onServiceConnected(null, null)`.
- **Synthetic package merging (`ExternalBinders.registerPackage`):** installs or merges synthetic
  `PackageInfo` (preserving signing certificates in both `signatures` and `signingInfo` and the
  higher `longVersionCode`) plus activities and services on `ShadowPackageManager`, so independent
  subsystems targeting the same external package (for example `com.google.android.gms` or
  `com.android.vending`) do not clobber each other.
- **Fast path & lazy allocation:** `ExternalBinders.hasEntries()` is a single volatile boolean
  (`false` on ordinary launches and standby JVMs), and all internal registry collections remain
  `null` until the first registration, so `TestActivities` and `ShadowSimPackageManager` allocate
  nothing and do no extra work unless an external binder is registered.
- **Per-binding delivery:** `activeBindings` reuses a connection's token across concurrent
  multi-service binds (binding A then B on one `ServiceConnection` without unbinding delivers both),
  while `unbindService` removes the token so a later rebind gets a fresh token and stale queued
  callbacks never fire.
- **Reset & instrumentation teardown:** `SimRunner.SimTestEnvironment.resetState()` calls
  `ExternalBinders.clear()` (only if `ExternalBinders` was loaded), clearing registrations,
  synthetic package tracking, and active bindings between tests in the same JVM.
