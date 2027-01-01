import java.io.*;
import java.lang.reflect.*;
import java.net.Socket;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.TimeUnit;
import javax.xml.parsers.DocumentBuilderFactory;
import kotlin.Unit;
import kotlin.coroutines.EmptyCoroutineContext;
import kotlinx.coroutines.BuildersKt;
import maestro.*;
import maestro.orchestra.*;
import maestro.orchestra.yaml.YamlCommandReader;
import maestro.utils.NoopInsights;
import okio.Buffer;
import okio.Sink;
import static java.nio.charset.StandardCharsets.UTF_8;

/** Source-launched with the local Maestro 2.2.0 jars. Orchestra parses and executes the flow.
 * A proxy can implement Kotlin's mangled waitForAppToSettle method, which Java source cannot name. */
final class ArtMaestro implements InvocationHandler {
  private final String launcher, apk, pkg;
  private final Path home;
  private volatile Process worker;
  private Socket socket;
  private BufferedReader in;
  private PrintWriter out;
  private String permissions = "ask";
  private boolean away, fresh, coldLaunch;
  private static final int WIDTH = 822, HEIGHT = 1782; // ART phone

  ArtMaestro(String launcher, String apk, String pkg, Path home) {
    this.launcher = launcher;
    this.apk = apk;
    this.pkg = pkg;
    this.home = home;
  }

  private void start(Map<?, ?> extras) throws Exception {
    if (worker != null) {
      if (!extras.isEmpty()) throw new UnsupportedOperationException("launch arguments require a cold launch");
      command("resume");
      away = false;
      return;
    }
    String token = UUID.randomUUID().toString();
    Path auth = Files.writeString(Files.createTempFile(home, "control-", ".token"), token);
    ProcessBuilder process = new ProcessBuilder(launcher, "--engine", "art", "--headless", "--no-network", "--soft-keyboard",
        "--timeout", "600", "--data-slots", "maestro", "--permissions", permissions, "--control", "auto", "--control-token-file", auth.toString());
    if (fresh) process.command().add("--fresh");
    for (var entry : extras.entrySet()) {
      if (!(entry.getValue() instanceof Boolean)) throw new UnsupportedOperationException("ART supports boolean launch arguments");
      process.command().addAll(List.of("--ez", entry.getKey().toString(), entry.getValue().toString()));
    }
    process.command().add(apk);
    process.environment().put("APKSIM_HOME", home.toString());
    process.environment().put("APKSIM_STANDBY", "0");
    process.environment().put("APKSIM_NO_TRAIN", "1");
    worker = process.inheritIO().start();
    Path file = home.resolve("tmp").resolve(Long.toString(worker.pid())).resolve("control.port");
    for (int i = 0; !Files.exists(file) || Files.size(file) == 0; i++) {
      if (!worker.isAlive() || i == 600) throw new IOException("ART startup failed");
      Thread.sleep(50);
    }
    socket = new Socket("127.0.0.1", Integer.parseInt(Files.readString(file).strip()));
    socket.setSoTimeout(60000);
    in = new BufferedReader(new InputStreamReader(socket.getInputStream(), UTF_8));
    out = new PrintWriter(socket.getOutputStream(), true, UTF_8);
    out.println("auth " + token);
    if (!"ok".equals(in.readLine())) throw new IOException("ART control authentication failed");
    Files.delete(auth);
    fresh = false;
    if (!pkg.equals(command("package"))) throw new IOException("flow appId differs from APK package");
    away = false;
  }

  private void stop() throws Exception {
    if (worker == null) return;
    try {
      // The slot is committed on an orderly ART shutdown. Never let a crash look like a stopApp.
      if (socket != null && worker.isAlive()) command("quit");
      if (!worker.waitFor(15, TimeUnit.SECONDS) || worker.exitValue() != 0)
        throw new IOException("ART failed to stop cleanly");
    } finally {
      if (worker.isAlive()) worker.destroyForcibly().waitFor();
      worker = null;
      if (socket != null) socket.close();
      socket = null;
    }
  }

  private String command(String line) throws IOException {
    if (worker == null || !worker.isAlive()) throw new IOException("ART is not running");
    if (line.contains("\r") || line.contains("\n") || line.length() > 65520) throw new IOException("invalid control line");
    for (int retries = 0; ; retries++) {
      out.println("checked " + line);
      String reply = in.readLine();
      if (reply == null) throw new EOFException("ART exited during test");
      if (reply.startsWith("ok ")) return reply.substring(3);
      // Control.restarted answers only dispatched requests. The old guest received
      // its input already. Only a read needs a new answer from the replacement.
      if (reply.equals("failed error: app restarted")) {
        away = false; // The replacement starts in front even when Home triggered the exit.
        switch (line) {
          case "home", "resume", "keyboard hide" -> { return ""; }
          case "package", "redraw", "uiautomator dump", "screencap -p", "keyboard status" -> {
            if (retries == 0) continue;
          }
          default -> {
            if (line.equals("back") || line.startsWith("tap ") || line.startsWith("swipe ") ||
                line.startsWith("key ") || line.startsWith("type64 ") || line.startsWith("open ")) return "";
          }
        }
      }
      throw new IOException(reply);
    }
  }

