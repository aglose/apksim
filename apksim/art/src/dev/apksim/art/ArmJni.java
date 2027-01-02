package dev.apksim.art;

import dev.apksim.dex.DexFile.FieldRef;
import java.lang.reflect.Array;
import java.nio.ByteBuffer;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;

/** Guest JNIEnv. JNI table slots are the Android/JNI 1.6 ABI, with eight-byte function pointers.
 * References are opaque integers, never host object addresses. Each native call owns a local frame.
 */
final class ArmJni {
  private final ArmRuntime rt;
  private final Vm vm;
  private final ArmMemory mem;
  private final AtomicLong handles = new AtomicLong(0x80000000L);
  private final Map<Long, Object> globals = new ConcurrentHashMap<>();
  private static final class WeakGlobal extends java.lang.ref.WeakReference<Object> {
    WeakGlobal(Object value) { super(value); }
  }
  private final Map<Member, Long> ids = new ConcurrentHashMap<>();
  private final Map<Long, Member> members = new ConcurrentHashMap<>();
  private record Member(String owner, String name, String signature) {}

  ArmJni(ArmRuntime rt) {
    this.rt = rt;
    vm = rt.vm;
    mem = rt.mem;
  }

  long global(Object value) {
    if (globals.size() >= 65536) throw new UnsupportedOperationException("JNI global ref limit");
    long id = handles.incrementAndGet();
    globals.put(id, value);
    return id;
  }

  void releaseGlobal(long id) { globals.remove(id); }

  static List<String> params(String desc) {
    var result = new ArrayList<String>();
    for (int i = 1; desc.charAt(i) != ')';) {
      int start = i;
      while (desc.charAt(i) == '[') i++;
      if (desc.charAt(i) == 'L') {
        i = desc.indexOf(';', i);
        if (i < 0) throw new IllegalArgumentException("invalid JNI signature");
      }
      result.add(desc.substring(start, ++i));
      if (result.size() > 255) throw new IllegalArgumentException("too many JNI arguments");
    }
    return result;
  }

  final class Refs {
    private final Map<Long, Object> locals = new HashMap<>();
    private final List<Long> entries = new ArrayList<>();
    private final List<Integer> marks = new ArrayList<>();
    private final Map<Long, Integer> buffers = new HashMap<>();
    private record Direct(long address, int frame, byte[] bytes, boolean owned) {}
    private IdentityHashMap<ByteBuffer, Direct> direct;
    Vm.Thrown pending;
    int callFrame;

    int push() {
      if (marks.size() >= 65536) throw new UnsupportedOperationException("ARM64 JNI frame limit");
      marks.add(entries.size());
      return marks.size() - 1;
    }
    void pop(int mark) {
      int base = marks.get(mark);
      while (entries.size() > base) locals.remove(entries.remove(entries.size() - 1));
      marks.subList(mark, marks.size()).clear();
      if (direct != null) direct.entrySet().removeIf(entry -> {
        Direct mapping = entry.getValue();
        if (mapping.frame < mark) return false;
        ByteBuffer buffer = entry.getKey();
        if (mapping.owned) {
          if (!buffer.isReadOnly()) buffer.duplicate().clear().put(mapping.bytes);
          mem.free(mapping.address);
        } else {
          ByteBuffer current = buffer.duplicate().clear();
          if (!current.equals(ByteBuffer.wrap(mapping.bytes))) {
            current.get(mapping.bytes);
            mem.put(mapping.address, mapping.bytes);
          }
        }
        return true;
      });
      buffers.entrySet().removeIf(entry -> {
        if (entry.getValue() < mark) return false;
        mem.free(entry.getKey());
        return true;
      });
    }

    // A guest address valid during the native call. Never return the host buffer's pointer.
    long direct(ByteBuffer buffer) {
      if (mem.host != null) return mem.host.address(buffer); // its own memory, for as long as the buffer lives
      if (direct == null) direct = new IdentityHashMap<>();
      Direct existing = direct.get(buffer);
      if (existing != null) return existing.address;
      int size = buffer.capacity();
      if (size > ArmMemory.LIMIT - mem.used()) throw new IllegalArgumentException("ARM64 guest memory limit exceeded");
      byte[] bytes = new byte[size];
      buffer.duplicate().clear().get(bytes);
      long address = size == 0 ? mem.allocate(1) : mem.allocateShared(bytes);
      direct.put(buffer, new Direct(address, callFrame, bytes, true));
      return address;
    }

