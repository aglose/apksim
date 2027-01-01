package dev.apksim.serve;

import java.io.IOException;
import java.util.Base64;
import java.util.Objects;

/**
 * Checks which device shell line a limited shell's `cat PATH` becomes on a device session (DeviceBridge.catLine, issue
 * 708, scripts/check-device-cat.sh, CI): the app's internal folder through run-as, its external files and cache folders
 * as a plain cat, anything else refused; and that its output arrives byte for byte and says when it was cut. No device:
 * the script puts an `adb` on the PATH that runs the line here. Exits 1 if any check fails.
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

  /** LINE prints COUNT bytes 0xff, which are no UTF-8: all of them arrive up to 256 KB, and past that the answer is marked. */
  private static void checkOutput(int count) throws IOException {
    String[] answer = DeviceBridge.shellAnswer("check", "head -c " + count + " /dev/zero | LC_ALL=C tr '\\0' '\\377'").split(" ");
    byte[] out = Base64.getDecoder().decode(answer[2]);
    int cap = 256 * 1024;
    boolean ok = out.length == Math.min(count, cap) && (answer.length == 4 && answer[3].equals("truncated")) == count > cap;
    for (byte b : out) ok &= b == (byte) 0xff;
    System.out.println((ok ? "ok   " : "FAIL ") + count + " bytes printed: " + out.length + " arrived" + (answer.length > 3 ? ", " + answer[3] : ""));
    if (!ok) failures++;
  }

  public static void main(String[] args) throws IOException {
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
    checkOutput(200 * 1024);
    checkOutput(256 * 1024);
    checkOutput(256 * 1024 + 1);
    if (failures > 0) {
      System.out.println(failures + " checks failed");
      System.exit(1);
    }
    System.out.println("all checks passed");
  }
}
