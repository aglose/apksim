package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** Small system services with no privileged hardware or other installed applications. */
final class SystemManagers {
  static final String INFLATER = "Lcom/android/internal/policy/PhoneLayoutInflater;";
  private static final String JOBS = "Landroid/app/JobSchedulerImpl;", WINDOW = "Landroid/view/WindowManagerImpl;";
  static final String HINT = "Landroid/os/PerformanceHintManager;", SESSION = "Landroid/os/PerformanceHintManager$Session;";
  static final String ADVANCED = "Landroid/security/advancedprotection/AdvancedProtectionManager;",
      HASH = "Landroid/view/displayhash/DisplayHashManager;", SECURITY = "Landroid/os/SecurityStateManager;",
      LOCK = "Landroid/devicelock/DeviceLockManager;", MIDI = "Landroid/media/midi/MidiManager;",
      PCC = "Landroid/app/privatecompute/PccSandboxManager;", KEYSTORE = "Landroid/security/keystore/KeyStoreManager;",
      TETHER = "Landroid/net/TetheringManager;", TRANSLATION = "Landroid/view/translation/UiTranslationManager;",
      RANGING = "Landroid/ranging/RangingManager;", IPSEC = "Landroid/net/IpSecManager;",
      BUG = "Landroid/os/BugreportManager;", CHOOSER = "Landroid/service/chooser/ChooserManager;",
      PEOPLE = "Landroid/app/people/PeopleManager;",
      TEXT_SERVICES = "Landroid/view/textservice/TextServicesManager;",
      SPELL_CHECKER_INFO = "Landroid/view/textservice/SpellCheckerInfo;",
      TRANSLATION_MGR = "Landroid/view/translation/TranslationManager;",
      PACKAGE_INSTALLER = "Landroid/content/pm/PackageInstaller;";

  private SystemManagers() {}

  static void register(Map<String, Hierarchy.Type> types) {
    String[] none = new String[0];
    types.put(INFLATER, new Hierarchy.Type(Layouts.INFLATER, none, "", none));
    types.put(JOBS, new Hierarchy.Type(Jobs.SCHEDULER, none, "f", none));
    types.put(WINDOW, new Hierarchy.Type("Ljava/lang/Object;", new String[]{Configs.WINDOW}, "f", none));
  }

