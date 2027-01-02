package dev.apksim.art;

import dev.apksim.ArtFilter;
import dev.apksim.ArtManifest;
import java.io.*;
import java.util.*;
import java.util.regex.Pattern;
import java.util.regex.PatternSyntaxException;
import static java.nio.charset.StandardCharsets.UTF_8;

/**
 * The small commands automation tools call through {@code adb shell}, in the forms and layouts of a device's toybox and
 * package manager. Files are the guest's ({@link AdbShell#location}), and processes are the app's own: never the host's.
 */
final class AdbTools {
  /** A command's answer is its exit status: no match for grep, no process for pidof, false for test. */
  static final class Exit extends IOException {
    final int status;
    /** What it still prints on standard output, or null when the message is an error. */
    final String out;
    /** Optional raw standard error text (without added "error: " prefix). */
    final String err;

    Exit(int status, String message) { this(status, message, null, null); }

    private Exit(int status, String message, String out, String err) {
      super(message);
      this.status = status;
      this.out = out;
      this.err = err;
    }

    static Exit answer(int status, String out) { return new Exit(status, "exit status " + status, out, null); }

    static Exit combined(int status, String out, String err) {
      return new Exit(status, "exit status " + status, out, err);
    }
  }

  private static final int MAX = 8 << 20;
  private final AdbShell shell;
  private final Framework app;
  private final AdbJobs jobs;

  AdbTools(AdbShell shell, Framework app) {
    this.shell = shell;
    this.app = app;
    this.jobs = shell.jobs();
  }

  /** Null when this is another class's command. */
  byte[] run(List<String> a, InputStream stdin) throws IOException {
    List<String> args = a.subList(1, a.size());
    return switch (a.get(0)) {
      case "test", "[" -> {
        List<String> words = new ArrayList<>(args);
        if (a.get(0).equals("[") && (words.isEmpty() || !words.remove(words.size() - 1).equals("]"))) throw new Exit(2, "[: missing ]");
        if (!test(words)) throw Exit.answer(1, "");
        yield new byte[0];
      }
      case "stat" -> stat(args).getBytes(UTF_8);
      case "head" -> head(args, stdin);
      case "grep" -> grep(args, stdin).getBytes(UTF_8);
      case "mv" -> {
        mv(args);
        yield new byte[0];
      }
      case "printf" -> printf(args).getBytes(UTF_8);
      case "kill" -> {
        kill(args);
        yield new byte[0];
      }
      case "pidof" -> pidof(args).getBytes(UTF_8);
      case "ps" -> ps(args).getBytes(UTF_8);
      default -> null;
    };
  }

  // ---------------------------------------------------------------- files

  static String normalize(String raw) {
    String path = raw.replaceAll("/+", "/");
    return path.length() > 1 && path.endsWith("/") ? path.substring(0, path.length() - 1) : path;
  }

  private InputStream read(String name, int status) throws IOException {
    String norm = normalize(name);
    byte[] proc = jobs.proc(app.vm, norm);
    if (proc != null) return new ByteArrayInputStream(proc);
    if (norm.equals("/proc") || norm.startsWith("/proc/")) {
      if (jobs.isProcDir(app.vm, norm)) throw new Exit(status, name + ": Is a directory");
      throw new Exit(status, name + ": No such file or directory");
    }
    AdbSync.Location path = shell.location(name);
    GuestFiles.Info info = path.info();
    if (info == null) throw new Exit(status, name + ": No such file or directory");
    if (info.folder()) throw new Exit(status, name + ": Is a directory");
    return new BufferedInputStream(path.open());
  }

  private boolean test(List<String> words) throws IOException {
    List<String> a = new ArrayList<>(words);
    boolean not = false;
    while (a.size() > 1 && a.get(0).equals("!")) {
      a.remove(0);
      not = !not;
    }
    return not != switch (a.size()) {
      case 0 -> false;
      case 1 -> !a.get(0).isEmpty();
      case 2 -> unary(a.get(0), a.get(1));
      case 3 -> binary(a.get(0), a.get(1), a.get(2));
      default -> throw new Exit(2, "unsupported test: " + String.join(" ", words));
    };
  }

