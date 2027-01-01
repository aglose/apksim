package android.net.http;

import java.util.List;
import java.util.Map;

/** Header fields, in order. */
public abstract class HeaderBlock {
  public HeaderBlock() {}
  public abstract List<Map.Entry<String, String>> getAsList();
  public abstract Map<String, List<String>> getAsMap();
}
