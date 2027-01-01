package dev.apksim.dex;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/**
 * Read-only view of one .dex file. All offsets are as in the DEX format specification. The bytes are usually
 * mapped straight from the APK (DEX files are stored uncompressed), so they live in the page cache, not the heap.
 */
public final class DexFile {
  private final ByteBuffer d;
  /** Where the header is: 0, but for the second and later files of a container (format 041). */
  private final int header;
  private final int stringIds;
  private final int typeIds;
  private final int protoIds;
  private final int fieldIds;
  private final int methodIds;
  private final int methodHandles;
  /** How many methods the file names (its own and those it calls): the range of {@link MethodCounts}' slots. */
  public final int methodIdsSize;
  /** Where this file's slots start in {@link MethodCounts#counts}; -1: no counters (recording is off, a test APK's). */
  public int countBase = -1;
  public final int classDefs;
  public final int classDefsSize;
  // Decoded strings and references by DEX index, filled as they are asked for and shared by every view of the same
  // bytes (a view's thread may decode an entry another already has: the objects are immutable, so a race only
  // costs a second decode). Flat arrays: one load per lookup, no boxed keys. Volatile in Shared so idle trim can
  // drop them and later class translations repopulate lazily.
  private final int stringIdsSize;
  private final Shared shared;

  private static final class Shared {
    volatile Boolean namesArtMembers;
    volatile String[] strings;
    volatile MethodRef[] methods;
    volatile Proto[] protos;
    volatile int[] protoHashes;
    /** For {@link #indexClasses}: each class definition's index + 1 at its descriptor's hash, or the next free place. */
    volatile int[] classTable;
    volatile FieldRef[] fields;
    volatile String[] internalTypes;
    volatile int[] defsByType;
    volatile TypeIndex typeIndex;
    String[] typeNames;
    java.util.Map<String, Integer> namedClasses;
  }

  /** Coarse pivot table over the sorted {@code L...;} slice of type_ids: avoids direct-buffer reads on out-of-range DEXes. */
  private static final class TypeIndex {
    final int lo, hi;
    final int[] indices;
    final String[] names;
    TypeIndex(int lo, int hi, int[] indices, String[] names) {
      this.lo = lo;
      this.hi = hi;
      this.indices = indices;
      this.names = names;
    }
  }

  /**
   * The DEX file whose header is at {@code data}'s position: its start, unless the bytes are a container of several.
   * Every offset counts from the first byte either way.
   */
  public DexFile(ByteBuffer data) {
    this(data, null);
  }

  private DexFile(ByteBuffer data, Shared shared) {
    d = data.order(ByteOrder.LITTLE_ENDIAN);
    header = d.position();
    if (d.get(header) != 'd' || d.get(header + 1) != 'e' || d.get(header + 2) != 'x') throw new IllegalArgumentException("not a dex file");
    stringIdsSize = field32(0x38);
    stringIds = field32(0x3c);
    typeIds = field32(0x44);
    protoIds = field32(0x4c);
    fieldIds = field32(0x54);
    methodIdsSize = field32(0x58);
    methodIds = field32(0x5c);
    classDefsSize = field32(0x60);
    classDefs = field32(0x64);
    this.shared = shared != null ? shared : new Shared();
    methodHandles = findMethodHandles();
  }

  /** Another reader of the same bytes, for use on another thread; it shares this one's decoded strings and references. */
  public DexFile view() {
    DexFile v = new DexFile(d.duplicate(), shared);
    v.countBase = countBase;
    return v;
  }

  /**
   * A separate class-loader view. Only type references change: string constants, including strings
   * that happen to look like descriptors, keep their original values. A method or field reference
   * includes types, so none of its cached values may leak to a view belonging to another loader.
   */
  public DexFile withTypeNames(java.util.function.UnaryOperator<String> name) {
    Shared isolated = new Shared();
    isolated.typeNames = new String[typeIdsSize()];
    isolated.namedClasses = new java.util.HashMap<>();
    for (int i = 0; i < isolated.typeNames.length; i++) {
      String type = isolated.typeNames[i] = name.apply(type(i));
      if (type.startsWith("L")) isolated.namedClasses.put(internal(type), i);
    }
    return new DexFile(d.duplicate(), isolated);
  }

  /** Drops decoded string/type/member caches to free heap when idle; repopulated lazily if needed later. */
  public void clearCaches() {
    shared.strings = null;
    shared.methods = null;
    shared.protos = null;
    shared.protoHashes = null;
    shared.fields = null;
    shared.internalTypes = null;
    shared.typeIndex = null;
  }

  private int findMethodHandles() {
    int map = field32(0x34);
    int n = i32(map);
    for (int i = 0; i < n; i++) {
      int item = map + 4 + i * 12;
      if (u16(item) == 0x0008) return i32(item + 8);
    }
    return 0;
  }

  /** A field of the header, by its offset there. */
  private int field32(int at) {
    return d.getInt(header + at);
  }

