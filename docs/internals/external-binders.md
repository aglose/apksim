# External Bound Services (`dev.apksim.ExternalBinders`)

`ExternalBinders` is a small, zero-overhead seam for registering external bound services and
synthetic package/service visibility on `PackageManager`:

- **Lazy binding (`ExternalBinders.register`):** records a `ComponentName`, an `Intent` matcher,
  and a `Function<Intent, IBinder>` factory. The factory is invoked only when `Context.bindService`
  matches — never at registration or during `PackageManager.resolveService` / `queryIntentServices`.
  Returning `null` from the factory causes `bindService` to return `false` cleanly without invoking
  `onServiceConnected(null, null)`.
- **Synthetic package merging (`ExternalBinders.registerPackage`):** installs or merges synthetic
  `PackageInfo` (preserving signing certificates and the higher `longVersionCode`) plus activities
  and services on `ShadowPackageManager`, so independent subsystems targeting the same external
  package (for example `com.google.android.gms` or `com.android.vending`) do not clobber each other.
- **Fast path:** `ExternalBinders.hasEntries()` is a single volatile boolean (`false` on ordinary
  launches and standby JVMs), so `TestActivities` and `ShadowSimPackageManager` allocate nothing
  and do no extra work unless an external binder is registered.
- **Reset:** `ExternalBinders.resetConnections()` drops active bindings between test runs while
  keeping registered factories; `ExternalBinders.clear()` clears everything for isolated unit tests.
