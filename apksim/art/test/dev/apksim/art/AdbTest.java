package dev.apksim.art;

import java.io.*;
import java.net.*;
import java.nio.ByteBuffer;
import java.util.*;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import static java.nio.ByteOrder.LITTLE_ENDIAN;
import static java.nio.charset.StandardCharsets.UTF_8;

/** Talk adb directly, without commandeering the user's adb server or requiring platform-tools. */
public final class AdbTest {
  private final Socket socket;
  private final DataInputStream in;
  private int local;

  private static void expect(boolean ok) { if (!ok) throw new AssertionError(); }

  private AdbTest(Socket socket) throws IOException {
    this.socket = socket;
    socket.setSoTimeout(5000);
    in = new DataInputStream(socket.getInputStream());
  }

  private void send(String tag, int a, int b, byte[] data) throws IOException {
    ByteBuffer buf = ByteBuffer.allocate(24 + data.length).order(LITTLE_ENDIAN).put(tag.getBytes(UTF_8));
    buf.putInt(a).putInt(b).putInt(data.length).putInt(0).putInt(~buf.getInt(0)).put(data);
    socket.getOutputStream().write(buf.array());
  }

  private byte[] read(String tag) throws IOException {
    ByteBuffer buf = ByteBuffer.allocate(24).order(LITTLE_ENDIAN);
    in.readFully(buf.array());
    expect(new String(buf.array(), 0, 4, UTF_8).equals(tag));
    expect(buf.getInt(20) == ~buf.getInt(0));
    if (tag.equals("OKAY")) local = buf.getInt(4);
    if (!tag.equals("CNXN")) expect(buf.getInt(8) == 7 && buf.getInt(4) == local);
    byte[] data = new byte[buf.getInt(12)];
    in.readFully(data);
    if (tag.equals("WRTE")) send("OKAY", 7, local, new byte[0]);
    return data;
  }

  private void open(String service) throws IOException {
    send("OPEN", 7, 0, (service + "\0").getBytes(UTF_8));
    read("OKAY");
  }

  private String result(int exit) throws IOException {
    ByteBuffer header = ByteBuffer.wrap(read("WRTE")).order(LITTLE_ENDIAN);
    expect(header.get() == (exit == 0 ? 1 : 2));
    byte[] message = read("WRTE");
    expect(header.getInt() == message.length);
    expect(Arrays.equals(read("WRTE"), new byte[]{3, 1, 0, 0, 0, (byte) exit}));
    read("CLSE");
    return new String(message, UTF_8);
  }

  private void shell(Control control) throws Exception {
    send("CNXN", 0x01000001, 4096, "host::".getBytes(UTF_8));
    expect(new String(read("CNXN"), UTF_8).startsWith("device::"));
    open("shell,v2,raw:pm list packages");
    expect(result(0).equals("package:dev.apksim.fixture\n"));
    open("exec:getprop ro.build.version.sdk");
    expect(new String(read("WRTE"), UTF_8).equals(dev.apksim.ArtManifest.DEVICE_SDK + "\n"));
    read("CLSE");
    open("shell,v2,raw:apksim shot forbidden.png");
    expect(result(1).contains("unsupported"));
    open("shell,v2,raw:input tap 5 7");
    Control.Request tap = control.requests.poll(5, TimeUnit.SECONDS);
    expect(tap != null && tap.line().equals("tap 5 7"));
    tap.answer().complete("error: test input failure");
    expect(result(1).contains("test input failure"));
    expect(tap.sent().await(5, TimeUnit.SECONDS));
    open("shell,v2,raw:apksim ping");
    Control.Request ping = control.requests.poll(5, TimeUnit.SECONDS);
    expect(ping != null && ping.line().equals("ping"));
    ping.answer().complete("pong");
    expect(result(0).equals("pong\n"));
    for (String line : List.of("am start -W dev.apksim.fixture",
        "am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p dev.apksim.fixture")) {
      open("shell,v2,raw:" + line);
      Control.Request launch = control.requests.poll(5, TimeUnit.SECONDS);
      expect(launch != null && launch.line().equals("am start -n dev.apksim.fixture"));
      launch.answer().complete("error: no launcher activity");
      expect(result(1).contains("no launcher activity"));
    }
    // A launch can be the last request the main thread answers.
    open("shell,v2,raw:am start -W -d demo://test -p dev.apksim.fixture");
    Control.Request last = control.requests.poll(5, TimeUnit.SECONDS);
    expect(last != null && last.line().equals("am start -d demo://test"));
    last.answer().complete("dev.apksim.fixture.Main");
    expect(result(0).contains("Activity: dev.apksim.fixture/dev.apksim.fixture.Main"));
    expect(last.sent().await(5, TimeUnit.SECONDS) && control.requests.isEmpty());
  }

  private void block(String tag, String data) throws IOException {
    byte[] bytes = data.getBytes(UTF_8);
    send("WRTE", 7, local, ByteBuffer.allocate(8 + bytes.length).order(LITTLE_ENDIAN)
        .put(tag.getBytes(UTF_8)).putInt(bytes.length).put(bytes).array());
    read("OKAY");
  }

