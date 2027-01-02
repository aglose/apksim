package dev.apksim.art;

import dev.apksim.webview.Mac;
import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.text.NumberFormat;
import java.time.chrono.Chronology;
import java.time.chrono.IsoChronology;
import java.time.format.DateTimeFormatterBuilder;
import java.time.format.FormatStyle;
import java.util.*;

/** The native methods of art/kit: locale and character data that Android's ICU has and the JDK keeps under other names, and the device's state. */
final class KitNatives {
  static Object call(Vm vm, String owner, String key, Object[] a) {
    if (owner.equals("Landroid/media/MediaCodec;")) return MediaCodecPeer.call(vm, key, a);
    if (owner.equals("Landroid/media/MediaMuxer;")) return MediaOutput.call(vm, key, a);
    if (owner.equals("Landroid/media/MediaExtractor;")) return MediaSamples.call(vm, key, a);
    if (owner.equals("Landroid/media/AudioOutput;")) return AudioMixer.of(vm).call(key, a);
    if (owner.equals("Landroid/media/MediaRecorder;")) return Microphone.of(vm).recorder(vm, key, a);
    if (owner.equals("Landroid/media/AudioRecord;")) return Microphone.call(vm, key, a);
    if (owner.equals(Pickers.REQUEST)) return Pickers.call(vm, key, a);
    if (owner.equals(PdfPages.TYPE)) return PdfPages.call(vm, key, a);
    if (owner.equals(MEMORY)) {
      ArmMemory mem = memory(vm, a[0]);
      synchronized (mem) { return access(mem, key, a); }
    }
    if (owner.equals(ArtWidgets.SYSTEM)) return ArtWidgets.call(vm, key, a);
    if (owner.equals(Biometrics.REQUEST) || owner.equals(Biometrics.FINGERPRINT)) return Biometrics.of(vm).nativeCall(key, a);
    if (owner.equals(SensorControls.MANAGER)) return SensorControls.call(vm, key, a);
    if (owner.equals(ArtFold.EXTENSIONS)) return ArtFold.of(vm).nativeCall(vm, key, a);
    if (owner.equals(GuestOs.OS)) return GuestOs.call(vm, key, a);
    if (owner.equals("Landroid/os/SharedMemory;")) return sharedMemory(vm, key, a);
    return switch (owner + "." + key) {
      case "Landroid/os/SystemProperties;.configured(Ljava/lang/String;)Ljava/lang/String;" ->
          ArtProps.of(vm).get(vm, (String) Interpreter.identity(a[0]));
      case "Landroid/graphics/pdf/PdfDocument;.startHere(Landroid/graphics/Canvas;II)V" -> {
        ((GuestCanvas) ((Vm.Obj) a[0]).data).startHere((int) a[1], (int) a[2]);
        yield null;
      }
      case "Lcom/google/wear/Sdk;.plugin(Landroid/content/Context;Ljava/lang/Class;)Ljava/lang/Object;" ->
          vm.framework.guestPlugins == null ? null : vm.framework.guestPlugins.wearManager((Vm.Obj) a[0], a[1]);
      case Web.GLUE + ".browser()Z" -> Packages.hasWebView(vm) ? 1 : 0;
      case "Landroid/os/ServiceManager;.getService(Ljava/lang/String;)Landroid/os/IBinder;" -> {
        ServicePlugins plugins = vm.framework.plugins;
        String service = (String) Interpreter.identity(a[0]);
        Vm.Obj found = plugins == null ? null : plugins.systemService(service);
        yield found != null || vm.framework.guestPlugins == null ? found : vm.framework.guestPlugins.systemService(service);
      }
      case Web.GLUE + ".profiles()Z" -> vm.nativeWebView && Mac.profiles() ? 1 : 0;
      case Web.GLUE + ".managers(Ljava/lang/String;)[Ljava/lang/Object;" -> Web.managers(vm, (String) Interpreter.identity(a[0]));
      case Web.GLUE + ".profile(Landroid/webkit/WebView;Ljava/lang/String;)Ljava/lang/reflect/InvocationHandler;" ->
          ((Web) ((Vm.Obj) a[0]).data).profile((String) Interpreter.identity(a[1]));
      case Web.GLUE + ".addWebMessageListener(Landroid/webkit/WebView;Ljava/lang/String;[Ljava/lang/String;Ljava/lang/reflect/InvocationHandler;)V" -> {
        Object[] raw = (Object[]) a[2];
        String[] rules = raw == null ? null : new String[raw.length];
        if (raw != null) for (int i = 0; i < raw.length; i++) rules[i] = (String) Interpreter.identity(raw[i]);
        ((Web) ((Vm.Obj) a[0]).data).addWebMessageListener((String) Interpreter.identity(a[1]), rules, (Vm.Obj) a[3]);
        yield null;
      }
      case Web.GLUE + ".removeWebMessageListener(Landroid/webkit/WebView;Ljava/lang/String;)V" -> {
        ((Web) ((Vm.Obj) a[0]).data).removeWebMessageListener((String) Interpreter.identity(a[1]));
        yield null;
      }
      case Web.GLUE + ".replyWebMessage(Landroid/webkit/WebView;ILjava/lang/String;Ljava/lang/String;)V" -> {
        ((Web) ((Vm.Obj) a[0]).data).replyWebMessage((int) a[1], (String) Interpreter.identity(a[2]), (String) Interpreter.identity(a[3]));
        yield null;
      }
      case Web.GLUE + ".setProxyOverride(Landroid/webkit/CookieManager;[[Ljava/lang/String;[Ljava/lang/String;Z)V" -> {
        long profileId = Web.store(a[0]);
        Object[] rawRules = (Object[]) a[1];
        String[][] rules = rawRules == null ? null : new String[rawRules.length][];
        if (rawRules != null) {
          for (int i = 0; i < rawRules.length; i++) {
            Object[] row = (Object[]) rawRules[i];
            if (row != null) {
              rules[i] = new String[row.length];
              for (int j = 0; j < row.length; j++) rules[i][j] = (String) Interpreter.identity(row[j]);
            }
          }
        }
        Object[] rawBypass = (Object[]) a[2];
        String[] bypass = rawBypass == null ? null : new String[rawBypass.length];
        if (rawBypass != null) {
          for (int i = 0; i < rawBypass.length; i++) bypass[i] = (String) Interpreter.identity(rawBypass[i]);
        }
        vm.webTransport.setProxyOverride(profileId, rules, bypass, (int) a[3] != 0);
        yield null;
      }
      case Web.GLUE + ".clearProxyOverride(Landroid/webkit/CookieManager;)V" -> {
        vm.webTransport.clearProxyOverride(Web.store(a[0]));
        yield null;
      }
      case "Landroid/webkit/WebMessagePort;.nativePost(Landroid/webkit/WebView;IILjava/lang/String;[Landroid/webkit/WebMessagePort;)V" -> {
        ((Web) ((Vm.Obj) a[0]).data).postPortMessage((int) a[1], (int) a[2], (String) Interpreter.identity(a[3]), (Object[]) a[4]);
        yield null;
      }
      case "Landroid/webkit/WebMessagePort;.nativeClose(Landroid/webkit/WebView;II)V" -> {
        ((Web) ((Vm.Obj) a[0]).data).closePortInJs((int) a[1], (int) a[2]);
        yield null;
      }
      case "Landroid/webkit/CookieManager;.policy(Z)V" -> { Mac.accept(vm, Web.store(a[0]), (int) a[1] != 0); yield null; }
      case "Landroid/webkit/CookieManager;.filled()V" -> { Mac.filled(vm, Web.store(a[0])); yield null; }
      case "Landroid/webkit/CookieManager;.snapshot()[Ljava/lang/String;" -> Mac.cookies(vm, Web.store(a[0]));
      case "Landroid/webkit/CookieManager;.send(ZLjava/lang/String;Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;ZLjava/lang/String;J)Z" ->
          Mac.cookie(vm, Web.store(a[0]), (int) a[1] != 0,
              (String) Interpreter.identity(a[2]), (String) Interpreter.identity(a[3]),
              (String) Interpreter.identity(a[4]), (String) Interpreter.identity(a[5]),
              (int) a[6] != 0, (String) Interpreter.identity(a[7]), (long) a[8]) ? 1 : 0;
      case "Landroid/content/MutableContextWrapper;.rebase(Landroid/content/ContextWrapper;Landroid/content/Context;)V" -> { ((Vm.Obj) a[0]).data = a[1]; yield null; }
      case "Landroid/app/Fragment;.privately(Landroid/view/LayoutInflater;Landroid/view/LayoutInflater$Factory2;)V" -> { ((Layouts) ((Vm.Obj) a[0]).data).owner = a[1]; yield null; }
      case TestInput.MANAGER + ".injectInputEvent(Landroid/view/InputEvent;I)Z" -> TestInput.manager(vm, (Vm.Obj) a[1], (int) a[2]);
      case "Landroid/view/InputDevice;.getSensorManager()Landroid/hardware/SensorManager;" -> vm.framework.context.instance("Landroid/hardware/SensorManager;");
      case "Landroid/view/InputDevice;.getVibratorManager()Landroid/os/VibratorManager;" -> vm.framework.context.instance("Landroid/os/VibratorManager;");
      case "Landroid/app/ActivityThread;.packageName()Ljava/lang/String;" -> vm.framework.context.pkg;
      case "Landroid/app/ActivityThread;.application()Landroid/app/Application;" -> vm.framework.app;
      case "Landroid/app/NotificationManager;.canUseFullScreenIntent()Z" -> vm.framework.context.permission("android.permission.USE_FULL_SCREEN_INTENT") == 0 ? 1 : 0;
      case "Landroid/app/NotificationManager;.sync(ILjava/lang/String;Landroid/service/notification/StatusBarNotification;Landroid/app/NotificationChannel;Landroid/app/NotificationChannelGroup;)V" -> {
        if (vm.processes != null) vm.processes.onLocalNotification((int) a[0], (String) a[1], (Vm.Obj) a[2], (Vm.Obj) a[3], (Vm.Obj) a[4]);
        yield null;
      }
      case "Landroid/provider/MediaStore;.canManageMedia(Landroid/content/Context;)Z" -> vm.framework.context.permission("android.permission.MANAGE_MEDIA") == 0 ? 1 : 0;
      case "Landroid/provider/MediaStore;.generation(Ljava/lang/String;)J" -> GuestMedia.generation(vm, (String) Interpreter.identity(a[0]));
      case Jobs.ENGINE + ".finished(" + Jobs.PARAMS + "Z)V" -> { Jobs.of(vm).finished((Vm.Obj) a[0], (int) a[1] != 0); yield null; }
      case Connectivity.MANAGER + ".wifiConnected()Z", Connectivity.WIFI + ".online()Z" ->
          Connectivity.radios(vm).wifiConnected() ? 1 : 0;
      case Connectivity.MANAGER + ".bandwidth(ZI)I" -> Connectivity.bandwidth(vm, (int) a[0] != 0, (int) a[1]);
      case Connectivity.MANAGER + ".mobileConnected()Z" -> Connectivity.radios(vm).mobileConnected() ? 1 : 0;
      case Connectivity.WIFI + ".enabled()Z" -> Connectivity.radios(vm).wifi() ? 1 : 0;
      case Connectivity.WIFI + ".signal()I" -> Connectivity.radios(vm).signal();
      case Connectivity.WIFI + ".setEnabled(Z)Z" -> Connectivity.setWifiFromApp(vm, (int) a[0] != 0) ? 1 : 0;
      case Connectivity.MANAGER + ".permitted()V" -> { Connectivity.permitted(vm); yield null; }
      case "Landroid/icu/util/TimeZone;.canonical(Ljava/lang/String;)Ljava/lang/String;" ->
          ZoneLinks.ids.get((String) Interpreter.identity(a[0]));
      case "Landroid/icu/text/DateTimePatternGenerator;.pattern(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;" -> pattern(Locale.forLanguageTag((String) a[0]), (String) a[1]);
      case "Landroid/icu/text/CompactDecimalFormat;.compact(Ljava/lang/String;ZLjava/lang/String;I)Ljava/lang/String;" -> {
        NumberFormat f = NumberFormat.getCompactNumberInstance(Locale.forLanguageTag((String) a[0]), (int) a[1] != 0 ? NumberFormat.Style.SHORT : NumberFormat.Style.LONG);
        f.setMaximumFractionDigits((int) a[3]);
        yield f.format(Double.parseDouble((String) a[2])); // a BigDecimal would lose its fraction digits here
      }
      case "Landroid/icu/lang/UCharacter;.hasBinaryProperty(II)Z" -> property((int) a[0], (int) a[1]) ? 1 : 0;
      case "Landroid/app/LocaleConfig;.resource()I" -> vm.framework.manifest == null || vm.framework.manifest.appInfo() == null ? 0 : vm.framework.manifest.appInfo().reference("localeConfig");
      case "Landroid/preference/PreferenceScreen;.theme(Landroid/content/Context;)I" -> vm.call(a[0], "getThemeResId", "()I");
      case "Landroid/app/DownloadManager;.online()Z", "Landroid/net/http/HttpRequest;.online()Z" -> Connectivity.online(vm) ? 1 : 0;
      case "Landroid/telephony/SmsManager;.permitted()V" -> {
        if (vm.framework.context.permission("android.permission.SEND_SMS") != 0) throw new Vm.Thrown(new SecurityException("Sending SMS message: this app needs android.permission.SEND_SMS"));
        yield null;
      }
      case "Landroid/graphics/Movie;.open([B)[Ljava/lang/Object;" -> {
        byte[] gif = (byte[]) a[0];
        Images.Movie movie = null;
        try { if ("image/gif".equals(Images.mime(gif))) movie = Images.movie(gif); } catch (java.io.IOException damaged) { /* null, as for no GIF */ }
        if (movie == null) yield null;
        Object[] out = (Object[]) Interpreter.newArray(vm, "[Ljava/lang/Object;", movie.frames().size() + 1);
        int[] times = new int[out.length - 1];
        for (int i = 0; i < times.length; i++) {
          out[i] = Bitmaps.peer(vm, movie.frames().get(i).pixels());
          times[i] = movie.frames().get(i).duration();
        }
        out[times.length] = times;
        yield out;
      }
      case "Landroid/media/ImageReader$Pixels;.buffer(Ljava/nio/ByteBuffer;IIIJ)Landroid/hardware/HardwareBuffer;" -> HardwareBuffers.image(vm, a);
      case "Landroid/media/CamcorderProfile;.dimensions(I)[I" ->
          Camera.enabled(vm) && ((int) a[0] == 0 || (int) a[0] == 1) ? Camera.of(vm).sizes.clone() : new int[0];
      case "Landroid/media/ImageReader;.open(II)Landroid/view/Surface;" -> Textures.reader(vm, a[0], (int) a[1], (int) a[2]);
      case "Landroid/media/ImageReader;.end(Landroid/view/Surface;)V" -> { ((GuestSurface) ((Vm.Obj) a[0]).data).end(); yield null; }
      case "Landroid/media/ImageWriter;.size(Landroid/view/Surface;)J" -> a[0] instanceof Vm.Obj s && s.data instanceof GuestSurface to && to.valid() ? (long) to.width() << 32 | to.height() : 0L;
      case "Landroid/media/ImageWriter;.producer(Landroid/view/Surface;)Landroid/view/Surface;" ->
          a[0] instanceof Vm.Obj s ? (s.data instanceof GuestSurface to ? to.wrapper() : vm.allocate(GuestSurface.SURFACE)) : null;
      case "Landroid/media/ImageWriter;.post(Landroid/view/Surface;[BII)V" -> { ((GuestSurface) ((Vm.Obj) a[0]).data).post((byte[]) a[1], (int) a[2], (int) a[3]); yield null; }
      default -> throw new UnsupportedOperationException("kit native " + owner + "." + key);
    };
  }

