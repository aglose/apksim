package dev.apksim;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.List;
import java.util.function.BooleanSupplier;
import java.util.regex.Pattern;
import java.util.regex.PatternSyntaxException;

/** The small file tools scripts call through `adb shell`, as a device's toybox answers them, in the forms they use. */
final class ShellTools {
  record Result(int status, byte[] out) {}

  private final String cwd;
  private final boolean appStopped;
  private final BooleanSupplier gone;
  private final ByteArrayOutputStream out = new ByteArrayOutputStream();

  private ShellTools(String cwd, boolean appStopped, BooleanSupplier gone) {
    this.cwd = cwd;
    this.appStopped = appStopped;
    this.gone = gone;
  }

  /** GONE: nobody waits for the answer any more. */
  static Result run(String cmd, List<String> args, String cwd, boolean appStopped, BooleanSupplier gone) throws IOException {
    ShellTools t = new ShellTools(cwd, appStopped, gone);
    int status = switch (cmd) {
      case "stat" -> t.stat(args);
      case "mv" -> t.mv(args);
      case "head" -> t.head(args);
      case "grep" -> t.grep(args);
      case "printf" -> t.printf(args);
      case "kill" -> t.kill(args);
      default -> t.test(cmd, args);
    };
    return new Result(status, t.out.toByteArray());
  }

  private int say(int status, String message) {
    out.writeBytes((message + "\n").getBytes(StandardCharsets.UTF_8));
    return status;
  }

  private Path host(String file) throws IOException {
    return AdbShell.Paths.host(file, cwd);
  }

  /** The file, or null when there is none to read. */
  private InputStream read(String file) throws IOException {
    byte[] proc = ShellJobs.proc(AdbShell.Paths.normalize(file, cwd), appStopped);
    if (proc != null) return new java.io.ByteArrayInputStream(proc);
    Path p = host(file);
    return p == null || !Files.isRegularFile(p) ? null : new java.io.BufferedInputStream(Files.newInputStream(p));
  }

  private int test(String cmd, List<String> args) throws IOException {
    List<String> a = new ArrayList<>(args);
    if (cmd.equals("[") && (a.isEmpty() || !a.remove(a.size() - 1).equals("]"))) return say(2, "[: missing ]");
    boolean not = false;
    while (a.size() > 1 && a.get(0).equals("!")) {
      a.remove(0);
      not = !not;
    }
    Boolean r = switch (a.size()) {
      case 0 -> false;
      case 1 -> !a.get(0).isEmpty();
      case 2 -> unary(a.get(0), a.get(1));
      case 3 -> binary(a.get(0), a.get(1), a.get(2));
      default -> null;
    };
    if (r == null) return say(2, "apksim shell: " + cmd + ": not supported: " + String.join(" ", args));
    return r != not ? 0 : 1;
  }

  private Boolean unary(String op, String v) throws IOException {
    if (op.equals("-z")) return v.isEmpty();
    if (op.equals("-n")) return !v.isEmpty();
    if (!op.matches("-[edfsrwxLh]")) return null;
    if (v.isEmpty()) return false;
    String dev = AdbShell.Paths.normalize(v, cwd);
    Path p = host(v);
    boolean proc = ShellJobs.proc(dev, appStopped) != null;
    boolean dir = AdbShell.Paths.isDir(dev) || ShellJobs.isProcDir(dev, appStopped);
    return switch (op) {
      case "-d" -> dir;
      case "-f" -> proc || p != null && Files.isRegularFile(p);
      case "-s" -> dir || p != null && Files.exists(p) && Files.size(p) > 0;
      case "-L", "-h" -> p != null && Files.isSymbolicLink(p);
      case "-w" -> p != null && Files.isWritable(p);
      case "-x" -> dir || p != null && Files.isExecutable(p);
      default -> dir || proc || p != null && Files.exists(p);
    };
  }

  private static Boolean binary(String a, String op, String b) {
    if (op.equals("=") || op.equals("==")) return a.equals(b);
    if (op.equals("!=")) return !a.equals(b);
    if (!op.matches("-(eq|ne|lt|le|gt|ge)") || !a.matches("-?[0-9]{1,18}") || !b.matches("-?[0-9]{1,18}")) return null;
    int c = Long.compare(Long.parseLong(a), Long.parseLong(b));
    return switch (op) {
      case "-eq" -> c == 0;
      case "-ne" -> c != 0;
      case "-lt" -> c < 0;
      case "-le" -> c <= 0;
      case "-gt" -> c > 0;
      default -> c >= 0;
    };
  }

