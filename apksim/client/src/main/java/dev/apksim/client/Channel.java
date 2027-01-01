package dev.apksim.client;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.Closeable;
import java.io.DataInputStream;
import java.io.EOFException;
import java.io.IOException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;

/** One authenticated connection to an instance's control port: lines out, and lines or a stream's bytes in. */
final class Channel implements Closeable {
  private final Socket socket = new Socket();
  /** What follows the answers read so far: a reader of its own must take over after the last {@link #exchange}. */
  final DataInputStream in;

  Channel(int port, String token, int timeoutMs) throws IOException {
    try {
      socket.connect(new InetSocketAddress(InetAddress.getLoopbackAddress(), port), timeoutMs);
      socket.setTcpNoDelay(true);
      in = new DataInputStream(new BufferedInputStream(socket.getInputStream()));
      String answer = exchange("auth " + token, timeoutMs);
      if (!answer.equals("ok")) throw new IOException("the instance refused the client's token: " + answer);
    } catch (IOException e) {
      close();
      throw e;
    }
  }

  /** Sends one line and returns the line that answers it. */
  String exchange(String line, int timeoutMs) throws IOException {
    socket.setSoTimeout(timeoutMs);
    send(line);
    return line();
  }

  /** The next line. An {@link EOFException} when there is none: the connection closed. */
  String line() throws IOException {
    ByteArrayOutputStream line = new ByteArrayOutputStream();
    for (int b; (b = in.read()) != '\n'; ) {
      if (b < 0) throw new EOFException("the control channel closed");
      if (b != '\r') line.write(b);
    }
    return line.toString(StandardCharsets.UTF_8);
  }

  void send(String line) throws IOException {
    socket.getOutputStream().write((line + "\n").getBytes(StandardCharsets.UTF_8));
  }

  /** Reads wait as long as it takes from now on: a still screen sends nothing. */
  void waitForever() throws IOException {
    socket.setSoTimeout(0);
  }

  @Override
  public void close() {
    try {
      socket.close();
    } catch (IOException e) {
      // Nothing is left to say on it.
    }
  }
}
