package dev.apksim;

import android.animation.ValueAnimator;
import android.app.Application;
import android.content.res.Configuration;
import android.os.IBinder;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Properties;
import org.robolectric.RuntimeEnvironment;

/**
 * The device as the app's other processes see it ({@link AppProcesses}, --processes declared): a control command or a
 * {@code settings put} that changes it in the default process is given to each that runs, and to one that starts later.
 * Commands that show something or act on the app's screen stay in the default process, which has the activities.
 */
final class ProcessDevice {
  private ProcessDevice() {}

  /** A command as the other processes take it: nothing in it depends on the state before it, as `toggle` does. */
  private record Change(int number, String[] command) {}

  /** The last of each kind, oldest first: what a process that starts later is given. Under its own lock. */
  private static final Map<String, Change> CHANGES = new LinkedHashMap<>();
  private static int number;

  /** Control command A was done here and answered R. */
  static void done(Application app, String[] a, String r) {
    if (AppProcesses.other() || r == null || Answers.isFailed(r)) return;
    String[] c = forOthers(app, a, r);
    if (c != null) changed(c);
  }

  /** {@code settings put} (VALUE null: delete), here by now. */
  static void setting(String ns, String key, String value) {
    if (AppProcesses.other()) return;
    changed(value == null ? new String[] {"setting", ns, key} : new String[] {"setting", ns, key, value});
  }

  /** What the display is, of the default process's for the others. */
  static final String DISPLAY = "display-as";

  /** The display has changed here, to C. */
  static void display(String[] c) {
    synchronized (CHANGES) {
      Change last = CHANGES.get(DISPLAY);
      if (last == null || !Arrays.equals(last.command, c)) changed(c);
    }
  }

  private static void changed(String[] c) {
    synchronized (CHANGES) {
      number++;
      String kind = kind(c);
      if (c[0].equals("sysfs") && c[1].equals("clear") && c[2].equals("all")) CHANGES.keySet().removeIf(k -> k.startsWith("sysfs "));
      if (c[0].equals("biometrics") && c[1].equals("unenroll")) CHANGES.remove("biometrics auto");  // it ends that too
      if (kind != null) {
        CHANGES.remove(kind);
        CHANGES.put(kind, new Change(number, c));
      }
      AppProcesses.tellDevice(c);
    }
  }

