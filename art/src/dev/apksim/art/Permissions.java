package dev.apksim.art;

import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** What the app may do: Android's own permissions by protection level, and the person's answers to the runtime ones, for one launch. */
final class Permissions {
  static final int NORMAL = 0, DANGEROUS = 1, SIGNATURE = 2, INTERNAL = 4, APPOP = 0x40;
  private static final String PREFIX = "android.permission.";
  /** Name to protection level, as PermissionInfo has it for these levels. */
  private static final Map<String, Integer> LEVELS = new HashMap<>();

  static {
    try (InputStream in = Permissions.class.getResourceAsStream("permissions.txt")) {
      int level = 0;
      for (String line : new String(in.readAllBytes(), StandardCharsets.UTF_8).split("\n")) {
        if (line.startsWith("#") || line.isBlank()) continue;
        if (!line.startsWith(" ")) {
          level = switch (line.strip()) { case "normal" -> NORMAL; case "dangerous" -> DANGEROUS; case "signature" -> SIGNATURE; default -> INTERNAL; };
          continue;
        }
        for (String name : line.strip().split(" ")) {
          boolean op = name.endsWith("*");
          if (op) name = name.substring(0, name.length() - 1);
          LEVELS.put(name.startsWith("com.") ? name : PREFIX + name, level | (op ? APPOP : 0));
        }
      }
    } catch (IOException e) { throw new UncheckedIOException(e); }
  }

  /** The level of one of Android's own permissions, or null for a name it does not have. */
  static Integer level(String name) { return LEVELS.get(name); }

  /** What a phone asks, by group. Those in small letters follow "Allow", the name of the app and "to". */
  private static final Map<String, String> QUESTIONS = new LinkedHashMap<>();
  private static final Map<String, String> GROUPS = new HashMap<>();
  private static void group(String question, String... names) {
    for (String name : names) {
      GROUPS.put(PREFIX + name, names[0]);
      QUESTIONS.put(names[0], question);
    }
  }
  static {
    group("Allow notifications?", "POST_NOTIFICATIONS");
    group("Allow access to media?", "READ_MEDIA_IMAGES", "READ_MEDIA_VIDEO", "READ_MEDIA_AUDIO", "ACCESS_MEDIA_LOCATION", "READ_MEDIA_VISUAL_USER_SELECTED",
        "READ_EXTERNAL_STORAGE", "WRITE_EXTERNAL_STORAGE");
    group("access this device\u2019s location?", "ACCESS_FINE_LOCATION", "ACCESS_COARSE_LOCATION");
    group("take pictures and record video?", "CAMERA");
    group("record audio?", "RECORD_AUDIO");
    group("access your contacts?", "READ_CONTACTS", "WRITE_CONTACTS", "GET_ACCOUNTS");
    group("access your calendar?", "READ_CALENDAR", "WRITE_CALENDAR");
    group("make and manage phone calls?", "READ_PHONE_STATE", "READ_PHONE_NUMBERS", "CALL_PHONE", "ADD_VOICEMAIL", "USE_SIP", "ANSWER_PHONE_CALLS", "ACCEPT_HANDOVER");
    group("access your phone call logs?", "READ_CALL_LOG", "WRITE_CALL_LOG", "PROCESS_OUTGOING_CALLS");
    group("send and view SMS messages?", "SEND_SMS", "RECEIVE_SMS", "READ_SMS", "RECEIVE_WAP_PUSH", "RECEIVE_MMS", "READ_CELL_BROADCASTS");
    group("access your physical activity?", "ACTIVITY_RECOGNITION");
    group("access sensor data about your vital signs?", "BODY_SENSORS");
    group("find, connect to, and determine the relative position of nearby devices?", "BLUETOOTH_SCAN", "BLUETOOTH_CONNECT", "BLUETOOTH_ADVERTISE",
        "UWB_RANGING", "NEARBY_WIFI_DEVICES", "RANGING", "ACCESS_LOCAL_NETWORK");
    GROUPS.put("com.android.voicemail.permission.ADD_VOICEMAIL", "READ_PHONE_STATE");
  }

  private final Vm vm;
  private final java.util.Set<String> granted = new java.util.LinkedHashSet<>();
  synchronized List<String> granted() { return List.copyOf(granted); }
  private final Map<String, Integer> refusals = new HashMap<>();
  Permissions(Vm vm) { this.vm = vm; }

  boolean declared(String name) { return vm.framework.manifest != null && vm.framework.manifest.requests(name); }

  // UiAutomation in a test can simulate a normal or dangerous permission independently
  // of the app manifest. Never write a test override to a slot or the installed grant set.
  private final Map<String, Boolean> overrides = new HashMap<>();
  synchronized void automate(String name, boolean allow) {
    int kind = LEVELS.getOrDefault(name, -1) & 15;
    if (vm.instrumentation == null || kind != NORMAL && kind != DANGEROUS)
      throw new Vm.Thrown(new SecurityException("cannot simulate permission " + name));
    if (runtime(name)) {
      if (allow) granted.add(name); else granted.remove(name);
    } else overrides.put(name, allow);
    refusals.remove(name);
  }

