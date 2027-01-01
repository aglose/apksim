package dev.apksim.gapsfixture;

/** A Kotlin-style object: JNI_OnLoad reads INSTANCE and later calls through a callback. */
public final class PeerHolder {
  public static final PeerHolder INSTANCE = new PeerHolder();

  private PeerHolder() {}

  public native int call(PeerCallback callback);

  /** Looks up methods that return an array, an enum and an app class, and constructs PeerPair. */
  public static native int probe();

  public static byte[] bytes() {
    return new byte[] {7, 8, 9};
  }

  public static PeerKind kind() {
    return PeerKind.HIGH;
  }

  public static PeerKind[] kinds() {
    return PeerKind.values();
  }

  public static String[] names() {
    return new String[] {"a", "b"};
  }

  public static byte[][] grid() {
    return new byte[][] {{1}, {2, 3}};
  }

  public static String filled() {
    String[] out = new String[] {null, null};
    fill(out);
    return String.valueOf(out[0]) + out[1];
  }

  public static native void fill(String[] out);

  public static void missingActivity() {
    throw new android.content.ActivityNotFoundException("gone");
  }

  public static native void raiseMissing();

  public static String caughtMissing() {
    try {
      raiseMissing();
      return "none";
    } catch (android.content.ActivityNotFoundException e) {
      return "activity";
    } catch (Throwable e) {
      return e.getClass().getName();
    }
  }

  public static String recorded;

  public static void record(String text) {
    recorded = text;
  }

  public static String last() {
    return recorded;
  }

  public static PeerPlayer player() {
    return new PeerPlayer();
  }

  public static void startBase() {
    new PeerPlayer().start();
  }

  public static void startChild() {
    new PeerPlayer().startChild();
  }

  public static void closePlayer() {
    new PeerPlayer().close();
  }

  public static int hooked() {
    return new PeerPlayer().callHook();
  }

  public static PeerSink sink() {
    return new PeerSink();
  }

  private static final PeerSink SHARED = new PeerSink();

  public static PeerSink shared() {
    return SHARED;
  }
}