  /** The host's tzdb links. Only resolve to a zone whose rules are also available to the JDK. */
  private static final class ZoneLinks {
    static final Map<String, String> ids = load();
    private static Map<String, String> load() {
      Map<String, String> zones = new HashMap<>();
      for (String id : TimeZone.getAvailableIDs()) zones.put(id, id);
      try (var in = java.nio.file.Files.newBufferedReader(dev.apksim.ZoneData.system().zones().resolve("tzdata.zi"))) {
        for (String line; (line = in.readLine()) != null;) {
          if (!line.startsWith("L")) continue;
          String[] link = line.split("\\s+");
          if (link.length >= 3 && (link[0].equals("L") || link[0].equals("Link")) && zones.containsKey(link[1]))
            zones.put(link[2], link[1]);
        }
      } catch (java.io.IOException | SecurityException unavailable) { /* Some hosts only have the JDK's ids. */ }
      return zones;
    }
  }

  private static Object sharedMemory(Vm vm, String key, Object[] a) {
    final String pfd = Descriptors.PFD;
    return switch (key) {
      case "createFd(I)" + pfd -> Descriptors.wrapShared(vm, new Descriptors.SharedRegion((int) a[0]));
      case "isSharedFd(" + pfd + ")Z" -> sharedBlock(a[0]) != null ? 1 : 0;
      case "bytesFd(" + pfd + ")[B" -> {
        Descriptors.SharedBlock b = sharedBlock(a[0]);
        yield b == null ? null : b.bytes;
      }
      case "protectFd(" + pfd + ")I" -> {
        Descriptors.SharedBlock b = sharedBlock(a[0]);
        yield b == null ? 0 : b.protection();
      }
      case "setProtectFd(" + pfd + "I)Z" -> {
        Descriptors.SharedBlock b = sharedBlock(a[0]);
        yield b != null && b.setProtect((int) a[1]) ? 1 : 0;
      }
      default -> throw new UnsupportedOperationException("SharedMemory." + key);
    };
  }