  /** The checksum the header gives. */
  public int checksum() {
    return field32(0x08);
  }

  /** How many types the file names. */
  public int typeIdsSize() {
    return field32(0x40);
  }

  /** How many fields the file names. */
  public int fieldIdsSize() {
    return field32(0x50);
  }

  /** How many strings the file has. */
  public int stringIdsSize() {
    return stringIdsSize;
  }

  /** {@code n} 16-bit code units from offset {@code p}, with {@code pad} zero units after them. */
  public char[] units(int p, int n, int pad) {
    if (n < 0 || p < 0 || n > (d.limit() - p) / 2) throw new IllegalArgumentException("bad DEX code size");
    char[] out = new char[n + pad];
    ByteBuffer from = d.duplicate().order(ByteOrder.LITTLE_ENDIAN);
    from.position(p);
    from.asCharBuffer().get(out, 0, n);
    return out;
  }

  /** The type index of the class a method of the file's table belongs to. */
  public int methodOwner(int methodIdx) {
    return u16(methodIds + methodIdx * 8);
  }

  public int u8(int p) {
    return d.get(p) & 0xff;
  }

  public int u16(int p) {
    return d.getShort(p) & 0xffff;
  }

  public int i32(int p) {
    return d.getInt(p);
  }

  public String string(int idx) {
    String[] all = shared.strings;
    if (all == null) shared.strings = all = new String[stringIdsSize];
    String s = all[idx];
    if (s != null) return s;
    s = readString(idx);
    all[idx] = s;
    return s;
  }

  private String readString(int idx) {
    String[] all = shared.strings;
    if (all != null) {
      String cached = all[idx];
      if (cached != null) return cached;
    }
    int p = i32(stringIds + idx * 4);
    int chars = 0;
    int shift = 0;
    int b;
    do {
      b = d.get(p++);
      chars |= (b & 0x7f) << shift;
      shift += 7;
    } while (b < 0);
    return decodeMutf8(p, chars);
  }

  private String decodeMutf8(int p, int chars) {
    boolean ascii = true;
    for (int i = 0; i < chars; i++) {
      if (d.get(p + i) <= 0) {
        ascii = false;
        break;
      }
    }
    if (ascii) {
      byte[] b = new byte[chars];
      d.get(p, b);
      return new String(b, 0, 0, chars);
    }
    char[] out = new char[chars];
    for (int i = 0; i < chars; i++) {
      int a = d.get(p++) & 0xff;
      if (a < 0x80) {
        out[i] = (char) a;
      } else if ((a & 0xe0) == 0xc0) {
        out[i] = (char) ((a & 0x1f) << 6 | (d.get(p++) & 0x3f));
      } else {
        int b = d.get(p++) & 0x3f;
        out[i] = (char) ((a & 0x0f) << 12 | b << 6 | (d.get(p++) & 0x3f));
      }
    }
    return new String(out);
  }

  /** Type descriptor, e.g. "Ljava/lang/String;" or "[I". */
  public String type(int idx) {
    return shared.typeNames == null ? string(i32(typeIds + idx * 4)) : shared.typeNames[idx];
  }

  public int classDefOffset(int idx) {
    return classDefs + idx * 32;
  }

  /**
   * For each type, its class definition here, or -1. Building it reads one int per class, where indexing every class
   * by name read and decoded each name (~80 ms for 20k classes).
   */
  public int[] classDefsByType() {
    int[] out = new int[field32(0x40)];
    java.util.Arrays.fill(out, -1);
    for (int i = 0; i < classDefsSize; i++) {
      int t = i32(classDefOffset(i));
      if (out[t] < 0) out[t] = i;
    }
    return out;
  }

  /** The class definition index of {@code internalName} in this DEX, or -1; the type index is cached once, shared. */
  public int classDefIndex(String internalName) {
    int t = findClassType(internalName);
    if (t < 0) return -1;
    int[] all = shared.defsByType;
    if (all == null) shared.defsByType = all = classDefsByType();
    return all[t];
  }

  /**
   * Makes a table for {@link #classDefIndexOf}. It reads every class's name, 1 to 2 ms for the largest files, so it is for a
   * reader that looks up thousands of classes by name in many files, and for a thread nobody waits for.
   */
  public void indexClasses() {
    int[] table = new int[Integer.highestOneBit(Math.max(4, classDefsSize * 3))];
    for (int i = 0; i < classDefsSize; i++) {
      int at = stringHash(i32(typeIds + i32(classDefOffset(i)) * 4)) & table.length - 1;
      while (table[at] != 0) at = at + 1 & table.length - 1;
      table[at] = i + 1;
    }
    shared.classTable = table;
  }

  /** The class definition index of a descriptor ("La/b/C;") in this DEX, or -1. */
  public int classDefIndexOf(String descriptor) {
    int[] table = shared.classTable;
    if (table == null || shared.namedClasses != null) return classDefIndex(internal(descriptor));
    for (int at = descriptor.hashCode() & table.length - 1, def; (def = table[at]) != 0; at = at + 1 & table.length - 1)
      if (isString(i32(typeIds + i32(classDefOffset(def - 1)) * 4), descriptor)) return def - 1;
    return -1;
  }

