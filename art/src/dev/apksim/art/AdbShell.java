package dev.apksim.art;

import dev.apksim.ArtManifest;
import java.awt.image.BufferedImage;
import java.io.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.Supplier;
import static java.nio.charset.StandardCharsets.UTF_8;

/** Shell verbs are guest operations, never passed to a host shell. One instance per adb stream. */
final class AdbShell {
  private final Supplier<Vm> vmRef;
  private Framework app;
  private final Control control;
  private final AdbSync transport;
  private final AdbJobs jobRegistry;
  private String pkg;
  private Control.Request pending;
  private String lastJob = "";
  private int lastStatus;
  private boolean exited;
  volatile Process instrumentation;
  volatile boolean closed;

  void cancel() {
    closed = true;
    Process process = instrumentation;
    if (process != null) process.destroyForcibly();
  }

  AdbShell(Vm vm, Control control) { this(() -> vm, control, null, null); }

  AdbShell(Vm vm, Control control, AdbSync transport) { this(() -> vm, control, transport, null); }

  AdbShell(Supplier<Vm> vmRef, Control control, AdbSync transport, AdbJobs jobs) {
    this.vmRef = vmRef;
    this.transport = transport;
    this.jobRegistry = jobs;
    this.control = control;
    syncVm();
  }

  private void syncVm() {
    Vm current = vmRef.get();
    app = current.framework;
    pkg = app.context.pkg;
  }

  Vm vm() {
    syncVm();
    return app.vm;
  }

  AdbJobs jobs() { return jobRegistry != null ? jobRegistry : AdbJobs.of(vm()); }

  /** Independent shell sharing the same guest/transport/jobs, unaffected when the caller's stream closes. */
  AdbShell detached() { return new AdbShell(vmRef, control, transport, jobs()); }

  // Main waits for this when a command ends the app. Release it after the last reply is on the wire.
  void sent() {
    if (pending != null) pending.sent().countDown();
  }

  private String command(String line) throws IOException {
    String result = dispatch(line);
    if (result.startsWith("error:")) throw new IOException(result.substring(6).strip());
    return result;
  }

  private String dispatch(String line) throws IOException {
    // UiAutomation invokes the same parser from the guest main thread. Do not wait on ourselves.
    if (control == null) {
      if (line.equals("screencap -p")) return capture(app);
      if (line.equals("uiautomator dump") || line.equals("uiautomator dump --compressed")) return dump(app, line.endsWith("--compressed"));
      if (line.startsWith("am start -n ")) return start(app, line.substring(12));
      if (line.startsWith("am start -d ")) return view(app, line.substring(12));
      if (line.equals("ping")) return "pong";
      if (line.equals("package")) return pkg;
      if (line.equals("biometrics") || line.startsWith("biometrics ")) return Commands.device(app.vm, "biometrics", line.substring(10).trim());
      if (line.equals("bluetooth") || line.startsWith("bluetooth ")) return Commands.device(app.vm, "bluetooth", line.substring(9).trim());
      if (line.equals("health") || line.startsWith("health ")) return HealthConnect.of(app.vm).command(app.vm, line.substring(6).trim());
      if (line.equals("ble") || line.startsWith("ble ")) {
        String arg = line.substring(3).trim();
        // UiAutomation can supply a script it wrote in this guest. Never resolve
        // a guest path against the launcher directory or grant adb private storage.
        if (arg.startsWith("add /")) {
          try (InputStream in = app.vm.storage.contents(arg.substring(4))) {
            arg = "add " + BlePeripheralInput.read(in);
          }
        }
        return Bluetooth.ble(app.vm, arg);
      }
      if (line.startsWith("plugin ") && app.guestPlugins != null) {
        String said = (String) InstrumentationApi.main(app.vm, () -> app.guestPlugins.command("plugin", line.substring(7)));
        return said == null ? "error: no plugin command: " + line.substring(7) : said;
      }
      if (line.equals("timezone") || line.startsWith("timezone ")) return Commands.timezone(app.vm, line.substring(8).trim());
      if (line.equals("thermal") || line.startsWith("thermal ")) return Commands.device(app.vm, "thermal", line.substring(7).trim());
      if (line.equals("sensor") || line.startsWith("sensor ")) return Commands.device(app.vm, "sensor", line.substring(6).trim());
      if (line.equals("location") || line.startsWith("location ")) return Commands.device(app.vm, "location", line.substring(8).trim());
      if (line.equals("fold") || line.startsWith("fold ")) return ArtFold.of(app.vm).command(app.vm, line.substring(4).trim());
      if (line.equals("bars") || line.startsWith("bars ")) return ArtSystemBars.of(app.vm).command(app.vm, line.substring(4).trim());
      if (line.equals("sysfs") || line.startsWith("sysfs ")) return ArtSysfs.of(app.vm).command(line.substring(5).trim());
      if (line.equals("skin") || line.startsWith("skin ")) return ArtSkin.of(app.vm).command(app, line.substring(4).trim());
      if (line.equals("ambient") || line.startsWith("ambient ")) return Commands.ambient(app.vm, line.substring(7).trim());
      if (line.equals("touchmode") || line.startsWith("touchmode ")) {
        String t = line.substring(9).trim();
        if (t.isEmpty()) return "touch mode " + (app.windows.touchMode ? "on" : "off")
            + (app.targetSdk() < 28 ? " (focus always assigned)" : "");
        if (t.equals("on") || t.equals("off")) { app.windows.touchMode(t.equals("on")); return "ok"; }
        return "error: usage: touchmode [on|off]";
      }
      if (line.equals("network") || line.startsWith("network ")) {
        // A shell round trip lets registration and radio callbacks run on the guest main looper.
        // Marshal onto the main thread when the test runs on the instrumentation thread so we
        // never race the main looper; when already on main, avoid re-entering idle mid-callback.
        String arg = line.substring(7).trim();
        if (!app.vm.threads.isMain() && app.vm.instrumentation != null) {
          return (String) InstrumentationApi.main(app.vm, () -> {
            InstrumentationApi.idle(app.vm);
            String reply = Commands.device(app.vm, "network", arg);
            InstrumentationApi.idle(app.vm);
            return reply;
          });
        }
        return Commands.device(app.vm, "network", arg);
      }
      if (line.equals("settle") || line.startsWith("settle ")) {
        if (!app.vm.threads.isMain() && app.vm.instrumentation != null) {
          InstrumentationApi.main(app.vm, () -> { InstrumentationApi.idle(app.vm); return null; });
        }
        boolean loading = app.vm.nativeWebView && dev.apksim.webview.Mac.loading();
        return loading ? "busy: WebView page is loading" : "settled in 0 ms";
      }
      if (line.startsWith("permission ")) return app.prompts.command(line.substring(11));
      return app.command(line);
    }
    sent();
    pending = new Control.Request(line);
    try {
      if (!control.requests.offer(pending)) throw new IOException("control queue full");
      return pending.answer().get(60, TimeUnit.SECONDS);
    } catch (InterruptedException | ExecutionException | TimeoutException e) {
      control.requests.remove(pending);
      throw new IOException("control request failed");
    }
  }

  static List<String> words(String line) throws IOException {
    List<String> out = new ArrayList<>();
    StringBuilder token = new StringBuilder();
    char quote = 0;
    boolean started = false;
    for (int i = 0; i < line.length(); i++) {
      char ch = line.charAt(i);
      if (ch == '\\' && quote != '\'') {
        if (++i >= line.length()) throw new IOException("missing escaped character");
        token.append(line.charAt(i));
      } else if (quote != 0) {
        if (ch == quote) quote = 0;
        else token.append(ch);
      } else if (ch == '\'' || ch == '"') quote = ch;
      else if (Character.isWhitespace(ch)) {
        if (started) out.add(token.toString());
        started = false;
        token.setLength(0);
        continue;
      } else if (";|&<>\u0060".indexOf(ch) >= 0) throw new IOException("shell operators unsupported");
      else token.append(ch);
      started = true;
    }
    if (quote != 0) throw new IOException("unterminated quote");
    if (started) out.add(token.toString());
    return out;
  }

  /** Stands for {@code $!} in a parsed word until the command runs. */
  private static final char JOB = '\ue000';
  private static final int MAX_PIPE = 8 << 20;

  private static final class Command {
    final List<String> args = new ArrayList<>();
    String after = ";"; // operator before this command: ; && || |
    String redirect;
    boolean append;
    String errors;
    boolean errorsAppend;
    boolean mergeErrors;
    String inputFile;
    boolean background;
  }

