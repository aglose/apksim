package dev.apksim.serve;

import java.util.Objects;

/**
 * Checks which device shell line a limited shell's `cat PATH` becomes on a device session (DeviceBridge.catLine, issue
 * 708, scripts/check-device-cat.sh, CI): the app's internal folder through run-as, its external files and cache folders
 * as a plain cat, anything else refused. No device. Exits 1 if any check fails.
 */
public final class DeviceCatCheck {
  private static final String PKG = "com.example.app";
  private static int failures;

  private DeviceCatCheck() {}

  private static void check(String path, String want) {
    String got = DeviceBridge.catLine(PKG, path);
    boolean ok = Objects.equals(got, want);
    System.out.println((ok ? "ok   " : "FAIL ") + path + " -> " + (want == null ? "refused" : want) + (ok ? "" : ", got " + got));
    if (!ok) failures++;
  }

  public static void main(String[] args) {
    for (String root : new String[] {"/data/data/", "/data/user/0/"}) {
      String own = root + PKG + "/";
      check(own + "files/a.txt", "run-as " + PKG + " cat files/a.txt");
      check(own + "shared_prefs/a.xml", "run-as " + PKG + " cat shared_prefs/a.xml");
      check(own, null);
      check(own + "/etc/hosts", null);
      check(own + "../other/files/a", null);
      check(own + "files/../../other/a", null);
      check(own + "-n", null);
      check(root + PKG, null);
      check(root + PKG + "2/files/a", null);
      check(root + "com.example.other/files/a", null);
    }
    for (String root : new String[] {"/sdcard/Android/data/", "/storage/emulated/0/Android/data/"}) {
      String own = root + PKG + "/";
      check(own + "files/a.txt", "cat " + own + "files/a.txt");
      check(own + "files/d/a.txt", "cat " + own + "files/d/a.txt");
      check(own + "cache/a", "cat " + own + "cache/a");
      check(own, null);
      check(own + "a.txt", null);
      check(own + "files", null);
      check(own + "files/", null);
      check(own + "files/d/", null);
      check(own + "cache/", null);
      check(own + "filesX/a", null);
      check(own + "obb/a", null);
      check(own + "/files/a", null);
      check(own + "files//a", null);
      check(own + "files/../../com.example.other/files/a", null);
      check(own + "../com.example.other/files/a", null);
      check(root + PKG + "2/files/a", null);
      check(root + "com.example.other/files/a", null);
    }
    check("/sdcard/a", null);
    check("/sdcard/Android/obb/" + PKG + "/files/a", null);
    check("/sdcard/Android/media/" + PKG + "/files/a", null);
    check("/storage/emulated/10/Android/data/" + PKG + "/files/a", null);
    check("/data/local/tmp/a", null);
    check("sdcard/Android/data/" + PKG + "/files/a", null);
    check("files/a", null);
    check("", null);
    if (failures > 0) {
      System.out.println(failures + " checks failed");
      System.exit(1);
    }
    System.out.println("all checks passed");
  }
}
