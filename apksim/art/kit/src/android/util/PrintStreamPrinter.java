package android.util;

public class PrintStreamPrinter implements Printer {
  private final java.io.PrintStream out;
  public PrintStreamPrinter(java.io.PrintStream out) { this.out = out; }
  @Override public void println(String line) { out.println(line); }
}