  private static Descriptors.SharedBlock sharedBlock(Object pfd) {
    if (pfd instanceof Vm.Obj o && o.data instanceof Descriptors.Fd fd && !fd.closed && fd.input instanceof Descriptors.SharedBlock b && b.open()) {
      return b;
    }
    return null;
  }

  private static Object access(ArmMemory mem, String key, Object[] a) {
    return switch (key) {
      case "read(JI)J" -> mem.read((long) a[0], (int) a[1]);
      case "write(JIJ)V" -> { mem.write((long) a[0], (int) a[1], (long) a[2]); yield null; }
      case "read(J[BII)V" -> { mem.get((long) a[0], (byte[]) a[1], (int) a[2], (int) a[3]); yield null; }
      case "write(J[BII)V" -> { mem.put((long) a[0], (byte[]) a[1], (int) a[2], (int) a[3]); yield null; }
      default -> throw new UnsupportedOperationException("kit memory " + key);
    };
  }

  private static final String MEMORY = "Llibcore/io/Memory;";
  private static ArmMemory memory(Vm vm, Object address) {
    ArmRuntime arm = vm.natives.armRuntime();
    if (arm == null) throw new UnsupportedOperationException("libcore.io.Memory at 0x" + Long.toHexString((long) address) + " without translated native code");
    return arm.mem;
  }