  private void sync(GuestFiles files) throws IOException {
    String path = "/sdcard/folder/text";
    open("sync:");
    block("SEND", path + ",33206");
    block("DATA", "one");
    block("DATA", "two");
    block("DONE", "");
    expect(new String(read("WRTE"), UTF_8).startsWith("OKAY"));
    expect(new String(files.read("/storage/emulated/0/folder/text"), UTF_8).equals("onetwo"));
    block("RECV", path);
    expect(new String(read("WRTE"), UTF_8).startsWith("DATA"));
    expect(new String(read("WRTE"), UTF_8).equals("onetwo"));
    expect(new String(read("WRTE"), UTF_8).startsWith("DONE"));
    block("SEND", path + ",33206");
    block("DATA", "uncommitted");
    block("BAD!", "");
    expect(new String(read("WRTE"), UTF_8).startsWith("FAIL"));
    read("WRTE");
    read("CLSE");
    expect(new String(files.read("/storage/emulated/0/folder/text"), UTF_8).equals("onetwo"));
    String tmp = "/data/local/tmp/folder/text";
    open("sync:");
    block("SEND", tmp + ",33206");
    block("DATA", "scratch");
    block("DONE", "");
    expect(new String(read("WRTE"), UTF_8).startsWith("OKAY"));
    block("RECV", tmp);
    expect(new String(read("WRTE"), UTF_8).startsWith("DATA"));
    expect(new String(read("WRTE"), UTF_8).equals("scratch"));
    expect(new String(read("WRTE"), UTF_8).startsWith("DONE"));
    block("SEND", tmp + ",33206");
    block("DATA", "incomplete");
    block("BAD!", "");
    expect(new String(read("WRTE"), UTF_8).startsWith("FAIL"));
    read("WRTE");
    read("CLSE");
    open("shell,v2,raw:ls /data/local/tmp/folder");
    expect(result(0).equals("text\n"));
    open("shell,v2,raw:rm " + tmp + " </etc/passwd");
    expect(result(1).contains("unsupported"));
    open("shell,v2,raw:cat " + tmp);
    expect(result(0).equals("scratch"));
    expect(new String(files.read("/storage/emulated/0/folder/text"), UTF_8).equals("onetwo"));
    expect(files.info(tmp) == null);
    for (String name : List.of("/sdcard/../data", "/sdcard2/file", "/data/user/0", "/tmp",
        "/data/user/0/dev.apksim.fixture/files/a", "/data/data/dev.apksim.fixture/files/a",
        "/data/local/tmp2/file", "/data/local/tmp/../file", "/data/local/tmp/./file", "/data/local/tmp/x\0")) {
      open("sync:");
      block("RECV", name);
      expect(new String(read("WRTE"), UTF_8).startsWith("FAIL"));
      read("WRTE");
      read("CLSE");
    }
  }

  private static void scratch(Vm vm) throws IOException {
    String name = "/data/local/tmp/dir/blob";
    var volume = new AdbSync(vm);
    var target = AdbSync.resolve(vm, name, volume);
    expect(AdbSync.resolve(vm, "/data/local/tmp/dir", volume).mkdir(false));
    try (OutputStream out = target.create()) { out.write(new byte[2 << 20]); } // spilled to disk
    expect(target.info().size() == 2 << 20);
    expect(AdbSync.resolve(vm, name, new AdbSync(vm)).info() == null);
    try { new AdbShell(vm, null).run("cat " + name); throw new AssertionError("guest read adb staging"); }
    catch (IOException expected) { }
    volume.close();
    expect(target.info() == null && AdbSync.resolve(vm, "/data/local/tmp", volume).children().length == 0);
  }

  private void refuse(String destination) throws IOException {
    local = 0;
    send("OPEN", 7, 0, (destination + "\0").getBytes(UTF_8));
    read("CLSE");
  }

  private void forward(Vm vm) throws Exception {
    for (String invalid : List.of("tcp:0", "tcp:65536", "tcp:-1", "tcp:example.test:80", "localabstract:", "localfilesystem:/tmp/test"))
      refuse(invalid);
    // A host listener must be invisible, even if its port is exactly the one a guest binds.
    try (ServerSocket host = new ServerSocket(0, 1, InetAddress.getLoopbackAddress())) {
      int port = host.getLocalPort();
      String destination = "tcp:" + port;
      refuse(destination);
      Object server = vm.construct("Ljava/net/ServerSocket;", "(I)V", port);
      expect((int) vm.call(server, "getLocalPort", "()I") == port);
      vm.call(server, "setSoTimeout", "(I)V", 3000);
      try {
        open(destination);
        Object peer = vm.call(server, "accept", "()Ljava/net/Socket;");
        var in = (InputStream) vm.call(peer, "getInputStream", "()Ljava/io/InputStream;");
        var out = (OutputStream) vm.call(peer, "getOutputStream", "()Ljava/io/OutputStream;");
        out.write("ready".getBytes(UTF_8)); // server speaks first
        expect(new String(read("WRTE"), UTF_8).equals("ready"));
        byte[] data = new byte[4096];
        new Random(7).nextBytes(data);
        for (int i = 0; i < 30; i++) {
          send("WRTE", 7, local, data);
          read("OKAY");
          expect(Arrays.equals(data, in.readNBytes(data.length)));
        }
        out.write(new byte[8200]);
        int total = 0;
        while (total < 8200) total += read("WRTE").length;
        expect(total == 8200);
        vm.call(peer, "close", "()V");
        read("CLSE");
        // Java clients still reach the same listener while offline.
        try (Socket client = new GuestSocket(vm)) {
          client.connect(new InetSocketAddress(InetAddress.getLoopbackAddress(), port));
          Object second = vm.call(server, "accept", "()Ljava/net/Socket;");
          client.getOutputStream().write(123);
          expect(((InputStream) vm.call(second, "getInputStream", "()Ljava/io/InputStream;")).read() == 123);
          vm.call(second, "close", "()V");
        }
      } finally { vm.call(server, "close", "()V"); }
      refuse(destination);
      host.setSoTimeout(80);
      try (Socket unwanted = host.accept()) { throw new AssertionError("forward reached host"); }
      catch (SocketTimeoutException expected) { }
    }
    Object listener = vm.construct("Landroid/net/LocalServerSocket;", "(Ljava/lang/String;)V", "test-bridge");
    try {
      open("localabstract:test-bridge");
      Object peer = vm.call(listener, "accept", "()Landroid/net/LocalSocket;");
      Object credentials = vm.call(peer, "getPeerCredentials", "()Landroid/net/Credentials;");
      expect((int) vm.call(credentials, "getUid", "()I") == 2000);
      var stream = (InputStream) vm.call(peer, "getInputStream", "()Ljava/io/InputStream;");
      send("WRTE", 7, local, "binary\0".getBytes(UTF_8));
      read("OKAY");
      expect(new String(stream.readNBytes(7), UTF_8).equals("binary\0"));
      send("CLSE", 7, local, new byte[0]);
      read("CLSE");
      expect(stream.read() == -1);
      vm.call(peer, "close", "()V");
    } finally { vm.call(listener, "close", "()V"); }
    refuse("localabstract:test-bridge");
    open("exec:getprop ro.build.version.release");
    expect(new String(read("WRTE"), UTF_8).equals("17\n"));
    read("CLSE");
  }