  private static List<Command> parse(String line, boolean sh) throws IOException {
    List<Command> cmds = new ArrayList<>();
    Command c = new Command();
    StringBuilder word = null;
    boolean redirectNext = false, errorsNext = false, inputNext = false;
    for (int i = 0; i <= line.length(); i++) {
      char ch = i < line.length() ? line.charAt(i) : '\n';
      boolean end = ch == '\n' || ch == ';' || ch == '&' || ch == '|';
      if (Character.isWhitespace(ch) || end || ch == '>' || ch == '<') {
        String fd = null;
        if (ch == '>' && word != null && word.toString().matches("[0-9]")) {
          fd = word.toString();
          word = null;
        }
        if (word != null) {
          String w = word.toString();
          if (inputNext) { c.inputFile = w; inputNext = false; }
          else if (errorsNext) { c.errors = w; errorsNext = false; }
          else if (redirectNext) { c.redirect = w; redirectNext = false; }
          else c.args.add(w);
          word = null;
        }
        if (ch == '<') {
          inputNext = true;
        } else if (ch == '>') {
          boolean twice = i + 1 < line.length() && line.charAt(i + 1) == '>';
          if (twice) i++;
          if (fd != null && !fd.equals("1")) {
            if (fd.equals("2") && !twice && i + 2 < line.length() && line.charAt(i + 1) == '&' && line.charAt(i + 2) == '1') {
              c.mergeErrors = true;
              i += 2;
            } else {
              c.errorsAppend = twice;
              errorsNext = true;
            }
          } else {
            c.append = twice;
            redirectNext = true;
          }
        } else if (end) {
          if (redirectNext || errorsNext || inputNext) throw new IOException("missing redirection target");
          cmds.add(c);
          c = new Command();
          boolean doubled = i + 1 < line.length() && line.charAt(i + 1) == ch;
          if (ch == '&' && doubled) { c.after = "&&"; i++; }
          else if (ch == '|' && doubled) { c.after = "||"; i++; }
          else if (ch == '|') { c.after = "|"; }
          else if (ch == '&') { cmds.get(cmds.size() - 1).background = true; }
        }
        continue;
      }
      if (sh && word == null && ch == '#') {
        int eol = line.indexOf('\n', i);
        i = (eol < 0 ? line.length() : eol) - 1;
        continue;
      }
      if (ch == '`') throw new IOException("unsupported shell syntax");
      if (word == null) word = new StringBuilder();
      if (ch == '\'') {
        int close = line.indexOf('\'', i + 1);
        if (close < 0) throw new IOException("unterminated quote");
        word.append(line, i + 1, close);
        i = close;
      } else if (ch == '"') {
        int j = i + 1;
        boolean closedQuote = false;
        while (j < line.length()) {
          char q = line.charAt(j);
          if (q == '"') { closedQuote = true; break; }
          if (q == '`') throw new IOException("unsupported shell syntax");
          if (q == '$' && j + 1 < line.length() && line.charAt(j + 1) == '(') throw new IOException("unsupported shell syntax");
          if (sh && line.startsWith("$!", j)) {
            word.append(JOB);
            j += 2;
            continue;
          }
          if (q == '\\' && j + 1 < line.length()) {
            char next = line.charAt(j + 1);
            if ("\"\\$`\n".indexOf(next) >= 0) { word.append(next); j += 2; continue; }
          }
          word.append(q);
          j++;
        }
        if (!closedQuote) throw new IOException("unterminated quote");
        i = j;
      } else if (ch == '\\') {
        if (++i >= line.length()) throw new IOException("missing escaped character");
        word.append(line.charAt(i));
      } else if (ch == '$' && i + 1 < line.length() && line.charAt(i + 1) == '(') {
        throw new IOException("unsupported shell syntax");
      } else if (sh && line.startsWith("$!", i)) {
        word.append(JOB);
        i++;
      } else {
        word.append(ch);
      }
    }
    return cmds;
  }

  private static String quoteCommand(List<String> args) {
    StringBuilder b = new StringBuilder();
    for (int i = 0; i < args.size(); i++) {
      if (i > 0) b.append(' ');
      String w = args.get(i);
      if (w.isEmpty() || w.matches(".*[\\s'\"\\\\;|&<>`].*")) {
        b.append('\'').append(w.replace("'", "'\\''")).append('\'');
      } else {
        b.append(w);
      }
    }
    return b.toString();
  }

  byte[] run(String line) throws IOException { return run(line, null, null); }

  byte[] run(String line, InputStream stdin, OutputStream stdout) throws IOException {
    syncVm();
    boolean sh = control != null || transport != null;
    List<Command> cmds = parse(line, sh);
    // Drop trailing empty commands after ; or newline, keeping pipe syntax checks intact.
    boolean hasNonEmpty = false;
    for (int i = 0; i < cmds.size(); i++) {
      Command c = cmds.get(i);
      if (!c.args.isEmpty()) hasNonEmpty = true;
      if (c.after.equals("|") && (i == 0 || cmds.get(i - 1).args.isEmpty() || c.args.isEmpty()))
        throw new IOException("syntax error near unexpected token '|'");
    }
    if (!hasNonEmpty) throw new IOException("interactive shell unsupported");

    // Fast path: single simple command without operators or redirections preserves exact exception/exit semantics.
    List<Command> active = new ArrayList<>();
    for (Command c : cmds) if (!c.args.isEmpty() || c.redirect != null || c.errors != null || c.inputFile != null) active.add(c);
    if (active.size() == 1 && !active.get(0).background && active.get(0).redirect == null
        && active.get(0).errors == null && !active.get(0).mergeErrors && active.get(0).inputFile == null) {
      Command only = active.get(0);
      only.args.replaceAll(w -> w.replace(String.valueOf(JOB), lastJob));
      return execSingle(only.args, stdin, stdout, false);
    }

    ByteArrayOutputStream totalOut = new ByteArrayOutputStream();
    StringBuilder totalErr = new StringBuilder();
    int status = 0;
    exited = false;
    lastStatus = 0;

    int idx = 0;
    while (idx < cmds.size()) {
      Command first = cmds.get(idx);
      int end = idx + 1;
      while (end < cmds.size() && cmds.get(end).after.equals("|")) end++;

      boolean skip = first.after.equals("&&") && status != 0 || first.after.equals("||") && status == 0;
      if (!skip) {
        if (end - idx == 1 && first.args.isEmpty() && first.redirect == null && first.errors == null && first.inputFile == null) {
          idx = end;
          continue;
        }
        byte[] pipeBytes = null;
        for (int j = idx; j < end; j++) {
          Command stage = cmds.get(j);
          boolean pipedOut = j + 1 < end;
          boolean pipedIn = j > idx;
          stage.args.replaceAll(w -> w.replace(String.valueOf(JOB), lastJob));
          if (stage.inputFile != null && !stage.inputFile.equals("/dev/null"))
            throw new IOException("unsupported input redirection: " + stage.inputFile);
          if (stage.args.isEmpty()) continue;

          if (!pipedOut && !pipedIn && stage.background && control != null
              && stripBin(stage.args.get(0)).equals("screenrecord")) {
            List<String> recArgs = new ArrayList<>(stage.args);
            recArgs.set(0, "screenrecord");
            long jobPid = jobs().startRecord(this, recArgs, stage.redirect, stage.errors);
            lastJob = Long.toString(jobPid);
            status = lastStatus = 0;
            continue;
          }

          InputStream stageIn = pipedIn ? new ByteArrayInputStream(pipeBytes == null ? new byte[0] : pipeBytes) : stdin;
          byte[] outBytes = new byte[0];
          String errText = null;
          int stageStatus = 0;
          try {
            outBytes = execSingle(stage.args, stageIn, pipedOut ? null : stdout, pipedIn);
          } catch (AdbTools.Exit e) {
            stageStatus = e.status;
            if (e.out != null) outBytes = e.out.getBytes(UTF_8);
            if (e.err != null) errText = e.err;
            else if (e.out == null) errText = e.getMessage() + "\n";
          } catch (IOException | IllegalArgumentException e) {
            stageStatus = 1;
            errText = "error: " + e.getMessage() + "\n";
          }

          if (stage.mergeErrors && errText != null) {
            ByteArrayOutputStream merged = new ByteArrayOutputStream(outBytes.length + errText.length());
            merged.write(outBytes);
            merged.write(errText.getBytes(UTF_8));
            outBytes = merged.toByteArray();
            errText = null;
          }
          if (stage.errors != null && errText != null) {
            try { writeRedirect(stage.errors, errText.getBytes(UTF_8), stage.errorsAppend); }
            catch (IOException bad) {
              totalErr.append("sh: ").append(stage.errors).append(": Read-only file system\n");
              stageStatus = 1;
            }
            errText = null;
          }
          if (errText != null) totalErr.append(errText);

          if (stage.redirect != null) {
            try {
              writeRedirect(stage.redirect, outBytes, stage.append);
            } catch (IOException bad) {
              totalErr.append("sh: ").append(stage.redirect).append(": Read-only file system\n");
              stageStatus = 1;
            }
            pipeBytes = new byte[0];
          } else if (pipedOut) {
            if (outBytes.length > MAX_PIPE) throw new IOException("pipe buffer exceeds 8 MiB");
            pipeBytes = outBytes;
          } else {
            totalOut.write(outBytes);
          }

          status = lastStatus = stageStatus;
          if (exited || closed) break;
        }
        if (exited) break;
        if (closed) { status = lastStatus = 130; break; }
      }
      idx = end;
    }

    if (status == 0) {
      if (totalErr.length() > 0 && stdout != null) {
        // Rare: an earlier stage wrote stderr before a later stage succeeded; include nothing on stdout.
      }
      return totalOut.toByteArray();
    }
    String outStr = totalOut.toString(UTF_8);
    String errStr = totalErr.length() > 0 ? totalErr.toString() : null;
    if (errStr == null) throw AdbTools.Exit.answer(status, outStr);
    throw AdbTools.Exit.combined(status, outStr, errStr);
  }

