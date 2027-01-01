package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

/** A few Android utilities run to completion in memory. No host PATH, shell, adb privileges or child JVM. */
final class GuestProgram implements Bridge.Internal {
  private static final String PROCESS = "Ljava/lang/Process;", BIN = "/system/bin/";
  private static final Set<String> PROGRAMS = Set.of("printenv", "which", "env", "nice", "sh", "echo", "cat");
  private final InputStream out, err = InputStream.nullInputStream();
  private final OutputStream in = OutputStream.nullOutputStream();
  private final int status;

  private GuestProgram(String output, int status) throws IOException {
    out = new ByteArrayInputStream(output.getBytes(StandardCharsets.UTF_8));
    in.close();
    this.status = status;
  }

  static void install(HostHooks.Table t) {
    t.on(PROCESS, "getInputStream()Ljava/io/InputStream;", (vm, self, a) -> ((GuestProgram) ((Obj) self).data).out);
    t.on(PROCESS, "getErrorStream()Ljava/io/InputStream;", (vm, self, a) -> ((GuestProgram) ((Obj) self).data).err);
    t.on(PROCESS, "getOutputStream()Ljava/io/OutputStream;", (vm, self, a) -> ((GuestProgram) ((Obj) self).data).in);
    for (String method : List.of("waitFor()I", "exitValue()I"))
      t.on(PROCESS, method, (vm, self, a) -> ((GuestProgram) ((Obj) self).data).status);
    t.on(PROCESS, "waitFor(JLjava/util/concurrent/TimeUnit;)Z", (vm, self, a) -> 1);
    t.on(PROCESS, "isAlive()Z", (vm, self, a) -> 0);
    t.on(PROCESS, "destroy()V", (vm, self, a) -> null);
    t.on(PROCESS, "destroyForcibly()Ljava/lang/Process;", (vm, self, a) -> self);
  }

  private static IOException refused(String name) {
    return new IOException("Cannot run program \"" + name + "\": error=13, Permission denied");
  }

  static Obj start(Vm vm, List<?> line, Map<String, String> environment, Object directory) throws IOException {
    if (line.isEmpty()) throw new IndexOutOfBoundsException("empty command");
    List<String> args = new ArrayList<>(line.size());
    for (Object word : line) {
      String s = (String) Interpreter.identity(word);
      if (s.indexOf(0) >= 0) throw new IOException("invalid null character in command");
      args.add(s);
    }
    String cwd = directory == null ? "/" : vm.storage.pathOf(directory);
    if (directory != null) {
      GuestFiles.Info info = vm.storage.info(cwd);
      if (info == null || !info.folder()) throw new IOException("Not a directory: " + cwd);
    }
    // The parent finds the initial program. The program and any commands it invokes see the child's copy.
    Map<String, String> parent = vm.system.variables();
    Map<String, String> env = environment == null ? parent : new LinkedHashMap<>(environment);
    Obj process = new Obj(PROCESS);
    process.data = run(vm, args, parent.get("PATH"), env, cwd, Integer.MAX_VALUE);
    return process;
  }

  record Result(byte[] output, int status) {}

  /** A native popen has one guest pipe to hold the entire result. Limit expansion while building it. */
  static Result shell(Vm vm, String script, String cwd, int limit) throws IOException {
    var env = vm.system.variables();
    GuestProgram child = run(vm, List.of(BIN + "sh", "-c", script), env.get("PATH"), env, cwd, limit);
    if (child.out.available() > limit) throw refused("sh");
    return new Result(child.out.readAllBytes(), child.status);
  }

  private static String program(String word, String path) throws IOException {
    String name = word.startsWith(BIN) ? word.substring(BIN.length()) : word;
    if (PROGRAMS.contains(name)) {
      if (word.startsWith(BIN)) return name;
      for (String dir : (path == null ? GuestSystem.ENV.get("PATH") : path).split(":"))
        if (dir.equals("/system/bin") || dir.equals(BIN)) return name;
    }
    throw refused(word);
  }

