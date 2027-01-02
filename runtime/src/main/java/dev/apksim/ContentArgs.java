package dev.apksim;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** The command line of `content`, which the ContentCommand of each engine runs. It takes what a device's takes, and says the same of what it does not. */
public final class ContentArgs {
  public static final String SHELL_PACKAGE = "com.android.shell";
  private static final String WHERE = "android:query-arg-sql-selection", SORT = "android:query-arg-sql-sort-order";
  private static final String USAGE = """
      usage: adb shell content [subcommand] [options]

      usage: adb shell content insert --uri <URI> --bind <BINDING> [--bind <BINDING>...] [--extra <BINDING>...]
      usage: adb shell content update --uri <URI> --bind <BINDING> [--bind <BINDING>...] [--where <WHERE>] [--extra <BINDING>...]
      usage: adb shell content delete --uri <URI> [--where <WHERE>] [--extra <BINDING>...]
      usage: adb shell content query --uri <URI> [--projection <PROJECTION>] [--where <WHERE>] [--sort <SORT_ORDER>] [--extra <BINDING>...]
      usage: adb shell content call --uri <URI> --method <METHOD> [--arg <ARG>] [--extra <BINDING>...]
      usage: adb shell content read --uri <URI>
      usage: adb shell content gettype --uri <URI>
        <BINDING> is <COLUMN_NAME>:<TYPE>:<COLUMN_VALUE>, where TYPE is b, s, i, l, f, d or n, and \\: is a colon
      """;

  public final String op;
  public final String uri;
  public final String[] projection;
  public final String method;
  public final String arg;
  /** --bind: Boolean, String, Integer, Long, Float, Double or null. */
  public final Map<String, Object> values = new LinkedHashMap<>();
  /** --extra, and --where and --sort under the names that a provider gets them by. */
  public final Map<String, Object> extras = new LinkedHashMap<>();

  /** Throws IllegalArgumentException with all that `content` prints then. */
  public static ContentArgs parse(List<String> a) {
    try {
      return new ContentArgs(a);
    } catch (IllegalArgumentException e) {
      throw new IllegalArgumentException(USAGE + "\n[ERROR] " + e.getMessage() + "\n");
    }
  }

  private ContentArgs(List<String> a) {
    op = a.isEmpty() ? null : a.get(0);
    List<String> takes = switch (String.valueOf(op)) {
      case "insert" -> List.of("--bind", "--extra");
      case "update" -> List.of("--where", "--bind", "--extra");
      case "delete" -> List.of("--where", "--extra");
      case "query" -> List.of("--projection", "--where", "--sort", "--extra");
      case "call" -> List.of("--method", "--arg", "--extra");
      case "read", "gettype" -> List.of();
      default -> throw new IllegalArgumentException("Unsupported operation: " + op);
    };
    String to = null, columns = null, name = null, with = null;
    for (int i = 1; i < a.size(); i++) {
      String option = a.get(i);
      if (!option.equals("--uri") && !option.equals("--user") && !takes.contains(option)) throw new IllegalArgumentException("Unsupported argument: " + option);
      String value = ++i < a.size() ? a.get(i) : null;
      if (option.equals("--bind") || option.equals("--extra")) {
        bind(option.equals("--bind") ? values : extras, value);
        continue;
      }
      if (value == null || value.isEmpty() || value.startsWith("--")) throw new IllegalArgumentException("No value for argument: " + option);
      switch (option) {
        case "--uri" -> to = value;
        case "--user" -> Integer.parseInt(value); // there is one
        case "--where" -> extras.put(WHERE, value);
        case "--sort" -> extras.put(SORT, value);
        case "--projection" -> columns = value;
        case "--method" -> name = value;
        default -> with = value;
      }
    }
    if (to == null) throw new IllegalArgumentException("Content provider URI not specified. Did you specify --uri argument?");
    if (takes.contains("--bind") && values.isEmpty()) throw new IllegalArgumentException("Bindings not specified. Did you specify --bind argument(s)?");
    if (op.equals("call") && name == null) throw new IllegalArgumentException("Content provider method not specified.");
    uri = to;
    projection = columns == null ? null : columns.split("\\s*:\\s*");
    method = name;
    arg = with;
  }

  /** apksim's own answer, where a provider would see the app itself as its caller. */
  public static String elsewhere(String provider, String process) {
    return "Provider " + provider + " runs in the process " + process + ", which content can't ask";
  }

  /** NAME:TYPE:VALUE. A backslash keeps the character after it. */
  private static void bind(Map<String, Object> to, String binding) {
    List<String> parts = new ArrayList<>();
    StringBuilder part = new StringBuilder();
    for (int i = 0; binding != null && i < binding.length(); i++) {
      char c = binding.charAt(i);
      if (c == ':') {
        parts.add(part.toString());
        part.setLength(0);
      } else {
        if (c == '\\' && ++i == binding.length()) throw new IllegalArgumentException("Invalid escaping");
        part.append(binding.charAt(i));
      }
    }
    parts.add(part.toString());
    if (parts.size() != 3) throw new IllegalArgumentException("Binding not well formed: " + binding);
    String type = parts.get(1), value = parts.get(2);
    to.put(parts.get(0), switch (type.toLowerCase(java.util.Locale.ROOT)) {
      case "s" -> value;
      case "b" -> Boolean.parseBoolean(value);
      case "i" -> Integer.parseInt(value);
      case "l" -> Long.parseLong(value);
      case "f" -> Float.parseFloat(value);
      case "d" -> Double.parseDouble(value);
      case "n" -> null;
      default -> throw new IllegalArgumentException("Unsupported type: " + type);
    });
  }
}