  // JDK 19 and later choose a pattern from a skeleton. JDK 21 and later know emoji.
  private static MethodHandle newer(Class<?> owner, String name, Class<?> ret, Class<?>... args) {
    try { return MethodHandles.publicLookup().findStatic(owner, name, MethodType.methodType(ret, args)); }
    catch (NoSuchMethodException | IllegalAccessException older) { return null; }
  }
  private static final MethodHandle TEMPLATE = newer(DateTimeFormatterBuilder.class, "getLocalizedDateTimePattern", String.class, String.class, Chronology.class, Locale.class);

  /** The locale's pattern for the fields of an ICU skeleton, such as yMMMd or jm. */
  static String pattern(Locale locale, String skeleton) {
    StringBuilder date = new StringBuilder(), time = new StringBuilder();
    for (char c : skeleton.toCharArray()) {
      if (c == 'a' || c == 'b' || c == '\'' || c == ' ') continue; // the hour brings them
      if (c == 'J') throw new UnsupportedOperationException("date skeleton " + skeleton);
      if (c == 'L') c = 'M';
      if (c == 'c' || c == 'e') c = 'E';
      if (c == 'k') c = 'H';
      if (c == 'K') c = 'h';
      if (c == 'u') c = 'y';
      if (c == 'V' || c == 'O' || c == 'Z' || c == 'X' || c == 'x') c = 'z';
      ("jhHmsSAzvBC".indexOf(c) >= 0 ? time : date).append(c);
    }
    if (time.length() == 0) return part(locale, date.toString(), false);
    if (date.length() == 0) return part(locale, time.toString(), true);
    String day = plain(locale, FormatStyle.MEDIUM, null), hour = plain(locale, null, FormatStyle.SHORT), both = plain(locale, FormatStyle.MEDIUM, FormatStyle.SHORT);
    int d = both.indexOf(day), h = both.indexOf(hour);
    String first = part(locale, date.toString(), false), second = part(locale, time.toString(), true);
    if (d < 0 || h < 0) return first + ", " + second;
    return d < h ? first + both.substring(d + day.length(), h) + second : second + both.substring(h + hour.length(), d) + first;
  }