  // stat -c FORMAT FILE...: %s size, %n name, %Y modified, %F kind.
  private int stat(List<String> a) throws IOException {
    if (a.size() < 3 || !a.get(0).equals("-c")) return say(1, "apksim shell: stat -c FORMAT FILE... (%s %n %Y %F)");
    int status = 0;
    for (String f : a.subList(2, a.size())) {
      Path p = host(f);
      if (p == null || !Files.exists(p)) {
        status = say(1, "stat: '" + f + "': No such file or directory");
        continue;
      }
      boolean dir = Files.isDirectory(p);
      StringBuilder b = new StringBuilder();
      String format = a.get(1);
      for (int i = 0; i < format.length(); i++) {
        char c = format.charAt(i);
        if (c != '%' || ++i == format.length()) {
          b.append(c);
          continue;
        }
        switch (format.charAt(i)) {
          case 's' -> b.append(Files.size(p));
          case 'n' -> b.append(f);
          case 'Y' -> b.append(Files.getLastModifiedTime(p).toMillis() / 1000);
          case 'F' -> b.append(dir ? "directory" : "regular file");
          case '%' -> b.append('%');
          default -> {
            return say(1, "apksim shell: stat: %" + format.charAt(i) + " is not supported");
          }
        }
      }
      say(0, b.toString());
    }
    return status;
  }

  private int mv(List<String> args) throws IOException {
    List<String> a = new ArrayList<>(args);
    a.removeIf(o -> o.equals("-f") || o.equals("--"));
    if (a.size() != 2 || a.get(0).startsWith("-")) return say(1, "apksim shell: mv [-f] FROM TO");
    Path from = host(a.get(0));
    Path to = host(a.get(1));
    if (from == null || !Files.exists(from)) return say(1, "mv: bad '" + a.get(0) + "': No such file or directory");
    if (AdbShell.Paths.isMountRoot(AdbShell.Paths.normalize(a.get(0), cwd))) return say(1, "mv: " + a.get(0) + ": Device or resource busy");
    if (to != null && Files.isDirectory(to)) to = to.resolve(from.getFileName());
    if (to == null) return say(1, "mv: " + a.get(1) + ": Read-only file system");
    try {
      Files.move(from, to, StandardCopyOption.REPLACE_EXISTING);
    } catch (IOException e) {
      return say(1, "mv: cannot move '" + a.get(0) + "' to '" + a.get(1) + "'");
    }
    return 0;
  }

  private int head(List<String> a) throws IOException {
    long count = 10;
    boolean bytes = false;
    List<String> files = new ArrayList<>();
    for (int i = 0; i < a.size(); i++) {
      String o = a.get(i);
      if (o.matches("-[cn]") && i + 1 < a.size() && a.get(i + 1).matches("[0-9]{1,9}")) {
        bytes = o.equals("-c");
        count = Long.parseLong(a.get(++i));
      } else if (o.matches("-[0-9]{1,9}")) {
        count = Long.parseLong(o.substring(1));
      } else if (o.startsWith("-")) {
        return say(1, "apksim shell: head [-c BYTES | -n LINES] FILE");
      } else {
        files.add(o);
      }
    }
    if (files.size() != 1) return say(1, "apksim shell: head [-c BYTES | -n LINES] FILE");
    try (InputStream in = read(files.get(0))) {
      if (in == null) return say(1, "head: " + files.get(0) + ": No such file or directory");
      if (bytes) out.writeBytes(in.readNBytes((int) count));
      for (int b; !bytes && count > 0 && (b = in.read()) != -1;) {
        out.write(b);
        if (b == '\n') count--;
      }
    }
    return 0;
  }