  private static void commands() throws Exception {
    Apk apk = Apk.read(java.nio.file.Path.of("testapks/platform-fixture/platform-fixture.apk"));
    String pkg = apk.manifest().packageName();
    Vm vm = new Vm(apk.files(), pkg);
    vm.framework.manifest = apk.manifest();
    vm.networkAllowed = vm.network = false;
    String permission = "android.permission.POST_NOTIFICATIONS";
    AdbShell shell = new AdbShell(vm, null);
    shell.run("pm grant --user 0 " + pkg + " " + permission);
    expect(vm.framework.context.permission(permission) == 0);
    shell.run("cmd package revoke " + pkg + " " + permission);
    expect(vm.framework.context.permission(permission) == -1);
    shell.run("svc wifi disable");
    shell.run("cmd phone data disable");
    expect(new String(shell.run("cmd wifi status"), UTF_8).contains("offline; wifi off; mobile data off"));
    shell.run("mkdir -p /sdcard/adb/test");
    shell.run("mkdir -p /sdcard/adb/test");
    expect(new String(shell.run("ls /sdcard/adb"), UTF_8).equals("test\n"));
    shell.run("rm -f /sdcard/adb/missing");
    shell.run("touch '/sdcard/adb/.a b'");
    try (OutputStream out = vm.storage.create("/sdcard/adb/.a b")) { out.write(42); }
    shell.run("/system/bin/touch '/sdcard/adb/.a b'");
    expect(Arrays.equals(new byte[]{42}, shell.run("cat '/sdcard/adb/.a b'")));
    expect(new String(shell.run("ls /sdcard/adb"), UTF_8).equals("test\n"));
    expect(new String(shell.run("ls -a /sdcard/adb"), UTF_8).lines().toList().contains(".a b"));
    shell.run("rm '/sdcard/adb/.a b'");
    expect(new String(shell.run("am broadcast -a fixture.NO_RECEIVER --es key 'a b'"), UTF_8)
        .equals("Broadcast completed: result=0\n"));
    for (String line : List.of("pm grant other " + permission, "pm grant --user 2 " + pkg + " " + permission,
        "pm grant " + pkg + " android.permission.UNKNOWN", "pm install -t /sdcard/tests.apk",
        "svc data invalid", "cmd wifi set-wifi-enabled invalid", "cmd uimode night invalid",
        "mkdir /sdcard/adb", "mkdir -p /sdcard/../secret", "rm -f /sdcard/adb", "rm -f /data/private",
        "am start other", "monkey -p other 1", "am start -a other " + pkg)) {
      try { shell.run(line); throw new AssertionError(line); }
      catch (IOException expected) { }
    }
    expect(!vm.network && vm.framework.context.permission(permission) == -1);
    String normal = "android.permission.ACCESS_WIFI_STATE";
    String revoke = "pm revoke " + pkg + " " + normal;
    try { shell.run(revoke); throw new AssertionError(revoke); }
    catch (IOException expected) { }
    var tests = java.nio.file.Path.of("testapks/manifest-fixture/manifest-fixture-test.apk");
    vm.instrumentation = new InstrumentationApi(vm, tests, "en-US", Apk.read(tests).manifest(), Map.of());
    expect(vm.framework.context.permission(normal) == 0);
    shell.run(revoke);
    expect(vm.framework.context.permission(normal) == -1);
    shell.run("pm grant " + pkg + " " + normal);
    expect(vm.framework.context.permission(normal) == 0);
    vm.instrumentation = null;
    var image = new java.awt.image.BufferedImage(1, 1, java.awt.image.BufferedImage.TYPE_INT_ARGB);
    image.setRGB(0, 0, 0x88442211);
    var png = new ByteArrayOutputStream();
    javax.imageio.ImageIO.write(image, "png", png);
    var raw = ByteBuffer.wrap(AdbShell.raw(png.toByteArray())).order(LITTLE_ENDIAN);
    expect(raw.remaining() == 20 && raw.getInt() == 1 && raw.getInt() == 1 && raw.getInt() == 1 && raw.getInt() == 0);
    expect(raw.getInt() == 0x88112244);
  }

  private static void badSettings(byte[] bytes) {
    try {
      AdbTests.readSettings(new ByteArrayInputStream(bytes));
      throw new AssertionError("accepted invalid adb settings");
    } catch (IOException | IllegalArgumentException expected) { }
  }

