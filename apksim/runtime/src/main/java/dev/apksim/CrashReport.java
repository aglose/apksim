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
 * their own account, and all of it is shown first. {@link #clean} keeps only names and words that are public anyway.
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
    text = text.replace("\r", "").replaceAll("[\\p{Cc}\\p{Cf}&&[^\\n\\t]]", "?");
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
  static String clean(String trace) {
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
      else out.append(message(line)).append('\n');
    }
    if (app > 0) out.append("\t(").append(app).append(app == 1 ? " frame" : " frames").append(" of the app)\n");
    return out.toString();
  }

  private static final Pattern THROWN = Pattern.compile("(\\s*(?:(?:Caused by|Suppressed): )?)([\\w.$]+)(?:: (.*))?");

  private static String message(String line) {
    // "[apksim] ..." is a native crash's summary, in apksim's words, or an app's text that looks like it.
    if (line.startsWith("[apksim] ")) return "[apksim]" + line.substring(8).replaceFirst("\\S.*", "") + words(line.substring(9).strip());
    Matcher t = THROWN.matcher(line);
    if (!t.matches() || t.group(2).indexOf('.') < 0) return "(a line of a message left out)";
    String type = t.group(2);
    String head = t.group(1) + (PUBLIC.matcher(type + ".").matches() ? type : "(an exception of the app)");
    return t.group(3) == null ? head : head + ": " + words(t.group(3));
  }

  /** What the messages of the JVM's own errors, ART's and apksim's crash summary are made of. No name of anything. */
  private static final java.util.Set<String> WORDS = java.util.Set.of(("a an access accessed already and any app argument arguments array as at attempt attempted attempting bad because been before "
      + "being boolean bounds by byte bytes called cannot cast caught change changed char class classes clinit code constructor could declared did "
      + "are crash frames direct does double enter error exception exit expected failed failure fault field final first float for found frame from function functions get "
      + "has have here implement implementation implemented implementing implements import imports in incompatible index init initialize inherited instance "
      + "int interface internal invoke invoked is it its java last length library load loaded loader local long member method missing module modifiers name "
      + "named native negative no non not nothing null object of on one one, only or out overflow overridden package private protected public range read "
      + "receiver reference refused register resolve resolution return returned short signature size stack static store string super superclass "
      + "synchronized that the this throw throws to tried type types unable unnamed unsupported use value verifier verify version virtual void was were "
      + "which while with without zero this() si_signo si_code si_addr sigsegv sigbus sigabrt sigill sigfpe sigtrap sigsys segv_maperr segv_accerr "
      + "bus_adrerr bus_adraln ill_illopc trap_brkpt").split(" "));
  /** A function of Android's C library or NDK, as opposed to one of the app: what a native crash is mostly about. */
  private static final Pattern NDK = Pattern.compile("(?:__?[a-z]\\w*|A[A-Z][A-Za-z]+_\\w+|(?:egl|gl|vk|sl)[A-Z]\\w*|(?:pthread|sem|posix|mbs|wcs|hb|jpeg)_\\w+|[a-z][a-z0-9]{2,15})");
  private static final Pattern TOKEN = Pattern.compile("[^\\s\"'`(),;:=\\[\\]{}<>]+");

  /** The text with each word that is not known to be public as "?": names of an app, and what it says, are many, and these few. */
  private static String words(String text) {
    boolean functions = text.startsWith("missing functions native code called") || text.contains("nothing here implements: ");
    int list = functions ? text.lastIndexOf(": ") : text.length();
    text = text.replaceAll("\\[*L([a-z][\\w$]*(?:/[\\w$]+)+);(?:\\.|->)?", "$1/");  // Lcom/x/Y;.name
    Matcher m = TOKEN.matcher(text);
    StringBuilder out = new StringBuilder();
    while (m.find()) {
      String word = m.group().replaceFirst("(?<=\\w)[.!?]+$", "");
      boolean known = WORDS.contains(word.toLowerCase(java.util.Locale.ROOT)) || word.matches("[-+*/%&|.!?]+|-?\\d{1,5}|local\\d+|\\+?0x[0-9a-fA-F]{1,16}|[A-Z]")
          || PUBLIC.matcher(word.replace('/', '.') + ".").matches() && word.matches("[\\w.$/]+")
          || LIBRARY.matcher(word.replaceFirst("\\+0x[0-9a-fA-F]+$", "").replaceFirst("^(?:lib/[\\w-]+/|/usr/lib/(?:system/)?)", "")).matches()
          || functions && m.start() > list && NDK.matcher(word).matches();
      m.appendReplacement(out, known ? Matcher.quoteReplacement(m.group()) : "?");
    }
    m.appendTail(out);
    return out.toString().replaceAll("\\?(?:[\\s,]+\\?)+", "?");
  }

  // ---------------------------------------------------------------- the issue

  static Map<String, String> fields(Crash crash, String version, String host) {
    String clean = clean(crash.trace());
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
        + ".\n\nWhat I did before it:\n\nOn a device:\n\n(Prefilled by `apksim report`. A ? stands for a name or a word left out.)");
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