  private boolean unary(String op, String value) throws IOException {
    if (op.equals("-z")) return value.isEmpty();
    if (op.equals("-n")) return !value.isEmpty();
    if (!op.matches("-[edfsrwxLh]")) throw new Exit(2, "unsupported test: " + op);
    if (value.isEmpty()) return false;
    String norm = normalize(value);
    if (norm.equals("/proc") || norm.startsWith("/proc/")) {
      boolean dir = jobs.isProcDir(app.vm, norm);
      boolean file = !dir && jobs.proc(app.vm, norm) != null;
      return switch (op) {
        case "-d", "-s", "-x" -> dir;
        case "-f" -> file;
        case "-w", "-L", "-h" -> false;
        default -> dir || file;
      };
    }
    if (op.equals("-x") && !shell.stored(value)) return false; // a probe for a program, as of /system/bin/su
    AdbSync.Location path = shell.location(value);
    GuestFiles.Info info = path.info();
    if (info == null) return false;
    return switch (op) {
      case "-d" -> info.folder();
      case "-f" -> !info.folder();
      case "-s" -> info.folder() || info.size() > 0;
      case "-w" -> info.folder() || path.files().mayWrite(path.path()); // adb may write in every folder it reaches
      case "-x" -> info.folder() || (info.mode() & 0111) != 0;
      case "-L", "-h" -> info.symlink();
      default -> true;
    };
  }

  private static boolean binary(String a, String op, String b) throws IOException {
    if (op.equals("=") || op.equals("==")) return a.equals(b);
    if (op.equals("!=")) return !a.equals(b);
    String number = "-?[0-9]{1,18}";
    if (!op.matches("-(eq|ne|lt|le|gt|ge)") || !a.matches(number) || !b.matches(number))
      throw new Exit(2, "unsupported test: " + a + " " + op + " " + b);
    int by = Long.compare(Long.parseLong(a), Long.parseLong(b));
    return switch (op) {
      case "-eq" -> by == 0;
      case "-ne" -> by != 0;
      case "-lt" -> by < 0;
      case "-le" -> by <= 0;
      case "-gt" -> by > 0;
      default -> by >= 0;
    };
  }

  private String stat(List<String> a) throws IOException {
    if (a.size() < 3 || !a.get(0).equals("-c")) throw new IOException("usage: stat -c FORMAT FILE... (%s %n %Y %F)");
    String format = a.get(1);
    StringBuilder out = new StringBuilder();
    boolean missing = false;
    for (String name : a.subList(2, a.size())) {
      GuestFiles.Info info = shell.location(name).info();
      if (info == null) {
        missing = true;
        out.append("stat: '").append(name).append("': No such file or directory\n");
        continue;
      }
      for (int i = 0; i < format.length(); i++) {
        char c = format.charAt(i);
        if (c != '%' || ++i == format.length()) {
          out.append(c);
          continue;
        }
        switch (format.charAt(i)) {
          case 's' -> out.append(info.size());
          case 'n' -> out.append(name);
          case 'Y' -> out.append(info.modified() / 1000);
          case 'F' -> out.append(info.folder() ? "directory" : info.symlink() ? "symbolic link" : "regular file");
          case '%' -> out.append('%');
          default -> throw new IOException("stat: unsupported format: %" + format.charAt(i));
        }
      }
      out.append('\n');
    }
    if (missing) throw Exit.answer(1, out.toString());
    return out.toString();
  }

  private byte[] head(List<String> a, InputStream stdin) throws IOException {
    int count = 10;
    boolean bytes = false;
    String file = null;
    for (int i = 0; i < a.size(); i++) {
      String word = a.get(i);
      if (word.matches("-[cn]") && i + 1 < a.size() && a.get(i + 1).matches("[0-9]{1,9}")) {
        bytes = word.equals("-c");
        count = Integer.parseInt(a.get(++i));
      } else if (word.matches("-[0-9]{1,9}")) count = Integer.parseInt(word.substring(1));
      else if (file != null || (word.startsWith("-") && !word.equals("-"))) throw new IOException("usage: head [-c BYTES | -n LINES] [FILE]");
      else file = word;
    }
    boolean fromStdin = (file == null || file.equals("-")) && stdin != null;
    if (file == null && !fromStdin) throw new IOException("usage: head [-c BYTES | -n LINES] FILE");
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    InputStream in = fromStdin ? stdin : read(file, 1);
    try {
      if (bytes) {
        byte[] data = in.readNBytes(Math.min(count, MAX + 1));
        if (data.length > MAX) throw new IOException("head prints up to 8 MiB");
        return data;
      }
      for (int b; count > 0 && (b = in.read()) != -1; ) {
        if (out.size() == MAX) throw new IOException("head prints up to 8 MiB");
        out.write(b);
        if (b == '\n') count--;
      }
    } finally {
      if (!fromStdin) in.close();
    }
    return out.toByteArray();
  }

