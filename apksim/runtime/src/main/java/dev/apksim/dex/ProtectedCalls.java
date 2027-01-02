package dev.apksim.dex;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import org.objectweb.asm.Opcodes;

/**
 * Virtual calls of one class to a protected method it inherits from another package, on a sibling: another subclass of
 * the class that declares it, named by the call. play-services-wearable's {@code DataItemRef.getAssets} calls
 * {@code DataBufferRef.getString} on a {@code DataItemAssetRef}. ART only asks that the caller is a subclass of the
 * declaring class. HotSpot also wants the class the call names to be the caller, a superclass or a subclass of it
 * (Reflection::verify_member_access), and throws IllegalAccessError.
 *
 * <p>Such a call names the closest superclass the two share instead. The receiver is one of those, resolution finds the
 * same method from there, and the receiver's class still selects what runs. No method's access changes. When that
 * superclass is not public and in another package, HotSpot refuses its name too: then the next one up that the caller
 * may name, at most the declaring class.
 *
 * <p>Reads and writes of a protected instance field are the same: play-services-measurement's {@code zzgv} reads
 * {@code zzjk.zzs} of a {@code zzgw}. A static field needs nothing: HotSpot asks only what ART does.
 */
final class ProtectedCalls {
  /** What a question about a class alone, not one of its members, asks for: none has an empty name. */
  private static final String NO_METHOD = "", NO_DESCRIPTOR = "()V";

  private final Hierarchy hierarchy;
  private final String self;
  private final String superName;
  /** The class's superclasses the app defines, closest first; empty when none is in another package. Null until asked for. */
  private List<String> supers;
  /** The closest superclass a class named by a call shares with this one, or "" when there is nothing to change. */
  private final Map<String, String> shared = new HashMap<>();

  ProtectedCalls(Hierarchy hierarchy, String self, String superName) {
    this.hierarchy = hierarchy;
    this.self = self;
    this.superName = superName;
  }

  /**
   * Each question a translation asks is kept with it in the class cache and asked again when it is read, so the
   * platform's classes, whose superclasses are the platform's too, are not asked about.
   */
  private static boolean platform(String name) {
    return name.startsWith("java/") || name.startsWith("android/");
  }

  private List<String> supers() {
    if (supers != null) return supers;
    List<String> all = new ArrayList<>();
    boolean elsewhere = false;
    for (String c = superName; c != null && !platform(c) && all.size() < 64; ) {
      Hierarchy.Shape s = hierarchy.of(c, NO_METHOD, NO_DESCRIPTOR);
      if (s == null) break;
      all.add(c);
      elsewhere |= !samePackage(self, c);
      c = s.superclass();
    }
    return supers = elsewhere ? all : List.of();
  }

  /** The class an invoke-virtual of {@code m} on {@code owner} is to name. */
  String owner(String owner, DexFile.MethodRef m) {
    return owner(owner, m.name(), m.descriptor());
  }

  /** The class a read or write of the instance field {@code f} is to name. */
  String owner(DexFile.FieldRef f) {
    return owner(f.ownerInternal(), f.name(), f.type());
  }

  private String owner(String owner, String name, String descriptor) {
    if (owner.equals(self) || platform(owner) || platform(superName) || supers().isEmpty()) return owner;
    String to = shared.computeIfAbsent(owner, this::closestShared);
    if (to.isEmpty()) return owner;
    // ART's own resolution: the first class from the named one up that declares it. One below the shared class is not
    // a superclass of the caller, and ART refuses that call too.
    for (String below = owner; !below.equals(to); ) {
      Hierarchy.Shape s = hierarchy.of(below, name, descriptor);
      if (s == null || s.declares()) return owner;
      below = s.superclass();
    }
    String named = null;
    for (int i = supers.indexOf(to); i < supers.size(); i++) {
      String c = supers.get(i);
      Hierarchy.Shape s = hierarchy.of(c, name, descriptor);
      if (named == null && (s.isPublic() || samePackage(self, c))) named = c;
      int access = s.access();
      // In this class's own package too, where HotSpot takes the call either way: only if one class loader defined both
      // is that one package to HotSpot, and code the app loads itself (DexClassLoader) has another.
      if (access >= 0) return (access & Opcodes.ACC_PROTECTED) == 0 ? owner : named != null ? named : to;
    }
    return owner;
  }

  private String closestShared(String owner) {
    if (supers.contains(owner)) return "";
    // Up from the named class: this one on the way makes it a subclass (or itself), which HotSpot allows.
    String c = owner;
    for (int depth = 0; c != null && !platform(c) && depth < 64; depth++) {
      if (c.equals(self)) return "";
      if (supers.contains(c)) return c;
      Hierarchy.Shape s = hierarchy.of(c, NO_METHOD, NO_DESCRIPTOR);
      if (s == null) return "";
      c = s.superclass();
    }
    return "";
  }

  private static boolean samePackage(String a, String b) {
    int end = a.lastIndexOf('/');
    return end == b.lastIndexOf('/') && a.regionMatches(0, b, 0, end + 1);
  }
}
