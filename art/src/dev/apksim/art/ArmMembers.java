package dev.apksim.art;

import dev.apksim.dex.DexFile;
import java.lang.reflect.Modifier;

/** Which methods and fields JNI finds. A guest asks for optional ones, and expects NoSuchMethodError or
 * NoSuchFieldError, not an ID whose call fails later. */
final class ArmMembers {
  /** The member as JNI resolves it from this class, or null. */
  static GuestMember find(Vm vm, String owner, String name, String descriptor, boolean field, boolean isStatic) {
    boolean constructor = name.equals("<init>");
    for (String d = owner; d != null; d = vm.superType(d)) {
      GuestMember m = declared(vm, d, name, descriptor, field, isStatic);
      if (m != null) return m;
      if (constructor) return null;
    }
    // Interfaces come after the superclasses. Their constants are static fields.
    for (String d = owner; d != null; d = vm.superType(d)) {
      GuestMember m = inherited(vm, d, name, descriptor, field, isStatic);
      if (m != null) return m;
    }
    return !field && !isStatic && !owner.equals("Ljava/lang/Object;")
        ? declared(vm, "Ljava/lang/Object;", name, descriptor, false, false) : null; // on an interface or array
  }

  private static GuestMember inherited(Vm vm, String type, String name, String descriptor, boolean field, boolean isStatic) {
    if (type.startsWith("[")) return null;
    for (String face : vm.interfacesOf(type)) {
      GuestMember m = declared(vm, face, name, descriptor, field, isStatic);
      if (m == null) m = inherited(vm, face, name, descriptor, field, isStatic);
      if (m != null) return m;
    }
    return null;
  }

  private static GuestMember declared(Vm vm, String type, String name, String descriptor, boolean field, boolean isStatic) {
    DexClass c = type.startsWith("L") ? vm.definition(type) : null;
    if (c == null) {
      // Surface also exposes the wide-gamut hardware lock outside the public SDK.
      if (!field && !isStatic && type.equals(GuestSurface.SURFACE) && name.equals("lockHardwareWideColorGamutCanvas")
          && descriptor.equals("()Landroid/graphics/Canvas;")) {
        MethodKey key = vm.key(name, descriptor);
        return new GuestMember(Modifier.PUBLIC, type, name, key.ret, key.params);
      }
      GuestMember known = GuestMember.platform(type, name, descriptor, field, isStatic);
      // Not in the SDK, but there on every phone: androidx.graphics.path asks for its ID when it loads, whether or not
      // it goes on to read the field. Reading it fails with its name, because there is no Skia object to point to.
      return known == null && field && !isStatic && type.equals("Landroid/graphics/Path;") && name.equals("mNativePath") && descriptor.equals("J")
          ? new GuestMember(null, new DexFile.FieldRef(type, descriptor, name), Modifier.PUBLIC) : known;
    }
    if (field) {
      DexClass.Field f = c.own(name, descriptor);
      return f == null || f.isStatic() != isStatic ? null : new GuestMember(null, new DexFile.FieldRef(type, descriptor, name), f.access());
    }
    MethodKey key = vm.key(name, descriptor);
    DexMethod m = c.methods.get(key);
    return m == null || Modifier.isStatic(m.access) != isStatic ? null : new GuestMember(m.access, type, name, key.ret, key.params);
  }
}
