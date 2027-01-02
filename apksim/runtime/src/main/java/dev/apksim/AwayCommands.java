package dev.apksim;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Control commands about what an activity in another process of the app shows ({@link AwayActivity}): the default process,
 * which gets them, has only a picture of it, so that process answers. Each goes behind the input sent to it before.
 */
final class AwayCommands {
  private AwayCommands() {}

  /** {@code uiautomator dump}'s XML, for the shell in the default process: no command of a client's. */
  static final String UI_DUMP = "ui-dump";
  private static final Set<String> READS = Set.of("nodes", "tap-text", "ui", "ui-tree", "viewtree", "windows", "insets", "a11y", "recreate", "clear-text", "replace64", "backgesture", UI_DUMP);

  /** Whether A is one that whoever has the views answers, once. {@code settle}, {@code wait} and {@code wait-tree} are too, over time (Host). */
  static boolean theirs(String[] a) {
    return READS.contains(a[0]);
  }

  interface Answer {
    void is(String reply, boolean failed);
  }

  /** {@code again}: what to do when the screen has gone from OF's process before it answered. */
  private record Asked(Control.Pending command, AwayActivity of, Answer answer, Runnable again) {}

  private static final AtomicInteger NUMBER = new AtomicInteger();
  /** By number. Asked and answered on the main thread. */
  private static final Map<Integer, Asked> ASKED = new ConcurrentHashMap<>();

  /** Asks A's process for COMMAND's answer, given as ARGS there. Main thread. */
  static void ask(AwayActivity a, Control.Pending command, String[] args, Answer answer, Runnable again) {
    long length = 0;
    for (String arg : args) length += arg.length() + 8;  // with what a Parcel adds
    if (length > BinderLink.MAX_TEXT) {
      answer.is(Answers.failed("error: too long for the activity's process: " + length + " characters"), true);
      return;
    }
    Asked asked = new Asked(command, a, answer, again);
    if (a.over()) {  // it is told nothing any more
      OUTDATED.add(asked);
      return;
    }
    int number = NUMBER.incrementAndGet();
    ASKED.put(number, asked);
    a.command(number, there(args, number));
  }

  /** Whether another process has COMMAND now. */
  static boolean has(Control.Pending command) {
    for (Asked a : ASKED.values()) if (a.command == command) return true;
    return false;
  }

  /** COMMAND's time is over and the other process, which is stuck, has not said so: what it still answers is dropped. */
  static void late(Control.Pending command) {
    ASKED.forEach((number, a) -> {
      if (a.command == command && ASKED.remove(number) != null) discard(number);
    });
    command.fail("error: timed out: the process of the activity in front does not answer");
  }

  /** Read from a screen that is gone since: to be asked again, once the next one is in front. */
  private static final List<Asked> OUTDATED = new ArrayList<>();

  static void answered(int number, String reply, boolean failed) {
    Asked a = ASKED.remove(number);
    Staged file = FILES.get(number);
    boolean outdated = a != null && (a.of.isFinishing() || !Host.stillInFront(a.of)) && !acts(a.command.args);
    if (file != null) {
      try {
        if (a != null && !outdated && !failed && Files.exists(file.written)) Files.move(file.written, file.to, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
      } catch (IOException e) {
        reply = Answers.failed("error: " + e);
        failed = true;
      }
      discard(number);
      FILES.remove(number);
      reply = reply.replace(file.written.toString(), file.to.toString());
    }
    if (a == null) return;
    if (outdated) OUTDATED.add(a);
    else {
      String[] asked = a.command.args;
      if (!failed && asked[0].equals("a11y") && asked.length > 1 && asked[1].equals("show")) DeviceControls.showAudit(reply);
      a.answer.is(reply, failed);
    }
  }

  /** Whether A does something: it is not done twice. */
  static boolean acts(String[] a) {
    return Set.of("tap-text", "recreate", "clear-text", "replace64", "backgesture").contains(a[0]);
  }

  /** Every loop turn, with the stand-in in front, or null. A command whose process no longer has the screen, or has ended (the one in front may be a new one of its name), is asked again, of the one that has. So is a read whose activity has finished with another of its process in front. */
  static void inFront(AwayActivity a) {
    if (ASKED.isEmpty() && OUTDATED.isEmpty()) return;
    List<Asked> left = new ArrayList<>(OUTDATED);
    OUTDATED.clear();
    ASKED.forEach((number, asked) -> {
      // What acts may be why its activity has finished: its answer is on the way.
      boolean finished = asked.of != a && asked.of.isFinishing() && !acts(asked.command.args);
      if ((finished || a == null || !a.process().equals(asked.of.process()) || asked.of.processGone()) && ASKED.remove(number) != null) {
        discard(number);
        left.add(asked);
      }
    });
    for (Asked asked : left) asked.again.run();
  }

  /** The file a command is to write, and the one its process writes, as it may do so once the command has been asked again elsewhere: that one is in a folder of its own beside the first, so it is nobody else's. */
  private record Staged(Path to, Path written) {}

  /** By number, until the answer. */
  private static final Map<Integer, Staged> FILES = new ConcurrentHashMap<>();

  /** Removes what NUMBER's process wrote. One that still does so finds no folder. */
  private static void discard(int number) {
    Staged file = FILES.get(number);
    if (file == null) return;
    try {
      Files.deleteIfExists(file.written);
      Files.deleteIfExists(file.written.getParent());
    } catch (IOException e) {
      // that process is writing in it, and it goes with the answer
    }
  }

  private static String[] there(String[] a, int number) {
    boolean tree = a.length > 1 && a[0].equals("ui") && a[1].equals("tree");
    if (!tree && !a[0].equals("viewtree")) return a;
    String[] c = a.clone();
    for (int i = tree ? 2 : 1; i < c.length; i++) {
      if (!tree || !c[i].equals("all") && !c[i].startsWith("since=")) {
        Path file = Storage.absolute(c[i]);
        if (file.getFileName() == null) continue;  // not one to write to, as that process says
        try {
          Path folder = Files.createTempDirectory(file.toAbsolutePath().getParent(), "." + file.getFileName() + ".");
          FILES.put(number, new Staged(file, folder.resolve(file.getFileName())));
          c[i] = FILES.get(number).written.toString();
        } catch (IOException e) {
          // no folder to write in: that process says so
        }
      }
    }
    return c;
  }
}