  private static void settings() throws IOException {
    Vm vm = new Vm(List.of(), "test"), child = new Vm(List.of(), "test");
    try (Database db = vm.framework.database; GuestThreads threads = vm.threads;
         Database db2 = child.framework.database; GuestThreads threads2 = child.threads) {
      String adb = "global.adb_enabled";
      expect(!ArtProcesses.childSettings(vm).containsKey(adb));
      AdbListeners.enable(vm);
      expect("1".equals(ArtProcesses.childSettings(vm).get(adb)));
      expect(!DeviceSettings.snapshot(vm).containsKey(adb));
      DeviceSettings.restore(vm, Map.of("system.slot", "restored"));
      List<String> seeds = List.of("system:font_scale=1.2", "global:animator_duration_scale=0.5",
          "global:adb_enabled=0", "secure:empty=", "system:example=first", "system:example=two=ü\nthree");
      vm.framework.fontScale = 1.5f;
      DeviceSettings.applySettings(vm, seeds, true, false);
      expect("0".equals(ArtProcesses.childSettings(vm).get(adb)));
      var apk = java.nio.file.Path.of("unused");
      AdbTests.configure(vm, apk, "en-US", "phone", "ask", seeds);
      DeviceSettings.shell(vm, List.of("settings", "delete", "global", "adb_enabled"));
      DeviceSettings.shell(vm, List.of("settings", "put", "system", "example", "later"));
      vm.framework.fontScale = vm.framework.animScale = 2;
      expect("1".equals(ArtProcesses.childSettings(vm).get(adb)));
      ByteArrayOutputStream pipe = new ByteArrayOutputStream();
      AdbTests.of(vm).writeSettings(pipe);
      byte[] bytes = pipe.toByteArray();
      DeviceSettings.applySettings(child, AdbTests.readSettings(new ByteArrayInputStream(bytes)), false, false);
      expect(DeviceSettings.snapshot(child).equals(Map.of(adb, "0", "secure.empty", "", "system.example", "two=ü\nthree")));
      expect(child.framework.fontScale == 1.5f && child.framework.animScale == 0.5f);
      expect(!AdbListeners.enabled(child));
      badSettings(Arrays.copyOf(bytes, bytes.length - 1));
      badSettings(Arrays.copyOf(bytes, bytes.length + 1));
      badSettings(ByteBuffer.allocate(4).putInt(-1).array());
      badSettings(ByteBuffer.allocate(8).putInt(1).putInt(Integer.MAX_VALUE).array());
      badSettings(ByteBuffer.allocate(9).putInt(1).putInt(1).put((byte) 'x').array());
      pipe.reset();
      AdbTests.configure(vm, apk, "en-US", "phone", "ask", List.of());
      AdbTests.of(vm).writeSettings(pipe);
      expect(AdbTests.readSettings(new ByteArrayInputStream(pipe.toByteArray())).contains("global:adb_enabled=1"));
    }
  }

  private static void runnerBluetooth(Vm vm, String power) {
    var unused = java.nio.file.Path.of("unused");
    List<String> command = AdbTests.of(vm).runnerCommand(unused, unused);
    expect(command.contains("--no-network"));
    expect(command.contains("--no-native"));
    expect(Collections.indexOfSubList(command, List.of("--bluetooth", power)) >= 0);
  }

  private static void radios() throws Exception {
    for (var radio : List.of(new Connectivity.Radios(false, true, false, -76),
        new Connectivity.Radios(true, true, false, -67), new Connectivity.Radios(false, false, false, -95),
        new Connectivity.Radios(true, true, true, -81))) {
      var child = Connectivity.Profile.parse(radio.online() ? "3g" : "offline").blockedLaunch(radio.snapshot());
      Vm vm = new Vm(List.of(), "test");
      try (Database databases = vm.framework.database; GuestThreads threads = vm.threads) {
        child.initialize(vm);
        vm.framework.launch("Landroid/app/Activity;");
        expect(Connectivity.radios(vm).equals(radio));
        Object manager = vm.framework.context.instance(Connectivity.MANAGER);
        Object network = vm.call(manager, "getActiveNetwork", "()" + Connectivity.NETWORK);
        expect((network != null) == radio.online());
        if (radio.online()) {
          expect(vm.call(manager, "isActiveNetworkMetered", "()Z").equals(radio.wifi() ? 0 : 1));
          expect(Connectivity.profile(vm).spec().equals("3g"));
        }
        expect(!vm.networkAllowed && !vm.network && !Connectivity.track(vm, new Object()));
      }
    }
  }

  // The fixture's restart and start are empty. Restore its normal peer as soon as it resumes.
  private static void onResume(Screen screen, Runnable change) {
    screen.activity.data = new Dynamic.Target() {
      public boolean matches(String key) {
        return key.equals("onRestart()V") || key.equals("onStart()V") || key.equals("onResume()V");
      }
      public Object call(Vm vm, String key, Object[] words) {
        if (key.equals("onResume()V")) {
          screen.activity.data = screen;
          change.run();
        }
        return null;
      }
    };
  }

