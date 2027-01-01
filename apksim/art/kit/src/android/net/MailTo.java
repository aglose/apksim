package android.net;

import java.util.HashMap;
import java.util.Locale;
import java.util.Map;

/** A mailto: address in its parts. */
@Deprecated public class MailTo {
  public static final String MAILTO_SCHEME = "mailto:";
  private final HashMap<String, String> headers = new HashMap<>();

  private MailTo() {}

  public static boolean isMailTo(String url) { return url != null && url.startsWith(MAILTO_SCHEME); }

  public static MailTo parse(String url) throws ParseException {
    if (url == null) throw new NullPointerException();
    if (!isMailTo(url)) throw new ParseException("Not a mailto scheme");
    String rest = url.substring(MAILTO_SCHEME.length());
    int hash = rest.indexOf('#'), mark;
    if (hash >= 0) rest = rest.substring(0, hash);
    mark = rest.indexOf('?');
    MailTo out = new MailTo();
    String address = mark < 0 ? rest : rest.substring(0, mark);
    if (mark >= 0) for (String pair : rest.substring(mark + 1).split("&")) {
      if (pair.isEmpty()) continue;
      String[] both = pair.split("=", 2);
      out.headers.put(Uri.decode(both[0]).toLowerCase(Locale.ROOT), both.length > 1 ? Uri.decode(both[1]) : null);
    }
    address = Uri.decode(address);
    String to = out.getTo();
    if (to != null) address = address.isEmpty() ? to : address + ", " + to;
    out.headers.put("to", address);
    return out;
  }

  public String getTo() { return headers.get("to"); }
  public String getCc() { return headers.get("cc"); }
  public String getSubject() { return headers.get("subject"); }
  public String getBody() { return headers.get("body"); }
  public Map<String, String> getHeaders() { return headers; }
  @Override public String toString() {
    StringBuilder out = new StringBuilder(MAILTO_SCHEME).append('?');
    for (Map.Entry<String, String> e : headers.entrySet()) out.append(Uri.encode(e.getKey())).append('=').append(Uri.encode(e.getValue())).append('&');
    return out.toString();
  }
}
