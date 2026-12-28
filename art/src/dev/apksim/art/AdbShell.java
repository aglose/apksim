package dev.apksim.art;

import dev.apksim.ArtManifest;
import java.io.*;
import java.util.*;
import java.util.concurrent.*;
import static java.nio.charset.StandardCharsets.UTF_8;

/** Shell verbs are guest operations, never passed to a host shell. One instance per adb stream. */
final class AdbShell {
  private final Framework app;
  private final Control control;
  private final String pkg;
  private Control.Request pending;
  volatile Process instrumentation;
  volatile boolean closed;

  void cancel() {
    closed = true;
    Process process = instrumentation;
    if (process != null) process.destroyForcibly();
  }

  AdbShell(Vm vm, Control control) {
    app = vm.framework;
    this.control = control;
    pkg = app.context.pkg;
  }

  // Main waits for this when a command ends the app. Release it after the last reply is on the wire.
  void sent() {
    if (pending != null) pending.sent().countDown();
  }

  private String command(String line) throws IOException {
    // UiAutomation invokes the same parser from the guest main thread. Do not wait on ourselves.
    if (control == null) {
      if (line.equals("screencap -p")) return capture(app);
      if (line.equals("uiautomator dump") || line.equals("uiautomator dump --compressed")) return dump(app, line.endsWith("--compressed"));
      if (line.startsWith("am start -n ")) return start(app, line.substring(12));
      if (line.equals("ping")) return "pong";
      if (line.equals("package")) return pkg;
      if (line.equals("bluetooth") || line.startsWith("bluetooth ")) return Commands.device(app.vm, "bluetooth", line.substring(9).trim());
      if (line.equals("ble") || line.startsWith("ble ")) return Bluetooth.ble(app.vm, line.substring(3).trim());
      if (line.equals("sensor") || line.startsWith("sensor ")) return Commands.device(app.vm, "sensor", line.substring(6).trim());
      if (line.equals("location") || line.startsWith("location ")) return Commands.device(app.vm, "location", line.substring(8).trim());
      if (line.equals("network") || line.startsWith("network ")) {
        // A shell round trip lets registration and radio callbacks run on the guest main looper.
        // The test is waiting off-thread. Drain only work due now, without waiting on the control socket.
        InstrumentationApi.idle(app.vm);
        String reply = Commands.device(app.vm, "network", line.substring(7).trim());
        InstrumentationApi.idle(app.vm);
        return reply;
      }
      if (line.startsWith("permission ")) return app.prompts.command(line.substring(11));
      String result = app.command(line);
      if (result.startsWith("error:")) throw new IOException(result);
      return result;
    }
    sent();
    pending = new Control.Request(line);
    try {
      if (!control.requests.offer(pending)) throw new IOException("control queue full");
      String result = pending.answer().get(60, TimeUnit.SECONDS);
      if (result.startsWith("error:")) throw new IOException(result.substring(6).strip());
      return result;
    } catch (InterruptedException | ExecutionException | TimeoutException e) {
      control.requests.remove(pending);
      throw new IOException("control request failed");
    }
  }

  static List<String> words(String line) throws IOException {
    List<String> out = new ArrayList<>();
    StringBuilder token = new StringBuilder();
    char quote = 0;
    boolean started = false;
    for (int i = 0; i < line.length(); i++) {
      char ch = line.charAt(i);
      if (ch == '\\' && quote != '\'') {
        if (++i >= line.length()) throw new IOException("missing escaped character");
        token.append(line.charAt(i));
      } else if (quote != 0) {
        if (ch == quote) quote = 0;
        else token.append(ch);
      } else if (ch == '\'' || ch == '"') quote = ch;
      else if (Character.isWhitespace(ch)) {
        if (started) out.add(token.toString());
        started = false;
        token.setLength(0);
        continue;
      } else if (";|&<>\u0060".indexOf(ch) >= 0) throw new IOException("shell operators unsupported");
      else token.append(ch);
      started = true;
    }
    if (quote != 0) throw new IOException("unterminated quote");
    if (started) out.add(token.toString());
    return out;
  }

