package dev.apksim.art;

import dev.apksim.dex.DexFile;

/**
 * What each index of one DEX file's tables means in one VM, resolved at first use. Two-level arrays: an app touches a
 * small part of tables with up to 65,536 entries. Threads may race to fill an entry with equal objects.
 */
final class DexLinks {
  private static final int BITS = 7, SIZE = 1 << BITS, MASK = SIZE - 1;
  final Vm vm;
  final DexFile dex;
  private final MethodLink[][][] methods = new MethodLink[3][][];
  private final FieldLink[][][] fields;
  private final TypeLink[] types;
  private final String[][] strings;

  DexLinks(Vm vm, DexFile dex) {
    this.vm = vm;
    this.dex = dex;
    for (int i = 0; i < 3; i++) methods[i] = new MethodLink[rows(dex.methodIdsSize)][];
    fields = new FieldLink[2][rows(dex.fieldIdsSize())][];
    types = new TypeLink[dex.typeIdsSize()];
    strings = new String[rows(dex.stringIdsSize())][];
  }

  private static int rows(int n) { return n + MASK >> BITS; }

  MethodLink method(int kind, int index, DexClass caller) {
    MethodLink[][] all = methods[kind];
    MethodLink[] row = all[index >> BITS];
    if (row == null) all[index >> BITS] = row = new MethodLink[SIZE];
    MethodLink link = row[index & MASK];
    if (link != null && link.caller == null) return link;
    // A link with a caller marks the reference as caller-sensitive.
    if (link != null) return link.caller == caller ? link : caller.own(kind, index);
    DexFile.MethodRef ref = dex.method(index);
    boolean sensitive = caller != null && (MethodLink.callerSensitive(ref.owner())
        || caller.type.startsWith(GuestDex.PREFIX) && (ref.name().equals("load") || ref.name().equals("loadLibrary"))
            && (ref.owner().equals("Ljava/lang/System;") || ref.owner().equals("Ljava/lang/Runtime;")));
    return row[index & MASK] = sensitive ? caller.own(kind, index) : new MethodLink(vm, ref, kind, null);
  }

  FieldLink field(boolean isStatic, int index) {
    FieldLink[][] all = fields[isStatic ? 1 : 0];
    FieldLink[] row = all[index >> BITS];
    if (row == null) all[index >> BITS] = row = new FieldLink[SIZE];
    FieldLink link = row[index & MASK];
    return link != null ? link : (row[index & MASK] = new FieldLink(vm, dex.field(index)));
  }

  TypeLink type(int index) {
    TypeLink t = types[index];
    return t != null ? t : (types[index] = vm.link(dex.type(index)));
  }

  /** Interned, as the constants of one app compare equal by identity. */
  String string(int index) {
    String[] row = strings[index >> BITS];
    if (row == null) strings[index >> BITS] = row = new String[SIZE];
    String s = row[index & MASK];
    return s != null ? s : (row[index & MASK] = dex.string(index).intern());
  }
}
