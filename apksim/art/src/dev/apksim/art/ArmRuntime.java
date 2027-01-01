package dev.apksim.art;

import java.lang.ref.WeakReference;
import java.lang.reflect.Modifier;
import java.nio.file.Path;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.LongAdder;

/** A VM-local Android/AArch64 ABI. All registers, addresses, ELF data and handles are guest values. With {@link #host}
 * the processor runs the libraries' code itself, and addresses are the process's: see HostArm. */
final class ArmRuntime {
  static final long JNI = 0x70000000L, JAVA_VM = JNI + 0x1000, IMPORTS = JNI + 0x2000, SVC = 0x70fffff0L;
  static final int STACK = 1 << 20, TLS = 64 << 10;
  final Vm vm;
  final ArmMemory mem;
  /** Runs the libraries natively, or null: they are interpreted. */
  final HostArm host;
  final ArmElf elf;
  final ArmFonts fonts = new ArmFonts();
  final ArmLibc libc;
  final ArmJni jni;
  final long javaVM, envTable;
  final ArmCpu.Trap trap = this::trap;
  final ArmSignals signals = new ArmSignals(this);
  private final Map<String, Long> registered = new ConcurrentHashMap<>();
  // Registrations in a failed JNI_OnLoad must not escape. Nested loads commit independently.
  private final ThreadLocal<Map<String, Long>> initializing = new ThreadLocal<>();
  private final Map<String, Long> exports = new ConcurrentHashMap<>();
  private final List<Long> roots = new CopyOnWriteArrayList<>();
  private final Set<String> loaded = new HashSet<>(), loading = new HashSet<>();
  private final Set<String> rejected = new HashSet<>();
  private final Map<String, Long> traps = new HashMap<>();
  private final LongAdder instructions = new LongAdder(), calls = new LongAdder();
  // Weak: a test run's main thread outlives each test's app and would keep it by this state. The map has them.
  private final ThreadLocal<WeakReference<State>> threads = new ThreadLocal<>();
  private final Map<Thread, State> attached = Collections.synchronizedMap(new WeakHashMap<>());
  private final java.util.concurrent.atomic.AtomicLong threadIds = new java.util.concurrent.atomic.AtomicLong(0x100000000L);

  final class State {
    final int stack;
    final long tls, stackBase;
    // Handles outlive native stacks until pthread_join or pthread_detach.
    final long threadId = threadIds.incrementAndGet(), env;
    final ArmJni.Refs refs = jni.new Refs();
    /** The gettid of the thread it is attached to. */
    int tid;
    volatile ArmCpu current;
    GuestDexNative child; // defining loader of the innermost JNI call, null for the app
    long cleanup; // top __pthread_cleanup_t in this thread's guest frames
    long[] specific = new long[16];
    List<long[]> atExit; // C++ thread_local destructors: function, object
    long locale = -1; // LC_GLOBAL_LOCALE
    long dlerror, strtok;
    volatile long signalMask = ArmSignals.ART_MASK;
    boolean nativeThread;
    final ArmSignals.Inbox inbox = new ArmSignals.Inbox();
    ArmSignals signals() { return signals; }
    final long[] signalStack = {0, 2, 0}; // SS_DISABLE
    int depth;
    // One CPU for each nested call, kept for the next.
    private final List<ArmCpu> cpus = new ArrayList<>();
    private final List<Long> frames = new ArrayList<>(); // HostArm.frame, one for each nested call

    long frame() {
      while (frames.size() <= depth) frames.add(host.frame());
      return frames.get(depth);
    }

    long stackTop() { return stackBase + stack & -16L; }

    boolean onSignalStack(long sp) {
      long base = signalStack[0], size = signalStack[2];
      return signalStack[1] != 2 && base > 0 && size > 0 && size <= ArmMemory.SPACE - base
          && sp > base && sp <= base + size;
    }

    /** SA_ONSTACK switches stacks only once. Nested handlers continue below the interrupted SP. */
    long signalTop(long sp, int flags) {
      if ((flags & 0x08000000) == 0 || signalStack[1] == 2 || onSignalStack(sp)) return sp;
      long top = signalStack[0] + signalStack[2];
      if (!onSignalStack(top)) throw ArmMemory.fault("invalid signal stack", signalStack[0]);
      return top;
    }

