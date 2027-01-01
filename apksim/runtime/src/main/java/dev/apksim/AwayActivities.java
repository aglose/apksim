package dev.apksim;

import android.app.Activity;
import android.content.Intent;
import android.os.Parcel;
import java.io.IOException;
import java.lang.foreign.Arena;
import java.lang.foreign.MemorySegment;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.WeakHashMap;
import java.util.concurrent.ConcurrentLinkedQueue;
import org.robolectric.android.controller.ActivityController;

/**
 * In a process of the app's other than the default one, the activities that run here for their stand-ins there ({@link
 * AwayActivity}): what those ask of them, in order, for Host's loop to do, and the frames that go back.
 */
final class AwayActivities {
  private AwayActivities() {}

  /** What a stand-in asks. */
  static final int START = 1, STATE = 2, NEW_INTENT = 3, RESULT = 4, INPUT = 5, LEAVE = 6, FINISH = 7, ARRANGE = 8, COMMAND = 9, ANSWER_PERMISSIONS = 10, DIM = 11, FOCUS = 12;
  /** What goes back. */
  static final int FRAME = 20, FINISHED = 21, BACK = 22, ANSWER = 23, BARS = 24, PERMISSIONS = 25, PAUSED = 26, TASK = 27;

  /** {@code a}, {@code b}: a STATE's state and the number of the pause it is, a RESULT's request and code, a COMMAND's number, an ANSWER_PERMISSIONS' number. {@code order}: an ARRANGE's stand-ins, bottom first, each before its state, 1 for a RESULT or a NEW_INTENT if the activity comes back with it, 1 for a DIM if a window of another process above it dims, or an ANSWER_PERMISSIONS' results; for a FOCUS, 1 if its stand-in has it. */
  record Ask(int what, int token, Intent intent, int a, int b, SimWindow.Event input, int[] order, String[] command) {}

  private static final ConcurrentLinkedQueue<Ask> ASKED = new ConcurrentLinkedQueue<>();

  /** An activity here: its stand-in's number and the state that one is in, as Host.state has it. */
  private static final class Here {
    final int token;
    volatile int state = 2;
    /** Its window has been drawn: when it hides that later, the picture without it goes out too. */
    boolean seen;
    /** A window of another process above it dims what is below: there is one dim layer, as {@link HwRenderer#draw} has it. */
    boolean dimmedAbove;
    /** Its stand-in's window has the focus, or none has taken it yet. */
    volatile boolean focused = true;

    Here(int token) {
      this.token = token;
    }
  }

  /** Main thread. */
  private static final Map<ActivityController<?>, Here> HERE = Collections.synchronizedMap(new WeakHashMap<>());

  /** What HERE has now: a window of another thread's looper asks too ({@link #behind}). */
  private static List<Map.Entry<ActivityController<?>, Here>> here() {
    List<Map.Entry<ActivityController<?>, Here>> l = new ArrayList<>();
    synchronized (HERE) {
      HERE.forEach((c, h) -> l.add(Map.entry(c, h)));
    }
    return l;
  }

  /** The stand-in whose activity is in front, which this process's frames are for; 0 while none is in view. */
  static volatile int front;

  /** On a binder thread. */
  static void ask(int what, int token, Parcel d) {
    ASKED.add(switch (what) {
      case START -> new Ask(what, token, AppProcesses.intent(d), 0, 0, null, null, null);
      case STATE -> new Ask(what, token, null, d.readInt(), d.readInt(), null, null, null);
      case NEW_INTENT -> {
        int back = d.readInt();
        yield new Ask(what, token, AppProcesses.intent(d), 0, 0, null, new int[] {back}, null);
      }
      case RESULT -> {
        int back = d.readInt(), request = d.readInt(), code = d.readInt();
        yield new Ask(what, token, AppProcesses.intent(d), request, code, null, new int[] {back}, null);
      }
      case INPUT -> new Ask(what, token, null, 0, 0, new SimWindow.Event(d.readInt(), d.readFloat(), d.readFloat(), d.readFloat()), null, null);
      case ARRANGE, DIM, FOCUS -> new Ask(what, token, null, 0, 0, null, d.createIntArray(), null);
      case COMMAND -> new Ask(what, token, null, d.readInt(), 0, null, null, d.createStringArray());
      case ANSWER_PERMISSIONS -> new Ask(what, token, null, d.readInt(), 0, null, d.createIntArray(), null);
      default -> new Ask(what, token, null, 0, 0, null, null, null);
    });
    Host.wake();
  }

  static Ask asked() {
    return ASKED.poll();
  }

  /** What {@link #asked} gives next, which stays; null for none. */
  static Ask next() {
    return ASKED.peek();
  }

  static void started(ActivityController<?> c, int token) {
    HERE.put(c, new Here(token));
    synchronized (OUT) {
      none = false;
    }
    front = token;
  }

  /** The state C's stand-in is in, which is C's. */
  static int state(ActivityController<?> c) {
    Here h = HERE.get(c);
    return h == null ? 2 : h.state;
  }