  private String grep(List<String> args, InputStream stdin) throws IOException {
    List<String> a = new ArrayList<>(args);
    String flags = "";
    while (!a.isEmpty() && a.get(0).matches("-[cqivFE]+")) flags += a.remove(0).substring(1);
    boolean fromStdin = (a.size() == 1 || (a.size() == 2 && a.get(1).equals("-"))) && stdin != null;
    if (a.size() != 2 && !fromStdin) throw new Exit(2, "usage: grep [-cqivFE] PATTERN FILE");
    boolean literal = flags.contains("F"), invert = flags.contains("v"), quiet = flags.contains("q"), total = flags.contains("c");
    Pattern pattern;
    try {
      pattern = Pattern.compile(literal || flags.contains("E") ? a.get(0) : extended(a.get(0)),
          (literal ? Pattern.LITERAL : 0) | (flags.contains("i") ? Pattern.CASE_INSENSITIVE : 0));
    } catch (PatternSyntaxException e) { throw new Exit(2, "grep: bad pattern"); }
    StringBuilder out = new StringBuilder();
    int found = 0;
    long end = System.nanoTime() + 20_000_000_000L;
    InputStream source = fromStdin ? stdin : read(a.get(1), 2);
    try {
      var lines = new BufferedReader(new InputStreamReader(source, UTF_8));
      for (String line; (line = lines.readLine()) != null; ) {
        if (pattern.matcher(new Watched(line, end)).find() == invert) continue;
        found++;
        if (quiet) break;
        if (total) continue;
        if (out.length() + line.length() >= MAX) throw new Exit(2, "grep prints up to 8 MiB");
        out.append(line).append('\n');
      }
    } catch (IllegalStateException e) {
      throw new Exit(2, "grep: the pattern takes too long");
    } catch (StackOverflowError e) { throw new Exit(2, "grep: the pattern is too deep for a line of the file"); }
    finally {
      if (!fromStdin) source.close();
    }
    if (found == 0) throw Exit.answer(1, total && !quiet ? "0\n" : "");
    return total && !quiet ? found + "\n" : out.toString();
  }

  // printf FORMAT [ARG...]: %s, %d, %% and the escapes \n \t \\, repeating while arguments remain.
  private static String printf(List<String> a) throws IOException {
    if (a.isEmpty()) throw new Exit(1, "printf: needs a format");
    String format = a.get(0);
    StringBuilder out = new StringBuilder();
    int next = 1;
    do {
      int before = next;
      for (int i = 0; i < format.length(); i++) {
        char c = format.charAt(i);
        char then = i + 1 < format.length() ? format.charAt(i + 1) : 0;
        if (c == '\\' && "nt\\".indexOf(then) >= 0 && then != 0) {
          out.append(then == 'n' ? '\n' : then == 't' ? '\t' : '\\');
          i++;
        } else if (c == '%' && then == '%') {
          out.append('%');
          i++;
        } else if (c == '%' && (then == 's' || then == 'd')) {
          out.append(next < a.size() ? a.get(next++) : then == 'd' ? "0" : "");
          i++;
        } else if (c == '%') {
          throw new Exit(1, "apksim shell: printf: only %s, %d and %% are supported");
        } else {
          out.append(c);
        }
        if (out.length() >= MAX) throw new Exit(1, "printf prints up to 8 MiB");
      }
      if (next == before) break;
    } while (next < a.size());
    return out.toString();
  }

  // kill [-SIGNAL] PID...: of a background screenrecord. Never signals a host process.
  private void kill(List<String> args) throws IOException {
    List<String> a = new ArrayList<>(args);
    String signal = !a.isEmpty() && a.get(0).startsWith("-") ? a.remove(0).substring(1) : "TERM";
    if (signal.equals("s") && !a.isEmpty()) signal = a.remove(0);
    if (a.isEmpty()) throw new Exit(1, "kill: needs a process id");
    StringBuilder err = new StringBuilder();
    for (String o : a) {
      long pid = o.matches("[0-9]{1,18}") ? Long.parseLong(o) : -1;
      if (signal.equals("0") ? jobs.isProcDir(app.vm, "/proc/" + pid) : jobs.stop(pid)) continue;
      if (pid == Processes.pid() && !app.stopped)
        err.append("apksim shell: kill: ").append(o).append(" is the app; use am force-stop\n");
      else
        err.append("kill: bad pid '").append(o).append("': No such process\n");
    }
    if (!err.isEmpty()) throw Exit.answer(1, err.toString());
  }

