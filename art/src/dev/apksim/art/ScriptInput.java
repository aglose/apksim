package dev.apksim.art;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.StandardCharsets;
import java.nio.file.InvalidPathException;
import java.util.ArrayDeque;
import java.util.Base64;

/**
 * Interruptible scripted input queue for ART's live control loop.
 *
 * <p>Long text edits and timed gestures ({@code drag}, {@code swipe}, {@code pinch}) advance on the
 * guest main loop instead of blocking it, so read-only queries and human handoffs run immediately
 * between steps. Any subsequent input queued behind them is dropped on a human handoff.
 * Direct {@link Framework#command(String)} calls outside {@link Main}'s loop stay synchronous.
 */
final class ScriptInput {
  /** Short edits on an empty queue commit at once; longer edits pace like Host's scripted keys. */
  static final int SYNC_TYPE_LIMIT = 16;
  static final long TYPE_INTERVAL_NS = 8_000_000L;
  private static final long AFTER_INPUT_NS = 20_000_000_000L;

  @FunctionalInterface
  interface CommandRunner {
    String run(Vm vm, String line) throws IOException;
  }

  private sealed interface Item permits Gesture, Typing, QueuedTap, QueuedTapText, QueuedCommand, Deferred {}

  private static final class Gesture implements Item {
    final float[][] from, to;
    final int ms;
    boolean started;
    int steps, step;
    long startNs, nextNs;

    Gesture(float[][] from, float[][] to, int ms) {
      this.from = from;
      this.to = to;
      this.ms = ms;
    }

    boolean start(Framework fw) {
      started = true;
      steps = (int) Math.max(1, ms * 1_000_000L / fw.frameNanos());
      startNs = System.nanoTime();
      fw.commands.startGesture(from);
      if (ms == 0) {
        if (!fw.finished()) fw.commands.stepGesture(from, to, 1, 1, 0);
        if (!fw.finished()) fw.commands.finishGesture(from.length);
        return true;
      }
      step = 1;
      nextNs = startNs + (ms * 1_000_000L / steps);
      return false;
    }
  }

  private static final class Typing implements Item {
    final String text;
    int offset;
    long nextNs;
    final StringBuilder delivered;

    Typing(String text, int offset, long nextNs, StringBuilder delivered) {
      this.text = text;
      this.offset = offset;
      this.nextNs = nextNs;
      this.delivered = delivered;
    }
  }

  private record QueuedTap(float x, float y) implements Item {}
  private record QueuedTapText(String text, float fallbackX, float fallbackY) implements Item {}
  private record QueuedCommand(String line) implements Item {}
  private record Deferred(Control.Request request, boolean checked, String line, long sinceNs) implements Item {}

  private final ArrayDeque<Item> queue = new ArrayDeque<>();

  boolean busy() {
    return !queue.isEmpty();
  }

  long nextDelayNanos() {
    Item head = queue.peek();
    if (head == null) return Long.MAX_VALUE;
    if (head instanceof Gesture g) {
      if (!g.started) return 0;
      return Math.max(0L, g.nextNs - System.nanoTime());
    }
    if (head instanceof Typing t) {
      if (t.nextNs == 0) return 0;
      return Math.max(0L, t.nextNs - System.nanoTime());
    }
    return 0;
  }

  /**
   * Handles commands that belong on the interruptible script queue.
   *
   * @return {@code null} when the caller should run the command immediately; {@code DEFERRED} when
   *     the request's answer will be completed later; otherwise the immediate reply string.
   */
  static final String DEFERRED = new String("DEFERRED");