  private static String plain(Locale locale, FormatStyle date, FormatStyle time) {
    return DateTimeFormatterBuilder.getLocalizedDateTimePattern(date, time, IsoChronology.INSTANCE, locale);
  }

  private static int width(String text, char field) { int n = 0; for (char c : text.toCharArray()) if (c == field) n++; return n; }

  private static String part(Locale locale, String wanted, boolean time) {
    // In the order that skeletons are written.
    StringBuilder ordered = new StringBuilder();
    for (char f : "GyYQqMwWEDdgBjhHmsSAzvC".toCharArray()) ordered.append(String.valueOf(f).repeat(width(wanted, f)));
    String skeleton = ordered.toString(), found = null;
    if (skeleton.equals("m") || skeleton.equals("s") || skeleton.equals("mm") || skeleton.equals("ss")) return skeleton;
    if (TEMPLATE != null) {
      String fraction = "S".repeat(width(skeleton, 'S')), known = skeleton.replace("S", "");
      try { found = (String) TEMPLATE.invoke(known, (Chronology) IsoChronology.INSTANCE, locale); }
      catch (java.time.DateTimeException | IllegalArgumentException none) { found = null; }
      catch (Throwable t) { throw new IllegalStateException(t); }
      if (found != null && !fraction.isEmpty()) found = found.replaceFirst("(s+)", "$1." + fraction);
    }
    return widths(found != null ? found : derive(locale, skeleton, time), skeleton);
  }