  byte[] run(String line) throws IOException { return run(line, null, null); }

  byte[] run(String line, InputStream stdin, OutputStream stdout) throws IOException {
    List<String> a = words(line);
    if (a.size() >= 2 && a.get(0).equals("cmd") && a.get(1).equals("package")) {
      a.remove(0);
      a.set(0, "pm");
    }
    // Only a real adb stream can install or execute a test APK. Guest UiAutomation has no transport.
    if (control != null && stdout != null && a.size() >= 2 &&
        (a.get(0).equals("pm") && Set.of("install", "uninstall").contains(a.get(1))
          || a.get(0).equals("am") && a.get(1).equals("instrument")))
      return AdbTests.of(app.vm).execute(a.get(1), a.subList(2, a.size()), stdin, stdout, this).getBytes(UTF_8);
    int n = a.size();
    if (n == 0) throw new IOException("interactive shell unsupported");
    String cmd = a.get(0);
    if (cmd.equals("screencap") && (n == 2 || n == 3) && a.get(1).equals("-p")) {
      byte[] png = Base64.getDecoder().decode(command("screencap -p"));
      if (n == 2) return png;
      save(a.get(2), png);
      return new byte[0];
    }
    if (cmd.equals("uiautomator") && n >= 2 && a.get(1).equals("dump")) {
      boolean compressed = n > 2 && a.get(2).equals("--compressed");
      int file = compressed ? 3 : 2;
      if (n > file + 1) throw new IOException("usage: uiautomator dump [--compressed] [FILE]");
      String path = n > file ? a.get(file) : "/sdcard/window_dump.xml";
      if (path.startsWith("--")) throw new IOException("unsupported dump option");
      String xml = command(compressed ? "uiautomator dump --compressed" : "uiautomator dump");
      String status = "UI hierchary dumped to: " + path + "\n";
      if (path.equals("/dev/tty") || path.equals("-")) return (xml + status).getBytes(UTF_8);
      save(path, xml.getBytes(UTF_8));
      return status.getBytes(UTF_8);
    }
    if (cmd.equals("cat") && n == 2) {
      String path = AdbSync.shared(a.get(1));
      GuestFiles.Info info = app.vm.storage.info(path);
      if (info == null || info.folder() || info.size() > 8 << 20) throw new IOException("expected shared file up to 8 MiB");
      try (InputStream in = app.vm.storage.open(path)) { return in.readNBytes(8 << 20); }
    }
    if (cmd.equals("settings")) {
      if (control == null) return DeviceSettings.shell(app.vm, a).getBytes(UTF_8);
      String result = command("settings " + line.stripLeading().substring("settings".length()).stripLeading());
      return (a.size() > 1 && a.get(1).equals("get") ? result + "\n" : result).getBytes(UTF_8);
    }
    return text(a).getBytes(UTF_8);
  }

  private void save(String path, byte[] data) throws IOException {
    try (OutputStream out = app.vm.storage.create(AdbSync.shared(path))) { out.write(data); }
  }

