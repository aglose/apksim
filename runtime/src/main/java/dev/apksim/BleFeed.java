package dev.apksim;

import java.io.IOException;
import java.io.PrintWriter;
import java.util.HashMap;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.LinkedBlockingQueue;

/**
 * `blewatch` (docs/ble.md): a control connection that hears what the app does with the scripted BLE peripherals, and that can
 * have peripherals of its own, such as a real one's (scripts/ble-bridge.py), a page's or a test's. Everybody is told of
 * connections, reads, writes and subscriptions, {@code ble ADDRESS EVENT...}. What the app asks of a peripheral that a
 * program added over its connection goes to that program, {@code ask ID ADDRESS REQUEST...}, and the app waits for its {@code answer ID HEX}
 * or {@code refuse ID STATUS}. Its peripherals are gone when the connection ends. This process opens no radio. Both
 * engines use it (Ble and BleGatt), so it needs only the JDK.
 */
public final class BleFeed {
  /** The connection's lines, null at its end. */
  public interface Lines {
    String next() throws IOException;
  }

  /** The engine's peripherals. Called on a connection's own thread. */
  public interface Radio {
    /** A `ble` command, without that word, from [from], whose own the peripherals it adds are. What it answers. */
    String command(String line, Program from);

    /** [who]'s connection ended: its peripherals are out of range. */
    void gone(Program who);
  }

  /** What a program answers: a GATT status, 0 with the value read. */
  public interface Answer {
    void is(int status, byte[] value);
  }

  /** An attribute's longest value. */
  private static final int VALUE_MAX = 512;
  /** The longest line there is a use for: a peripheral with every characteristic it can have. */
  public static final int LINE_MAX = 1 << 20;
  /** Lines that wait for a program that does not read. */
  private static final int QUEUE_MAX = 10_000;
  private static final HexFormat HEX = HexFormat.of().withUpperCase();
  private static final List<String> COMMANDS = List.of("add", "remove", "rssi", "notify", "set", "disconnect");

  private final Radio radio;
  private final List<Program> programs = new CopyOnWriteArrayList<>();

  public BleFeed(Radio radio) {
    this.radio = radio;
  }

  /** One connection. */
  public static final class Program {
    private final LinkedBlockingQueue<String> lines = new LinkedBlockingQueue<>();
    private final Map<Integer, Answer> asked = new HashMap<>();  // guarded by itself
    private volatile boolean late;
    private int last;

    /** Asks it to answer for its peripheral; [then] runs on its connection's thread. A number for {@link #forget}. */
    public int ask(String address, String what, Answer then) {
      int id;
      synchronized (asked) {
        asked.put(id = ++last, then);
      }
      lines.add("ask " + id + " " + address + " " + what);  // however many wait: the app does too
      return id;
    }

    /** Whether the program had not answered yet. It is too late to now. */
    public boolean forget(int id) {
      synchronized (asked) {
        return asked.remove(id) != null;
      }
    }

    private void say(String line) {
      if (lines.size() < QUEUE_MAX) lines.add(line);
      else late = true;
    }

    private String answer(String[] a) {
      boolean refused = a[0].equals("refuse");
      if (a.length != 3) return refused ? "it is `refuse ID STATUS`" : "it is `answer ID HEX`, with - for no bytes";
      int id, status = 0;
      byte[] value = {};
      try {
        id = Integer.parseInt(a[1]);
        if (!refused) value = bytes(a[2]);
        else if ((status = Integer.decode(a[2])) < 1 || status > 255) return "a GATT status is 1 to 255, not " + a[2];
      } catch (IllegalArgumentException e) {
        return "not a number or hex: " + a[1] + " " + a[2];
      }
      if (value.length > VALUE_MAX) return "a value of at most " + VALUE_MAX + " bytes, not " + value.length;
      Answer then;
      synchronized (asked) {
        then = asked.remove(id);
      }
      if (then == null) return "nothing waits for " + id;
      then.is(status, value);
      return null;
    }
  }

  /** [value] as a word of a line: {@code -} for none. */
  public static String hex(byte[] value) {
    return value.length == 0 ? "-" : HEX.formatHex(value);
  }

  private static byte[] bytes(String hex) {
    return hex.equals("-") ? new byte[0] : HEX.parseHex(hex);
  }

  /** What a CCC descriptor's value asks for. */
  public static String wanted(byte[] ccc) {
    return (ccc[0] & 1) != 0 ? "notify" : (ccc[0] & 2) != 0 ? "indicate" : "off";
  }

  /** The app, or a command, did something to [address]. */
  public void tell(String address, String event) {
    for (Program p : programs) p.say("ble " + address + " " + event);
  }

  /** Serves a connection that asked for `blewatch`, until it ends. */
  public void serve(Lines in, PrintWriter out) {
    Program me = new Program();
    programs.add(me);  // before the answer: what happens from then on is heard
    out.println("ok blewatch");
    // On a thread of its own, so that neither the app nor the peripherals' lock waits for a program to read.
    Thread teller = new Thread(() -> tell(me, out), "apksim-blewatch");
    teller.setDaemon(true);
    teller.start();
    try {
      for (String line; (line = in.next()) != null; ) {
        String wrong = take(me, line.trim());
        if (wrong != null) out.println("error: blewatch: " + wrong);
      }
    } catch (IOException e) {
      // the program went away
    } finally {
      programs.remove(me);
      radio.gone(me);
      teller.interrupt();
    }
  }

  /** Null, or what is wrong with the line. */
  private String take(Program from, String line) {
    if (line.isEmpty()) return null;
    if (line.length() > LINE_MAX) return "a line of at most " + LINE_MAX + " characters";
    String[] a = line.split("\\s+");
    if (a[0].equals("answer") || a[0].equals("refuse")) return from.answer(a);
    if (!COMMANDS.contains(a[0])) return "it takes `answer ID HEX`, `refuse ID STATUS` and the `ble` command's " + String.join(", ", COMMANDS);
    String said = radio.command(line, from);
    return said.startsWith("error: ") ? said.substring(7) : said.startsWith("usage: ") ? said : null;
  }

  private static void tell(Program to, PrintWriter out) {
    try {
      while (true) {
        out.println(to.lines.take());
        if (to.late && to.lines.isEmpty()) {
          to.late = false;
          out.println("error: blewatch: some lines are lost, as more than " + QUEUE_MAX + " waited to be read");
        }
      }
    } catch (InterruptedException e) {
      // the connection ended
    }
  }
}