  /** The fields as wide as they were asked for: the pattern of yMMMd serves yMMMMd too. */
  private static String widths(String pattern, String skeleton) {
    StringBuilder out = new StringBuilder();
    boolean quoted = false;
    for (int i = 0, end; i < pattern.length(); i = end) {
      char c = pattern.charAt(i);
      for (end = i + 1; end < pattern.length() && pattern.charAt(end) == c && c != '\''; ) end++;
      int n = end - i;
      if (c == '\'') quoted = !quoted;
      if (!quoted) {
        char field = c == 'L' ? 'M' : c == 'c' || c == 'e' ? 'E' : c;
        int asked = width(skeleton, field);
        // Between numbers and names only the locale's own pattern may choose. Names only change length.
        if (field == 'M' && asked >= 3 && n >= 3) n = asked;
        else if (field == 'E' && asked > 0) n = asked < 3 ? 3 : asked;
        else if ((field == 'd' || field == 'M') && asked == 2 && n == 1) n = 2;
        else if (field == 'y' && asked == 2) n = 2;
      }
      out.append(String.valueOf(c).repeat(n));
    }
    return out.toString();
  }

  /** From the locale's full patterns, without the fields nobody asked for. */
  private static String derive(Locale locale, String skeleton, boolean time) {
    int months = width(skeleton, 'M');
    String full = time ? plain(locale, null, FormatStyle.MEDIUM) : plain(locale, months > 0 && months < 3 ? FormatStyle.SHORT : width(skeleton, 'E') > 0 ? FormatStyle.FULL : FormatStyle.LONG, null);
    boolean twelve = full.indexOf('h') >= 0 || full.indexOf('K') >= 0;
    if (width(skeleton, 'h') > 0 && !twelve) full = full.replaceAll("H+", "h") + " a";
    if (width(skeleton, 'H') > 0 && twelve) full = full.replaceAll("[hK]+", "HH").replaceAll("[\\s\u00a0\u202f]*a+[\\s\u00a0\u202f]*", "");
    String want = skeleton.replace('j', full.indexOf('H') >= 0 ? 'H' : 'h');
    StringBuilder out = new StringBuilder(), between = new StringBuilder();
    boolean quoted = false, dropped = false;
    Set<Character> done = new HashSet<>();
    for (int i = 0, end; i < full.length(); i = end) {
      char c = full.charAt(i);
      for (end = i + 1; end < full.length() && full.charAt(end) == c && c != '\''; ) end++;
      if (c == '\'') quoted = !quoted;
      boolean letter = !quoted && c != '\'' && (c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z');
      if (!letter) { if (!dropped) between.append(full, i, end); continue; }
      char field = c == 'L' ? 'M' : c == 'K' ? 'h' : c;
      if (want.indexOf(field) >= 0 || field == 'a' && want.indexOf('h') >= 0) {
        if (out.length() > 0) out.append(between);
        out.append(full, i, field == 'y' && end - i == 2 && width(want, 'y') != 2 ? i + 1 : end); // the short date has two digits of the year
        done.add(field);
        between.setLength(0);
        dropped = false;
      } else { // what follows a field goes with it: "MMMM d, y" without the day is "MMMM y". Before one of time: "h:mm:ss a"
        dropped = !time;
        if (time || out.length() == 0) between.setLength(0);
      }
    }
    if (time && want.indexOf('z') >= 0 && done.add('z')) out.append(" z");
    for (char f : want.toCharArray()) if (done.add(f)) throw new UnsupportedOperationException("date skeleton " + skeleton + " in " + locale.toLanguageTag());
    return out.toString();
  }

  private static final MethodHandle[] EMOJI = new MethodHandle[6];
  static {
    String[] names = {"isEmoji", "isEmojiPresentation", "isEmojiModifier", "isEmojiModifierBase", "isEmojiComponent", "isExtendedPictographic"};
    for (int i = 0; i < names.length; i++) EMOJI[i] = newer(Character.class, names[i], boolean.class, int.class);
  }

  private static boolean property(int c, int property) {
    int emoji = switch (property) { case 57 -> 0; case 58 -> 1; case 59 -> 2; case 60 -> 3; case 61 -> 4; case 64 -> 5; default -> -1; };
    if (emoji >= 0 && EMOJI[emoji] != null) try { return (boolean) EMOJI[emoji].invokeExact(c); } catch (Throwable t) { throw new IllegalStateException(t); }
    return switch (property) {
      case 0 -> Character.isAlphabetic(c);
      case 15 -> Character.isUnicodeIdentifierPart(c);
      case 16 -> Character.isUnicodeIdentifierStart(c);
      case 17 -> Character.isIdeographic(c);
      case 22 -> Character.isLowerCase(c);
      case 30 -> Character.isUpperCase(c);
      case 31 -> Character.isSpaceChar(c) || c >= 9 && c <= 13 || c == 0x85;
      default -> throw new UnsupportedOperationException("UCharacter.hasBinaryProperty " + property);
    };
  }

  private KitNatives() {}
}