    long newDirect(long address, long capacity) {
      if (address == 0 || capacity < 0 || capacity > ArmMemory.LIMIT) return 0;
      if (mem.host != null) return local(mem.host.buffer(address, capacity));
      byte[] bytes = capacity == 0 ? new byte[0] : mem.get(address, (int) capacity);
      ByteBuffer buffer = ByteBuffer.allocateDirect(bytes.length).put(bytes).flip();
      if (direct == null) direct = new IdentityHashMap<>();
      direct.put(buffer, new Direct(address, callFrame, bytes, false));
      return local(buffer);
    }

    long copy(int bytes, long isCopy) {
      if (isCopy != 0) mem.write(isCopy, 1, 1);
      long addr = mem.allocate(bytes);
      buffers.put(addr, marks.size() - 1);
      return addr;
    }

    void release(long addr) {
      if (buffers.remove(addr) == null) throw new IllegalArgumentException("invalid JNI buffer");
      mem.free(addr);
    }

    long local(Object value) {
      if (value == null) return 0;
      // A string that the app made with a constructor is its own object only inside the interpreter.
      if (value instanceof Vm.Obj made && made.data instanceof String text && made.type.equals("Ljava/lang/String;")) value = text;
      if (entries.size() >= 65536) throw new UnsupportedOperationException("ARM64 JNI local reference limit");
      long id = handles.incrementAndGet();
      entries.add(id);
      locals.put(id, value);
      return id;
    }

    Object ref(long id) {
      if (id == 0) return null;
      Object value = locals.get(id);
      if (value == null) value = globals.get(id);
      if (value == null) throw new IllegalArgumentException("invalid ARM64 JNI reference " + id);
      return value instanceof WeakGlobal weak ? weak.get() : value;
    }

    long bits(String type, Object value) {
      if (Vm.reference(type)) return local(Vm.ref(value));
      if (type.equals("V")) return 0;
      return ((Number) value).longValue();
    }

    Object value(String type, long bits) {
      return switch (type.charAt(0)) {
        case 'V' -> null;
        case '[', 'L' -> ref(bits);
        case 'D', 'J' -> bits;
        case 'Z' -> (int) bits & 1;
        case 'C' -> (int) (char) bits;
        case 'B' -> (int) (byte) bits;
        case 'S' -> (int) (short) bits;
        default -> (int) bits;
      };
    }

    String type(long id) { return ((Vm.Type) ref(id)).descriptor(); }
  }

  private long id(int slot, Refs refs, long[] r) {
    Member m = new Member(refs.type(r[1]), mem.string(r[2], 4096), mem.string(r[3], 4096));
    Long known = ids.get(m);
    if (known != null) return known;
    boolean field = slot == 94 || slot == 144;
    if (ArmMembers.find(vm, m.owner, m.name, m.signature, field, slot > 94) == null) {
      String what = (slot > 94 ? "static " : "") + "\"" + m.owner + "." + m.name + (field ? ":" : "") + m.signature + "\"";
      refs.pending = new Vm.Thrown(field ? new NoSuchFieldError("no " + what) : new NoSuchMethodError("no " + what));
      return 0;
    }
    return id(m);
  }

  private long id(Member m) {
    return ids.computeIfAbsent(m, k -> {
      if (ids.size() >= 65536) throw new UnsupportedOperationException("ARM64 JNI member limit");
      long id = handles.incrementAndGet();
      members.put(id, k);
      return id;
    });
  }

  private boolean mayRegister(String owner) {
    GuestDexNative child = rt.state().child;
    return child == null ? !owner.startsWith(GuestDex.PREFIX) : vm.loaders.defining(owner) == child.loader;
  }

  private long register(Refs refs, long[] x) {
    String owner = refs.type(x[1]);
    if (!mayRegister(owner)) return -1;
    Map<String, Integer> methods = vm.nativeMethods(owner);
    if (methods == null || (int) x[3] < 0 || (int) x[3] > 8192) return -1;
    Map<String, Long> staged = new HashMap<>();
    for (int i = 0; i < (int) x[3]; i++) {
      long at = x[2] + 24L * i;
      String key = mem.string(mem.read(at, 8), 4096) + mem.string(mem.read(at + 8, 8), 4096);
      long fn = mem.read(at + 16, 8);
      if (!methods.containsKey(key) || fn == 0) throw new Vm.Thrown(new NoSuchMethodError(owner + "." + key));
      staged.put(owner + key, fn);
    }
    rt.register(staged);
    return 0;
  }