  /** What {@link String#hashCode} of string {@code idx} is, without making the string when it is ASCII. */
  private int stringHash(int idx) {
    String[] all = shared.strings;
    String known = all == null ? null : all[idx];
    if (known != null) return known.hashCode();
    int p = i32(stringIds + idx * 4), h = 0;
    while (d.get(p++) < 0) {
      // Skip the ULEB128 length.
    }
    for (int b; (b = d.get(p++)) != 0; h = 31 * h + b) if (b < 0) return readString(idx).hashCode();
    return h;
  }

  /** The hash code of a signature's descriptor, from those of its types. */
  private int protoHash(int idx) {
    int[] all = shared.protoHashes;
    if (all == null) shared.protoHashes = all = new int[field32(0x48)];
    int h = all[idx];
    if (h != 0) return h;
    int p = protoIds + idx * 12, list = i32(p + 8);
    h = '(';
    for (int i = 0, n = list == 0 ? 0 : i32(list); i < n; i++) h = hashOn(h, type(u16(list + 4 + i * 2)));
    return all[idx] = hashOn(31 * h + ')', type(i32(p + 4)));
  }

  /** The hash code of a text that hashes to {@code before} with {@code more} after it. */
  private static int hashOn(int before, String more) {
    int power = 1;
    for (int n = more.length(), base = 31; n != 0; n >>= 1, base *= base) if ((n & 1) != 0) power *= base;
    return before * power + more.hashCode();
  }

  private boolean isString(int idx, String text) {
    String[] all = shared.strings;
    String known = all == null ? null : all[idx];
    if (known != null) return known.equals(text);
    int p = i32(stringIds + idx * 4), n = text.length();
    while (d.get(p++) < 0) {
      // Skip the ULEB128 length.
    }
    for (int i = 0; i < n; i++) {
      int b = d.get(p + i);
      if (b < 0) return readString(idx).equals(text);
      if (b != text.charAt(i) || b == 0) return false;
    }
    return d.get(p + n) == 0;
  }

  /** The superclass of class definition {@code def} as an internal name, or null (null for java.lang.Object's own; an interface's is java/lang/Object). */
  public String superclassOf(int def) {
    int t = i32(classDefOffset(def) + 8);
    if (t == -1) return null;
    String d = type(t);
    return d.substring(1, d.length() - 1);
  }

  /** The interfaces class definition {@code def} lists (an interface's superinterfaces), as internal names. */
  public String[] interfacesOf(int def) {
    int ifaces = i32(classDefOffset(def) + 12);
    if (ifaces == 0) return new String[0];
    String[] ts = typeList(ifaces);
    for (int i = 0; i < ts.length; i++) ts[i] = ts[i].substring(1, ts[i].length() - 1);
    return ts;
  }

  /** Whether class definition {@code def} declares a method with this name and descriptor. */
  public boolean declaresMethod(int def, String name, String descriptor) {
    return methodAccess(def, name, descriptor) >= 0;
  }

  /** The access flags of the method the class declares itself, or -1 when it declares none of that name and descriptor. */
  public int methodAccess(int def, String name, String descriptor) {
    Declaration m = declared(def, name, descriptor);
    return m == null ? -1 : m.access();
  }

  /** The access flags of the field the class declares itself, or -1 when it declares none of that name and type. */
  int fieldAccess(int def, String name, String type) {
    int data = i32(classDefOffset(def) + 24);
    if (data == 0) return -1;
    Cursor cur = new Cursor(data);
    int[] counts = {cur.uleb(), cur.uleb()};
    cur.uleb();
    cur.uleb();
    for (int n : counts) {
      int idx = 0;
      for (int i = 0; i < n; i++) {
        idx += cur.uleb();
        int access = cur.uleb();
        FieldRef f = field(idx);
        if (f.name().equals(name) && f.type().equals(type)) return access & 0xffff;
      }
    }
    return -1;
  }

  record Declaration(int access, int code) {}

  /** A method declared by the class itself, with its code offset (zero for a method without code). */
  Declaration declared(int def, String name, String descriptor) {
    int data = i32(classDefOffset(def) + 24);
    if (data == 0) return null;
    Cursor cur = new Cursor(data);
    int sf = cur.uleb();
    int inf = cur.uleb();
    int dm = cur.uleb();
    int vm = cur.uleb();
    for (int i = 0; i < sf + inf; i++) {
      cur.uleb();
      cur.uleb();
    }
    for (int n : new int[] {dm, vm}) {
      int idx = 0;
      for (int i = 0; i < n; i++) {
        idx += cur.uleb();
        int access = cur.uleb();
        int code = cur.uleb();
        MethodRef m = method(idx);
        if (m.name().equals(name) && m.descriptor().equals(descriptor)) return new Declaration(access & 0xffff, code);
      }
    }
    return null;
  }