  static void state(ActivityController<?> c, int state) {
    Here h = HERE.get(c);
    h.state = state;
    if (state != 0) front = h.token;  // the last one said to be in view is the one on top
    else if (front == h.token) front = 0;
  }

  /** ORDER as an ARRANGE has it: the last one in view is in front, and none is when only an activity that has finished was. */
  static void arranged(int[] order) {
    int top = 0;
    for (int i = 0; i < order.length; i += 2) if (order[i + 1] != 0) top = order[i];
    front = top;
  }

  /** ASK, a STATE, is done, or its activity has finished: a stand-in waits for the answer to a pause. */
  static void paused(Ask ask) {
    if (ask.a == 1) AppProcesses.tellAway(null, PAUSED, ask.token, d -> d.writeInt(ask.b));
  }

  /** The stand-in that a frame drawn now is for: 0 until a window of the activity in front is drawn (its own may be hidden, with a dialog in view), as the frame shows the one below. Main thread. */
  static int drawn() {
    int token = front;
    if (token == 0) return 0;
    for (var e : here()) {
      if (e.getValue().token != token) continue;
      if (!e.getValue().seen) {
        e.getValue().seen = drawn(e.getKey().get());
      }
      return e.getValue().seen ? token : 0;
    }
    return 0;
  }

  /** Whether a frame has a window of A in it: its own may be hidden, with a dialog in view. */
  private static boolean drawn(Activity a) {
    for (android.view.View w : Host.rootViews()) if (HwRenderer.drawn(w) && TestActivities.activityOf(w) == a) return true;
    return false;
  }

  /** Whether WINDOW is of an activity here that is not resumed, or whose stand-in has lost the focus: a window of another process may have it then. Any thread. */
  static boolean behind(android.view.View window) {
    if (HERE.isEmpty()) return false;
    Activity a = TestActivities.activityOf(window);
    for (var e : here()) if (a != null && e.getKey().get() == a) return e.getValue().state != 2 || !e.getValue().focused;
    return false;
  }

  /** Whether the one in front lets what is below show, by the theme it has now: it may have set another than the manifest's. Main thread. */
  static boolean seeThrough() {
    for (var e : here()) if (e.getValue().token == front) return Host.seeThrough(e.getKey().get());
    return false;
  }

  /** The other activities here that a frame has in it, each with whether what is below it shows (1) or not, and how many numbers {@link Host#awayTakes} has for it, then those. Main thread. */
  static int[] below() {
    List<Integer> all = new ArrayList<>();
    for (var e : here()) {
      Here h = e.getValue();
      Activity a = e.getKey().get();
      if (h.token == front || h.state == 0 || !drawn(a) && !h.seen) continue;  // one that has hidden all its windows since takes no touches any more
      h.seen = true;  // its stand-in has a picture now: once in front it has to send its own, be it an empty one
      int[] takes = Host.awayTakes(h.token);
      all.addAll(List.of(h.token, Host.seeThrough(a) ? 1 : 0, takes.length));
      for (int t : takes) all.add(t);
    }
    return all.stream().mapToInt(i -> i).toArray();
  }

  /** For the one in front, main thread: {@link Here#dimmedAbove}. */
  static boolean dimmedAbove() {
    for (var e : here()) if (e.getValue().token == front) return e.getValue().dimmedAbove;
    return false;
  }

  static void dimmedAbove(ActivityController<?> c, boolean is) {
    HERE.get(c).dimmedAbove = is;
    for (android.view.View w : Host.rootViews()) w.invalidate();  // for a frame with or without it
  }

  static void focused(ActivityController<?> c, boolean is) {
    HERE.get(c).focused = is;
    ShadowSimWindowManagerImpl.focusTop();
  }

  /** Whether A is the one in front. Main thread. */
  static boolean inFront(Activity a) {
    return is(a, front);
  }

  /** Whether A is the stand-in TOKEN's. Main thread. */
  static boolean is(Activity a, int token) {
    for (var e : here()) if (e.getKey().get() == a) return e.getValue().token == token;
    return false;
  }

  /** The number of the stand-in of C, or 0. */
  static int token(ActivityController<?> c) {
    Here h = c == null ? null : HERE.get(c);
    return h == null ? 0 : h.token;
  }

  static void finished(int token, int code, Intent data) {
    AppProcesses.tellAway(null, FINISHED, token, d -> {
      d.writeInt(code);
      d.writeTypedObject(data, 0);
    });
  }

  /** Back on A, started as the launcher starts one: if it is the task's root, its task goes to the back. The default process knows. */
  static void back(ActivityController<?> c) {
    int token = token(c);
    if (token != 0) AppProcesses.tellAway(null, BACK, token, d -> {});
  }

  private static int[] bars;
  private static int barsOf;

  /** The bars as the app wants them in the window in front, for the default process, which draws them. Each loop turn. */
  static void bars(java.util.List<android.view.View> roots) {
    int token = front;
    if (token == 0) return;
    int[] asked = SystemBars.asked(roots);
    if (asked == null || token == barsOf && java.util.Arrays.equals(asked, bars)) return;
    bars = asked;
    barsOf = token;
    AppProcesses.tellAway(null, BARS, token, d -> d.writeIntArray(asked));
  }