  // Call<Type>Method, Call<Type>MethodV (AAPCS64 va_list) and Call<Type>MethodA (jvalue[]).
  private long callback(int slot, ArmCpu cpu, Refs refs) {
    long[] x = cpu.x;
    boolean stat = slot >= 114, nonvirtual = slot >= 64 && !stat, ctor = slot < 31;
    int start = nonvirtual ? 4 : 3;
    int form = (slot - (ctor ? 28 : stat ? 114 : nonvirtual ? 64 : 34)) % 3;
    Member m = members.get(x[start - 1]);
    if (m == null) throw new IllegalArgumentException("invalid ARM64 JNI method ID");
    List<String> params = params(m.signature);
    Object[] args = new Object[params.size()];
    long list = x[start], stack = form == 1 ? mem.read(list, 8) : x[31];
    int gp = start, fp = 0;
    int grOffset = form == 1 ? (int) mem.read(list + 24, 4) : 0;
    int vrOffset = form == 1 ? (int) mem.read(list + 28, 4) : 0;
    for (int i = 0; i < args.length; i++) {
      String type = params.get(i);
      boolean vector = type.equals("F") || type.equals("D");
      long bits;
      if (form == 2) bits = mem.read(list + 8L * i, 8);
      else {
        if (form == 1 && (vector ? vrOffset : grOffset) < 0) {
          long top = mem.read(list + (vector ? 16 : 8), 8);
          bits = mem.read(top + (vector ? vrOffset : grOffset), 8);
          if (vector) vrOffset += 16; else grOffset += 8;
        } else if (form == 0 && vector && fp < 8) bits = cpu.v[fp++];
        else if (form == 0 && !vector && gp < 8) bits = x[gp++];
        else { bits = mem.read(stack, 8); stack += 8; }
        if (type.equals("F")) bits = Float.floatToRawIntBits((float) Double.longBitsToDouble(bits));
      }
      args[i] = refs.value(type, bits);
    }
    Object receiver = ctor ? vm.allocate(m.owner) : refs.ref(x[1]);
    Object result = stat ? vm.callStatic(m.owner, m.name, m.signature, args)
        : nonvirtual ? vm.callback(refs.type(x[2]), Objects.requireNonNull(receiver), m.name, m.signature, args)
        : vm.call(receiver, m.name, m.signature, args);
    if (ctor) return refs.local(receiver);
    String ret = m.signature.substring(m.signature.indexOf(')') + 1);
    long bits = refs.bits(ret, result);
    if (ret.equals("D") || ret.equals("F")) cpu.v[0] = bits;
    return bits;
  }

  private long field(int slot, ArmCpu cpu, Refs refs) {
    boolean stat = slot >= 145, set = slot >= (stat ? 154 : 104);
    Member f = members.get(cpu.x[2]);
    if (f == null) throw new IllegalArgumentException("invalid ARM64 JNI field ID");
    Object receiver = stat ? null : refs.ref(cpu.x[1]);
    FieldRef ref = new FieldRef(f.owner, f.signature, f.name); // a field of an app's class, a platform class or a library one
    boolean fp = f.signature.equals("D") || f.signature.equals("F");
    if (set) {
      vm.put(ref, receiver, refs.value(f.signature, fp ? cpu.v[0] : cpu.x[3]));
      return 0;
    }
    long out = refs.bits(f.signature, vm.get(ref, receiver));
    if (fp) cpu.v[0] = out;
    return out;
  }

  private static int width(char type) {
    return switch (type) {
      case 'Z', 'B' -> 1;
      case 'S', 'C' -> 2;
      case 'I', 'F' -> 4;
      case 'D', 'J' -> 8;
      default -> throw new IllegalArgumentException("invalid JNI array type");
    };
  }