  private static String stripBin(String cmd) {
    return cmd.startsWith("/system/bin/") ? cmd.substring("/system/bin/".length()) : cmd;
  }

  private byte[] execSingle(List<String> rawArgs, InputStream stdin, OutputStream stdout, boolean pipedIn) throws IOException {
    syncVm();
    List<String> a = new ArrayList<>(rawArgs);
    while (!a.isEmpty() && (a.get(0).matches("[A-Za-z_][A-Za-z0-9_]*=.*") || a.get(0).equals("exec"))) a.remove(0);
    if (a.isEmpty()) return new byte[0];
    a.set(0, stripBin(a.get(0)));
    if (a.size() >= 2 && a.get(0).equals("cmd") && a.get(1).equals("package")) {
      a.remove(0);
      a.set(0, "pm");
    }
    // Only a real adb stream can install or execute a test APK. Guest UiAutomation has no transport.
    if (control != null && stdout != null && a.size() >= 2 &&
        (a.get(0).equals("pm") && Set.of("install", "uninstall").contains(a.get(1))
          || a.get(0).equals("am") && a.get(1).equals("instrument")))
      return AdbTests.of(app.vm).execute(a.get(1), a.subList(2, a.size()), stdin, stdout, this).getBytes(UTF_8);
    int n = a.size();
    String cmd = a.get(0);
    switch (cmd) {
      case "export", "true", ":", "set", "stty", "umask", "unset" -> { return new byte[0]; }
      case "false" -> throw AdbTools.Exit.answer(1, "");
      case "exit" -> {
        exited = true;
        int code = lastStatus;
        if (n > 1) {
          if (!a.get(1).matches("[0-9]{1,9}")) throw new AdbTools.Exit(1, "sh: exit: " + a.get(1) + ": bad number");
          code = Integer.parseInt(a.get(1)) & 0xff;
        }
        if (code == 0) return new byte[0];
        throw AdbTools.Exit.answer(code, "");
      }
      case "echo" -> {
        boolean newline = !(n > 1 && a.get(1).equals("-n"));
        List<String> parts = newline ? a.subList(1, n) : a.subList(2, n);
        return (String.join(" ", parts) + (newline ? "\n" : "")).getBytes(UTF_8);
      }
      case "sleep" -> {
        double secs;
        try { secs = n > 1 ? Double.parseDouble(a.get(1)) : 0; }
        catch (NumberFormatException e) { throw new AdbTools.Exit(1, "sleep: invalid time interval '" + a.get(1) + "'"); }
        if (!Double.isFinite(secs) || secs < 0) throw new AdbTools.Exit(1, "sleep: invalid time interval '" + a.get(1) + "'");
        long until = System.nanoTime() + (long) (secs * 1_000_000_000.0);
        while (!closed) {
          long leftMs = (until - System.nanoTime()) / 1_000_000L;
          if (leftMs <= 0) break;
          try { Thread.sleep(Math.min(leftMs, 50)); }
          catch (InterruptedException e) { Thread.currentThread().interrupt(); break; }
        }
        if (closed) throw AdbTools.Exit.answer(130, "");
        return new byte[0];
      }
      case "id" -> { return "uid=0(root) gid=0(root) groups=0(root) context=u:r:su:s0\n".getBytes(UTF_8); }
      case "whoami" -> { return "root\n".getBytes(UTF_8); }
      case "uname" -> {
        List<String> opts = a.subList(1, n);
        if (opts.contains("-a")) return ("Linux localhost 6.1.0-apksim #1 SMP PREEMPT " + System.getProperty("os.arch") + " Toybox\n").getBytes(UTF_8);
        if (opts.contains("-m")) return "aarch64\n".getBytes(UTF_8);
        return "Linux\n".getBytes(UTF_8);
      }
      case "screenrecord" -> {
        jobs().record(this, a.subList(1, n), () -> closed, stdin);
        return new byte[0];
      }
      case "pkill" -> {
        if (control == null || !a.subList(1, n).equals(List.of("-f", "screenrecord"))) throw AdbTools.Exit.answer(1, "");
        jobs().pkillScreenrecord();
        return new byte[0];
      }
    }
    if (cmd.equals("screencap")) {
      boolean png = n > 1 && a.get(1).equals("-p");
      int file = png ? 2 : 1;
      if (n > file + 1) throw new IOException("usage: screencap [-p] [FILE]");
      AdbSync.Location path = n > file ? location(a.get(file)) : null;
      byte[] pixels = Base64.getDecoder().decode(command("screencap -p"));
      if (!png && (path == null || !path.path().endsWith(".png"))) pixels = raw(pixels);
      if (path == null) return pixels;
      save(path, pixels);
      return new byte[0];
    }
    if (cmd.equals("uiautomator") && n >= 2 && a.get(1).equals("dump")) {
      boolean compressed = n > 2 && a.get(2).equals("--compressed");
      int file = compressed ? 3 : 2;
      if (n > file + 1) throw new IOException("usage: uiautomator dump [--compressed] [FILE]");
      String path = n > file ? a.get(file) : "/sdcard/window_dump.xml";
      if (path.startsWith("--")) throw new IOException("unsupported dump option");
      String xml = command(compressed ? "uiautomator dump --compressed" : "uiautomator dump");
      String status = "UI hierchary dumped to: " + path + "\n";
      if (path.equals("/dev/tty") || path.equals("-")) return (xml + status).getBytes(UTF_8);
      save(location(path), xml.getBytes(UTF_8));
      return status.getBytes(UTF_8);
    }
    if (cmd.equals("cat")) {
      return cat(a.subList(1, n), pipedIn ? stdin : null);
    }
    if (cmd.equals("settings")) {
      int opIdx = n >= 3 && a.get(1).equals("--user") ? 3 : 1;
      boolean rotates = n >= opIdx + 3 && a.get(opIdx + 1).equals("system")
          && a.get(opIdx + 2).matches("user_rotation|accelerometer_rotation") && !a.get(opIdx).equals("get");
      if (control == null) {
        String result = DeviceSettings.shell(app.vm, a);
        if (rotates && app.vm.instrumentation == null) turn(); // a served tab's shell, not a test's
        return result.getBytes(UTF_8);
      }
      String result = command(quoteCommand(a));
      if (rotates) turn();
      return (n > opIdx && a.get(opIdx).equals("get") ? result + "\n" : result).getBytes(UTF_8);
    }
    if (cmd.equals("perfetto")) return perfetto(a.subList(1, n), stdin);
    if (cmd.equals("atrace")) return atrace(a.subList(1, n));
    byte[] tool = new AdbTools(this, app).run(a, pipedIn ? stdin : null);
    return tool != null ? tool : text(a).getBytes(UTF_8);
  }