  /** 0 for a permission the app holds, or -1. Outside instrumentation only declared permissions qualify. */
  synchronized int check(String name) {
    Boolean test = overrides.get(name);
    if (test != null) return test ? 0 : -1;
    if (!declared(name)) return -1;
    Integer level = LEVELS.get(name);
    // Like InstallState.eligible, model a requested permission from an absent provider
    // as install-time. An unknown framework permission, including health, stays denied.
    if (level == null) return !name.startsWith(PREFIX) || vm.framework.manifest.declared.permissions.containsKey(name) ? 0 : -1;
    return (level & 15) == NORMAL || granted.contains(name) ? 0 : -1;
  }

  /** Whether a request brings up a question. After two refusals, and for what only the settings give, it does not. */
  synchronized boolean requestable(String name) {
    if (!GROUPS.containsKey(name) || !declared(name) || check(name) == 0 || refusals.getOrDefault(name, 0) >= 2) return false;
    return !name.equals(PREFIX + "WRITE_EXTERNAL_STORAGE") || vm.framework.targetSdk() < 30;
  }

  synchronized boolean rationale(String name) { return refusals.getOrDefault(name, 0) == 1; }

  private boolean runtime(String name) {
    return declared(name) && (LEVELS.getOrDefault(name, -1) & 15) == DANGEROUS
        && (!name.equals(PREFIX + "WRITE_EXTERNAL_STORAGE") || vm.framework.targetSdk() < 30);
  }

  /** The runtime permissions that a person granted, which a later launch on the app's data has again. */
  synchronized List<String> held() { return granted.stream().filter(this::runtime).toList(); }
  synchronized void hold(List<String> names) { names.stream().filter(this::runtime).forEach(granted::add); }

  synchronized void installGrants() {
    LEVELS.keySet().stream().filter(this::runtime).sorted().forEach(granted::add);
  }

  /** Puts back what is granted and refused now. */
  synchronized Runnable keep() {
    var had = List.copyOf(granted);
    var no = Map.copyOf(refusals);
    var simulated = Map.copyOf(overrides);
    return () -> {
      synchronized (this) {
        setGranted(had);
        refusals.putAll(no);
        overrides.clear();
        overrides.putAll(simulated);
      }
    };
  }

  synchronized void setGranted(List<String> names) {
    granted.clear();
    if (names != null) for (String name : names) if (!name.isEmpty()) granted.add(name);
    refusals.clear();
  }

  /** Only mutate declared runtime permissions. A misspelled name must not leave a partial grant. */
  synchronized String change(String operation, String[] args) {
    if (operation.equals("reset")) {
      if (args.length != 1) return "error: usage: permission reset";
      overrides.clear();
      granted.removeIf(this::runtime);
      refusals.clear();
      return "ok";
    }
    if (args.length < 2) return "error: usage: permission " + operation + " NAME...";
    for (int i = 1; i < args.length; i++) {
      String name = args[i];
      if (!name.contains(".") || name.startsWith("health.")) name = PREFIX + name;
      if (!runtime(name)) return "error: not a declared runtime permission: " + name;
      args[i] = name;
    }
    for (int i = 1; i < args.length; i++) {
      overrides.remove(args[i]);
      refusals.remove(args[i]);
      if (operation.equals("grant")) granted.add(args[i]);
      else granted.remove(args[i]);
    }
    return "ok";
  }

  synchronized void special(String name, boolean allow) {
    if (allow && declared(name)) granted.add(name);
    else granted.remove(name);
  }

  private String title(String question) {
    if (question.startsWith("Allow")) return question;
    return "Allow " + vm.framework.context.label() + " to " + question;
  }

  /** The questions of a request, one per group, each with its permissions. A group with a permission granted before gives the others unasked. */
  synchronized Map<String, List<String>> questions(String[] names) {
    Map<String, List<String>> out = new LinkedHashMap<>();
    for (String name : names) {
      if (!requestable(name)) continue;
      String group = GROUPS.get(name);
      if (granted.stream().anyMatch(had -> group.equals(GROUPS.get(had)))) granted.add(name);
      else out.computeIfAbsent(title(QUESTIONS.get(group)), key -> new ArrayList<>()).add(name);
    }
    return out;
  }

  synchronized void answer(List<String> names, boolean allow) {
    for (String name : names) {
      if (!requestable(name)) continue;
      if (allow) { granted.add(name); refusals.remove(name); }
      else refusals.merge(name, 1, Integer::sum);
    }
  }
}
