package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.*;

/** Camera.Parameters is a detached, editable string map. Only setParameters commits it to a device. */
final class CameraParameters {
  static final String TYPE = "Landroid/hardware/Camera$Parameters;";
  private static final String SIZE = "Landroid/hardware/Camera$Size;";
  private static final List<String> FOCUS = List.of("auto", "continuous-picture", "continuous-video", "fixed");
  private final Map<String, String> values = new LinkedHashMap<>();

  record Size(int width, int height) {
    Obj peer(Vm vm) { return Beans.make(vm, SIZE, "width", width, "height", height); }
    @Override public String toString() { return width + "x" + height; }
  }

  private static List<Size> sizes(Camera camera) {
    List<Size> sizes = new ArrayList<>();
    for (int i = 0; i < camera.sizes.length; i += 2) sizes.add(new Size(camera.sizes[i], camera.sizes[i + 1]));
    return sizes;
  }

  CameraParameters(Camera camera) {
    List<Size> sizes = sizes(camera);
    String all = String.join(",", sizes.stream().map(Size::toString).toList());
    for (String key : List.of("picture-size", "preview-size", "video-size")) {
      values.put(key + "-values", all);
      values.put(key, sizes.get(key.equals("picture-size") ? 0 : sizes.size() - 1).toString());
    }
    values.put("preview-format", "yuv420sp");
    values.put("preview-format-values", "yuv420sp");
    values.put("picture-format", "jpeg");
    values.put("picture-format-values", "jpeg");
    values.put("jpeg-quality", "95");
    values.put("rotation", "0");
    values.put("preview-frame-rate", "30");
    values.put("preview-frame-rate-values", "30");
    values.put("preview-fps-range", "30000,30000");
    values.put("preview-fps-range-values", "(15000,30000),(30000,30000)");
    values.put("focus-mode", "auto");
    values.put("focus-mode-values", String.join(",", FOCUS));
    values.put("whitebalance", "auto");
    values.put("whitebalance-values", "auto");
    values.put("flash-mode", "off");
    values.put("flash-mode-values", "off");
  }

  private CameraParameters(CameraParameters other) { values.putAll(other.values); }

  Obj snapshot(Vm vm) {
    Obj peer = vm.allocate(TYPE);
    peer.data = new CameraParameters(this);
    return peer;
  }

  Size size(String key) {
    String[] parts = values.get(key).split("x", -1);
    if (parts.length != 2) throw new Vm.Thrown(new IllegalArgumentException("Invalid camera size"));
    return new Size(Integer.parseInt(parts[0]), Integer.parseInt(parts[1]));
  }

  int number(String key) { return Integer.parseInt(values.get(key)); }

  static int degrees(int angle) {
    if (angle < 0 || angle >= 360 || angle % 90 != 0)
      throw new Vm.Thrown(new IllegalArgumentException("Invalid rotation " + angle));
    return angle;
  }

  CameraParameters checked(Camera camera) {
    // Never use a caller's editable *-values lists to validate dimensions before allocating a frame.
    List<Size> supported = sizes(camera);
    try {
      if (supported.contains(size("preview-size")) && supported.contains(size("picture-size"))
          && "yuv420sp".equals(values.get("preview-format")) && "jpeg".equals(values.get("picture-format"))
          && FOCUS.contains(values.get("focus-mode")) && "off".equals(values.get("flash-mode"))
          && number("jpeg-quality") >= 1 && number("jpeg-quality") <= 100 && number("preview-frame-rate") == 30
          && List.of("15000,30000", "30000,30000").contains(values.get("preview-fps-range"))) {
        degrees(number("rotation"));
        return new CameraParameters(this);
      }
    } catch (NumberFormatException | NullPointerException ignored) {
      // Missing or malformed entries after unflatten.
    }
    throw new Vm.Thrown(new RuntimeException("setParameters failed"));
  }

