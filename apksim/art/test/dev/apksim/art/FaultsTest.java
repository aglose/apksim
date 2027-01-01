package dev.apksim.art;

import dev.apksim.dex.DexFile;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Modifier;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;

/** Initializers that wait for threads, allocations that fail, absent parents, ended threads and failed calls by reflection, against a JVM's answers. */
public final class FaultsTest {
  private static final String OWNER = "Lfaults/Faults;", TEXT = "Ljava/lang/String;",
      LOAD = "(Ljava/lang/String;)Ljava/lang/Class;";

  /** A platform method's own exception is as much the guest's as an app method's. What the engine cannot answer is not. */
  private static void platformCalls(Vm vm) {
    String intent = "Landroid/content/Intent;", array = "[Ljava/lang/Object;";
    Object copy = vm.call(vm.classObject(intent), "getConstructor", "([Ljava/lang/Class;)Ljava/lang/reflect/Constructor;",
        (Object) new Object[]{vm.classObject(intent)});
    try {
      vm.call(copy, "newInstance", "(" + array + ")Ljava/lang/Object;", (Object) new Object[]{null});
      throw new AssertionError("copied no Intent");
    } catch (Vm.Thrown t) {
      if (!(t.value instanceof InvocationTargetException e && e.getCause() instanceof NullPointerException)) throw t;
    }
    Object gap = new GuestMember(Modifier.PUBLIC | Modifier.STATIC, intent, "notAnswered", "V").peer(vm);
    try {
      vm.call(gap, "invoke", "(Ljava/lang/Object;" + array + ")Ljava/lang/Object;", null, null);
      throw new AssertionError("answered a method that is not there");
    } catch (UnsupportedOperationException engine) {
      if (!engine.getMessage().equals(intent + ".notAnswered()V")) throw engine;
    }
  }