  private TreeNode tree() throws Exception {
    if (worker == null || away) return new TreeNode();
    var factory = DocumentBuilderFactory.newInstance();
    factory.setFeature("http://apache.org/xml/features/disallow-doctype-decl", true);
    String xml = command("uiautomator dump");
    return node(factory.newDocumentBuilder().parse(new ByteArrayInputStream(xml.getBytes(UTF_8))).getDocumentElement());
  }

  private TreeNode node(org.w3c.dom.Element element) {
    Map<String, String> values = new LinkedHashMap<>();
    var attrs = element.getAttributes();
    for (int i = 0; i < attrs.getLength(); i++) {
      var attr = attrs.item(i);
      values.put(attr.getNodeName().equals("content-desc") ? "accessibilityText" : attr.getNodeName(), attr.getNodeValue());
    }
    List<TreeNode> children = new ArrayList<>();
    for (var child = element.getFirstChild(); child != null; child = child.getNextSibling())
      if (child instanceof org.w3c.dom.Element item) children.add(node(item));
    return new TreeNode(values, children, Boolean.valueOf(values.get("clickable")), Boolean.valueOf(values.get("enabled")),
        Boolean.valueOf(values.get("focused")), Boolean.valueOf(values.get("checked")), Boolean.valueOf(values.get("selected")));
  }

  private boolean settle(long ms) throws Exception {
    if (worker == null || away) return true;
    long end = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(ms);
    String last = command("redraw");
    do {
      Thread.sleep(75);
      String now = command("redraw");
      if (now.equals(last)) return true;
      last = now;
    } while (System.nanoTime() < end);
    return false;
  }

  private String xy(Point p) { return p.getX() + " " + p.getY(); }

  private void swipe(Object[] a) throws IOException {
    boolean from = a[0] instanceof Point;
    Point start = from ? (Point) a[0] : new Point(WIDTH / 2, HEIGHT / 2);
    Object target = a[from ? 1 : 0];
    Point end;
    if (target instanceof Point point) end = point;
    else {
      int x = start.getX(), y = start.getY();
      end = switch ((SwipeDirection) target) {
        case UP -> new Point(x, HEIGHT / 10);
        case DOWN -> new Point(x, HEIGHT * 9 / 10);
        case LEFT -> new Point(WIDTH / 10, y);
        case RIGHT -> new Point(WIDTH * 9 / 10, y);
      };
    }
    command("swipe " + xy(start) + " " + xy(end) + " " + a[a.length - 1]);
  }

  private void key(Object code) throws IOException {
    if ((worker == null || away) && (code == KeyCode.HOME || code == KeyCode.BACK)) return;
    switch ((KeyCode) code) {
      case HOME -> { away = true; command("home"); }
      case BACK -> command("back");
      case BACKSPACE -> command("key DEL");
      case REMOTE_LEFT, REMOTE_RIGHT, REMOTE_UP, REMOTE_DOWN, REMOTE_CENTER -> command("key " + code.toString().replace("REMOTE_", "DPAD_"));
      default -> command("key " + code);
    }
  }