  /** The descriptors of the native methods the class declares under that name. */
  public java.util.List<String> nativeMethods(int def, String name) {
    java.util.List<String> out = new java.util.ArrayList<>();
    int data = i32(classDefOffset(def) + 24);
    if (data == 0) return out;
    Cursor cur = new Cursor(data);
    int fields = cur.uleb() + cur.uleb(), direct = cur.uleb(), virtual = cur.uleb();
    for (int i = 0; i < fields; i++) {
      cur.uleb();
      cur.uleb();
    }
    for (int n : new int[] {direct, virtual}) {
      int idx = 0;
      for (int i = 0; i < n; i++) {
        idx += cur.uleb();
        int access = cur.uleb();
        cur.uleb();
        if ((access & 0x100) == 0) continue;
        MethodRef m = method(idx);
        if (m.name().equals(name)) out.add(m.descriptor());
      }
    }
    return out;
  }

  /**
   * Whether the class declares this method as a static {@code ()J} that does nothing but return
   * {@code System.nanoTime()}: React Native's {@code SystemClock.nanoTime()}, whatever R8 named it. Three instructions
   * and nothing else, which is what D8 and R8 write for it; anything more (arithmetic, a lock, a handler, another call)
   * is some other method.
   */
  boolean wrapsNanoTime(Declaration method, String descriptor) {
    if (!"()J".equals(descriptor) || (method.access() & 0x8) == 0) return false; // ACC_STATIC
    int c = method.code();
    if (c == 0 || u16(c + 6) != 0 || i32(c + 12) != 5) return false; // no code, try ranges, or another length
    int i = c + 16;
    if (u16(i) != 0x0071 || u16(i + 4) != 0) return false; // invoke-static {}
    int register = u16(i + 6) & 0xff00;
    if (u16(i + 6) != (register | 0x0b) || u16(i + 8) != (register | 0x10)) return false; // move-result-wide, return-wide
    MethodRef m = method(u16(i + 2));
    return "Ljava/lang/System;".equals(m.owner()) && "nanoTime".equals(m.name()) && "()J".equals(m.descriptor());
  }

  /**
   * The type index of class {@code internalName} ("a/b/C"), or -1. DEX keeps type_ids sorted by their descriptor
   * (string_ids are sorted by UTF-16 value), so this is a binary search that decodes no strings. Only absolute reads:
   * safe on any thread.
   */
  public int findClassType(String internalName) {
    if (shared.namedClasses != null) return shared.namedClasses.getOrDefault(internalName, -1);
    TypeIndex index = shared.typeIndex;
    if (index == null) shared.typeIndex = index = buildTypeIndex();
    int lo = index.lo;
    int hi = index.hi;
    if (lo > hi) return -1;
    String[] names = index.names;
    int count = names.length;
    if (count > 0) {
      int cFirst = compareDescriptor(names[0], internalName);
      if (cFirst >= 0) return cFirst == 0 ? index.indices[0] : -1;
      int cLast = compareDescriptor(names[count - 1], internalName);
      if (cLast <= 0) return cLast == 0 ? index.indices[count - 1] : -1;
      int plo = 0, phi = count - 1;
      while (plo + 1 < phi) {
        int pmid = (plo + phi) >>> 1;
        int c = compareDescriptor(names[pmid], internalName);
        if (c == 0) return index.indices[pmid];
        if (c < 0) plo = pmid; else phi = pmid;
      }
      lo = index.indices[plo] + 1;
      hi = index.indices[phi] - 1;
    }
    while (lo <= hi) {
      int mid = (lo + hi) >>> 1;
      int c = compareClassDescriptor(i32(typeIds + mid * 4), internalName);
      if (c < 0) lo = mid + 1; else if (c > 0) hi = mid - 1; else return mid;
    }
    return -1;
  }

  private TypeIndex buildTypeIndex() {
    int n = field32(0x40);
    if (n == 0) return new TypeIndex(1, 0, new int[0], new String[0]);
    int lo = firstTypeAtOrAfter(n, 'L');
    int hi = firstTypeAtOrAfter(n, 'M') - 1;
    if (lo > hi) return new TypeIndex(1, 0, new int[0], new String[0]);
    int span = hi - lo + 1;
    int pivots = Math.min(span, 64);
    int[] indices = new int[pivots];
    String[] names = new String[pivots];
    if (pivots == 1) {
      indices[0] = lo;
      names[0] = readString(i32(typeIds + lo * 4));
    } else {
      for (int i = 0; i < pivots; i++) {
        int idx = lo + (int) ((long) i * (span - 1) / (pivots - 1));
        indices[i] = idx;
        names[i] = readString(i32(typeIds + idx * 4));
      }
    }
    return new TypeIndex(lo, hi, indices, names);
  }