  private byte[] cat(List<String> files, InputStream stdin) throws IOException {
    if (files.isEmpty() || (files.size() == 1 && files.get(0).equals("-"))) {
      if (stdin == null) throw new IOException("usage: cat FILE...");
      byte[] data = stdin.readNBytes(MAX_PIPE + 1);
      if (data.length > MAX_PIPE) throw new IOException("expected file up to 8 MiB");
      return data;
    }
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    for (String f : files) {
      String norm = AdbTools.normalize(f);
      byte[] proc = jobs().proc(app.vm, norm);
      if (proc != null) {
        out.write(proc);
        continue;
      }
      if (norm.equals("/proc") || norm.startsWith("/proc/"))
        throw new AdbTools.Exit(1, "cat: " + f + ": No such file or directory");
      AdbSync.Location path = location(f);
      GuestFiles.Info info = path.info();
      if (info == null || info.folder() || info.size() > MAX_PIPE) throw new IOException("expected file up to 8 MiB");
      try (InputStream in = path.open()) {
        byte[] data = in.readNBytes(MAX_PIPE);
        if (out.size() + data.length > MAX_PIPE) throw new IOException("expected file up to 8 MiB");
        out.write(data);
      }
    }
    return out.toByteArray();
  }

  /** Captures a display frame for {@code screenrecord}; returns a black frame if no activity is shown. */
  BufferedImage captureImage() throws IOException {
    syncVm();
    byte[] png;
    try {
      png = Base64.getDecoder().decode(command("screencap -p"));
    } catch (IOException noActivity) {
      if (noActivity.getMessage() != null && noActivity.getMessage().contains("no activity")) {
        return new BufferedImage(Math.max(16, app.width), Math.max(16, app.height), BufferedImage.TYPE_INT_RGB);
      }
      throw noActivity;
    }
    try (var stream = new javax.imageio.stream.MemoryCacheImageInputStream(new ByteArrayInputStream(png))) {
      var readers = javax.imageio.ImageIO.getImageReadersByFormatName("png");
      if (!readers.hasNext()) throw new IOException("no PNG reader");
      var reader = readers.next();
      try {
        reader.setInput(stream);
        return reader.read(0);
      } finally { reader.dispose(); }
    }
  }

  void writeRedirect(String target, byte[] data, boolean append) throws IOException {
    if (target.equals("/dev/null")) return;
    AdbSync.Location loc = location(target);
    GuestFiles.Info info = loc.info();
    if (info != null && info.folder()) throw new IOException(target + ": Is a directory");
    byte[] combined = data;
    if (append && info != null) {
      try (InputStream in = loc.open()) {
        byte[] prev = in.readNBytes(MAX_PIPE);
        combined = new byte[prev.length + data.length];
        System.arraycopy(prev, 0, combined, 0, prev.length);
        System.arraycopy(data, 0, combined, prev.length, data.length);
      }
    }
    save(loc, combined);
  }

  // With auto-rotate off, user_rotation is how the display stands. With it on the sensor says, and nothing turns here.
  // A test's own shell only writes the row: UiAutomation's setRotation is how a test turns the display.
  private void turn() throws IOException {
    if (!setting("accelerometer_rotation").equals("0")) return;
    String to = setting("user_rotation");
    if (to.matches("[0-3]")) command("rotate " + Integer.parseInt(to) * 90);
  }

  private String setting(String name) throws IOException {
    return control == null ? DeviceSettings.shell(app.vm, List.of("settings", "get", "system", name)).strip() : command("settings get system " + name);
  }

  // Same 16-byte header as the default engine. Decode only the PNG rendered by this VM.
  static byte[] raw(byte[] png) throws IOException {
    try (var stream = new javax.imageio.stream.MemoryCacheImageInputStream(new ByteArrayInputStream(png))) {
      var readers = javax.imageio.ImageIO.getImageReadersByFormatName("png");
      if (!readers.hasNext()) throw new IOException("no PNG reader");
      var reader = readers.next();
      java.awt.image.BufferedImage image;
      try {
        reader.setInput(stream);
        image = reader.read(0);
      } finally { reader.dispose(); }
      int w = image.getWidth(), h = image.getHeight();
      var bytes = java.nio.ByteBuffer.allocate(16 + 4 * w * h).order(java.nio.ByteOrder.LITTLE_ENDIAN);
      bytes.putInt(w).putInt(h).putInt(1).putInt(0);
      int[] row = new int[w];
      for (int y = 0; y < h; y++) {
        image.getRGB(0, y, w, 1, row, 0, w);
        for (int argb : row)
          bytes.put((byte) (argb >> 16)).put((byte) (argb >> 8)).put((byte) argb).put((byte) (argb >>> 24));
      }
      return bytes.array();
    }
  }

  AdbSync.Location location(String path) throws IOException {
    return AdbSync.resolve(vm(), path, transport);
  }

  /** Whether a path is in one of adb's stores, which hold all the files there are here. */
  boolean stored(String path) {
    try { location(path); }
    catch (IOException outside) { return false; }
    return true;
  }

  private void save(AdbSync.Location path, byte[] data) throws IOException {
    saveStream(path, new ByteArrayInputStream(data));
  }

  void saveStream(AdbSync.Location path, InputStream data) throws IOException {
    String p = path.path();
    int slash = p.lastIndexOf('/');
    if (slash > 0) path.files().create(p.substring(0, slash), true, true);
    try (OutputStream out = path.create()) { data.transferTo(out); }
    if (path.files() == vm().storage) path.files().setAttr(p, "apksim.pushed", new byte[]{1});
  }

  private byte[] perfetto(List<String> opts, InputStream stdin) throws IOException {
    List<String> a = new ArrayList<>(opts);
    String outPath = null;
    String configPath = null;
    long durationMs = -1;
    boolean samples = false;
    long sampleMs = 5L;
    for (int i = 0; i < a.size(); i++) {
      String o = a.get(i);
      if (o.startsWith("--") && o.indexOf('=') > 0) {
        a.set(i, o.substring(0, o.indexOf('=')));
        a.add(i + 1, o.substring(o.indexOf('=') + 1));
        o = a.get(i);
      }
      switch (o) {
        case "-o", "--out" -> outPath = i + 1 < a.size() ? a.get(++i) : null;
        case "-c", "--config" -> configPath = i + 1 < a.size() ? a.get(++i) : null;
        case "-t", "--time" -> {
          String raw = i + 1 < a.size() ? a.get(++i) : "";
          durationMs = parseDurationMs(raw);
          if (durationMs < 0) throw new IOException("perfetto: invalid duration: " + raw);
        }
        case "--samples" -> {
          samples = true;
          if (i + 1 < a.size() && a.get(i + 1).matches("[0-9]+")) sampleMs = Long.parseLong(a.get(++i));
        }
        case "-b", "--buffer", "-s", "--size", "--app", "--attach", "--detach", "--dropbox", "--upload", "--query" -> {
          if (i + 1 < a.size()) i++;
        }
        case "--txt", "-d", "--background", "--background-wait", "--stop", "--is-detached", "--reset-guardrails", "--save-for-bugreport" -> {}
        case "-h", "--help" -> {
          return "Usage: perfetto [-t DURATION] [-c CONFIG [--txt]] [-o FILE|-] [--samples [MS]] [CATEGORIES...]\n".getBytes(UTF_8);
        }
        default -> {}
      }
    }
    if (configPath != null && durationMs < 0) {
      byte[] cfgBytes = null;
      if (configPath.equals("-")) {
        if (stdin != null) cfgBytes = readStdinUpTo(stdin, 1 << 20);
      } else {
        AdbSync.Location loc = location(configPath);
        if (loc.info() != null && !loc.info().folder()) {
          try (InputStream in = loc.open()) { cfgBytes = in.readNBytes(1 << 20); }
        }
      }
      if (cfgBytes != null && cfgBytes.length > 0) {
        long parsed = parsePerfettoConfigDurationMs(cfgBytes);
        if (parsed > 0) durationMs = parsed;
      }
    }
    if (durationMs <= 0) durationMs = 10_000L;
    if (outPath == null) outPath = "/data/misc/perfetto-traces/trace.perfetto-trace";
    boolean toStdout = outPath.equals("-");
    AdbSync.Location outLoc = toStdout ? null : location(outPath);
    if (app.vm.threads.isMain()) throw new IOException("perfetto: cannot run on the app's main thread");
    String started = ArtTracer.start(app.vm, null, samples, sampleMs);
    if (started.startsWith("error:")) throw new IOException("perfetto: " + started);
    long end = System.nanoTime() + durationMs * 1_000_000L;
    try {
      while (System.nanoTime() < end && !closed) {
        try { Thread.sleep(25); }
        catch (InterruptedException e) { Thread.currentThread().interrupt(); break; }
      }
    } finally {
      byte[] bytes = ArtTracer.stopToBytes();
      if (toStdout) return bytes;
      save(outLoc, bytes);
    }
    return ("trace saved to " + outPath + " (" + outLoc.info().size() + " bytes)\n").getBytes(UTF_8);
  }

