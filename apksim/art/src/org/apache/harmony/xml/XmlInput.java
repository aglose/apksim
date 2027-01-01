package org.apache.harmony.xml;

import java.io.IOException;
import org.xml.sax.InputSource;

/** GuestDocuments opens addresses in the guest. Snapshot the streams before passing them on,
 * since an app can override InputSource's getters. A later read of the same source must never
 * leave a host parser with just an address to open. */
public final class XmlInput {
  private XmlInput() {}

  public static InputSource streams(InputSource in) throws IOException {
    InputSource copy = new InputSource();
    copy.setCharacterStream(in.getCharacterStream());
    if (copy.getCharacterStream() == null) copy.setByteStream(in.getByteStream());
    if (copy.getCharacterStream() == null && copy.getByteStream() == null) throw new IOException("No input stream");
    copy.setPublicId(in.getPublicId());
    copy.setSystemId(in.getSystemId());
    copy.setEncoding(in.getEncoding());
    return copy;
  }
}