  private int firstTypeAtOrAfter(int n, char ch) {
    int lo = 0, hi = n;
    while (lo < hi) {
      int mid = (lo + hi) >>> 1;
      int p = i32(stringIds + i32(typeIds + mid * 4) * 4);
      while (d.get(p++) < 0) {
        // Skip the ULEB128 length.
      }
      int first = d.get(p) & 0xff;
      if (first < ch) lo = mid + 1; else hi = mid;
    }
    return lo;
  }

  /** Compares string {@code idx} with "L" + name + ";" by UTF-16 values, as DEX sorts strings. */
  private int compareClassDescriptor(int idx, String name) {
    String[] all = shared.strings;
    if (all != null) {
      String cached = all[idx];
      if (cached != null) return compareDescriptor(cached, name);
    }
    int p = i32(stringIds + idx * 4);
    while (d.get(p++) < 0) {
      // Skip the ULEB128 length.
    }
    int first = d.get(p) & 0xff;
    if (first != 'L') return first == 0 ? -1 : first < 'L' ? -1 : 1;
    p++;
    int nameLen = name.length();
    int i = 0;
    int limit = d.limit();
    // Compare 4 ASCII bytes per direct-buffer read on the common ASCII class-name path.
    while (i + 4 <= nameLen && p + 4 <= limit) {
      int word = d.getInt(p);
      if ((word & 0x80808080) != 0 || ((word - 0x01010101) & ~word & 0x80808080) != 0) break;
      int b0 = word & 0xff;
      char c0 = name.charAt(i);
      if (b0 != c0) return b0 < c0 ? -1 : 1;
      int b1 = (word >>> 8) & 0xff;
      char c1 = name.charAt(i + 1);
      if (b1 != c1) return b1 < c1 ? -1 : 1;
      int b2 = (word >>> 16) & 0xff;
      char c2 = name.charAt(i + 2);
      if (b2 != c2) return b2 < c2 ? -1 : 1;
      int b3 = word >>> 24;
      char c3 = name.charAt(i + 3);
      if (b3 != c3) return b3 < c3 ? -1 : 1;
      p += 4;
      i += 4;
    }
    while (true) {
      int a = d.get(p) & 0xff;
      if (a == 0) return i <= nameLen ? -1 : 0;
      if (i > nameLen) return 1;
      char c;
      if (a < 0x80) {
        c = (char) a;
        p++;
      } else if ((a & 0xe0) == 0xc0) {
        c = (char) ((a & 0x1f) << 6 | (d.get(p + 1) & 0x3f));
        p += 2;
      } else {
        c = (char) ((a & 0x0f) << 12 | (d.get(p + 1) & 0x3f) << 6 | (d.get(p + 2) & 0x3f));
        p += 3;
      }
      char q = i < nameLen ? name.charAt(i) : ';';
      if (c != q) return c < q ? -1 : 1;
      i++;
    }
  }

  private static int compareDescriptor(String desc, String name) {
    int dLen = desc.length(), nLen = name.length(), total = nLen + 2;
    int limit = Math.min(dLen, total);
    for (int i = 0; i < limit; i++) {
      char a = desc.charAt(i);
      char b = i == 0 ? 'L' : i == total - 1 ? ';' : name.charAt(i - 1);
      if (a != b) return a < b ? -1 : 1;
    }
    return Integer.compare(dLen, total);
  }

  /** Whether the file has a string that starts with {@code prefix}, which is ASCII: a binary search, as strings are sorted. */
  public boolean hasStringStarting(String prefix) {
    int lo = 0;
    int hi = stringIdsSize - 1;
    while (lo <= hi) {
      int mid = (lo + hi) >>> 1;
      int c = compareStart(mid, prefix);
      if (c < 0) lo = mid + 1; else if (c > 0) hi = mid - 1; else return true;
    }
    return false;
  }

  /** A private field of ART's MethodHandle. Here and not in HiddenApis, because art.jar has this class without that one. */
  static final String ART_MEMBER = "artFieldOrMethod";

  /** Whether the file may hold the library that {@code HiddenApis} answers for: asked once for all views of the file. */
  boolean namesArtMembers() {
    Boolean b = shared.namesArtMembers;
    if (b == null) shared.namesArtMembers = b = hasStringStarting(ART_MEMBER);
    return b;
  }

  /** Compares the start of string {@code idx} with {@code prefix} by UTF-16 values: 0 if the string starts with it. */
  private int compareStart(int idx, String prefix) {
    int p = i32(stringIds + idx * 4);
    while (d.get(p++) < 0) {
      // Skip the ULEB128 length.
    }
    for (int i = 0; i < prefix.length(); i++) {
      int a = d.get(p + i) & 0xff;
      if (a == 0xc0) a = 0; // U+0000 is written C0 80; every other character past ASCII has a lead byte above ASCII.
      if (a != prefix.charAt(i)) return a < prefix.charAt(i) ? -1 : 1;
    }
    return 0;
  }