  String tryHandle(Control.Request request, boolean checked, String line, Framework fw) {
    if (fw.finished()) return null;
    int space = line.indexOf(' ');
    String verb = space < 0 ? line : line.substring(0, space);
    String arg = space < 0 ? "" : line.substring(space + 1);
    Screen top = fw.stack.peek();
    boolean launcher = fw.launcher.isShown();
    // Remote activities forward synchronously to the child process (work sent to another process cannot be recalled).
    if (top != null && top.remote != null && !top.remoteEnded && !launcher) {
      if (busy() && defersBehindInput(verb, arg)) {
        queue.add(new Deferred(request, checked, line, System.nanoTime()));
        return DEFERRED;
      }
      return null;
    }
    if (top == null && !launcher) return null;
    if (fw.behind.refuses(verb)) return null;
    switch (verb) {
      case "drag", "swipe" -> {
        if (launcher) {
          if (!busy()) return null;
          int[] n = Commands.numbers(arg, 4, 5);
          if (n == null) return "error: usage: " + verb + " X Y X2 Y2 [MS]";
          if (n.length == 5 && n[4] < 0) return "error: negative duration";
          queue.add(new QueuedCommand(line));
          return "ok";
        }
        int[] n = Commands.numbers(arg, 4, 5);
        if (n == null) return "error: usage: " + verb + " X Y X2 Y2 [MS]";
        if (n.length == 5 && n[4] < 0) return "error: negative duration";
        int ms = n.length == 5 ? n[4] : 300;
        if (ms == 0 && !busy()) return null;
        if (fw.vm.recorder != null) fw.vm.recorder.maybeCheckpoint(fw, true);
        Gesture g = new Gesture(new float[][]{{n[0], n[1]}}, new float[][]{{n[2], n[3]}}, ms);
        if (queue.isEmpty()) {
          if (!g.start(fw)) queue.add(g);
        } else {
          queue.add(g);
        }
        return "ok";
      }
      case "pinch" -> {
        int[] n = Commands.numbers(arg, 4, 5);
        if (n == null) return "error: usage: pinch CX CY FROM TO [MS]";
        if (n[2] <= 0 || n[3] <= 0 || n.length == 5 && n[4] < 0) return "error: invalid pinch";
        int ms = n.length == 5 ? n[4] : 300;
        if (ms == 0 && !busy()) return null;
        if (fw.vm.recorder != null) fw.vm.recorder.maybeCheckpoint(fw, true);
        float a = n[2] / 2f, b = n[3] / 2f;
        Gesture g = new Gesture(new float[][]{{n[0] - a, n[1]}, {n[0] + a, n[1]}},
            new float[][]{{n[0] - b, n[1]}, {n[0] + b, n[1]}}, ms);
        if (queue.isEmpty()) {
          if (!g.start(fw)) queue.add(g);
        } else {
          queue.add(g);
        }
        return "ok";
      }
      case "type", "type64" -> {
        String text = arg;
        if (verb.equals("type64")) {
          try {
            text = StandardCharsets.UTF_8.newDecoder().decode(
                ByteBuffer.wrap(Base64.getDecoder().decode(arg))).toString();
          } catch (IllegalArgumentException | CharacterCodingException e) {
            return "error: expected base64 UTF-8 text";
          }
        }
        if (queue.isEmpty()) {
          if (text.length() <= SYNC_TYPE_LIMIT) return null;
          if (fw.vm.recorder != null) fw.vm.recorder.maybeCheckpoint(fw, true);
          int step = Character.charCount(text.codePointAt(0));
          String first = text.substring(0, step);
          if (!commitChunk(fw, first)) return "error: no focused text field";
          StringBuilder delivered = new StringBuilder(first);
          if (step < text.length()) {
            queue.add(new Typing(text, step, System.nanoTime() + TYPE_INTERVAL_NS, delivered));
          } else {
            recordTyped(fw, delivered);
          }
          return "ok";
        }
        queue.add(new Typing(text, 0, 0L, new StringBuilder()));
        return "ok";
      }
      case "tap" -> {
        if (!busy()) return null;
        int[] n = Commands.numbers(arg, 2, 2);
        if (n == null) return "error: usage: tap X Y";
        queue.add(new QueuedTap(n[0], n[1]));
        return "ok";
      }
      case "tap-text" -> {
        if (!busy()) return null;
        if (arg.isBlank()) return "error: usage: tap-text TEXT";
        int[] at = launcher ? fw.launcher.match(arg) : fw.windows.match(arg);
        if (at == null) return "error: not found: " + arg;
        queue.add(new QueuedTapText(arg, at[0], at[1]));
        return "tapped " + at[0] + "," + at[1];
      }
      case "key" -> {
        if (!busy()) return null;
        String err = Commands.validateKey(arg);
        if (err != null) return err;
        queue.add(new QueuedCommand(line));
        return "ok";
      }
      case "back" -> {
        if (!busy()) return null;
        queue.add(new QueuedCommand(line));
        return "ok";
      }
      case "wheel" -> {
        if (!busy()) return null;
        if (Commands.numbers(arg, 3, 4) == null) return "error: usage: wheel X Y DY [DX]";
        queue.add(new QueuedCommand(line));
        return "ok";
      }
      case "hover" -> {
        if (!busy()) return null;
        if (Commands.numbers(arg, 2, 2) == null) return "error: usage: hover X Y";
        queue.add(new QueuedCommand(line));
        return "ok";
      }
      case "rotary" -> {
        if (!busy()) return null;
        try { Float.parseFloat(arg.trim()); }
        catch (NumberFormatException e) { return "error: usage: rotary DELTA"; }
        queue.add(new QueuedCommand(line));
        return "ok";
      }
      case "touch" -> {
        if (!busy()) return null;
        queue.add(new QueuedCommand(line));
        return "ok";
      }
      default -> {
        if (busy() && defersBehindInput(verb, arg)) {
          queue.add(new Deferred(request, checked, line, System.nanoTime()));
          return DEFERRED;
        }
        return null;
      }
    }
  }

  private static boolean defersBehindInput(String verb, String arg) {
    return switch (verb) {
      case "clear-text", "paste", "open", "home", "resume", "lock", "unlock", "recreate", "process-death" -> true;
      case "launcher" -> arg.startsWith("open ") || arg.startsWith("shortcut ");
      case "notifications" -> arg.startsWith("open ") || arg.startsWith("action ") || arg.startsWith("reply ");
      case "widget" -> arg.startsWith("show ") || arg.startsWith("add ") || arg.startsWith("configure ") || arg.startsWith("pin ");
      case "tile", "watchface" -> arg.startsWith("show ");
      case "complication" -> arg.startsWith("tap ");
      default -> false;
    };
  }

