package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.*;
import static dev.apksim.art.Camera.*;

/** Camera2 metadata keys with the same Android name refer to the same control across request and result. */
final class CameraMetadata {
  static final String CHARACTERISTICS = P + "CameraCharacteristics;", BUILDER = P + "CaptureRequest$Builder;";
  static final String REQUEST = P + "CaptureRequest;", RESULT = P + "CaptureResult;", TOTAL = P + "TotalCaptureResult;";
  private static final String RANGE = "Landroid/util/Range;";
  private final Map<String, Object> values = new LinkedHashMap<>();
  final Set<Obj> targets = new LinkedHashSet<>();
  private Object tag;
  private Obj request;
  private long frame;
  private int sequence;
  private final String id;

  private CameraMetadata(String id) { this.id = id; }
  private CameraMetadata(CameraMetadata other) {
    this(other.id);
    values.putAll(other.values);
    tag = other.tag;
    targets.addAll(other.targets);
  }

  private Obj peer(Vm vm, String type) {
    Obj p = vm.allocate(type);
    p.data = this;
    return p;
  }
  private void put(String key, Object value) { values.put(CameraKeys.name(key), Interpreter.boxed(value)); }
  int number(String key, int fallback) {
    Object value = Interpreter.identity(values.get(CameraKeys.name(key)));
    return value instanceof Number n ? n.intValue() : fallback;
  }
  private static Obj range(Vm vm, Object a, Object b) {
    return vm.construct(RANGE, "(Ljava/lang/Comparable;Ljava/lang/Comparable;)V", Interpreter.boxed(a), Interpreter.boxed(b));
  }

  static Obj characteristics(Camera camera, String id) {
    Vm vm = camera.vm;
    CameraMetadata m = new CameraMetadata(id);
    boolean front = id.equals("1");
    m.put("LENS_FACING", front ? 0 : 1);
    m.put("SENSOR_ORIENTATION", front ? 270 : 90);
    m.put("INFO_SUPPORTED_HARDWARE_LEVEL", 0); // LIMITED
    m.put("SENSOR_INFO_ACTIVE_ARRAY_SIZE", camera.crop());
    m.put("SENSOR_INFO_PIXEL_ARRAY_SIZE", vm.construct("Landroid/util/Size;", "(II)V", camera.width, camera.height));
    m.put("CONTROL_AE_AVAILABLE_MODES", new int[]{0, 1});
    m.put("CONTROL_AF_AVAILABLE_MODES", new int[]{0, 1, 4});
    m.put("CONTROL_AWB_AVAILABLE_MODES", new int[]{0, 1});
    m.put("FLASH_INFO_AVAILABLE", false);
    m.put("REQUEST_AVAILABLE_CAPABILITIES", new int[]{0});
    m.put("SCALER_STREAM_CONFIGURATION_MAP", vm.construct(P + "params/StreamConfigurationMap;", "([I)V", camera.sizes));
    Object[] fps = {range(vm, 15, 30), range(vm, 30, 30)};
    vm.registerArray(fps, "[" + RANGE);
    m.put("CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES", fps);
    m.put("CONTROL_AE_COMPENSATION_RANGE", range(vm, 0, 0));
    m.put("CONTROL_AE_COMPENSATION_STEP", vm.construct("Landroid/util/Rational;", "(II)V", 1, 1));
    m.put("SCALER_AVAILABLE_MAX_DIGITAL_ZOOM", 1f);
    m.put("CONTROL_ZOOM_RATIO_RANGE", range(vm, 1f, 1f));
    for (String mode : List.of("AE", "AF", "AWB")) m.put("CONTROL_MAX_REGIONS_" + mode, 0);
    m.put("SENSOR_INFO_TIMESTAMP_SOURCE", 1);
    m.put("LENS_INFO_MINIMUM_FOCUS_DISTANCE", 0f);
    return m.peer(vm, CHARACTERISTICS);
  }

  static Obj builder(Camera camera, String id, int template) {
    if (template < 1 || template > 5) throw new Vm.Thrown(new IllegalArgumentException("Unsupported request template"));
    CameraMetadata m = new CameraMetadata(id);
    m.put("CONTROL_CAPTURE_INTENT", template);
    m.put("CONTROL_MODE", 1);
    m.put("CONTROL_AE_MODE", 1);
    m.put("CONTROL_AF_MODE", 0);
    m.put("CONTROL_AWB_MODE", 1);
    m.put("FLASH_MODE", 0);
    m.put("SCALER_CROP_REGION", camera.crop());
    return m.peer(camera.vm, BUILDER);
  }

