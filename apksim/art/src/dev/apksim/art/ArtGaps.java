package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Framework calls that this engine does not implement. One of them used to end the app with its name, though most answer
 * something the app can do without: an app that asked for a disk's size, or for a camera's facing, was gone. The default
 * engine goes on with an empty answer and counts the call, and so does this. The first call of each says so in the log, and
 * {@code gaps} lists them. A method that the SDK does not have still fails, and so does one whose silence would be a yes:
 * a permission check, or a signature's. In a test run every one fails with its name, as a test could pass for want of an answer.
 */
final class ArtGaps {
  /** Only in an app that Main launches. */
  volatile boolean on;
  private final Vm vm;
  private final Map<String, AtomicInteger> counts = new ConcurrentHashMap<>();
  /** Whether the SDK has a member: an app may use it every frame. */
  private final Map<String, Boolean> known = new ConcurrentHashMap<>();

  ArtGaps(Vm vm) { this.vm = vm; }

  /** Whether {@code e} says that this very call has no implementation: an inner call's, or a feature's, has its own words. */
  boolean covers(UnsupportedOperationException e, String owner, MethodKey called, Obj self) {
    String message = e.getMessage();
    if (!on || message == null || !vm.bridge.engine(e) || !message.endsWith("." + called.text())) return false;
    // An app's class that extends a hidden one (an AIDL stub, say) was loaded, so Android has its parent.
    if (!Hierarchy.known(owner)) return called.name.equals("<init>") && self != null && !self.type.equals(owner);
    // Every object has the last three, and the callers fall back to the plain ones.
    if (called.name.startsWith("enforce") || called.name.startsWith("check") || called.name.startsWith("verify")
        || List.of("toString", "hashCode", "equals").contains(called.name)) return false;
    return known.computeIfAbsent(owner + called.text(), k -> declared(owner, called, new java.util.HashSet<>()));
  }

  /** Whether the SDK has the method, in the class or in what it extends. */
  private static boolean declared(String owner, MethodKey called, java.util.Set<String> seen) {
    if (owner == null || !seen.add(owner)) return false;
    for (Members.Member m : Members.of(owner)) if (m.name().equals(called.name) && m.type().equals(called.descriptor)) return true;
    if (called.name.equals("<init>")) return false;
    for (String face : Hierarchy.interfaces(owner)) if (declared(face, called, seen)) return true;
    return declared(Hierarchy.parent(owner), called, seen);
  }

  /** A field that the SDK has. */
  boolean covers(FieldRef f) {
    return on && known.computeIfAbsent(f.owner() + f.name() + " " + f.type(), k -> declared(f));
  }

  private static boolean declared(FieldRef f) {
    for (String owner = f.owner(); owner != null; owner = Hierarchy.parent(owner))
      for (Members.Member m : Members.of(owner)) if (m.name().equals(f.name()) && m.type().equals(f.type())) return true;
    return false;
  }

  /** Counts the call and gives its answer. */
  Object answer(String owner, MethodKey called, Obj self) {
    count(vm.binaryName(owner) + "." + called.text(), words(called, self));
    return empty(owner, called, self);
  }

  /** A field that no subject here knows holds what the app put there, and zero before that. */
  Object field(FieldRef f, Obj receiver) {
    synchronized (receiver) {
      if (receiver.fields != null && receiver.fields.containsKey(f.name())) return receiver.fields.get(f.name());
    }
    count(vm.binaryName(f.owner()) + "." + f.name(), "0 or null");
    return switch (f.type()) {
      case "J", "D" -> 0L;
      default -> Vm.reference(f.type()) ? null : (Object) 0;
    };
  }

  void put(FieldRef f, Obj receiver, Object value) {
    count(vm.binaryName(f.owner()) + "." + f.name(), "what the app put there");
    synchronized (receiver) {
      if (receiver.fields == null) receiver.fields = new java.util.HashMap<>();
      receiver.fields.put(f.name(), value);
    }
  }

  private void count(String name, String answer) {
    if (counts.computeIfAbsent(name, k -> new AtomicInteger()).getAndIncrement() == 0)
      System.err.println("[apksim] art: gap: " + name + " is not implemented; answered with " + answer);
  }

  private String words(MethodKey called, Obj self) {
    return called.returns == 'V' ? "nothing" : called.returns != 'L' ? "0" : chains(called, self) ? "itself" : "an empty value";
  }

  /** A builder's setter returns the builder. */
  private boolean chains(MethodKey called, Obj self) { return self != null && called.ret.endsWith("Builder;") && vm.isInstance(self, called.ret); }

  private Object empty(String owner, MethodKey called, Obj self) {
    switch (called.returns) {
      case 'V': return null;
      case 'I': return 0;
      case 'J': return 0L;
      default:
    }
    String ret = called.ret;
    if (chains(called, self)) return self;
    if (ret.startsWith("[")) return Interpreter.newArray(vm, ret, 0);
    // X$Builder.build() makes an X.
    if (self != null && owner.endsWith("$Builder;") && ret.equals(owner.replace("$Builder;", ";"))) return vm.allocate(ret);
    return switch (ret) {
      case "Ljava/util/List;", "Ljava/util/Collection;", "Ljava/lang/Iterable;", "Ljava/util/ArrayList;" -> new ArrayList<>();
      case "Ljava/util/Set;" -> new java.util.LinkedHashSet<>();
      case "Ljava/util/Map;" -> new java.util.LinkedHashMap<>();
      default -> null;
    };
  }

  /** {@code gaps}: what was called, most often first. */
  String command() {
    if (counts.isEmpty()) return "no framework calls without an implementation";
    List<String> lines = new ArrayList<>();
    counts.entrySet().stream().sorted((a, b) -> {
      int by = Integer.compare(b.getValue().get(), a.getValue().get());
      return by != 0 ? by : a.getKey().compareTo(b.getKey());
    }).forEach(e -> lines.add(e.getKey() + ": x" + e.getValue()));
    return String.join("\n", lines);
  }
}