  public String className(int classDefIdx) {
    return type(i32(classDefOffset(classDefIdx)));
  }

  /** The indices of the methods a class defines with code of their own (neither abstract nor native). */
  public int[] methodsWithCode(int classDefIdx) {
    int data = i32(classDefOffset(classDefIdx) + 24);
    if (data == 0) return new int[0];
    Cursor cur = new Cursor(data);
    int fields = cur.uleb() + cur.uleb(), direct = cur.uleb(), virtual = cur.uleb();
    for (int i = 0; i < fields; i++) {
      cur.uleb();
      cur.uleb();
    }
    int[] out = new int[direct + virtual];
    int n = 0, idx = 0;
    for (int i = 0; i < out.length; i++) {
      idx = (i == direct ? 0 : idx) + cur.uleb();
      cur.uleb();
      if (cur.uleb() != 0) out[n++] = idx;
    }
    return java.util.Arrays.copyOf(out, n);
  }

  /** A DEX annotation names an enum field. The JVM expects the String passed to Enum's constructor.
   * Tracks registers across a straight-line prefix of simple enum constant construction (including R8's omitted
   * sput-object for unreferenced constants and high-register moves), stopping at any other instruction. */
  public String enumName(int def, String fieldName) {
    if (def < 0 || (classAccess(def) & 0x4000) == 0) return fieldName;
    int data = i32(classDefOffset(def) + 24);
    if (data == 0) return fieldName;
    Cursor cur = new Cursor(data);
    int fields = cur.uleb() + cur.uleb(), direct = cur.uleb();
    cur.uleb();
    for (int i = 0; i < fields; i++) {
      cur.uleb();
      cur.uleb();
    }
    int idx = 0;
    for (int i = 0; i < direct; i++) {
      idx += cur.uleb();
      cur.uleb();
      int code = cur.uleb();
      if (code == 0 || !method(idx).name().equals("<clinit>")) continue;
      String owner = className(def);
      int regs = u16(code);
      if (regs <= 0) break;
      String[] str = new String[regs];
      String[] named = new String[regs];
      int[] freshId = new int[regs];
      boolean[] hasInt = new boolean[regs];
      int nextId = 0;
      int end = code + 16 + 2 * i32(code + 12);
      for (int p = code + 16; p + 2 <= end;) {
        int w = u16(p), op = w & 255;
        switch (op) {
          case 0x01: case 0x07: {  // move, move-object (12x)
            int dst = (w >>> 8) & 15, src = w >>> 12;
            if (dst >= regs || src >= regs) return fieldName;
            str[dst] = str[src];
            named[dst] = named[src];
            freshId[dst] = freshId[src];
            hasInt[dst] = hasInt[src];
            p += 2;
            break;
          }
          case 0x02: case 0x08: {  // move/from16, move-object/from16 (22x)
            if (p + 4 > end) return fieldName;
            int dst = w >>> 8, src = u16(p + 2);
            if (dst >= regs || src >= regs) return fieldName;
            str[dst] = str[src];
            named[dst] = named[src];
            freshId[dst] = freshId[src];
            hasInt[dst] = hasInt[src];
            p += 4;
            break;
          }
          case 0x03: case 0x09: {  // move/16, move-object/16 (32x)
            if (p + 6 > end) return fieldName;
            int dst = u16(p + 2), src = u16(p + 4);
            if (dst >= regs || src >= regs) return fieldName;
            str[dst] = str[src];
            named[dst] = named[src];
            freshId[dst] = freshId[src];
            hasInt[dst] = hasInt[src];
            p += 6;
            break;
          }
          case 0x12: {  // const/4 (11n)
            int dst = (w >>> 8) & 15;
            if (dst >= regs) return fieldName;
            str[dst] = null; named[dst] = null; freshId[dst] = 0; hasInt[dst] = true;
            p += 2;
            break;
          }
          case 0x13: case 0x15: {  // const/16 (21s), const/high16 (21h)
            if (p + 4 > end) return fieldName;
            int dst = w >>> 8;
            if (dst >= regs) return fieldName;
            str[dst] = null; named[dst] = null; freshId[dst] = 0; hasInt[dst] = true;
            p += 4;
            break;
          }
          case 0x14: {  // const (31i)
            if (p + 6 > end) return fieldName;
            int dst = w >>> 8;
            if (dst >= regs) return fieldName;
            str[dst] = null; named[dst] = null; freshId[dst] = 0; hasInt[dst] = true;
            p += 6;
            break;
          }
          case 0x1a: {  // const-string (21c)
            if (p + 4 > end) return fieldName;
            int dst = w >>> 8;
            if (dst >= regs) return fieldName;
            str[dst] = string(u16(p + 2)); named[dst] = null; freshId[dst] = 0; hasInt[dst] = false;
            p += 4;
            break;
          }
          case 0x1b: {  // const-string/jumbo (31c)
            if (p + 6 > end) return fieldName;
            int dst = w >>> 8;
            if (dst >= regs) return fieldName;
            str[dst] = string(i32(p + 2)); named[dst] = null; freshId[dst] = 0; hasInt[dst] = false;
            p += 6;
            break;
          }
          case 0x22: {  // new-instance (21c)
            if (p + 4 > end) return fieldName;
            int dst = w >>> 8;
            if (dst >= regs || !type(u16(p + 2)).equals(owner)) return fieldName;
            str[dst] = null; named[dst] = null; freshId[dst] = ++nextId; hasInt[dst] = false;
            p += 4;
            break;
          }
          case 0x70: case 0x76: {  // invoke-direct (35c), invoke-direct/range (3rc)
            if (p + 6 > end) return fieldName;
            int obj, nameReg, ordReg;
            if (op == 0x70) {
              if ((w >>> 12) != 3) return fieldName;
              int args = u16(p + 4);
              obj = args & 15;
              nameReg = (args >>> 4) & 15;
              ordReg = (args >>> 8) & 15;
            } else {
              if ((w >>> 8) != 3) return fieldName;
              obj = u16(p + 4);
              nameReg = obj + 1;
              ordReg = obj + 2;
            }
            if (obj >= regs || nameReg >= regs || ordReg >= regs) return fieldName;
            MethodRef init = method(u16(p + 2));
            if ((!init.owner().equals(owner) && !init.owner().equals("Ljava/lang/Enum;"))
                || !init.name().equals("<init>") || !init.descriptor().equals("(Ljava/lang/String;I)V")) return fieldName;
            int id = freshId[obj];
            String n = str[nameReg];
            if (id == 0 || n == null || !hasInt[ordReg]) return fieldName;
            for (int r = 0; r < regs; r++) {
              if (freshId[r] == id) {
                freshId[r] = 0;
                named[r] = n;
              }
            }
            p += 6;
            break;
          }
          case 0x69: {  // sput-object (21c): optional (R8 omits it for unreferenced constants)
            if (p + 4 > end) return fieldName;
            int src = w >>> 8;
            if (src >= regs || named[src] == null) return fieldName;
            FieldRef field = field(u16(p + 2));
            if (!field.owner().equals(owner) || !field.type().equals(owner)) return fieldName;
            if (field.name().equals(fieldName)) return named[src];
            p += 4;
            break;
          }
          default:
            return fieldName;
        }
      }
      break;
    }
    return fieldName;
  }

