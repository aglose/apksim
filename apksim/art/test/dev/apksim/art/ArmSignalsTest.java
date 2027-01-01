package dev.apksim.art;

import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

/** One guest thread stops another with a signal, reads its registers and lets it go on, as a garbage collector does. */
final class ArmSignalsTest {
  private static final int STOP = 10, GO = 12;
  private final ArmRuntime rt;
  private final ArmRuntime.State state;
  private final ArmCpu cpu;
  private final ArmMemory mem;
  private final List<Integer> code = new ArrayList<>();

  static void run(Path apk) throws Exception {
    Vm vm = new Vm(List.of(), "test.signals");
    try (var threads = vm.threads) {
      NativeWay.enable(vm, apk);
      new ArmSignalsTest(vm.natives.armRuntime()).run();
      threads.checkFailure();
    }
  }

  private ArmSignalsTest(ArmRuntime runtime) {
    rt = runtime;
    mem = rt.mem;
    state = rt.new State();
    rt.attach(state);
    cpu = new ArmCpu(mem);
    cpu.tls = state.tls;
  }

  private long call(String name, long... args) {
    System.arraycopy(args, 0, cpu.x, 0, args.length);
    return rt.libc.call(name, cpu, state);
  }
  private static void check(long expected, long value) {
    if (expected != value) throw new AssertionError("expected " + expected + ", got " + value);
  }

