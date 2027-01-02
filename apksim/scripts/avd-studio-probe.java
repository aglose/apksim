// Android Studio's own classes, run against an AVD folder: what its Device Manager would make of an apksim AVD
// (scripts/avd-check.py runs it on Studio's JetBrains Runtime with Studio's jars on the class path; it never starts
// Studio). Commands, each printing one JSON object:
//   list AVD_HOME SDK                 sdklib's AvdManager.getAllAvds(): status, error, user settings, API level, pid
//   cmd AVD_HOME SDK NAME             EmulatorCommandBuilder.build() for the boot modes Start uses: executable, arguments
//   console PORT AVD_HOME SDK NAME    adblib's EmulatorConsole as the Device Manager's claim uses it: auth, avd name,
//                                     avd path, and whether that path equals the AVD's data folder (Path.equals)
//   destroy PID                       Studio's fallback Stop: ProcessHandle.of(pid).destroy()
//   wipe AVD_HOME SDK NAME            Wipe Data as AvdManagerConnection.wipeUserData does it (the AVD stopped first):
//                                     deletes each entry of the data folder that isFoundationalAvdFile rejects, then
//                                     updateUserSettings drops the pairing keys; prints what is left
// Run with -Duser.home and ANDROID_USER_HOME set to a scratch folder: sdklib reads (and may write) the user's
// Android folder.
import com.android.adblib.AdbSession;
import com.android.adblib.AdbSessionHost;
import com.android.adblib.tools.EmulatorConsole;
import com.android.adblib.tools.EmulatorConsoleKt;
import com.android.prefs.AndroidLocationsSingleton;
import com.android.sdklib.internal.avd.AvdInfo;
import com.android.sdklib.internal.avd.AvdManager;
import com.android.sdklib.internal.avd.BootMode;
import com.android.sdklib.internal.avd.BootSnapshot;
import com.android.sdklib.internal.avd.ColdBoot;
import com.android.sdklib.internal.avd.QuickBoot;
import com.android.sdklib.devices.DeviceManager;
import com.android.sdklib.repository.AndroidSdkHandler;
import com.android.tools.idea.avdmanager.emulatorcommand.EmulatorCommandBuilder;
import com.android.utils.StdLogger;
import com.intellij.execution.configurations.GeneralCommandLine;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import java.util.function.Function;
import kotlin.coroutines.Continuation;
import kotlin.coroutines.CoroutineContext;
import kotlin.coroutines.EmptyCoroutineContext;
import kotlin.coroutines.intrinsics.IntrinsicsKt;

class AvdStudioProbe {
  public static void main(String[] a) throws Exception {
    switch (a[0]) {
      case "list" -> list(Path.of(a[1]), Path.of(a[2]));
      case "cmd" -> cmd(Path.of(a[1]), Path.of(a[2]), a[3]);
      case "console" -> console(Integer.parseInt(a[1]), Path.of(a[2]), Path.of(a[3]), a[4]);
      case "wipe" -> wipe(Path.of(a[1]), Path.of(a[2]), a[3]);
      case "destroy" -> System.out.println("{\"destroyed\": " + ProcessHandle.of(Long.parseLong(a[1])).map(ProcessHandle::destroy).orElse(false) + "}");
      default -> throw new IllegalArgumentException(a[0]);
    }
    System.exit(0);
  }

  static AvdManager manager(Path avdHome, Path sdk) {
    StdLogger log = new StdLogger(StdLogger.Level.WARNING);
    AndroidSdkHandler handler = AndroidSdkHandler.Companion.getInstance(AndroidLocationsSingleton.INSTANCE, sdk);
    DeviceManager devices = DeviceManager.createInstance(handler, log);
    return AvdManager.createInstance(handler, avdHome, devices, log);
  }

  static AvdInfo find(AvdManager m, String name) {
    for (AvdInfo i : m.getAllAvds()) if (i.getName().equals(name)) return i;
    throw new IllegalStateException("no AVD " + name);
  }

  static void list(Path avdHome, Path sdk) {
    AvdManager m = manager(avdHome, sdk);
    List<String> out = new ArrayList<>();
    for (AvdInfo i : m.getAllAvds()) {
      out.add("{\"name\": " + q(i.getName()) + ", \"status\": " + q(String.valueOf(i.getStatus()))
          + ", \"error\": " + q(i.getErrorMessage()) + ", \"emulatorBinary\": " + q(i.getUserSettings().get("emulatorBinary"))
          + ", \"api\": " + i.getAndroidVersion().getApiLevel() + ", \"dataFolder\": " + q(String.valueOf(i.getDataFolderPath()))
          + ", \"abi\": " + q(i.getAbiType()) + ", \"displayName\": " + q(i.getDisplayName()) + ", \"pid\": " + m.getPid(i) + "}");
    }
    System.out.println("{\"avds\": [" + String.join(", ", out) + "]}");
  }