  /** What the others are told for A, or null: it asks for something, or is about this process alone. */
  private static String[] forOthers(Application app, String[] a, String r) {
    Configuration config = app.getResources().getConfiguration();
    switch (a[0]) {
      case "appearance" -> {
        boolean night = (config.uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        return new String[] {"appearance", night ? "dark" : "light"};
      }
      case "animscale" -> {
        return new String[] {"animscale", String.valueOf(ValueAnimator.getDurationScale())};
      }
    }
    if (a.length < 2) return null;
    return switch (a[0]) {
      case "fontscale" -> new String[] {"fontscale", String.valueOf(config.fontScale)};
      case "clock" -> SimClock.frozen() != null ? new String[] {"clock", SimClock.frozen()}
          : new String[] {"clock", String.valueOf(SimClock.offset())};  // an instant would be a little later there
      case "bluetooth" -> a[1].matches("connect|pair|disconnect|forget|battery") ? a
          : a[1].matches("devices|rfcomm") ? null : new String[] {"bluetooth", r.contains("(on)") ? "on" : "off"};
      case "battery" -> r.replaceAll("[:%,]", "").split(" ");  // the answer names all of it: "battery: 50%, ac, saver off"
      case "biometrics" -> a[1].equals("auto") ? a : a[1].matches("toggle|enroll|unenroll") ? new String[] {"biometrics", Biometrics.enrolled ? "enroll" : "unenroll"} : null;
      case "network" -> network(a, r);
      case "sensor" -> a.length > 2 && a[1].matches("steps|step-counter") && a[2].startsWith("+") ? ("sensor " + r).split(" ")  // steps +N answers "steps TOTAL"
          : a.length > 2 || a[1].matches("shake|reset") ? a : null;
      case "sysfs" -> a.length > 2 ? a : null;
      case "bars" -> SystemBars.chosen();
      // Another process's working directory can be a standby's.
      case "camera" -> a[1].equals("image") ? new String[] {"camera", "image", Storage.absolute(rest(a, 2)).toString()} : a;
      case "location" -> a[1].equals("gpx") ? new String[] {"location", "gpx", Storage.absolute(a[2]).toString()} : a;
      case "debug" -> a[1].equals("rtl") && a.length == 3
          ? new String[] {"debug", "rtl", DeviceControls.forcedRtl() ? "on" : "off"} : null;
      case "locale", "timezone", "thermal", "cutout" -> a;
      case "autofill" -> a[1].matches("on|off") ? a : null;  // each looks at its own activities
      default -> null;
    };
  }

  private static String rest(String[] a, int from) {
    return String.join(" ", Arrays.asList(a).subList(from, a.length));
  }

  private static String[] network(String[] a, String r) {
    return switch (a[1]) {
      case "wifi" -> a.length < 3 ? null
          : a[2].matches("on|off|toggle") ? new String[] {"network", "wifi", Radios.wifi ? "on" : "off"}
          : a.length > 3 ? new String[] {"network", "wifi", "signal", String.valueOf(Radios.rssi)} : null;
      case "cellular", "mobile", "data" -> a.length < 3 ? null : new String[] {"network", "cellular", Radios.cellular ? "on" : "off"};
      // It answers a bare "ok" when airplane mode was not on. The others get the conditions it restored, by name.
      case "airplane-off" -> r.equals("ok") ? null : ("network " + dev.apksim.net.Net.conditionsName()).split(" ");
      case "status", "failures", "unmatched", "rule", "exchanges", "detail", "save" -> null;
      default -> a;  // the conditions, or `reconnect`
    };
  }

  /** The kind of change C is: only the last of a kind holds. Null for one that is over once it is done. */
  private static String kind(String[] c) {
    return switch (c[0]) {
      case "network" -> c[1].equals("reconnect") ? null : c[1].equals("wifi") && c.length > 3 ? "network signal"
          : c[1].matches("wifi|cellular") ? "network " + c[1] : "network";
      case "sensor" -> c[1].equals("shake") ? null
          : "sensor " + c[1] + (c.length == 3 && c[2].matches("on|off") ? " there" : "");
      case "bluetooth" -> c.length < 3 ? c[0] : null;  // the adapter; of the devices a new process gets their state (attached)
      case "biometrics" -> c[1].equals("auto") ? "biometrics auto" : "biometrics";  // auto also holds after an enroll
      case "sysfs" -> "sysfs " + (c[1].equals("clear") ? c[2] : c[1]);
      case "setting" -> "setting " + c[1] + " " + c[2];
      default -> c[0];
    };
  }

  // ---------------------------------------------------------------- a process that starts later

  /** The launch option that is the same as C, or null where there is none. */
  private static String option(String[] c) {
    return switch (c[0]) {
      case "appearance", "locale", "timezone", "cutout" -> c[0];
      case "bluetooth" -> c.length < 3 ? c[0] : null;
      case "fontscale" -> "fontScale";
      case "animscale" -> "animScale";
      case "network" -> c[1].equals("wifi") ? c.length > 3 ? "wifiSignal" : "wifi" : c[1].equals("cellular") ? "cellular" : "networkProfile";
      default -> null;
    };
  }

  /**
   * The settings changed so far and what a launch option can say of the rest, in the file a process starts from, where they
   * win over the launch's own options: its Application.onCreate finds the device as it is. Returns the last change's number.
   */
  static int startsWith(Properties p) {
    synchronized (CHANGES) {
      int settings = 0;
      for (Change change : CHANGES.values()) {
        String[] c = change.command;
        String option = option(c);
        if (option != null) {
          int from = option.equals("wifiSignal") ? 3 : option.equals("wifi") || option.equals("cellular") ? 2 : 1;
          p.setProperty("option." + option, rest(c, from));
        } else if (c[0].equals("setting")) {
          p.setProperty("setting." + settings++, rest(c, 1));
        } else if (c[0].equals(DISPLAY)) {
          p.setProperty("display", String.join("\n", c));
        }
      }
      return number;
    }
  }

  /** In the process that starts, before any option is read. */
  static void take(Properties p) {
    for (String k : p.stringPropertyNames()) if (k.startsWith("option.")) System.setProperty("apksim." + k.substring(7), p.getProperty(k));
    for (String s; (s = p.getProperty("setting." + settings.size())) != null; ) settings.add(s);
    String display = p.getProperty("display");
    if (display != null) Control.submit(new Control.Pending(display.split("\n", -1)));  // before any activity: none is here before Host's loop runs
  }

  /** NAMESPACE KEY [VALUE] each: those {@code settings put} changed before this process started. */
  private static List<String> settings = new ArrayList<>();

  /** In the process that starts, before Application.onCreate. */
  static void ready() {
    for (String s : settings) set(("setting " + s).split(" ", 4));
    settings = List.of();
  }

  private static void set(String[] c) {
    AdbShell.put(c[1], c[2], c.length > 3 ? c[3] : null);
  }

  /** PUBLISH lets the changes from here on reach a process; it gets those since number AFTER and those no option can say. */
  static void attached(String name, IBinder node, int after, Runnable publish) {
    synchronized (CHANGES) {
      publish.run();
      List<Change> l = new ArrayList<>(CHANGES.values());
      for (Change c : l) {
        boolean there = option(c.command) != null || c.command[0].matches("setting|" + DISPLAY);
        if (c.number > after || !there) AppProcesses.tellDevice(name, node, c.command);
      }
      for (String[] c : ClassicBluetooth.DEVICES.states()) AppProcesses.tellDevice(name, node, c);
    }
  }

  // ---------------------------------------------------------------- in another process

  /** What the default process told: done as a control command here, in order, once the main loop runs. */
  static void apply(String[] c) {
    if (c[0].equals("clock")) SimClock.follow(c[1]);
    else Control.submit(new Control.Pending(c));
  }

  /** The commands that only another process of the app takes, and the dump of whichever has the screen ({@link DeviceControls#run}). Null for any other. */
  static String command(String[] c) {
    if (!AppProcesses.on) return null;
    if (c[0].equals(AwayCommands.UI_DUMP)) {
      if (Host.awayInFront) return Answers.failed("no windows");  // but for a picture of another process's
      try {
        String xml = UiDump.xml(Boolean.parseBoolean(c[1]), Boolean.parseBoolean(c[2]));
        return xml == null ? Answers.failed("no windows") : xml;
      } catch (IOException e) {
        return Answers.failed("error: " + e);
      }
    }
    if (!AppProcesses.other() || !c[0].equals("setting")) return null;
    set(c);
    return "ok";
  }
}
