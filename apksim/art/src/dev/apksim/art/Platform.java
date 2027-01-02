package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;
import java.util.Arrays;

/**
 * Platform calls by subject. Each subject file answers the exact methods of its types and returns MISSING for
 * anything else, so a call nobody implements is named (ArtGaps says which of them end the run). To add a subject, write a file
 * with {@code static Object call(Vm, String owner, String method, Obj self, Object[] args)} and list its types
 * in {@link #subject}, or in {@link Route} when it decides by itself which types are its own. A call on a subclass also
 * finds what its platform superclasses and interfaces declare.
 */
final class Platform {
  static final Object MISSING = new Object();

  private static final String WRITE = "writeToParcel(" + Parcels.TYPE + "I)V", READ = "<init>(" + Parcels.TYPE + ")V";
  /** MISSING from a switch over types that has no case for this one, so that it is not asked again. */
  static final Object UNLISTED = new Object();

  private Platform() {}

  static UnsupportedOperationException unsupported(String owner, String method) {
    return new UnsupportedOperationException(owner + "." + method);
  }

  /** An exception of a platform type, as the guest would catch it. */
  static Vm.Thrown error(Vm vm, String type, String message) {
    Obj error = vm.allocate(type);
    Errors.call(vm, type, "<init>(Ljava/lang/String;)V", error, new Object[]{message});
    return new Vm.Thrown(error);
  }

  static Object invoke(Vm vm, String owner, String method, Obj self, Object[] args) {
    Route route = Route.of(vm, owner);
    if (route == null) return MISSING;
    if (method.startsWith("<init>")) return construct(vm, route, method, self, args);
    if (route.parcelable && self != null && method.equals(WRITE)) {
      Parcels.write(vm, owner, self, Parcels.of(args[0]), (int) args[1]);
      return null;
    }
    for (Route.Stop stop : route.stops) {
      Object result = at(vm, stop, method, self, args);
      if (result != MISSING) return result;
    }
    return MISSING;
  }

  /** A class without a constructor of its own subject is made by its parent's. No interface has any. */
  private static Object construct(Vm vm, Route route, String method, Obj self, Object[] args) {
    if (route.parcelable && method.equals(READ) && Parcels.construct(vm, route.stops[0].type, self, args)) return null;
    Object result = at(vm, route.stops[0], method, self, args);
    String parent = route.stops[0].known.parent();
    return result != MISSING || parent == null || !method.equals("<init>()V") ? result : invoke(vm, parent, method, self, args);
  }

  /** The subject that answers for exactly this type. */
  private static Object at(Vm vm, Route.Stop stop, String method, Obj self, Object[] args) {
    String owner = stop.type;
    if (stop.has(Route.TELEPHONY)) {
      Object value = Telephony.call(vm, owner, method, args);
      if (value != MISSING) return value;
    }
    if (stop.has(Route.BLUETOOTH)) {
      Object value = Bluetooth.call(vm, owner, method, self, args);
      if (value != MISSING) return value;
    }
    if (stop.listed) {
      Object answer = subject(vm, owner, method, self, args);
      if (answer == UNLISTED) stop.listed = false;
      else if (answer != MISSING) return answer;
    }
    if (stop.subjects == 0 && !stop.net) return MISSING;
    if (stop.has(Route.FIXED)) {
      Object answer = Answers.call(vm, owner, method, self);
      if (answer != MISSING) return answer;
    }
    if (stop.has(Route.FACTS)) {
      Object answer = DeviceFacts.call(vm, owner, method, self, args);
      if (answer != MISSING) return answer;
    }
    if (stop.has(Route.CONSTANTS)) return constant(vm, owner, stop.known, method, self, args);
    if (stop.has(Route.ERRORS)) return Errors.call(vm, owner, method, self, args);
    if (stop.has(Route.DELEGATE)) return AccessViews.delegate(vm, method, args);
    if (stop.has(Route.IME)) return vm.framework.input.call(method, args);
    if (stop.has(Route.INPUT)) return InputConnections.call(vm, owner, method, self, args);
    if (stop.has(Route.AUTOFILL)) return Autofills.call(vm, method, self, args);
    if (stop.net) {
      Object answer = NetPlatform.call(vm, owner, method, self, args);
      if (answer == UNLISTED) stop.net = false;
      else if (answer != MISSING) return answer;
    }
    if (stop.has(Route.LOCALES)) return Locales.call(vm, owner, method, self, args);
    if (stop.has(Route.NODES)) return AccessNodes.call(vm, owner, method, self, args);
    if (stop.has(Route.GRAPHICS)) {
      Object answer = Gfx.call(vm, owner, method, self, args);
      if (answer != MISSING) return answer;
    }
    if (stop.has(Route.COORDS)) return Motion.coords(vm, method, self, args);
    return stop.has(Route.BEANS) ? Beans.call(vm, owner, method, self, args) : MISSING;
  }