    State() { this(0, STACK); }
    State(long base, int stack) {
      this.stack = stack;
      // Freeing TLS on detach must leave a stack supplied by pthread_attr_setstack with the app.
      tls = mem.allocate(host != null ? 256 : base == 0 ? TLS + stack : TLS);
      stackBase = base == 0 ? tls + TLS : base;
      if (host != null) mem.fill(tls, 256, 0);
      env = tls + 128;
      mem.write(tls, 8, tls);
      mem.write(tls + 40, 8, 0x4b3c3a260079c100L); // Bionic TLS_SLOT_STACK_GUARD
      mem.write(env, 8, envTable);
    }

    ArmCpu cpu() {
      if (cpus.size() == depth) {
        ArmCpu cpu = new ArmCpu(mem, nativeThread && host == null && vm.threads.virtualWorker());
        cpu.tls = tls;
        cpu.state = this;
        cpus.add(cpu);
      }
      return cpus.get(depth);
    }

    /** Where strtok keeps its place in this thread. */
    long strtok() { return tls + 152; }
  }

  ArmRuntime(Vm vm, Path apk, HostArm host) {
    this.vm = vm;
    this.host = host;
    mem = new ArmMemory(host == null ? null : host.bridge);
    if (host != null) host.attach(this);
    envTable = table(JNI, 234);
    javaVM = mem.allocate(8);
    mem.write(javaVM, 8, table(JAVA_VM, 8));
    jni = new ArmJni(this);
    libc = new ArmLibc(this);
    elf = host != null ? new HostArm.Elf(host, mem, apk)
        : new ArmElf(mem, apk, this::resolve, address -> execute(address, false, null, null));
    elf.install = vm.framework.context.sourceDir();
  }

  String packageName() { return vm.framework.context.packageName(); }

  String stats() {
    return (host != null ? " arm64Native=1" : "") + " arm64Calls=" + calls.sum() + " arm64Instructions=" + instructions.sum() + " arm64Bytes=" + mem.used();
  }

  private final Map<Long, Vm.Obj> attachedPeers = new java.util.concurrent.ConcurrentHashMap<>();

  Vm.Obj peerOf(long threadId) { return attachedPeers.get(threadId); }

  void attach(State state) {
    state.tid = vm.threads.tid();
    Vm.Obj peer = vm.threads.current();
    if (peer != null) attachedPeers.put(state.threadId, peer);
    signals.started(state);
    attached.put(Thread.currentThread(), state);
    threads.set(new WeakReference<>(state));
  }

  private State known() {
    WeakReference<State> known = threads.get();
    return known == null ? null : known.get();
  }

  State state() {
    State s = known();
    if (s == null) attach(s = new State());
    return s;
  }

  void detach() {
    mem.idle.enter();
    try { detachActive(); }
    finally { mem.idle.leave(); }
  }

  private void detachActive() {
    State s = known();
    if (s != null) {
      if (!vm.threads.closed) libc.sync.finish(s);
      libc.looper.detach(s.tls);
      signals.finished(s);
      // Only ArmThreads keeps a completed joinable thread, until pthread_join or pthread_detach.
      attachedPeers.remove(s.threadId);
      mem.free(s.tls);
      for (long frame : s.frames) mem.free(frame);
      attached.remove(Thread.currentThread());
      threads.remove();
    }
  }

  private long table(long address, int count) {
    long table = mem.allocate(count * 8);
    for (int i = 3; i < count; i++) mem.write(table + 8L * i, 8, host != null ? host.stub(address + i * 4L) : address + i * 4L);
    return table;
  }