  /** A JDK forEach must pass back the app's exception, even if the platform created it. */
  private static void platformCallbacks() {
    Vm vm = new Vm(List.of(), "fixture");
    try (var threads = vm.threads) {
      String consumer = "Ljava/util/function/Consumer;", each = "(" + consumer + ")V";
      Object uri = vm.callStatic("Landroid/net/Uri;", "parse", "(" + TEXT + ")Landroid/net/Uri;", "mailto:a@b");
      Object list = new java.util.ArrayList<>(List.of("key"));
      Vm.Obj query = Guest.callback(consumer, (name, args) -> vm.call(uri, "getQueryParameter", "(" + TEXT + ")" + TEXT, args[0]));
      try {
        vm.call(list, "forEach", each, query);
        throw new AssertionError("queried an opaque URI");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof UnsupportedOperationException e && e.getMessage().contains("hierarchical"))) throw t;
      }
      // JDK code must still see the original object, e.g. an assertion from the instrumentation API.
      AssertionError check = new AssertionError("guest");
      Vm.Obj assertion = Guest.callback(consumer, (name, args) -> { throw new Vm.Thrown(check); });
      try {
        vm.call(list, "forEach", each, assertion);
        throw new AssertionError("missed the assertion");
      } catch (Vm.Thrown t) {
        if (t.value != check) throw t;
      }
      threads.checkFailure();
      Vm.Obj gap = Guest.callback(consumer, (name, args) -> vm.call(uri, "notAnswered", "()V"));
      try {
        vm.call(list, "forEach", each, gap);
        throw new AssertionError("answered a missing method");
      } catch (UnsupportedOperationException e) {
        if (!e.getMessage().endsWith(".notAnswered()V")) throw e;
        try {
          threads.checkFailure();
          throw new AssertionError("lost the engine failure in a callback");
        } catch (UnsupportedOperationException fatal) {
          if (fatal != e) throw fatal;
        }
      }
    }
  }

  /** What a call throws inside Java code that the app called: the app's own can be caught, whatever its type and whoever made it. */
  private static void callbacks(DexFile dex) throws Exception {
    String[] through = {"", "", "ExecutionException of ", "CompletionException of ", null};
    List<String> wrong = new ArrayList<>();
    for (int kind = 0; kind < 4; kind++)
      for (boolean app : new boolean[]{true, false})
        for (int how = 0; how < through.length; how++) {
          Throwable end = switch (kind) {
            case 0 -> new UnsupportedOperationException();
            case 1 -> new IllegalStateException();
            case 2 -> new AssertionError();
            default -> new InternalError();
          };
          Vm vm = new Vm(List.of(dex), "fixture");
          Vm.Obj call = new Vm.Obj("Ljava/lang/Runnable;");
          call.data = new Dynamic.Target() {
            @Override public boolean matches(String key) { return key.equals("run()V"); }
            @Override public Object call(Vm vm, String key, Object[] words) {
              if (app) throw new Vm.Thrown(end);
              if (end instanceof Error e) throw e;
              throw (RuntimeException) end;
            }
          };
          String got;
          Throwable last = null;
          try (var workers = vm.threads) {
            got = (String) vm.callStatic(OWNER, "inside", "(ILjava/lang/Runnable;)" + TEXT, how, call);
            workers.checkFailure();
          } catch (Throwable t) { got = null; last = t; }
          // Any failure of the engine ends the run, also where a future keeps or wraps it.
          boolean ends = !app;
          String caught = through[how] == null ? "kept" : through[how] + end.getClass().getSimpleName();
          if (ends ? last != end : !caught.equals(got)) wrong.add((app ? "the app's " : "the engine's ") + end + " by way " + how + ": " + (got == null ? last : got));
        }
    if (!wrong.isEmpty()) throw new AssertionError(String.join("\n", wrong));
  }

  /**
   * An app's exception that platform Java code passes on must still be catchable around the platform call
   * (on dispatch, cached PlatformCall, and direct HostCalls paths), while an engine failure must end the run.
   */
  private static void platformPassed() throws Throwable {
    String cursorType = "Landroid/database/MatrixCursor;", resolverType = "Landroid/content/ContentResolver;",
        setUrisDesc = "(" + resolverType + "Ljava/util/List;)V",
        onChangeDesc = "(ZLjava/util/Collection;I)V",
        viewType = "Landroid/view/View;", setExclDesc = "(Ljava/util/List;)V";
    Vm vm = new Vm(List.of(), "fixture");
    try (var threads = vm.threads) {
      Object cursor = vm.construct(cursorType, "([" + TEXT + ")V", (Object) new String[]{"a"});
      Object resolver = vm.framework.context.instance(GuestContent.RESOLVER);
      Object uri = vm.callStatic("Landroid/net/Uri;", "parse", "(" + TEXT + ")Landroid/net/Uri;", "mailto:a@b");

      // 1. Exact #1834 case: AbstractCursor.setNotificationUris with a list whose iterator/get throws app exceptions.
      Object[] appExceptions = {
          new UnsupportedOperationException("This isn't a hierarchical URI."),
          new AssertionError("guest"),
          new IllegalStateException("guest"),
          new InternalError("guest"),
          vm.construct("Landroid/database/SQLException;", "(" + TEXT + ")V", "guest sql")
      };
      for (Object want : appExceptions) {
        Vm.Obj throwingList = Guest.callback("Ljava/util/List;", (name, args) -> {
          if (name.equals("iterator")) throw new Vm.Thrown(want);
          throw new AssertionError("unexpected " + name);
        });
        try {
          vm.call(cursor, "setNotificationUris", setUrisDesc, resolver, throwingList);
          throw new AssertionError("setNotificationUris did not throw " + want);
        } catch (Vm.Thrown t) {
          if (t.value != want) throw new AssertionError("expected " + want + ", got " + t.value, t);
        }
      }

      // Guest-constructed JDK Throwable (HostPeer) preserves exact guest Obj, and plain-data Obj Throwable (as a final JDK Throwable) is also noted.
      Object constructedEx = vm.construct("Ljava/lang/invoke/WrongMethodTypeException;", "(" + TEXT + ")V", "constructed");
      Vm.Obj constructedList = Guest.callback("Ljava/util/List;", (name, args) -> { throw new Vm.Thrown(constructedEx); });
      try {
        vm.call(cursor, "setNotificationUris", setUrisDesc, resolver, constructedList);
        throw new AssertionError("setNotificationUris did not throw WrongMethodTypeException");
      } catch (Vm.Thrown t) {
        if (t.value != constructedEx) throw new AssertionError("expected " + constructedEx + ", got " + t.value, t);
      }
      Vm.Obj plainWrapped = new Vm.Obj("Ljava/lang/UnsupportedOperationException;");
      UnsupportedOperationException plainInner = new UnsupportedOperationException("plain wrapped");
      plainWrapped.data = plainInner;
      Vm.Obj plainList = Guest.callback("Ljava/util/List;", (name, args) -> { throw new Vm.Thrown(plainWrapped); });
      try {
        vm.call(cursor, "setNotificationUris", setUrisDesc, resolver, plainList);
        throw new AssertionError("setNotificationUris did not throw plain wrapped UOE");
      } catch (Vm.Thrown t) {
        if (t.value != plainInner) throw new AssertionError("expected " + plainInner + ", got " + t.value, t);
      }

      // Platform-raised app exception (Uri.getQueryParameter UOE) inside the app's list callback.
      Vm.Obj queryList = Guest.callback("Ljava/util/List;", (name, args) -> vm.call(uri, "getQueryParameter", "(" + TEXT + ")" + TEXT, "k"));
      try {
        vm.call(cursor, "setNotificationUris", setUrisDesc, resolver, queryList);
        throw new AssertionError("setNotificationUris did not throw hierarchical UOE");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof UnsupportedOperationException e && e.getMessage().contains("hierarchical"))) throw t;
      }

      // App UOE whose message mimics the platform method's gap signature must NOT be swallowed by ArtGaps.
      vm.framework.gaps.on = true;
      try {
        UnsupportedOperationException spoof = new UnsupportedOperationException(cursorType + ".setNotificationUris" + setUrisDesc);
        Vm.Obj spoofList = Guest.callback("Ljava/util/List;", (name, args) -> { throw new Vm.Thrown(spoof); });
        try {
          vm.call(cursor, "setNotificationUris", setUrisDesc, resolver, spoofList);
          throw new AssertionError("ArtGaps swallowed app UOE");
        } catch (Vm.Thrown t) {
          if (t.value != spoof) throw new AssertionError("expected spoof UOE, got " + t.value, t);
        }
      } finally {
        vm.framework.gaps.on = false;
      }

      // Reflection (Method.invoke) wraps the app exception from setNotificationUris in InvocationTargetException.
      UnsupportedOperationException reflected = new UnsupportedOperationException("from list");
      Vm.Obj reflectedList = Guest.callback("Ljava/util/List;", (name, args) -> { throw new Vm.Thrown(reflected); });
      Object method = new GuestMember(Modifier.PUBLIC, cursorType, "setNotificationUris", "V", resolverType, "Ljava/util/List;").peer(vm);
      try {
        vm.call(method, "invoke", "(Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;",
            cursor, new Object[]{resolver, reflectedList});
        throw new AssertionError("reflected setNotificationUris did not throw");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof InvocationTargetException ite && ite.getCause() == reflected)) throw t;
      }

      // JDK iterator exception (AbstractList$Itr.next() turning guest IndexOutOfBoundsException into NoSuchElementException).
      Vm.Obj oobList = new Vm.Obj("Ljava/util/AbstractList;");
      oobList.data = new Dynamic.Target() {
        @Override public boolean matches(String key) { return key.equals("size()I") || key.equals("get(I)Ljava/lang/Object;"); }
        @Override public Object call(Vm v, String key, Object[] words) {
          if (key.equals("size()I")) return 1;
          throw new Vm.Thrown(new IndexOutOfBoundsException("oob"));
        }
      };
      try {
        vm.call(cursor, "setNotificationUris", setUrisDesc, resolver, oobList);
        throw new AssertionError("setNotificationUris did not throw NoSuchElementException");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof java.util.NoSuchElementException)) throw t;
      }

      // 2. Cached PlatformCall.run path (2nd+ call through MethodLink.platform).
      MethodLink cursorLink = new MethodLink(vm, DexFile.methodRef(cursorType, "setNotificationUris",
          new String[]{resolverType, "Ljava/util/List;"}, "V"), MethodLink.VIRTUAL, null);
      UnsupportedOperationException cachedUoe = new UnsupportedOperationException("cached");
      Vm.Obj cachedList = Guest.callback("Ljava/util/List;", (name, args) -> { throw new Vm.Thrown(cachedUoe); });
      for (int i = 0; i < 3; i++) {
        try {
          cursorLink.platform(new long[3], new Object[]{cursor, resolver, cachedList});
          throw new AssertionError("PlatformCall did not throw on call " + i);
        } catch (Vm.Thrown t) {
          if (t.value != cachedUoe) throw new AssertionError("PlatformCall call " + i + " got " + t.value, t);
        }
      }

      // 3. Sibling: ContentObserver.onChange(boolean, Collection<Uri>, int) (GuestContent).
      Object observer = vm.construct("Landroid/database/ContentObserver;", "(Landroid/os/Handler;)V", (Object) null);
      UnsupportedOperationException obsUoe = new UnsupportedOperationException("observer list");
      Vm.Obj obsList = Guest.callback("Ljava/util/List;", (name, args) -> { throw new Vm.Thrown(obsUoe); });
      try {
        vm.call(observer, "onChange", onChangeDesc, 0, obsList, 0);
        throw new AssertionError("ContentObserver.onChange did not throw");
      } catch (Vm.Thrown t) {
        if (t.value != obsUoe) throw t;
      }
      try {
        vm.call(observer, "onChange", onChangeDesc, 0, oobList, 0);
        throw new AssertionError("ContentObserver.onChange did not throw NoSuchElementException");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof java.util.NoSuchElementException)) throw t;
      }

      // 4. Sibling: Bridge.elements (Camera / GuestExecutors) and FileObserver(List, int) (FileWatch).
      try {
        vm.bridge.elements(oobList, Object.class);
        throw new AssertionError("Bridge.elements did not throw NoSuchElementException");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof java.util.NoSuchElementException)) throw t;
      }
      try {
        vm.construct("Landroid/os/FileObserver;", "(Ljava/util/List;I)V", oobList, FileWatch.ALL);
        throw new AssertionError("FileObserver(List, int) did not throw NoSuchElementException");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof java.util.NoSuchElementException)) throw t;
      }

      // 5. Sibling: Hosts method via both Hosts.invoke and direct HostCalls.framework bytecode (View.setSystemGestureExclusionRects).
      Object context = vm.allocate("Landroid/content/Context;");
      Vm.Obj view = (Vm.Obj) vm.construct(viewType, "(Landroid/content/Context;)V", context);
      UnsupportedOperationException hostUoe = new UnsupportedOperationException("exclusion rects");
      Vm.Obj rawRects = Guest.callback("Ljava/util/List;", (name, args) -> { throw new Vm.Thrown(hostUoe); });
      List<?> wrappedRects = java.util.Collections.unmodifiableList((List<?>) vm.bridge.toHost(rawRects, List.class));
      List<?> wrappedOob = java.util.Collections.unmodifiableList((List<?>) vm.bridge.toHost(oobList, List.class));
      try {
        vm.call(view, "setSystemGestureExclusionRects", setExclDesc, wrappedRects);
        throw new AssertionError("Hosts.invoke did not throw");
      } catch (Vm.Thrown t) {
        if (t.value != hostUoe) throw t;
      }
      for (Object badRects : new Object[]{oobList, wrappedOob}) {
        try {
          vm.call(view, "setSystemGestureExclusionRects", setExclDesc, badRects);
          throw new AssertionError("setSystemGestureExclusionRects did not throw NoSuchElementException");
        } catch (Vm.Thrown t) {
          if (!(t.value instanceof java.util.NoSuchElementException)) throw t;
        }
      }
      MethodLink viewLink = new MethodLink(vm, DexFile.methodRef(viewType, "setSystemGestureExclusionRects",
          new String[]{"Ljava/util/List;"}, "V"), MethodLink.VIRTUAL, null);
      CallCode direct = HostCalls.framework(viewLink, view, CallShapes.adapter(CallShapes.of(viewLink.key, true), viewLink, vm));
      if (direct == null) throw new AssertionError("expected HostCalls.framework direct code for setSystemGestureExclusionRects");
      var callDirect = java.lang.invoke.MethodHandles.lookup().findVirtual(direct.getClass().getSuperclass(), "call",
          java.lang.invoke.MethodType.methodType(void.class, Object.class, Object.class));
      try {
        callDirect.invoke(direct, view, wrappedRects);
        throw new AssertionError("HostCalls.direct did not throw");
      } catch (Vm.Thrown t) {
        if (t.value != hostUoe) throw t;
      }
      try {
        callDirect.invoke(direct, view, wrappedOob);
        throw new AssertionError("HostCalls.direct did not throw NoSuchElementException");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof java.util.NoSuchElementException)) throw t;
      }

      // 6. Sibling: Bridge.parent inherited JDK method (unmodifiable AbstractList.add) inside a Hosts call (View.addFocusables),
      // via both Hosts.invoke and direct HostCalls.framework bytecode (exercising HostCalls.passed on unwrapped throws).
      Vm.Obj readOnlyList = new Vm.Obj("Ljava/util/AbstractList;");
      readOnlyList.data = new Dynamic.Target() {
        @Override public boolean matches(String key) { return key.equals("size()I") || key.equals("get(I)Ljava/lang/Object;"); }
        @Override public Object call(Vm v, String key, Object[] words) { return 0; }
      };
      vm.call(view, "setFocusable", "(Z)V", 1);
      List<?> readOnlyHost = (List<?>) vm.bridge.toHost(readOnlyList, List.class);
      try {
        vm.call(view, "addFocusables", "(Ljava/util/ArrayList;II)V", readOnlyHost, 0, 0);
        throw new AssertionError("addFocusables on unmodifiable AbstractList did not throw");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof UnsupportedOperationException)) throw t;
      }
      MethodLink focusLink = new MethodLink(vm, DexFile.methodRef(viewType, "addFocusables",
          new String[]{"Ljava/util/ArrayList;", "I", "I"}, "V"), MethodLink.VIRTUAL, null);
      CallCode directFocus = HostCalls.framework(focusLink, view, CallShapes.adapter(CallShapes.of(focusLink.key, true), focusLink, vm));
      if (directFocus == null) throw new AssertionError("expected HostCalls.framework direct code for addFocusables");
      var callFocus = java.lang.invoke.MethodHandles.lookup().findVirtual(directFocus.getClass().getSuperclass(), "call",
          java.lang.invoke.MethodType.methodType(void.class, Object.class, Object.class, int.class, int.class));
      try {
        callFocus.invoke(directFocus, view, readOnlyHost, 0, 0);
        throw new AssertionError("HostCalls.direct addFocusables did not throw");
      } catch (Vm.Thrown t) {
        if (!(t.value instanceof UnsupportedOperationException)) throw t;
      }

      threads.checkFailure();
    }

    // 7. Engine failures inside platform callbacks must NOT become Vm.Thrown and must end the run.
    for (boolean gap : new boolean[]{true, false}) {
      Vm vm2 = new Vm(List.of(), "fixture");
      try (var threads = vm2.threads) {
        Object cursor = vm2.construct(cursorType, "([" + TEXT + ")V", (Object) new String[]{"a"});
        Object resolver = vm2.framework.context.instance(GuestContent.RESOLVER);
        Object uri = vm2.callStatic("Landroid/net/Uri;", "parse", "(" + TEXT + ")Landroid/net/Uri;", "mailto:a@b");
        IllegalStateException bug = new IllegalStateException("engine bug");
        Vm.Obj failingList = Guest.callback("Ljava/util/List;", (name, args) -> {
          if (gap) return vm2.call(uri, "notAnswered", "()V");
          throw bug;
        });
        try {
          vm2.call(cursor, "setNotificationUris", setUrisDesc, resolver, failingList);
          throw new AssertionError("engine failure in platform callback did not throw");
        } catch (Vm.Thrown wrong) {
          throw new AssertionError("engine failure was wrapped as Vm.Thrown: " + wrong.value, wrong);
        } catch (RuntimeException e) {
          if (gap ? !(e instanceof UnsupportedOperationException && e.getMessage().endsWith(".notAnswered()V")) : e != bug) throw e;
          try {
            threads.checkFailure();
            throw new AssertionError("lost engine failure in platform callback");
          } catch (Throwable fatal) {
            if (fatal != e) throw fatal;
          }
        }
      }
    }
    // Engine failure inside a direct HostCalls.framework call must also escape raw and record failure.
    Vm vm3 = new Vm(List.of(), "fixture");
    try (var threads = vm3.threads) {
      Vm.Obj view = (Vm.Obj) vm3.construct(viewType, "(Landroid/content/Context;)V", vm3.allocate("Landroid/content/Context;"));
      IllegalStateException bug = new IllegalStateException("direct engine bug");
      Vm.Obj failingRects = Guest.callback("Ljava/util/List;", (name, args) -> { throw bug; });
      List<?> wrapped = java.util.Collections.unmodifiableList((List<?>) vm3.bridge.toHost(failingRects, List.class));
      MethodLink link = new MethodLink(vm3, DexFile.methodRef(viewType, "setSystemGestureExclusionRects",
          new String[]{"Ljava/util/List;"}, "V"), MethodLink.VIRTUAL, null);
      CallCode direct = HostCalls.framework(link, view, CallShapes.adapter(CallShapes.of(link.key, true), link, vm3));
      var callDirect = java.lang.invoke.MethodHandles.lookup().findVirtual(direct.getClass().getSuperclass(), "call",
          java.lang.invoke.MethodType.methodType(void.class, Object.class, Object.class));
      try {
        callDirect.invoke(direct, view, wrapped);
        throw new AssertionError("engine failure in HostCalls.direct did not throw");
      } catch (Vm.Thrown wrong) {
        throw new AssertionError("HostCalls.direct wrapped engine failure as Vm.Thrown: " + wrong.value, wrong);
      } catch (IllegalStateException e) {
        if (e != bug) throw e;
        try {
          threads.checkFailure();
          throw new AssertionError("lost engine failure in HostCalls.direct");
        } catch (Throwable fatal) {
          if (fatal != bug) throw fatal;
        }
      }
    }
  }

  /** What a run that ends leaves for a report: an app's exception as the app sees it, the engine's with the engine's frames. */
  private static void records() throws Exception {
    for (boolean app : new boolean[]{true, false}) {
      Path state = Files.createTempDirectory("apksim-faults-"), record = state.resolve("cache/crashes/art.txt");
      Process child = new ProcessBuilder(Path.of(System.getProperty("java.home"), "bin", "java").toString(),
          "@art/jvm.options", "-Djava.awt.headless=true", "-Dapksim.state=" + state, "-cp", System.getProperty("java.class.path"),
          FaultsTest.class.getName(), app ? "app" : "engine").redirectErrorStream(true).start();
      String log = new String(child.getInputStream().readAllBytes());
      int exit = child.waitFor();
      String text = System.getProperty("os.name").startsWith("Windows") ? log : Files.readString(record);
      try (var paths = Files.walk(state)) { for (Path path : paths.sorted(Comparator.reverseOrder()).toList()) Files.delete(path); }
      if (exit != (app ? 10 : 1) || text.contains("at faults.Faults$Called.length") != app
          || text.contains("at dev.apksim.art.Vm.construct") == app || text != log && !text.contains("\nlikely: " + (app ? "app\n" : "apksim\n")))
        throw new AssertionError("exit " + exit + "\n" + text + "\n" + log);
    }
  }

  private static void end(Vm vm, boolean app) {
    try {
      if (app) vm.call(vm.construct("Lfaults/Faults$Called;", "(" + TEXT + ")V", (Object) null), "length", "(I)I", 1);
      else vm.construct("Landroid/content/Intent;", "(Landroid/content/Intent;)V", (Object) null);
    } catch (Throwable t) { Main.die(vm, t); }
  }

  public static void main(String[] args) throws Throwable {
    Path folder = Path.of("testapks/vm-fixture");
    List<String> lines = Files.readAllLines(folder.resolve("faults.txt"));
    DexFile dex = new DexFile(ByteBuffer.wrap(Files.readAllBytes(folder.resolve("faults.dex"))));
    Vm vm = new Vm(List.of(dex), "fixture");
    if (args.length != 0) end(vm, args[0].equals("app"));
    platformCallbacks();
    platformPassed();
    records();
    callbacks(dex);
    int wrong = 0;
    try (var workers = vm.threads) {
      for (int i = 0; i < lines.size(); i++) {
        String got;
        try { got = (String) vm.callStatic(OWNER, "run", "(I)" + TEXT, i); }
        catch (Throwable t) { got = "ESCAPED " + t; }
        if (!got.equals(lines.get(i))) {
          System.err.println("part " + i + "\n  JVM    " + lines.get(i) + "\n  engine " + got);
          wrong++;
        }
      }
      workers.checkFailure();
      platformCalls(vm);
      // A loader says that a class without its superclass is not found, and keeps the reason. The same holds for code
      // the app loads itself.
      Object child = vm.construct("Ldalvik/system/InMemoryDexClassLoader;", "(Ljava/nio/ByteBuffer;Ljava/lang/ClassLoader;)V",
          ByteBuffer.wrap(Files.readAllBytes(folder.resolve("faults.dex"))), vm.loaders.boot());
      for (Object loader : new Object[]{vm.loaders.app(), child}) {
        vm.call(loader, "loadClass", LOAD, "faults.Faults$Present");
        try {
          vm.call(loader, "loadClass", LOAD, "faults.Faults$Child");
          throw new AssertionError("loaded a class without its superclass");
        } catch (Vm.Thrown t) {
          if (!(t.value instanceof ClassNotFoundException e && e.getSuppressed().length == 1
              && e.getSuppressed()[0] instanceof NoClassDefFoundError why && why.getMessage().equals("faults.MissingLib"))) throw t;
        }
      }
    }
    if (wrong != 0) throw new AssertionError(wrong + " answers differ from the JVM's");
    System.out.println("ART faults passed");
  }
}