  /** UNLISTED, whatever the method, for a type without a case here. */
  private static Object subject(Vm vm, String owner, String method, Obj self, Object[] args) {
    if (owner.startsWith(Camera.P) && !CameraKeys.handles(owner)) return Camera.call(vm, owner, method, self, args);
    if (owner.startsWith(HealthConnect.H)) return HealthConnect.call(vm, owner, method, self, args);
    return switch (owner) {
      case Recovery.TYPE -> Recovery.call(vm, method, args);
      case "Landroid/os/Trace;" -> ArtTracer.call(vm, method, args);
      case Motion.PROPERTIES -> Motion.properties(method, self, args);
      case Compat.CHANGES, Compat.COMPAT -> Compat.call(vm, method, args);
      case LegacyCamera.TYPE -> LegacyCamera.call(vm, method, self, args);
      case CameraParameters.TYPE -> CameraParameters.call(vm, method, self, args);
      case HardwareBuffers.TYPE -> HardwareBuffers.call(vm, owner, method, self, args);
      case VoiceInteraction.TYPE -> VoiceInteraction.call(vm, method);
      case WebApps.TYPE, WebApps.INSTALL, WebApps.BUILDER, WebApps.QUERY -> WebApps.call(vm, owner, method, self, args);
      case SystemManagers.HINT, SystemManagers.SESSION, SystemManagers.ADVANCED, SystemManagers.HASH,
          SystemManagers.SECURITY, SystemManagers.LOCK, SystemManagers.MIDI, SystemManagers.PCC, SystemManagers.KEYSTORE,
          SystemManagers.TETHER, SystemManagers.TRANSLATION, SystemManagers.RANGING, SystemManagers.IPSEC,
          SystemManagers.BUG, SystemManagers.CHOOSER, SystemManagers.PEOPLE,
          SystemManagers.TEXT_SERVICES, SystemManagers.SPELL_CHECKER_INFO, SystemManagers.TRANSLATION_MGR, SystemManagers.PACKAGE_INSTALLER -> SystemManagers.call(vm, owner, method, self, args);
      case FileOperations.MANAGER -> FileOperations.call(vm, method, args);
      case AppLinks.MANAGER -> AppLinks.call(vm, method, args);
      case "Landroid/adservices/adid/AdIdManager;", "Landroid/adservices/appsetid/AppSetIdManager;",
          "Landroid/adservices/topics/TopicsManager;", "Landroid/adservices/signals/ProtectedSignalsManager;",
          "Landroid/adservices/measurement/MeasurementManager;",
          "Landroid/adservices/ondevicepersonalization/OnDevicePersonalizationManager;",
          AdServices.SELECTION, AdServices.AUDIENCE, AdServices.TEST_SELECTION, AdServices.TEST_AUDIENCE ->
          AdServices.call(vm, owner, method, self, args);
      case Blobs.MANAGER, Blobs.HANDLE, Blobs.SESSION -> Blobs.call(vm, owner, method, self, args);
      case ContactKeys.TYPE, ContactKeys.SELF, ContactKeys.CONTACT -> ContactKeys.call(vm, owner, method, self, args);
      case SdkSandbox.MANAGER, SdkSandbox.OWNED, SdkSandbox.LOAD_ERROR, SdkSandbox.SURFACE_ERROR ->
          SdkSandbox.call(vm, owner, method, self, args);
      case Wallpaper.TYPE -> Wallpaper.call(vm, method, self, args);
      case Vibrations.VIBRATOR, Vibrations.MANAGER -> Vibrations.call(vm, owner, method, self, args);
      case Telephony.EUICC -> Telephony.euicc(vm, method, args);
      case Telephony.IMS, Telephony.RCS, Telephony.MMTEL, Telephony.PROVISION -> Telephony.ims(vm, owner, method, args);
      case Telephony.NUMBER, Telephony.PARSED -> Telephony.number(vm, owner, method, self, args);
      case Telephony.CARRIER, Telephony.SUBSCRIPTIONS -> Telephony.service(vm, owner, method, args);
      case Telephony.ACCOUNT -> Telephony.account(vm, method, self, args);
      case Biometrics.MANAGER, Biometrics.STRINGS, Biometrics.KEYGUARD -> Biometrics.of(vm).call(method, self, args);
      case DevicePolicy.TYPE -> DevicePolicy.call(vm, method);
      case DeviceListeners.SERIAL, DeviceListeners.VCN -> DeviceListeners.call(vm, owner, method, self, args);
      case GuestUri.TYPE, GuestUri.BUILDER, GuestUri.MATCHER, GuestUri.IDS -> GuestUri.call(vm, owner, method, self, args);
      case Extras.BUNDLE, Extras.PERSISTABLE, "Landroid/os/BaseBundle;" -> Extras.call(vm, owner, method, self, args);
      case Intents.TYPE -> Intents.call(vm, owner, method, self, args);
      case Component.TYPE -> Component.call(vm, owner, method, self, args);
      case IntentFilters.TYPE, "Landroid/content/IntentFilter$AuthorityEntry;", "Landroid/os/PatternMatcher;" ->
          IntentFilters.call(vm, owner, method, self, args);
      case Clips.CLIP, Clips.ITEM, Clips.ABOUT, Clips.MANAGER -> Clips.call(vm, owner, method, self, args);
      case Contexts.TYPE, Contexts.WRAPPER, Contexts.THEMED -> Contexts.call(vm, owner, method, self, args);
      case Activities.TYPE -> Activities.call(vm, owner, method, self, args);
      case "Landroid/window/SplashScreen;" -> Activities.splash(vm, method, args);
      case Providers.PROVIDER, Providers.RESOLVER, Providers.CLIENT -> Providers.call(vm, owner, method, self, args);
      case Descriptors.PFD, Descriptors.ASSET, "Landroid/os/ParcelFileDescriptor$AutoCloseInputStream;",
          "Landroid/os/ParcelFileDescriptor$AutoCloseOutputStream;", "Landroid/content/res/AssetFileDescriptor$AutoCloseInputStream;",
          "Landroid/content/res/AssetFileDescriptor$AutoCloseOutputStream;" -> Descriptors.call(vm, owner, method, self, args);
      case Broadcasts.TYPE, Broadcasts.RESULT -> Broadcasts.call(vm, owner, method, self, args);
      case Services.TYPE, Services.WORK, "Landroid/content/Context$BindServiceFlags;" -> Services.call(vm, owner, method, self, args);
      case "Landroid/view/ScrollFeedbackProvider;" -> method.startsWith("createProvider(") ? vm.allocate(owner) : null;
      case PendingIntents.TYPE, PendingIntents.SENDER -> PendingIntents.call(vm, owner, method, self, args);
      case GuestAlarms.MANAGER, GuestAlarms.INFO -> GuestAlarms.call(vm, owner, method, self, args);
      case Processes.MANAGER, Processes.POWER, Processes.MEMORY, Processes.PROCESS, Processes.LOCK, Processes.OPS, Processes.USER, Processes.USAGE,
          Processes.DEBUG, Processes.BATTERY, Processes.TASK, "Landroid/app/ActivityManager$AppTask;" -> Processes.call(vm, owner, method, self, args);
      case Jobs.BUILDER, Jobs.INFO, Jobs.TRIGGER, Jobs.PARAMS, Jobs.SERVICE, Jobs.ITEM, Jobs.SCHEDULER -> Jobs.call(vm, owner, method, self, args);
      case "Landroid/app/SearchManager;" -> method.equals("getSearchableInfo(Landroid/content/ComponentName;)Landroid/app/SearchableInfo;")
          ? args[0] == null ? null : vm.callStatic("Landroid/app/SearchableInfo;", "read", "(Landroid/content/Context;Landroid/content/ComponentName;)Landroid/app/SearchableInfo;", vm.framework.app, args[0]) : MISSING;
      case Locations.MANAGER -> Locations.call(vm, method, self, args);
      case AsyncTasks.TYPE -> AsyncTasks.call(vm, method, self, args);
      case Keyboards.INFO -> Keyboards.invoke(vm, self, method, args);
      case Keyboards.SUBTYPE -> Keyboards.subtype(vm, self, method, args);
      case FileWatch.TYPE -> FileWatch.invoke(vm, self, method, args);
      case MediaSessions.SESSION, MediaSessions.CALLBACK, MediaSessions.TOKEN, MediaSessions.CONTROLLER, MediaSessions.CONTROLS, MediaSessions.WATCHER,
          MediaSessions.PLAYBACK, MediaSessions.STATES, MediaSessions.MANAGER, MediaSessions.METADATA, MediaSessions.METADATA_BUILDER ->
          MediaSessions.call(vm, owner, method, self, args);
      case Sound.MANAGER, Sound.BUILDER, Sound.DEVICE, Sound.CALLBACK, Sound.TRACK, Sound.PROFILE -> Sound.call(vm, owner, method, self, args);
      case Database.DB, Database.PROGRAM, Database.STATEMENT, Database.QUERY, Database.HELPER, Database.DRIVER,
          "Landroid/database/sqlite/SQLiteDatabase$OpenParams;", "Landroid/database/sqlite/SQLiteDatabase$OpenParams$Builder;" ->
          Database.call(vm, owner, method, self, args);
      case Cursors.CURSOR, Cursors.ABSTRACT, Cursors.WINDOWED, Cursors.SQL, Cursors.MATRIX, Cursors.MERGE, Cursors.WRAPPER, Cursors.WINDOW,
          Cursors.ROW -> Cursors.call(vm, owner, method, self, args);
      case GuestValues.TYPE -> GuestValues.call(vm, method, self, args);
      case SqlText.BUILDER -> SqlText.call(vm, owner, method, self, args);
      case Cancellation.TYPE -> Cancellation.call(vm, method, self, args);
      case DeviceStorage.ENVIRONMENT, DeviceStorage.STATS -> DeviceStorage.call(vm, owner, method, self, args);
      case GlMatrix.TYPE -> GlMatrix.call(method, args);
      case "Landroid/os/StrictMode$ThreadPolicy$Builder;", "Landroid/os/StrictMode$VmPolicy$Builder;" -> StrictModes.call(vm, owner, method, self, args);
      case Parcels.TYPE, Parcels.CREATOR, "Landroid/os/Parcelable$ClassLoaderCreator;" -> Parcels.call(vm, owner, method, self, args);
      case Binders.BINDER, Binders.IBINDER, Binders.MESSENGER, Binders.RECEIVER, Binders.CALLBACKS, Binders.UUID -> Binders.call(vm, owner, method, self, args);
      case Configs.CONFIG, Configs.METRICS, Configs.DISPLAY, Configs.MODE, Configs.HDR, Configs.PRODUCT, Configs.EDID,
          Configs.MANAGER, Configs.WINDOW, Configs.BOUNDS, Configs.UI, Configs.LOCALES ->
          Configs.call(vm, owner, method, self, args);
      case "Landroid/util/SparseArray;", "Landroid/util/LongSparseArray;", "Landroid/util/SparseIntArray;", "Landroid/util/SparseLongArray;", "Landroid/util/SparseBooleanArray;" ->
          AndroidSparse.invoke(vm, self, method, args);
      case "Landroid/provider/ContactsContract$Contacts;", "Landroid/provider/ContactsContract;" ->
          self == null ? kit(vm, "Landroid/provider/ContactLookups;", method, args) : MISSING;
      case "Landroid/telephony/SmsMessage;" -> method.startsWith("calculateLength(") && args.length == 2
          ? vm.callStatic("Landroid/telephony/Gsm;", "length", "(Ljava/lang/CharSequence;Z)[I", args) : MISSING;
      case Textures.TYPE, GuestSurface.SURFACE -> Textures.call(vm, owner, method, self, args);
      case Factory.TYPE -> Factory.call(vm, owner, method, self, args);
      default -> NoGpu.answers(owner) ? NoGpu.call(vm, owner, method, self, args) : CameraKeys.handles(owner) ? CameraKeys.call(owner, method, self, args) : DeviceSettings.handles(owner) ? DeviceSettings.call(vm, owner, method, args) : owner.startsWith("Landroid/content/pm/") ? Packages.call(vm, owner, method, self, args)
          : owner.startsWith("Landroid/util/") || owner.startsWith("Lorg/xmlpull/") ? Utils.call(vm, owner, method, self, args) : UNLISTED;
    };
  }