  // A missing library function may only be used in a feature the app never enters.
  // Give it a trap that names it. No fallback to the host C library or kernel.
  long resolve(String name) {
    synchronized (traps) {
      Long known = traps.get(name);
      if (known != null) return known;
      long address = libc.dataSymbol(name);
      // These NDK imports are pointer variables, not functions. A missing value is a null
      // pointer in a guest cell, never the address of a trap. Keep it out of dlsym.
      if (address == 0 && (name.startsWith("AMEDIAFORMAT_KEY_") || name.startsWith("SL_IID_") || name.startsWith("XA_IID_")))
        address = mem.allocate(8);
      if (address == 0) {
        address = IMPORTS + 4L * imports.size();
        if (address >= SVC) throw new UnsatisfiedLinkError("ARM64 import limit");
        long stub = host != null ? host.stub(address) : address;
        ImportSlot slot = new ImportSlot(name);
        ImportSlot[] all = Arrays.copyOf(slots, Math.max(slots.length, imports.size() + 256));
        all[imports.size()] = slot;
        imports.add(slot);
        slots = all;
        if (ArmJump.is(name)) mem.blocks.jumps.add(address);
        address = stub;
      }
      traps.put(name, address);
      return address;
    }
  }

  /** dlsym in one of Android's own libraries. Unlike an import, a name we do not have is not found. */
  long system(String name) {
    synchronized (traps) {
      return libc.data(name) || libc.bind(name) != null ? resolve(name) : 0;
    }
  }

  private static final class ImportSlot {
    final String name;
    ArmImport call;
    ImportSlot(String name) { this.name = name; }
  }
  private final List<ImportSlot> imports = new ArrayList<>();
  private volatile ImportSlot[] slots = new ImportSlot[0];

  /** The import at a trap address, for a diagnostic. */
  String importName(long address) {
    int i = (int) (address - IMPORTS) / 4;
    return i >= 0 && i < slots.length && slots[i] != null ? slots[i].name : null;
  }

  private void trap(ArmCpu cpu, long pc) {
    State s = cpu.state;
    if (cpu.handler) { answer(cpu, s, pc); return; }
    signals.leave(s);
    answer(cpu, s, pc);
    signals.enter(s);
  }

  /**
   * The state of a thread whose native code calls. One that the libraries made themselves has none yet, and no call of
   * Java's below it: its frame of local references stays until it ends, as an attached thread's does.
   */
  State upcall() {
    State s = known();
    if (s == null) {
      if (vm.threads.closed) throw new java.util.concurrent.CancellationException("guest VM has closed");
      s = new State();
      s.nativeThread = true;
      attach(s);
    }
    if (s.current == null) {
      s.current = s.cpu();
      s.depth++;
      s.refs.callFrame = s.refs.push();
    }
    return s;
  }

  /** A thread the libraries made ends with an exception that nothing of theirs handles. */
  void died(Throwable error) { vm.threads.died(error); }

  // Optional media constructors return a null handle on failure (native/ndk_returns.h).
  // Only direct imports get this fallback. A probe through dlsym must still fail.
  private ArmImport missingImport(String name) {
    return switch (name) {
      case "AMediaFormat_new", "AMediaExtractor_new", "AMediaMuxer_new", "AMediaDataSource_new", "AMediaDataSource_newUri",
          "AMediaCodec_createCodecByName", "AMediaCodec_createDecoderByType", "AMediaCodec_createEncoderByType",
          "AMediaCodecCryptoInfo_new", "AMediaCrypto_new", "AMediaDrm_createByUUID" ->
          (cpu, state) -> { libc.errno(cpu, 38); return 0; };
      default -> throw new UnsupportedOperationException("ARM64 unsupported import " + name);
    };
  }