  static String implementation(String type) {
    return switch (type) {
      case Jobs.SCHEDULER -> JOBS;
      case Configs.WINDOW -> WINDOW;
      default -> Vibrations.implementation(type);
    };
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    String name = method.substring(0, method.indexOf('('));
    if (name.equals("equals") || name.equals("hashCode") || name.equals("toString")) return Platform.MISSING;
    switch (owner) {
      case ADVANCED -> {
        if (vm.framework.context.permission("android.permission.QUERY_ADVANCED_PROTECTION_MODE") != 0)
          throw new Vm.Thrown(new SecurityException("QUERY_ADVANCED_PROTECTION_MODE required"));
        if (name.equals("isAdvancedProtectionEnabled")) return 0;
      }
      case SECURITY -> {
        if (name.equals("getGlobalSecurityState")) {
          Extras data = new Extras();
          data.values.put("system_spl", vm.callField("Landroid/os/Build$VERSION;", "SECURITY_PATCH", "Ljava/lang/String;"));
          data.values.put("vendor_spl", "");
          data.values.put("kernel_version", "6.6.0");
          return Extras.peer(data);
        }
      }
      case HASH -> {
        if (name.equals("getSupportedHashAlgorithms")) return Set.of("PHASH");
        if (name.equals("verifyDisplayHash")) return null; // no signed hashes issued
      }
      case HINT -> {
        if (name.equals("getPreferredUpdateRateNanos")) return vm.framework.displayFrameNanos();
        if (name.equals("createHintSession")) {
          Obj session = vm.allocate(SESSION);
          session.data = new Hint((int[]) a[0], (long) a[1]);
          return session;
        }
      }
      case SESSION -> { return ((Hint) self.data).call(name, a); }
      case MIDI -> {
        switch (name) {
          case "getDevices" -> { return Platform.MISSING; }
          case "getDevicesForTransport" -> { return Set.of(); }
          case "registerDeviceCallback", "unregisterDeviceCallback" -> { return null; } // no hotplug
          case "openDevice" -> throw new Vm.Thrown(new IllegalArgumentException("Unknown MIDI device"));
        }
      }
      case LOCK -> {
        if (method.endsWith("Ljava/util/concurrent/Executor;Landroid/os/OutcomeReceiver;)V")) {
          if (a[0] == null || a[1] == null) throw new Vm.Thrown(new NullPointerException());
          Tasks.execute(vm, a[0], () -> {
            if (name.equals("getKioskApps")) vm.call(a[1], "onResult", "(Ljava/lang/Object;)V", Map.of());
            else vm.call(a[1], "onError", "(Ljava/lang/Throwable;)V", new SecurityException("MANAGE_DEVICE_LOCK_STATE required"));
          });
          return null;
        }
      }
      case KEYSTORE -> {
        if (name.startsWith("getGranted") || name.equals("grantKeyAccess") || name.equals("revokeKeyAccess"))
          throw new Vm.Thrown(new java.security.UnrecoverableKeyException("No cross-UID key grants"));
      }
      case PCC -> {
        if (name.equals("isPccTrustedSystemComponent") || name.equals("isPrivateComputeServicesUid")) return 0;
        throw new Vm.Thrown(new SecurityException("Private Compute services only"));
      }
      case BUG -> throw new Vm.Thrown(new SecurityException("Bug reports require privileged access"));
      case CHOOSER -> { if (name.equals("getSession")) return null; }
      case IPSEC -> throw new Vm.Thrown(new java.io.IOException("IPsec transport is unavailable"));
      case RANGING -> {
        if (vm.framework.context.permission("android.permission.RANGING") != 0)
          throw new Vm.Thrown(new SecurityException("RANGING required"));
      }
      case TRANSLATION -> throw new Vm.Thrown(new SecurityException("UI translation requires a privileged service"));
      case TETHER -> {
        if (name.equals("startTethering") || name.equals("stopTethering")) {
          String callback = name.equals("startTethering") ? "onTetheringFailed" : "onStopTetheringFailed";
          Tasks.execute(vm, a[1], () -> vm.call(a[2], callback, "(I)V", 3)); // TETHER_ERROR_UNSUPPORTED
          return null;
        }
      }
      case PEOPLE -> { return vm.state(People.class, ignored -> new People()).call(vm, name, a); }
      case TEXT_SERVICES -> {
        if (name.equals("getEnabledSpellCheckerInfos")) {
          return new ArrayList<>(List.of(vm.framework.context.instance(SPELL_CHECKER_INFO)));
        }
        return Platform.MISSING;
      }
      case SPELL_CHECKER_INFO -> {
        if (name.equals("getComponent")) {
          return Component.peer(new Component("com.android.spellchecker", "com.android.spellchecker.SpellCheckerService"));
        }
        if (name.equals("loadLabel")) return "Spell Checker";
        return Platform.MISSING;
      }
      case TRANSLATION_MGR -> {
        if (name.equals("getOnDeviceTranslationSettingsActivityIntent")) {
          Obj intent = (Obj) vm.construct(Intents.TYPE, "(Ljava/lang/String;)V", "android.settings.TRANSLATION_SETTINGS");
          return vm.callStatic(PendingIntents.TYPE, "getActivity",
              "(Landroid/content/Context;ILandroid/content/Intent;I)" + PendingIntents.TYPE,
              vm.framework.app, 0, intent, 0x04000000);
        }
        return Platform.MISSING;
      }
      case PACKAGE_INSTALLER -> {
        if (name.equals("getDeveloperVerificationServiceProvider")) {
          return Component.peer(new Component("com.android.packageinstaller", "com.android.packageinstaller.DeveloperVerificationService"));
        }
        return Platform.MISSING;
      }
    }
    throw new Vm.Thrown(new UnsupportedOperationException(owner + "." + method));
  }

  /** The app's conversation statuses, tied to its enabled, long-lived shortcuts. */
  private static final class People {
    private final Map<String, Map<String, Obj>> statuses = new HashMap<>();

