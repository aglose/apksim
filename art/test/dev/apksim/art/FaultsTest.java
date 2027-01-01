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
    for (int kind = 0; kind < 3; kind++)
      for (boolean app : new boolean[]{true, false})
        for (int how = 0; how < through.length; how++) {
          Throwable end = kind == 0 ? new UnsupportedOperationException() : kind == 1 ? new IllegalStateException() : new AssertionError();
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
          // What the engine cannot answer ends the run, also where the library keeps the exception.
          boolean ends = !app && (how < 2 || end instanceof UnsupportedOperationException);
          String caught = through[how] == null ? "kept" : through[how] + end.getClass().getSimpleName();
          if (ends ? last != end : !caught.equals(got)) wrong.add((app ? "the app's " : "the engine's ") + end + " by way " + how + ": " + (got == null ? last : got));
        }
    if (!wrong.isEmpty()) throw new AssertionError(String.join("\n", wrong));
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

  public static void main(String[] args) throws Exception {
    Path folder = Path.of("testapks/vm-fixture");
    List<String> lines = Files.readAllLines(folder.resolve("faults.txt"));
    DexFile dex = new DexFile(ByteBuffer.wrap(Files.readAllBytes(folder.resolve("faults.dex"))));
    Vm vm = new Vm(List.of(dex), "fixture");
    if (args.length != 0) end(vm, args[0].equals("app"));
    platformCallbacks();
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