  private String text(List<String> a) throws IOException {
    int n = a.size();
    String verb = n > 1 ? a.get(1) : "";
    String args = n > 2 ? String.join(" ", a.subList(2, n)) : "";
    switch (a.get(0)) {
      case "apksim" -> {
        // No command with a host path, and no implicit access to future control verbs.
        switch (verb) {
          case "ping", "quit", "device", "sensor", "bluetooth", "ble", "location", "network", "locale", "rotate", "appearance", "fontscale", "config", "display", "frames", "fps", "ui", "settle", "type64", "package", "stats", "activity", "stack", "nodes", "viewtree", "insets", "redraw",
              "tap", "tap-text", "swipe", "drag", "touch", "pinch", "wheel", "hover", "key", "type",
              "keyboard", "permission", "back", "backgesture", "home", "resume", "recreate", "process-death",
              "open", "logcat" -> { return command(String.join(" ", a.subList(1, n))) + "\n"; }
          default -> throw new IOException("unsupported adb control command");
        }
      }
      case "getprop" -> {
        if (n > 3) break;
        String device = "apksim_" + app.profile.kind();
        Map<String, String> props = new TreeMap<>(Map.of("ro.product.name", "apksim", "ro.product.model", device,
            "ro.product.device", device, "ro.build.version.sdk", Integer.toString(ArtManifest.DEVICE_SDK),
            "ro.build.version.release", "17", "ro.product.cpu.abi", "arm64-v8a", "ro.product.cpu.abilist", "arm64-v8a",
            "ro.product.cpu.abilist64", "arm64-v8a", "ro.sf.lcd_density", Integer.toString(app.dpi), "sys.boot_completed", "1"));
        props.put("apksim.package", pkg);
        if (n > 1) return props.getOrDefault(verb, args) + "\n";
        StringBuilder out = new StringBuilder();
        props.forEach((key, value) -> out.append("[").append(key).append("]: [").append(value).append("]\n"));
        return out.toString();
      }
      case "svc", "cmd" -> {
        if (a.get(0).equals("cmd") && verb.equals("connectivity") && (args.equals("airplane-mode enable") || args.equals("airplane-mode disable"))) {
          command(args.endsWith("enable") ? "network offline" : "network airplane-off");
          return "";
        }
        String expected = a.get(0).equals("svc") ? "bluetooth" : "bluetooth_manager";
        if (n != 3 || !verb.equals(expected) || !(args.equals("enable") || args.equals("disable"))) break;
        command(args.equals("enable") ? "bluetooth on" : "bluetooth off");
        return "";
      }
      case "pm" -> {
        if (verb.equals("list") && n == 3 && args.equals("instrumentation")) return AdbTests.of(app.vm).list();
        if (n == 3 && verb.equals("list") && args.equals("features")) {
          StringBuilder out = new StringBuilder();
          for (String feature : new TreeSet<>(Packages.features(app.vm))) out.append("feature:").append(feature).append('\n');
          return out.toString();
        }
        if (verb.equals("path") && n == 3 && args.equals(pkg)) return "package:" + app.context.sourceDir() + "\n";
        if (verb.equals("list") && n >= 3 && a.get(2).equals("packages")) {
          boolean file = false;
          String filter = "";
          for (int i = 3; i < n; i++) {
            String item = a.get(i);
            if (item.equals("--user") && i + 1 < n && a.get(i + 1).equals("0")) { i++; continue; }
            if (item.equals("-f")) file = true;
            else if (item.equals("-3")) continue;
            else if (item.startsWith("-") || !filter.isEmpty()) throw new IOException("unsupported pm option");
            else filter = item;
          }
          String answer = pkg.contains(filter) ? "package:" + (file ? app.context.sourceDir() + "=" : "") + pkg + "\n" : "";
          String test = AdbTests.of(app.vm).packageName();
          if (test != null && test.contains(filter)) answer += "package:" + (file ? "/data/app/" + test + "/base.apk=" : "") + test + "\n";
          return answer;
        }
      }
      case "wm" -> {
        if (n == 2 && verb.equals("size")) return "Physical size: " + app.width + "x" + app.height + "\n";
        if (n == 2 && verb.equals("density")) return "Physical density: " + app.dpi + "\n";
      }
      case "input" -> {
        if (verb.equals("text") && n >= 3) command("type " + args.replace("%s", " "));
        else if (verb.equals("tap") || verb.equals("swipe")) command(verb + " " + args);
        else if (verb.equals("keyevent") && n == 3) {
          String name = args.matches("[0-9]+") ? Keys.keyCodeToString(Integer.parseInt(args)) : args;
          command(name.equals("HOME") || name.equals("KEYCODE_HOME") ? "home" : "key " + name);
        } else break;
        return "";
      }
      case "am" -> {
        if (verb.equals("start")) {
          String target = null, action = null;
          for (int i = 2; i < n; i++) {
            String option = a.get(i);
            if (option.equals("-W")) continue;
            if (++i == n) throw new IOException("missing activity argument");
            String value = a.get(i);
            if (option.equals("-a") && value.equals("android.intent.action.VIEW")) action = value;
            else if (option.equals("-d") && target == null) target = "open " + value;
            else if (option.equals("-n") && target == null) target = "am start -n " + value;
            else throw new IOException("unsupported am start argument");
          }
          if (target == null || action != null && !target.startsWith("open ")) break;
          command(target);
          return "Starting: " + target + "\nStatus: ok\nActivity: " + pkg + "/" + command("activity") + "\n";
        }
      }
      case "dumpsys" -> {
        // The default process's only, as on the default engine; `apksim jobs` lists every process's.
        if (verb.equals("jobscheduler") && n == 2) return Jobs.of(app.vm).dumpsys();
        if (verb.equals("bluetooth_manager") && n == 2) return command("bluetooth") + "\n";
        if (verb.equals("activity") && (n == 2 || args.equals("activities") || args.equals("top")))
          return "mResumedActivity: ActivityRecord{u0 " + pkg + "/" + command("activity") + "}\n";
        if (verb.equals("window") && (n == 2 || args.equals("windows")))
          return "mCurrentFocus=Window{u0 " + pkg + "/" + command("activity") + "}\n";
        if (verb.equals("package") && args.equals(pkg) && app.manifest != null)
          return "Package [" + pkg + "]\n  versionCode=" + app.manifest.longVersionCode()
              + " targetSdk=" + app.manifest.targetSdk() + "\n  versionName=" + app.manifest.versionName() + "\n";
      }
      case "ls" -> {
        if (n != 2) break;
        String[] names = app.vm.storage.children(AdbSync.shared(verb));
        if (names == null) throw new IOException("not a directory");
        return names.length == 0 ? "" : String.join("\n", names) + "\n";
      }
      case "rm" -> {
        if (n != 2) break;
        String path = AdbSync.shared(verb);
        GuestFiles.Info info = app.vm.storage.info(path);
        if (info == null || info.folder() || !app.vm.storage.remove(path)) throw new IOException("cannot remove file");
        return "";
      }
    }
    throw new IOException("unsupported shell command or arguments: " + a.get(0));
  }