  /** A static helper of a class whose other members are tables, from a kit class that has it under the same name. */
  private static Object kit(Vm vm, String helper, String method, Object[] args) {
    return vm.definition(helper).methods.containsKey(vm.key(method.substring(0, method.indexOf('(')), method.substring(method.indexOf('('))))
        ? vm.callStatic(helper, method.substring(0, method.indexOf('(')), method.substring(method.indexOf('(')), args) : MISSING;
  }

  /** The value of a platform field, or MISSING. */
  static Object field(Vm vm, FieldRef f, Object receiver) {
    Hierarchy.Type known = Hierarchy.type(f.owner());
    if (known == null) return MISSING;
    Object config = Configs.field(vm, f, receiver);
    if (config != MISSING) return config;
    if (receiver == null) {
      if (f.type().equals(HealthConnect.D + "AggregationType;") && f.owner().startsWith(HealthConnect.D))
        return HealthConnect.metric(vm, f.owner(), f.name());
      if (f.owner().equals(AsyncTasks.TYPE)) return AsyncTasks.field(vm, f.name());
      Object key = CameraKeys.field(vm, f);
      if (key != MISSING) return key;
      Object gpu = NoGpu.field(vm, f);
      if (gpu != MISSING) return gpu;
      if (f.owner().equals(BleGatt.DESCRIPTOR) && f.type().equals("[B")) return BleGatt.field(vm, f.name());
      Object fixed = Answers.field(vm, f);
      if (fixed != MISSING) return fixed;
      if (f.owner().equals("Lorg/xmlpull/v1/XmlPullParser;") && f.name().equals("TYPES")) return Utils.eventNames(vm);
      Object made = f.name().endsWith("CREATOR") ? Parcels.field(vm, f.owner(), f.name()) : MISSING;
      if (made != MISSING) return made;
      if (f.type().equals(f.owner()) && Arrays.asList(known.constants()).contains(f.name()))
        return vm.framework.graphics.constant(f.owner(), f.name());
      return AccessNodes.constant(vm, f);
    }
    Object cursor = Cursors.field(f, receiver);
    return cursor != MISSING ? cursor : Beans.get(f, (Obj) receiver);
  }