  private byte[] atrace(List<String> opts) throws IOException {
    boolean asyncStart = false, asyncStop = false, asyncDump = false;
    long durationMs = 5_000L;
    String outPath = null;
    for (int i = 0; i < opts.size(); i++) {
      String o = opts.get(i);
      switch (o) {
        case "--async_start" -> asyncStart = true;
        case "--async_stop" -> asyncStop = true;
        case "--async_dump" -> asyncDump = true;
        case "-t" -> { if (i + 1 < opts.size()) durationMs = Math.max(100L, Long.parseLong(opts.get(++i)) * 1000L); }
        case "-o" -> { if (i + 1 < opts.size()) outPath = opts.get(++i); }
        case "-b", "-a", "-k" -> { if (i + 1 < opts.size()) i++; }
        case "--list_categories" -> {
          return "  app - Application\n  gfx - Graphics\n  view - View System\n  input - Input\n  am - Activity Manager\n  wm - Window Manager\n".getBytes(UTF_8);
        }
        default -> {}
      }
    }
    AdbSync.Location outLoc = outPath == null ? null : location(outPath);
    if (asyncStart) {
      String r = ArtTracer.start(app.vm, null, false, 5L);
      if (r.startsWith("error:")) throw new IOException(r);
      return (r + "\n").getBytes(UTF_8);
    }
    if (asyncStop || asyncDump) {
      byte[] bytes = ArtTracer.stopToBytes();
      if (outLoc != null) {
        save(outLoc, bytes);
        return ("trace saved to " + outPath + " (" + bytes.length + " bytes)\n").getBytes(UTF_8);
      }
      return bytes;
    }
    String started = ArtTracer.start(app.vm, null, false, 5L);
    if (started.startsWith("error:")) throw new IOException(started);
    long end = System.nanoTime() + durationMs * 1_000_000L;
    while (System.nanoTime() < end && !closed) {
      try { Thread.sleep(25); }
      catch (InterruptedException e) { Thread.currentThread().interrupt(); break; }
    }
    byte[] bytes = ArtTracer.stopToBytes();
    if (outLoc != null) {
      save(outLoc, bytes);
      return ("trace saved to " + outPath + " (" + bytes.length + " bytes)\n").getBytes(UTF_8);
    }
    return bytes;
  }

  private static byte[] readStdinUpTo(InputStream in, int maxBytes) throws IOException {
    ByteArrayOutputStream out = new ByteArrayOutputStream(256);
    byte[] buf = new byte[4096];
    try {
      int n;
      while (out.size() < maxBytes && (n = in.read(buf, 0, Math.min(buf.length, maxBytes - out.size()))) > 0) {
        out.write(buf, 0, n);
      }
    } catch (EOFException ignored) {}
    return out.toByteArray();
  }

  private static long parseDurationMs(String raw) {
    if (raw == null || raw.isEmpty()) return -1;
    try {
      if (raw.endsWith("ms")) return Long.parseLong(raw.substring(0, raw.length() - 2));
      if (raw.endsWith("s")) return Long.parseLong(raw.substring(0, raw.length() - 1)) * 1000L;
      if (raw.endsWith("m")) return Long.parseLong(raw.substring(0, raw.length() - 1)) * 60_000L;
      if (raw.endsWith("h")) return Long.parseLong(raw.substring(0, raw.length() - 1)) * 3_600_000L;
      return Long.parseLong(raw) * 1000L;
    } catch (NumberFormatException e) {
      return -1;
    }
  }

  private static long parsePerfettoConfigDurationMs(byte[] bytes) {
    String text = new String(bytes, UTF_8);
    java.util.regex.Matcher m = java.util.regex.Pattern.compile("duration_ms\\s*:\\s*([0-9]+)").matcher(text);
    if (m.find()) {
      try { return Long.parseLong(m.group(1)); } catch (NumberFormatException ignored) {}
    }
    // Binary TraceConfig field 2 (duration_ms, varint)
    int pos = 0;
    while (pos < bytes.length) {
      long tag = 0; int shift = 0;
      while (pos < bytes.length) {
        int b = bytes[pos++] & 0xff;
        tag |= (long) (b & 0x7f) << shift;
        if ((b & 0x80) == 0) break;
        shift += 7;
      }
      int field = (int) (tag >>> 3), wt = (int) (tag & 7);
      if (wt == 0) {
        long v = 0; shift = 0;
        while (pos < bytes.length) {
          int b = bytes[pos++] & 0xff;
          v |= (long) (b & 0x7f) << shift;
          if ((b & 0x80) == 0) break;
          shift += 7;
        }
        if (field == 2) return v;
      } else if (wt == 1) pos += 8;
      else if (wt == 2) {
        long len = 0; shift = 0;
        while (pos < bytes.length) {
          int b = bytes[pos++] & 0xff;
          len |= (long) (b & 0x7f) << shift;
          if ((b & 0x80) == 0) break;
          shift += 7;
        }
        pos += (int) len;
      } else if (wt == 5) pos += 4;
      else break;
    }
    return -1;
  }

