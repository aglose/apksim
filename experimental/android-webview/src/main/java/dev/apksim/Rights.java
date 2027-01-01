package dev.apksim;

import dev.apksim.BinderLink.Caller;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentMap;
import java.util.concurrent.atomic.AtomicInteger;

final class Rights {
  static final ConcurrentMap<Integer, Integer> channels = new ConcurrentHashMap<>();
  static final AtomicInteger seq = new AtomicInteger();

  static final DescriptorTransport TRANSPORT =
      new DescriptorTransport() {
        @Override
        public boolean hasChannel(int peerPort, Caller peer) {
          return socketFor(peerPort) >= 0;
        }

        @Override
        public int send(int peerPort, Caller peer, int fd) throws IOException {
          return sendOnSocket(socketForOrThrow(peerPort), fd);
        }

        @Override
        public int receive(int peerPort, Caller peer, int tag) throws IOException {
          return receiveFdOnSocket(socketForOrThrow(peerPort), tag);
        }
      };

  private static final Object LOAD_LOCK = new Object();
  private static final Object[] SEND_LOCKS = new Object[16];
  private static final Object[] RECEIVE_LOCKS = new Object[16];
  private static volatile String loadedPath;

  static {
    for (int i = 0; i < SEND_LOCKS.length; i++) {
      SEND_LOCKS[i] = new Object();
      RECEIVE_LOCKS[i] = new Object();
    }
  }

  private Rights() {}

  static void register() {
    RemoteBinders.setDescriptorTransport(TRANSPORT);
  }

  static native int pass(int socket, int fd, int tag);

  static boolean hasChannel(int port) {
    return port >= 0 && channels.containsKey(port);
  }

  private static int socketFor(int peerPort) {
    if (peerPort >= 0) {
      Integer sock = channels.get(peerPort);
      return (sock != null && sock >= 0) ? sock : -1;
    }
    Integer pipe = Integer.getInteger("apksim.experimental.androidWebView.pipe");
    return (pipe != null && pipe >= 0) ? pipe : -1;
  }

  private static int socketForOrThrow(int peerPort) throws IOException {
    if (peerPort >= 0) {
      Integer sock = channels.get(peerPort);
      if (sock == null || sock < 0) {
        throw new IOException("unregistered peer");
      }
      return sock;
    }
    Integer pipe = Integer.getInteger("apksim.experimental.androidWebView.pipe");
    if (pipe == null || pipe < 0) {
      throw new IOException("missing or invalid apksim.experimental.androidWebView.pipe");
    }
    return pipe;
  }

  static void ensureLoaded() throws IOException {
    String prop = System.getProperty("apksim.experimental.androidWebView.rights");
    if (prop == null || prop.isEmpty()) {
      throw new IOException("missing apksim.experimental.androidWebView.rights");
    }
    if (prop.equals(loadedPath)) {
      return;
    }
    synchronized (LOAD_LOCK) {
      if (prop.equals(loadedPath)) {
        return;
      }
      if (loadedPath != null) {
        throw new IOException("apksim.experimental.androidWebView.rights changed after native library load");
      }
      Path path = Path.of(prop);
      if (!path.isAbsolute() || !Files.isRegularFile(path)) {
        throw new IOException("invalid apksim.experimental.androidWebView.rights path");
      }
      try {
        System.load(path.toString());
      } catch (UnsatisfiedLinkError e) {
        throw new IOException("failed to load apksim.experimental.androidWebView.rights", e);
      }
      loadedPath = prop;
    }
  }

  private static int nextTag() {
    int tag;
    do {
      tag = seq.incrementAndGet();
    } while (tag == 0);
    return tag;
  }

  private static int sendOnSocket(int sock, int fd) throws IOException {
    ensureLoaded();
    if (fd < 0) {
      throw new IOException("invalid descriptor: " + fd);
    }
    int tag;
    int r;
    synchronized (SEND_LOCKS[sock & (SEND_LOCKS.length - 1)]) {
      tag = nextTag();
      r = pass(sock, fd, tag);
    }
    if (r < 0) {
      throw new IOException("sendmsg " + r);
    }
    return tag;
  }

  private static int receiveFdOnSocket(int sock, int tag) throws IOException {
    ensureLoaded();
    int fd;
    synchronized (RECEIVE_LOCKS[sock & (RECEIVE_LOCKS.length - 1)]) {
      fd = pass(sock, -1, tag);
    }
    if (fd < 0) {
      throw new IOException("recvmsg " + fd);
    }
    return fd;
  }

  static int send(int port, int fd) throws IOException {
    ensureLoaded();
    if (fd < 0) {
      throw new IOException("invalid descriptor: " + fd);
    }
    Integer socket = channels.get(port);
    if (socket == null || socket < 0) {
      throw new IOException("unregistered peer");
    }
    return sendOnSocket(socket, fd);
  }

  static int receive(int tag) throws IOException {
    ensureLoaded();
    return RemoteFds.adopt(receiveFdOnSocket(socketForOrThrow(-1), tag));
  }
}
