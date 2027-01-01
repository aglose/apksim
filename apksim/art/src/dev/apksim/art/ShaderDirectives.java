package dev.apksim.art;

import java.util.ArrayDeque;
import java.util.HashMap;
import java.util.Map;
import java.util.regex.Pattern;

/** GLSL conditional compilation and object macros. Reject expressions outside the supported subset. */
final class ShaderDirectives {
  private static final Pattern COMMENTS = Pattern.compile("//[^\\r\\n]*|/\\*(?s:.*?)\\*/");
  private static final Pattern WORD = Pattern.compile("[A-Za-z_][A-Za-z_0-9]*");
  private static final Pattern DEFINED = Pattern.compile("defined(?:\\s*\\(\\s*(\\w+)\\s*\\)|\\s+(\\w+))");
  private record Branch(boolean outer, boolean taken, boolean otherwise) {}

  private static IllegalArgumentException unsupported(String line) {
    return new IllegalArgumentException("Invalid or unsupported GLSL directive: " + line);
  }

  private static boolean condition(String text, Map<String, String> macros) {
    boolean invert = text.startsWith("!");
    if (invert) text = text.substring(1).strip();
    var defined = DEFINED.matcher(text);
    if (defined.matches())
      return invert != macros.containsKey(defined.group(1) == null ? defined.group(2) : defined.group(1));
    text = macros.getOrDefault(text, text);
    if (!text.matches("[0-9]+")) throw unsupported(text);
    return invert != (Integer.parseInt(text) != 0);
  }

  static String expand(String source) {
    if (source.indexOf('#') < 0) return source;
    Map<String, String> macros = new HashMap<>();
    macros.put("GL_ES", "1");
    macros.put("GL_OES_EGL_image_external", "1");
    macros.put("GL_OES_EGL_image_external_essl3", "1");
    ArrayDeque<Branch> stack = new ArrayDeque<>();
    boolean active = true;
    StringBuilder out = new StringBuilder();
    for (String raw : COMMENTS.matcher(source).replaceAll(" ").split("\\R")) {
      String line = raw.strip();
      if (!line.startsWith("#")) {
        if (active) {
          var words = WORD.matcher(line);
          int start = 0;
          while (words.find()) {
            out.append(line, start, words.start()).append(macros.getOrDefault(words.group(), words.group()));
            if (out.length() > 1 << 20) throw unsupported("expanded shader too large");
            start = words.end();
          }
          out.append(line, start, line.length()).append('\n');
        }
        continue;
      }
      String[] parts = line.substring(1).strip().split("\\s+", 2);
      String key = parts[0], rest = parts.length == 1 ? "" : parts[1];
      switch (key) {
        case "if", "ifdef", "ifndef" -> {
          if (!key.equals("if") && !WORD.matcher(rest).matches()) throw unsupported(line);
          boolean take = active && (key.equals("if") ? condition(rest, macros) : key.equals("ifdef") == macros.containsKey(rest));
          stack.push(new Branch(active, take, false));
          active = take;
        }
        case "else", "elif" -> {
          if (stack.isEmpty() || stack.peek().otherwise || key.equals("else") && !rest.isEmpty()) throw unsupported(line);
          Branch branch = stack.pop();
          active = branch.outer && !branch.taken && (key.equals("else") || condition(rest, macros));
          stack.push(new Branch(branch.outer, branch.taken || active, key.equals("else")));
        }
        case "endif" -> {
          if (stack.isEmpty() || !rest.isEmpty()) throw unsupported(line);
          active = stack.pop().outer;
        }
        default -> {
          if (!active) continue;
          switch (key) {
            case "version", "extension" -> out.append(line).append('\n'); // validated by SimpleShader
            case "define", "undef" -> {
              String[] pair = rest.split("\\s+", 2);
              String name = pair[0];
              if (!WORD.matcher(name).matches() || name.startsWith("GL_")) throw unsupported(line);
              if (key.equals("undef")) {
                if (pair.length != 1) throw unsupported(line);
                macros.remove(name);
              } else macros.put(name, pair.length == 1 ? "" : pair[1]);
            }
            default -> throw unsupported(line);
          }
        }
      }
    }
    if (!stack.isEmpty()) throw unsupported("missing #endif");
    return out.toString();
  }
}