  private static void links(Framework app, AdbShell shell) throws Exception {
    String pkg = app.context.pkg;
    String start = "am start -W -p " + pkg + " -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d ";
    for (String scheme : List.of("private", "guarded", "public")) {
      var attrs = new HashMap<>(Map.of("android:name", "." + scheme, "android:targetActivity", ".Main",
          "android:exported", Boolean.toString(!scheme.equals("private"))));
      if (scheme.equals("guarded")) attrs.put("android:permission", pkg + ".RESTRICTED");
      var manifest = app.manifest;
      manifest.startTag("activity-alias", attrs);
      manifest.startTag("intent-filter", Map.of("android:priority", scheme.equals("public") ? "-1" : "0"));
      manifest.startTag("action", Map.of("android:name", "android.intent.action.VIEW"));
      manifest.startTag("category", Map.of("android:name", "android.intent.category.BROWSABLE"));
      manifest.startTag("category", Map.of("android:name", "android.intent.category.DEFAULT"));
      manifest.startTag("data", Map.of("android:scheme", scheme));
      if (!scheme.equals("guarded")) manifest.startTag("data", Map.of("android:scheme", "shared"));
      manifest.endTag("intent-filter");
      manifest.endTag("activity-alias");
      String uri = scheme + "://test";
      if (scheme.equals("public")) {
        expect(new String(shell.run(start + uri), UTF_8).contains("Activity: " + pkg + "/" + pkg + ".Main"));
        expect(Intents.of(app.stack.peek().launched).data.scheme().equals(scheme));
      } else {
        for (String line : List.of(start + uri, "apksim open " + uri, "am start -n " + pkg + "/." + scheme)) {
          try { shell.run(line); throw new AssertionError(line); }
          catch (IOException expected) { expect(expected.getMessage().contains("activity unavailable")); }
          expect(app.stack.size() == 1 && app.pending.isEmpty());
        }
      }
    }

    // Restart must create a fresh root from the link before the main loop checks for an empty stack.
    Screen previous = app.stack.peek();
    expect(app.command("restart public://test").equals("ok"));
    expect(app.stack.size() == 1 && app.stack.peek() != previous && app.stack.peek().resumed && app.pending.isEmpty());
    expect(Intents.of(app.stack.peek().launched).data.scheme().equals("public"));
    Screen restarted = app.stack.peek();
    for (String invalid : List.of("unknown://test", "guarded://test", "private://test")) {
      expect(app.command("restart " + invalid).startsWith("error:"));
      expect(app.stack.peek() == restarted && restarted.resumed && app.pending.isEmpty());
    }

    // Destroying the last activity brings --launcher to the front. The new root must take it back.
    app.launcher.enable();
    for (String command : List.of("restart public://test", "restart")) {
      Screen before = app.stack.peek();
      if (command.equals("restart")) {
        expect(app.command("home").equals("ok"));
        expect(app.launcher.isShown() && app.behind.away);
      }
      expect(app.command(command).equals("ok"));
      expect(!app.launcher.isShown() && !app.behind.away && !app.behind.locked);
      expect(app.stack.size() == 1 && app.stack.peek() != before && app.stack.peek().resumed);
    }

    // Both aliases target Main. Re-resolving after onResume would let the private alias win.
    var packages = Packages.of(app.vm);
    String hidden = pkg + ".private", visible = pkg + ".public";
    packages.enabled.put(hidden, 2);
    Screen top = app.stack.peek();
    shell.run("input keyevent HOME");
    onResume(top, () -> packages.enabled.put(hidden, 1));
    shell.run(start + "shared://test");
    expect(packages.enabled.get(hidden) == 1 && app.stack.peek() != top);
    expect(Intents.of(app.stack.peek().launched).component.equals(new Component(pkg, visible)));

    // A disabled alias must fail even though its target is still enabled.
    packages.enabled.put(hidden, 2);
    top = app.stack.peek();
    shell.run("input keyevent HOME");
    onResume(top, () -> packages.enabled.put(visible, 2));
    try { shell.run(start + "shared://test"); throw new AssertionError("started disabled alias"); }
    catch (IOException expected) { expect(expected.getMessage().contains("activity unavailable")); }
    expect(top.resumed && app.stack.peek() == top && app.pending.isEmpty());
  }

  private static String say(AdbShell shell, String line) throws IOException { return new String(shell.run(line), UTF_8); }

  /** A command whose answer is its exit status. */
  private static void exits(AdbShell shell, String line, int status, String out) throws IOException {
    try { shell.run(line); }
    catch (AdbTools.Exit e) {
      if (e.status != status || !Objects.equals(e.out, out)) throw new AssertionError(line + ": " + e.status + " " + e.out);
      return;
    }
    throw new AssertionError(line + " succeeded");
  }

  /** A grep that only the deadline or LEAVE ends. */
  private static void endless(AdbShell shell, String line, Runnable leave, String why) throws Exception {
    var ends = CompletableFuture.supplyAsync(() -> {
      try { return new String(shell.run(line), UTF_8); }
      catch (IOException e) { return e instanceof AdbTools.Exit x ? x.status + " " + x.getMessage() : e.toString(); }
    }, work -> {
      Thread t = new Thread(work);
      t.setDaemon(true);
      t.start();
    });
    Thread.sleep(200);
    leave.run();
    expect(ends.get(15, TimeUnit.SECONDS).equals("2 grep: " + why));
  }