  // grep [-cqivFE] PATTERN FILE
  private int grep(List<String> args) throws IOException {
    List<String> a = new ArrayList<>(args);
    String flags = "";
    while (!a.isEmpty() && a.get(0).matches("-[cqivFE]+")) flags += a.remove(0).substring(1);
    if (a.size() != 2) return say(2, "apksim shell: grep [-cqivFE] PATTERN FILE; or pipe on the Mac (adb shell CMD | grep ...)");
    String pattern = flags.contains("F") || flags.contains("E") ? a.get(0) : extended(a.get(0));
    TimedPattern p;
    try {
      p = new TimedPattern(pattern, (flags.contains("F") ? Pattern.LITERAL : 0) | (flags.contains("i") ? Pattern.CASE_INSENSITIVE : 0), gone);
    } catch (PatternSyntaxException e) {
      return say(2, "grep: bad pattern '" + a.get(0) + "'");
    }
    int found = 0;
    try (InputStream in = read(a.get(1))) {
      if (in == null) return say(2, "grep: " + a.get(1) + ": No such file or directory");
      // A reader that replaces what is not UTF-8, as a file may be anything.
      var lines = new java.io.BufferedReader(new java.io.InputStreamReader(in, StandardCharsets.UTF_8));
      for (String line; (line = lines.readLine()) != null;) {
        if (p.find(line) == flags.contains("v")) continue;
        found++;
        if (flags.contains("q")) break;
        if (!flags.contains("c")) say(0, line);
      }
    } catch (TimedPattern.Failed e) {
      return say(2, "grep: " + e.getMessage());
    }
    if (flags.contains("c") && !flags.contains("q")) say(0, String.valueOf(found));
    return found > 0 ? 0 : 1;
  }

  /** A basic regular expression as an extended one: \\| \\+ \\? \\( \\) \\{ \\} are the operators there, and bare they are text. */
  private static String extended(String basic) {
    StringBuilder b = new StringBuilder();
    boolean set = false;  // within [...], where all are text
    for (int i = 0; i < basic.length(); i++) {
      char c = basic.charAt(i);
      if (set) {
        set = c != ']';
        b.append(c);
      } else if (c == '\\' && i + 1 < basic.length()) {
        char then = basic.charAt(++i);
        if ("|+?(){}".indexOf(then) < 0) b.append('\\');
        b.append(then);
      } else {
        if ("|+?(){}".indexOf(c) >= 0) b.append('\\');
        set = c == '[';
        b.append(c);
      }
    }
    return b.toString();
  }

  // printf FORMAT [ARG...]: %s, %d, %% and the escapes \n \t \\, the format again while arguments are left.
  private int printf(List<String> a) {
    if (a.isEmpty()) return say(1, "printf: needs a format");
    String format = a.get(0);
    StringBuilder b = new StringBuilder();
    int next = 1;
    do {
      int before = next;
      for (int i = 0; i < format.length(); i++) {
        char c = format.charAt(i);
        char then = i + 1 < format.length() ? format.charAt(i + 1) : 0;
        if (c == '\\' && "nt\\".indexOf(then) >= 0 && then != 0) {
          b.append(then == 'n' ? '\n' : then == 't' ? '\t' : '\\');
          i++;
        } else if (c == '%' && then == '%') {
          b.append('%');
          i++;
        } else if (c == '%' && (then == 's' || then == 'd')) {
          b.append(next < a.size() ? a.get(next++) : then == 'd' ? "0" : "");
          i++;
        } else if (c == '%') {
          return say(1, "apksim shell: printf: only %s, %d and %% are supported");
        } else {
          b.append(c);
        }
      }
      if (next == before) break;
    } while (next < a.size());
    out.writeBytes(b.toString().getBytes(StandardCharsets.UTF_8));
    return 0;
  }

  // kill [-SIGNAL] PID...: of a background screenrecord. The app is this process: `am force-stop` ends it.
  private int kill(List<String> args) {
    List<String> a = new ArrayList<>(args);
    String signal = !a.isEmpty() && a.get(0).startsWith("-") ? a.remove(0).substring(1) : "TERM";
    if (signal.equals("s") && !a.isEmpty()) signal = a.remove(0);
    if (a.isEmpty()) return say(1, "kill: needs a process id");
    int status = 0;
    for (String o : a) {
      long pid = o.matches("[0-9]{1,18}") ? Long.parseLong(o) : -1;
      if (signal.equals("0") ? ShellJobs.isProcDir("/proc/" + pid, appStopped) : ShellJobs.stop(pid)) continue;
      status = pid == ProcessHandle.current().pid() && !appStopped
          ? say(1, "apksim shell: kill: " + o + " is the app; use am force-stop") : say(1, "kill: bad pid '" + o + "': No such process");
    }
    return status;
  }
}