  void answer(ArmCpu cpu, State s, long pc) {
    if (pc == SVC) {
      long x1 = cpu.x[1], x2 = cpu.x[2]; // a system call changes x0 only
      cpu.x[0] = libc.kernel.call(cpu, s, cpu.x[8]);
      cpu.x[1] = x1;
      cpu.x[2] = x2;
    }
    else if (pc >= IMPORTS) {
      int i = (int) (pc - IMPORTS) / 4;
      ImportSlot slot = i < slots.length ? slots[i] : null;
      if (slot == null) throw new UnsupportedOperationException("invalid ARM64 trap " + pc);
      ArmImport call = slot.call;
      if (call == null) {
        call = libc.bind(slot.name);
        if (call == null) call = missingImport(slot.name);
        slot.call = call;
      }
      cpu.x[0] = call.call(cpu, s);
    } else if (pc >= JAVA_VM) {
      cpu.x[0] = switch ((int) (pc - JAVA_VM) / 4) {
        case 4, 6, 7 -> { mem.write(cpu.x[1], 8, s.env); yield 0; }
        case 5 -> 0;
        default -> throw new UnsupportedOperationException("ARM64 JavaVM slot " + (pc - JAVA_VM) / 4);
      };
    } else {
      try {
        cpu.x[0] = jni.call((int) (pc - JNI) / 4, cpu, s.refs);
      } catch (Vm.Thrown thrown) {
        s.refs.pending = thrown;
        cpu.x[0] = 0;
      } catch (NullPointerException | ClassCastException wrong) {
        // A phone aborts on such a reference. The host's exception must not unwind native frames: their destructors never ran.
        throw new UnsupportedOperationException("JNI function " + (pc - JNI) / 4 + ": " + wrong.getMessage(), wrong);
      }
    }
  }

  void register(Map<String, Long> methods) {
    Map<String, Long> pending = initializing.get();
    (pending == null ? registered : pending).putAll(methods);
  }

  void unregister(String owner) {
    Map<String, Long> pending = initializing.get();
    if (pending == null) registered.keySet().removeIf(k -> k.startsWith(owner));
    else {
      pending.keySet().removeIf(k -> k.startsWith(owner));
      for (String key : registered.keySet()) if (key.startsWith(owner)) pending.put(key, 0L);
    }
  }

  synchronized void load(String name) {
    mem.idle.enter();
    try { loadActive(name, null, null); }
    finally { mem.idle.leave(); }
  }

  synchronized void loadChild(GuestDexNative scope, GuestDexNative.Entry entry) {
    mem.idle.enter();
    try { loadActive("child:" + entry.id(), scope, entry); }
    finally { mem.idle.leave(); }
  }

  private final Map<String, GuestDexNative> owners = new HashMap<>();

  private void loadActive(String name, GuestDexNative scope, GuestDexNative.Entry entry) {
    if (scope == null && !name.matches("[a-zA-Z0-9_+-][a-zA-Z0-9._+-]{0,199}")) throw new UnsatisfiedLinkError("invalid ARM64 library name");
    if (rejected.contains(name)) throw new UnsatisfiedLinkError("JNI_OnLoad failed on a previous attempt to load \"" + name + "\"");
    if (scope != null && owners.containsKey(name) && owners.get(name) != scope)
      throw new UnsatisfiedLinkError(entry.file() + " already opened by ClassLoader");
    if (loaded.contains(name) || !loading.add(name)) return;
    if (scope != null) owners.put(name, scope);
    State thread = state();
    GuestDexNative previous = thread.child;
    thread.child = scope;
    List<Long> roots = scope == null ? this.roots : scope.roots;
    try {
      long module = scope == null ? elf.load(name) : elf.loadChild(scope, entry, false);
      long init = elf.symbol(module, "JNI_OnLoad", scope);
      // During OnLoad the library's exports and registrations can already be called.
      roots.add(module);
      boolean done = false;
      Vm.Thrown onLoadPending = null;
      try {
        if (init != 0) {
          Map<String, Long> outer = initializing.get(), pending = new HashMap<>();
          initializing.set(pending);
          try {
            Vm.Thrown[] pendingOut = new Vm.Thrown[1];
            int version = (int) executeOnLoad(init, pendingOut);
            if (version == -1)
              throw new UnsatisfiedLinkError("JNI_ERR returned from JNI_OnLoad in \"" + name + "\"");
            if (version != 0x10002 && version != 0x10004 && version != 0x10006)
              throw new UnsatisfiedLinkError("Bad JNI version returned from JNI_OnLoad in \"" + name + "\": " + version);
            pending.forEach((key, fn) -> {
              if (fn == 0) registered.remove(key);
              else registered.put(key, fn);
            });
            onLoadPending = pendingOut[0];
          } finally {
            if (outer == null) initializing.remove();
            else initializing.set(outer);
          }
        }
        loaded.add(name);
        done = true;
      } finally {
        if (!done) {
          rejected.add(name);
          roots.remove(Long.valueOf(module));
          exports.clear();
        }
      }
      if (onLoadPending != null) throw onLoadPending;
    } finally {
      thread.child = previous;
      if (!loaded.contains(name)) owners.remove(name);
      loading.remove(name);
    }
  }

