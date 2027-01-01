package android.webkit;

/** The text and optional ports passed to a WebMessageCallback. */
public class WebMessage {
  private final String data;
  private final WebMessagePort[] ports;

  public WebMessage(String data) { this(data, null); }
  public WebMessage(String data, WebMessagePort[] ports) {
    this.data = data;
    this.ports = ports;
  }
  public String getData() { return data; }
  public WebMessagePort[] getPorts() { return ports; }
}