  @Override public Object invoke(Object proxy, Method method, Object[] a) throws Throwable {
    String verb = method.getName();
    if (verb.startsWith("waitForAppToSettle-")) {
      settle(a[2] == null ? 2000 : (Integer) a[2]);
      return tree();
    }
    switch (verb) {
      case "name", "toString" -> { return "apksim ART"; }
      case "equals" -> { return proxy == a[0]; }
      case "hashCode" -> { return System.identityHashCode(proxy); }
      case "open" -> start(Map.of());
      case "close" -> stop();
      case "deviceInfo" -> { return new DeviceInfo(Platform.ANDROID, WIDTH, HEIGHT, WIDTH, HEIGHT); }
      case "isShutdown" -> { return worker != null && !worker.isAlive(); }
      case "isUnicodeInputSupported" -> { return true; }
      case "capabilities" -> { return List.of(); }
      case "launchApp", "stopApp", "killApp", "clearAppState", "setPermissions" -> {
        if (!pkg.equals(a[0])) throw new UnsupportedOperationException("ART supports only the flow's app");
        if (verb.equals("launchApp")) start((Map<?, ?>) a[1]);
        else if (verb.equals("setPermissions")) {
          Map<?, ?> values = (Map<?, ?>) a[1];
          if (values.isEmpty()) return null;
          if (values.size() != 1 || !values.containsKey("all")) throw new UnsupportedOperationException("ART needs a single all permission policy");
          String policy = switch (values.get("all").toString()) {
            case "allow" -> "grant";
            case "deny" -> "deny";
            case "unset" -> "ask";
            default -> throw new UnsupportedOperationException("unknown permission policy");
          };
          if (worker != null && !coldLaunch && !policy.equals(permissions)) throw new UnsupportedOperationException("permissions require a cold launch");
          permissions = policy;
        } else {
          stop();
          if (verb.equals("clearAppState")) { fresh = true; permissions = "ask"; }
        }
      }
      case "contentDescriptor" -> { return tree(); }
      case "waitUntilScreenIsStatic" -> { return settle((Long) a[0]); }
      case "tap" -> command("tap " + xy((Point) a[0]));
      case "longPress" -> command("swipe " + xy((Point) a[0]) + " " + xy((Point) a[0]) + " 750");
      case "scrollVertical" -> swipe(new Object[]{SwipeDirection.UP, 300});
      case "swipe" -> swipe(a);
      case "pressKey" -> key(a[0]);
      case "backPress" -> key(KeyCode.BACK);
      case "inputText" -> command("type64 " + Base64.getEncoder().encodeToString(a[0].toString().getBytes(UTF_8)));
      case "eraseText" -> {
        int count = (int) a[0];
        while (count > 0) { command("key DEL " + Math.min(count, 999)); count -= 999; }
      }
      case "isKeyboardVisible" -> { return command("keyboard status").contains(", showing"); }
      case "hideKeyboard" -> command("keyboard hide");
      case "openLink" -> {
        if (Boolean.TRUE.equals(a[3])) throw new UnsupportedOperationException("ART has no browser");
        if (worker == null || away) start(Map.of());
        command("open " + a[0]);
      }
      case "takeScreenshot" -> {
        byte[] png = Base64.getDecoder().decode(command("screencap -p"));
        ((Sink) a[0]).write(new Buffer().write(png), png.length);
      }
      default -> {
        if (method.isDefault()) return InvocationHandler.invokeDefault(proxy, method, a);
        throw new UnsupportedOperationException("ART does not support Maestro " + verb);
      }
    }
    return null;
  }

  public static void main(String[] args) throws Exception {
    var commands = YamlCommandReader.INSTANCE.readCommands(Path.of(args[2]));
    String pkg = YamlCommandReader.INSTANCE.getConfig(commands).getAppId();
    var device = new ArtMaestro(args[0], args[1], pkg, Path.of(args[3]));
    Driver driver = (Driver) Proxy.newProxyInstance(Driver.class.getClassLoader(), new Class<?>[]{Driver.class}, device);
    Runtime.getRuntime().addShutdownHook(new Thread(() -> {
      Process worker = device.worker;
      if (worker != null) worker.destroyForcibly();
    }, "apksim-maestro-shutdown"));
    boolean success;
    try (Maestro maestro = new Maestro(driver)) {
      // launchApp sets permissions before its stopApp. Avoid running Application.onCreate twice on an initial launch.
      var first = commands.stream().filter(cmd -> cmd.getApplyConfigurationCommand() == null).findFirst().orElseThrow();
      if (first.getLaunchAppCommand() == null) driver.open();
      var orchestra = new Orchestra(maestro, Path.of("."), 17000L, 7000L, null, NoopInsights.INSTANCE,
          flow -> Unit.INSTANCE, (i, cmd) -> {
            var launch = cmd.getLaunchAppCommand();
            device.coldLaunch = launch != null && !Boolean.FALSE.equals(launch.getStopApp());
            System.out.println(cmd.description());
            return Unit.INSTANCE;
          },
          (i, cmd) -> Unit.INSTANCE,
          (i, cmd, failure) -> { failure.printStackTrace(); return Orchestra.ErrorResolution.FAIL; },
          (i, cmd) -> Unit.INSTANCE, (i, cmd) -> Unit.INSTANCE, cmd -> Unit.INSTANCE,
          (cmd, metadata) -> Unit.INSTANCE, (cmd, defects, image) -> Unit.INSTANCE, null, null, new DefaultFlowController());
      success = BuildersKt.runBlocking(EmptyCoroutineContext.INSTANCE, (scope, continuation) -> orchestra.runFlow(commands, continuation));
    } finally { device.stop(); }
    if (!success) System.exit(1);
    System.out.println("ART Maestro flow passed");
  }
}
