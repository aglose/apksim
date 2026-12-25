package dev.apksim.client;

import java.nio.charset.StandardCharsets;
import java.util.Arrays;

/**
 * How a device shell command ended.
 *
 * @param status its exit status: 0 when it worked
 * @param output what it printed, errors included, byte for byte; {@link #text} has it as text
 * @param truncated whether it printed more than {@code output} has, which is the first 256 KB
 */
public record ApksimShellResult(int status, byte[] output, boolean truncated) {

  /** What it printed, as UTF-8. */
  public String text() {
    return new String(output, StandardCharsets.UTF_8);
  }

  /** By the bytes printed, where a record would compare the arrays themselves. */
  @Override
  public boolean equals(Object o) {
    return o instanceof ApksimShellResult r && status == r.status && truncated == r.truncated && Arrays.equals(output, r.output);
  }

  @Override
  public int hashCode() {
    return 31 * (31 * status + Boolean.hashCode(truncated)) + Arrays.hashCode(output);
  }

  /** For a message: the start of what it printed. */
  @Override
  public String toString() {
    String text = text();
    return "exit " + status + ": " + (text.length() > 1000 ? text.substring(0, 1000) + "..." : text) + (truncated ? " (truncated)" : "");
  }
}