  private static void tools() throws Exception {
    Apk apk = Apk.read(java.nio.file.Path.of("testapks/platform-fixture/platform-fixture.apk"));
    String pkg = apk.manifest().packageName(), pid = Long.toString(ProcessHandle.current().pid());
    Vm vm = new Vm(apk.files(), pkg);
    vm.framework.manifest = apk.manifest();
    vm.networkAllowed = vm.network = false;
    AdbSync storage = new AdbSync(vm);
    AdbShell shell = new AdbShell(vm, null, storage);
    shell.run("mkdir -p /sdcard/tools/folder");
    try (OutputStream out = vm.storage.create("/sdcard/tools/a")) { out.write("one\ntwo (2)\nThree\n".getBytes(UTF_8)); }
    for (String line : List.of("test -e /sdcard/tools/a", "[ -f /sdcard/tools/a ]", "test -s /sdcard/tools/a", "test -d /sdcard/tools/folder",
        "test ! -e /sdcard/tools/none", "test -w /sdcard", "test -w /data/local/tmp", "test -w /sdcard/tools/a", "test -x /sdcard/tools", "[ 10 -gt 9 ]", "test a != b", "test -n x")) expect(shell.run(line).length == 0);
    for (String line : List.of("test -e /sdcard/tools/none", "[ -d /sdcard/tools/a ]", "test", "test 1 -eq 2", "test -z x", "pidof other", "test -x /system/bin/su", "test -L /sdcard/tools/a",
        "grep four /sdcard/tools/a", "grep -q four /sdcard/tools/a")) exits(shell, line, 1, "");
    exits(shell, "grep -c four /sdcard/tools/a", 1, "0\n");
    for (String line : List.of("[ -e /sdcard/tools/a", "test -u /sdcard/tools/a", "test 1 -eq x", "grep '[' /sdcard/tools/a", "grep x /sdcard/none"))
      exits(shell, line, 2, null);
    expect(say(shell, "stat -c '%s %n %F %%' /sdcard/tools/a").equals("18 /sdcard/tools/a regular file %\n"));
    expect(say(shell, "stat -c %F /sdcard/tools/folder").equals("directory\n"));
    expect(say(shell, "head -n 1 /sdcard/tools/a").equals("one\n") && say(shell, "head -c 5 /sdcard/tools/a").equals("one\nt"));
    expect(say(shell, "head -2 /sdcard/tools/a").equals("one\ntwo (2)\n"));
    expect(say(shell, "grep '(2)' /sdcard/tools/a").equals("two (2)\n") && say(shell, "grep -E '^(one|two)' /sdcard/tools/a").equals("one\ntwo (2)\n"));
    expect(say(shell, "grep -ci 't' /sdcard/tools/a").equals("2\n") && say(shell, "grep -vF '(2)' /sdcard/tools/a").equals("one\nThree\n"));
    shell.run("mv /sdcard/tools/a /sdcard/tools/folder");
    try (OutputStream out = vm.storage.create("/sdcard/tools/deep")) { out.write("ab".repeat(100_000).getBytes(UTF_8)); }
    exits(shell, "grep -E '(a|b)*c' /sdcard/tools/deep", 2, null);
    // The time is for all lines together: no line of `short` takes long by itself.
    try (OutputStream out = vm.storage.create("/sdcard/tools/long")) { out.write(("a".repeat(40) + "x\n").getBytes(UTF_8)); }
    try (OutputStream out = vm.storage.create("/sdcard/tools/short")) { out.write(("a".repeat(20) + "\n").repeat(1_000_000).getBytes(UTF_8)); }
    for (String slow : List.of("grep -E '(.*a){20}$' /sdcard/tools/long", "grep -E '.*.*.*b' /sdcard/tools/short")) {
      System.setProperty("apksim.patternMs", "300");
      endless(shell, slow, () -> {}, "the search takes too long");
      System.clearProperty("apksim.patternMs");
      AdbShell left = new AdbShell(vm, null, storage); // and long before the 20 s, when adb has gone
      endless(left, slow, left::cancel, "stopped");
    }
    shell.run("mv -f -- /sdcard/tools/folder/a /data/local/tmp/b");
    expect(vm.storage.info("/sdcard/tools/folder/a") == null && say(shell, "stat -c %s /data/local/tmp/b").equals("18\n"));
    expect(say(shell, "ls /data/local/tmp").equals("b\n"));
    exits(shell, "stat -c %F /sdcard/tools /sdcard/none /data/local/tmp/b", 1,
        "directory\nstat: '/sdcard/none': No such file or directory\nregular file\n");
    // A file of the shell's stays one, under a name with no room for a suffix.
    String moved = "/sdcard/tools/" + "x".repeat(230);
    long time = Long.parseLong(say(shell, "stat -c %Y /data/local/tmp/b").strip());
    shell.run("touch /data/local/tmp/c");
    shell.run("mv /data/local/tmp/c " + moved);
    expect(vm.storage.getAttr(moved, "apksim.pushed") != null && Long.parseLong(say(shell, "stat -c %Y " + moved).strip()) >= time);
    for (String line : List.of("stat -c %q /data/local/tmp/b", "stat /data/local/tmp/b", "head /sdcard/none", "head /sdcard/tools",
        "mv /sdcard/none /sdcard/x", "mv /sdcard/tools /data/local/tmp", "test -e /data/private", "ps -o pid=,secret=", "ps -Z x",
        "pm query-activities --user 2", "pm query-activities -d content://a/b", "pm query-activities --unknown x y", "dumpsys battery")) {
      try { shell.run(line); throw new AssertionError(line); }
      catch (IOException expected) { }
    }
    expect(say(shell, "pidof " + pkg).equals(pid + "\n") && say(shell, "ps -A -o pid=,name=").equals(pid + " " + pkg + "\n"));
    expect(say(shell, "ps").lines().allMatch(line -> line.split(" +").length == 9) && say(shell, "ps -p " + pid + "," + pid + " -o PID -o ARGS").endsWith("\n" + pid + " " + pkg + "\n"));
    exits(shell, "ps -p 1 -o pid=", 1, "");
    String launcher = pkg + "/.Main", query = "cmd package query-activities ";
    expect(say(shell, query + "--brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER").matches(
        "1 activities found:\n  Activity #0:\n    priority=0 preferredOrder=0 match=0x[0-9a-f]+ specificIndex=-1 isDefault=false\n    "
            + java.util.regex.Pattern.quote(launcher) + "\n"));
    expect(say(shell, query + "--components " + pkg).equals(launcher + "\n"));
    expect(say(shell, query + "-n " + pkg + "/.Cycle").contains("name=" + pkg + ".Cycle\n"));
    expect(say(shell, query + "--brief other").equals("No activities found\n"));
    expect(say(shell, "cmd package resolve-activity --brief " + pkg).endsWith("\n" + launcher + "\n"));
    expect(say(shell, "pm resolve-activity --brief -a android.intent.action.VIEW -d https://example.com/").equals("No activity found\n"));
    Framework app = vm.framework;
    expect(say(shell, "dumpsys display").contains("real " + app.width + " x " + app.height + ", rotation 0, density " + app.dpi));
    expect(say(shell, "dumpsys meminfo " + pkg).matches("(?s).*TOTAL PSS: +[1-9][0-9]*\n"));
    expect(say(shell, "dumpsys gfxinfo other").equals("No process found for: other\n"));
    app.pace.turn(0, 4_000_000, true);
    app.pace.turn(8_000_000, 18_000_000, true);
    for (int i = 0; i < 2; i++) // a look leaves the frames for the next one
      expect(say(shell, "dumpsys gfxinfo " + pkg + " framestats").contains("Total frames rendered: 2\nJanky frames: 1 (50.00%)\n50th percentile: 10ms\n"));
    shell.run("dumpsys gfxinfo " + pkg + " reset");
    expect(say(shell, "dumpsys gfxinfo").contains("Total frames rendered: 0\n"));
    storage.close();
  }