  /** Find the optional pipe. Refuse shell syntax we cannot interpret before the tokenizer drops quotes. */
  private static int literalPipe(String script) throws IOException {
    char quote = 0;
    int pipe = -1;
    for (int i = 0; i < script.length(); i++) {
      char c = script.charAt(i);
      if (c == '\n' || c == '\r') throw refused("sh");
      if (quote != 0 && c == quote) { quote = 0; continue; }
      if (quote == '\'') continue;
      if ("$`\\".indexOf(c) >= 0) throw refused("sh");
      if (quote != 0) continue;
      if (c == '\'' || c == '"') quote = c;
      else if ("*?[]{}()#~".indexOf(c) >= 0) throw refused("sh");
      else if (c == '|') {
        if (pipe >= 0) throw refused("sh");
        pipe = i;
      }
    }
    return pipe;
  }

  private static GuestProgram run(Vm vm, List<String> line, String path, Map<String, String> env, String cwd, int limit) throws IOException {
    boolean shell = false, pipe = false;
    while (!line.isEmpty()) {
      String name = program(line.get(0), path);
      line = line.subList(1, line.size());
      path = env.get("PATH");
      switch (name) {
        case "env" -> {
          while (!line.isEmpty() && line.get(0).indexOf('=') > 0) {
            String pair = line.get(0);
            int equal = pair.indexOf('=');
            env.put(pair.substring(0, equal), pair.substring(equal + 1));
            line = line.subList(1, line.size());
          }
          if (line.isEmpty()) return printenv(line, env, false, limit);
          path = env.get("PATH");
        }
        case "nice" -> { /* There is no child to renice. */ }
        case "sh" -> {
          // One literal command, optionally piped to cat. Only borrow adb's tokenizer, never its dispatcher.
          if (shell || line.size() != 2 || !line.get(0).equals("-c")) throw refused(name);
          shell = true;
          String script = line.get(1);
          int bar = literalPipe(script);
          if (bar >= 0 && script.substring(bar + 1).trim().equals("cat")) {
            program("cat", path);
            script = script.substring(0, bar);
            pipe = true; // cat copies stdout and supplies the pipeline's exit status
          }
          line = AdbShell.words(script);
        }
        case "echo" -> {
          boolean newline = line.isEmpty() || !line.get(0).equals("-n");
          return new GuestProgram(String.join(" ", newline ? line : line.subList(1, line.size())) + (newline ? "\n" : ""), 0);
        }
        case "printenv" -> { return printenv(line, env, pipe, limit); }
        case "which" -> { return which(vm, line, path, cwd, pipe, limit); }
        default -> throw refused(name);
      }
    }
    throw refused("empty command");
  }

  private static GuestProgram printenv(List<String> names, Map<String, String> env, boolean pipe, int limit) throws IOException {
    StringBuilder out = new StringBuilder();
    int status = 0;
    if (names.isEmpty()) for (var entry : env.entrySet()) {
      out.append(entry.getKey()).append('=').append(entry.getValue()).append('\n');
      if (out.length() > limit) throw refused("printenv");
    }
    for (String name : names) {
      String value = env.get(name);
      if (value == null) status = 1;
      else out.append(value).append('\n');
      if (out.length() > limit) throw refused("printenv");
    }
    return new GuestProgram(out.toString(), pipe ? 0 : status);
  }

  private static GuestProgram which(Vm vm, List<String> names, String path, String cwd, boolean pipe, int limit) throws IOException {
    StringBuilder out = new StringBuilder();
    boolean all = !names.isEmpty() && names.get(0).equals("-a");
    if (all) names = names.subList(1, names.size());
    String[] dirs = path == null ? new String[0] : path.split(":", -1);
    int status = names.isEmpty() ? 1 : 0;
    for (String name : names) {
      boolean found = false;
      for (String dir : name.contains("/") ? new String[]{""} : dirs) {
        String candidate = dir.isEmpty() || dir.endsWith("/") ? dir + name : dir + "/" + name;
        String file = candidate.startsWith("/") ? candidate : GuestFiles.real(cwd + "/" + candidate);
        if (!executable(vm, file)) continue;
        out.append(candidate).append('\n');
        if (out.length() > limit) throw refused("which");
        found = true;
        if (!all) break;
      }
      if (!found) status = 1;
    }
    return new GuestProgram(out.toString(), pipe ? 0 : status);
  }

  private static boolean executable(Vm vm, String file) {
    if (file.startsWith(BIN) && PROGRAMS.contains(file.substring(BIN.length()))) return true;
    GuestFiles.Info info = vm.storage.info(file);
    return info != null && info.kind() == 0100000 && (info.mode() & (info.own() ? 0100 : 0001)) != 0;
  }
}