  /**
   * The methods class definition {@code def} declares with the annotation {@code type} ("a/b/C"), each as its name and
   * descriptor: also one of build visibility, which the translator leaves out as reflection does not give it. A binary
   * search of the file's types when none of its classes has it.
   */
  public java.util.List<MethodRef> methodsAnnotated(int def, String type) {
    int wanted = findClassType(type);
    int dir = wanted < 0 ? 0 : i32(classDefOffset(def) + 20);
    if (dir == 0) return java.util.List.of();
    java.util.List<MethodRef> out = new java.util.ArrayList<>();
    int p = dir + 16 + i32(dir + 4) * 8;
    for (int n = i32(dir + 8); n > 0; n--, p += 8) {
      int set = i32(p + 4);
      for (int i = i32(set); i > 0; i--) {
        if (new Cursor(i32(set + i * 4) + 1).uleb() != wanted) continue;
        out.add(method(i32(p)));
        break;
      }
    }
    return out;
  }

  public int classAccess(int classDefIdx) {
    return i32(classDefOffset(classDefIdx) + 4);
  }

  /** A reference to a field no DEX file names. */
  public static FieldRef fieldRef(String owner, String type, String name) { return new FieldRef(owner, type, name); }
  public static MethodRef methodRef(String owner, String name, String[] params, String ret) { return new MethodRef(owner, name, params, ret); }

  /** A field reference; ownerInternal is the owner as an internal name (com/example/Foo). */
  public static final class FieldRef {
    private final String owner, type, name;
    private String ownerInternal;

    public FieldRef(String owner, String type, String name) {
      this.owner = owner;
      this.type = type;
      this.name = name;
    }

    public String owner() { return owner; }
    public String type() { return type; }
    public String name() { return name; }
    public String ownerInternal() {
      String s = ownerInternal;
      return s != null ? s : (ownerInternal = internal(owner));
    }

    @Override
    public String toString() {
      return owner + "." + name + ":" + type;
    }
  }

  /** Whether the field has this name and type, worked out without making either string. */
  public boolean fieldIs(int idx, String name, String type) {
    int p = fieldIds + idx * 8;
    return isString(i32(p + 4), name)
        && (shared.typeNames == null ? isString(i32(typeIds + u16(p + 2) * 4), type) : type(u16(p + 2)).equals(type));
  }

  /** The first character of a field's type: L or [ for a reference. */
  public char fieldKind(int idx) { return type(u16(fieldIds + idx * 8 + 2)).charAt(0); }