  /** A line that stops a match without an end in sight: Java's matcher tries every way, and nothing else interrupts it. */
  private final class Watched implements CharSequence {
    private final CharSequence line;
    private final long end;
    private int reads;

    Watched(CharSequence line, long end) {
      this.line = line;
      this.end = end;
    }

    @Override public int length() { return line.length(); }
    @Override public CharSequence subSequence(int from, int to) { return line.subSequence(from, to); }
    @Override public char charAt(int i) {
      if ((++reads & 0xffff) == 0 && (shell.closed || System.nanoTime() > end))
        throw new IllegalStateException();
      return line.charAt(i);
    }
  }

  /** In a basic expression | + ? ( ) { } are text, and the operators with a backslash. Java has it the other way round. */
  private static String extended(String basic) {
    StringBuilder out = new StringBuilder();
    boolean set = false;
    for (int i = 0; i < basic.length(); i++) {
      char c = basic.charAt(i);
      if (set) {
        set = c != ']';
        out.append(c);
      } else if (c == '\\' && i + 1 < basic.length()) {
        char next = basic.charAt(++i);
        if ("|+?(){}".indexOf(next) < 0) out.append('\\');
        out.append(next);
      } else {
        if ("|+?(){}".indexOf(c) >= 0) out.append('\\');
        set = c == '[';
        out.append(c);
      }
    }
    return out.toString();
  }

  private void mv(List<String> args) throws IOException {
    List<String> a = new ArrayList<>(args);
    a.removeIf(word -> word.equals("-f") || word.equals("--"));
    if (a.size() != 2 || a.get(0).startsWith("-")) throw new IOException("usage: mv [-f] FROM TO");
    AdbSync.Location from = shell.location(a.get(0)), to = shell.location(a.get(1));
    GuestFiles.Info source = from.info(), target = to.info();
    if (source == null) throw new IOException("mv: " + a.get(0) + ": No such file or directory");
    if (target != null && target.folder()) {
      to = shell.location(a.get(1) + from.path().substring(from.path().lastIndexOf('/')));
      target = to.info();
    }
    if (from.files() == to.files()) {
      if (!from.files().move(from.path(), to.path())) throw new IOException("mv: cannot move " + a.get(0));
      return;
    }
    // Between the app's storage and adb's own folder: two stores, so a copy, and the source goes only after it is whole.
    if (source.folder() || target != null && target.folder()) throw new IOException("mv: cannot move a folder between /data/local/tmp and /sdcard");
    String whole = to.path(), part = whole.substring(0, whole.lastIndexOf('/') + 1) + "." + UUID.randomUUID() + ".adbmove";
    try {
      try (InputStream in = from.open(); OutputStream out = to.files().create(part)) { in.transferTo(out); }
      to.files().modified(part, source.modified());
      // The shell's file, as one pushed straight there: the app sees it only with the media permission.
      if (to.files() == app.vm.storage) to.files().setAttr(part, "apksim.pushed", new byte[]{1});
      if (!to.files().move(part, whole)) throw new IOException("mv: cannot move " + a.get(0));
    } finally { to.files().remove(part); }
    if (!from.remove()) throw new IOException("mv: cannot remove " + a.get(0));
  }

  // ---------------------------------------------------------------- processes

  /** The app's processes by id (empty while force-stopped), this one first. */
  private Map<Integer, String> processes() {
    return AdbJobs.processes(app.vm);
  }

  private String pidof(List<String> names) throws IOException {
    List<String> found = new ArrayList<>();
    if (names.contains("screenrecord")) {
      for (AdbJobs.Job j : jobs.all()) found.add(Long.toString(j.pid));
    }
    processes().forEach((pid, name) -> { if (names.contains(name)) found.add(pid.toString()); });
    if (found.isEmpty()) throw Exit.answer(1, "");
    return String.join(" ", found) + "\n";
  }

