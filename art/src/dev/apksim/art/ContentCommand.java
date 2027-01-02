package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.util.*;
import java.util.concurrent.*;

import static java.nio.charset.StandardCharsets.UTF_8;

/**
 * `adb shell content`: asks a content provider as the shell user, in the words and with the text of a device's. The default
 * engine has a class of this name too. The provider runs on the main thread, or for a test's executeShellCommand where the test does.
 */
final class ContentCommand {
  private static final String U = "Landroid/net/Uri;", S = "Ljava/lang/String;", B = "Landroid/os/Bundle;", VALUES = Providers.VALUES;
  private static final int SHELL = 2000;
  private static final String USAGE = """
      usage: content [subcommand] [options]

      usage: content insert --uri <URI> --bind <BINDING> [--bind <BINDING>...]
      usage: content update --uri <URI> [--where <WHERE>] --bind <BINDING> [--bind <BINDING>...]
      usage: content delete --uri <URI> [--where <WHERE>]
      usage: content query --uri <URI> [--projection <PROJECTION>] [--where <WHERE>] [--sort <SORT_ORDER>]
      usage: content call --uri <URI> --method <METHOD> [--arg <ARG>] [--extra <BINDING>...]
      usage: content read --uri <URI>
      usage: content gettype --uri <URI>
        <BINDING> is <COLUMN_NAME>:<TYPE>:<COLUMN_VALUE> with TYPE b, s, i, l, f, d or n
      """;

  private final Vm vm;
  private final String op;
  private final Map<String, String> given = new HashMap<>();
  private final List<String[]> binds = new ArrayList<>();

  private ContentCommand(Vm vm, List<String> a) {
    this.vm = vm;
    op = a.isEmpty() ? "" : a.get(0);
    List<String> takes = switch (op) {
      case "insert" -> List.of("--bind");
      case "update" -> List.of("--where", "--bind");
      case "delete" -> List.of("--where");
      case "query" -> List.of("--projection", "--where", "--sort");
      case "call" -> List.of("--method", "--arg", "--extra");
      case "read", "gettype" -> List.of();
      default -> throw new IllegalArgumentException("Unsupported operation: " + op);
    };
    for (int i = 1; i < a.size(); i++) {
      String option = a.get(i);
      if (!option.equals("--uri") && !option.equals("--user") && !takes.contains(option)) throw new IllegalArgumentException("Unsupported argument: " + option);
      if (++i == a.size()) throw new IllegalArgumentException("No value for argument: " + option);
      if (option.equals("--bind") || option.equals("--extra")) binds.add(binding(a.get(i)));
      else given.put(option, a.get(i)); // --user: there is one
    }
    if (!given.containsKey("--uri")) throw new IllegalArgumentException("Content provider URI not specified. Did you specify --uri argument?");
    if (takes.contains("--bind") && binds.isEmpty()) throw new IllegalArgumentException("Bindings not specified. Did you specify --bind argument(s)?");
    if (op.equals("call") && !given.containsKey("--method")) throw new IllegalArgumentException("Content provider method not specified.");
  }

  /** NAME:TYPE:VALUE; the value may have colons, and `n` has none. */
  private static String[] binding(String s) {
    String[] parts = s.split(":", 3);
    if (parts.length < 2 || parts[0].isEmpty() || !parts[1].matches("[bsilfdn]") || parts.length < 3 && !parts[1].equals("n"))
      throw new IllegalArgumentException("Binding not well formed: " + s);
    return parts;
  }