  // Called only on the guest main thread, as control requests.
  static String start(Framework app, String component) {
    String pkg = app.context.pkg;
    if (!component.startsWith(pkg + "/") || app.manifest == null) return "error: unknown package";
    String name = component.substring(pkg.length() + 1);
    if (name.startsWith(".")) name = pkg + name;
    ArtManifest.Info info = app.manifest.component(false, name);
    if (info == null || !info.exported() || !info.enabled() || info.attribute("permission") != null)
      return "error: activity unavailable";
    Vm.Obj intent = Intents.explicit(pkg, name);
    Intents.of(intent).flags = 0x10000000;
    if (app.behind.away) app.behind.back();
    Launches.start(app.vm, null, intent, -1);
    app.tick();
    return "ok";
  }

  static String capture(Framework app) throws IOException {
    app.tick();
    if (app.stack.isEmpty()) throw new IOException("no activity");
    var image = app.render();
    var bytes = new ByteArrayOutputStream();
    try (var out = new javax.imageio.stream.MemoryCacheImageOutputStream(bytes)) {
      if (!javax.imageio.ImageIO.write(image, "png", out)) throw new IOException("No PNG writer");
    } finally { Scratch.done(image); }
    return Base64.getEncoder().encodeToString(bytes.toByteArray());
  }

  static String dump(Framework app) { return dump(app, false); }

  static String dump(Framework app, boolean compressed) {
    app.tick();
    if (app.behind.away) return "error: app in background: home";
    StringBuilder xml = new StringBuilder("<?xml version='1.0' encoding='UTF-8' standalone='yes' ?><hierarchy rotation=\"0\">");
    int index = 0;
    for (Win window : app.windows.read()) index = widget(xml, window.root, index, compressed);
    return xml.append("</hierarchy>").toString();
  }