  static Object call(Vm vm, String method, Obj self, Object[] a) {
    if (self == null || !(self.data instanceof CameraParameters p)) return Platform.MISSING;
    Map<String, String> v = p.values;
    String name = method.substring(0, method.indexOf('('));
    switch (name) {
      case "flatten" -> {
        StringJoiner out = new StringJoiner(";");
        v.forEach((k, value) -> out.add(k + "=" + value));
        return out.toString();
      }
      case "unflatten" -> {
        v.clear();
        for (String entry : ((String) a[0]).split(";")) {
          int i = entry.indexOf('=');
          if (i > 0) v.put(entry.substring(0, i), entry.substring(i + 1));
        }
      }
      case "get" -> { return v.get(a[0]); }
      case "getInt" -> { return p.number((String) a[0]); }
      case "set" -> v.put((String) a[0], String.valueOf(a[1]));
      case "remove" -> v.remove(a[0]);
      case "getSupportedPreviewSizes", "getSupportedPictureSizes", "getSupportedVideoSizes" -> {
        List<Obj> out = new ArrayList<>();
        for (Size size : sizes(Camera.of(vm))) out.add(size.peer(vm));
        return out;
      }
      case "getPreviewSize", "getPreferredPreviewSizeForVideo" -> { return p.size("preview-size").peer(vm); }
      case "getPictureSize" -> { return p.size("picture-size").peer(vm); }
      case "setPreviewSize" -> v.put("preview-size", a[0] + "x" + a[1]);
      case "setPictureSize" -> v.put("picture-size", a[0] + "x" + a[1]);
      case "getSupportedPreviewFormats" -> { return List.of(17); }
      case "getSupportedPictureFormats" -> { return List.of(256); }
      case "getPreviewFormat" -> { return 17; }
      case "getPictureFormat" -> { return 256; }
      case "setPreviewFormat", "setPictureFormat" -> {
        boolean preview = name.equals("setPreviewFormat");
        if ((int) a[0] != (preview ? 17 : 256)) throw new Vm.Thrown(new IllegalArgumentException("Unsupported format"));
        v.put(preview ? "preview-format" : "picture-format", preview ? "yuv420sp" : "jpeg");
      }
      case "getSupportedPreviewFrameRates" -> { return List.of(30); }
      case "setPreviewFrameRate" -> v.put("preview-frame-rate", a[0].toString());
      case "getPreviewFrameRate" -> { return p.number("preview-frame-rate"); }
      case "getSupportedPreviewFpsRange" -> { return List.of(new int[]{15000, 30000}, new int[]{30000, 30000}); }
      case "setPreviewFpsRange" -> v.put("preview-fps-range", a[0] + "," + a[1]);
      case "getPreviewFpsRange" -> {
        int[] pair = (int[]) a[0];
        if (pair.length != 2) throw new Vm.Thrown(new IllegalArgumentException("Expected two values"));
        String[] range = v.get("preview-fps-range").split(",");
        pair[0] = Integer.parseInt(range[0]);
        pair[1] = Integer.parseInt(range[1]);
      }
      case "getSupportedFocusModes" -> { return new ArrayList<>(FOCUS); }
      case "getFocusMode" -> { return v.get("focus-mode"); }
      case "setFocusMode" -> v.put("focus-mode", (String) a[0]);
      case "getSupportedFlashModes" -> { return List.of("off"); }
      case "getFlashMode" -> { return v.get("flash-mode"); }
      case "setFlashMode" -> v.put("flash-mode", (String) a[0]);
      case "getSupportedWhiteBalance" -> { return List.of("auto"); }
      case "getWhiteBalance" -> { return v.get("whitebalance"); }
      case "setWhiteBalance" -> v.put("whitebalance", (String) a[0]);
      case "setRecordingHint" -> v.put("recording-hint", Boolean.toString((int) a[0] != 0));
      case "setRotation" -> v.put("rotation", Integer.toString(degrees((int) a[0])));
      case "setJpegQuality" -> v.put("jpeg-quality", a[0].toString());
      case "getJpegQuality" -> { return p.number("jpeg-quality"); }
      case "isZoomSupported", "isSmoothZoomSupported", "getMaxZoom", "getZoom", "getMaxNumFocusAreas",
           "getMaxNumMeteringAreas", "getMaxNumDetectedFaces", "isVideoStabilizationSupported",
           "isVideoSnapshotSupported", "isAutoExposureLockSupported", "isAutoWhiteBalanceLockSupported",
           "getMinExposureCompensation", "getMaxExposureCompensation", "getExposureCompensation" -> { return 0; }
      case "getZoomRatios" -> { return List.of(100); }
      default -> { return Platform.MISSING; }
    }
    return null;
  }
}
