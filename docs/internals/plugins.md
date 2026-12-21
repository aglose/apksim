# Opt-in Plugin Architecture (`dev.apksim.plugin`, `Plugins`, `ExternalBinders`)

Issue #1051 adds a strictly opt-in plugin SPI for external SDKs and services (such as Credential Manager,
Firebase, Play Billing, GMS Location, Play Core, and GMS Wearable Data Layer) without adding dependencies,
startup time, or memory to ordinary launches or standby JVMs.

## Guardrails

1. **No extra core dependencies:** `work/lib/` and `work/runtime/lib/` never hold plugin jars or their
   private dependencies. Installed plugins live in `work/plugins/<id>/<id>.jar` (with optional private
   dependencies in `work/plugins/<id>/lib/*.jar`) or at an explicit jar path.
2. **Zero overhead when disabled:** No `ServiceLoader` or directory scanning runs on ordinary launches.
   Every core hook site guards on `Plugins.ACTIVE` (`static final boolean`, `false` unless `-Dapksim.plugins`
   is non-empty).
3. **Explicit activation:** `--plugin <id|/path/to/plugin.jar>` (repeatable) and
   `--plugin-opt <id>.<key>=<value>`, or explicit `plugins = id1, id2` in `defaults.conf`. Unknown plugin
   IDs or jars missing `META-INF/apksim-plugin.properties` fail fast with exit code 2 before JVM startup.
4. **Standby isolation:** Any `--plugin` launch forces a cold launch (`WARM_OK=""`), never attaches to an
   ordinary standby JVM, and never spawns one.
5. **Independent benchmarks:** `scripts/bench.py` and `scripts/startup-gate.py` accept `--plugins <id,...>`,
   with dedicated `scripts/plugin-startup-gate.json` and `scripts/plugin-footprint-gate.json` configs.

## SPI (`dev.apksim.plugin`)

- `ApksimPlugin`: `id()`, `order()`, `onInstall(PluginContext)`, `onAppCreated(PluginContext)`,
  `onCycle(wallNowMs, elapsedNowMs)`, `onReset()`, `onShutdown()`.
- `PluginContext`:
  - `addSystemService(name, supplier)` — lazy Binder lookup via `LazyBinderServices.onMiss`
  - `addBoundService([component,] matcher, handler)` — backed by `ExternalBinders` (shared with core
    platform services such as Wear Health Services and Wear Weather) and surfaced in
    `ShadowSimPackageManager.queryIntentServices` / `resolveService`
  - `addStartServiceHandler(handler)` — external `startService` routing in `BackgroundWork`
  - `addBroadcastInterceptor(interceptor)` — broadcast interception in `TestActivities.ShadowSimContextImpl`
  - `addContentProvider(authority, provider)` — registers external providers in `ShadowContentResolver`
  - `addActivityResultHandler(handler)` — external `startActivityForResult` flows in `ActivityResults`
  - `addPackage(info, activities, services)` — synthetic package/component visibility
  - `addCommand(name, handler)` — control channel commands dispatched from `Host.runCommand`
  - `addLocationObserver(observer)` — receives simulated fixes from `LocationSim`
  - `deviceRole()`, `scenePeerSocket()`, `application()`, `stateDir()`, `options()`, `currentTimeMillis()`

## Descriptor (`META-INF/apksim-plugin.properties`)

```properties
id=my-plugin
class=com.example.MyPlugin
# Optional escape hatches:
frameworkShadows=false
shadows=android.foo.Bar=com.example.ShadowBar:0
appPackages=com.example.sharedlib
```

When `frameworkShadows=true`, the launcher opts that launch out of `android-all-flat.jar` and
`-Dapksim.singleShadowMap=true` so `SimRunner.addLazyShadows` can register the plugin's shadows.
When `appPackages=...` is set, `AppClasses.open` serves matching `.class` bytes from the plugin's
`URLClassLoader` to APK DEX code.

## Verification

```bash
scripts/plugin-check.sh
```