  private static String mangle(String input) {
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < input.length(); i++) {
      char c = input.charAt(i);
      if (c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9') out.append(c);
      else out.append(switch (c) {
        case '/' -> "_";
        case '_' -> "_1";
        case ';' -> "_2";
        case '[' -> "_3";
        default -> "_0" + HexFormat.of().toHexDigits(c);
      });
    }
    return out.toString();
  }

  private long lookup(String owner, String key, GuestDexNative scope) {
    if (scope != null) {
      owner = GuestDex.original(owner);
      key = key.replaceAll("L\1[0-9]+/", "L");
    }
    int p = key.indexOf('(');
    String symbol = "Java_" + mangle(owner.substring(1, owner.length() - 1)) + "_" + mangle(key.substring(0, p));
    String full = symbol + "__" + mangle(key.substring(p + 1, key.indexOf(')')));
    for (long module : scope == null ? roots : scope.roots) {
      long target = elf.symbol(module, symbol, scope);
      if (target == 0) target = elf.symbol(module, full, scope);
      if (target != 0) return target;
    }
    throw new UnsatisfiedLinkError("ARM64 native method not found: " + owner + "." + key);
  }

  Object invoke(String owner, String key, int flags, Object[] words) {
    mem.idle.enter();
    try {
      State thread = state();
      GuestDexNative outer = thread.child;
      thread.child = owner.startsWith(GuestDex.PREFIX) ? vm.natives.child(owner) : null;
      try { return invokeActive(owner, key, flags, words); }
      finally { thread.child = outer; }
    } finally { mem.idle.leave(); }
  }

  private final Map<String, Boolean> criticalCache = new java.util.concurrent.ConcurrentHashMap<>();

  private boolean isCriticalNative(String owner, String key, int flags) {
    if (!Modifier.isStatic(flags)) return false;
    return criticalCache.computeIfAbsent(owner + key, k -> {
      int p = key.indexOf('(');
      return vm.reflection.hasMethodAnnotation(owner, key.substring(0, p), key.substring(p),
          "Ldalvik/annotation/optimization/CriticalNative;");
    });
  }

  private Object invokeActive(String owner, String key, int flags, Object[] words) {
    String id = owner + key;
    Map<String, Long> pending = initializing.get();
    Long address = pending == null ? null : pending.get(id);
    if (address == null) address = registered.get(id);
    if (address == null || address == 0) address = exports.computeIfAbsent(id, ignored -> lookup(owner, key, state().child));
    boolean critical = isCriticalNative(owner, key, flags);
    Object receiver = Modifier.isStatic(flags) ? vm.classObject(owner) : null;
    calls.increment();
    return execute(address, false, new Call(receiver, key.substring(key.indexOf('(')), critical), SoftwareEngines.words(owner, key, words, vm));
  }

  private record Call(Object type, String signature, boolean critical) {}

  private int executeOnLoad(long address, Vm.Thrown[] pendingOut) {
    return (int) executeInternal(address, true, null, null, pendingOut, 0);
  }

  long function(long address, long... args) {
    mem.idle.enter();
    try { return functionActive(address, args); }
    finally { mem.idle.leave(); }
  }

  private long functionActive(long address, long... args) {
    if (args.length > 8) throw new IllegalArgumentException("too many ARM64 register arguments");
    return (long) execute(address, false, null, null, args);
  }

  private Object execute(long address, boolean onLoad, Call method, Object[] words, long... args) {
    return executeInternal(address, onLoad, method, words, null, 0, args);
  }

  void signalHandler(long handler, int flags, long... args) {
    mem.idle.enter();
    try { executeInternal(handler, false, null, null, null, flags, args); }
    finally { mem.idle.leave(); }
  }

