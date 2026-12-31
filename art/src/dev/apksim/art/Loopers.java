package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.PriorityQueue;
import java.util.Set;
import java.util.WeakHashMap;
import java.util.function.Predicate;

/** Handler, Looper, Message and MessageQueue. Each looper thread has its own timer queue. The framework drains the
 * main queue in its frame loop. Posting and taking are synchronized, but callbacks run outside the queue lock. */
final class Loopers {
  static final String MESSAGE = "Landroid/os/Message;";
  static final String THREAD = "Landroid/os/HandlerThread;";
  static final String HANDLER = "Landroid/os/Handler;";
  static final String LOOPER = "Landroid/os/Looper;";
  static final String QUEUE = "Landroid/os/MessageQueue;";
  private static final String CALLBACK = "Landroid/os/Handler$Callback;", RUNNABLE = "Ljava/lang/Runnable;", BUNDLE = "Landroid/os/Bundle;";

  private record Handler(Loop loop, Object callback, boolean async) {}
  private static Loop target(Obj owner) {
    return owner.data instanceof Handler h ? h.loop : (Loop) owner.data;
  }

  private record Post(long dueNs, long due, long sequence, Obj owner, Object task, Object token, boolean delayed) {}

  private static final class Loop {
    final Obj thread;
    final Obj looper = new Obj(LOOPER), queue = new Obj(QUEUE);
    final PriorityQueue<Post> posts = new PriorityQueue<>(Comparator.comparingLong(Post::dueNs).thenComparingLong(Post::sequence));
    final List<Object> idlers = new ArrayList<>();
    long sequence, front;
    volatile boolean started, quit, idled;

    Loop(Obj thread) {
      this.thread = thread;
      looper.data = queue.data = this;
      ((GuestThreads.State) thread.data).looper = this;
    }

    synchronized long delayNanos(long nowNs) {
      long next = posts.isEmpty() ? 60_000_000_000L : Math.max(0, Math.min(60_000_000_000L, posts.peek().dueNs - nowNs));
      return idlers.isEmpty() || idled ? next : 0;
    }

    synchronized long delay(long now) {
      long next = posts.isEmpty() ? 60_000 : Math.max(0, Math.min(60_000, posts.peek().due - now));
      return idlers.isEmpty() || idled ? next : 0;
    }

    synchronized boolean dueNanos(long nowNs) { return !posts.isEmpty() && posts.peek().dueNs <= nowNs; }
  }

  private final Loop main;
  /** Every other looper's queue, to be woken when the clock moves. */
  private final Set<Loop> others = Collections.newSetFromMap(new WeakHashMap<>());
  private final Object sleepers = new Object();
  // Espresso takes a message this close for work that it waits for. Its own timeouts lie seconds ahead.
  private static final long SKIP_NS = 1_000_000_000L;

  private List<Loop> others() { synchronized (others) { return List.copyOf(others); } }

  void clockMoved() {
    synchronized (sleepers) { sleepers.notifyAll(); }
    for (Loop loop : others()) synchronized (loop) { loop.notifyAll(); }
  }

  void sleepUntil(long ns) throws InterruptedException {
    synchronized (sleepers) {
      for (long left; (left = ns - vm.framework.nowNanos()) > 0;) sleepers.wait(left / 1_000_000L, (int) (left % 1_000_000L));
    }
  }

  long othersDelayNanos(long nowNs) {
    long least = Long.MAX_VALUE;
    for (Loop loop : others()) synchronized (loop) {
      if (!loop.quit && !loop.posts.isEmpty()) least = Math.min(least, Math.max(0, loop.posts.peek().dueNs - nowNs));
    }
    return least;
  }
  private final Vm vm;
  private final Obj executor = new Obj("Ljava/util/concurrent/Executor;");

