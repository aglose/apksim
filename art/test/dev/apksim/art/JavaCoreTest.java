package dev.apksim.art;

import dev.apksim.dex.DexFile;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

/** java.*, javax.* and SQLite as an app sees them (testapks/java-core-fixture, which asserts for itself). */
public final class JavaCoreTest {
  private static void result(Vm vm, Object process, int code, String output) throws IOException {
    InputStream in = (InputStream) vm.call(process, "getInputStream", "()Ljava/io/InputStream;");
    InputStream err = (InputStream) vm.call(process, "getErrorStream", "()Ljava/io/InputStream;");
    String text = new String(in.readAllBytes(), StandardCharsets.UTF_8);
    if (!text.equals(output) || err.read() != -1 || !vm.call(process, "waitFor", "()I").equals(code)
        || !vm.call(process, "exitValue", "()I").equals(code) || !vm.call(process, "isAlive", "()Z").equals(0))
      throw new AssertionError("expected exit " + code + " and [" + output + "], got " + vm.call(process, "exitValue", "()I") + " and [" + text + "]");
  }

  private static void programs() throws Exception {
    Vm vm = new Vm(List.of(), "guest");
    try (var threads = vm.threads) {
      String exec = "(Ljava/lang/String;)Ljava/lang/Process;", array = "([Ljava/lang/String;)Ljava/lang/Process;";
      String explicit = "([Ljava/lang/String;[Ljava/lang/String;)Ljava/lang/Process;", start = "()Ljava/lang/Process;";
      String path = "/mine:" + vm.system.variable("PATH");
      vm.system.variable("PATH", path);
      result(vm, vm.call(vm.runtime, "exec", exec, "printenv PATH"), 0, path + "\n");
      result(vm, vm.call(vm.runtime, "exec", exec, "which su"), 1, "");
      result(vm, vm.call(vm.runtime, "exec", array, (Object) new String[]{"which", "sh", "su", "printenv"}),
          1, "/system/bin/sh\n/system/bin/printenv\n");
      result(vm, vm.call(vm.runtime, "exec", explicit, new String[]{"which", "sh", "su"}, new String[]{"PATH=/usr/bin:/bin"}), 1, "");
      String dir = vm.storage.tempDir(), executable = dir + "/sh";
      if (!vm.storage.create(executable, false) || !vm.storage.mode(executable, 0700)) throw new AssertionError(executable);
      result(vm, vm.call(vm.runtime, "exec", explicit, new String[]{"which", "-a", "sh"},
          new String[]{"PATH=" + dir + ":/system/bin/"}), 0, executable + "\n/system/bin/sh\n");
      result(vm, vm.call(vm.runtime, "exec", explicit, new String[]{"env"}, new String[]{"PATH=/mine"}), 0, "PATH=/mine\n");
      result(vm, vm.call(vm.runtime, "exec", explicit, new String[]{"printenv"}, new String[]{}), 0, "");
      result(vm, vm.call(vm.runtime, "exec", explicit, new String[]{"/system/bin/printenv", "A", "PATH", "B"},
          new String[]{"A=", "B=雪=🌱"}), 1, "\n雪=🌱\n");

      Object builder = vm.construct("Ljava/lang/ProcessBuilder;", "([Ljava/lang/String;)V", (Object) new String[]{"printenv", "A"});
      vm.system.variable("A", "one");
      result(vm, vm.call(builder, "start", start), 0, "one\n");
      Object env = vm.call(builder, "environment", "()Ljava/util/Map;");
      vm.system.variable("A", "two");
      result(vm, vm.call(builder, "start", start), 0, "one\n");
      vm.call(env, "remove", "(Ljava/lang/Object;)Ljava/lang/Object;", "A");
      result(vm, vm.call(builder, "start", start), 1, "");
      result(vm, vm.call(vm.runtime, "exec", exec, "printenv A"), 0, "two\n");
      vm.call(builder, "command", "(Ljava/util/List;)Ljava/lang/ProcessBuilder;", List.of("sh", "-c", "echo 'two words' | cat"));
      result(vm, vm.call(builder, "start", start), 0, "two words\n");
      vm.call(builder, "command", "(Ljava/util/List;)Ljava/lang/ProcessBuilder;", List.of("env", "A=local", "printenv", "A"));
      result(vm, vm.call(builder, "start", start), 0, "local\n");
      if (vm.call(env, "get", "(Ljava/lang/Object;)Ljava/lang/Object;", "A") != null) throw new AssertionError("changed builder");
      for (String wrapper : List.of("env", "nice"))
        result(vm, vm.call(vm.runtime, "exec", array, (Object) new String[]{wrapper, "sh", "-c", "echo example | cat"}), 0, "example\n");
      result(vm, vm.call(vm.runtime, "exec", array, (Object) new String[]{"sh", "-c", "echo '$PATH * | cat'"}), 0, "$PATH * | cat\n");
      for (String[] line : List.of(new String[]{"sh", "-c", "echo $PATH"}, new String[]{"sh", "-c", "echo \"$PATH\""},
          new String[]{"sh", "-c", "echo *"}, new String[]{"sh", "-c", "echo a\necho b"}, new String[]{"sh", "-c", "echo a # b"},
          new String[]{"sh", "-c", "echo (a)"}, new String[]{"/usr/bin/printenv"}, new String[]{"sh", "-c", "cat /etc/passwd"},
          new String[]{"env", "su"}, new String[]{"sh", "-c", "echo hi; id"})) {
        try {
          vm.call(vm.runtime, "exec", array, (Object) line);
          throw new AssertionError("unexpectedly ran " + List.of(line));
        } catch (Vm.Thrown t) { if (!(t.value instanceof IOException)) throw t; }
      }
    }
  }

  public static void main(String[] args) throws Exception {
    programs();
    Vm vm = new Vm(List.of(new DexFile(ByteBuffer.wrap(Files.readAllBytes(Path.of("testapks/java-core-fixture/java-core.dex"))))), "fixture");
    int failed = 0;
    try (var databases = vm.framework.database; var threads = vm.threads) {
      Vm.Obj context = vm.allocate("Landroid/content/Context;");
      for (String part : args.length > 0 ? args : new String[]{"Sql", "Host", "More", "Icu", "Units", "Rest", "Sys", "Markup", "Rows", "Net"}) {
        try { vm.callStatic("Lfixture/" + part + ";", "run", "(Landroid/content/Context;)V", context); }
        catch (Vm.Thrown e) {
          failed++;
          if (Boolean.getBoolean("apksim.art.trace")) e.printStackTrace();
          System.out.println(part + ": " + vm.framework.stackTrace(e.value));
        }
      }
    }
    if (failed > 0) throw new AssertionError(failed + " parts failed");
    System.out.println("Java core and SQLite checks passed");
  }
}