  /** The exit packet alone answers a test, and a count of none is still on standard output. */
  private void statuses(Control control) throws Exception {
    open("shell,v2,raw:test -e /sdcard/none");
    expect(Arrays.equals(read("WRTE"), new byte[]{3, 1, 0, 0, 0, 1}));
    read("CLSE");
    // user_rotation turns the display only while auto-rotate is off.
    for (String auto : List.of("1", "0")) {
      open("shell,v2,raw:settings put system user_rotation 1");
      List<String> lines = new ArrayList<>(List.of("settings put system user_rotation 1", "", "settings get system accelerometer_rotation", auto));
      if (auto.equals("0")) lines.addAll(List.of("settings get system user_rotation", "1", "rotate 90", "ok"));
      for (int i = 0; i < lines.size(); i += 2) {
        Control.Request next = control.requests.poll(5, TimeUnit.SECONDS);
        expect(next != null && next.line().equals(lines.get(i)));
        next.answer().complete(lines.get(i + 1));
      }
      expect(Arrays.equals(read("WRTE"), new byte[]{3, 1, 0, 0, 0, 0}));
      read("CLSE");
    }
    open("shell,v2,raw:dumpsys gfxinfo");
    Control.Request frames = control.requests.poll(5, TimeUnit.SECONDS);
    expect(frames != null && frames.line().equals("gfxinfo"));
    frames.answer().complete("frames");
    expect(result(0).equals("frames\n") && control.requests.isEmpty());
    open("shell,v2,raw:touch /sdcard/empty");
    expect(Arrays.equals(read("WRTE"), new byte[]{3, 1, 0, 0, 0, 0}));
    read("CLSE");
    open("shell,v2,raw:grep -c x /sdcard/empty");
    expect(Arrays.equals(read("WRTE"), new byte[]{1, 2, 0, 0, 0}) && new String(read("WRTE"), UTF_8).equals("0\n"));
    expect(Arrays.equals(read("WRTE"), new byte[]{3, 1, 0, 0, 0, 1}));
    read("CLSE");
  }

  /** `--adb emulator`: the console of an emulator, whose commands are the instance's own. */
  private static void console(Vm vm, Control control) throws Exception {
    var token = java.nio.file.Files.createTempFile("console", ".token");
    System.setProperty("apksim.consoleTokenFile", token.toString());
    try (ServerSocket closed = new ServerSocket(0)) { System.setProperty("apksim.adbServerPort", "" + closed.getLocalPort()); }
    try (AdbServer server = AdbServer.emulator(vm, control); Socket socket = new Socket("127.0.0.1", server.port() - 1)) {
      expect(server.port() % 2 == 1 && server.port() > 5554 && server.port() < 5586);
      socket.setSoTimeout(5000);
      var in = new BufferedReader(new InputStreamReader(socket.getInputStream(), UTF_8));
      while (!in.readLine().startsWith("Android Console: type")) {}
      expect(in.readLine().equals("OK"));
      // What is sent, each command the instance is given with its answer, and the console's reply.
      for (String[] c : new String[][]{
          {"geo fix 2.35 48.85", "location 48.85 2.35", "ok", "OK"},
          {"geo fix 2.35 99", "location 99 2.35", "error: usage", "KO: usage"},
          {"geo fix here", "KO: usage: geo fix LONGITUDE LATITUDE"},
          {"finger touch 1", "biometrics", "enrolled", "OK"},
          {"finger touch 1", "biometrics", "enrolled; prompt showing: Pay", "biometrics match", "ok", "OK"},
          {"finger touch 2", "biometrics", "enrolled; prompt showing: Pay", "biometrics nomatch", "ok", "OK"},
          {"finger remove", "OK"},
          {"sms send 1 hi", "KO: unknown command, try 'help'"},
          {"kill", "quit adb emu kill", "ok", "OK: killing emulator, bye bye"}}) {
        socket.getOutputStream().write((c[0] + "\n").getBytes(UTF_8));
        for (int i = 1; i < c.length - 1; i += 2) {
          Control.Request next = control.requests.poll(5, TimeUnit.SECONDS);
          expect(next != null && next.line().equals(c[i]));
          next.answer().complete(c[i + 1]);
        }
        expect(in.readLine().equals(c[c.length - 1]));
      }
    } finally {
      java.nio.file.Files.delete(token);
    }
  }