  Loopers(Vm vm) {
    this.vm = vm;
    main = new Loop(vm.threads.main());
    main.started = true;
    executor.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("execute(Ljava/lang/Runnable;)V"); }
      public Object call(Vm vm, String key, Object[] words) {
        post(executor, Vm.ref(words[1]), 0);
        return null;
      }
    };
  }

  private Loop current() { return (Loop) ((GuestThreads.State) vm.threads.current().data).looper; }
  Obj mainLooper() { return main.looper; }
  Obj mainHandler() {
    Obj h = new Obj(HANDLER);
    h.data = main;
    return h;
  }
  Obj mainExecutor() { return executor; }
  /** The calling thread's looper, or null. */
  Obj looper() { return current() == null ? null : current().looper; }

  void runOnUiThread(Object task) {
    if (current() == main) vm.call(Objects.requireNonNull(task), "run", "()V");
    else post(executor, task, 0);
  }
  long delay(long now) { return main.delay(now); }
  long delayNanos(long nowNs) { return main.delayNanos(nowNs); }

  boolean dispatch(long now) { return dispatchNanos(now * 1_000_000L, false); }

  /** The acquired main queue is driven by the instrumentation runner. Keep the ordinary
   * UI pump available for synchronous requests, but never take a message behind its back. */
  private TestQueue acquired;

  /** Whether a test takes the main queue's messages itself. */
  boolean held() { synchronized (main) { return acquired != null; } }

  Obj acquire(Obj looper) {
    if (looper != main.looper) throw new UnsupportedOperationException("acquireLooperManager on a secondary looper");
    synchronized (main) {
      if (acquired != null) throw new Vm.Thrown(new RuntimeException("Looper already held"));
      Obj peer = new Obj("Landroid/os/TestLooperManager;");
      peer.data = acquired = new TestQueue();
      return peer;
    }
  }

  // The kit models hardware samples with delayed callbacks, and FrameCallbacks schedules
  // future Choreographer vsync ticks on the looper queue. A real device queue has no pending
  // Handler message for a future sensor sample or future hardware vsync. Espresso considers
  // any message less than 15 ms away busy, so exposing a 10 ms sensor timer or 8.3 ms vsync
  // tick prevents idle forever. Keep due callbacks visible and leave next() and ordinary
  // dispatch in queue order.
  private Long peekWhen() {
    Post first = main.posts.peek();
    if (first == null) return null;
    if (first.due <= vm.framework.now() || !idleIgnored(first)) return first.due;
    Long next = null;
    for (Post p : main.posts) if (!idleIgnored(p) && (next == null || p.due < next)) next = p.due;
    return next;
  }

  private static boolean sensorTick(Post p) {
    return p.delayed && callback(p) instanceof Obj task && task.type.equals("Landroid/hardware/SensorManager$Reg;");
  }

  private static boolean frameTick(Post p) {
    return p.delayed && callback(p) instanceof Obj task && task.data instanceof FrameTask;
  }

  private static boolean idleIgnored(Post p) {
    return sensorTick(p) || frameTick(p);
  }

  long delayForSettleNanos(long nowNs) {
    synchronized (main) {
      if (!main.idlers.isEmpty() && !main.idled) return 0;
      long best = 60_000_000_000L;
      for (Post p : main.posts) {
        if (sensorTick(p)) continue;
        long d = Math.max(0, Math.min(60_000_000_000L, p.dueNs - nowNs));
        if (d < best) best = d;
      }
      return best;
    }
  }

  private final class TestQueue implements Dynamic.Target {
    public boolean matches(String method) { return switch (method.substring(0, method.indexOf('('))) {
      case "getMessageQueue", "isBlockedOnSyncBarrier", "peekWhen", "next", "execute", "recycle", "release", "hasMessages" -> true;
      default -> false;
    }; }

    public Object call(Vm vm, String method, Object[] args) {
      if (method.equals("peekWhen()Ljava/lang/Long;") && vm.framework.dirty) {
        InstrumentationApi.main(vm, () -> {
          if (!vm.framework.finished() && vm.framework.awaitsTraversal()) vm.framework.idleTurn(true);
          return null;
        });
      }
      synchronized (main) {
        if (acquired != this) throw new Vm.Thrown(new RuntimeException("TestLooperManager already released"));
        switch (method) {
          case "getMessageQueue()" + QUEUE -> { return main.queue; }
          // This queue schedules frames separately and never inserts a sync barrier.
          case "isBlockedOnSyncBarrier()Z" -> { return 0; }
          case "peekWhen()Ljava/lang/Long;" -> { return peekWhen(); }
          case "release()V" -> {
            acquired = null;
            main.notifyAll();
            vm.wakeMain();
            return null;
          }
          case "next()" + MESSAGE -> {
            while (!main.dueNanos(vm.framework.nowNanos())) {
              if (main.quit || acquired != this) return null;
              // Not delayNanos: that is 0 while an idle handler waits, and nobody runs those while a test holds the queue.
              long nextNs = main.posts.isEmpty() ? Long.MAX_VALUE : main.posts.peek().dueNs - vm.framework.nowNanos();
              if (vm.framework.skipsIdle && nextNs <= SKIP_NS) { vm.framework.skip(nextNs); continue; }
              long waitNs = Math.max(1_000_000L, main.delayNanos(vm.framework.nowNanos()));
              try { main.wait(waitNs / 1_000_000L, (int) (waitNs % 1_000_000L)); }
              catch (InterruptedException e) { Thread.currentThread().interrupt(); throw new Vm.Thrown(e); }
            }
            Post post = main.posts.remove();
            Obj out;
            if (post.task instanceof Obj obj && obj.type.equals(MESSAGE)) out = obj;
            else {
              out = message(post.owner, new Object[0]);
              Message state = (Message) out.data;
              state.callback = post.task;
              state.when = post.due;
              state.used = true;
              if (post.token != null) out.fields.put("obj", post.token);
            }
            return out;
          }
          case "recycle(" + MESSAGE + ")V" -> {
            Obj msg = (Obj) args[1];
            recycle(msg, true);
            return null;
          }
          case "hasMessages(" + HANDLER + "Ljava/lang/Object;I)Z",
               "hasMessages(" + HANDLER + "Ljava/lang/Object;" + RUNNABLE + ")Z" -> {
            return has((Obj) args[1], p -> (args[2] == null || token(p) == args[2]) &&
                (args[3] instanceof Integer ? what(p, args[3]) : callback(p) == args[3]));
          }
          case "execute(" + MESSAGE + ")V" -> { /* run outside the queue lock */ }
          default -> throw new UnsupportedOperationException(method);
        }
      }
      Obj msg = (Obj) args[1];
      if (!(msg.data instanceof Message state)) throw new Vm.Thrown(new IllegalArgumentException("expected a Message"));
      return InstrumentationApi.main(vm, () -> {
        main.idled = false;
        if (state.callback != null && !(state.target.data instanceof Handler)) vm.call(state.callback, "run", "()V");
        else vm.call(state.target, "dispatchMessage", "(" + MESSAGE + ")V", msg);
        // Espresso can drive this queue from within a synchronous call on the UI thread.
        // Traversals normally run between messages in the outer loop, which is paused here.
        if (!vm.framework.finished()) vm.framework.turn();
        return null;
      });
    }
  }

  private Post waited;
  boolean dispatch(long now, boolean firstLayout) { return dispatchNanos(now * 1_000_000L, firstLayout); }
  boolean dispatchNanos(long nowNs, boolean firstLayout) {
    Post post;
    synchronized (main) {
      if (acquired != null) return false;
      if (!main.dueNanos(nowNs)) {
        post = null;
      } else {
        // A slow cold composition can outlast a timer posted in onCreate.
        // Let the pending first layout run before starting a later timed turn.
        if (firstLayout && main.posts.element().delayed) return false;
        // What was posted to a view finds the layout done that was asked for before it: a phone holds messages back
        // until the frame of a requested layout. Once, as the window may not be on the screen.
        Post head = main.posts.element();
        if (head != waited && head.owner.data instanceof Widget w && w.awaitsLayout()) { waited = head; return false; }
        post = main.posts.remove();
      }
    }
    if (post == null) return !firstLayout && idle(main);
    deliver(main, post);
    return true;
  }

  // The first time the queue has nothing due, and again after each time it had.
  private boolean idle(Loop loop) {
    List<Object> idlers;
    synchronized (loop) {
      if (loop.idled || loop.idlers.isEmpty()) return false;
      loop.idled = true;
      idlers = List.copyOf(loop.idlers);
    }
    for (Object idler : idlers)
      if ((int) vm.call(idler, "queueIdle", "()Z") == 0) synchronized (loop) { loop.idlers.remove(idler); }
    return true;
  }

  private void run(Loop loop) {
    try {
      if (vm.hasMethod(loop.thread, "onLooperPrepared", "()V")) vm.call(loop.thread, "onLooperPrepared", "()V");
      loop(loop);
    } finally {
      synchronized (loop) {
        loop.quit = true;
        loop.posts.clear();
      }
    }
  }

  private void loop(Loop loop) {
    synchronized (others) { others.add(loop); }
    while (!vm.threads.closed) {
      Post post = null;
      synchronized (loop) {
        long nowNs = vm.framework.nowNanos();
        if (loop.dueNanos(nowNs)) post = loop.posts.remove();
        else if (loop.quit) break;
        else if (loop.idlers.isEmpty() || loop.idled) {
          long waitNs = Math.max(100_000L, loop.delayNanos(nowNs));
          waitNs = Pacing.step(waitNs);
          try { loop.wait(waitNs / 1_000_000L, (int) (waitNs % 1_000_000L)); }
          catch (InterruptedException ignored) { /* VM shutdown or thread interruption. */ }
          continue;
        }
      }
      if (post == null) idle(loop);
      else deliver(loop, post);
    }
  }

  private void deliver(Loop loop, Post post) {
    loop.idled = false;
    boolean trace = ArtTracer.enabled;
    if (trace) ArtTracer.beginSection("looper", "Looper.dispatch");
    try {
      if (post.task instanceof Obj obj && obj.type.equals(MESSAGE)) {
        try { vm.call(post.owner, "dispatchMessage", "(" + MESSAGE + ")V", obj); }
        finally { recycle(obj, true); }
      } else vm.call(post.task, "run", "()V");
    } finally {
      if (trace) ArtTracer.endSection("looper");
    }
  }

  private static final class Message {
    Obj target;
    Object callback;
    boolean used, async;
    long when;
    Message(Obj target) { this.target = target; }
  }

  private static void recycle(Obj message, boolean delivered) {
    Message state = (Message) message.data;
    synchronized (state) {
      if (state.used && !delivered) throw new Vm.Thrown(new IllegalStateException("message already in use"));
      state.used = true;
      state.target = null;
      state.callback = null;
      message.fields.clear();
    }
  }

  /** Every way to send a message ends in sendMessageAtTime, which a Handler subclass may override. */
  private Object sendAt(Obj owner, Obj message, long when) {
    return vm.hasMethod(owner, "sendMessageAtTime", "(" + MESSAGE + "J)Z")
        ? vm.call(owner, "sendMessageAtTime", "(" + MESSAGE + "J)Z", message, when) : enqueue(owner, message, when);
  }

  private int enqueue(Obj owner, Obj message, long when) {
    Message state = (Message) message.data;
    synchronized (state) {
      if (state.used) throw new Vm.Thrown(new IllegalStateException("message already in use"));
      state.used = true;
      state.target = owner;
      state.when = when;
      if (owner.data instanceof Handler h && h.async) state.async = true;
    }
    int posted = add(owner, message, null, when, when > vm.framework.now());
    if (posted == 0) recycle(message, true);
    return posted;
  }

  private static Obj message(Obj target, Object[] args) {
    Obj msg = new Obj(MESSAGE);
    msg.data = new Message(target);
    msg.fields = new HashMap<>();
    if (args.length > 0) msg.fields.put("what", args[0]);
    if (args.length >= 3) {
      msg.fields.put("arg1", args[1]);
      msg.fields.put("arg2", args[2]);
    }
    if (args.length == 2 || args.length == 4) msg.fields.put("obj", args[args.length - 1]);
    return msg;
  }

  void postMain(Runnable callback, long delay) { post(executor, task(callback), delay); }
  /** Post to the calling thread's own looper. */
  void postHere(Runnable callback, long delay) { post(current().looper, task(callback), delay); }
  void postHereAtNanos(Runnable callback, long dueNs) { postAtNanos(current().looper, task(callback), dueNs, true); }
  void postMain(Runnable callback) { post(executor, task(callback), 0); }

  private static final class FrameTask implements Dynamic.Target {
    private final Runnable callback;
    FrameTask(Runnable callback) { this.callback = callback; }
    public boolean matches(String key) { return key.equals("run()V"); }
    public Object call(Vm vm, String key, Object[] words) { callback.run(); return null; }
  }

  static Obj frameTask(Runnable callback) {
    Obj task = new Obj(RUNNABLE);
    task.data = new FrameTask(callback);
    return task;
  }

  static Obj task(Runnable callback) {
    Obj task = new Obj(RUNNABLE);
    task.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("run()V"); }
      public Object call(Vm vm, String key, Object[] words) { callback.run(); return null; }
    };
    return task;
  }

  private Loop loopOf(Obj owner) { return owner.data instanceof Handler || owner.data instanceof Loop ? target(owner) : main; }

  int post(Obj owner, Object task, long delay) {
    long now = vm.framework.now(), due = now + Math.max(0, delay);
    return add(owner, Objects.requireNonNull(task), null, due < now ? Long.MAX_VALUE : due, delay > 0);
  }

  int postAtNanos(Obj owner, Object task, long dueNs, boolean delayed) {
    long dueMs = dueNs <= 0 ? dueNs : 1 + (dueNs - 1) / 1_000_000L;
    return addNanos(owner, Objects.requireNonNull(task), null, dueNs, dueMs, delayed);
  }

  private static long msToNs(long due) {
    if (due <= 0) return due;
    return due >= Long.MAX_VALUE / 1_000_000L ? Long.MAX_VALUE : due * 1_000_000L;
  }

  // A time of 0 or less is the front of the queue. Each such post goes ahead of the ones before it.
  private int add(Obj owner, Object task, Object token, long due, boolean delayed) {
    return addNanos(owner, task, token, msToNs(due), due, delayed);
  }

  private int addNanos(Obj owner, Object task, Object token, long dueNs, long due, boolean delayed) {
    Loop loop = loopOf(owner);
    synchronized (loop) {
      if (loop.quit) return 0;
      loop.posts.add(new Post(dueNs, due, dueNs <= 0 ? --loop.front : loop.sequence++, owner, task, token, delayed));
      loop.idled = false;
      loop.notifyAll();
    }
    if (loop == main) vm.wakeMain();
    return 1;
  }

  /** A callback sent through a Handler goes by way of dispatchMessage only where a subclass can see it. */
  private Object callback(Obj self, Object task, Object token, long when, boolean delayed) {
    Objects.requireNonNull(task);
    if (vm.hasMethod(self, "dispatchMessage", "(" + MESSAGE + ")V") || vm.hasMethod(self, "sendMessageAtTime", "(" + MESSAGE + "J)Z")) {
      Obj msg = message(self, new Object[0]);
      ((Message) msg.data).callback = task;
      if (token != null) msg.fields.put("obj", token);
      return sendAt(self, msg, when);
    }
    return add(self, task, token, when, delayed);
  }

  private long after(Object delay) {
    long now = vm.framework.now(), due = now + Math.max(0, (long) delay);
    return due < now ? Long.MAX_VALUE : due;
  }

  void remove(Obj owner, Object task) { remove(owner, p -> callback(p) == task); }

  private static Object callback(Post p) {
    return p.task instanceof Obj msg && msg.type.equals(MESSAGE) ? ((Message) msg.data).callback : p.task;
  }

  private static Object token(Post p) {
    return p.task instanceof Obj msg && msg.type.equals(MESSAGE) ? msg.fields.get("obj") : p.token;
  }

  private static boolean what(Post p, Object what) {
    return p.task instanceof Obj msg && msg.type.equals(MESSAGE) && ((Message) msg.data).callback == null
        && what.equals(msg.fields.getOrDefault("what", 0));
  }

  private void remove(Obj owner, Predicate<Post> which) {
    Loop loop = loopOf(owner);
    synchronized (loop) {
      loop.posts.removeIf(p -> {
        if (p.owner != owner || !which.test(p)) return false;
        if (p.task instanceof Obj msg && msg.type.equals(MESSAGE)) recycle(msg, true);
        return true;
      });
    }
  }

  private int has(Obj owner, Predicate<Post> which) {
    Loop loop = loopOf(owner);
    synchronized (loop) { return loop.posts.stream().anyMatch(p -> p.owner == owner && which.test(p)) ? 1 : 0; }
  }

  private Object message(Obj self, String method, Object[] args) {
    if (method.startsWith("obtain(" + HANDLER)) {
      Obj msg;
      if (method.startsWith(RUNNABLE, 7 + HANDLER.length())) {
        msg = message((Obj) args[0], new Object[0]);
        ((Message) msg.data).callback = args[1];
      } else msg = message((Obj) args[0], java.util.Arrays.copyOfRange(args, 1, args.length));
      return msg;
    }
    if (method.equals("obtain()" + MESSAGE)) return message(null, args);
    if (method.equals("obtain(" + MESSAGE + ")" + MESSAGE)) {
      Obj src = (Obj) Objects.requireNonNull(args[0]);
      Obj copy = message(((Message) src.data).target, new Object[0]);
      copy.fields.putAll(src.fields);
      ((Message) copy.data).callback = ((Message) src.data).callback;
      return copy;
    }
    if (method.equals("<init>()V")) {
      self.data = new Message(null);
      self.fields = new HashMap<>();
      return null;
    }
    if (self == null) throw new UnsupportedOperationException(MESSAGE + "." + method);
    Message state = (Message) self.data;
    switch (method) {
      case "getCallback()" + RUNNABLE -> { return state.callback; }
      case "getTarget()" + HANDLER -> { return state.target; }
      case "setTarget(" + HANDLER + ")V" -> state.target = (Obj) args[0];
      case "recycle()V" -> recycle(self, false);
      case "sendToTarget()V" -> sendAt(Objects.requireNonNull(state.target), self, vm.framework.now());
      case "getWhen()J" -> { return state.when; }
      case "isAsynchronous()Z" -> { return state.async ? 1 : 0; }
      // Only a sync barrier tells asynchronous messages apart, and no public call can post one.
      case "setAsynchronous(Z)V" -> state.async = (int) args[0] != 0;
      case "copyFrom(" + MESSAGE + ")V" -> { self.fields.clear(); self.fields.putAll(((Obj) args[0]).fields); }
      case "setData(" + BUNDLE + ")V" -> self.fields.put("data", args[0]);
      case "peekData()" + BUNDLE -> { return self.fields.get("data"); }
      case "getData()" + BUNDLE -> { return self.fields.computeIfAbsent("data", key -> vm.construct(BUNDLE)); }
      case "describeContents()I" -> { return 0; }
      case "toString()Ljava/lang/String;" -> { return "{ when=" + state.when + " what=" + self.fields.getOrDefault("what", 0) + " }"; }
      default -> throw new UnsupportedOperationException(MESSAGE + "." + method);
    }
    return null;
  }

  private Object handler(Obj self, String method, Object[] args) {
    switch (method) {
      case "obtainMessage()" + MESSAGE, "obtainMessage(I)" + MESSAGE,
           "obtainMessage(ILjava/lang/Object;)" + MESSAGE, "obtainMessage(III)" + MESSAGE,
           "obtainMessage(IIILjava/lang/Object;)" + MESSAGE -> { return message(self, args); }
      case "sendMessage(" + MESSAGE + ")Z" -> { return sendAt(self, (Obj) Objects.requireNonNull(args[0]), vm.framework.now()); }
      case "sendMessageDelayed(" + MESSAGE + "J)Z" -> { return sendAt(self, (Obj) Objects.requireNonNull(args[0]), after(args[1])); }
      case "sendMessageAtTime(" + MESSAGE + "J)Z" -> { return enqueue(self, (Obj) Objects.requireNonNull(args[0]), Math.max(1, (long) args[1])); }
      case "sendMessageAtFrontOfQueue(" + MESSAGE + ")Z" -> { return enqueue(self, (Obj) Objects.requireNonNull(args[0]), 0); }
      case "sendEmptyMessage(I)Z" -> { return sendAt(self, message(self, args), vm.framework.now()); }
      case "sendEmptyMessageDelayed(IJ)Z" -> { return sendAt(self, message(self, new Object[]{args[0]}), after(args[1])); }
      case "sendEmptyMessageAtTime(IJ)Z" -> { return sendAt(self, message(self, new Object[]{args[0]}), Math.max(1, (long) args[1])); }
      case "post(" + RUNNABLE + ")Z" -> { return callback(self, args[0], null, vm.framework.now(), false); }
      case "postDelayed(" + RUNNABLE + "J)Z" -> { return callback(self, args[0], null, after(args[1]), (long) args[1] > 0); }
      case "postDelayed(" + RUNNABLE + "Ljava/lang/Object;J)Z" -> { return callback(self, args[0], args[1], after(args[2]), (long) args[2] > 0); }
      case "postAtTime(" + RUNNABLE + "J)Z" -> { return callback(self, args[0], null, Math.max(1, (long) args[1]), true); }
      case "postAtTime(" + RUNNABLE + "Ljava/lang/Object;J)Z" -> { return callback(self, args[0], args[1], Math.max(1, (long) args[2]), true); }
      case "postAtFrontOfQueue(" + RUNNABLE + ")Z" -> { return callback(self, args[0], null, 0, false); }
      case "removeCallbacks(" + RUNNABLE + ")V" -> remove(self, p -> callback(p) == args[0]);
      case "removeCallbacks(" + RUNNABLE + "Ljava/lang/Object;)V" ->
          remove(self, p -> callback(p) == args[0] && (args[1] == null || token(p) == args[1]));
      case "removeCallbacksAndMessages(Ljava/lang/Object;)V" -> remove(self, p -> args[0] == null || token(p) == args[0]);
      case "removeMessages(I)V" -> remove(self, p -> what(p, args[0]));
      case "removeMessages(ILjava/lang/Object;)V" -> remove(self, p -> what(p, args[0]) && (args[1] == null || token(p) == args[1]));
      case "hasMessages(I)Z" -> { return has(self, p -> what(p, args[0])); }
      case "hasMessages(ILjava/lang/Object;)Z" -> { return has(self, p -> what(p, args[0]) && (args[1] == null || token(p) == args[1])); }
      case "hasCallbacks(" + RUNNABLE + ")Z" -> { return has(self, p -> callback(p) == args[0]); }
      case "dispatchMessage(" + MESSAGE + ")V" -> {
        Object task = ((Message) ((Obj) args[0]).data).callback;
        if (task != null) return vm.call(task, "run", "()V");
        if (self.data instanceof Handler h && h.callback != null &&
            (int) vm.call(h.callback, "handleMessage", "(" + MESSAGE + ")Z", args) != 0) return null;
        return vm.call(self, "handleMessage", "(" + MESSAGE + ")V", args);
      }
      case "handleMessage(" + MESSAGE + ")V" -> {}
      case "getMessageName(" + MESSAGE + ")Ljava/lang/String;" -> {
        Object task = ((Message) ((Obj) args[0]).data).callback;
        return task != null ? vm.type(task).replace('/', '.') : "0x" + Integer.toHexString((int) ((Obj) args[0]).fields.getOrDefault("what", 0));
      }
      case "createAsync(" + LOOPER + ")" + HANDLER, "createAsync(" + LOOPER + CALLBACK + ")" + HANDLER -> {
        Obj handler = new Obj(HANDLER);
        handler.data = new Handler((Loop) ((Obj) Objects.requireNonNull(args[0])).data, args.length > 1 ? Objects.requireNonNull(args[1]) : null, true);
        return handler;
      }
      case "<init>()V", "<init>(" + CALLBACK + ")V" -> {
        Loop current = current();
        if (current == null) throw new Vm.Thrown(new RuntimeException("Can't create handler inside thread that has not called Looper.prepare()"));
        self.data = args.length == 0 ? current : new Handler(current, args[0], false);
      }
      case "<init>(" + LOOPER + ")V" -> self.data = ((Obj) args[0]).data;
      case "<init>(" + LOOPER + CALLBACK + ")V", "<init>(" + LOOPER + CALLBACK + "Z)V" ->
          self.data = new Handler((Loop) ((Obj) args[0]).data, args[1], args.length > 2 && (int) args[2] != 0);
      case "getLooper()" + LOOPER -> { return target(self).looper; }
      case "toString()Ljava/lang/String;" -> { return "Handler (" + self.type.substring(1, self.type.length() - 1).replace('/', '.') + ")"; }
      default -> throw new UnsupportedOperationException(HANDLER + "." + method);
    }
    return null;
  }

  private Object queue(Obj self, String method, Object[] args) {
    Loop loop = (Loop) self.data;
    synchronized (loop) {
      switch (method) {
        case "addIdleHandler(Landroid/os/MessageQueue$IdleHandler;)V" -> {
          loop.idlers.add(Objects.requireNonNull(args[0]));
          loop.idled = false;
          loop.notifyAll();
        }
        case "removeIdleHandler(Landroid/os/MessageQueue$IdleHandler;)V" -> loop.idlers.remove(args[0]);
        case "isIdle()Z" -> { return loop.dueNanos(vm.framework.nowNanos()) ? 0 : 1; }
        default -> throw new UnsupportedOperationException(QUEUE + "." + method);
      }
    }
    if (loop == main) vm.wakeMain();
    return null;
  }

  Object invoke(String owner, Obj self, String method, Object[] args) {
    if (owner.equals(MESSAGE)) return message(self, method, args);
    if (owner.equals(HANDLER)) return handler(self, method, args);
    if (owner.equals(QUEUE)) return queue(self, method, args);
    switch (method) {
      case "getMainLooper()" + LOOPER: return main.looper;
      case "myLooper()" + LOOPER: return looper();
      case "myQueue()" + QUEUE: {
        Loop loop = current();
        if (loop == null) throw new Vm.Thrown(new NullPointerException("this thread has no looper"));
        return loop.queue;
      }
      case "prepare()V":
        if (current() != null) throw new Vm.Thrown(new RuntimeException("Only one Looper may be created per thread"));
        new Loop(vm.threads.current()).started = true;
        return null;
      case "loop()V": {
        Loop loop = current();
        if (loop == null) throw new Vm.Thrown(new RuntimeException("No Looper; Looper.prepare() wasn't called on this thread."));
        if (loop == main) throw new UnsupportedOperationException("nested loop on the main looper");
        loop(loop);
        return null;
      }
      default:
    }
    if ((method.equals("<init>(Ljava/lang/String;)V") || method.equals("<init>(Ljava/lang/String;I)V")) && owner.equals(THREAD)) {
      vm.threads.init(self, (String) Objects.requireNonNull(args[0]), null);
      if (args.length == 2) ((GuestThreads.State) self.data).nice = Math.max(-20, Math.min(19, (int) args[1]));
      new Loop(self);
      return null;
    }
    if (self == null) throw new UnsupportedOperationException(owner + "." + method);
    Loop loop = (Loop) (self.data instanceof GuestThreads.State state ? state.looper : self.data);
    switch (method) {
      case "isCurrentThread()Z": return current() == loop ? 1 : 0;
      case "getThread()Ljava/lang/Thread;": return loop.thread;
      case "getQueue()" + QUEUE: return loop.queue;
      // The printer would log each dispatch. Apps use it to time the main thread, which this engine does not slice alike.
      case "setMessageLogging(Landroid/util/Printer;)V":
        if (args[0] == null) return null;
        break;
      case "getLooper()" + LOOPER: return loop.started && !loop.quit ? loop.looper : null;
      case "getThreadId()I": return loop.started ? vm.threads.tidOf(self) : -1;
      case "start()V":
        synchronized (loop) {
          vm.threads.invokeThread(self, method, args);
          loop.started = true;
        }
        return null;
      case "run()V": run(loop); return null;
      case "onLooperPrepared()V": return null;
      case "quit()Z", "quitSafely()Z", "quit()V", "quitSafely()V":
        if (loop == main) throw new Vm.Thrown(new IllegalStateException("Main thread not allowed to quit."));
        synchronized (loop) {
          if (!loop.started || loop.quit) return 0;
          loop.quit = true;
          long now = vm.framework.now();
          loop.posts.removeIf(p -> !method.startsWith("quitSafely") || p.due > now);
          loop.notifyAll();
          return 1;
        }
      default:
        if (owner.equals(THREAD)) return vm.threads.invokeThread(self, method, args);
    }
    throw new UnsupportedOperationException(owner + "." + method);
  }
}