  /** Done as any control command, in Host's loop. */
  static void command(Ask ask) {
    if (!ask.command[0].equals(AwayCommands.UI_DUMP)) {
      submit(ask);
      return;
    }
    Thread t = new Thread(() -> {  // it waits first, as the shell's own does (AdbShell), and takes no client's `settle` away
      try {
        ShadowSimUiAutomation.liveSettle(1000);
      } finally {
        submit(ask);
      }
    }, "apksim-ui-dump");
    t.setDaemon(true);
    t.start();
  }

  private static void submit(Ask ask) {
    Control.submit(new Control.Pending(ask.command, (reply, failed) -> {
      boolean tooLong = reply != null && reply.length() > BinderLink.MAX_TEXT;  // the frame would end the connection
      String answer = tooLong ? Answers.failed("error: the answer of the activity's process is too long: " + reply.length() + " characters") : reply;
      AppProcesses.tellAway(null, ANSWER, ask.token, d -> {
        d.writeInt(ask.a);
        d.writeString(answer);
        d.writeInt(failed || tooLong ? 1 : 0);
      });
    }));
  }

  // ---------------------------------------------------------------- frames

  /** Guards what follows. */
  private static final Object OUT = new Object();
  /** A file of two pictures: one that the default process may be reading, and the last one drawn. */
  private static MemorySegment out;
  private static Arena mapped;
  private static Path file;
  private static int width, height;
  /** Whether this process has no activity any more. */
  private static boolean none;
  private static int reading = -1;
  private static int[] next;  // token, index, width, height, FRAME's flags
  private static int[] nextTakes, nextBelow;
  private static Thread sender;
  /** Files of another size, to be deleted once the frame that is on its way is there. */
  private static final java.util.List<Path> OLD = new java.util.ArrayList<>();

  private static void delete(Path file) {
    try {
      Files.deleteIfExists(file);
    } catch (IOException e) {
      // it goes with the scratch folder
    }
  }

  /** From the raster thread. The last frame always goes out; one that a newer one overtakes does not. */
  static void frame(int token, ByteBuffer pixels, int w, int h, int[] takes, int[] below, int flags) {
    synchronized (OUT) {
      if (none) return;
      long size = 4L * w * h;
      if (w != width || h != height) {
        try {
          allocate(2 * size);
        } catch (IOException | InternalError e) {
          if (!failed) System.err.println("[apksim] the screen cannot go to the app's default process: " + e);
          failed = true;
          return;
        }
        failed = false;
        width = w;
        height = h;
        reading = -1;
      }
      int index = reading == 0 ? 1 : 0;
      MemorySegment.copy(MemorySegment.ofBuffer(pixels.duplicate().rewind()), 0, out, index * size, size);
      next = new int[] {token, index, w, h, flags};
      nextTakes = takes;
      nextBelow = below;
      if (sender == null) {
        sender = new Thread(AwayActivities::send, "apksim-screen");
        sender.setDaemon(true);
        sender.start();
      }
      OUT.notifyAll();
    }
  }

  /** Whether a picture has yet to reach the default process. */
  static boolean sending() {
    synchronized (OUT) {
      return next != null || reading >= 0;
    }
  }

  private static boolean failed;

  /** The last activity here has ended: the pictures go, as the process may stay for long. */
  static void ended() {
    synchronized (OUT) {
      none = true;  // a frame the raster thread still has is of that activity
      width = height = 0;
      next = null;
      if (mapped == null) return;
      mapped.close();
      mapped = null;
      out = null;
      try {
        Files.deleteIfExists(file);  // one on its way finds no file, and its stand-in has ended
      } catch (IOException e) {
        // it goes with the scratch folder
      }
    }
  }

  private static void allocate(long size) throws IOException {
    width = height = 0;
    next = null;  // one of the file that goes
    if (mapped != null) mapped.close();
    mapped = null;
    if (reading >= 0) OLD.add(file);  // the default process may be about to open it
    else if (file != null) delete(file);  // it unmaps it with the next picture
    file = Files.createTempFile(Storage.scratch(), "screen", ".raw");
    try (FileChannel c = FileChannel.open(file, StandardOpenOption.READ, StandardOpenOption.WRITE)) {
      SharedFrames.fill(c, size);
      Arena arena = Arena.ofShared();
      out = c.map(FileChannel.MapMode.READ_WRITE, 0, size, arena);
      mapped = arena;
    } finally {
      if (mapped == null) Files.deleteIfExists(file);
    }
  }

  private static void send() {
    ThreadQos.ui();
    while (true) {
      int[] f, takes, below;
      String path;
      synchronized (OUT) {
        try {
          while (next == null) OUT.wait();
        } catch (InterruptedException e) {
          return;
        }
        f = next;
        takes = nextTakes;
        below = nextBelow;
        next = null;
        reading = f[1];
        path = file.toString();
      }
      AppProcesses.showAway(f[0], path, f[1], f[2], f[3], takes, below, f[4]);
      synchronized (OUT) {
        if (path.equals(file.toString())) reading = -1;
        OLD.forEach(AwayActivities::delete);
        OLD.clear();
      }
    }
  }
}