  private static void launcher() throws Exception {
    var path = java.nio.file.Path.of("testapks/keyboard-fixture/keyboard-fixture.apk");
    Apk apk = Apk.read(path);
    String pkg = apk.manifest().packageName();
    Vm vm = new Vm(apk.files(), pkg);
    try (Database databases = vm.framework.database; GuestThreads threads = vm.threads) {
      vm.networkAllowed = vm.network = false;
      vm.resources.configure(path, "en-US");
      Framework app = vm.framework;
      app.manifest = apk.manifest();
      app.application(app.manifest.application());
      app.launch(app.manifest.activity(null));
      Screen first = app.stack.peek();
      AdbShell shell = new AdbShell(vm, null);
      for (String command : List.of("am start -W " + pkg, "monkey -p " + pkg + " 1")) {
        shell.run("input keyevent HOME");
        expect(app.behind.away);
        shell.run(command);
        expect(!app.behind.away && app.stack.size() == 1 && app.stack.peek() == first && first.resumed);
      }
      expect(say(shell, "monkey -p " + pkg + " -c android.intent.category.LAUNCHER 1").contains("Events injected: 1"));
      expect(say(shell, "monkey -p " + pkg + " -c android.intent.category.LEANBACK_LAUNCHER 1").contains("No activities found"));
      int width = app.width, height = app.height;
      for (int turn : new int[]{1, 3, 2, 0, 0}) {
        expect(DisplayControls.command(app, "rotate", Integer.toString(turn * 90)).equals("ok"));
        expect(AdbShell.dump(app).contains("<hierarchy rotation=\"" + turn + "\">"));
        expect(app.rotation == turn && app.width == (turn % 2 == 0 ? width : height) && app.height == (turn % 2 == 0 ? height : width));
      }
      say(shell, "settings put system accelerometer_rotation 0"); // a served tab's shell
      say(shell, "settings put system user_rotation 1");
      expect(app.rotation == 1);
      say(shell, "settings put system user_rotation 0");
      expect(app.rotation == 0);
      // A row that is gone counts as 0 (DisplayRotation.updateSettings): upright, and auto-rotate off.
      say(shell, "settings put system user_rotation 1");
      say(shell, "settings delete system user_rotation");
      expect(app.rotation == 0 && say(shell, "settings get system user_rotation").equals("null\n"));
      say(shell, "settings put system accelerometer_rotation 1");
      say(shell, "settings put system user_rotation 3");
      expect(app.rotation == 0);
      say(shell, "settings delete system accelerometer_rotation");
      expect(app.rotation == 3 && say(shell, "settings get system accelerometer_rotation").equals("null\n"));
      for (int from : new int[]{1, 3}) { // upright from either side, not upside down
        DisplayControls.command(app, "rotate", Integer.toString(from * 90));
        DisplayControls.command(app, "rotate", "portrait");
        expect(app.rotation == 0);
      }
      DisplayControls.device(app, "tablet");
      for (String to : List.of("portrait", "landscape")) DisplayControls.command(app, "rotate", to);
      expect(app.rotation == 0 && app.width > app.height);
      DisplayControls.device(app, "phone");
      expect(DisplayControls.command(app, "rotate", "45").startsWith("error:"));
      links(app, shell);
    }
  }

  public static void main(String[] args) throws Exception {
    settings();
    radios();
    launcher();
    commands();
    tools();
    Vm vm = new Vm(List.of(), "dev.apksim.fixture");
    vm.network = false;
    scratch(vm);
    var shell = new AdbShell(vm, null);
    expect(new String(shell.run("dumpsys window"), UTF_8).equals("mCurrentFocus=null\n"));
    expect(new String(shell.run("dumpsys activity activities"), UTF_8).equals("mResumedActivity: null\n"));
    new Main.Environment(false, 1, 1, null, List.of("light 345", "proximity near"), List.of(), List.of()).apply(vm);
    expect(new String(shell.run("pm list features"), UTF_8).contains("feature:android.hardware.bluetooth_le\n"));
    AdbTests.configure(vm, java.nio.file.Path.of("unused"), "en-US", "phone", "ask", List.of());
    runnerBluetooth(vm, "on");
    shell.run("svc bluetooth disable");
    runnerBluetooth(vm, "off");
    expect(new String(shell.run("dumpsys bluetooth_manager"), UTF_8).startsWith("off (STATE_OFF"));
    shell.run("cmd bluetooth_manager enable");
    runnerBluetooth(vm, "on");
    expect(new String(shell.run("apksim bluetooth"), UTF_8).startsWith("on (STATE_ON"));
    expect(new String(shell.run("apksim ble"), UTF_8).contains("scans=0"));
    String readings = new String(shell.run("apksim sensor list"), UTF_8);
    expect(readings.contains("light: 345.00") && readings.contains("proximity: 0.00"));
    expect(new String(shell.run("apksim location 10 20"), UTF_8).equals("ok\n"));
    expect(new String(shell.run("apksim location"), UTF_8).equals("10.000000, 20.000000\n"));
    expect(new String(shell.run("apksim location none"), UTF_8).equals("ok\n"));
    try (Control control = new Control(-1, null); AdbServer server = AdbServer.listen(0, vm, control);
         Socket socket = new Socket("127.0.0.1", server.port())) {
      AdbTest adb = new AdbTest(socket);
      adb.shell(control);
      adb.statuses(control);
      adb.sync(vm.storage);
      adb.forward(vm);
      console(vm, control);
    }
    System.out.println("ART adb passed");
  }
}