  private static boolean commitChunk(Framework fw, String chunk) {
    return fw.launcher.isShown() ? fw.launcher.type(chunk) : fw.input.type(chunk);
  }

  private static void recordTyped(Framework fw, StringBuilder delivered) {
    if (delivered.length() > 0 && ArtRecorder.inputOn && fw.vm.recorder != null && !fw.launcher.isShown()) {
      fw.vm.recorder.recordType(delivered.toString(), fw.input.isPasswordInput(), false);
      delivered.setLength(0);
    }
  }

  /** Advances due scripted input and runs any deferred commands whose preceding input has finished. */
  void step(Framework fw, CommandRunner runner) {
    long now = System.nanoTime();
    // Safety timeout for any deferred command waiting too long behind scripted input.
    if (!queue.isEmpty()) {
      var it = queue.iterator();
      while (it.hasNext()) {
        if (it.next() instanceof Deferred d && now - d.sinceNs > AFTER_INPUT_NS) {
          it.remove();
          boolean edits = d.line.equals("clear-text") || d.line.startsWith("clear-text ");
          String result;
          if (edits) {
            result = "error: earlier input did not finish";
          } else {
            result = runDeferred(fw, d.line, runner);
          }
          complete(d.request, d.checked, result);
        }
      }
    }
    while (!queue.isEmpty() && !fw.finished()) {
      Item head = queue.peek();
      if (head instanceof Gesture g) {
        if (!g.started) {
          if (g.start(fw)) {
            queue.poll();
            continue;
          }
          return;
        }
        if (now < g.nextNs) return;
        boolean ok = fw.commands.stepGesture(g.from, g.to, g.step, g.steps, g.ms);
        if (!ok) {
          queue.poll();
          continue;
        }
        g.step++;
        if (g.step > g.steps) {
          fw.commands.finishGesture(g.from.length);
          queue.poll();
          continue;
        }
        g.nextNs = g.startNs + g.step * (g.ms * 1_000_000L / g.steps);
        return;
      }
      if (head instanceof Typing t) {
        if (t.nextNs != 0 && now < t.nextNs) return;
        if (t.offset >= t.text.length()) {
          recordTyped(fw, t.delivered);
          queue.poll();
          continue;
        }
        if (t.offset == 0 && fw.vm.recorder != null) fw.vm.recorder.maybeCheckpoint(fw, true);
        int count = Character.charCount(t.text.codePointAt(t.offset));
        String cp = t.text.substring(t.offset, t.offset + count);
        if (!commitChunk(fw, cp)) {
          recordTyped(fw, t.delivered);
          queue.poll();
          continue;
        }
        t.delivered.append(cp);
        t.offset += count;
        if (t.offset >= t.text.length()) {
          recordTyped(fw, t.delivered);
          queue.poll();
          continue;
        }
        t.nextNs = now + TYPE_INTERVAL_NS;
        return;
      }
      queue.poll();
      if (head instanceof QueuedTap tap) {
        if (fw.vm.recorder != null) fw.vm.recorder.maybeCheckpoint(fw, true);
        if (fw.launcher.isShown()) fw.launcher.tap(tap.x, tap.y);
        else fw.commands.tap(tap.x, tap.y);
        return;
      }
      if (head instanceof QueuedTapText tap) {
        if (fw.vm.recorder != null) fw.vm.recorder.maybeCheckpoint(fw, true);
        int[] at = fw.launcher.isShown() ? fw.launcher.match(tap.text) : fw.windows.match(tap.text);
        float x = at != null ? at[0] : tap.fallbackX;
        float y = at != null ? at[1] : tap.fallbackY;
        if (fw.launcher.isShown()) fw.launcher.tap(x, y);
        else fw.commands.tap(x, y);
        return;
      }
      if (head instanceof QueuedCommand cmd) {
        try { fw.command(cmd.line); }
        catch (IOException ignored) {}
        return;
      }
      if (head instanceof Deferred d) {
        complete(d.request, d.checked, runDeferred(fw, d.line, runner));
      }
    }
  }

  private static String runDeferred(Framework fw, String line, CommandRunner runner) {
    try { return runner.run(fw.vm, line); }
    catch (IOException | InvalidPathException e) { return "error: " + e.getMessage(); }
  }

  private static void complete(Control.Request request, boolean checked, String result) {
    request.answer().complete((checked ? (result.startsWith("error:") ? "failed " : "ok ") : "") + result);
  }

  /** Cancels active and queued scripted input for a human handoff. */
  void cancel(Framework fw) {
    for (Item item : queue) {
      if (item instanceof Typing t) recordTyped(fw, t.delivered);
      else if (item instanceof Deferred d) complete(d.request, d.checked, "error: dropped by an input handoff");
    }
    queue.clear();
  }

  /** Drops queued scripted input when the app restarts or exits. */
  void clearForRestart(Framework fw) {
    for (Item item : queue) {
      if (item instanceof Typing t) recordTyped(fw, t.delivered);
      else if (item instanceof Deferred d) complete(d.request, d.checked, "error: app restarted");
    }
    queue.clear();
  }
}