  private void transfer(Object array, int first, int count, long pointer, boolean set) {
    Objects.checkFromIndexSize(first, count, Array.getLength(array));
    char type = array.getClass().descriptorString().charAt(1);
    int step = width(type);
    if (type == 'B') {
      if (set) System.arraycopy(mem.get(pointer, count), 0, array, first, count);
      else mem.put(pointer, Arrays.copyOfRange((byte[]) array, first, first + count));
      return;
    }
    for (int i = first; i < first + count; i++, pointer += step) {
      if (set) {
        long b = mem.read(pointer, step);
        switch (type) {
          case 'Z' -> ((boolean[]) array)[i] = b != 0;
          case 'C' -> ((char[]) array)[i] = (char) b;
          case 'S' -> ((short[]) array)[i] = (short) b;
          case 'I' -> ((int[]) array)[i] = (int) b;
          case 'F' -> ((float[]) array)[i] = Float.intBitsToFloat((int) b);
          case 'J' -> ((long[]) array)[i] = b;
          case 'D' -> ((double[]) array)[i] = Double.longBitsToDouble(b);
        }
      } else {
        long b = switch (type) {
          case 'Z' -> ((boolean[]) array)[i] ? 1 : 0;
          case 'C' -> ((char[]) array)[i];
          case 'S' -> ((short[]) array)[i];
          case 'I' -> ((int[]) array)[i];
          case 'F' -> Float.floatToRawIntBits(((float[]) array)[i]);
          case 'J' -> ((long[]) array)[i];
          case 'D' -> Double.doubleToRawLongBits(((double[]) array)[i]);
          default -> throw new IllegalArgumentException();
        };
        mem.write(pointer, step, b);
      }
    }
  }

  private long arrays(int slot, long[] x, Refs refs) {
    if (slot >= 175 && slot <= 182) {
      int n = (int) x[1];
      char type = "ZBCSIJFD".charAt(slot - 175);
      if (n < 0 || n > (32 << 20) / width(type)) throw new Vm.Thrown(new OutOfMemoryError("JNI array"));
      return refs.local(Interpreter.newArray(vm, "[" + type, n));
    }
    Object array = refs.ref(x[1]);
    int length = Array.getLength(array);
    if (slot == 222 || slot < 191) {
      long pointer = refs.copy(Math.multiplyExact(length, width(vm.type(array).charAt(1))), x[2]);
      transfer(array, 0, length, pointer, false);
      return pointer;
    }
    if (slot == 223 || slot < 199) {
      if (x[3] != 2) transfer(array, 0, length, x[2], true);
      if (x[3] != 1) refs.release(x[2]);
    } else transfer(array, (int) x[2], (int) x[3], x[4], slot >= 207);
    return 0;
  }

  // As in native/jnistrings.h, ART keeps modified UTF-8 for NUL and single surrogates,
  // but writes four bytes for a pair. A region can end halfway through one.
  private static byte[] encode(String text, boolean utf) {
    byte[] out = new byte[Math.multiplyExact(text.length(), utf ? 3 : 2)];
    int n = 0;
    for (int i = 0; i < text.length(); i++) {
      char c = text.charAt(i);
      if (!utf) { out[n++] = (byte) c; out[n++] = (byte) (c >> 8); }
      else if (c > 0 && c < 128) out[n++] = (byte) c;
      else if (Character.isHighSurrogate(c) && i + 1 < text.length() && Character.isLowSurrogate(text.charAt(i + 1))) {
        int cp = Character.toCodePoint(c, text.charAt(++i));
        out[n++] = (byte) (240 | cp >> 18);
        out[n++] = (byte) (128 | (cp >> 12 & 63));
        out[n++] = (byte) (128 | (cp >> 6 & 63));
        out[n++] = (byte) (128 | (cp & 63));
      } else {
        if (c < 2048) out[n++] = (byte) (192 | c >> 6);
        else { out[n++] = (byte) (224 | c >> 12); out[n++] = (byte) (128 | (c >> 6 & 63)); }
        out[n++] = (byte) (128 | (c & 63));
      }
    }
    return Arrays.copyOf(out, n);
  }

  private String decode(long ptr) {
    StringBuilder result = new StringBuilder();
    for (int n = 0; n < 8 << 20; n++) {
      int c = (int) mem.read(ptr++, 1);
      if (c == 0) return result.toString();
      // NewStringUTF and ThrowNew take the length from the lead byte alone. ART
      // substitutes '?' for a character cut off by the terminating NUL.
      int extra = c < 128 ? 0 : (c & 32) == 0 ? 1 : (c & 16) == 0 ? 2 : 3;
      if (extra > 0) c &= extra == 1 ? 31 : 15;
      for (int i = 0; i < extra; i++) {
        int next = (int) mem.read(ptr++, 1);
        if (next == 0) return result.append('?').toString();
        c = c << 6 | next & 63;
      }
      if (extra == 3) {
        int bits = c - 0x10000;
        result.append((char) (0xd800 | (bits >> 10 & 1023))).append((char) (0xdc00 | (bits & 1023)));
      } else result.append((char) c);
    }
    throw new IllegalArgumentException("oversized JNI string");
  }

