package dev.apksim.xr;

import android.os.Binder;
import android.os.IBinder;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * What the headset knows of the user and the room: where the head is, the {@link Room}'s surfaces, and the anchors the
 * app put down, of which it keeps the persisted ones in the data slot, as a headset does over restarts.
 */
final class Perception {
  /** Between the eyes, half of it. */
  private static final float EYE = 0.032f;
  private static final float[] ONE = {1, 1, 1};
  private static final String FILE = "xr-anchors";

  private static float[] headAt = {0, 0, 1.5f};
  private static float headYaw;
  private static float headPitch;

  private record Pose(float[] at, float[] turned) {}

  /** An anchor's name between the app's libraries. */
  private static final class Token extends Binder {
    final long anchor;

    Token(long anchor) {
      this.anchor = anchor;
    }
  }

  private static final Map<Long, Pose> anchors = new LinkedHashMap<>();
  private static final Map<Long, UUID> names = new LinkedHashMap<>();
  private static Map<UUID, Pose> persisted;
  private static long nextAnchor = 1000;

  private Perception() {}

  // ---------------------------------------------------------------- the user's side

  static synchronized void head(float[] at, float yaw, float pitch) {
    headAt = at;
    headYaw = yaw;
    headPitch = pitch;
  }

  static synchronized String head() {
    return "head " + XrScene.numbers(headAt) + ", yaw " + XrScene.round(headYaw) + ", pitch " + XrScene.round(headPitch);
  }

  static synchronized void reset() {
    head(new float[] {0, 0, 1.5f}, 0, 0);
  }

  /** Between tests: the persisted ones are read again from the data slot. */
  static synchronized void clear() {
    reset();
    anchors.clear();
    names.clear();
    persisted = null;
  }

  static synchronized String anchors() {
    return anchors.size() + " anchors, " + persisted().size() + " persisted";
  }

  /** The user clears the room's map: the anchors that apps kept are gone. */
  static synchronized void clearAnchors() {
    persisted().clear();
    save();
  }

  static synchronized Map<String, Object> info() {
    Map<String, Object> m = new LinkedHashMap<>();
    m.put("head", List.of(headAt[0], headAt[1], headAt[2], headYaw, headPitch));
    m.put("planes", Room.SURFACES.size());
    m.put("anchors", anchors.size());
    m.put("persistedAnchors", persisted().size());
    return m;
  }

  static synchronized float[] anchorMatrix(IBinder token) {
    Pose p = token instanceof Token t ? anchors.get(t.anchor) : null;
    return p == null ? null : XrMath.compose(p.at, p.turned, ONE);
  }

  private static Map<UUID, Pose> persisted() {
    if (persisted != null) return persisted;
    persisted = new LinkedHashMap<>();
    Path f = dev.apksim.Host.deviceFile(FILE);
    if (f == null || !Files.exists(f)) return persisted;
    try {
      for (String line : Files.readAllLines(f)) {
        String[] v = line.split(" ");
        float[] n = new float[7];
        for (int i = 0; i < 7; i++) n[i] = Float.parseFloat(v[i + 1]);
        persisted.put(UUID.fromString(v[0]), new Pose(new float[] {n[0], n[1], n[2]}, new float[] {n[3], n[4], n[5], n[6]}));
      }
    } catch (IOException | RuntimeException e) {
      System.err.println("[apksim] xr: the persisted anchors were not read: " + e);
    }
    return persisted;
  }

  private static void save() {
    Path f = dev.apksim.Host.deviceFile(FILE);
    if (f == null) return;
    List<String> lines = new ArrayList<>();
    persisted.forEach((id, p) -> {
      StringBuilder b = new StringBuilder(id.toString());
      for (float v : p.at) b.append(' ').append(v);
      for (float v : p.turned) b.append(' ').append(v);
      lines.add(b.toString());
    });
    try {
      Files.write(f, lines);
    } catch (IOException e) {
      System.err.println("[apksim] xr: the persisted anchors were not saved: " + e);
    }
  }

  // ---------------------------------------------------------------- the library's natives

  /** The library's error codes. */
  private static final long FAILED = -2, NOT_SUPPORTED = -8;

  /** Of what Session.configure asks for, by its place in nativeConfigureSession: what no app gets here. */
  private static final int[] UNSUPPORTED = {1, 3, 5, 6, 7, 9, 11};  // hands, depth, face, eyes, objects, geospatial, QR codes

