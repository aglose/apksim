package dev.apksim;

import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.function.Function;

/**
 * JNI entry points for the standalone Linux bridge. The symbols in native/linux/jnibridge_linux.c
 * expect this binary name. Defined only in a GuestNatives loader, never beside the default runtime.
 */
public final class ElfLoader {
  private ElfLoader() {}

  public static native void nativeInstallInitHook();
  public static native void nativeMainTid(int tid);
  private static native long nativeLoad(String path, String directory, long space);
  private static native long[] nativeLocalGroup(long module);
  private static native String nativeJavaSymbols(long module);
  private static native void nativeBind(long module, Class<?> owner, String name, String descriptor, String symbol);
  private static native void nativeOnLoad(long module, ClassLoader loader);
  private static final Set<Long> bound = new HashSet<>();

  public static void open(String path, String dir, Function<String, Map<String, Integer>> declarations)
      throws ClassNotFoundException {
    long module = nativeLoad(path, dir, 0);
    long[] group = nativeLocalGroup(module);
    // A root's exports win over a dependency's. Never rebind a dependency after RegisterNatives.
    for (int i = group.length - 1; i >= 0; i--) {
      if (!bound.add(group[i])) continue;
      for (String symbol : nativeJavaSymbols(group[i]).split("\n")) {
        if (symbol.startsWith("Java_")) bind(group[i], symbol, declarations);
      }
    }
    nativeOnLoad(module, ElfLoader.class.getClassLoader());
  }

  private static void bind(long module, String symbol, Function<String, Map<String, Integer>> declarations)
      throws ClassNotFoundException {
    // Try each possible class boundary. Compare the entire JNI suffix with the DEX declarations,
    // avoiding reflective resolution of unrelated native signatures referring to Android types.
    StringBuilder name = new StringBuilder();
    for (int i = 5; i < symbol.length(); i++) {
      char c = symbol.charAt(i);
      if (c != '_') {
        name.append(c);
        continue;
      }
      if (i + 1 < symbol.length()) {
        char suffix = symbol.charAt(i + 1);
        if (suffix == '1') { name.append('_'); i++; continue; }
        if (suffix == '0') {
          if (i + 6 > symbol.length()) return;
          try { name.append((char) Integer.parseInt(symbol, i + 2, i + 6, 16)); }
          catch (NumberFormatException e) { return; }
          i += 5;
          continue;
        }
      }
      Map<String, Integer> methods = declarations.apply("L" + name + ";");
      if (methods != null) {
        String suffix = symbol.substring(i + 1);
        for (var entry : methods.entrySet()) {
          String key = entry.getKey();
          int flags = entry.getValue();
          int paren = key.indexOf('(');
          String method = key.substring(0, paren), descriptor = key.substring(paren);
          String shortName = mangle(method);
          if (!suffix.equals(shortName) && !suffix.equals(shortName + "__" +
              mangle(descriptor.substring(1, descriptor.indexOf(')'))))) continue;
          if (key.equals("finalize()V")) continue;
          String peer = peerMethodName(method, descriptor, flags);
          if (peer == null) continue;
          ClassLoader loader = ElfLoader.class.getClassLoader();
          Class<?> owner = Class.forName(name.toString().replace('/', '.'), false, loader);
          if (owner.getClassLoader() == loader) nativeBind(module, owner, peer, descriptor, symbol);
        }
      }
      name.append('/');
    }
  }

  private static String peerMethodName(String name, String descriptor, int flags) {
    if (!name.startsWith("<")) return name;
    if (name.equals("<clinit>") && descriptor.equals("()V") && (flags & 8) != 0) return "$apksim$clinit";
    if (name.equals("<init>") && (flags & 8) == 0) return "$apksim$init";
    return null;
  }

  private static String mangle(String name) {
    StringBuilder result = new StringBuilder();
    for (char c : name.toCharArray()) {
      if (c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9') result.append(c);
      else result.append(switch (c) {
        case '/' -> "_";
        case '_' -> "_1";
        case ';' -> "_2";
        case '[' -> "_3";
        default -> "_0" + java.util.HexFormat.of().toHexDigits(c);
      });
    }
    return result.toString();
  }
}
