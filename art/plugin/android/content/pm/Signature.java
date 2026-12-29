package android.content.pm;

import java.util.Arrays;
import java.util.HexFormat;

public class Signature {
  private final byte[] bytes;

  public Signature(byte[] certificate) {
    this.bytes = certificate.clone();
  }

  public Signature(String hex) {
    this.bytes = HexFormat.of().parseHex(hex);
  }

  public byte[] toByteArray() { return bytes.clone(); }
  public String toCharsString() { return HexFormat.of().formatHex(bytes); }
  @Override public boolean equals(Object o) { return o instanceof Signature s && Arrays.equals(bytes, s.bytes); }
  @Override public int hashCode() { return Arrays.hashCode(bytes); }
}
