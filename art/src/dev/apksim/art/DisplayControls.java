package dev.apksim.art;

import dev.apksim.DeviceProfile;
import java.util.Locale;

/** Display changes use the same configuration dispatch as changes the app itself makes. */
final class DisplayControls {
  private static final float[] STEPS = {0.85f, 1f, 1.15f, 1.3f, 1.5f, 1.8f, 2f};

  static DeviceProfile resolve(Vm vm, String name) {
    DeviceProfile fold = ArtFold.of(vm).profileFor(name);
    return fold != null ? fold : DeviceProfile.find(name);
  }

  static void device(Framework app, String name) { device(app, name, null); }

  static void device(Framework app, String name, String kindOverride) {
    DeviceProfile p = resolve(app.vm, name);
    if (p == null) throw new IllegalArgumentException("unknown ART device: " + name);
    if (kindOverride != null && !kindOverride.isEmpty() && !kindOverride.equals(p.kind())) {
      p = new DeviceProfile(p.name(), kindOverride, p.widthDp(), p.heightDp(), p.density(), p.exactWidthPx(), p.exactHeightPx());
    }
    int width = p.widthPx(), height = p.heightPx();
    if (width < 1 || height < 1 || (long) width * height > 16_777_216 || Math.max(width, height) > 8192)
      throw new IllegalArgumentException("invalid or oversized display: " + name);
    app.profile = p;
    app.tv = p.tv();
    if (app.manifest != null) app.manifest.tv = app.tv;
    app.width = width;
    app.height = height;
    app.rotation = 0;
    app.dpi = Math.round(p.density() * 160);
  }

  static int appearance(String value) {
    return switch (value) {
      case "light" -> 1;
      case "dark" -> 2;
      default -> throw new IllegalArgumentException("appearance takes dark or light");
    };
  }

  static float scale(String value) {
    float scale = Float.parseFloat(value);
    if (!(scale > 0 && scale <= 10)) throw new IllegalArgumentException("font scale must be positive and at most 10");
    return scale;
  }

  private static float step(float value, boolean up) {
    int i = 0;
    while (i < STEPS.length - 1 && STEPS[i] < value - 0.01f) i++;
    if (up && STEPS[i] <= value + 0.01f) i++;
    if (!up) i--;
    return STEPS[Math.max(0, Math.min(STEPS.length - 1, i))];
  }

  static String command(Framework app, String verb, String arg) {
    Configs configs = Configs.of(app.vm);
    int beforeNight = app.context.nightMode;
    try {
      switch (verb) {
        case "device" -> {
          if (arg.isEmpty()) return app.profile.name();
          device(app, arg);
          ArtSkin.of(app.vm).displayChanged(app);
          SensorControls.deviceChanged(app.vm);
          Vibrations.deviceChanged(app.vm);
          ArtFold.of(app.vm).notifyExtensions(app.vm);
          app.windows.touchMode = !app.tv;
          app.launcher.deviceChanged();
        }
        case "rotate" -> {
          int upright = app.rotation == 1 ? 3 : 1; // the quarter turn that does not end upside down
          int turn = switch (arg) {
            case "", "right" -> 1;
            case "left" -> 3;
            case "portrait" -> app.width > app.height ? upright : 0;
            case "landscape" -> app.width < app.height ? upright : 0;
            // The display's own rotation, as Surface.ROTATION_* counts it.
            case "0", "90", "180", "270" -> (Integer.parseInt(arg) / 90 - app.rotation) & 3;
            default -> throw new IllegalArgumentException("rotate left|right|portrait|landscape|0|90|180|270");
          };
          if (turn == 0) return "ok";
          app.rotation = (app.rotation + turn) % 4;
          if (turn != 2) {
            int width = app.width;
            app.width = app.height;
            app.height = width;
          }
          ArtFold.of(app.vm).notifyExtensions(app.vm);
        }
        case "locale" -> {
          if (arg.isEmpty()) return configs.locale().toLanguageTag();
          configs.language(arg);
        }
        // Developer options' "Force RTL layout direction".
        case "debug" -> {
          if (!arg.matches("rtl (on|off|toggle)")) return "error: usage: debug rtl on|off|toggle";
          app.forceRtl(arg.endsWith("toggle") ? !app.forcedRtl() : arg.endsWith("on"));
        }
        case "appearance" -> app.context.nightMode = arg.isEmpty() || arg.equals("toggle")
            ? app.context.nightMode == 2 ? 1 : 2 : appearance(arg);
        case "fontscale" -> {
          if (arg.isEmpty()) return Float.toString(app.fontScale);
          app.fontScale = arg.equals("+") || arg.equals("-") ? step(app.fontScale, arg.equals("+")) : scale(arg);
        }
        default -> throw new AssertionError(verb);
      }
    } catch (IllegalArgumentException e) {
      return "error: " + e.getMessage();
    }
    int mask = configs.refresh();
    if (beforeNight != app.context.nightMode) DeviceSettings.liveChanged(app.vm, "secure", "ui_night_mode");
    for (Win win : app.windows.shown()) {
      win.insetsDirty = true;
      win.requestLayout();
    }
    app.configurationChanged(mask);
    app.tick();
    return "ok";
  }
}
