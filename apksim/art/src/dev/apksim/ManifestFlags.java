package dev.apksim;

import java.util.Map;

/**
 * The flags the system makes of a manifest's attributes: ParsingPackageUtils, ParsedActivityUtils, ParsedServiceUtils,
 * ParsedProviderUtils and PackageInfoUtils of android-17.0.0_r1. Each table has the bit of what is off unless the manifest says it.
 */
final class ManifestFlags {
  private ManifestFlags() {}

  private static final Map<String, Integer> APPLICATION = Map.ofEntries(Map.entry("debuggable", 1), Map.entry("persistent", 3),
      Map.entry("allowTaskReparenting", 5), Map.entry("testOnly", 8), Map.entry("vmSafeMode", 14), Map.entry("largeHeap", 20),
      Map.entry("supportsRtl", 22), Map.entry("isGame", 25), Map.entry("multiArch", 31));
  private static final Map<String, Integer> SCREENS = Map.of("smallScreens", 9, "normalScreens", 10, "largeScreens", 11, "resizeable", 12,
      "anyDensity", 13, "xlargeScreens", 19);
  private static final Map<String, Integer> COMPONENT = Map.ofEntries(Map.entry("multiprocess", 0), Map.entry("finishOnTaskLaunch", 1),
      Map.entry("clearTaskOnLaunch", 2), Map.entry("alwaysRetainTaskState", 3), Map.entry("stateNotNeeded", 4), Map.entry("excludeFromRecents", 5),
      Map.entry("noHistory", 7), Map.entry("finishOnCloseSystemDialogs", 8), Map.entry("showForAllUsers", 10), Map.entry("showOnLockScreen", 10),
      Map.entry("immersive", 11), Map.entry("visibleToInstantApps", 20), Map.entry("systemUserOnly", 29));
  private static final Map<String, Integer> ACTIVITY = Map.of("relinquishTaskIdentity", 12, "autoRemoveFromRecents", 13, "resumeWhilePausing", 14,
      "supportsPictureInPicture", 22, "showWhenLocked", 23, "turnScreenOn", 24, "preferMinimalPostProcessing", 25,
      "allowUntrustedActivityEmbedding", 28, "allowEmbedded", 31);
  private static final Map<String, Integer> SERVICE = Map.of("stopWithTask", 0, "isolatedProcess", 1, "externalService", 2, "useAppZygote", 3,
      "allowSharedIsolatedProcess", 4, "nativeService", 5, "visibleToInstantApps", 20, "systemUserOnly", 29, "singleUser", 30);
  private static final Map<String, Integer> PROVIDER = Map.of("visibleToInstantApps", 20, "systemUserOnly", 29, "singleUser", 30);
  private static final int VISIBLE = 1 << 20, IMPLICITLY = 1 << 21;

  private static int all(ArtManifest.Info info, Map<String, Integer> bits) {
    int flags = 0;
    for (var each : bits.entrySet()) if (info.flag(each.getKey(), false)) flags |= 1 << each.getValue();
    return flags;
  }

  private static int one(ArtManifest.Info info, String name, boolean otherwise, int bit) { return info.flag(name, otherwise) ? 1 << bit : 0; }

  /** ApplicationInfo.flags, without what only an installed app has. {@code screens} is its {@code <supports-screens>} or null. */
  static int application(ArtManifest.Info app, ArtManifest.Info screens, int targetSdk) {
    int flags = all(app, APPLICATION) | one(app, "hasCode", true, 2) | one(app, "allowClearUserData", true, 6)
        | one(app, "usesCleartextTraffic", targetSdk < 28, 27) | one(app, "extractNativeLibs", true, 28) | one(app, "hardwareAccelerated", targetSdk >= 14, 29);
    if (app.flag("allowBackup", true)) {
      flags |= 1 << 15 | one(app, "killAfterRestore", true, 16) | one(app, "restoreAnyVersion", false, 17);
      if (app.attribute("backupAgent") != null) flags |= one(app, "fullBackupOnly", false, 26);
    }
    for (var each : SCREENS.entrySet()) {
      int bit = each.getValue();
      if (screens != null ? screens.flag(each.getKey(), true) : bit == 10 || targetSdk >= (bit == 19 ? 9 : 4)) flags |= 1 << bit;
    }
    return flags;
  }

  /** The flags of a component of an app with those flags. An alias has those of its {@code target} and its own filters'. */
  static int component(ArtManifest.Info info, ArtManifest.Info target, int app) {
    int flags = switch (info.kind()) {
      case SERVICE -> all(info, SERVICE);
      case PROVIDER -> all(info, PROVIDER);
      case RECEIVER -> all(info, COMPONENT) | one(info, "singleUser", false, 30);
      default -> target != info ? component(target, target, app)
          : all(info, COMPONENT) | all(info, ACTIVITY) | one(info, "hardwareAccelerated", (app & 1 << 29) != 0, 9);
    };
    if (info.kind() != ArtManifest.Kind.ACTIVITY && info.kind() != ArtManifest.Kind.RECEIVER) return flags;
    if (target == info) {
      flags |= one(info, "allowTaskReparenting", (app & 1 << 5) != 0, 6);
      if (info.flag("canDisplayOnRemoteDevices", true) && !Boolean.FALSE.equals(info.metadata().get("android.can_display_on_remote_devices"))) flags |= 1 << 16;
    }
    if (info.kind() == ArtManifest.Kind.ACTIVITY && (flags & VISIBLE) == 0)
      for (ArtFilter filter : info.filters()) if (exposed(filter)) flags |= VISIBLE | IMPLICITLY;
    return flags;
  }

  /** As ComponentParseUtils.isImplicitlyExposedIntent. A filter without an action is left out. */
  private static boolean exposed(ArtFilter filter) {
    return !filter.actions.isEmpty() && (filter.categories.contains("android.intent.category.BROWSABLE") || filter.actions.contains("android.intent.action.SEND")
        || filter.actions.contains("android.intent.action.SENDTO") || filter.actions.contains("android.intent.action.SEND_MULTIPLE"));
  }
}