  /** A native method of androidx.xr.runtime.openxr or androidx.xr.arcore.openxr; null is 0, false or null. */
  static synchronized Object call(String name, Class<?> owner, Object[] a) {
    Kotlin k = new Kotlin(owner.getClassLoader());
    switch (name) {
      case "nativeCreateOpenXrInstanceManager", "nativeGetOpenXrInstanceHandle", "nativeGetGetInstanceProcAddr",
           "nativeGetPointer", "nativeGetXrSessionHandle":
        return 1L;
      case "nativeGetPreferredBlendMode":
        return k.constant("androidx.xr.runtime.interfaces.DisplayBlendMode", "ALPHA_BLEND");
      case "nativeInit", "nativeDeInit", "nativePause", "nativeIsRenderingModeSupported",
           "nativeDestroyAnchor":
        if (name.equals("nativeDestroyAnchor")) forget((long) a[0]);
        return true;
      case "nativeIsHandTrackingSupported":
        return false;
      case "nativeConfigureSession":
        for (int i : UNSUPPORTED) {
          if ((int) a[i] != 0) return NOT_SUPPORTED;
        }
        return 0L;
      case "nativeGetXrTimeNow":
        return android.os.SystemClock.uptimeNanos();
      case "nativeGetDeviceState":
        return k.make("androidx.xr.arcore.openxr.DeviceState", k.tracking(), k.pose(headAt, head(0)));
      case "nativeGetViewCameras": {
        Object[] eyes = (Object[]) java.lang.reflect.Array.newInstance(k.type("androidx.xr.arcore.openxr.ViewCameraState"), 2);
        for (int i = 0; i < 2; i++) {
          float[] at = head(i == 0 ? -EYE : EYE);
          // Wider towards the ear than towards the nose, as a headset's lenses are.
          float in = 0.70f, out = 0.82f;
          eyes[i] = k.make("androidx.xr.arcore.openxr.ViewCameraState", k.pose(XrMath.origin(at), at),
              k.make("androidx.xr.runtime.math.FieldOfView", i == 0 ? -out : -in, i == 0 ? in : out, 0.75f, -0.75f));
        }
        return eyes;
      }
      case "nativeGetPlanes":
        return Room.SURFACES.stream().mapToLong(Room.Surface::id).toArray();
      case "nativeGetPlaneType":
        return Room.surface((long) a[0]).type();
      case "nativeGetPlaneState": {
        Room.Surface s = Room.surface((long) a[0]);
        if (s == null) return null;
        float x = s.width() / 2, z = s.depth() / 2;
        Object[] vertices = (Object[]) java.lang.reflect.Array.newInstance(k.type("androidx.xr.runtime.math.Vector2"), 4);
        float[][] at = {{-x, -z}, {x, -z}, {x, z}, {-x, z}};
        for (int i = 0; i < 4; i++) vertices[i] = k.make("androidx.xr.runtime.math.Vector2", at[i][0], at[i][1]);
        return k.make("androidx.xr.arcore.openxr.PlaneState", k.tracking(),
            k.constant("androidx.xr.arcore.runtime.Plane$Label", s.label()), k.pose(s.middle(), s.matrix()),
            k.make("androidx.xr.runtime.math.FloatSize2d", s.width(), s.depth()), vertices, 0L);
      }
      case "nativeHitTest": {
        float[] from = {(float) a[1], (float) a[2], (float) a[3]}, to = XrMath.unit(new float[] {(float) a[4], (float) a[5], (float) a[6]});
        List<Map.Entry<Float, Room.Surface>> met = new ArrayList<>();
        for (Room.Surface s : Room.SURFACES) {
          float t = s.meets(from, to);
          if (!Float.isNaN(t)) met.add(Map.entry(t, s));
        }
        met.sort(Map.Entry.comparingByKey());
        int n = Math.min((int) a[0], met.size());
        Object[] hits = (Object[]) java.lang.reflect.Array.newInstance(k.type("androidx.xr.arcore.openxr.HitData"), n);
        for (int i = 0; i < n; i++) {
          Room.Surface s = met.get(i).getValue();
          hits[i] = k.make("androidx.xr.arcore.openxr.HitData", k.pose(XrMath.along(from, to, met.get(i).getKey()), s.matrix()), s.id());
        }
        return hits;
      }
      case "nativeCreateAnchor":
        return a.length == 2 ? anchor(k.pose(a[0])) : (Object) FAILED;  // the other is the geospatial one
      case "nativeCreateAnchorForPlane": {
        Room.Surface s = Room.surface((long) a[0]);
        if (s == null) return FAILED;
        Pose on = k.pose(a[1]);  // on the plane
        float[] world = XrMath.multiply(s.matrix(), XrMath.compose(on.at, on.turned, ONE));
        return anchor(new Pose(XrMath.origin(world), XrMath.rotationOf(world)));
      }
      case "nativeGetAnchorState": {
        Pose p = anchors.get((long) a[0]);
        return p == null
            ? k.make("androidx.xr.arcore.openxr.AnchorState", k.constant("androidx.xr.arcore.runtime.TrackingState", "STOPPED"), null)
            : k.make("androidx.xr.arcore.openxr.AnchorState", k.tracking(), k.pose(p.at, XrMath.compose(p.at, p.turned, ONE)));
      }
      case "nativeGetAnchorToken":
        return new Token((long) a[0]);
      case "nativePersistAnchor": {
        Pose p = anchors.get((long) a[0]);
        if (p == null) return null;
        UUID id = names.computeIfAbsent((long) a[0], x -> UUID.randomUUID());
        persisted().put(id, p);
        save();
        return bytes(id);
      }
      case "nativeGetPersistenceState":
        return k.constant("androidx.xr.arcore.runtime.Anchor$PersistenceState", persisted().containsKey((UUID) a[0]) ? "PERSISTED" : "NOT_PERSISTED");
      case "nativeGetPersistedAnchorUuids":
        return persisted().keySet().stream().map(Perception::bytes).toArray(byte[][]::new);
      case "nativeLoadAnchor": {
        Pose p = persisted().get((UUID) a[0]);
        if (p == null) return FAILED;
        long id = anchor(p);
        names.put(id, (UUID) a[0]);
        return id;
      }
      case "nativeUnpersistAnchor": {
        boolean had = persisted().remove((UUID) a[0]) != null;
        if (had) save();
        return had;
      }
      case "nativeGetAugmentedObjects", "nativeGetAugmentedImages", "nativeGetQrCodes":
        return new long[0];
      default:
        return null;  // not tracked, not supported, or nothing to say
    }
  }

