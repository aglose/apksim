package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.ContentArgs;
import dev.apksim.art.Vm.Obj;
import java.util.List;
import java.util.Map;

import static java.nio.charset.StandardCharsets.UTF_8;

/**
 * `adb shell content`: asks a content provider as the shell user, in the words and with the text of a device's, which ends with 0 whatever went
 * wrong. The default engine has a class of this name too. The provider runs on the shell's thread, as it would on a binder thread.
 */
final class ContentCommand {
  private static final String U = "Landroid/net/Uri;", S = "Ljava/lang/String;", B = "Landroid/os/Bundle;", VALUES = Providers.VALUES;

  private final Vm vm;
  private final ContentArgs args;

  private ContentCommand(Vm vm, ContentArgs args) {
    this.vm = vm;
    this.args = args;
  }

  static byte[] run(Vm vm, List<String> a) {
    ContentCommand command;
    try { command = new ContentCommand(vm, ContentArgs.parse(a)); }
    catch (IllegalArgumentException e) { return e.getMessage().getBytes(UTF_8); }
    return command.ask();
  }

  /** The provider sees the shell as its caller, as on a device. */
  private byte[] ask() {
    GuestUri uri = new GuestUri(args.uri);
    Object[] said = new Object[1];
    try {
      reachable(uri);
      Binders.runWithCallingUid(Binders.SHELL, () -> said[0] = answer(GuestUri.peer(uri)));
      return said[0] instanceof byte[] bytes ? bytes : ((String) said[0]).getBytes(UTF_8);
    } catch (RuntimeException e) {
      String why = e instanceof Vm.Thrown thrown ? String.valueOf(vm.call(thrown.value, "toString", "()" + S)) : e.toString();
      return ("Error while accessing provider:" + uri.authority() + "\n" + why + "\n").getBytes(UTF_8);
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
      throw new SecurityException("Permission Denial: opening provider " + info.name() + " from (null) (pid=" + Processes.pid() + ", uid=" + Binders.SHELL
          + ") that is not exported from UID " + Processes.uid(vm));
    if (Providers.findLocal(vm, authority) == null) throw new IllegalStateException(ContentArgs.elsewhere(info.name(), info.process()));
  }

  private Object answer(Obj uri) {
    Object resolver = vm.call(vm.framework.app, "getContentResolver", "()" + Providers.RESOLVER);
    Obj extras = vm.construct(B);
    ((Extras) extras.data).values.putAll(args.extras);
    switch (args.op) {
      case "insert" -> vm.call(resolver, "insert", "(" + U + VALUES + B + ")" + U, uri, values(), extras);
      case "update" -> vm.call(resolver, "update", "(" + U + VALUES + B + ")I", uri, values(), extras);
      case "delete" -> vm.call(resolver, "delete", "(" + U + B + ")I", uri, extras);
      case "query" -> {
        Object columns = null;
        if (args.projection != null) {
          columns = Interpreter.newArray(vm, "[" + S, args.projection.length);
          System.arraycopy(args.projection, 0, (Object[]) columns, 0, args.projection.length);
        }
        Object cursor = vm.call(resolver, "query", "(" + U + "[" + S + B + "Landroid/os/CancellationSignal;)Landroid/database/Cursor;", uri, columns, extras, null);
        if (cursor == null) return "No result found.\n";
        try { return rows(cursor); } finally { vm.call(cursor, "close", "()V"); }
      }
      case "gettype" -> { return "Result: " + vm.call(resolver, "getType", "(" + U + ")" + S, uri) + "\n"; }
      case "read" -> {
        Object in = vm.call(resolver, "openInputStream", "(" + U + ")Ljava/io/InputStream;", uri);
        try { return vm.call(in, "readAllBytes", "()[B"); } finally { vm.call(in, "close", "()V"); }
      }
      default -> {
        Object result = vm.call(resolver, "call", "(" + U + S + S + B + ")" + B, uri, args.method, args.arg, extras);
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

  private Obj values() {
    Obj to = vm.construct(VALUES);
    for (Map.Entry<String, Object> e : args.values.entrySet()) {
      Object value = e.getValue();
      if (value == null) vm.call(to, "putNull", "(" + S + ")V", e.getKey());
      else vm.call(to, "put", "(" + S + value.getClass().descriptorString() + ")V", e.getKey(), value);
    }
    return to;
  }
}