  /** Store a platform field. False when no subject keeps it. */
  static boolean put(FieldRef f, Object receiver, Object value) {
    return receiver instanceof Obj self && (Cursors.put(f, self, value) || Configs.put(f, self, value) || Beans.put(f, self, value));
  }

  private static Object constant(Vm vm, String owner, Hierarchy.Type known, String method, Obj self, Object[] args) {
    if (method.equals("values()[" + owner)) {
      Object all = Interpreter.newArray(vm, "[" + owner, known.constants().length);
      for (int i = 0; i < known.constants().length; i++)
        Interpreter.arrayPut(vm, all, i, vm.framework.graphics.constant(owner, known.constants()[i]));
      return all;
    }
    if (method.equals("valueOf(Ljava/lang/String;)" + owner)) {
      if (args[0] == null) throw new Vm.Thrown(new NullPointerException("Name is null"));
      if (!Arrays.asList(known.constants()).contains(args[0]))
        throw new Vm.Thrown(new IllegalArgumentException("No enum constant "
            + owner.substring(1, owner.length() - 1).replace('/', '.').replace('$', '.') + "." + args[0]));
      return vm.framework.graphics.constant(owner, (String) args[0]);
    }
    if (self == null || !(self.data instanceof String name)) return MISSING;
    int ordinal = Arrays.asList(known.constants()).indexOf(name);
    return switch (method) {
      case "name()Ljava/lang/String;", "toString()Ljava/lang/String;" -> name;
      case "ordinal()I" -> ordinal;
      case "getDeclaringClass()Ljava/lang/Class;" -> vm.classObject(owner);
      case "compareTo(Ljava/lang/Enum;)I", "compareTo(Ljava/lang/Object;)I" -> {
        if (!(args[0] instanceof Obj other) || !other.type.equals(owner)) throw new Vm.Thrown(new ClassCastException(owner));
        yield ordinal - Arrays.asList(known.constants()).indexOf(other.data);
      }
      default -> MISSING;
    };
  }
}
