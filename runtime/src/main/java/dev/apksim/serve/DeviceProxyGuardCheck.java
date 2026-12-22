package dev.apksim.serve;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;

/**
 * A device's proxy setting through every way a device session's inspector can end (issue 707, DeviceProxyGuard), and
 * which connections are the app's (DeviceOwners), against the stand-in `adb` (scripts/standin-adb.sh, first on PATH:
 * scripts/check-device-proxy.sh). The stand-in runs the shell lines as they are sent, with Android's rule that only a
 * put of `http_proxy` changes the proxy in force, so a restore that merely deleted the setting fails here as it would
 * leave a device without network.
 */
final class DeviceProxyGuardCheck {
  private DeviceProxyGuardCheck() {}

  private static final String SERIAL = "STANDIN0707";
  private static int failures;
  private static Path state;

  private static void check(boolean ok, String what) {
    System.out.println((ok ? "ok   " : "FAIL ") + what);
    if (!ok) failures++;
  }

  private static String setting(String key) {
    return DeviceTarget.shell(SERIAL, "settings get global " + key);
  }

  /** The proxy the device would really use: Android's own copy, which only a put of http_proxy changes. */
  private static String inForce() {
    String h = setting("global_http_proxy_host");
    return h.equals("null") ? "" : h;
  }

  private static dev.apksim.net.DeviceProxy proxy(Path dir) throws IOException {
    return dev.apksim.net.DeviceProxy.start(dev.apksim.net.DeviceCa.ensure(dir.resolve("ca")), false, "a check", 32, new dev.apksim.net.DeviceProxy.Device() {
      @Override
      public boolean mine() {
        return true;
      }

      @Override
      public int loopback(int port) {
        return port;
      }

      @Override
      public void changed() {
      }
    });
  }

  private static boolean running(int port) throws IOException, InterruptedException {
    return new ProcessBuilder("pgrep", "-f", "apksim-proxy-watch[-]" + port + "$").start().waitFor() == 0;
  }

  /**
   * Whether the device's watchdog comes to be running ({@code want} true) or gone ({@code want} false) within
   * {@code ms}: the stand-in adb starts it in the background, so one look straight away can come before it does.
   */
  private static boolean becomes(int port, boolean want, long ms) throws IOException, InterruptedException {
    long end = System.nanoTime() + ms * 1_000_000L;
    while (true) {
      if (running(port) == want) return true;
      if (System.nanoTime() > end) return false;
      Thread.sleep(50);
    }
  }