  private static long anchor(Pose p) {
    anchors.put(nextAnchor, p);
    return nextAnchor++;
  }

  private static void forget(long anchor) {
    anchors.remove(anchor);
    names.remove(anchor);
  }

  private static byte[] bytes(UUID id) {
    return ByteBuffer.allocate(16).putLong(id.getMostSignificantBits()).putLong(id.getLeastSignificantBits()).array();
  }

  /** The head, or an eye so far to its right, as a transform. */
  private static float[] head(float right) {
    float[] m = XrMath.compose(headAt, XrMath.rotation(headYaw, headPitch), ONE);
    float[] at = XrMath.point(m, right, 0, 0);
    System.arraycopy(at, 0, m, 12, 3);
    return m;
  }

  /** The library's own classes, which its keep rules leave their names, as its real natives need too. */
  private record Kotlin(ClassLoader loader) {
    Class<?> type(String name) {
      try {
        return Class.forName(name, true, loader);
      } catch (ClassNotFoundException e) {
        throw new IllegalStateException(e);
      }
    }

    Object make(String name, Object... args) {
      for (java.lang.reflect.Constructor<?> c : type(name).getDeclaredConstructors()) {
        Class<?>[] p = c.getParameterTypes();
        boolean fits = p.length == args.length;
        for (int i = 0; fits && i < p.length; i++) fits = args[i] == null ? !p[i].isPrimitive() : takes(p[i], args[i]);
        if (!fits) continue;
        try {
          c.setAccessible(true);
          return c.newInstance(args);
        } catch (ReflectiveOperationException e) {
          throw new IllegalStateException(name, e);
        }
      }
      throw new IllegalStateException("no constructor of " + name + " for " + args.length + " values");
    }

    private static boolean takes(Class<?> p, Object v) {
      return p.isInstance(v) || p == float.class && v instanceof Float || p == long.class && v instanceof Long;
    }

    /** A constant that is a static field of its class, or of its companion's getter. */
    Object constant(String name, String constant) {
      try {
        java.lang.reflect.Field f = type(name).getDeclaredField(constant);
        f.setAccessible(true);
        return f.get(null);
      } catch (ReflectiveOperationException e) {
        throw new IllegalStateException(name + "." + constant, e);
      }
    }

    Object tracking() {
      return constant("androidx.xr.arcore.runtime.TrackingState", "TRACKING");
    }

    Object pose(float[] at, float[] turned) {
      float[] q = XrMath.rotationOf(turned);
      return make("androidx.xr.runtime.math.Pose", make("androidx.xr.runtime.math.Vector3", at[0], at[1], at[2]),
          make("androidx.xr.runtime.math.Quaternion", q[0], q[1], q[2], q[3]));
    }

    Pose pose(Object pose) {
      Object t = get(pose, "getTranslation"), r = get(pose, "getRotation");
      return new Pose(new float[] {(float) get(t, "getX"), (float) get(t, "getY"), (float) get(t, "getZ")},
          new float[] {(float) get(r, "getX"), (float) get(r, "getY"), (float) get(r, "getZ"), (float) get(r, "getW")});
    }

    private static Object get(Object from, String getter) {
      try {
        return from.getClass().getMethod(getter).invoke(from);
      } catch (ReflectiveOperationException e) {
        throw new IllegalStateException(e);
      }
    }
  }
}
