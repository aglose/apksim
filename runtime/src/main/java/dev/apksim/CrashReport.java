package dev.apksim;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.net.URLEncoder;
import java.nio.ByteBuffer;
import java.nio.channels.SeekableByteChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * What a person is asked after a crash that is likely apksim's, and {@code apksim report} (docs/crash-reports.md). It runs
 * on a plain JVM, started by the launcher outside any sandbox once the instance has ended, and reads the records of
 * CrashRecord, the ART engine and {@code --crash-summary}. An app may have written those: they are read as text, never
 * through a link, and shown without control characters.
 *
 * <p>Nothing is sent from here. A report is a prefilled form of a public GitHub issue in the person's own browser, with
 * their own account, and all of it is shown first. {@link #clean} keeps only names that are public anyway.
 *
 * <pre>
 *   CrashReport report STATE VERSION [--print]                    apksim report
 *   CrashReport after STATE VERSION FILE art|default|none         after a crash; exit 75: launch again with that engine
 * </pre>
 */
final class CrashReport {
  private CrashReport() {}

  static final int SWITCH = 75;
  private static final String FORM = "https://github.com/aglose/apksim/issues/new?template=bug.yml";
  /** GitHub refuses an address of over about 8 KB. */
  private static final int MAX_URL = 7000;
  /** In the state folder: "never" was the answer. */
  private static final String OFF = "crash-questions-off";

  record Crash(Map<String, String> head, String trace) {
    String of(String name) { return head.getOrDefault(name, ""); }
  }

  public static void main(String[] args) throws IOException {
    Path state = Path.of(args[1]);
    if (args[0].equals("after")) {
      System.exit(after(state, args[2], state.resolve("cache/crashes").resolve(args[3]), args[4]));
    }
    System.exit(report(state, args[2], List.of(args).subList(3, args.length)));
  }

  private static int report(Path state, String version, List<String> options) throws IOException {
    boolean print = options.equals(List.of("--print"));
    if (!print && !options.isEmpty()) {
      System.err.println("usage: apksim report [--print]");
      return 2;
    }
    Path newest = null;
    for (String name : List.of("default.txt", "art.txt", "native.txt")) {
      Path p = state.resolve("cache/crashes").resolve(name);
      if (Files.isRegularFile(p, LinkOption.NOFOLLOW_LINKS)
          && (newest == null || Files.getLastModifiedTime(p).compareTo(Files.getLastModifiedTime(newest)) > 0)) newest = p;
    }
    if (newest == null) {
      System.err.println("[apksim] no crash is recorded in " + state);
      return 1;
    }
    Crash crash = read(newest);
    Map<String, String> fields = fields(crash, version, host());
    show(fields, print ? System.out : System.err);
    if (print) return 0;
    if (System.console() == null || !System.console().isTerminal()) {
      System.err.println("[apksim] to open it as an issue, run apksim report in a terminal");
      return 0;
    }
    if (yes(ask("[apksim] Open this as a public GitHub issue in your browser? You can edit it there first. [y/N] "), false)) open(url(fields));
    return 0;
  }

  private static int after(Path state, String version, Path file, String other) throws IOException {
    if (Files.exists(state.resolve(OFF), LinkOption.NOFOLLOW_LINKS)) return 0;
    Crash crash = read(file);
    System.err.println();
    if (crash.of("likely").equals("apksim")) {
      System.err.println("[apksim] This crash looks like apksim's fault, not the app's.");
      String a = ask("[apksim] Report it as a public GitHub issue? You see all of it first. [y/N/never] ");
      if (never(state, a)) return 0;
      if (yes(a, false)) {
        Map<String, String> fields = fields(crash, version, host());
        show(fields, System.err);
        if (yes(ask("[apksim] Open it in your browser? Nothing is sent until you submit it there. [y/N] "), false)) open(url(fields));
      }
    }
    if (other.equals("none")) return 0;
    String a = ask(other.equals("art")
        ? "[apksim] Try the app with apksim's other engine, ART, now? It starts with empty app data. [y/N/never] "
        : "[apksim] Try the app with apksim's default engine now? It starts with that engine's app data. [y/N/never] ");
    return !never(state, a) && yes(a, false) ? SWITCH : 0;
  }

  // ---------------------------------------------------------------- the record

  /** What the file says. Never through a link: an app can write where it is. */
  static Crash read(Path file) throws IOException {
    ByteBuffer b = ByteBuffer.allocate(70_000);
    try (SeekableByteChannel in = Files.newByteChannel(file, Set.of(StandardOpenOption.READ, LinkOption.NOFOLLOW_LINKS))) {
      while (b.hasRemaining() && in.read(b) >= 0) {}
    }
    return parse(new String(b.array(), 0, b.position(), StandardCharsets.UTF_8));
  }

  static Crash parse(String text) {
    // A terminal obeys control characters, and a bidirectional override shows a text other than it is.
    text = text.replace("\r", "").replaceAll("[\\p{Cntrl}\\p{Cf}&&[^\\n\\t]]", "?");
    int end = text.indexOf("\n\n");
    Map<String, String> head = new LinkedHashMap<>();
    for (String line : (end < 0 ? text : text.substring(0, end)).split("\n")) {
      int colon = line.indexOf(": ");
      if (colon > 0) head.put(line.substring(0, colon), line.substring(colon + 2).strip());
    }
    return new Crash(head, end < 0 ? "" : text.substring(end + 2));
  }

  // ---------------------------------------------------------------- what is left out

  /** Packages whose names say nothing about the app: they are in many. */
  private static final Pattern PUBLIC = Pattern.compile("(?:java|javax|jdk|sun|android|androidx|dalvik|libcore|kotlin|kotlinx|okhttp3|okio|retrofit2"
      + "|coil3?|dagger|com\\.sun|com\\.android\\.internal|com\\.google\\.(?:android\\.(?:material|gms|play|datatransport)|firebase|common|gson|protobuf|dagger|accompanist)"
      + "|com\\.bumptech\\.glide|com\\.squareup|com\\.airbnb\\.lottie|com\\.facebook\\.(?:react|jni|soloader|hermes|fresco)|io\\.(?:ktor|reactivex|flutter|sentry)"
      + "|junit\\.framework|org\\.(?:robolectric|junit|json|xml|w3c|webrtc|intellij|jetbrains|koin|chromium))\\..*|dev\\.apksim\\.(?:[A-Z]|art\\.|gpu\\.|dex\\.|net\\.|gl\\.|video\\.).*");
  private static final Pattern FRAME = Pattern.compile("\\s*at (?:[\\w.@-]*/)*([\\w.$\\-]+)\\.([\\w$<>\\-]+)\\((.*)\\)\\s*");
  /** Libraries many apps bring. */
  private static final Pattern LIBRARY = Pattern.compile("lib(?:c\\+\\+_shared|flutter|app|hermes|hermes_executor|jsc|react\\w*|jsi|fbjni|reanimated"
      + "|sqlcipher|sqlite3x|realm-jni|mmkv|crashlytics\\w*|datastore_shared_counter|androidx\\.graphics\\.path|jingle_peerconnection_so|barhopper_v3"
      + "|image_processing_util_jni|c|m|dl|log|android|z|EGL|GLESv[123]\\w*|vulkan|jnigraphics|mediandk|jvm|OpenSLES|aaudio|system_\\w+)\\.(?:so|dylib)");

  /** The trace with the app's own names, and what its messages may hold, taken out. */
  static String clean(String trace, String pkg) {
    StringBuilder out = new StringBuilder();
    int app = 0;
    for (String line : trace.split("\n")) {
      Matcher f = FRAME.matcher(line);
      boolean frame = f.matches();
      if (frame && !PUBLIC.matcher(f.group(1) + ".").matches()) {
        app++;
        continue;
      }
      if (app > 0) out.append("\t(").append(app).append(app == 1 ? " frame" : " frames").append(" of the app)\n");
      app = 0;
      if (line.isBlank()) continue;
      if (frame) out.append("\tat ").append(f.group(1)).append('.').append(f.group(2)).append('(')
          .append(f.group(3).matches("[\\w$]+\\.(?:java|kt)(?::\\d+)?") ? f.group(3) : "").append(")\n");
      else if (line.matches("\\s*\\.\\.\\. \\d+ more\\s*")) out.append("\t").append(line.strip()).append('\n');
      else out.append(message(line, pkg)).append('\n');
    }
    if (app > 0) out.append("\t(").append(app).append(app == 1 ? " frame" : " frames").append(" of the app)\n");
    return out.toString();
  }

  /** Whose messages are the runtime's own words: names of classes and methods, numbers. Others are the app's, and may quote anything. */
  private static final Pattern STRUCTURAL = Pattern.compile("java\\.lang\\.(?:\\w*Error|ClassNotFoundException|NullPointerException"
      + "|ClassCastException|(?:Array|String)?IndexOutOfBoundsException|NegativeArraySizeException|ArrayStoreException|UnsupportedOperationException)");
  private static final Pattern THROWN = Pattern.compile("(\\s*(?:(?:Caused by|Suppressed): )?)([\\w.$]+)(?:: (.*))?");

  private static String message(String line, String pkg) {
    // "[apksim] ..." is a native crash's summary, in apksim's words.
    if (line.startsWith("[apksim]")) return names(line, pkg);
    Matcher t = THROWN.matcher(line);
    if (!t.matches() || t.group(2).indexOf('.') < 0) return "(a line of a message left out)";
    String type = t.group(2);
    String head = t.group(1) + (PUBLIC.matcher(type + ".").matches() ? type : "<exception of the app>");
    if (t.group(3) == null) return head;
    boolean own = STRUCTURAL.matcher(type).matches() && !type.equals("java.lang.AssertionError") && !type.equals("java.lang.Error");
    return head + ": " + (own ? names(t.group(3), pkg) : "(message left out)");
  }

  private static final Pattern PRIVATE = Pattern.compile("(?<url>\\w[\\w+.-]*://\\S+)|(?<mail>[\\w.+-]+@[\\w-]+\\.[\\w.-]+)"
      + "|(?<ip>\\b\\d{1,3}(?:\\.\\d{1,3}){3}\\b)|(?<path>(?<![\\w.$)>])/[^\\s\"',;:()]+(?: [^\\s\"',;:()/]*/[^\\s\"',;:()]*)*)|(?<lib>(?:[\\w.-]+/)*(?<file>lib[\\w.+-]+\\.(?:so|dylib)))"
      + "|(?<name>\\[*L?[A-Za-z_$][\\w$-]*(?:[./][A-Za-z_$][\\w$-]*)+;?)");

  /** Text of apksim's or the runtime's with every name that is not public replaced. */
  private static String names(String text, String pkg) {
    if (!pkg.isEmpty()) text = text.replace(pkg, "app.package").replace(pkg.replace('.', '/'), "app/package");
    Matcher m = PRIVATE.matcher(text);
    StringBuilder out = new StringBuilder();
    while (m.find()) {
      String with;
      if (m.group("url") != null) with = "<address>";
      else if (m.group("mail") != null) with = "<mail address>";
      else if (m.group("ip") != null) with = "<IP address>";
      else if (m.group("path") != null) with = "<path>";
      else if (m.group("lib") != null) with = LIBRARY.matcher(m.group("file")).matches() ? m.group("lib") : "<library of the app>";
      else {
        String name = m.group("name"), dotted = name.replaceFirst("^\\[*L?(?=[a-z]+/)|^\\[+L", "").replace('/', '.').replace(";", "");
        with = PUBLIC.matcher(dotted + ".").matches() || dotted.matches("[\\w$]+\\.(?:java|kt|md)") ? name : "<class of the app>";
      }
      m.appendReplacement(out, Matcher.quoteReplacement(with));
    }
    m.appendTail(out);
    // Keys and tokens have digits among their letters; a C++ symbol or a method name of that length has few.
    return out.toString().replaceAll("\\b(?=[\\w-]*\\d[\\w-]*\\d[\\w-]*\\d)(?!0x)[A-Za-z0-9_-]{24,}\\b", "<left out>");
  }

  // ---------------------------------------------------------------- the issue

  static Map<String, String> fields(Crash crash, String version, String host) {
    String clean = clean(crash.trace(), crash.of("package"));
    boolean art = crash.of("engine").equals("art"), nativeCrash = crash.of("engine").equals("native");
    // The last cause is what went wrong; those around it say where it was noticed.
    String root = clean.substring(Math.max(0, clean.lastIndexOf("\nCaused by: ") + 1));
    String first = root.lines().findFirst().orElse("").strip().replaceFirst("^(?:Caused by: |\\[apksim\\] (?:exit \\d+: )?)", "");
    String at = root.lines().filter(l -> l.startsWith("\tat ")).findFirst().map(l -> l.strip().replaceFirst("\\(.*", "")).orElse("");
    String title = "Crash (" + (art ? "ART" : "default engine") + "): " + first;
    if (title.length() + at.length() > 160) title = title.replaceFirst("(\\): [\\w.$]+):.*", "$1");  // the message is below
    title += at.isEmpty() ? "" : " " + at;
    if (title.length() > 200) title = title.substring(0, 197) + "...";
    Map<String, String> fields = new LinkedHashMap<>();
    fields.put("title", title);
    fields.put("version", version.replaceFirst("\\(source checkout .*", "(source checkout)"));  // its folder is the person's
    fields.put("host", host);
    fields.put("engine", art ? "ART, and the default was not tried" : "Default, and ART was not tried");
    fields.put("what", "The app ended with exit " + crash.of("exit").replaceAll("\\D", "") + (nativeCrash ? ", in native code" : "")
        + ".\n\nWhat I did before it:\n\nOn a device:\n\n(Prefilled by `apksim report`. The app's own names and messages are left out.)");
    fields.put("exit", clean);
    return fields;
  }

  static String url(Map<String, String> fields) {
    String whole = fields.get("exit"), exit = whole;
    int most = 64;
    while (true) {
      StringBuilder b = new StringBuilder(FORM);
      fields.forEach((k, v) -> { if (!k.equals("exit")) b.append('&').append(k).append('=').append(URLEncoder.encode(v, StandardCharsets.UTF_8)); });
      b.append("&exit=").append(URLEncoder.encode(exit, StandardCharsets.UTF_8));
      if (b.length() <= MAX_URL || exit.isEmpty()) return b.toString();
      // The first frames under each cause say the most, and the last cause what went wrong.
      if (most > 3) {
        exit = shorten(whole, most /= 2);
        continue;
      }
      int cut = exit.lastIndexOf('\n', exit.length() - 6);
      exit = cut < 0 ? "" : exit.substring(0, cut) + "\n...";
    }
  }

  /** At most that many frames under each exception of a trace. */
  static String shorten(String trace, int most) {
    StringBuilder out = new StringBuilder();
    int frames = 0;
    for (String line : trace.split("\n")) {
      frames = line.startsWith("\t") ? frames + 1 : 0;
      if (frames <= most) out.append(line).append('\n');
      else if (frames == most + 1) out.append("\t...\n");
    }
    return out.toString();
  }

  private static String host() {
    String os = System.getProperty("os.name") + " " + System.getProperty("os.version"), chip = System.getProperty("os.arch");
    if (os.startsWith("Mac")) {
      try {
        Process p = new ProcessBuilder("/usr/sbin/sysctl", "-n", "machdep.cpu.brand_string").redirectErrorStream(true).start();
        String said = new String(p.getInputStream().readNBytes(200), StandardCharsets.UTF_8).strip();
        if (p.waitFor() == 0 && !said.isEmpty()) chip = said;
      } catch (IOException | InterruptedException e) {
        // The architecture then.
      }
    }
    return os + ", " + chip;
  }

  // ---------------------------------------------------------------- the terminal

  private static void show(Map<String, String> fields, java.io.PrintStream to) {
    to.println("---------------- the report ----------------");
    fields.forEach((k, v) -> to.println(k + ": " + (v.contains("\n") ? "\n" + v.strip().indent(2).stripTrailing() : v)));
    to.println("--------------------------------------------");
  }

  private static BufferedReader in;

  /** The answer in small letters, or "" at the end of the input. */
  private static String ask(String question) throws IOException {
    System.err.print(question);
    System.err.flush();
    if (in == null) in = new BufferedReader(new InputStreamReader(System.in));
    String line = in.readLine();
    if (line == null) System.err.println();
    return line == null ? "" : line.strip().toLowerCase(java.util.Locale.ROOT);
  }

  static boolean yes(String answer, boolean otherwise) {
    return answer.isEmpty() ? otherwise : answer.equals("y") || answer.equals("yes");
  }

  private static boolean never(Path state, String answer) throws IOException {
    if (!answer.equals("never")) return false;
    Path off = state.resolve(OFF);
    if (!Files.exists(off, LinkOption.NOFOLLOW_LINKS)) Files.createFile(off);  // creates nothing through a link
    System.err.println("[apksim] It will not ask again. To be asked, delete " + off);
    return true;
  }

  private static void open(String url) {
    String browser = System.getenv("BROWSER");
    boolean mac = System.getProperty("os.name").startsWith("Mac");
    try {
      Process p = new ProcessBuilder(browser != null && !browser.isBlank() ? browser : mac ? "/usr/bin/open" : "xdg-open", url)
          .redirectErrorStream(true).redirectOutput(ProcessBuilder.Redirect.DISCARD).start();
      if (!p.waitFor(5, java.util.concurrent.TimeUnit.SECONDS) || p.exitValue() == 0) {
        System.err.println("[apksim] opened in your browser");
        return;
      }
    } catch (IOException | InterruptedException e) {
      // No browser here: the address then.
    }
    System.err.println("[apksim] no browser opened. The issue's address:\n" + url);
  }
}