  private Object thrown(String type, String message) {
    // The class's own constructor runs, and what it throws is thrown instead.
    if (vm.definition(type) == null && HostApi.type(type) != null) {
      try { return HostApi.type(type).getConstructor(String.class).newInstance(message); }
      catch (ReflectiveOperationException other) { /* not one with a message */ }
    }
    try {
      Object made = message == null && ArmMembers.find(vm, type, "<init>", "()V", false, false) != null
          ? vm.construct(type, "()V") : vm.construct(type, "(Ljava/lang/String;)V", message);
      return made;
    } catch (Vm.Thrown failed) {
      return failed.value;
    } catch (UnsupportedOperationException e) {
      // As ART: a type without such a constructor is not made, and that is what is thrown.
      if (!(type + ".<init>(Ljava/lang/String;)V").equals(e.getMessage())) throw e;
      return new NoSuchMethodError("no non-static method \"" + type + ".<init>(Ljava/lang/String;)V\"");
    }
  }

  long call(int slot, ArmCpu cpu, Refs refs) {
    long[] x = cpu.x;
    if (slot >= 175 && slot <= 214 || slot == 222 || slot == 223) return arrays(slot, x, refs);
    if (slot >= 28 && slot <= 30 || slot >= 34 && slot <= 93 || slot >= 114 && slot <= 143)
      return callback(slot, cpu, refs);
    if (slot >= 95 && slot <= 112 || slot >= 145 && slot <= 162) return field(slot, cpu, refs);
    switch (slot) {
      case 4: return 0x10006;
      case 6: {
        String name = mem.string(x[1], 4096);
        if (name.startsWith("android/")) return refs.local(vm.classObject("L" + name + ";"));
        if (cpu.state.nativeThread) {
          // On a thread attached via AttachCurrentThread, ART searches only the boot/system classloader.
          String desc = name.startsWith("[") ? name : "L" + name + ";";
          String elem = desc;
          while (elem.startsWith("[")) elem = elem.substring(1);
          if (elem.startsWith("L") && vm.definition(elem) != null && !vm.platform(elem)) {
            throw new Vm.Thrown(new ClassNotFoundException(name.replace('/', '.')));
          }
          return refs.local(vm.findClass(name, false));
        }
        GuestDexNative scope = cpu.state.child;
        if (scope != null) return refs.local(GuestClass.forLoader(vm, name.replace('/', '.'), false, scope.loader));
        return refs.local(vm.findClass(name, false));
      }
      case 7: case 8: {
        if (!(refs.ref(x[1]) instanceof Vm.Obj o) || !(o.data instanceof GuestMember m) || m.isField() != (slot == 8))
          throw new IllegalArgumentException("ARM64 JNI member is not a " + (slot == 7 ? "Method" : "Field"));
        return id(new Member(m.owner(), m.name(), m.descriptorText()));
      }
      case 9: case 12: {
        Member m = members.get(x[2]);
        GuestMember found = m == null ? null : ArmMembers.find(vm, m.owner, m.name, m.signature, slot == 12, (x[3] & 1) != 0);
        if (found == null) throw new IllegalArgumentException("invalid ARM64 JNI member ID");
        return refs.local(found.peer(vm));
      }
      case 10: {
        String parent = vm.superType(refs.type(x[1]));
        return parent == null ? 0 : refs.local(vm.classObject(parent));
      }
      case 11: return vm.assignable(refs.type(x[1]), refs.type(x[2])) ? 1 : 0;
      case 13: refs.pending = new Vm.Thrown(refs.ref(x[1])); return 0;
      case 14: {
        String type = refs.type(x[1]), message = x[2] == 0 ? null : decode(x[2]);
        refs.pending = new Vm.Thrown(thrown(type, message));
        return 0;
      }
      case 15: return refs.pending == null ? 0 : refs.local(refs.pending.value);
      case 16: if (refs.pending != null) System.err.println(refs.pending.getMessage()); return 0;
      case 17: refs.pending = null; return 0;
      case 18: throw new IllegalStateException("ARM64 JNI FatalError: " + mem.string(x[1], 65536) + rt.elf.backtrace(cpu));
      case 19: refs.push(); return 0;
      case 20: {
        if (refs.marks.size() <= refs.callFrame + 1) throw new IllegalArgumentException("JNI PopLocalFrame without PushLocalFrame");
        Object kept = refs.ref(x[1]);
        refs.pop(refs.marks.size() - 1);
        return refs.local(kept);
      }
      case 21: case 226: {
        Object value = refs.ref(x[1]);
        if (value == null) return 0;
        return global(slot == 226 ? new WeakGlobal(value) : value);
      }
      case 22: case 227: globals.remove(x[1]); return 0;
      case 23: refs.locals.remove(x[1]); return 0;
      case 24: return refs.ref(x[1]) == refs.ref(x[2]) ? 1 : 0;
      case 25: return refs.local(refs.ref(x[1]));
      case 26: return x[1] <= 65536 ? 0 : -1;
      case 27: return refs.local(vm.allocate(refs.type(x[1])));
      case 31: return refs.local(vm.classObject(vm.type(refs.ref(x[1]))));
      case 32: return x[1] == 0 || vm.isInstance(refs.ref(x[1]), refs.type(x[2])) ? 1 : 0;
      case 33: case 94: case 113: case 144: return id(slot, refs, x);
      case 163: { // NewString takes UTF-16 units, including unpaired surrogates.
        byte[] bytes = mem.get(x[1], Math.multiplyExact((int) x[2], 2));
        return refs.local(ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN).asCharBuffer().toString());
      }
      case 164: return ((String) refs.ref(x[1])).length();
      case 165: case 169: case 224: {
        if (slot == 169 && x[1] == 0) return 0;
        byte[] bytes = encode((String) refs.ref(x[1]), slot == 169);
        long addr = refs.copy(bytes.length + 2, x[2]);
        mem.put(addr, bytes);
        return addr;
      }
      case 166: case 170: case 225: refs.release(x[2]); return 0;
      case 167: return x[1] == 0 ? 0 : refs.local(decode(x[1]));
      case 168: return encode((String) refs.ref(x[1]), true).length;
      case 171: return Array.getLength(refs.ref(x[1]));
      case 172: {
        int n = (int) x[1];
        if (n < 0 || n > 4 << 20) throw new Vm.Thrown(new OutOfMemoryError("JNI object array"));
        Object[] array = (Object[]) Interpreter.newArray(vm, "[" + refs.type(x[2]), n);
        Arrays.fill(array, refs.ref(x[3]));
        return refs.local(array);
      }
      case 173: return refs.local(((Object[]) refs.ref(x[1]))[(int) x[2]]);
      case 174: ((Object[]) refs.ref(x[1]))[(int) x[2]] = refs.ref(x[3]); return 0;
      case 215: return register(refs, x);
      case 216: {
        String owner = refs.type(x[1]);
        if (!mayRegister(owner)) return -1;
        rt.unregister(owner);
        return 0;
      }
      case 217: vm.monitors.enter(refs.ref(x[1])); return 0;
      case 218: vm.monitors.exit(refs.ref(x[1])); return 0;
      case 219: mem.write(x[1], 8, rt.javaVM); return 0;
      case 220: case 221: {
        String text = (String) refs.ref(x[1]);
        int start = (int) x[2], length = (int) x[3];
        if (start < 0 || length < 0 || start > text.length() - length)
          throw new Vm.Thrown(new StringIndexOutOfBoundsException());
        byte[] bytes = encode(text.substring(start, start + length), slot == 221);
        mem.put(x[4], bytes);
        if (slot == 221) mem.write(x[4] + bytes.length, 1, 0);
        return 0;
      }
      case 228: return refs.pending == null ? 0 : 1;
      case 229: return refs.newDirect(x[1], x[2]);
      case 230: case 231: {
        Object value = Interpreter.identity(refs.ref(x[1]));
        if (!(value instanceof ByteBuffer buffer) || !buffer.isDirect()) return slot == 230 ? 0 : -1;
        return slot == 230 ? refs.direct(buffer) : buffer.capacity();
      }
      case 232: {
        if (refs.locals.containsKey(x[1])) return 1;
        Object global = globals.get(x[1]);
        return global == null ? 0 : global instanceof WeakGlobal ? 3 : 2;
      }
      default: throw new UnsupportedOperationException("unsupported ARM64 JNI table slot " + slot);
    }
  }
}