  public static void main(String[] args) throws Exception {
    String s = System.getenv("STANDIN_ADB_STATE");
    if (s == null || !String.valueOf(DeviceTarget.adb()).endsWith("/adb") || !DeviceTarget.state(SERIAL).equals("device")) {
      System.out.println("this check runs against the stand-in adb: scripts/check-device-proxy.sh");
      System.exit(2);
    }
    state = Path.of(s);
    Path dir = Files.createTempDirectory("apksim-device-proxy-guard");
    Path markers = dir.resolve("device-proxy");
    dev.apksim.net.DeviceProxy p = proxy(dir);
    int port = p.port();

    // Set and put back: no proxy before, none after, and the setting itself gone again.
    DeviceProxyGuard.Marker m = DeviceProxyGuard.set(markers, SERIAL, port);
    check(m.was().equals("null") && setting("http_proxy").equals("127.0.0.1:" + port) && inForce().equals("127.0.0.1"), "set: the device's proxy is this Mac's port");
    check(Files.exists(DeviceProxyGuard.file(markers, SERIAL)) && Files.exists(state.resolve("reverse-" + port)), "the marker is written and the port reversed");
    check(DeviceProxyGuard.read(DeviceProxyGuard.file(markers, SERIAL)).ownerAlive(), "the marker's owner is this process");
    check(DeviceProxyGuard.watchdog(m, p.alivePath()) && becomes(port, true, 2_000), "a watchdog runs on the device");
    check(DeviceProxyGuard.restore(markers, SERIAL), "restore");
    check(setting("http_proxy").equals("null") && inForce().isEmpty(), "the setting is gone again and no proxy is in force (" + setting("http_proxy") + ", [" + inForce() + "])");
    check(!Files.exists(DeviceProxyGuard.file(markers, SERIAL)) && !Files.exists(state.resolve("reverse-" + port)), "the marker and the reverse are gone");
    // restore kills it at once; its own loop ends it within 3 s anyway, so a longer wait would hide a broken kill.
    check(becomes(port, false, 300), "and the watchdog");
    check(DeviceProxyGuard.restore(markers, SERIAL), "a second restore has nothing to do");

    // A proxy the device's owner had set comes back as it was.
    DeviceTarget.shell(SERIAL, "settings put global http_proxy 192.0.2.10:3128");
    m = DeviceProxyGuard.set(markers, SERIAL, port);
    check(m.was().equals("192.0.2.10:3128") && inForce().equals("127.0.0.1"), "set over the owner's own proxy");
    check(DeviceProxyGuard.restore(markers, SERIAL) && setting("http_proxy").equals("192.0.2.10:3128") && inForce().equals("192.0.2.10"), "their proxy is back: " + setting("http_proxy"));

    // Changed by someone meanwhile: theirs, left alone; the marker still goes.
    m = DeviceProxyGuard.set(markers, SERIAL, port);
    DeviceTarget.shell(SERIAL, "settings put global http_proxy 192.0.2.99:8080");
    check(DeviceProxyGuard.restore(markers, SERIAL) && setting("http_proxy").equals("192.0.2.99:8080") && !Files.exists(DeviceProxyGuard.file(markers, SERIAL)),
        "a setting changed meanwhile is left as its owner made it");
    DeviceTarget.shell(SERIAL, "settings put global http_proxy :0; settings delete global http_proxy");

    // The device gone when the session ends: the marker stays, and the agent's recovery puts it back when it returns.
    m = DeviceProxyGuard.set(markers, SERIAL, port);
    Files.createFile(state.resolve("unplugged"));
    check(!DeviceProxyGuard.restore(markers, SERIAL) && Files.exists(DeviceProxyGuard.file(markers, SERIAL)), "unplugged: restore cannot, and the marker stays");
    check(DeviceProxyGuard.recover(markers) == 0 && Files.exists(DeviceProxyGuard.file(markers, SERIAL)), "recovery leaves a marker whose session still runs");
    // As if its bridge had been killed: the same marker, owned by a process that is gone.
    Process dead = new ProcessBuilder("true").start();
    dead.waitFor();
    Files.writeString(DeviceProxyGuard.file(markers, SERIAL), new DeviceProxyGuard.Marker(SERIAL, m.was(), port, dead.pid(), 1).json());
    check(DeviceProxyGuard.recover(markers) == 1 && Files.exists(DeviceProxyGuard.file(markers, SERIAL)), "its owner gone and the device away: one waiting");
    Files.delete(state.resolve("unplugged"));
    check(DeviceProxyGuard.recover(markers) == 0 && !Files.exists(DeviceProxyGuard.file(markers, SERIAL)) && setting("http_proxy").equals("null") && inForce().isEmpty(),
        "the device back: recovery puts its setting back (" + setting("http_proxy") + ")");

    // A new session finding an old one's marker: put back first, so what it records as found is the device's own.
    DeviceTarget.shell(SERIAL, "settings put global http_proxy 127.0.0.1:" + port);
    Files.createDirectories(markers);
    Files.writeString(DeviceProxyGuard.file(markers, SERIAL), new DeviceProxyGuard.Marker(SERIAL, "null", port, dead.pid(), 1).json());
    m = DeviceProxyGuard.set(markers, SERIAL, port);
    check(m.was().equals("null"), "a start over a dead session's marker records the device's own setting, not the dead session's (" + m.was() + ")");
    boolean refused = false;
    try {
      DeviceProxyGuard.set(markers, SERIAL, port + 1);
    } catch (IOException e) {
      refused = true;
    }
    check(refused && setting("http_proxy").equals("127.0.0.1:" + port), "a second session on the device while one holds its proxy is refused");

    // The settings service not answering (right after a boot): that proves nothing, so the marker stays.
    Files.createFile(state.resolve("settings-down"));
    check(!DeviceProxyGuard.restore(markers, SERIAL) && Files.exists(DeviceProxyGuard.file(markers, SERIAL)), "no answer from the device's settings: not taken for restored, the marker stays");
    Files.delete(state.resolve("settings-down"));
    check(setting("http_proxy").equals("127.0.0.1:" + port), "(the setting was still ours)");
    // A recovery that saw an older session's marker leaves the one there now alone.
    DeviceProxyGuard.Marker older = new DeviceProxyGuard.Marker(SERIAL, "null", port - 1, dead.pid(), 1);
    check(DeviceProxyGuard.restore(markers, SERIAL, older) && DeviceProxyGuard.read(DeviceProxyGuard.file(markers, SERIAL)).equals(m)
        && setting("http_proxy").equals("127.0.0.1:" + port), "a recovery acting on an older session's marker touches neither the new marker nor its setting");
    check(DeviceProxyGuard.waiting(markers, 60_000), "a marker keeps the agent from its idle exit");
    check(DeviceProxyGuard.notOurs("null", m) && DeviceProxyGuard.notOurs("192.0.2.99:1", m) && !DeviceProxyGuard.notOurs(m.ours(), m) && !DeviceProxyGuard.notOurs("", m)
        && !DeviceProxyGuard.notOurs("cmd: Can't find service: settings", m), "what says the setting is no longer ours, and what says nothing");

    // The proxy gone with the setting still ours (the cable pulled, the Mac asleep): the device's watchdog puts it back.
    check(DeviceProxyGuard.watchdog(m, p.alivePath()) && becomes(port, true, 2_000), "the watchdog again, for port " + port);
    p.close();
    long t0 = System.currentTimeMillis();
    // The setting is read once more after the watchdog is seen gone: it ends as soon as it has put it back.
    boolean gone = false;
    while (!setting("http_proxy").equals("null") && !gone && System.currentTimeMillis() - t0 < 30_000) {
      Thread.sleep(500);
      gone = !running(port);
    }
    boolean back = setting("http_proxy").equals("null") && inForce().isEmpty();
    check(back, "the proxy gone: the device's watchdog " + (back ? "put the setting back by itself" : gone
        ? "ended without putting the setting back (ended from outside?)" : "did not put the setting back") + " in "
        + (System.currentTimeMillis() - t0) / 1000 + " s");
    check(becomes(port, false, 2_000), "and ended");
    check(DeviceProxyGuard.restore(markers, SERIAL) && !Files.exists(DeviceProxyGuard.file(markers, SERIAL)), "the marker then goes without touching the device");

    // A value this could not promise to put back: nothing is changed.
    DeviceTarget.shell(SERIAL, "settings put global http_proxy 'a b;c'");
    refused = false;
    try {
      DeviceProxyGuard.set(markers, SERIAL, port);
    } catch (IOException e) {
      refused = true;
    }
    check(refused && setting("http_proxy").equals("a b;c") && !Files.exists(DeviceProxyGuard.file(markers, SERIAL)), "a setting that is no host:port is left alone, and the inspector does not start");
    DeviceTarget.shell(SERIAL, "settings delete global http_proxy");
    // A watchdog whose question cannot be asked is not started (it would only ever see misses).
    check(!DeviceProxyGuard.watchdog(new DeviceProxyGuard.Marker(SERIAL, "null", port, 1, 1), p.alivePath()), "no watchdog when the proxy does not answer its question");

    // Whose connection: the device's socket table.
    String table = """
        sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
         0: 0100007F:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000  2000        0 1 1 0000000000000000 100 0 0 10 0
         1: 0100007F:C001 0100007F:1F90 01 00000000:00000000 00:00000000 00000000 10123        0 2 1 0000000000000000 20 4 30 10 -1
         2: 0100007F:C002 0100007F:1F90 01 00000000:00000000 00:00000000 00000000 10200        0 3 1 0000000000000000 20 4 30 10 -1
         3: 0100007F:C003 0100007F:1F90 01 00000000:00000000 00:00000000 00000000  2000        0 4 1 0000000000000000 20 4 30 10 -1
         4: 0100007F:C004 0100007F:01BB 01 00000000:00000000 00:00000000 00000000 10123        0 5 1 0000000000000000 20 4 30 10 -1
           sl  local_address                         remote_address                        st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
         0: 0000000000000000FFFF00000100007F:C005 0000000000000000FFFF00000100007F:1F90 01 00000000:00000000 00:00000000 00000000 10123        0 6 1 0000000000000000 20 4 30 10 -1
        """;
    Map<Integer, Integer> t = DeviceOwners.parse(table, 0x1F90);
    check(t != null && t.equals(Map.of(0xC001, 10123, 0xC002, 10200, 0xC005, 10123)), "the table's sockets to the proxy, without the shell's and adbd's: " + t);
    check(DeviceOwners.parse("cat: /proc/net/tcp: Permission denied\n", 0x1F90) == null, "a table that cannot be read is no answer");
    DeviceOwners o = new DeviceOwners(SERIAL, 10123, 0x1F90);
    check(o.decide(Map.of(0xC001, 10123), 1, 0).equals(List.of(true)), "one new socket, the app's: the app's connection");
    check(o.decide(Map.of(0xC001, 10123, 0xC002, 10200), 1, 10).equals(List.of(false)), "one new socket, another app's: not the app's");
    check(o.decide(Map.of(0xC001, 10123, 0xC002, 10200, 0xC005, 10123, 0xC006, 10200), 1, 20).equals(List.of(false)) && o.unsure.get() == 1,
        "two new sockets of different apps for one connection: not taken for the app's, and counted");
    check(o.decide(Map.of(0xC001, 10123, 0xC002, 10200, 0xC005, 10123, 0xC006, 10200), 1, 30).equals(List.of(false)),
        "the socket left over is the other app's (the app's went first): the next connection is not the app's");
    check(o.decide(Map.of(0xC001, 10123, 0xC002, 10200, 0xC005, 10123, 0xC006, 10200, 0xC007, 10123, 0xC008, 10123), 2, 40).equals(List.of(true, true)),
        "two new sockets, both the app's, for two connections");
    check(o.decide(Map.of(0xC001, 10123), 1, 50).equals(List.of(false)), "a connection with no new socket (closed already, or the shell's): not the app's");
    o.decide(Map.of(0xC001, 10123, 0xC009, 10200), 0, 60);
    check(o.decide(Map.of(0xC001, 10123, 0xC009, 10200, 0xC00A, 10123), 1, 5_000).equals(List.of(true)),
        "a socket seen whose connection never came is forgotten after two seconds and no longer mixes the look");
    check(o.decide(null, 2, 6_000).equals(List.of(false, false)), "a look that failed: not the app's");

    System.out.println(failures == 0 ? "device proxy guard check passed" : "device proxy guard check: " + failures + " FAILED");
    System.exit(failures == 0 ? 0 : 1);
  }
}