  static void cmd(Path avdHome, Path sdk, String name) {
    AvdInfo avd = find(manager(avdHome, sdk), name);
    // What AvdManagerConnection passes: the SDK's emulator binary, which the AVD's emulatorBinary replaces.
    Path emulator = sdk.resolve("emulator/emulator");
    List<String> out = new ArrayList<>();
    Object[][] modes = {{"toolwindow", QuickBoot.INSTANCE, true}, {"quickboot", QuickBoot.INSTANCE, false},
        {"coldboot", ColdBoot.INSTANCE, false}, {"snapshot", new BootSnapshot("snap"), false}};
    for (Object[] mode : modes) {
      EmulatorCommandBuilder b = new EmulatorCommandBuilder(emulator, avd);
      b.setAvdHome(avdHome);
      b.setSdkLocation(sdk);
      b.setBootMode((BootMode) mode[1]);
      b.setLaunchInToolWindow((Boolean) mode[2]);
      GeneralCommandLine c = b.build();
      List<String> params = new ArrayList<>();
      for (String p : c.getParametersList().getList()) params.add(q(p));
      List<String> env = new ArrayList<>();
      for (Map.Entry<String, String> e : c.getEnvironment().entrySet()) env.add(q(e.getKey()) + ": " + q(e.getValue()));
      out.add(q((String) mode[0]) + ": {\"exe\": " + q(c.getExePath()) + ", \"args\": [" + String.join(", ", params)
          + "], \"env\": {" + String.join(", ", env) + "}}");
    }
    System.out.println("{" + String.join(", ", out) + "}");
  }

  static void wipe(Path avdHome, Path sdk, String name) throws Exception {
    AvdManager m = manager(avdHome, sdk);
    AvdInfo avd = find(m, name);
    List<String> deleted = new ArrayList<>();
    try (var entries = Files.list(avd.getDataFolderPath())) {
      for (Path p : entries.sorted().toList()) {
        if (!m.isFoundationalAvdFile(p, avd)) {
          com.android.utils.PathUtils.deleteRecursivelyIfExists(p);
          deleted.add(q(p.getFileName().toString()));
        }
      }
    }
    Map<String, String> drop = new java.util.HashMap<>();
    drop.put("paired.phone.avd.id.1", null);
    drop.put("paired.glasses.avd", null);
    com.android.sdklib.internal.avd.AvdBuilder.Companion.updateUserSettings(avd.getDataFolderPath(), drop,
        new StdLogger(StdLogger.Level.WARNING));
    System.out.println("{\"deleted\": [" + String.join(", ", deleted) + "]}");
  }

  static void console(int port, Path avdHome, Path sdk, String name) throws Exception {
    AvdInfo avd = find(manager(avdHome, sdk), name);
    AdbSessionHost host = new AdbSessionHost();
    // The console is a plain socket to localhost:PORT; the session's adb server (15037 here) is never asked.
    AdbSession session = AdbSession.Companion.create(host,
        com.android.adblib.AdbServerChannelProvider.Companion.createOpenLocalHost(host, k -> 15037), java.time.Duration.ofSeconds(10));
    EmulatorConsole c = await(k -> (Object) EmulatorConsoleKt.openEmulatorConsole(session, EmulatorConsoleKt.localConsoleAddress(port), k));
    Path tokenFile = Path.of(System.getProperty("user.home"), ".emulator_console_auth_token");
    String authed = "no token";
    if (Files.exists(tokenFile)) {
      String token = Files.readString(tokenFile).trim();
      EmulatorConsole.EmulatorCommandResult r = await(k -> c.authenticate(token, k));
      authed = r.isOk() ? "ok" : "error: " + r.getError();
    }
    String avdName = await(k -> c.avdName(k));
    Path avdPath = await(k -> c.avdPath(k));
    c.close();
    System.out.println("{\"auth\": " + q(authed) + ", \"avdName\": " + q(avdName) + ", \"avdPath\": " + q(String.valueOf(avdPath))
        + ", \"dataFolder\": " + q(String.valueOf(avd.getDataFolderPath())) + ", \"pathEquals\": " + avd.getDataFolderPath().equals(avdPath) + "}");
  }

  /** Runs a Kotlin suspend function from Java and waits for its result. */
  @SuppressWarnings({"unchecked", "rawtypes"})
  static <T> T await(Function<Continuation, Object> call) throws Exception {
    CompletableFuture<T> f = new CompletableFuture<>();
    Continuation<Object> k = new Continuation<>() {
      @Override public CoroutineContext getContext() { return EmptyCoroutineContext.INSTANCE; }
      @Override public void resumeWith(Object result) {
        if (result instanceof kotlin.Result.Failure failure) f.completeExceptionally(failure.exception);
        else f.complete((T) result);
      }
    };
    Object r = call.apply(k);
    if (r != IntrinsicsKt.getCOROUTINE_SUSPENDED()) {
      return (T) r;
    }
    return f.get(20, TimeUnit.SECONDS);
  }

  static String q(String s) {
    if (s == null) return "null";
    StringBuilder b = new StringBuilder("\"");
    for (char ch : s.toCharArray()) {
      if (ch == '"' || ch == '\\') b.append('\\').append(ch);
      else if (ch < 0x20) b.append(String.format("\\u%04x", (int) ch));
      else b.append(ch);
    }
    return b.append('"').toString();
  }
}