  static Obj result(Vm vm, Obj request, long frame, int sequence, long time) {
    CameraMetadata m = new CameraMetadata((CameraMetadata) request.data);
    m.request = request;
    m.frame = frame;
    m.sequence = sequence;
    m.put("SENSOR_TIMESTAMP", time);
    m.put("SENSOR_EXPOSURE_TIME", PERIOD / 2);
    m.put("SENSOR_FRAME_DURATION", PERIOD);
    m.put("SENSOR_SENSITIVITY", 100);
    m.put("LENS_STATE", 0);
    m.put("FLASH_STATE", 0);
    m.put("FLASH_MODE", 0);
    m.put("CONTROL_AE_STATE", m.number("CONTROL_AE_MODE", 1) == 0 ? 0 : 2);
    int af = m.number("CONTROL_AF_MODE", 0);
    m.put("CONTROL_AF_STATE", af == 0 ? 0 : af <= 2 ? 4 : 2);
    m.put("CONTROL_AWB_STATE", m.number("CONTROL_AWB_MODE", 1) == 0 ? 0 : 2);
    return m.peer(vm, TOTAL);
  }

  private static List<Obj> available(Vm vm, String owner) {
    List<Obj> keys = new ArrayList<>();
    for (String constant : List.of("CONTROL_CAPTURE_INTENT", "CONTROL_MODE", "CONTROL_AE_MODE", "CONTROL_AF_MODE",
        "CONTROL_AWB_MODE", "CONTROL_AE_TARGET_FPS_RANGE", "CONTROL_ZOOM_RATIO", "SCALER_CROP_REGION", "FLASH_MODE",
        "JPEG_ORIENTATION", "JPEG_QUALITY")) keys.add(CameraKeys.key(vm, owner, CameraKeys.name(constant)));
    if (owner.equals(RESULT)) for (String constant : List.of("SENSOR_TIMESTAMP", "SENSOR_EXPOSURE_TIME", "SENSOR_FRAME_DURATION",
        "SENSOR_SENSITIVITY", "CONTROL_AE_STATE", "CONTROL_AF_STATE", "CONTROL_AWB_STATE", "FLASH_STATE", "LENS_STATE"))
      keys.add(CameraKeys.key(vm, owner, CameraKeys.name(constant)));
    return keys;
  }

  void validate(String camera, Set<Obj> configured) {
    if (!id.equals(camera) || targets.isEmpty() || (configured != null && !configured.containsAll(targets)))
      throw new Vm.Thrown(new IllegalArgumentException("Request needs targets configured for this camera"));
  }

  Object call(Vm vm, Obj self, String name, Object[] a) {
    switch (name) {
      case "get" -> {
        Object v = values.get(((Obj) a[0]).data);
        if (v instanceof int[] ints) return ints.clone();
        return v;
      }
      case "getKeys" -> {
        String type = self.type.equals(TOTAL) ? RESULT : self.type;
        return values.keySet().stream().map(k -> CameraKeys.key(vm, type, k)).toList();
      }
      case "getAvailableCaptureRequestKeys" -> { return available(vm, REQUEST); }
      case "getAvailableCaptureResultKeys" -> { return available(vm, RESULT); }
      case "getAvailablePhysicalCameraRequestKeys", "getAvailableSessionKeys", "getKeysNeedingPermission" -> { return List.of(); }
      case "getRecommendedStreamConfigurationMap" -> { return null; }
      case "getPhysicalCameraIds" -> { return Set.of(); }
      case "getCameraId" -> { return id; }
      case "set" -> {
        String key = (String) ((Obj) a[0]).data;
        if (a[1] == null) values.remove(key);
        else values.put(key, a[1]);
      }
      case "setTag" -> tag = a[0];
      case "getTag" -> { return tag; }
      case "addTarget" -> targets.add((Obj) Objects.requireNonNull(a[0]));
      case "removeTarget" -> targets.remove(a[0]);
      case "build" -> { return new CameraMetadata(this).peer(vm, REQUEST); }
      case "isReprocess", "describeContents" -> { return 0; }
      case "getRequest" -> { return request; }
      case "getFrameNumber" -> { return frame; }
      case "getSequenceId" -> { return sequence; }
      case "getPartialResults" -> { return List.of(); }
      case "getPhysicalCameraResults", "getPhysicalCameraTotalResults" -> { return Map.of(); }
      default -> { return Platform.MISSING; }
    }
    return null;
  }
}