  private Object executeInternal(long address, boolean onLoad, Call method, Object[] words, Vm.Thrown[] onLoadPending,
                                 int signalFlags, long... args) {
    State state = state();
    ArmCpu parent = state.current;
    if (state.depth >= 512) throw new StackOverflowError("ARM64 callback depth");
    ArmCpu cpu = state.cpu();
    long frame = host != null ? state.frame() : 0;
    if (host != null) cpu.x[31] = HostArm.stack(frame);
    else {
      long sp = state.signalTop(parent == null ? state.stackTop() : parent.x[31], signalFlags);
      long top = parent == null ? sp & -16L : sp - 256 & -16L;
      if ((top < state.stackBase + 4096 || top > state.stackTop()) && !state.onSignalStack(top))
        throw new StackOverflowError("ARM64 stack");
      cpu.x[31] = top;
    }
    cpu.depth = parent == null ? 0 : parent.depth; // they share a Java stack
    elf.initTls(cpu.tls);
    ArmJni.Refs refs = state.refs;
    int outerFrame = refs.callFrame;
    int mark = refs.push();
    refs.callFrame = mark;
    state.current = cpu;
    state.depth++;
    Vm.Thrown previous = refs.pending;
    refs.pending = null;
    try {
      if (onLoad) cpu.x[0] = javaVM;
      else if (method == null) System.arraycopy(args, 0, cpu.x, 0, args.length);
      if (method != null) {
        int gp;
        if (method.critical) {
          gp = 0;
        } else {
          cpu.x[0] = state.env;
          cpu.x[1] = refs.local(method.type != null ? method.type : words[0]);
          gp = 2;
        }
        // AAPCS64 allocates GP and FP registers independently, then spills in argument order.
        int fp = 0, spill = 0, word = method.type == null ? 1 : 0;
        cpu.x[31] -= (words.length * 8L + 15) & ~15L;
        for (String type : ArmJni.params(method.signature)) {
          long bits = refs.bits(type, words[word]);
          word += Vm.wide(type) ? 2 : 1;
          boolean vector = type.equals("D") || type.equals("F");
          if (vector && fp < 8) cpu.v[fp++] = bits;
          else if (!vector && gp < 8) cpu.x[gp++] = bits;
          else mem.write(cpu.x[31] + 8L * spill++, 8, bits);
        }
      }
      if (host != null) host.run(cpu, address, frame);
      else {
        signals.enter(state);
        cpu.run(address, trap);
      }
      if (onLoad && onLoadPending != null) {
        onLoadPending[0] = refs.pending;
        return (int) cpu.x[0];
      }
      if (refs.pending != null) throw refs.pending;
      if (onLoad) return (int) cpu.x[0];
      if (method == null) return cpu.x[0];
      String ret = method.signature.substring(method.signature.indexOf(')') + 1);
      return refs.value(ret, ret.equals("F") || ret.equals("D") ? cpu.v[0] : cpu.x[0]);
    } catch (java.util.concurrent.CancellationException closed) { throw closed;
    } catch (IllegalArgumentException | IllegalStateException | IndexOutOfBoundsException | UnsupportedOperationException e) { throw crash(cpu, e);
    } finally {
      if (host == null) signals.leave(state);
      instructions.add(cpu.instructions);
      refs.pending = previous;
      refs.pop(mark);
      refs.callFrame = outerFrame;
      state.current = parent;
      state.depth--;
    }
  }

  /** Native code did what ends a process on a phone: no catch in the app's Java gets to see it. */
  static final class Crash extends UnsupportedOperationException {
    Crash(String message, Throwable cause) { super(message, cause); }
  }

  /** Translated code keeps registers of its own, so the first line is where that piece of code began or later. */
  RuntimeException crash(ArmCpu cpu, RuntimeException e) {
    if (e instanceof Crash || e instanceof Vm.Thrown) return e;
    String message = String.valueOf(e.getMessage());
    if (!message.contains("\n    at ")) message += (host != null ? "" : "\n    at " + elf.where(cpu.at())) + elf.backtrace(cpu);
    Crash crash = new Crash(message, e);
    vm.stack.where(e, null);
    for (Throwable frame : e.getSuppressed()) crash.addSuppressed(frame); // the app's Java that a nested call came through
    return crash;
  }
}
