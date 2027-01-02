package android.webkit;

import java.io.InputStream;
import java.util.Map;

/** What an app answers for a page's request. */
public class WebResourceResponse {
  private String mime, encoding, reason;
  private int status;
  private Map<String, String> headers;
  private InputStream data;
  public WebResourceResponse(String mime, String encoding, InputStream data) {
    this.mime = mime;
    this.encoding = encoding;
    setData(data);
  }
  public WebResourceResponse(String mime, String encoding, int status, String reason, Map<String, String> headers, InputStream data) {
    this(mime, encoding, data);
    setStatusCodeAndReasonPhrase(status, reason);
    setResponseHeaders(headers);
  }
  public String getMimeType() { return mime; }
  public void setMimeType(String value) { mime = value; }
  public String getEncoding() { return encoding; }
  public void setEncoding(String value) { encoding = value; }
  public int getStatusCode() { return status; }
  public String getReasonPhrase() { return reason; }
  public void setStatusCodeAndReasonPhrase(int code, String phrase) {
    if (code < 100) throw new IllegalArgumentException("statusCode can't be less than 100.");
    if (code > 599) throw new IllegalArgumentException("statusCode can't be greater than 599.");
    if (code > 299 && code < 400) throw new IllegalArgumentException("statusCode can't be in the [300, 399] range.");
    if (phrase == null) throw new IllegalArgumentException("reasonPhrase can't be null.");
    if (phrase.trim().isEmpty()) throw new IllegalArgumentException("reasonPhrase can't be empty.");
    for (int i = 0; i < phrase.length(); i++) if (phrase.charAt(i) > 0x7f) throw new IllegalArgumentException("reasonPhrase can't contain non-ASCII characters.");
    status = code;
    reason = phrase;
  }
  public Map<String, String> getResponseHeaders() { return headers; }
  public void setResponseHeaders(Map<String, String> value) { headers = value; }
  public InputStream getData() { return data; }
  public void setData(InputStream value) {
    if (value != null && java.io.StringBufferInputStream.class.isAssignableFrom(value.getClass())) throw new IllegalArgumentException("StringBufferInputStream is deprecated and must not be passed to a WebResourceResponse");
    data = value;
  }
}