  private String ps(List<String> args) throws IOException {
    List<String> columns = new ArrayList<>(List.of("USER", "PID", "PPID", "VSZ", "RSS", "WCHAN", "ADDR", "S", "NAME"));
    boolean header = true, chosen = false;
    Set<String> only = null;
    for (int i = 0; i < args.size(); i++) {
      String word = args.get(i);
      if (word.matches("-[AefT]+")) continue;
      if (i + 1 == args.size()) throw new IOException("usage: ps [-A] [-p PID,...] [-o FIELD,...]");
      String value = args.get(++i);
      if (word.equals("-p")) only = new HashSet<>(List.of(value.split(",+")));
      else if (word.equals("-o")) {
        // As in toybox, `pid=` is a column without a title. All without titles means no title line.
        if (!chosen) {
          columns = new ArrayList<>();
          header = false;
          chosen = true;
        }
        for (String field : value.split(",")) {
          header |= !field.endsWith("=");
          columns.add(field.replace("=", "").toUpperCase(Locale.ROOT));
        }
      } else throw new IOException("unsupported ps option: " + word);
    }
    List<String> titles = columns;
    for (String title : titles)
      if (!Set.of("USER", "UID", "PID", "PPID", "VSZ", "RSS", "WCHAN", "ADDR", "S", "NAME", "ARGS", "CMD", "CMDLINE", "COMM").contains(title))
        throw new IOException("unsupported ps field: " + title.toLowerCase(Locale.ROOT));
    List<List<String>> rows = new ArrayList<>();
    if (header) rows.add(titles);
    for (AdbJobs.Job job : jobs.all()) {
      String pid = Long.toString(job.pid);
      if (only != null && !only.contains(pid)) continue;
      String fullArgs = String.join(" ", job.args);
      List<String> row = new ArrayList<>();
      for (String title : titles) row.add(switch (title) {
        case "USER" -> "root";
        case "UID" -> "0";
        case "PID" -> pid;
        case "PPID" -> "1";
        case "VSZ", "RSS", "WCHAN", "ADDR" -> "0";
        case "S" -> "S";
        case "ARGS", "CMD", "CMDLINE" -> fullArgs;
        default -> "screenrecord";
      });
      rows.add(row);
    }
    int uid = Processes.uid(app.vm);
    for (var process : processes().entrySet()) {
      String pid = process.getKey().toString();
      if (only != null && !only.contains(pid)) continue;
      List<String> row = new ArrayList<>();
      for (String title : titles) row.add(switch (title) {
        case "USER" -> "u0_a" + (uid - 10_000);
        case "UID" -> Integer.toString(uid);
        case "PID" -> pid;
        case "PPID" -> "1";
        case "VSZ", "WCHAN", "ADDR" -> "0";
        case "RSS" -> process.getKey() == Processes.pid() ? Long.toString(Runtime.getRuntime().totalMemory() >> 10) : "0";
        case "S" -> "S";
        default -> process.getValue();
      });
      rows.add(row);
    }
    StringBuilder out = new StringBuilder();
    for (List<String> row : rows) {
      for (int i = 0; i < row.size(); i++) {
        int column = i, width = 0;
        for (List<String> each : rows) width = Math.max(width, each.get(column).length());
        out.append(i == 0 ? "" : " ").append(i + 1 == row.size() ? row.get(i) : String.format("%-" + width + "s", row.get(i)));
      }
      out.append('\n');
    }
    if (only != null && rows.size() == (header ? 1 : 0)) throw Exit.answer(1, out.toString());
    return out.toString();
  }

  // ---------------------------------------------------------------- package manager

