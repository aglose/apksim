package dev.apksim.net;

import java.nio.charset.StandardCharsets;

/** Queue a complete exchange behind a blocked decoder, without opening a socket. */
public final class Backlog {
  public static void queue(Runnable gate) {
    Tap.sync(gate, 0);
    Tap.Conn c = new Tap.Conn(null, "synthetic.invalid", 80, false, 0);
    byte[] request = "GET /tail HTTP/1.1\r\nHost: synthetic.invalid\r\n\r\n".getBytes(StandardCharsets.US_ASCII);
    byte[] reply = "HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nTAIL".getBytes(StandardCharsets.US_ASCII);
    c.feed(true, request, 0, request.length);
    c.feed(false, reply, 0, reply.length);
    c.end(true, null);
  }
}
