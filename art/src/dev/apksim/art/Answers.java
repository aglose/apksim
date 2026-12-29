package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Calls whose answer on this device never changes, mostly hardware it does not have. answers.txt gives, per type,
 * the exact signature and the answer, with the reason. A call that is not listed stays unsupported.
 *
 * <pre>
 * [android/foo/Radio]
 * isEnabled()Z 0
 * getName()Ljava/lang/String; "text"
 * getDevices()Ljava/util/List; []           an empty collection or array of the declared type
 * getRange()[I [1,20]                       these numbers
 * setListener(Landroid/foo/Listener;)V ok   nothing for the app to see: the comment above says why
 * getAdapter()Landroid/foo/Adapter; one     the one shared object of that type ("new" makes one per call)
 * open()V !java/io/IOException message      what a phone throws
 * EMPTY:Landroid/foo/Thing; one            a static field, which holds one object made by the type's empty constructor
 * EMPTY:Landroid/net/Uri; "content://a"      a static field with this address, or a java.util.UUID
 * </pre>
 * "@name type" lines are the system service names, "-name type" those of services this device lacks. "+callback type ..." lines are classes an app extends to be told
 * things, whose own methods do nothing on a phone either.
 */
final class Answers {
  private static final Map<String, Map<String, String>> TYPES = new HashMap<>();
  private static final Map<String, String> SERVICES = new HashMap<>(), NAMES = new HashMap<>();
  private static final Set<String> CALLBACKS = new HashSet<>();

  static {
    try (InputStream in = Answers.class.getResourceAsStream("answers.txt")) {
      Map<String, String> type = null;
      for (String line : new String(in.readAllBytes(), StandardCharsets.UTF_8).split("\n")) {
        line = line.strip();
        if (line.isEmpty() || line.startsWith("#")) continue;
        if (line.startsWith("[")) {
          type = TYPES.computeIfAbsent("L" + line.substring(1, line.length() - 1) + ";", key -> new ConcurrentHashMap<>());
          continue;
        }
        if (line.startsWith("+callback ")) {
          for (String name : line.substring(10).split(" ")) CALLBACKS.add("L" + name + ";");
          continue;
        }
        int space = line.indexOf(' ');
        String key = line.substring(0, space), value = line.substring(space + 1).strip();
        if (key.startsWith("-") && key.length() > 1) NAMES.putIfAbsent("L" + value + ";", key.substring(1));
        else if (key.startsWith("@")) {
          SERVICES.put(key.substring(1), "L" + value + ";");
          NAMES.putIfAbsent("L" + value + ";", key.substring(1));
        } else if (type.put(key, value) != null) throw new IllegalStateException("answers.txt lists " + key + " twice");
      }
    } catch (IOException e) {
      throw new UncheckedIOException(e);
    }
  }

  private Answers() {}

  static boolean handles(String type) { return TYPES.containsKey(type) || CALLBACKS.contains(type); }
  static String service(String name) { return SERVICES.get(name); }
  static int serviceCount() { return SERVICES.size(); }
  static String serviceName(String type) { return NAMES.get(type); }

  private static final class Fields {
    final Map<String, Object> made = new ConcurrentHashMap<>();
    Fields(Vm vm) {}
  }

  static Object field(Vm vm, dev.apksim.dex.DexFile.FieldRef f) {
    Map<String, String> type = TYPES.get(f.owner());
    if (type == null || !type.containsKey(f.name() + ":" + f.type())) return Platform.MISSING;
    String value = type.get(f.name() + ":" + f.type());
    return vm.state(Fields.class, Fields::new).made.computeIfAbsent(f.owner() + f.name(),
        key -> f.type().equals("Ljava/util/UUID;") ? java.util.UUID.fromString(value.substring(1, value.length() - 1)) : value.startsWith("\"") ? GuestUri.parse(value.substring(1, value.length() - 1)) : vm.construct(f.type()));
  }

  static Object call(Vm vm, String owner, String method, Obj self) {
    Map<String, String> type = TYPES.get(owner);
    String answer = type == null ? null : type.get(method);
    if (answer == null) return CALLBACKS.contains(owner) && method.endsWith(")V") ? null : Platform.MISSING;
    String result = method.substring(method.indexOf(')') + 1);
    switch (answer) {
      case "ok", "null" -> { return null; }
      case "self" -> { return self; }
      case "new" -> { return GuestMember.platform(result, "<init>", "()V", false, false) == null ? vm.allocate(result) : vm.construct(result); }
      case "one" -> { return vm.framework.context.instance(result); }
      case "true" -> { return 1; }
      case "false" -> { return 0; }
      case "[]" -> {
        if (result.startsWith("[")) return Interpreter.newArray(vm, result, 0);
        return switch (result) {
          case "Ljava/util/Set;" -> new HashSet<>();
          case "Ljava/util/Map;", "Ljava/util/HashMap;" -> new HashMap<>();
          default -> new ArrayList<>();
        };
      }
    }
    if (answer.startsWith("[")) {
      String[] parts = answer.substring(1, answer.length() - 1).split(",");
      int[] numbers = new int[parts.length];
      for (int i = 0; i < parts.length; i++) numbers[i] = Integer.decode(parts[i]);
      return numbers;
    }
    if (answer.startsWith("\"")) return answer.substring(1, answer.length() - 1);
    if (answer.startsWith("!")) {
      int space = answer.indexOf(' ');
      String error = "L" + (space < 0 ? answer.substring(1) : answer.substring(1, space)) + ";";
      throw error(vm, error, space < 0 ? null : answer.substring(space + 1));
    }
    return switch (result) {
      case "J" -> Long.decode(answer);
      case "F" -> Float.floatToRawIntBits(Float.parseFloat(answer));
      case "D" -> Double.doubleToRawLongBits(Double.parseDouble(answer));
      default -> Long.decode(answer).intValue();
    };
  }

  private static Vm.Thrown error(Vm vm, String type, String message) {
    if (type.startsWith("Landroid/")) return Platform.error(vm, type, message);
    return switch (type) {
      case "Ljava/lang/SecurityException;" -> new Vm.Thrown(new SecurityException(message));
      case "Ljava/lang/IllegalStateException;" -> new Vm.Thrown(new IllegalStateException(message));
      case "Ljava/lang/IllegalArgumentException;" -> new Vm.Thrown(new IllegalArgumentException(message));
      case "Ljava/lang/UnsupportedOperationException;" -> new Vm.Thrown(new UnsupportedOperationException(message));
      case "Ljava/io/IOException;" -> new Vm.Thrown(new IOException(message));
      default -> throw new IllegalStateException("answers.txt throws " + type);
    };
  }
}