  /** {@code pm query-activities} and {@code resolve-activity}. Finding none is an answer, as on a device, not a failure. */
  String activities(List<String> a) throws IOException {
    boolean all = a.get(1).equals("query-activities"), brief = false, components = false;
    Intents intent = new Intents();
    for (int i = 2; i < a.size(); i++) {
      String word = a.get(i);
      if (word.equals("--brief")) brief = true;
      else if (word.equals("--components") && all) components = true;
      else if (i == a.size() - 1 && !word.startsWith("-")) target(intent, word);
      else {
        if (i + 1 == a.size()) throw new IOException("missing argument for " + word);
        String value = a.get(++i);
        switch (word) {
          case "-a" -> intent.action = value;
          case "-d" -> intent.data = new GuestUri(value);
          case "-t" -> intent.mimeType = value;
          case "-p" -> intent.packageName = value;
          case "-c" -> {
            if (intent.categories == null) intent.categories = new LinkedHashSet<>();
            intent.categories.add(value);
          }
          case "-n" -> target(intent, value);
          case "--user" -> { if (!value.matches("0|current")) throw new IOException("unknown user"); }
          default -> throw new IOException("unsupported option: " + word);
        }
      }
    }
    // The type would come from a provider, which is the app's code, and that runs on its main thread only.
    if (intent.data != null && intent.mimeType == null && "content".equals(intent.data.scheme()))
      throw new IOException("a content: link needs its type: -t TYPE");
    var found = Packages.resolve(app.vm, Intents.peer(intent), ArtManifest.Kind.ACTIVITY, 0);
    if (found.isEmpty()) return all ? "No activities found\n" : "No activity found\n";
    StringBuilder out = new StringBuilder();
    if (all && !components) out.append(found.size()).append(" activities found:\n");
    for (int i = 0; i < (all ? found.size() : 1); i++) {
      var each = found.get(i);
      String name = each.info().name(), flat = new Component(app.context.pkg, name).shortString();
      if (components) {
        out.append(flat).append('\n');
        continue;
      }
      String indent = all ? "    " : "";
      if (all) out.append("  Activity #").append(i).append(":\n");
      ArtFilter filter = each.filter();
      boolean usual = filter != null && filter.categories.contains("android.intent.category.DEFAULT");
      out.append(indent).append("priority=").append(filter == null ? 0 : filter.priority).append(" preferredOrder=0 match=0x")
          .append(Integer.toHexString(each.match())).append(" specificIndex=-1 isDefault=").append(usual).append('\n');
      if (brief) out.append(indent).append(flat).append('\n');
      else out.append(indent).append("ActivityInfo:\n").append(indent).append("  name=").append(name).append('\n')
          .append(indent).append("  packageName=").append(app.context.pkg).append('\n');
    }
    return out.toString();
  }

  /** A component, a link, or a package, which asks for its launcher activity unless an action was named. */
  private static void target(Intents intent, String word) throws IOException {
    if (word.contains(":")) intent.data = new GuestUri(word);
    else if (word.contains("/")) {
      intent.component = Component.parse(word);
      if (intent.component == null) throw new IOException("invalid component");
    } else {
      intent.packageName = word;
      if (intent.action != null || intent.data != null) return;
      intent.action = "android.intent.action.MAIN";
      if (intent.categories == null) intent.categories = new LinkedHashSet<>(Set.of("android.intent.category.LAUNCHER"));
    }
  }

  // ---------------------------------------------------------------- dumps

  String display() {
    return "DISPLAY MANAGER (dumpsys display)\n\nDisplay Devices: size=1\n  mActiveModeId=1\n  mActiveRenderFrameRate=" + (float) app.displayHz
        + "\n  mCurrentOrientation=" + app.rotation + "\n\nLogical Displays: size=1\n  Display 0:\n    mDisplayId=0\n"
        + "    mBaseDisplayInfo=DisplayInfo{\"Built-in Screen\", displayId 0, real " + app.width + " x " + app.height
        + ", rotation " + app.rotation + ", density " + app.dpi + "}\n";
  }

  private String uptime() { return "Uptime: " + app.now() + " Realtime: " + app.now() + "\n\n** "; }

  /** The process as {@code apksim stats} counts it, so the runtime and the renderer are in it. */
  String memory() {
    Runtime rt = Runtime.getRuntime();
    long java = rt.totalMemory() - rt.freeMemory() >> 10, total = Math.max(java, Stats.footprintMb(Processes.pid()) << 10);
    return "Applications Memory Usage (in Kilobytes):\n" + uptime() + "MEMINFO in pid " + Processes.pid() + " [" + app.context.pkg
        + "] **\n\n App Summary\n" + String.format(Locale.ROOT, "%29s\n%29s\n%20s %8d\n%20s %8d\n\n%20s %8d\n", "Pss(KB)", "------",
            "Java Heap:", java, "Private Other:", total - java, "TOTAL PSS:", total);
  }

  /** On the main thread, which the frames are counted on. */
  static String graphics(Framework app, boolean reset) {
    String out = "Applications Graphics Acceleration Info:\nUptime: " + app.now() + " Realtime: " + app.now() + "\n\n** Graphics info for pid "
        + Processes.pid() + " [" + app.context.pkg + "] **\n\n" + app.pace.summary(app.frameNanos());
    if (reset) app.pace.reset();
    return out;
  }
}