  static byte[] run(Vm vm, List<String> a) throws IOException {
    ContentCommand command;
    try { command = new ContentCommand(vm, a); }
    catch (IllegalArgumentException e) { throw AdbTools.Exit.answer(1, "[ERROR] " + e.getMessage() + "\n\n" + USAGE); }
    if (vm.threads.isMain() || vm.instrumentation != null) return command.ask();
    var result = new CompletableFuture<byte[]>();
    vm.framework.loopers.postMain(() -> {
      try { result.complete(command.ask()); }
      catch (IOException | RuntimeException e) { result.completeExceptionally(e); }
    });
    try { return result.get(30, TimeUnit.SECONDS); }
    catch (ExecutionException e) { throw e.getCause() instanceof IOException io ? io : new IOException(e.getCause()); }
    catch (TimeoutException e) { throw new IOException("content: the app's main thread did not answer"); }
    catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new IOException("content: interrupted", e);
    }
  }

  /** The provider sees the shell as its caller, as on a device. */
  private byte[] ask() throws IOException {
    GuestUri uri = new GuestUri(given.get("--uri"));
    Object[] said = new Object[1];
    try {
      reachable(uri);
      Binders.runWithCallingUid(SHELL, () -> said[0] = answer(GuestUri.peer(uri)));
      return said[0] instanceof byte[] bytes ? bytes : ((String) said[0]).getBytes(UTF_8);
    } catch (RuntimeException e) {
      String why = e instanceof Vm.Thrown thrown ? String.valueOf(vm.call(thrown.value, "toString", "()" + S)) : e.toString();
      throw AdbTools.Exit.answer(1, "Error while accessing provider:" + uri.authority() + "\n" + why + "\n");
    }
  }

  private void reachable(GuestUri uri) {
    String authority = uri.authority();
    ArtManifest.Info info = Packages.provider(vm, authority);
    boolean there = "content".equals(uri.scheme()) && authority != null && (info != null ? Packages.of(vm).enabled(info)
        : "media".equals(authority) || Providers.findLocal(vm, authority) != null);
    if (!there) throw new IllegalStateException("Could not find provider: " + authority);
    if (info == null) return; // one of apksim's own
    if (!info.flag("exported", false))
      throw new SecurityException("Permission Denial: opening provider " + info.name() + " from (null) (pid=" + Processes.pid() + ", uid=" + SHELL
          + ") that is not exported from UID " + Processes.uid(vm));
    if (vm.processes == null && Providers.findLocal(vm, authority) == null)
      throw new IllegalStateException("Provider " + info.name() + " runs in the process " + info.process() + ", which needs --processes declared");
  }

  private Object answer(Obj uri) {
    Object resolver = vm.call(vm.framework.app, "getContentResolver", "()" + Providers.RESOLVER);
    String where = given.get("--where");
    switch (op) {
      case "insert" -> vm.call(resolver, op, "(" + U + VALUES + ")" + U, uri, values(VALUES));
      case "update" -> vm.call(resolver, op, "(" + U + VALUES + S + "[" + S + ")I", uri, values(VALUES), where, null);
      case "delete" -> vm.call(resolver, op, "(" + U + S + "[" + S + ")I", uri, where, null);
      case "query" -> {
        Object columns = null;
        if (given.get("--projection") != null) {
          String[] names = given.get("--projection").split(":+");
          columns = Interpreter.newArray(vm, "[" + S, names.length);
          System.arraycopy(names, 0, (Object[]) columns, 0, names.length);
        }
        Object cursor = vm.call(resolver, op, "(" + U + "[" + S + S + "[" + S + S + ")Landroid/database/Cursor;", uri, columns, where, null, given.get("--sort"));
        if (cursor == null) return "No result found.\n";
        try { return rows(cursor); } finally { vm.call(cursor, "close", "()V"); }
      }
      case "gettype" -> { return "Result: " + vm.call(resolver, "getType", "(" + U + ")" + S, uri) + "\n"; }
      case "read" -> {
        Object in = vm.call(resolver, "openInputStream", "(" + U + ")Ljava/io/InputStream;", uri);
        try { return vm.call(in, "readAllBytes", "()[B"); } finally { vm.call(in, "close", "()V"); }
      }
      default -> {
        Object result = vm.call(resolver, op, "(" + U + S + S + B + ")" + B, uri, given.get("--method"), given.get("--arg"), binds.isEmpty() ? null : values(B));
        return "Result: " + (result == null ? null : vm.call(result, "toString", "()" + S)) + "\n";
      }
    }
    return "";
  }

  private String rows(Object cursor) {
    StringBuilder out = new StringBuilder();
    int columns = (int) vm.call(cursor, "getColumnCount", "()I");
    for (int row = 0; (int) vm.call(cursor, "moveToNext", "()Z") != 0; row++) {
      out.append("Row: ").append(row).append(' ');
      for (int i = 0; i < columns; i++) {
        out.append(i == 0 ? "" : ", ").append(vm.call(cursor, "getColumnName", "(I)" + S, i)).append('=');
        out.append(switch ((int) vm.call(cursor, "getType", "(I)I", i)) {
          case 0 -> "NULL";
          case 1 -> vm.call(cursor, "getLong", "(I)J", i);
          case 2 -> Float.intBitsToFloat((int) vm.call(cursor, "getFloat", "(I)F", i));
          case 4 -> "BLOB";
          default -> vm.call(cursor, "getString", "(I)" + S, i);
        });
      }
      out.append('\n');
    }
    return out.isEmpty() ? "No result found.\n" : out.toString();
  }

  /** The bindings as ContentValues, or as a Bundle, which keeps int and float. */
  private Object values(String type) {
    Object to = vm.construct(type);
    boolean bundle = type.equals(B);
    for (String[] b : binds) {
      Object value = switch (b[1]) {
        case "b" -> Boolean.parseBoolean(b[2]);
        case "i" -> bundle ? (Object) Integer.parseInt(b[2]) : (Object) Long.parseLong(b[2]);
        case "l" -> Long.parseLong(b[2]);
        case "f" -> bundle ? (Object) Float.parseFloat(b[2]) : (Object) Double.parseDouble(b[2]);
        case "d" -> Double.parseDouble(b[2]);
        case "n" -> null;
        default -> b[2];
      };
      if (bundle) ((Extras) ((Obj) to).data).values.put(b[0], value);
      else if (value == null) vm.call(to, "putNull", "(" + S + ")V", b[0]);
      else {
        String box = value.getClass().descriptorString();
        vm.call(to, "put", "(" + S + box + ")V", b[0], value);
      }
    }
    return to;
  }
}
