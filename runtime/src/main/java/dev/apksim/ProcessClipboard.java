package dev.apksim;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.os.Parcel;

/**
 * The clipboard, which the app's processes ({@link AppProcesses}, --processes declared) have together as on a device: what
 * one copies goes to the default process, whose order holds, and from there to each. So the Mac's, which follows the
 * default one's, has it too.
 */
final class ProcessClipboard {
  private ProcessClipboard() {}

  /** Which process set what is on it here ({@link #self}), and as its how many-th; null before the first. */
  private static String from;
  private static int number;
  /** How many this process has set. */
  private static int own;
  /** This thread puts another process's here. */
  private static final ThreadLocal<Boolean> TAKING = new ThreadLocal<>();
  private static final ClipboardManager.OnPrimaryClipChangedListener COPIED = ProcessClipboard::copied;

  /** With its pid: one that is started again counts from one again. */
  private static String self() {
    return AppProcesses.self() + " " + android.os.Process.myPid();
  }

  private static ClipboardManager clipboard() {
    return org.robolectric.RuntimeEnvironment.getApplication().getSystemService(ClipboardManager.class);
  }

  /** From here on what this process copies is told. */
  static synchronized void follow() {
    ClipboardManager c = clipboard();
    c.removePrimaryClipChangedListener(COPIED);  // a test's end takes all listeners away
    c.addPrimaryClipChangedListener(COPIED);
    if (from == null && c.hasPrimaryClip()) copied();
  }

  private static void copied() {
    if (TAKING.get() != null) return;
    synchronized (ProcessClipboard.class) {
      from = self();
      number = ++own;
      AppProcesses.tellClipboard();
    }
  }

  static synchronized void write(Parcel to) {
    to.writeString(from);
    if (from == null) return;
    to.writeInt(number);
    to.writeTypedObject(clipboard().getPrimaryClip(), 0);
  }

  /** What {@link #write} wrote in another process, unless it is here already or a later one of this process's is on its way back. Main thread. */
  static synchronized void take(Parcel p) {
    String by = p.readString();
    if (by == null) return;
    int n = p.readInt();
    ClipData clip = p.readTypedObject(ClipData.CREATOR);
    if (n == number && by.equals(from) || n < own && by.equals(self())) return;
    from = by;
    number = n;
    TAKING.set(true);
    try {
      if (clip == null) clipboard().clearPrimaryClip();
      else clipboard().setPrimaryClip(clip);
    } finally {
      TAKING.remove();
    }
    if (!AppProcesses.other()) AppProcesses.tellClipboard();
  }
}
