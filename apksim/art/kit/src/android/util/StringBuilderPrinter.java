package android.util;

public class StringBuilderPrinter implements Printer {
  private final StringBuilder out;
  public StringBuilderPrinter(StringBuilder out) { this.out = out; }
  @Override public void println(String line) {
    out.append(line);
    if (!line.endsWith("\n")) out.append('\n');
  }
}
