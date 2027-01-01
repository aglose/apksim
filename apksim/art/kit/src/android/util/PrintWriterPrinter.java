package android.util;

public class PrintWriterPrinter implements Printer {
  private final java.io.PrintWriter out;
  public PrintWriterPrinter(java.io.PrintWriter out) { this.out = out; }
  @Override public void println(String line) { out.println(line); }
}