  // Virtual children and real views have different parents. Keep both trees in reading order.
  private static int widget(StringBuilder xml, Widget w, int index, boolean compressed) {
    if (w.visibility != 0 || compressed && w.accessibility == 4) return index;
    Object provider = AccessNodes.provider(w.vm, w.peer, w.accessibilityDelegate);
    boolean include = !compressed || w.included() || provider != null;
    if (include) {
      Vm.Obj info = (Vm.Obj) w.vm.call(w.peer, "createAccessibilityNodeInfo", "()" + AccessNodes.INFO);
      include = info != null && node(xml, w, provider, -1, index, info);
    }
    int child = include ? 0 : index;
    if (provider != null) {
      var seen = new HashSet<Integer>();
      seen.add(-1);
      child = virtual(xml, w, provider, -1, child, seen);
    }
    for (View v : w instanceof Group g ? g.order() : w.children) child = widget(xml, (Widget) v, child, compressed);
    if (include) xml.append("</node>");
    return include ? index + 1 : child;
  }

  private static int virtual(StringBuilder xml, Widget w, Object provider, int id, int index, Set<Integer> seen) {
    Vm.Obj info = (Vm.Obj) w.vm.call(provider, "createAccessibilityNodeInfo", "(I)" + AccessNodes.INFO, id);
    if (info == null) return index;
    boolean include = id != -1 && node(xml, w, provider, id, index, info);
    int child = include ? 0 : index;
    for (Object item : new ArrayList<>(AccessNodes.children(info)))
      if (item instanceof Integer next && seen.add(next)) child = virtual(xml, w, provider, next, child, seen);
    if (include) xml.append("</node>");
    return include ? index + 1 : child;
  }

  private static boolean node(StringBuilder xml, Widget w, Object provider, int id, int index, Vm.Obj info) {
    AccessNodes.Node n = AccessNodes.node(w.vm, w.peer, provider, id, info);
    if (!n.visible()) return false;
    var b = n.bounds();
    xml.append("<node");
    attr(xml, "index", index);
    attr(xml, "text", n.password() ? "" : n.text());
    attr(xml, "resource-id", n.resource());
    attr(xml, "class", Framework.text(Beans.value(info, "className", "Ljava/lang/CharSequence;")));
    attr(xml, "package", w.vm.framework.context.pkg);
    attr(xml, "content-desc", n.password() ? "" : n.description());
    attr(xml, "checkable", n.checkable());
    attr(xml, "checked", n.checked());
    attr(xml, "clickable", n.clickable());
    attr(xml, "enabled", n.enabled());
    attr(xml, "focusable", (int) Beans.value(info, "focusable", "I") != 0);
    attr(xml, "focused", n.focused());
    attr(xml, "scrollable", n.scrollable());
    attr(xml, "long-clickable", n.holds() || (int) Beans.value(info, "longClickable", "I") != 0);
    attr(xml, "password", n.password());
    attr(xml, "selected", n.selected());
    attr(xml, "bounds", "[" + b.x + "," + b.y + "][" + (b.x + b.width) + "," + (b.y + b.height) + "]");
    xml.append('>');
    return true;
  }

  private static void attr(StringBuilder xml, String key, Object value) {
    xml.append(' ').append(key).append("=\"");
    value.toString().codePoints().forEach(c -> {
      switch (c) {
        case '&' -> xml.append("&amp;");
        case '<' -> xml.append("&lt;");
        case '>' -> xml.append("&gt;");
        case '"' -> xml.append("&quot;");
        case '\n', '\r', '\t' -> xml.append("&#").append(c).append(';');
        default -> xml.appendCodePoint(c < 32 || c >= 0xd800 && c <= 0xdfff || c == 0xfffe || c == 0xffff ? 0xfffd : c);
      }
    });
    xml.append('"');
  }
}