  public FieldRef field(int idx) {
    FieldRef[] all = shared.fields;
    if (all == null) shared.fields = all = new FieldRef[field32(0x50)];
    FieldRef f = all[idx];
    if (f != null) return f;
    int p = fieldIds + idx * 8;
    return all[idx] = new FieldRef(type(u16(p)), type(u16(p + 2)), string(i32(p + 4)));
  }

  /** A method reference, with its descriptor and the owner's internal name worked out once. */
  public static final class MethodRef {
    private final String owner, name;
    private final Proto proto;
    private String ownerInternal;

    MethodRef(String owner, String name, String[] params, String ret) { this(owner, name, new Proto(params, ret)); }

    private MethodRef(String owner, String name, Proto proto) {
      this.owner = owner;
      this.name = name;
      this.proto = proto;
    }

    public String owner() { return owner; }
    public String name() { return name; }
    public String[] params() { return proto.params; }
    public String ret() { return proto.ret; }
    public String descriptor() { return proto.descriptor; }
    public String ownerInternal() {
      String s = ownerInternal;
      return s != null ? s : (ownerInternal = internal(owner));
    }

    @Override
    public String toString() {
      return owner + "." + name + proto.descriptor;
    }
  }

  /** What the methods with one signature share: a file names about seven methods for each. */
  private static final class Proto {
    final String[] params;
    final String ret, descriptor;

    Proto(String[] params, String ret) {
      this.params = params;
      this.ret = ret;
      descriptor = DexFile.descriptor(params, ret);
    }
  }

  private Proto proto(int idx) {
    Proto[] all = shared.protos;
    if (all == null) shared.protos = all = new Proto[field32(0x48)];
    Proto known = all[idx];
    if (known != null) return known;
    int p = protoIds + idx * 12;
    return all[idx] = new Proto(protoParams(p), type(i32(p + 4)));
  }

  /** 31 times the hash code of method {@code idx}'s name plus its descriptor's, worked out without either string. */
  public int methodHash(int idx) {
    int p = methodIds + idx * 8;
    return 31 * stringHash(i32(p + 4)) + protoHash(u16(p + 2));
  }

  public MethodRef method(int idx) {
    MethodRef[] all = shared.methods;
    if (all == null) shared.methods = all = new MethodRef[field32(0x58)];
    MethodRef m = all[idx];
    if (m != null) return m;
    int p = methodIds + idx * 8;
    return all[idx] = new MethodRef(type(u16(p)), string(i32(p + 4)), proto(u16(p + 2)));
  }

  /** Type [idx] as an internal name: com/example/Foo for Lcom/example/Foo;, an array's descriptor as it is. */
  public String internalType(int idx) {
    String[] all = shared.internalTypes;
    if (all == null) shared.internalTypes = all = new String[field32(0x40)];
    String t = all[idx];
    return t != null ? t : (all[idx] = internal(type(idx)));
  }

  static String internal(String desc) {
    return desc.charAt(0) == 'L' ? desc.substring(1, desc.length() - 1) : desc;
  }

  private String[] protoParams(int proto) {
    int off = i32(proto + 8);
    return off == 0 ? new String[0] : typeList(off);
  }

  public String[] protoParamsById(int protoIdx) {
    return protoParams(protoIds + protoIdx * 12);
  }

  public String protoReturnById(int protoIdx) {
    return type(i32(protoIds + protoIdx * 12 + 4));
  }

  public String[] typeList(int off) {
    int n = i32(off);
    String[] out = new String[n];
    for (int i = 0; i < n; i++) out[i] = type(u16(off + 4 + i * 2));
    return out;
  }

  public int methodHandleOffset(int idx) {
    return methodHandles + idx * 8;
  }

  public int callSiteOffset(int idx) {
    int map = field32(0x34);
    int n = i32(map);
    for (int i = 0; i < n; i++) {
      int item = map + 4 + i * 12;
      if (u16(item) == 0x0007) return i32(i32(item + 8) + idx * 4);
    }
    throw new IllegalStateException("no call sites");
  }

  public static String descriptor(String[] params, String ret) {
    StringBuilder b = new StringBuilder("(");
    for (String s : params) b.append(s);
    return b.append(')').append(ret).toString();
  }

  /** Sequential reader for ULEB128-based structures. */
  public final class Cursor {
    public int p;

    public Cursor(int at) {
      p = at;
    }

    public int uleb() {
      int r = 0;
      int s = 0;
      int b;
      do {
        b = d.get(p++);
        r |= (b & 0x7f) << s;
        s += 7;
      } while (b < 0);
      return r;
    }

    public int sleb() {
      int r = 0;
      int s = 0;
      int b;
      do {
        b = d.get(p++);
        r |= (b & 0x7f) << s;
        s += 7;
      } while (b < 0);
      if (s < 32 && (b & 0x40) != 0) r |= -1 << s;
      return r;
    }

    public int ulebP1() {
      return uleb() - 1;
    }

    public int u1() {
      return d.get(p++) & 0xff;
    }
  }
}
