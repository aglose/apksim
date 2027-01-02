package dev.apksim.art;

/**
 * Status bar and navigation bar configuration per VM ({@code --status-bar on|off},
 * {@code --nav-bar gesture|buttons|off}, {@code bars} control/adb command).
 */
final class ArtSystemBars {
  private Boolean status;
  private String nav; // "gesture", "buttons", "off", or null for preset
  private boolean noPreset;

  private ArtSystemBars() {}

  static ArtSystemBars of(Vm vm) { return vm.state(ArtSystemBars.class, v -> new ArtSystemBars()); }

  static Boolean parseStatus(String v) {
    if (v == null || v.isEmpty()) return null;
    if (v.equals("on")) return true;
    if (v.equals("off")) return false;
    throw new IllegalArgumentException("--status-bar takes on or off");
  }

  static String parseNav(String v) {
    if (v == null || v.isEmpty()) return null;
    if (v.equals("on") || v.equals("gesture")) return "gesture";
    if (v.equals("buttons") || v.equals("off")) return v;
    throw new IllegalArgumentException("--nav-bar takes gesture, buttons or off");
  }

  void configure(Boolean statusOpt, String navOpt, boolean testRun) {
    status = statusOpt;
    nav = navOpt;
    noPreset = testRun;
  }

  boolean hasStatus(Framework fw) {
    return status != null ? status : !noPreset && fw.profile.systemBars();
  }

  boolean hasNav(Framework fw) {
    return nav != null ? !nav.equals("off") : !noPreset && fw.profile.systemBars();
  }

  boolean navButtons(Framework fw) {
    return hasNav(fw) && "buttons".equals(nav);
  }

  int statusPx(Framework fw) {
    if (!hasStatus(fw)) return 0;
    ArtCutout cutout = ArtCutout.of(fw.vm);
    int standard = cutout.on() ? cutout.barPx(fw) : Math.round(24 * fw.dpi / 160f);
    return Math.max(standard, ArtSkin.cutoutTop(fw));
  }

  int navPx(Framework fw) {
    if (!hasNav(fw)) return 0;
    return Math.round((navButtons(fw) ? 48 : 24) * fw.dpi / 160f);
  }

  String describe(Framework fw) {
    Win top = fw.windows.top();
    boolean statusShown = top == null || !top.statusHidden();
    boolean navShown = top == null || !top.navHidden();
    return "status " + (hasStatus(fw) ? "on (" + (statusShown ? "shown" : "hidden by the app") + ")" : "off")
        + ", nav " + (hasNav(fw) ? (navButtons(fw) ? "buttons (" : "gesture (")
            + (navShown ? "shown" : "hidden by the app") + ")" : "off");
  }

  String command(Vm vm, String arg) {
    Framework fw = vm.framework;
    String usage = "error: usage: bars [status on|off|toggle] [nav gesture|buttons|off|toggle]";
    String trimmed = arg.trim();
    if (trimmed.isEmpty()) return describe(fw);
    String[] a = trimmed.split("\\s+");
    if (a.length % 2 != 0) return usage;
    Boolean newStatus = status;
    String newNav = nav;
    for (int i = 0; i + 1 < a.length; i += 2) {
      String k = a[i], v = a[i + 1];
      try {
        switch (k) {
          case "status" -> newStatus = v.equals("toggle") ? !hasStatus(fw) : parseStatus(v);
          case "nav" -> newNav = v.equals("toggle") ? (hasNav(fw) ? "off" : "gesture") : parseNav(v);
          default -> { return usage; }
        }
      } catch (IllegalArgumentException e) {
        return usage;
      }
      if ((k.equals("status") ? newStatus : newNav) == null) return usage;
    }
    boolean beforeButtons = navButtons(fw);
    status = newStatus;
    nav = newNav;
    if (beforeButtons != navButtons(fw)) DeviceSettings.liveChanged(vm, "secure", "navigation_mode");
    for (Win w : fw.windows.all) {
      if (w.removed) continue;
      w.insetsDirty = true;
      w.requestLayout();
    }
    if (vm.processes != null) vm.processes.deviceChanged("bars",
        "status " + (hasStatus(fw) ? "on" : "off") + " nav " + (hasNav(fw) ? navButtons(fw) ? "buttons" : "gesture" : "off"), "ok");
    fw.invalidate();
    fw.tick();
    return describe(fw);
  }
}