  private String text(List<String> a) throws IOException {
    int n = a.size();
    String verb = n > 1 ? a.get(1) : "";
    String args = n > 2 ? String.join(" ", a.subList(2, n)) : "";
    switch (a.get(0)) {
      case "apksim" -> {
        // No command with a host path, and no implicit access to future control verbs.
        switch (verb) {
          case "camera" -> {
            String trimmed = args.trim();
            String[] toks = trimmed.isEmpty() ? new String[0] : trimmed.split("\\s+", 2);
            if (toks.length > 0 && toks[0].equals("image")) {
              if (!Camera.enabled(app.vm)) return Camera.of(app.vm).command(trimmed) + "\n";
              String path = toks.length > 1 ? toks[1].trim() : "";
              if (path.isEmpty()) return "error: usage: camera image PATH\n";
              try (InputStream in = control == null ? app.vm.storage.contents(path) : location(path).open()) {
                return Camera.of(app.vm).image(path, in) + "\n";
              } catch (IOException e) {
                return "error: cannot read an image from " + path + "\n";
              }
            }
            return Camera.of(app.vm).command(trimmed) + "\n";
          }
          case "network" -> { return dispatch(String.join(" ", a.subList(1, n))) + "\n"; }
          case "mic" -> {
            String trimmed = args.trim();
            String[] toks = trimmed.isEmpty() ? new String[0] : trimmed.split("\\s+", 2);
            if (toks.length > 0 && toks[0].equals("file")) {
              String path = toks.length > 1 ? toks[1].trim() : "";
              if (path.isEmpty()) return "error: usage: mic file PATH\n";
              try (InputStream in = control == null ? app.vm.storage.contents(path) : location(path).open()) {
                String err = Microphone.of(app.vm).file(path, in);
                return (err != null ? err : Microphone.of(app.vm).command("")) + "\n";
              } catch (IOException e) {
                return "error: " + path + ": " + e.getMessage() + "\n";
              }
            }
            return Microphone.of(app.vm).command(trimmed) + "\n";
          }
          case "ui" -> {
            String trimmed = args.trim();
            String[] toks = trimmed.isEmpty() ? new String[0] : trimmed.split("\\s+");
            if (toks.length > 0 && toks[0].equals("tree")) {
              for (int i = 1; i < toks.length; i++) {
                String tok = toks[i];
                if (!tok.isEmpty() && !tok.equals("all") && !tok.startsWith("since="))
                  throw new IOException("adb ui tree does not accept host file paths");
              }
            }
            return command("ui" + (trimmed.isEmpty() ? "" : " " + trimmed)) + "\n";
          }
          case "trace" -> {
            String trimmed = args.trim();
            if (!trimmed.isEmpty() && !trimmed.equals("status"))
              throw new IOException("use `adb shell perfetto` or `adb shell atrace` to record traces over adb");
            return command("trace status") + "\n";
          }
          case "rec" -> {
            String trimmed = args.trim();
            String[] toks = trimmed.isEmpty() ? new String[0] : trimmed.split("\\s+");
            if (toks.length > 0 && toks[0].equals("save"))
              throw new IOException("adb rec does not accept host save paths");
            return command("rec" + (trimmed.isEmpty() ? "" : " " + trimmed)) + "\n";
          }
          case "ping", "quit", "device", "fold", "bars", "sysfs", "skin", "touchmode", "window", "ambient",
              "sensor", "thermal", "bluetooth", "biometrics", "ble", "health", "location", "locale", "timezone", "rotate", "appearance", "fontscale", "config", "display", "frames", "fps", "renderer", "settle", "type64", "package", "stats", "activity", "stack", "nodes", "viewtree", "insets", "redraw",
              "tap", "tap-text", "swipe", "drag", "touch", "pinch", "wheel", "hover", "key", "type",
              "keyboard", "permission", "back", "backgesture", "home", "resume", "lock", "unlock", "recreate", "process-death",
              "open", "logcat", "clipboard", "memory", "windows", "tasks", "a11y", "alarms", "clear-text", "paste" -> { return command(String.join(" ", a.subList(1, n))) + "\n"; }
          case "plugin" -> { // one that runs in the guest (--plugin with art=dex)
            if (app.guestPlugins == null) throw new IOException("unsupported adb control command");
            return command(String.join(" ", a.subList(1, n))) + "\n";
          }
          case "pick" -> { // of the device's files only: `pick` itself also lends the app one of the Mac's
            return command(("pick-device " + String.join(" ", a.subList(2, n))).strip()) + "\n";
          }
          default -> throw new IOException("unsupported adb control command");
        }
      }
      case "getprop" -> {
        if (n > 3) break;
        Map<String, String> props = defaultProps();
        props.putAll(app.vm.framework.context.buildProperties);
        props.putAll(ArtProps.of(app.vm).all());
        if (n > 1) {
          String value = props.getOrDefault(verb, "");
          return (value.isEmpty() ? args : value) + "\n";
        }
        StringBuilder out = new StringBuilder();
        props.forEach((key, value) -> out.append("[").append(key).append("]: [").append(value).append("]\n"));
        return out.toString();
      }
      case "setprop" -> {
        if (n != 3) break;
        try { ArtProps.of(app.vm).set(app.vm, a.get(1), a.get(2), defaultProps()); }
        catch (IllegalArgumentException e) { throw new IOException(e.getMessage()); }
        return "";
      }
      case "svc", "cmd" -> {
        if (a.get(0).equals("cmd") && n == 4 && verb.equals("alarm") && a.get(2).equals("set-timezone")) {
          if (!a.get(3).matches("[A-Za-z0-9_+./-]+")) throw new IOException("invalid time zone");
          command("timezone " + a.get(3));
          return "";
        }
        // Only fixed translations. Never pass arbitrary shell text to the control channel.
        String request = switch (String.join(" ", a)) {
          case "cmd connectivity airplane-mode enable" -> "network offline";
          case "cmd connectivity airplane-mode disable" -> "network airplane-off";
          case "cmd uimode night yes" -> "appearance dark";
          case "cmd uimode night no" -> "appearance light";
          case "svc wifi enable", "cmd wifi set-wifi-enabled enabled" -> "network wifi on";
          case "svc wifi disable", "cmd wifi set-wifi-enabled disabled" -> "network wifi off";
          case "svc data enable", "cmd phone data enable" -> "network cellular on";
          case "svc data disable", "cmd phone data disable" -> "network cellular off";
          case "svc bluetooth enable", "cmd bluetooth_manager enable" -> "bluetooth on";
          case "svc bluetooth disable", "cmd bluetooth_manager disable" -> "bluetooth off";
          case "cmd wifi status" -> "network wifi";
          default -> throw new IOException("unsupported service command");
        };
        String answer = command(request);
        return request.equals("network wifi") ? answer + "\n" : "";
      }
      case "appwidget" -> {
        if (verb.equals("grantbind")) return "";
      }
      case "pm" -> {
        if (verb.equals("query-activities") || verb.equals("resolve-activity")) return new AdbTools(this, app).activities(a);
        if (verb.equals("set-app-links") && AppLinks.set(app.vm, a)) return "";
        if (verb.equals("list") && n >= 3 && a.get(2).equals("instrumentation"))
          return AdbTests.of(app.vm).list(a.subList(3, n));
        if (verb.equals("grant") || verb.equals("revoke") || verb.equals("path")) {
          int i = 2;
          if (n >= 4 && a.get(2).equals("--user") && a.get(3).matches("0|current")) i += 2;
          if (verb.equals("path")) {
            if (n != i + 1) break;
            if (a.get(i).equals(pkg)) {
              StringBuilder paths = new StringBuilder();
              for (Resources.Source apk : app.vm.resources.installed()) paths.append("package:").append(apk.path()).append('\n');
              return paths.toString();
            }
            if (a.get(i).equals(AdbTests.of(app.vm).packageName())) return "package:/data/app/" + a.get(i) + "/base.apk\n";
            throw new IOException("unknown package");
          }
          if (n != i + 2 || !a.get(i).equals(pkg) || !a.get(i + 1).matches("[A-Za-z0-9_.]+")) break;
          String permission = a.get(i + 1);
          Permissions permissions = app.context.permissions;
          // UiAutomation can simulate a lost install-time permission (e.g. pre-31 Bluetooth).
          // External adb and the control channel can still change only declared runtime grants.
          if (control == null && app.vm.instrumentation != null && permissions.declared(permission)
              && Objects.equals(Permissions.level(permission), Permissions.NORMAL))
            permissions.automate(permission, verb.equals("grant"));
          else command("permission " + verb + " " + permission);
          return "";
        }
        if (n == 3 && verb.equals("list") && args.equals("features")) {
          StringBuilder out = new StringBuilder();
          for (String feature : new TreeSet<>(Packages.features(app.vm))) out.append("feature:").append(feature).append('\n');
          return out.toString();
        }
        if (verb.equals("list") && n >= 3 && a.get(2).equals("packages")) {
          boolean file = false;
          String filter = "";
          for (int i = 3; i < n; i++) {
            String item = a.get(i);
            if (item.equals("--user") && i + 1 < n && a.get(i + 1).equals("0")) { i++; continue; }
            if (item.equals("-f")) file = true;
            else if (item.equals("-3")) continue;
            else if (item.startsWith("-") || !filter.isEmpty()) throw new IOException("unsupported pm option");
            else filter = item;
          }
          String answer = pkg.contains(filter) ? "package:" + (file ? app.context.sourceDir() + "=" : "") + pkg + "\n" : "";
          String test = AdbTests.of(app.vm).packageName();
          if (test != null && test.contains(filter)) answer += "package:" + (file ? "/data/app/" + test + "/base.apk=" : "") + test + "\n";
          return answer;
        }
      }
      case "wm" -> {
        if (n == 2 && verb.equals("size")) return "Physical size: " + app.width + "x" + app.height + "\n";
        if (n == 2 && verb.equals("density")) return "Physical density: " + app.dpi + "\n";
      }
      case "input" -> {
        if (verb.equals("text") && n >= 3) command("type " + args.replace("%s", " "));
        else if (verb.equals("tap") || verb.equals("swipe")) command(verb + " " + args);
        else if (verb.equals("keyevent") && n == 3) {
          String name = args.matches("[0-9]+") ? Keys.keyCodeToString(Integer.parseInt(args)) : args;
          command(name.equals("HOME") || name.equals("KEYCODE_HOME") ? "home" : "key " + name);
        } else break;
        return "";
      }
      case "monkey" -> {
        if (!verb.equals("-p") || !a.get(n - 1).equals("1")
            || !(n == 4 || n == 6 && a.get(3).equals("-c") && a.get(4).equals("android.intent.category.LAUNCHER"))
            || !a.get(2).equals(pkg)) break;
        command("am start -n " + pkg);
        return "Events injected: 1\n";
      }
      case "am" -> {
        if (verb.equals("broadcast")) return broadcast(a.subList(2, n));
        if (verb.equals("force-stop") || verb.equals("kill") || verb.equals("kill-all") || verb.equals("stop-app")) {
          return forceStop(verb, a.subList(2, n));
        }
        if (verb.equals("start")) {
          String target = null, action = null, category = null;
          boolean scoped = false;
          for (int i = 2; i < n; i++) {
            String option = a.get(i);
            if (option.equals("-W")) continue;
            if (i == n - 1 && option.equals(pkg) && !scoped) {
              scoped = true;
              continue;
            }
            if (++i == n) throw new IOException("missing activity argument");
            String value = a.get(i);
            if (option.equals("-a") && action == null) action = value;
            else if (option.equals("-c") && category == null) category = value;
            else if (option.equals("-p") && value.equals(pkg) && !scoped) scoped = true;
            else if (option.equals("-d") && target == null) target = "am start -d " + value;
            else if (option.equals("-n") && target == null && value.contains("/")) target = "am start -n " + value;
            else throw new IOException("unsupported am start argument");
          }
          if (target == null && scoped) {
            if (action != null && !action.equals("android.intent.action.MAIN")
                || category != null && !category.equals("android.intent.category.LAUNCHER")) break;
            target = "am start -n " + pkg;
          } else if (target != null && target.startsWith("am start -d ")) {
            if (action != null && !action.equals("android.intent.action.VIEW")
                || category != null && !category.equals("android.intent.category.BROWSABLE")) break;
          } else if (target == null || action != null || category != null || scoped) break;
          String activity = command(target);
          return "Starting: " + target + "\nStatus: ok\nActivity: " + pkg + "/" + activity + "\n";
        }
      }
      case "dumpsys" -> {
        // The default process's only, as on the default engine; `apksim jobs` lists every process's.
        if (verb.equals("jobscheduler") && n == 2) return Jobs.of(app.vm).dumpsys();
        if (verb.equals("alarm") && n == 2) return GuestAlarms.of(app.vm).dumpsys();
        if (verb.equals("bluetooth_manager") && n == 2) return command("bluetooth") + "\n";
        if (verb.equals("display") && n == 2) return new AdbTools(this, app).display();
        if (verb.equals("meminfo") || verb.equals("gfxinfo")) {
          List<String> options = new ArrayList<>(a.subList(2, n));
          boolean frames = verb.equals("gfxinfo"), reset = options.remove("reset") && frames;
          options.remove("framestats");
          options.removeIf(option -> option.startsWith("-"));
          for (String name : options) if (!name.equals(pkg) && !name.equals(Integer.toString(Processes.pid()))) return "No process found for: " + name + "\n";
          if (!frames) return new AdbTools(this, app).memory();
          return control == null ? AdbTools.graphics(app, reset) : command(reset ? "gfxinfo reset" : "gfxinfo") + "\n";
        }
        boolean window = verb.equals("window") && (n == 2 || args.equals("windows"));
        if (window || verb.equals("activity") && (n == 2 || args.equals("activities") || args.equals("top"))) {
          // Instrumentation can inspect the window manager before launching its first activity.
          String activity = dispatch("activity");
          if (activity.equals("error: no activity") || activity.equals("none"))
            return window ? "mCurrentFocus=null\n" : "mResumedActivity: null\n";
          if (activity.startsWith("error:")) throw new IOException(activity.substring(6).strip());
          return (window ? "mCurrentFocus=Window{u0 " : "mResumedActivity: ActivityRecord{u0 ") + pkg + "/" + activity + "}\n";
        }
        if (verb.equals("package") && args.equals(pkg) && app.manifest != null)
          return "Package [" + pkg + "]\n  versionCode=" + app.manifest.longVersionCode()
              + " targetSdk=" + app.manifest.targetSdk() + "\n  versionName=" + app.manifest.versionName() + "\n";
      }
      case "touch" -> {
        if (n < 2) break;
        for (String name : a.subList(1, n)) {
          AdbSync.Location path = location(name);
          if (!path.files().create(path.path(), false) && !path.files().modified(path.path(), System.currentTimeMillis()))
            throw new IOException("cannot touch file");
        }
        return "";
      }
      case "ls" -> {
        boolean all = n == 3 && (verb.equals("-a") || verb.equals("-A"));
        if (!all && n != 2) break;
        String[] names = location(a.get(n - 1)).children();
        if (names == null) throw new IOException("not a directory");
        StringBuilder out = new StringBuilder(verb.equals("-a") ? ".\n..\n" : "");
        for (String name : names) if (all || !name.startsWith(".")) out.append(name).append('\n');
        return out.toString();
      }
      case "mkdir" -> {
        boolean parents = n == 3 && verb.equals("-p");
        if (!parents && n != 2) break;
        AdbSync.Location path = location(a.get(n - 1));
        if (!path.mkdir(parents)) {
          GuestFiles.Info info = path.info();
          if (!parents || info == null || !info.folder()) throw new IOException("cannot create directory");
        }
        return "";
      }
      case "rm" -> {
        boolean force = n >= 3 && verb.equals("-f");
        int startIdx = force ? 2 : 1;
        if (n <= startIdx) break;
        for (int i = startIdx; i < n; i++) {
          AdbSync.Location path = location(a.get(i));
          GuestFiles.Info info = path.info();
          if (force && info == null) continue;
          if (info == null || info.folder() || !path.remove()) throw new IOException("cannot remove file");
        }
        return "";
      }
      case "logcat" -> { return GuestLog.of(app.vm).shell(a.subList(1, n)); }
    }
    throw new IOException("unsupported shell command or arguments: " + a.get(0));
  }