    private Map<String, Obj> conversation(Vm vm, String id) {
      Obj shortcuts = vm.framework.context.instance("Landroid/content/pm/ShortcutManager;");
      List<?> all = Beans.list(vm, vm.call(shortcuts, "getShortcuts", "(I)Ljava/util/List;", 1 | 2 | 4 | 8));
      for (Object s : all) {
        if (id.equals(vm.call(s, "getId", "()Ljava/lang/String;"))
            && (int) vm.call(s, "isLongLived", "()Z") != 0
            && (int) vm.call(s, "isEnabled", "()Z") != 0)
          return statuses.computeIfAbsent(id, ignored -> new LinkedHashMap<>());
      }
      statuses.remove(id);
      throw new Vm.Thrown(new IllegalArgumentException(
          all.isEmpty() ? "No settings exist for package " + vm.framework.context.pkg : "Conversation does not exist"));
    }

    synchronized Object call(Vm vm, String name, Object[] a) {
      switch (name) {
        case "addOrUpdateStatus" -> {
          Obj status = (Obj) a[1];
          if (a[0] == null || status == null) throw new Vm.Thrown(new NullPointerException());
          conversation(vm, (String) a[0]).put((String) Beans.value(status, "id", "Ljava/lang/String;"), status);
          return null;
        }
        case "clearStatus" -> {
          if (a[0] == null || a[1] == null) throw new Vm.Thrown(new NullPointerException());
          conversation(vm, (String) a[0]).remove(a[1]);
          return null;
        }
        case "clearStatuses" -> {
          if (a[0] == null) throw new Vm.Thrown(new NullPointerException());
          conversation(vm, (String) a[0]).clear();
          return null;
        }
        case "getStatuses" -> {
          if (a[0] == null) throw new Vm.Thrown(new NullPointerException());
          Map<String, Obj> of = conversation(vm, (String) a[0]);
          long now = System.currentTimeMillis();
          of.values().removeIf(s -> {
            long end = (long) Beans.value(s, "endTimeMillis", "J");
            return end >= 0 && end <= now;
          });
          return new ArrayList<>(of.values());
        }
        case "isConversation" -> {
          if (vm.framework.context.permission("android.permission.READ_PEOPLE_DATA") != 0)
            throw new Vm.Thrown(new SecurityException("Caller doesn't have READ_PEOPLE_DATA permission."));
          if (!vm.framework.context.pkg.equals(a[0])) return 0;
          try {
            conversation(vm, (String) a[1]);
            return 1;
          } catch (Vm.Thrown t) {
            if (vm.isInstance(t.value, "Ljava/lang/IllegalArgumentException;")) return 0;
            throw t;
          }
        }
      }
      throw new Vm.Thrown(new UnsupportedOperationException(PEOPLE + "." + name));
    }
  }

  /** Keep the application's hints without changing the host's scheduling policy. */
  private static final class Hint {
    private int[] threads;
    private long target, lastDuration;
    private boolean efficient;

    Hint(int[] ids, long target) { threads(ids); this.target = positive(target); }

    private static long positive(long duration) {
      if (duration <= 0) throw new Vm.Thrown(new IllegalArgumentException("Duration must be positive"));
      return duration;
    }

    private void threads(int[] ids) {
      if (ids == null) throw new Vm.Thrown(new NullPointerException("threads"));
      if (ids.length == 0) throw new Vm.Thrown(new IllegalArgumentException("Empty thread list"));
      for (int id : ids) if (id <= 0) throw new Vm.Thrown(new IllegalArgumentException("Invalid thread ID"));
      threads = ids.clone();
    }

    synchronized Object call(String name, Object[] a) {
      if (name.equals("close")) { threads = null; return null; }
      if (threads == null) throw new Vm.Thrown(new IllegalStateException("Session is closed"));
      switch (name) {
        case "updateTargetWorkDuration" -> target = positive((long) a[0]);
        case "reportActualWorkDuration" -> {
          if (!(a[0] instanceof Long duration)) return Platform.MISSING;
          lastDuration = positive(duration);
        }
        case "setThreads" -> threads((int[]) a[0]);
        case "setPreferPowerEfficiency" -> efficient = (int) a[0] != 0;
        default -> { return Platform.MISSING; }
      }
      return null;
    }
  }
}