  private void put(int... words) { for (int w : words) code.add(w); }
  private void constant(int register, long value) {
    for (int i = 0; i < 4; i++) put((i == 0 ? 0xd2800000 : 0xf2800000) | i << 21 | (int) (value >>> 16 * i & 0xffff) << 5 | register);
  }
  private void library(String name) { constant(8, rt.system(name)); put(0xd63f0100); } // blr x8
  private long function() {
    byte[] bytes = new byte[code.size() * 4];
    var words = java.nio.ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN);
    code.forEach(words::putInt);
    code.clear();
    long at = call("mmap", 0, 4096, 3, 0x22, -1, 0);
    mem.put(at, bytes);
    check(0, call("mprotect", at, 4096, 5));
    return at;
  }
  private long semaphore() { long s = mem.allocate(16); check(0, call("sem_init", s, 0, 0)); return s; }

  /** Go turns a nil pointer into a panic this way: the handler sees the exact place and registers and says where to go on. */
  private void faults() {
    long seen = mem.allocate(8), action = mem.allocate(32), out = mem.allocate(8);
    mem.write(seen, 8, 0);
    put(0xf9400000 | 55 << 10 | 2 << 5 | 9, 0x91001129, 0xf9000000 | 55 << 10 | 2 << 5 | 9); // the saved pc += 4
    put(0xf9400000 | 2 << 10 | 1 << 5 | 10, 0xf9000000 | 23 << 10 | 2 << 5 | 10); // the saved x0 = si_addr
    put(0xf9400000 | 42 << 10 | 2 << 5 | 11); // the saved x19
    constant(9, seen);
    put(0xf940012c, 0x8b0b018c, 0xf900012c, 0xd65f03c0); // *seen += x19; ret
    mem.fill(action, 32, 0);
    mem.write(action, 4, 4); // SA_SIGINFO
    mem.write(action + 8, 8, function());
    check(0, call("sigaction", 11, action, 0));
    int rounds = 8000; // interpreted at first, translated later
    constant(19, 0);
    constant(20, rounds);
    constant(3, 0);
    constant(1, 16);
    put(0x91000673, 0xf9400420, 0x8b000063, 0xf1000694, 0x54000001 | (-4 & 0x7ffff) << 5); // 1: x19++; ldr x0, [x1, #8]; x3 += x0; x20--; b.ne 1b
    put(0xaa0303e0, 0xd65f03c0); // mov x0, x3; ret
    check(0, call("pthread_create", out, 0, function(), 0));
    check(0, call("pthread_join", mem.read(out, 8), out));
    check(24 * rounds, mem.read(out, 8));
    check(rounds * (rounds + 1) / 2, mem.read(seen, 8));
    mem.fill(action, 32, 0);
    check(0, call("sigaction", 11, action, 0));
  }

  private void await(boolean pending) {
    long deadline = System.nanoTime() + 3_000_000_000L;
    while (pending ? state.inbox.pending == 0 : rt.vm.threads.active()) {
      rt.vm.threads.checkFailure();
      if (System.nanoTime() > deadline) throw new AssertionError(pending ? "timer did not fire" : "timer worker still active");
      java.util.concurrent.locks.LockSupport.parkNanos(1_000_000);
    }
  }

  /** Block the notification until its metadata can be checked on the receiving guest thread. */
  private void notifications() {
    long event = mem.allocate(64), out = mem.allocate(16), spec = mem.allocate(32), info = mem.allocate(24);
    mem.fill(event, 64, 0);
    mem.fill(spec, 32, 0);
    mem.write(event, 8, 0x1234567887654321L);
    mem.write(event + 8, 4, STOP);
    mem.write(event + 12, 4, 4); // SIGEV_THREAD_ID
    mem.write(event + 16, 4, 0x7fffffff);
    check(-1, call("timer_create", 1, event, out));
    check(22, mem.read(call("__errno"), 4));
    mem.write(event + 16, 4, state.tid);
    mem.write(out, 8, -1);
    check(0, call("timer_create", 1, event, out));
    long timer = mem.read(out, 8);
    if (timer <= 0) throw new AssertionError("invalid timer_t");

    // The handler copies si_code and the first 16 bytes of the siginfo union.
    constant(9, info);
    put(0xf940042a, 0xf940082b, 0xf9400c2c, 0xa9002d2a, 0xf900092c, 0xd65f03c0);
    long action = mem.allocate(32);
    mem.fill(action, 32, 0);
    mem.write(action, 4, 4); // SA_SIGINFO
    mem.write(action + 8, 8, function());
    check(0, call("sigaction", STOP, action, 0));
    cpu.state = state;
    cpu.x[31] = state.tls + ArmRuntime.TLS + state.stack;
    state.signalMask = 1L << STOP - 1;
    mem.write(spec + 24, 8, 1_000_000);
    check(0, call("timer_settime", timer, 0, spec, 0));
    await(true);
    rt.signals.enter(state);
    state.signalMask = 0;
    try { rt.signals.here(cpu, 0); }
    finally { rt.signals.leave(state); }
    check(-2, (int) mem.read(info, 4));
    check(timer, mem.read(info + 8, 4));
    check(0x1234567887654321L, mem.read(info + 16, 8));

    // Cancelling a far-off timer must release the worker promptly.
    mem.write(spec + 16, 8, 3600);
    check(0, call("timer_settime", timer, 0, spec, 0));
    check(0, call("timer_gettime", timer, spec));
    if (mem.read(spec + 16, 8) <= 0) throw new AssertionError("timer not armed");
    mem.fill(spec, 32, 0);
    check(0, call("timer_settime", timer, 0, spec, 0));
    await(false);
    check(0, call("timer_gettime", timer, spec));
    check(0, mem.read(spec + 16, 8));
    check(0, mem.read(spec + 24, 8));
    mem.write(spec + 16, 8, 3600);
    check(0, call("timer_settime", timer, 0, spec, 0));
    check(0, call("timer_delete", timer));
    check(-1, call("timer_gettime", timer, spec));
    check(22, mem.read(call("__errno"), 4));
    await(false);

    check(0, call("pipe", out));
    long left = mem.read(out, 4), right = mem.read(out + 4, 4);
    mem.write(out, 4, 0); // F_OWNER_TID
    mem.write(out + 4, 4, state.tid);
    check(0, call("fcntl", left, 15, out));
    check(0, call("fcntl", left, 10, STOP));
    check(0, call("fcntl", left, 4, 0x2000));
    state.signalMask = 1L << STOP - 1;
    check(1, call("write", right, out, 1));
    check(1L << STOP - 1, state.inbox.pending);
    rt.signals.enter(state);
    state.signalMask = 0;
    try { rt.signals.here(cpu, 0); }
    finally { rt.signals.leave(state); }
    check(1, mem.read(info, 4)); // POLL_IN
    check(left, mem.read(info + 16, 4));
    check(0, call("fcntl", left, 4, 0));
    check(1, call("write", right, out, 1));
    check(0, state.inbox.pending);
    check(0, call("close", left));
    check(0, call("close", right));
    mem.fill(action, 32, 0);
    check(0, call("sigaction", STOP, action, 0));
  }

  private void alternateStack() {
    long stack = mem.allocate(5120), ss = mem.allocate(24);
    mem.write(ss, 8, stack);
    mem.write(ss + 8, 4, 1); // SS_ONSTACK is accepted, but setting the stack does not enter it.
    mem.write(ss + 16, 8, 5120);
    check(0, call("sigaltstack", ss, ss)); // the same stack_t receives the previous setting
    check(0, mem.read(ss, 8));
    check(2, mem.read(ss + 8, 4));
    check(0, mem.read(ss + 16, 8));

    mem.write(ss + 8, 4, 4);
    mem.write(ss + 16, 8, 5119);
    check(-1, call("sigaltstack", ss, ss));
    check(22, mem.read(call("__errno"), 4));
    check(4, mem.read(ss + 8, 4));
    mem.write(ss + 8, 4, 0);
    check(-1, call("sigaltstack", ss, ss));
    check(12, mem.read(call("__errno"), 4));
    check(5119, mem.read(ss + 16, 8));

    mem.write(ss + 8, 4, 2); // SS_DISABLE ignores size and returns the still-installed stack
    check(0, call("sigaltstack", ss, ss));
    check(stack, mem.read(ss, 8));
    check(0, mem.read(ss + 8, 4));
    check(5120, mem.read(ss + 16, 8));
    check(0, call("sigaltstack", 0, ss));
    check(0, mem.read(ss, 8));
    check(2, mem.read(ss + 8, 4));
    check(0, mem.read(ss + 16, 8));

    if (rt.host != null) return;
    long alt = mem.allocate(32768), seen = mem.allocate(48), action = mem.allocate(32);
    mem.write(ss, 8, alt);
    mem.write(ss + 8, 4, 0);
    mem.write(ss + 16, 8, 32768);
    check(0, call("sigaltstack", ss, 0));
    mem.write(ss + 8, 4, 2); // try to disable from inside the handler
    put(0xa9be7bfd); // stp x29, x30, [sp, #-32]!
    constant(9, seen);
    put(0x910003ea, 0xf900012a); // mov x10, sp; str x10, [x9]
    constant(0, 0);
    constant(1, seen + 24);
    library("sigaltstack");
    constant(0, ss);
    constant(1, 0);
    library("sigaltstack");
    constant(9, seen);
    put(0xf9000520); // str x0, [x9, #8]
    library("__errno");
    constant(9, seen);
    put(0xb940000a, 0xb900112a); // ldr w10, [x0]; str w10, [x9, #16]
    put(0xa8c27bfd, 0xd65f03c0); // ldp x29, x30, [sp], #32; ret
    mem.write(action, 4, 0x08000000); // SA_ONSTACK
    mem.write(action + 8, 8, function());
    check(0, call("sigaction", GO, action, 0));
    check(0, rt.function(rt.system("raise"), GO));
    long first = mem.read(seen, 8);
    if (first <= alt || first > alt + 32768 || (first & 15) != 0)
      throw new AssertionError("raise missed the alternate stack");
    check(alt, mem.read(seen + 24, 8));
    check(1, mem.read(seen + 32, 4)); // SS_ONSTACK
    check(32768, mem.read(seen + 40, 8));
    check(-1, mem.read(seen + 8, 8));
    check(1, mem.read(seen + 16, 4)); // EPERM

    // A second signal interrupts a handler with live frames in the upper half of the stack.
    cpu.state = state;
    cpu.x[31] = alt + 16384;
    rt.signals.enter(state);
    try {
      check(0, rt.signals.send(state.threadId, GO, null));
      rt.signals.here(cpu, 0);
    } finally { rt.signals.leave(state); }
    long nested = mem.read(seen, 8);
    if (nested <= alt || nested >= alt + 16384 || (nested & 15) != 0)
      throw new AssertionError("nested delivery restarted at the top");
    check(alt + 16384, cpu.x[31]);

    // A signal frame cannot spill into whatever allocation precedes this stack.
    cpu.x[31] = alt + 4096;
    rt.signals.enter(state);
    try {
      check(0, rt.signals.send(state.threadId, GO, null));
      rt.signals.here(cpu, 0);
      throw new AssertionError("nested frame exceeded the alternate stack");
    } catch (StackOverflowError expected) {
      check(alt + 4096, cpu.x[31]);
    } finally { rt.signals.leave(state); }
    cpu.x[31] = state.stackTop();

    // A handler on the alternate stack raises a second signal, both on a helper and in the guest loop.
    long outer = mem.allocate(8), go = mem.read(action + 8, 8);
    put(0xa9be7bfd); // stp x29, x30, [sp, #-32]!
    constant(9, outer);
    put(0x910003ea, 0xf900012a); // mov x10, sp; str x10, [x9]
    constant(0, GO);
    library("raise");
    put(0xa8c27bfd, 0xd65f03c0); // ldp x29, x30, [sp], #32; ret
    mem.write(action + 8, 8, function());
    int alarm = 14;
    check(0, call("sigaction", alarm, action, 0));
    for (boolean helper : new boolean[]{true, false}) {
      mem.write(outer, 8, 0);
      mem.fill(seen, 48, 0);
      if (helper) check(0, rt.signals.send(state.threadId, alarm, null));
      rt.signals.enter(state); // waits for the helper, or keeps this signal in the guest
      try {
        if (!helper) {
          check(0, rt.signals.send(state.threadId, alarm, null));
          rt.signals.here(cpu, 0);
        }
      } finally { rt.signals.leave(state); }
      rt.vm.threads.checkFailure();
      check(1, mem.read(seen + 32, 4)); // SS_ONSTACK in the nested handler
      long before = mem.read(outer, 8), after = mem.read(seen, 8);
      if (before > alt + 32768 || after <= alt || after >= before || (after & 15) != 0)
        throw new AssertionError("raise from " + (helper ? "helper" : "guest") + " handler lost the alternate stack");
    }
    check(mem.read(action + 8, 8), call("signal", alarm, 0));
    mem.free(outer);
    check(go, call("signal", GO, 0));
    check(0, call("sigaltstack", 0, seen));
    check(0, mem.read(seen + 8, 4)); // off the alternate stack again
    check(0, call("sigaltstack", ss, 0));
    mem.free(alt);
    mem.free(seen);
    mem.free(action);
  }

  private void blockedSignals() {
    long set = mem.allocate(8), info = mem.allocate(128), timeout = mem.allocate(16);
    mem.fill(timeout, 16, 0);
    check(0, call("pthread_sigmask64", 0, 0, set));
    check(1L << 2 | 1L << 9 | 1L << 12, mem.read(set, 8));
    check(0, call("pthread_sigqueue", state.threadId, STOP, 123));
    check(0, call("raise", STOP)); // the first sender's siginfo wins
    check(0, call("syscall", 136, set, 8));
    check(1L << STOP - 1, mem.read(set, 8));
    check(-1, call("syscall", 137, set, info, timeout, 4));
    check(22, mem.read(call("__errno"), 4));
    check(STOP, call("sigtimedwait", set, info, timeout));
    check(-1, (int) mem.read(info + 8, 4));
    check(123, mem.read(info + 24, 8));
    check(-1, call("sigtimedwait", set, info, timeout));
    check(11, mem.read(call("__errno"), 4));

    mem.write(set, 8, -1);
    check(0, call("sigprocmask", 2, set, 0));
    // A pthread inherits the current mask, then changes only its own.
    long thread = mem.allocate(8), old = mem.allocate(8);
    put(0xa9bf7bfd);
    constant(0, 1); // SIG_UNBLOCK
    constant(1, set);
    constant(2, old);
    library("pthread_sigmask");
    put(0xa8c17bfd, 0xd65f03c0);
    check(0, call("pthread_create", thread, 0, function(), 0));
    check(0, call("pthread_join", mem.read(thread, 8), 0));
    check(~(1L << 8 | 1L << 18 | 0x3ffL << 31), mem.read(old, 8));
    check(mem.read(old, 8), state.signalMask);
    check(0, call("pthread_sigqueue", state.threadId, 64, 1));
    check(0, call("pthread_sigqueue", state.threadId, 64, 2));
    check(0, call("pthread_sigqueue", state.threadId, 42, 3));
    for (int value : new int[]{3, 1, 2}) {
      check(value == 3 ? 42 : 64, call("sigtimedwait64", set, info, timeout));
      check(value, mem.read(info + 24, 8));
    }
    check(0, state.inbox.pending);
    check(0, call("sigprocmask", 1, set, 0));
    check(0, state.signalMask);
  }

  private void ignoredSignals() {
    long set = mem.allocate(8), timeout = mem.allocate(16);
    mem.fill(timeout, 16, 0);
    mem.write(set, 8, 1L << 22); // SIGURG stays blocked until explicitly taken
    check(0, call("pthread_sigmask", 0, set, 0));
    check(0, call("signal", GO, 1)); // SIG_IGN
    rt.signals.enter(state); // keep delivery on this thread
    try {
      check(0, call("pthread_sigqueue", state.threadId, 17, 0)); // SIGCHLD, ignored by default
      check(0, call("pthread_sigqueue", state.threadId, GO, 0));
      check(0, call("raise", 23));
      mem.write(set, 8, 1L << 13); // wait for SIGALRM
      check(-1, call("sigtimedwait", set, 0, timeout));
      check(11, mem.read(call("__errno"), 4)); // EAGAIN, not EINTR
      check(1L << 22, state.inbox.pending);
      mem.write(set, 8, 1L << 22);
      check(23, call("sigtimedwait", set, 0, timeout));
      check(0, call("pthread_sigmask", 1, set, 0));

      // With a handler the same signal interrupts the wait, then gets delivered on return to guest code.
      put(0xd65f03c0); // ret
      long handler = function();
      check(1, call("signal", GO, handler));
      check(0, call("pthread_sigqueue", state.threadId, GO, 0));
      check(-1, call("sigtimedwait", set, 0, timeout));
      check(4, mem.read(call("__errno"), 4));
      check(1L << GO - 1, state.inbox.pending);
      cpu.state = state;
      cpu.x[31] = state.stackTop();
      rt.signals.here(cpu, 0);
      check(0, state.inbox.pending);
      check(handler, call("signal", GO, 0));
    } finally { rt.signals.leave(state); }
  }

  private void queueLimit() {
    long thread = mem.allocate(8), gate = semaphore(), set = mem.allocate(8), info = mem.allocate(128);
    mem.write(set, 8, 1L << 63);
    check(0, call("pthread_sigmask", 0, set, 0));
    put(0xa9bf7bfd);
    library("sem_wait"); // x0 is the argument of the new pthread
    put(0xa8c17bfd, 0xd65f03c0);
    long wait = function();
    // All threads share the quota. A second full queue must fit after the first thread exits.
    for (int round = 0; round < 2; round++) {
      check(0, call("pthread_create", thread, 0, wait, gate));
      long child = mem.read(thread, 8);
      try {
        for (int n = 0; n < 8192; n++) check(0, call("pthread_sigqueue", child, 64, n));
        check(11, call("pthread_sigqueue", state.threadId, 64, 0));
      } finally {
        check(0, call("sem_post", gate));
        check(0, call("pthread_join", child, 0));
      }
    }
    check(0, call("sem_destroy", gate));
    long timeout = mem.allocate(16);
    mem.fill(timeout, 16, 0);
    mem.fill(info, 128, 0);
    mem.write(info + 8, 4, -1); // SI_QUEUE
    mem.write(info + 24, 8, 0x123456789abcdefL);
    check(0, call("syscall", 240, call("getpid"), state.tid, 64, info)); // rt_tgsigqueueinfo
    mem.fill(info, 128, 0);
    check(64, call("syscall", 137, set, info, timeout, 8));
    check(-1, (int) mem.read(info + 8, 4));
    check(0x123456789abcdefL, mem.read(info + 24, 8));
    check(0, call("pthread_sigmask", 1, set, 0));
  }

  private void run() {
    // Native libraries must query and drain the same pending signals that raise and pthread_kill queue.
    for (String name : List.of("raise", "pthread_kill", "sigpending", "sigpending64", "sigwait", "sigwait64",
        "sigwaitinfo", "sigwaitinfo64", "sigtimedwait", "sigtimedwait64")) {
      if (HostImports.of(name, rt.libc) != HostImports.Kind.NATIVE || HostImports.either(name, rt.libc))
        throw new AssertionError(name + " must use bionic's signal queue");
    }
    alternateStack();
    if (rt.host == null) {
      blockedSignals();
      ignoredSignals();
      queueLimit();
      notifications();
    }
    faults();
    long stopped = semaphore(), resumed = semaphore(), gate = semaphore(), seen = mem.allocate(16), set = mem.allocate(8), flag = mem.allocate(4);
    mem.write(set, 8, 1L << STOP - 1 | 1L << GO - 1);
    check(0, call("pthread_sigmask", 1, set, 0)); // these handlers must run in each new pthread
    call("sigfillset", set);
    call("sigdelset", set, GO);

    put(0xa9be7bfd); // stp x29, x30, [sp, #-32]!
    put(0xf9400000 | 432 / 8 << 10 | 2 << 5 | 10); // ldr x10, the interrupted SP
    put(0xf9400000 | (184 + 19 * 8) / 8 << 10 | 2 << 5 | 11); // ldr x11, and x19
    constant(9, seen);
    put(0xa9002d2a); // stp x10, x11, [x9]
    constant(0, stopped);
    library("sem_post");
    constant(0, set);
    library("sigsuspend");
    constant(0, resumed);
    library("sem_post");
    put(0xa8c27bfd, 0xd65f03c0); // ldp x29, x30, [sp], #32; ret
    long handler = function(), action = mem.allocate(32);
    mem.fill(action, 32, 0);
    mem.write(action, 4, 0x10000004); // SA_SIGINFO | SA_RESTART
    mem.write(action + 8, 8, handler);
    check(0, call("sigaction", STOP, action, 0));
    put(0xd65f03c0);
    mem.write(action + 8, 8, function());
    check(0, call("sigaction", GO, action, 0));

    // One thread waits in a semaphore, the other computes in a loop until a flag is set.
    put(0xa9bf7bfd);
    constant(19, 0x1234);
    constant(0, gate);
    library("sem_wait");
    put(0xaa1303e0, 0xa8c17bfd, 0xd65f03c0); // mov x0, x19; ldp; ret
    long waits = function();
    constant(19, 0x5678);
    constant(1, flag);
    put(0xb9400022, 0x34ffffe2, 0xaa1303e0, 0xd65f03c0); // 1: ldr w2, [x1]; cbz w2, 1b; mov x0, x19; ret
    long spins = function();

    for (int round = 0; round < 2; round++) {
      mem.write(flag, 4, 0);
      long out = mem.allocate(8);
      check(0, call("pthread_create", out, 0, round == 0 ? waits : spins, 0));
      long thread = mem.read(out, 8);
      try { Thread.sleep(50); } catch (InterruptedException e) { throw new AssertionError(e); }
      for (int again = 0; again < 20; again++) {
        mem.write(seen + 8, 8, 0);
        check(0, call("pthread_kill", thread, STOP));
        check(0, call("sem_wait", stopped));
        check(round == 0 ? 0x1234 : 0x5678, mem.read(seen + 8, 8));
        if (round == 0 && again == 0) { // the wait is over, but the thread stays stopped
          call("sem_post", gate);
          try { Thread.sleep(50); } catch (InterruptedException e) { throw new AssertionError(e); }
          check(0, call("pthread_kill", thread, 0));
          check(1, mem.read(seen, 8) > 0 ? 1 : 0);
        }
        check(0, call("pthread_kill", thread, GO)); // its sigsuspend ends
        check(0, call("sem_wait", resumed));
        if (round == 0) break;
      }
      mem.write(flag, 4, 1);
      check(0, call("pthread_join", thread, out));
      check(round == 0 ? 0x1234 : 0x5678, mem.read(out, 8));
      check(3, call("pthread_kill", thread, STOP));
    }
  }
}