  private String forceStop(String op, List<String> args) throws IOException {
    int i = 0;
    if (args.size() >= 2 && args.get(0).equals("--user")) {
      if (!Set.of("0", "current", "all").contains(args.get(1))) throw new IOException("unknown user");
      i = 2;
    }
    List<String> rest = args.subList(i, args.size());
    if (!op.equals("kill-all") && rest.size() != 1) throw new IOException("usage: am " + op + " [--user USER] PACKAGE");
    boolean isApp = op.equals("kill-all") || rest.get(0).equals(pkg);
    if (!isApp) return "";
    if (!op.equals("force-stop")) {
      return "apksim: " + op + " is not supported: the app is this process (quit it with `adb shell apksim quit`)\n";
    }
    if (app.stopped) return "";
    if (control == null)
      throw new AdbTools.Exit(1, "apksim: force-stop is not supported here (only adb restarts it)");
    command("force-stop");
    syncVm();
    return "";
  }

  private String broadcast(List<String> args) throws IOException {
    Intents intent = new Intents();
    try {
      Iterator<String> words = args.iterator();
      while (words.hasNext()) {
        String option = words.next(), value = words.next();
        switch (option) {
          case "-a" -> intent.action = value;
          case "-p" -> intent.packageName = value;
          case "-n" -> {
            intent.component = Component.parse(value);
            if (intent.component == null) throw new IOException("invalid broadcast component");
          }
          case "-d" -> intent.data = new GuestUri(value);
          case "-t" -> intent.mimeType = value;
          case "-c" -> {
            if (intent.categories == null) intent.categories = new LinkedHashSet<>();
            intent.categories.add(value);
          }
          case "--user" -> {
            if (!Set.of("0", "current", "all").contains(value)) throw new IOException("unknown user");
          }
          case "--es" -> intent.extras().values.put(value, words.next());
          case "--ei" -> intent.extras().values.put(value, Integer.decode(words.next()));
          case "--el" -> intent.extras().values.put(value, Long.decode(words.next()));
          case "--ef" -> intent.extras().values.put(value, Float.valueOf(words.next()));
          case "--ez" -> intent.extras().values.put(value, Boolean.valueOf(words.next()));
          default -> throw new IOException("unsupported am broadcast option: " + option);
        }
      }
    } catch (NoSuchElementException | NumberFormatException e) {
      throw new IOException("missing or invalid broadcast argument");
    }
    if (intent.action == null && intent.component == null) throw new IOException("expected broadcast action or component");

    // UiAutomation can run on main. Pump the guest queue there so onReceive and finish can return a result.
    boolean main = app.vm.threads.isMain();
    if (main && app.loopers.held()) throw new IOException("main looper is paused");
    CompletableFuture<String> result = new CompletableFuture<>();
    Runnable send = () -> {
      try { Broadcasts.of(app.vm).shell(Intents.peer(intent), result); }
      catch (RuntimeException e) { result.completeExceptionally(e); }
    };
    if (main) send.run();
    else app.loopers.postMain(send);
    long end = System.nanoTime() + TimeUnit.SECONDS.toNanos(10);
    try {
      while (main && !result.isDone() && System.nanoTime() < end) {
        if (!app.loopers.dispatch(app.now())) Thread.sleep(1);
      }
      return "Broadcast completed: " + result.get(Math.max(0, end - System.nanoTime()), TimeUnit.NANOSECONDS) + "\n";
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new IOException("broadcast interrupted", e);
    } catch (ExecutionException | TimeoutException e) {
      throw new IOException("broadcast failed", e);
    }
  }

  private Map<String, String> defaultProps() {
    String device = "apksim_" + app.profile.kind();
    Map<String, String> props = new TreeMap<>(Map.of("ro.product.name", "apksim", "ro.product.model", device,
        "ro.product.device", device, "ro.build.version.sdk", Integer.toString(ArtManifest.DEVICE_SDK),
        "ro.build.version.release", "17", "ro.product.cpu.abi", "arm64-v8a", "ro.product.cpu.abilist", "arm64-v8a",
        "ro.product.cpu.abilist64", "arm64-v8a", "ro.sf.lcd_density", Integer.toString(app.dpi), "sys.boot_completed", "1"));
    // The shell sees a simulated serial even when apps have no serial permission.
    props.put("ro.serialno", "apksim-" + Processes.pid());
    props.put("ro.boot.serialno", props.get("ro.serialno"));
    props.put("ro.build.display.id", "ART");
    props.put("apksim.package", pkg);
    for (String key : List.of("ro.product.locale", "persist.sys.locale")) props.put(key, ArtProps.of(app.vm).get(app.vm, key));
    return props;
  }

  // Called only on the guest main thread, as control requests.
  static String view(Framework app, String uri) { return view(app, uri, false); }

  static String view(Framework app, String uri, boolean restart) {
    if (uri.isBlank() || uri.matches(".*\\s.*") || new GuestUri(uri).scheme() == null) return "error: invalid URI";
    Vm.Obj link = Intents.link(new GuestUri(uri));
    Intents.of(link).packageName = app.context.pkg;
    Intents.of(link).categories = new LinkedHashSet<>(Set.of("android.intent.category.BROWSABLE"));
    var found = Packages.resolve(app.vm, link, ArtManifest.Kind.ACTIVITY, 0x10000);
    if (found.isEmpty()) return "error: no activity takes this link";
    return launch(app, found.get(0).info(), link, false, restart);
  }

  static String start(Framework app, String component) {
    String pkg = app.context.pkg;
    boolean launcher = component.equals(pkg);
    if (app.manifest == null || !launcher && !component.startsWith(pkg + "/")) return "error: unknown package";
    ArtManifest.Info info;
    if (launcher) {
      Intents wanted = new Intents();
      wanted.action = "android.intent.action.MAIN";
      wanted.categories = Set.of("android.intent.category.LAUNCHER");
      wanted.packageName = pkg;
      var found = Packages.resolve(app.vm, Intents.peer(wanted), ArtManifest.Kind.ACTIVITY, 0);
      if (found.isEmpty()) return "error: no launcher activity";
      info = found.get(0).info();
    } else {
      String name = component.substring(pkg.length() + 1);
      if (name.startsWith(".")) name = pkg + name;
      info = app.manifest.component(false, name);
    }
    if (info == null) return "error: activity unavailable";
    Vm.Obj intent = launcher ? Intents.launcher(info.name(), pkg) : Intents.explicit(pkg, info.name());
    return launch(app, info, intent, launcher, false);
  }

  private static String launch(Framework app, ArtManifest.Info info, Vm.Obj intent, boolean launcher, boolean restart) {
    Packages packages = Packages.of(app.vm);
    if (!info.exported() || !packages.enabled(info)
        || info.attribute("permission") != null || app.manifest.appInfo().attribute("permission") != null)
      return "error: activity unavailable";
    // Pin the checked alias or activity before onResume can change which filter wins.
    Intents request = Intents.of(intent);
    if (request.component == null) request.component = new Component(app.context.pkg, info.name());
    request.flags = 0x10000000;
    if (restart || (app.stopped && app.stack.isEmpty())) {
      if (restart) app.clearForRestart();
      // As with Framework.launch, start the first activity synchronously. An
      // empty stack ends the main loop before it can dispatch a queued start.
      if (!packages.enabled(info)) return "error: activity unavailable";
      app.start(new Framework.Start(intent, info, -1, null), null, null, null);
      app.stopped = false;
      app.tick();
      return restart ? "ok" : (app.stack.isEmpty() ? info.name() : app.stack.peek().name());
    }
    app.stopped = false;
    if (app.behind.away) {
      app.behind.back();
      if (!packages.enabled(info)) return "error: activity unavailable";
    }
    // A tap on the same launcher icon resumes its task, including a screen above the root.
    Screen root = app.stack.peekLast();
    if (launcher && root != null && !root.finishing && request.filter().equals(Intents.of(root.launched).filter()))
      return app.stack.peek().name();
    Launches.start(app.vm, null, intent, -1);
    app.tick();
    // A finishing activity can end the main loop before another control request can be answered.
    return app.stack.isEmpty() ? info.name() : app.stack.peek().name();
  }

  static String capture(Framework app) throws IOException {
    app.tick();
    if (app.stack.isEmpty()) throw new IOException("no activity");
    var image = app.render();
    var bytes = new ByteArrayOutputStream();
    try (var out = new javax.imageio.stream.MemoryCacheImageOutputStream(bytes)) {
      if (!javax.imageio.ImageIO.write(image, "png", out)) throw new IOException("No PNG writer");
    } finally { Scratch.done(image); }
    return Base64.getEncoder().encodeToString(bytes.toByteArray());
  }

  static String dump(Framework app) { return dump(app, false); }

  static String dump(Framework app, boolean compressed) {
    app.tick();
    if (app.behind.away) return "error: app in background: home";
    StringBuilder xml = new StringBuilder("<?xml version='1.0' encoding='UTF-8' standalone='yes' ?><hierarchy rotation=\"").append(app.rotation).append("\">");
    int index = 0;
    for (Win window : app.windows.read()) index = widget(xml, window.root, index, compressed);
    return xml.append("</hierarchy>").toString();
  }

  // Virtual children and real views have different parents. Keep both trees in reading order.
  private static int widget(StringBuilder xml, Widget w, int index, boolean compressed) {
    if (w.visibility != 0 || compressed && w.accessibility == 4) return index;
    Object provider = AccessNodes.provider(w.vm, w.peer, w.accessibilityDelegate);
    boolean include = !compressed || w.included() || provider != null;
    if (include) {
      Vm.Obj info = (Vm.Obj) w.vm.call(w.peer, "createAccessibilityNodeInfo", "()" + AccessNodes.INFO);
      include = info != null && node(xml, w, provider, -1, index, info);
    }
    int child = include ? 0 : index;
    if (provider != null) {
      var seen = new HashSet<Integer>();
      seen.add(-1);
      child = virtual(xml, w, provider, -1, child, seen);
    }
    for (View v : w instanceof Group g ? g.order() : w.children) child = widget(xml, (Widget) v, child, compressed);
    if (include) xml.append("</node>");
    return include ? index + 1 : child;
  }

  private static int virtual(StringBuilder xml, Widget w, Object provider, int id, int index, Set<Integer> seen) {
    Vm.Obj info = (Vm.Obj) w.vm.call(provider, "createAccessibilityNodeInfo", "(I)" + AccessNodes.INFO, id);
    if (info == null) return index;
    boolean include = id != -1 && node(xml, w, provider, id, index, info);
    int child = include ? 0 : index;
    for (Object item : new ArrayList<>(AccessNodes.children(info)))
      if (item instanceof Integer next && seen.add(next)) child = virtual(xml, w, provider, next, child, seen);
    if (include) xml.append("</node>");
    return include ? index + 1 : child;
  }

  private static boolean node(StringBuilder xml, Widget w, Object provider, int id, int index, Vm.Obj info) {
    AccessNodes.Node n = AccessNodes.node(w.vm, w.peer, provider, id, info);
    if (!n.visible()) return false;
    var b = n.bounds();
    xml.append("<node");
    attr(xml, "index", index);
    attr(xml, "text", n.password() ? "" : n.text());
    attr(xml, "resource-id", n.resource());
    attr(xml, "class", Framework.text(Beans.value(info, "className", "Ljava/lang/CharSequence;")));
    attr(xml, "package", w.vm.framework.context.pkg);
    attr(xml, "content-desc", n.password() ? "" : n.description());
    attr(xml, "checkable", n.checkable());
    attr(xml, "checked", n.checked());
    attr(xml, "clickable", n.clickable());
    attr(xml, "enabled", n.enabled());
    attr(xml, "focusable", (int) Beans.value(info, "focusable", "I") != 0);
    attr(xml, "focused", n.focused());
    attr(xml, "scrollable", n.scrollable());
    attr(xml, "long-clickable", n.holds() || (int) Beans.value(info, "longClickable", "I") != 0);
    attr(xml, "password", n.password());
    attr(xml, "selected", n.selected());
    attr(xml, "bounds", "[" + b.x + "," + b.y + "][" + (b.x + b.width) + "," + (b.y + b.height) + "]");
    xml.append('>');
    return true;
  }

  private static void attr(StringBuilder xml, String key, Object value) {
    xml.append(' ').append(key).append("=\"");
    value.toString().codePoints().forEach(c -> {
      switch (c) {
        case '&' -> xml.append("&amp;");
        case '<' -> xml.append("&lt;");
        case '>' -> xml.append("&gt;");
        case '"' -> xml.append("&quot;");
        case '\n', '\r', '\t' -> xml.append("&#").append(c).append(';');
        default -> xml.appendCodePoint(c < 32 || c >= 0xd800 && c <= 0xdfff || c == 0xfffe || c == 0xffff ? 0xfffd : c);
      }
    });
    xml.append('"');
  }
}
