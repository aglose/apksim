package dev.apksim.art;

import java.io.IOException;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

/**
 * BSD sockets for ARM64 code. Loopback and Unix domain addresses meet inside this VM, without a host socket. A
 * stream to any other address is a host connection when the app may use the network, and unreachable as in airplane
 * mode when it may not. Datagrams and listeners never leave the VM. Everything here holds the looper's monitor, so
 * poll and epoll see every change.
 */
final class ArmSockets {
  private static final int UNIX = 1, V4 = 2, V6 = 10, NETLINK = 16, STREAM = 1, DGRAM = 2, RAW = 3, SEQPACKET = 5;
  private static final int BUFFER = 212992; // what a socket queues, in each direction
  private static final byte[] ANY = new byte[4], LOOPBACK = {127, 0, 0, 1};

  /** An address: 4 or 16 bytes and a port, or a Unix path. A v4-mapped address is kept as its 4 bytes. */
  private record Addr(byte[] ip, int port, String path) {
    boolean any() { return path == null && Arrays.equals(ip, new byte[ip.length]); }
    boolean local() {
      if (path != null || any()) return true;
      return ip.length == 4 ? ip[0] == 127 : Arrays.equals(ip, 0, 15, new byte[15], 0, 15) && ip[15] == 1;
    }
    boolean multicast() { return path == null && (ip.length == 4 ? (ip[0] & 0xf0) == 0xe0 : ip[0] == -1); }
    /** Whether a socket bound here gets what is sent to the other address. */
    boolean takes(Addr to) {
      if (path != null || to.path != null) return path != null && path.equals(to.path);
      return port == to.port && (any() && (ip.length == 16 || to.ip.length == 4) || to.any() || Arrays.equals(ip, to.ip));
    }
  }

  /** The cost is what it takes of the queue: the kernel's own bookkeeping counts for a Unix socket's sender. */
  private record Packet(byte[] data, Addr from, ArmUnix.Rights rights, int cost) {}

  static final class Socket {
    final int family, type;
    int refs = 1, error, limit;
    boolean adbPeer;
    boolean nonblocking, connecting, shutRead, shutWrite;
    Addr local, remote;
    ArmLooper.Pipe end;                     // a connected stream
    ArrayDeque<Socket> backlog;             // a listener
    Socket peer;                            // the other end of a socketpair() of packets
    boolean pair;                           // made by socketpair(), whatever it is connected to by now
    final ArrayDeque<Packet> packets = new ArrayDeque<>();
    int queued;
    int arrived, freed;                     // connections and packets that came in, and room that the peer made, for edge-triggered waits
    final Map<Long, byte[]> options = new HashMap<>();
    Socket(int family, int type, boolean nonblocking) {
      this.family = family;
      this.type = type;
      this.nonblocking = nonblocking;
    }
    boolean flag(int name) {
      byte[] value = options.get(1L << 32 | name);
      return value != null && value.length > 0 && value[0] != 0;
    }
    boolean hungUp() { return type == SEQPACKET && peer != null && peer.refs <= 0; }
  }

  private final ArmRuntime rt;
  private final ArmMemory mem;
  private final ArmLooper looper;
  final ArmUnix unix;
  final Map<Integer, Socket> sockets = new HashMap<>();
  private final Map<Long, List<Long>> lists = new HashMap<>(); // what freeaddrinfo and freeifaddrs give back
  private int ephemeral = 32768;

  ArmSockets(ArmRuntime rt, ArmLooper looper) {
    this.rt = rt;
    this.mem = rt.mem;
    this.looper = looper;
    unix = new ArmUnix(rt, looper);
  }

  // -- Addresses

  private static byte[] unmap(byte[] ip) {
    if (ip.length != 16 || ip[10] != -1 || ip[11] != -1) return ip;
    for (int i = 0; i < 10; i++) if (ip[i] != 0) return ip;
    return Arrays.copyOfRange(ip, 12, 16);
  }

  private Addr address(long at, long length) {
    if (at == 0 || length < 2) return null;
    int family = (int) mem.read(at, 2);
    if (family == UNIX) {
      byte[] raw = mem.get(at + 2, (int) Math.min(length - 2, 108));
      int n = 0;
      if (raw.length > 0 && raw[0] == 0) n = raw.length; // the abstract name space
      else while (n < raw.length && raw[n] != 0) n++;
      return new Addr(null, 0, new String(raw, 0, n, StandardCharsets.ISO_8859_1));
    }
    if (family == V4 && length < 16 || family == V6 && length < 24 || family != V4 && family != V6) return null;
    int port = Short.toUnsignedInt(Short.reverseBytes((short) mem.read(at + 2, 2)));
    return new Addr(family == V4 ? mem.get(at + 4, 4) : unmap(mem.get(at + 8, 16)), port, null);
  }

  private byte[] bytes(Addr a, int family) {
    if (a == null) a = family == UNIX ? new Addr(null, 0, "") : new Addr(new byte[family == V4 ? 4 : 16], 0, null);
    if (a.path != null) {
      byte[] path = a.path.getBytes(StandardCharsets.ISO_8859_1);
      byte[] all = new byte[2 + path.length + (path.length > 0 && path[0] != 0 ? 1 : 0)];
      all[0] = UNIX;
      System.arraycopy(path, 0, all, 2, path.length);
      return all;
    }
    byte[] all = new byte[family == V4 ? 16 : 28];
    all[0] = (byte) family;
    all[2] = (byte) (a.port >> 8);
    all[3] = (byte) a.port;
    if (family == V4) System.arraycopy(a.ip, 0, all, 4, 4);
    else if (a.ip.length == 16) System.arraycopy(a.ip, 0, all, 8, 16);
    else if (!a.any()) {
      all[18] = all[19] = -1;
      System.arraycopy(a.ip, 0, all, 20, 4);
    }
    return all;
  }

  private void put(long at, long lengthAt, Addr a, int family) {
    put(at, lengthAt, family == NETLINK ? netlink(Processes.pid()) : bytes(a, family));
  }

  private void put(long at, long lengthAt, byte[] all) {
    if (at == 0 || lengthAt == 0) return;
    int room = (int) Math.min(mem.read(lengthAt, 4), all.length);
    mem.put(at, Arrays.copyOf(all, Math.max(0, room)));
    mem.write(lengthAt, 4, all.length);
  }

  // -- What poll, read, write, fcntl and close need

  int ready(int fd, Socket s) {
    if (s.backlog != null) return s.backlog.isEmpty() ? 0 : 1;
    if (s.type != STREAM) {
      int events = s.packets.isEmpty() ? 0 : 1;
      if (s.error != 0) events |= 1 | 4 | 8;
      if (s.hungUp()) return events | 0x2015; // as ArmLooper.ready
      if (s.shutRead) events |= 0x2001;
      return s.peer == null || s.peer.queued <= BUFFER / 4 ? events | 4 : events;
    }
    if (s.connecting) return 0;
    if (s.error != 0) return 1 | 4 | 8 | 16;
    return s.end == null ? 4 | 16 : looper.ready(s.end);
  }

  int available(Socket s) {
    return s.type != STREAM ? s.packets.isEmpty() ? 0 : s.packets.peek().data.length : s.end == null ? 0 : s.end.count;
  }

  /** Borrow the guest queues. Only the parcel closes the number, including when duplicated. */
  Object stream(Descriptors.Fd fd, boolean write) {
    Socket s;
    synchronized (looper) {
      s = sockets.get(fd.number);
      if (fd.closed || s == null || s.type != STREAM || s.end == null)
        throw new Vm.Thrown(new SocketException("Expected a connected stream socket"));
    }
    if (write) return new java.io.OutputStream() {
      @Override public void write(int value) throws IOException { write(new byte[]{(byte) value}, 0, 1); }
      @Override public void write(byte[] bytes, int at, int length) throws IOException {
        Objects.checkFromIndexSize(at, length, bytes.length);
        synchronized (looper) {
          for (int done = 0; done < length; ) {
            fd.checkOpen(); // a wait may have let another thread close or detach this number
            if (s.end.shut || s.end.peer.refs == 0) throw new SocketException("Broken pipe");
            int n = s.end.peer.put(bytes, at + done, length - done);
            done += n;
            if (n != 0) looper.notifyAll();
            else if (s.nonblocking) throw new SocketException("Write would block");
            else if (!looper.idle()) throw new SocketException("Socket closed");
          }
        }
      }
    };
    return new java.io.InputStream() {
      @Override public int available() throws IOException {
        synchronized (looper) { fd.checkOpen(); return s.end.count; }
      }
      @Override public int read() throws IOException {
        byte[] one = new byte[1];
        return read(one, 0, 1) < 0 ? -1 : one[0] & 255;
      }
      @Override public int read(byte[] bytes, int at, int length) throws IOException {
        Objects.checkFromIndexSize(at, length, bytes.length);
        if (length == 0) return 0;
        try { return receive(bytes, at, length); }
        finally { unix.flush(); }
      }
      private int receive(byte[] bytes, int at, int length) throws IOException {
        synchronized (looper) {
          long until = deadline(s, 20);
          while (true) {
            fd.checkOpen();
            if (s.end.count != 0) {
              int n = s.end.take(bytes, at, length, false);
              looper.notifyAll();
              return n;
            }
            if (s.shutRead || s.end.peer.refs == 0 || s.end.peer.shut) return -1;
            if (s.nonblocking) throw new SocketException("Read would block");
            long left = until == 0 ? Long.MAX_VALUE : until - System.nanoTime();
            if (left <= 0) throw new SocketTimeoutException("Read timed out");
            if (rt.vm.threads.closed) throw new SocketException("Socket closed");
            try { java.util.concurrent.TimeUnit.NANOSECONDS.timedWait(looper, Math.min(left, 100_000_000)); }
            catch (InterruptedException e) {
              Thread.currentThread().interrupt();
              throw new java.io.InterruptedIOException("Socket read interrupted");
            }
          }
        }
      }
    };
  }

  void close(int fd) { release(sockets.remove(fd)); }

  /** One number or one message in flight less. The last one ends the connection. */
  void release(Socket s) {
    if (--s.refs > 0) return;
    if (s.end != null) unix.release(s.end);
    if (s.backlog != null) for (Socket waiting : s.backlog) unix.release(waiting.end);
    if (s.type == SEQPACKET && s.peer != null && !s.packets.isEmpty()) s.peer.error = 104;
    if (s.peer != null && !s.packets.isEmpty()) s.peer.freed++; // a sender that waits for room learns of the end
    s.queued = 0;
    for (Packet p; (p = s.packets.poll()) != null; ) unix.release(p.rights);
  }

  /** Whether only poll sees changes here. A pair also tells the Java queues that watch it. */
  boolean pollOnly(int fd) {
    Socket s = sockets.get(fd);
    return s != null && !s.pair;
  }

  private int add(Socket s) {
    int fd = looper.newFd();
    sockets.put(fd, s);
    return fd;
  }

  // -- Calls

  private long fail(ArmCpu cpu, int code) { return looper.error(cpu.tls, code); }

  long call(String name, ArmCpu cpu) {
    long[] x = cpu.x;
    switch (name) {
      case "getaddrinfo" -> { return lookup(x[0], x[1], x[2], x[3]); }
      case "freeaddrinfo", "freeifaddrs" -> { release(x[0]); return 0; }
      case "getnameinfo" -> { return name(x); }
      case "gai_strerror" -> { return rt.libc.literal(reason((int) x[0])); }
      case "getifaddrs" -> { return interfaces(x[0]); }
      case "gethostname" -> {
        if (x[1] < 10) return fail(cpu, 36);
        mem.put(x[0], "localhost\0".getBytes(StandardCharsets.US_ASCII));
        return 0;
      }
      case "if_nametoindex" -> { return mem.string(x[0], 16).equals("lo") ? 1 : fail(cpu, 19) + 1; }
      case "if_indextoname" -> {
        if ((int) x[0] != 1) { fail(cpu, 6); return 0; }
        mem.put(x[1], new byte[]{'l', 'o', 0});
        return x[1];
      }
      case "inet_pton" -> {
        int family = (int) x[0];
        if (family != V4 && family != V6) return fail(cpu, 97);
        byte[] ip = parse(mem.string(x[1], 64), false);
        if (ip == null || ip.length != (family == V4 ? 4 : 16)) return 0;
        mem.put(x[2], ip);
        return 1;
      }
      case "inet_ntop" -> {
        int family = (int) x[0];
        if (family != V4 && family != V6) { fail(cpu, 97); return 0; }
        byte[] text = (print(mem.get(x[1], family == V4 ? 4 : 16)) + "\0").getBytes(StandardCharsets.US_ASCII);
        if (text.length > (x[3] & 0xffffffffL)) { fail(cpu, 28); return 0; }
        mem.put(x[2], text);
        return x[2];
      }
      case "inet_aton" -> {
        byte[] ip = parse(mem.string(x[0], 64), true);
        if (ip == null || ip.length != 4) return 0;
        if (x[1] != 0) mem.put(x[1], ip);
        return 1;
      }
      case "inet_addr" -> {
        byte[] ip = parse(mem.string(x[0], 64), true);
        return ip == null || ip.length != 4 ? 0xffffffffL
            : (ip[0] & 255) | (ip[1] & 255) << 8 | (ip[2] & 255) << 16 | (ip[3] & 255L) << 24;
      }
      case "inet_ntoa" -> {
        int ip = (int) x[0];
        return rt.libc.literal(print(new byte[]{(byte) ip, (byte) (ip >> 8), (byte) (ip >> 16), (byte) (ip >> 24)}));
      }
    }
    int fd = (int) x[0];
    try {
      switch (name) { // these ask the descriptor tables, without the looper's monitor
        case "sendmsg" -> { return sendMessage(cpu, fd, x[1], (int) x[2]); }
        case "recvmsg" -> { return receiveMessage(cpu, fd, x[1], (int) x[2]); }
        case "sendmmsg" -> { return sendMessages(cpu, fd, x[1], x[2] & 0xffffffffL, (int) x[3]); }
        case "recvmmsg" -> { return receiveMessages(cpu, fd, x[1], x[2] & 0xffffffffL, (int) x[3], x[4]); }
      }
      synchronized (looper) { return socket(name, cpu, x); }
    } finally { unix.flush(); }
  }

  /** socketpair(2). The looper owns the two ends of a stream. Packets go from one socket to the other. */
  long pair(int family, int type, int protocol, long out, long tls) {
    int kind = type & 0xf, flags = type & ~0xf;
    if ((flags & ~0x80800) != 0) return looper.error(tls, 22);
    if (family != UNIX) return looper.error(tls, family == V4 || family == V6 ? 95 : 97);
    if (kind == RAW) kind = DGRAM; // as the kernel makes it
    if (kind != STREAM && kind != DGRAM && kind != SEQPACKET) return looper.error(tls, 94);
    if (protocol != 0 && protocol != UNIX) return looper.error(tls, 93);
    boolean nonblocking = (flags & 0x800) != 0;
    synchronized (looper) {
      try { mem.write(out, 8, -1); } catch (ArmMemory.Fault bad) { return looper.error(tls, 14); }
      int first, second;
      if (kind == STREAM) {
        ArmUnix.Stream[] ends = unix.pair(nonblocking, (flags & 0x80000) != 0);
        first = looper.addPipe(ends[0]);
        second = first < 0 ? first : looper.addPipe(ends[1]);
        if (second < 0) {
          if (first >= 0) looper.close(first);
          return looper.error(tls, -second);
        }
      } else {
        if (sockets.size() + 2 > 1024) return looper.error(tls, 24);
        Socket a = new Socket(UNIX, kind, nonblocking), b = new Socket(UNIX, kind, nonblocking);
        a.peer = b;
        b.peer = a;
        a.pair = b.pair = true;
        first = add(a);
        second = add(b);
      }
      mem.write(out, 4, first);
      mem.write(out + 4, 4, second);
      return 0;
    }
  }

  /** The socket of a number, or null and errno. */
  private Socket open(ArmCpu cpu, int fd) {
    Socket s = sockets.get(fd);
    if (s != null) return s;
    // One end of socketpair() is a connected stream without an address.
    ArmLooper.Pipe end = looper.pipe(fd);
    if (end == null || end.mode != 2) {
      fail(cpu, looper.known(fd) || rt.libc.files.regular(fd) || rt.libc.files.directory(fd) ? 88 : 9);
      return null;
    }
    ArmUnix.Stream stream = end instanceof ArmUnix.Stream u ? u : null;
    if (stream != null) s = stream.socket;
    if (s == null) {
      s = new Socket(UNIX, STREAM, false);
      s.end = end;
      s.refs = 1 << 20;
      if (stream != null) stream.socket = s;
    }
    s.nonblocking = end.nonblocking;
    return s;
  }

  private long socket(String name, ArmCpu cpu, long[] x) {
    if (name.equals("socket")) {
      int family = (int) x[0], type = (int) x[1] & 0xf, flags = (int) x[1] & ~0xf;
      if (family == NETLINK) {
        if (type != RAW && type != DGRAM) return fail(cpu, 94);
        if ((int) x[2] != 0) return fail(cpu, 13); // SELinux gives an app NETLINK_ROUTE only
        if (sockets.size() >= 1024) return fail(cpu, 24);
        return add(new Socket(family, type, (flags & 0x800) != 0));
      }
      if (family != UNIX && family != V4 && family != V6) return fail(cpu, 97);
      if (type != STREAM && type != DGRAM) return fail(cpu, family == UNIX ? 94 : 1); // raw sockets need privileges
      if (family != UNIX && rt.vm.framework.manifest != null && rt.vm.framework.context.permission("android.permission.INTERNET") != 0) return fail(cpu, 1);
      if (sockets.size() >= 1024) return fail(cpu, 24);
      return add(new Socket(family, type, (flags & 0x800) != 0));
    }
    int fd = (int) x[0];
    Socket s = open(cpu, fd);
    if (s == null) return -1;
    switch (name) {
      case "bind" -> {
        if (s.family == NETLINK) return 0;
        Addr a = address(x[1], x[2] & 0xffffffffL);
        if (a == null || s.local != null || (a.path == null) == (s.family == UNIX)) return fail(cpu, 22);
        if (a.path == null) {
          if (!a.local() && !(a.multicast() && s.type == DGRAM)) return fail(cpu, 99);
          if (a.port > 0 && a.port < 1024) return fail(cpu, 13);
          if (a.port == 0) a = new Addr(a.ip, free(s.type), null);
        }
        if (s.family == V6 && a.any() && a.ip.length == 4) a = new Addr(new byte[16], a.port, null);
        for (Socket other : sockets.values())
          if (other.type == s.type && other.local != null && other.end == null && (other.local.takes(a) || a.takes(other.local))
              && !(a.path == null && s.flag(15) && other.flag(15))
              && !(a.path == null && s.flag(2) && other.flag(2) && other.backlog == null)) return fail(cpu, 98);
        s.local = a;
        return 0;
      }
      case "listen" -> {
        if (s.type != STREAM) return fail(cpu, 95);
        if (s.end != null) return fail(cpu, 22);
        if (s.local == null) s.local = new Addr(s.family == V6 ? new byte[16] : ANY, free(STREAM), null);
        if (s.backlog == null) s.backlog = new ArrayDeque<>();
        s.limit = Math.max(1, Math.min((int) x[1], 4096));
        return 0;
      }
      case "accept", "accept4" -> {
        if (s.backlog == null) return fail(cpu, 22);
        while (s.backlog.isEmpty()) {
          if (s.nonblocking) return fail(cpu, 11);
          if (!looper.pause(Long.MAX_VALUE)) return fail(cpu, 4);
          if (sockets.get(fd) != s) return fail(cpu, 9);
        }
        Socket made = s.backlog.poll();
        made.nonblocking = name.equals("accept4") && (x[3] & 0x800) != 0;
        put(x[1], x[2], made.remote, made.family);
        looper.notifyAll();
        return add(made);
      }
      case "connect" -> { return connect(cpu, fd, s, address(x[1], x[2] & 0xffffffffL), x[1] == 0 ? 0 : (int) mem.read(x[1], 2)); }
      case "getsockname" -> { put(x[1], x[2], s.local, s.family); return 0; }
      case "getpeername" -> {
        if (s.end == null && s.peer == null && (s.type == STREAM || s.remote == null)) return fail(cpu, 107);
        put(x[1], x[2], s.remote, s.family);
        return 0;
      }
      case "shutdown" -> {
        if (s.end == null && s.type == STREAM) return fail(cpu, 107);
        int how = (int) x[1];
        if (how < 0 || how > 2) return fail(cpu, 22);
        if (how != 1) s.shutRead = true;
        if (how != 0) {
          s.shutWrite = true;
          if (s.end != null) s.end.shut = true;
        }
        if (s.type == SEQPACKET) {
          if (how != 1) s.peer.shutWrite = true;
          if (how != 0) s.peer.shutRead = true;
        }
        looper.changed(null);
        return 0;
      }
      case "setsockopt" -> {
        long length = x[4] & 0xffffffffL;
        if (length > 4096) return fail(cpu, 22);
        s.options.put(x[1] << 32 | x[2] & 0xffffffffL, mem.get(x[3], (int) length));
        return 0;
      }
      case "getsockopt" -> {
        byte[] value = option(s, (int) x[1], (int) x[2]);
        int n = (int) Math.min(mem.read(x[4], 4), value.length);
        mem.put(x[3], Arrays.copyOf(value, n));
        mem.write(x[4], 4, n);
        return 0;
      }
      case "send" -> { return send(cpu, fd, s, mem.get(x[1], size(x[2])), (int) x[3], null, null); }
      case "sendto" -> { return send(cpu, fd, s, mem.get(x[1], size(x[2])), (int) x[3], address(x[4], x[5] & 0xffffffffL), null); }
      case "recv", "__recvfrom_chk", "recvfrom" -> {
        boolean from = !name.equals("recv"), checked = name.startsWith("__");
        if (checked && Long.compareUnsigned(x[2], x[3]) > 0) throw new IllegalArgumentException("ARM64 transfer exceeds buffer");
        int at = checked ? 4 : 3;
        return receive(cpu, fd, s, List.of(new long[]{x[1], x[2]}), (int) x[at], from ? x[at + 1] : 0, from ? x[at + 2] : 0, null);
      }
      default -> throw new UnsupportedOperationException("ARM64 socket call " + name);
    }
  }

  private static int size(long n) {
    if (n < 0) throw new IllegalArgumentException("ARM64 transfer of " + n + " bytes");
    return (int) Math.min(n, 1 << 20); // a stream may take less than it is given
  }

  private int free(int type) {
    while (true) {
      int port = ephemeral++;
      if (ephemeral > 60999) ephemeral = 32768;
      if (sockets.values().stream().noneMatch(o -> o.type == type && o.local != null && o.local.path == null && o.local.port == port)) return port;
    }
  }

  private byte[] option(Socket s, int level, int name) {
    if (level == 1) {
      Integer value = switch (name) {
        case 3 -> s.type;
        case 4 -> { int e = s.error; s.error = 0; yield e; }
        case 7, 8 -> s.options.containsKey(1L << 32 | name) ? null : (Integer) BUFFER;
        case 30 -> s.backlog != null ? 1 : 0;
        case 38 -> s.family == UNIX || s.family == NETLINK ? 0 : s.type == STREAM ? 6 : 17;
        case 39 -> s.family;
        case 17 -> null;
        default -> null;
      };
      if (value != null) return new byte[]{(byte) (int) value, (byte) (value >> 8), (byte) (value >> 16), (byte) (value >> 24)};
      if (name == 17) return credentials(s); // SO_PEERCRED
      if (name == 13) return s.options.getOrDefault(1L << 32 | name, new byte[8]);
      if (name == 20 || name == 21) return s.options.getOrDefault(1L << 32 | name, new byte[16]);
    }
    return s.options.getOrDefault((long) level << 32 | name & 0xffffffffL, new byte[4]);
  }

  /** struct ucred. Everything here is this process. */
  private static byte[] credentials(Socket s) {
    byte[] cred = new byte[12];
    for (int i = 0; i < 4; i++) {
      cred[i] = (byte) (Processes.pid() >> 8 * i);
      cred[4 + i] = cred[8 + i] = (byte) ((s.adbPeer ? 2000 : Processes.UID) >> 8 * i);
    }
    return cred;
  }

  private long connect(ArmCpu cpu, int fd, Socket s, Addr to, int family) {
    if (s.type == SEQPACKET) return fail(cpu, 106);
    if (family == 0 && s.type == DGRAM) { s.remote = null; s.peer = null; return 0; }
    if (to == null || (to.path == null) == (s.family == UNIX)) return fail(cpu, to == null ? 22 : 97);
    if (s.type == DGRAM) {
      if (!to.local() && !to.multicast()) return fail(cpu, 101);
      s.remote = to;
      s.peer = null;
      if (s.local == null && to.path == null) s.local = new Addr(to.ip.length == 4 ? LOOPBACK : loop6(), free(DGRAM), null);
      return 0;
    }
    if (s.connecting) return fail(cpu, 114);
    if (s.end != null) return fail(cpu, 106);
    if (s.backlog != null) return fail(cpu, 22);
    if (to.any() && to.path == null) to = new Addr(to.ip.length == 4 ? LOOPBACK : loop6(), to.port, null);
    if (to.local()) {
      Socket listener = listener(to);
      if (listener == null) {
        if (to.path != null) return fail(cpu, 2);
        if (!rt.vm.network) return fail(cpu, 111);
      } else {
        while (listener.backlog.size() >= listener.limit) {
          if (s.nonblocking) return fail(cpu, 11);
          if (!looper.pause(Long.MAX_VALUE)) return fail(cpu, 4);
        }
        if (s.local == null) s.local = to.path != null ? new Addr(null, 0, "") : new Addr(to.ip, free(STREAM), null);
        s.remote = to;
        Socket other = new Socket(listener.family, STREAM, false);
        other.local = to;
        other.remote = s.local;
        ArmLooper.Pipe[] pair = to.path != null ? unix.pair(false, false) : ArmLooper.pair();
        s.end = pair[0];
        other.end = pair[1];
        listener.backlog.add(other);
        listener.arrived++;
        looper.notifyAll();
        return s.nonblocking && to.path == null ? fail(cpu, 115) : 0;
      }
    } else if (!rt.vm.network) return fail(cpu, 101);
    s.remote = to;
    s.connecting = true;
    Addr target = to;
    thread(() -> remote(s, target));
    if (s.nonblocking) return fail(cpu, 115);
    while (s.connecting) if (!looper.pause(Long.MAX_VALUE)) return fail(cpu, 4);
    if (s.error == 0) return 0;
    int code = s.error;
    s.error = 0;
    return fail(cpu, code);
  }

  private Socket listener(Addr to) {
    for (Socket o : sockets.values()) if (o.backlog != null && o.type == STREAM && o.local.takes(to)) return o;
    return null;
  }

  // -- The app's Java connects to what its native code listens on (GuestSocket)

  private static Addr here(InetSocketAddress to) {
    byte[] ip = unmap(to.getAddress().getAddress());
    Addr at = new Addr(ip, to.getPort(), null);
    return at.any() ? new Addr(ip.length == 4 ? LOOPBACK : loop6(), to.getPort(), null) : at;
  }

  boolean listens(InetSocketAddress to) {
    synchronized (looper) {
      Addr at = here(to);
      return at.local() && listener(at) != null;
    }
  }

  Joined join(InetSocketAddress to) throws IOException { return join(here(to), to, false); }

  /** Only listeners inside this guest can be adb destinations. Refuse a full backlog without blocking adb. */
  Joined forward(InetSocketAddress to, String name) throws IOException {
    Addr at = name == null ? here(to) : new Addr(null, 0,
        "\0" + new String(name.getBytes(StandardCharsets.UTF_8), StandardCharsets.ISO_8859_1));
    return join(at, to, true);
  }

  private Joined join(Addr at, InetSocketAddress to, boolean adb) throws IOException {
    synchronized (looper) {
      Socket listener = listener(at);
      while (listener != null && listener.backlog.size() >= listener.limit) {
        if (adb) throw new ConnectException("Listener busy");
        if (!looper.idle()) throw new SocketException("Socket closed");
        listener = listener(at);
      }
      if (listener == null) throw new ConnectException("failed to connect to " + to + ": connect failed: ECONNREFUSED (Connection refused)");
      Socket other = new Socket(listener.family, STREAM, false);
      other.local = at;
      other.remote = at.path != null ? new Addr(null, 0, "") : new Addr(at.ip, free(STREAM), null);
      other.adbPeer = adb;
      ArmLooper.Pipe[] pair = ArmLooper.pair();
      other.end = pair[1];
      listener.backlog.add(other);
      listener.arrived++;
      looper.notifyAll();
      return new Joined(looper, pair[0], to, other.remote.port);
    }
  }

  /** Java's end of a connection inside the VM. */
  static final class Joined {
    private final Object monitor;
    private final ArmLooper.Pipe end;
    final InetSocketAddress to;
    final int port;
    Joined(Object monitor, ArmLooper.Pipe end, InetSocketAddress to, int port) {
      this.monitor = monitor; this.end = end; this.to = to; this.port = port;
    }

    private boolean idle() {
      if (monitor instanceof ArmLooper looper) return looper.idle();
      try { monitor.wait(100); return true; }
      catch (InterruptedException interrupted) { Thread.currentThread().interrupt(); return false; }
    }

    int read(byte[] into, int at, int length, int timeout) throws IOException {
      long until = timeout == 0 ? Long.MAX_VALUE : System.nanoTime() + timeout * 1_000_000L;
      synchronized (monitor) {
        while (end.count == 0) {
          if (end.refs == 0) throw new SocketException("Socket closed");
          if (end.peer.refs == 0 || end.peer.shut) return -1;
          if (timeout != 0 && System.nanoTime() - until >= 0) throw new SocketTimeoutException("Read timed out");
          if (!idle()) throw new SocketException("Socket closed");
        }
        int n = end.take(into, at, length, false);
        monitor.notifyAll();
        return n;
      }
    }
    void write(byte[] from, int at, int length) throws IOException {
      synchronized (monitor) {
        for (int done = 0; done < length; ) {
          if (end.refs == 0) throw new SocketException("Socket closed");
          if (end.peer.refs == 0) throw new SocketException("Broken pipe");
          int n = end.peer.put(from, at + done, length - done);
          done += n;
          if (n != 0) monitor.notifyAll();
          else if (!idle()) throw new SocketException("Socket closed");
        }
      }
    }
    int available() { synchronized (monitor) { return end.count; } }
    void finish() { synchronized (monitor) { end.shut = true; monitor.notifyAll(); } }
    void close() { synchronized (monitor) { end.refs = 0; monitor.notifyAll(); } }
  }

  private static byte[] loop6() {
    byte[] ip = new byte[16];
    ip[15] = 1;
    return ip;
  }

  // -- A host connection: two daemon threads move bytes between it and the far end of a pipe pair

  private static void thread(Runnable work) {
    Thread t = new Thread(work, "apksim-arm-net");
    t.setDaemon(true);
    t.start();
  }

  private void remote(Socket s, Addr to) {
    java.net.Socket host = new java.net.Socket();
    int error = 0;
    try {
      host.setTcpNoDelay(true);
      if (!Connectivity.track(rt.vm, host)) {
        error = 101;
      } else {
        String mappedHost = rt.vm.net.hostForIpBytes(to.ip);
        GuestNetwork.Route mapped = mappedHost == null ? null : rt.vm.net.routeForHost(mappedHost);
        InetSocketAddress target = mapped != null
            ? new InetSocketAddress(mapped.host(), mapped.port() > 0 ? mapped.port() : to.port)
            : new InetSocketAddress(InetAddress.getByAddress(to.ip), to.port);
        host.connect(target, 75_000);
      }
    } catch (SocketTimeoutException e) {
      error = 110;
    } catch (NoRouteToHostException e) {
      error = 113;
    } catch (ConnectException e) {
      error = 111;
    } catch (IOException e) {
      error = 101;
    }
    ArmLooper.Pipe far;
    synchronized (looper) {
      s.connecting = false;
      s.error = error;
      looper.notifyAll();
      if (error != 0) return;
      ArmLooper.Pipe[] pair = ArmLooper.pair();
      s.end = pair[0];
      far = pair[1];
      if (s.refs <= 0) s.end.refs = 0;
      s.local = new Addr(unmap(host.getLocalAddress().getAddress()), host.getLocalPort(), null);
    }
    ArmLooper.Pipe near = far.peer;
    thread(() -> {
      byte[] buffer = new byte[16384];
      try {
        while (true) {
          int n;
          synchronized (looper) {
            while (far.count == 0) {
              if (near.refs == 0) { host.close(); return; }
              if (near.shut) { host.shutdownOutput(); return; }
              if (!looper.idle()) { host.close(); return; }
            }
            n = far.take(buffer, 0, buffer.length, false);
            looper.notifyAll();
          }
          host.getOutputStream().write(buffer, 0, n);
        }
      } catch (IOException e) { end(far, host); }
    });
    byte[] buffer = new byte[16384];
    try {
      while (true) {
        int n = host.getInputStream().read(buffer);
        synchronized (looper) {
          if (n < 0) { far.shut = true; looper.notifyAll(); return; }
          for (int done = 0; done < n; ) {
            while (near.count == near.queue.length) if (near.refs == 0 || !looper.idle()) { host.close(); return; }
            done += near.put(buffer, done, n - done);
            looper.notifyAll();
          }
        }
      }
    } catch (IOException e) { end(far, host); }
  }

  private void end(ArmLooper.Pipe far, java.net.Socket host) {
    synchronized (looper) {
      far.refs = 0;
      looper.notifyAll();
    }
    try { host.close(); } catch (IOException ignored) { /* already gone */ }
  }

  // -- Transfers

  private long heldError(ArmCpu cpu, Socket s) {
    int e = s.error;
    s.error = 0;
    return fail(cpu, e);
  }

  /** A queue that keeps the descriptors of the message takes its own share of them. */
  private long send(ArmCpu cpu, int fd, Socket s, byte[] data, int flags, Addr to, ArmUnix.Rights rights) {
    if (s.type == STREAM) {
      if (s.error != 0) return heldError(cpu, s);
      if (s.end == null) return fail(cpu, s.connecting ? 11 : 107);
      int done = 0;
      while (done < data.length) {
        if (s.end.shut || s.end.peer.refs == 0) return done > 0 ? done : fail(cpu, 32);
        int n = s.end.peer instanceof ArmUnix.Stream peer ? peer.put(data, done, data.length - done, done == 0 ? rights : null)
            : s.end.peer.put(data, done, data.length - done);
        done += n;
        if (n > 0) { looper.changed(null); continue; }
        if (s.nonblocking || (flags & 0x40) != 0) return done > 0 ? done : fail(cpu, 11);
        if (!looper.pause(Long.MAX_VALUE)) return done > 0 ? done : fail(cpu, 4);
      }
      return done;
    }
    if (s.family == NETLINK) return ask(cpu, s, data);
    if (s.family == UNIX) return sendPacket(cpu, s, data, flags, to, rights);
    if (to == null) to = s.remote;
    if (to == null) return fail(cpu, 89);
    if (data.length > 65507) return fail(cpu, 90);
    if (!to.local() && !to.multicast()) return fail(cpu, 101);
    if (s.local == null) s.local = new Addr(s.family == V6 ? new byte[16] : ANY, free(DGRAM), null);
    Addr from = s.local.any() ? new Addr(to.ip.length == 4 ? LOOPBACK : loop6(), s.local.port, null) : s.local;
    for (Socket o : new LinkedHashSet<>(sockets.values())) {
      if (o.type != DGRAM || o.local == null) continue;
      if (to.multicast() ? o.local.port != to.port || !member(o, to.ip) : !o.local.takes(to)) continue;
      if (o.remote != null && !o.remote.takes(from)) continue;
      if (o.queued + data.length <= BUFFER) queue(o, new Packet(data, from, null, data.length)); // a full buffer drops it, as UDP does
      if (!to.multicast()) break;
    }
    looper.changed(null);
    return data.length;
  }

  private static void queue(Socket to, Packet packet) {
    to.packets.add(packet);
    to.queued += packet.cost;
    to.arrived++;
  }

  /** A Unix domain packet is never lost: the sender waits for room. */
  private long sendPacket(ArmCpu cpu, Socket s, byte[] data, int flags, Addr to, ArmUnix.Rights rights) {
    if (s.type == SEQPACKET) to = null; // it is connected
    if (data.length > BUFFER - 32) return fail(cpu, 90);
    long until = deadline(s, 21);
    while (true) {
      if (s.error != 0) return heldError(cpu, s);
      if (s.shutWrite) return fail(cpu, 32);
      Addr address = to != null ? to : s.peer == null ? s.remote : null;
      Socket o = s.peer;
      if (address != null) {
        o = null;
        for (Socket other : sockets.values())
          if (other.type == DGRAM && other.family == UNIX && other.local != null && other.local.takes(address)) { o = other; break; }
        if (o == null) return fail(cpu, 111);
        if (o != s && o.peer != null && o.peer != s || o.remote != null && (s.local == null || !o.remote.takes(s.local))) return fail(cpu, 1);
      } else if (o == null) return fail(cpu, 107);
      else if (o.refs <= 0) {
        if (s.type == SEQPACKET) return fail(cpu, 32);
        s.peer = null;
        return fail(cpu, 111);
      }
      if (o.shutRead) return fail(cpu, 32);
      int cost = data.length + 768;
      if (o.packets.isEmpty() || o.queued + cost <= BUFFER && (o.peer == s || o.packets.size() <= 600)) { // Android's max_dgram_qlen
        queue(o, new Packet(data, s.local, ArmUnix.share(rights), cost));
        looper.changed(null);
        return data.length;
      }
      if (s.nonblocking || (flags & 0x40) != 0) return fail(cpu, 11);
      long left = until == 0 ? Long.MAX_VALUE : until - System.nanoTime();
      if (left <= 0) return fail(cpu, 11);
      if (!looper.pause(left)) return fail(cpu, 4);
    }
  }

  /** IP_ADD_MEMBERSHIP, IPV6_JOIN_GROUP or MCAST_JOIN_GROUP for this group. */
  private static boolean member(Socket s, byte[] group) {
    for (long key : new long[]{35, 42, 41L << 32 | 20, 41L << 32 | 42}) {
      byte[] value = s.options.get(key);
      if (value == null) continue;
      int at = (int) key == 42 ? group.length == 4 ? 12 : 16 : 0;
      if (value.length >= at + group.length && Arrays.equals(value, at, at + group.length, group, 0, group.length)) return true;
    }
    return false;
  }

  // struct msghdr: name, its length, the iovec, how many, control data, its length and flags, 8 bytes each

  private long[][] parts(long at) {
    long list = mem.read(at + 16, 8), count = mem.read(at + 24, 8);
    if (count < 0 || count > 1024) return null;
    long[][] parts = new long[(int) count][];
    for (int i = 0; i < count; i++) parts[i] = new long[]{mem.read(list + 16L * i, 8), mem.read(list + 16L * i + 8, 8)};
    return parts;
  }

  private static long total(long[][] parts) {
    long all = 0;
    for (long[] part : parts) {
      if (part[1] < 0) return -1;
      all = Math.min(all + Math.min(part[1], Integer.MAX_VALUE), Integer.MAX_VALUE);
    }
    return all;
  }

  private long sendMessage(ArmCpu cpu, int fd, long at, int flags) {
    ArmUnix.Rights rights = new ArmUnix.Rights();
    try {
      Socket s;
      synchronized (looper) { s = open(cpu, fd); }
      if (s == null) return -1;
      long[][] parts = parts(at);
      if (parts == null) return fail(cpu, 90);
      long all = total(parts);
      if (all < 0) return fail(cpu, 22);
      if (s.type != STREAM && all > BUFFER) return fail(cpu, 90);
      byte[] data = new byte[size(all)]; // a stream may take less than it is given
      int n = 0;
      for (long[] part : parts) {
        int k = (int) Math.min(part[1], data.length - n);
        if (k > 0) mem.get(part[0], data, n, k);
        n += k;
      }
      Addr to = address(mem.read(at, 8), mem.read(at + 8, 4));
      long control = mem.read(at + 32, 8), length = mem.read(at + 40, 8);
      if (length < 0 || length > 20480) return fail(cpu, 105); // optmem_max
      if (length != 0 && s.family == UNIX) {
        int error = unix.parse(control, length, rights);
        if (error != 0) return fail(cpu, error);
      } else for (long i = 0; length - i >= 16; ) {
        long size = mem.read(control + i, 8);
        if (size < 16 || size > length - i) return fail(cpu, 22);
        int type = (int) mem.read(control + i + 12, 4);
        if ((int) mem.read(control + i + 8, 4) == 1 && type != 1 && type != 2) // the kernel skips descriptors and credentials here
          throw new UnsupportedOperationException("ARM64 sendmsg with SOL_SOCKET ancillary data " + type);
        i += size + 7 & ~7;
      }
      synchronized (looper) { return send(cpu, fd, s, data, flags, to, rights.files.isEmpty() ? null : rights); }
    } catch (ArmMemory.Fault bad) { return fail(cpu, 14); }
    finally { unix.release(rights); }
  }

  /** What a receive tells besides the data. */
  private static final class Extra {
    final int[] flags = {0};
    ArmUnix.Rights rights;
  }

  private long receiveMessage(ArmCpu cpu, int fd, long at, int flags) {
    Extra extra = new Extra();
    try {
      long[][] parts = parts(at);
      Socket s;
      long n;
      synchronized (looper) {
        s = open(cpu, fd);
        if (s == null) return -1;
        if (parts == null) return fail(cpu, 90);
        if (total(parts) < 0) return fail(cpu, 22);
        n = receive(cpu, fd, s, List.of(parts), flags, mem.read(at, 8), at + 8, extra);
      }
      if (n < 0) return n;
      boolean cloexec = (flags & ArmUnix.CMSG_CLOEXEC) != 0;
      if (cloexec) extra.flags[0] |= ArmUnix.CMSG_CLOEXEC; // Linux gives it back
      byte[] sender = s.family == UNIX && s.flag(16) ? credentials(s) : null; // SO_PASSCRED
      mem.write(at + 40, 8, unix.deliver(mem.read(at + 32, 8), mem.read(at + 40, 8), extra.rights, sender, cloexec, extra.flags));
      mem.write(at + 48, 4, extra.flags[0]);
      return n;
    } catch (ArmMemory.Fault bad) { return fail(cpu, 14); }
    finally { unix.release(extra.rights); }
  }

  // struct mmsghdr is a msghdr and the length sent or received

  private long sendMessages(ArmCpu cpu, int fd, long list, long count, int flags) {
    synchronized (looper) { if (open(cpu, fd) == null) return -1; }
    int done = 0;
    try {
      while (done < Math.min(count, 1024)) {
        long at = list + 64L * done, n = sendMessage(cpu, fd, at, flags);
        if (n < 0) return done > 0 ? done : -1; // the next call meets the error again
        mem.write(at + 56, 4, n);
        done++;
        if (n < total(parts(at))) break;
      }
    } catch (ArmMemory.Fault bad) { if (done == 0) return fail(cpu, 14); }
    return done;
  }

  /** The time limit is looked at after each message only, and what is left of it is written back. */
  private long receiveMessages(ArmCpu cpu, int fd, long list, long count, int flags, long timeout) {
    int done = 0;
    try {
      long limit = timeout == 0 ? 0 : looper.timespec(timeout), start = System.nanoTime(), left = limit;
      if (limit < 0) return fail(cpu, 22);
      synchronized (looper) {
        Socket s = open(cpu, fd);
        if (s == null) return -1;
        if (s.error != 0) return heldError(cpu, s);
      }
      boolean one = (flags & 0x10000) != 0; // MSG_WAITFORONE
      flags &= ~0x10000;
      while (done < count) {
        long at = list + 64L * done, n = receiveMessage(cpu, fd, at, flags);
        if (n < 0) {
          int error = (int) mem.read(cpu.tls + 96, 4);
          if (done == 0) break;
          if (error != 11) synchronized (looper) { // the next call reports it
            Socket s = open(cpu, fd);
            if (s != null) s.error = error;
          }
          break;
        }
        mem.write(at + 56, 4, n);
        done++;
        if (one) flags |= 0x40;
        if (timeout != 0 && (left = Math.max(0, limit - (System.nanoTime() - start))) == 0) break;
      }
      if (timeout != 0) looper.putTime(timeout, left);
      return done == 0 && count != 0 ? -1 : done;
    } catch (ArmMemory.Fault bad) { return done > 0 ? done : fail(cpu, 14); }
  }

  // -- Netlink: what getifaddrs and its copies ask NETLINK_ROUTE for

  /** struct sockaddr_nl. The kernel is port 0. */
  private static byte[] netlink(int port) {
    return java.nio.ByteBuffer.allocate(12).order(java.nio.ByteOrder.LITTLE_ENDIAN).putShort((short) NETLINK).putShort((short) 0).putInt(port).array();
  }

  private long ask(ArmCpu cpu, Socket s, byte[] data) {
    var in = java.nio.ByteBuffer.wrap(data).order(java.nio.ByteOrder.LITTLE_ENDIAN);
    for (int at = 0; data.length - at >= 16; ) {
      int length = in.getInt(at), type = in.getShort(at + 4), flags = in.getShort(at + 6), sequence = in.getInt(at + 8);
      if (length < 16 || length > data.length - at) break;
      if (type == 18) return fail(cpu, 13); // RTM_GETLINK gives hardware addresses, which SELinux keeps from an app
      if (type == 22 && (flags & 0x300) == 0x300) { // RTM_GETADDR for all
        int family = length > 16 ? data[at + 16] : 0;
        var out = new java.io.ByteArrayOutputStream();
        if (family != V6) out.writeBytes(interfaceAddress(V4, 8, LOOPBACK, sequence));
        if (family != V4) out.writeBytes(interfaceAddress(V6, 128, loop6(), sequence));
        answer(s, out.toByteArray());
        answer(s, message(20, 3, 2, sequence).putInt(0).array()); // NLMSG_DONE
      } else if (type >= 16) { // nothing else is known here: NLMSG_ERROR with EOPNOTSUPP and the question
        answer(s, message(20 + length, 2, 0, sequence).putInt(-95).put(data, at, length).array());
      }
      at += length + 3 & ~3;
    }
    looper.changed(null);
    return data.length;
  }

  private static void answer(Socket s, byte[] data) {
    if (s.queued + data.length <= BUFFER) queue(s, new Packet(data, null, null, data.length));
    else s.error = 105; // ENOBUFS: answers were lost
  }

  private static java.nio.ByteBuffer message(int length, int type, int flags, int sequence) {
    return java.nio.ByteBuffer.allocate(length).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        .putInt(length).putShort((short) type).putShort((short) flags).putInt(sequence).putInt(Processes.pid());
  }

  /** RTM_NEWADDR of the loopback interface, with IFA_ADDRESS, IFA_LOCAL and IFA_LABEL (IPv4 only) and IFA_FLAGS. */
  private static byte[] interfaceAddress(int family, int prefix, byte[] ip, int sequence) {
    boolean four = family == V4;
    var out = message(24 + 4 + ip.length + (four ? 16 : 0) + 8, 20, 2, sequence);
    out.put((byte) family).put((byte) prefix).put((byte) 0x80).put((byte) 254).putInt(1); // permanent, of this host
    out.putShort((short) (4 + ip.length)).putShort((short) 1).put(ip);
    if (four) {
      out.putShort((short) 8).putShort((short) 2).put(ip);
      out.putShort((short) 7).putShort((short) 3).put(new byte[]{'l', 'o', 0, 0});
    }
    return out.putShort((short) 8).putShort((short) 8).putInt(0x80).array();
  }

  /** When SO_RCVTIMEO (20) or SO_SNDTIMEO (21) ends a wait, or 0. */
  private static long deadline(Socket s, int option) {
    byte[] timeout = s.options.get(1L << 32 | option);
    long until = 0;
    if (timeout != null && timeout.length >= 16) {
      long ns = long8(timeout, 0) * 1_000_000_000L + long8(timeout, 8) * 1000;
      if (ns > 0) until = System.nanoTime() + ns;
    }
    return until;
  }

  private long receive(ArmCpu cpu, int fd, Socket s, List<long[]> parts, int flags, long from, long fromLength, Extra extra) {
    long room = 0;
    for (long[] part : parts) room += part[1];
    int limit = size(room);
    boolean peek = (flags & 2) != 0, wait = !s.nonblocking && (flags & 0x40) == 0;
    byte[] data;
    long result;
    long until = deadline(s, 20);
    if (s.type == STREAM) {
      if (s.error != 0) return heldError(cpu, s);
      if (s.end == null) return fail(cpu, s.connecting ? 11 : 107);
      if (limit == 0) return 0;
      int want = (flags & 0x100) != 0 && wait ? Math.min(limit, s.end.queue.length) : 1; // MSG_WAITALL
      ArmUnix.Stream stream = s.end instanceof ArmUnix.Stream u ? u : null;
      while (s.end.count < (stream == null ? want : stream.reach(want))) {
        if (s.shutRead || s.end.peer.refs == 0 || s.end.peer.shut) break;
        if (!wait) return fail(cpu, 11);
        long left = until == 0 ? Long.MAX_VALUE : until - System.nanoTime();
        if (left <= 0) return fail(cpu, 11);
        if (!looper.pause(left)) return fail(cpu, 4);
      }
      if (s.end.count == 0) return 0;
      int n = Math.min(limit, s.end.count);
      if (stream != null) {
        n = stream.reach(n);
        if (extra != null) extra.rights = stream.rights(n);
      }
      data = new byte[n];
      s.end.take(data, 0, n, peek);
      result = data.length;
      if (fromLength != 0 && from != 0) mem.write(fromLength, 4, 0);
    } else {
      while (true) {
        if (s.error != 0) return heldError(cpu, s);
        if (!s.packets.isEmpty()) break;
        if (s.shutRead || s.hungUp()) {
          if (fromLength != 0 && from != 0) mem.write(fromLength, 4, 0);
          return 0;
        }
        if (!wait) return fail(cpu, 11);
        long left = until == 0 ? Long.MAX_VALUE : until - System.nanoTime();
        if (left <= 0) return fail(cpu, 11);
        if (!looper.pause(left)) return fail(cpu, 4);
        if (sockets.get(fd) != s) return fail(cpu, 9);
      }
      Packet p = peek ? s.packets.peek() : s.packets.poll();
      if (!peek) {
        s.queued -= p.cost;
        if (s.peer != null) s.peer.freed++;
      }
      if (extra != null) extra.rights = peek ? ArmUnix.share(p.rights) : p.rights;
      else if (!peek) unix.release(p.rights);
      data = p.data.length > limit ? Arrays.copyOf(p.data, limit) : p.data;
      if (extra != null && p.data.length > limit) extra.flags[0] |= 0x20;
      result = (flags & 0x20) != 0 ? p.data.length : data.length;
      if (s.family == NETLINK) put(from, fromLength, netlink(0));
      else if (p.from != null) put(from, fromLength, p.from, s.family);
      else if (from != 0 && fromLength != 0) mem.write(fromLength, 4, 0); // a Unix socket without a name
    }
    int done = 0;
    for (long[] part : parts) {
      int n = (int) Math.min(part[1], data.length - done);
      if (n <= 0) break;
      mem.put(part[0], Arrays.copyOfRange(data, done, done + n));
      done += n;
    }
    looper.changed(null);
    return result;
  }

  private static long long8(byte[] b, int at) { return java.nio.ByteBuffer.wrap(b).order(java.nio.ByteOrder.LITTLE_ENDIAN).getLong(at); }

  /** read(2) and write(2) on a socket. */
  long transfer(ArmCpu cpu, int fd, long ptr, long length, boolean read) {
    try {
      synchronized (looper) {
        Socket s = sockets.get(fd);
        if (s == null) return fail(cpu, 9);
        return read ? receive(cpu, fd, s, List.of(new long[]{ptr, length}), 0, 0, 0, null) : send(cpu, fd, s, mem.get(ptr, size(length)), 0, null, null);
      }
    } finally { unix.flush(); }
  }

  // -- Names

  /** A numeric address, or null. inet_aton also reads one to four decimal, octal or hexadecimal parts. */
  private static byte[] parse(String text, boolean loose) {
    if (text.indexOf(':') >= 0) {
      int zone = text.indexOf('%');
      if (zone >= 0) text = text.substring(0, zone);
      if (!text.matches("[0-9a-fA-F:.]+")) return null;
      try {
        InetAddress a = InetAddress.getByName(text);
        byte[] ip = a.getAddress();
        if (ip.length == 16) return ip;
        byte[] all = new byte[16]; // Java unmaps ::ffff:a.b.c.d
        all[10] = all[11] = -1;
        System.arraycopy(ip, 0, all, 12, 4);
        return all;
      } catch (UnknownHostException e) { return null; }
    }
    String[] parts = text.split("\\.", -1);
    if (parts.length > 4 || !loose && parts.length != 4) return null;
    long value = 0;
    for (int i = 0; i < parts.length; i++) {
      long part;
      try {
        if (!loose) {
          if (!parts[i].matches("0|[1-9][0-9]{0,2}")) return null;
          part = Long.parseLong(parts[i]);
        } else {
          if (parts[i].isEmpty() || !Character.isDigit(parts[i].charAt(0))) return null;
          part = Long.decode(parts[i]);
        }
      } catch (NumberFormatException e) { return null; }
      int bits = i == parts.length - 1 ? 8 * (4 - i) : 8;
      if (part >>> bits != 0) return null;
      value |= part << 8 * (4 - i) - bits;
    }
    return new byte[]{(byte) (value >> 24), (byte) (value >> 16), (byte) (value >> 8), (byte) value};
  }

  static String print(byte[] ip) {
    if (ip.length == 4) return (ip[0] & 255) + "." + (ip[1] & 255) + "." + (ip[2] & 255) + "." + (ip[3] & 255);
    byte[] four = unmap(ip);
    if (four.length == 4) return "::ffff:" + print(four);
    int best = -1, length = 1; // the longest run of two or more zero groups becomes ::
    for (int i = 0; i < 8; i++) {
      int n = 0;
      while (i + n < 8 && ip[2 * (i + n)] == 0 && ip[2 * (i + n) + 1] == 0) n++;
      if (n > length) { best = i; length = n; }
      i += n;
    }
    StringBuilder b = new StringBuilder();
    for (int i = 0; i < 8; i++) {
      if (i == best) { b.append("::"); i += length - 1; continue; }
      if (b.length() > 0 && b.charAt(b.length() - 1) != ':') b.append(':');
      b.append(Integer.toHexString((ip[2 * i] & 255) << 8 | ip[2 * i + 1] & 255));
    }
    return b.toString();
  }

  private static String reason(int code) {
    return switch (code) {
      case 0 -> "Success";
      case 2 -> "Temporary failure in name resolution";
      case 3 -> "Invalid value for ai_flags";
      case 5 -> "ai_family not supported";
      case 7 -> "No address associated with hostname";
      case 8 -> "hostname nor servname provided, or not known";
      case 9 -> "servname not supported for ai_socktype";
      case 10 -> "ai_socktype not supported";
      default -> "Unknown error";
    };
  }

  long lookup(long node, long service, long hints, long result) {
    int flags = hints == 0 ? 0 : (int) mem.read(hints, 4), family = hints == 0 ? 0 : (int) mem.read(hints + 4, 4),
        type = hints == 0 ? 0 : (int) mem.read(hints + 8, 4), protocol = hints == 0 ? 0 : (int) mem.read(hints + 12, 4);
    if (family != 0 && family != V4 && family != V6) return 5;
    if (node == 0 && service == 0) return 8;
    int port = 0;
    if (service != 0) {
      String text = mem.string(service, 64);
      Integer known = text.matches("[0-9]{1,5}") ? (Integer) Integer.parseInt(text) : (flags & 8) != 0 ? null
          : switch (text) { case "http" -> 80; case "https" -> 443; case "domain" -> 53; case "ftp" -> 21; default -> null; };
      if (known == null || known > 65535) return (flags & 8) != 0 ? 8 : 9;
      port = known;
    }
    List<byte[]> found = new ArrayList<>();
    String host = node == 0 ? null : mem.string(node, 1024);
    if (host == null) {
      if (family != V4) found.add((flags & 1) != 0 ? new byte[16] : loop6());
      if (family != V6) found.add((flags & 1) != 0 ? ANY : LOOPBACK);
    } else {
      byte[] numeric = parse(host, false);
      if (numeric != null) {
        if (family != 0 && numeric.length != (family == V4 ? 4 : 16)) return 1;
        found.add(numeric);
      } else if ((flags & 4) != 0) return 8;
      else if (host.equalsIgnoreCase("localhost") || host.equalsIgnoreCase("ip6-localhost")) {
        if (family != V6) found.add(LOOPBACK);
        if (family != V4) found.add(loop6());
      } else if (!rt.vm.network || rt.vm.framework.manifest != null
          && rt.vm.framework.context.permission("android.permission.INTERNET") != 0) return 7;
      else if (rt.vm.net.routeForHost(host) != null) {
        byte[] synthetic = rt.vm.net.routeForHost(host).syntheticIp();
        if (family == V6) {
          byte[] mapped6 = new byte[16];
          mapped6[10] = mapped6[11] = -1;
          System.arraycopy(synthetic, 0, mapped6, 12, 4);
          found.add(mapped6);
        } else {
          found.add(synthetic);
        }
      } else try {
        for (InetAddress a : InetAddress.getAllByName(host)) if (family == 0 || a.getAddress().length == (family == V4 ? 4 : 16)) found.add(a.getAddress());
      } catch (UnknownHostException e) { return 7; }
      if (found.isEmpty()) return 7;
    }
    List<Long> blocks = new ArrayList<>();
    long first = 0, last = 0;
    for (byte[] ip : found) for (int kind : type != 0 ? new int[]{type} : new int[]{STREAM, DGRAM}) {
      byte[] raw = bytes(new Addr(ip, port, null), ip.length == 4 ? V4 : V6);
      long at = mem.allocate(48 + 32);
      blocks.add(at);
      mem.put(at, new byte[80]);
      mem.write(at, 4, flags);
      mem.write(at + 4, 4, ip.length == 4 ? V4 : V6);
      mem.write(at + 8, 4, kind);
      mem.write(at + 12, 4, protocol != 0 ? protocol : kind == STREAM ? 6 : kind == DGRAM ? 17 : 0);
      mem.write(at + 16, 4, raw.length);
      if (first == 0 && (flags & 2) != 0 && host != null) mem.write(at + 24, 8, rt.libc.literal(host));
      mem.write(at + 32, 8, at + 48);
      mem.put(at + 48, raw);
      if (last != 0) mem.write(last + 40, 8, at); else first = at;
      last = at;
    }
    synchronized (looper) { lists.put(first, blocks); }
    mem.write(result, 8, first);
    return 0;
  }

  private void release(long first) {
    if (first == 0) return;
    List<Long> blocks;
    synchronized (looper) { blocks = lists.remove(first); }
    if (blocks == null) throw new IllegalArgumentException("ARM64 freed an unknown address list");
    for (long at : blocks) mem.free(at);
  }

  private long name(long[] x) {
    Addr a = address(x[0], x[1] & 0xffffffffL);
    if (a == null || a.path != null) return 5;
    if ((x[6] & 4) != 0 && (x[6] & 2) == 0) return 8; // a name is required and there is no reverse lookup
    byte[] host = ((a.local() && !a.any() && (x[6] & 2) == 0 ? "localhost" : print(a.ip)) + "\0").getBytes(StandardCharsets.US_ASCII);
    byte[] service = (a.port + "\0").getBytes(StandardCharsets.US_ASCII);
    if (x[2] != 0 && x[3] != 0) {
      if (host.length > (x[3] & 0xffffffffL)) return 14;
      mem.put(x[2], host);
    }
    if (x[4] != 0 && x[5] != 0) {
      if (service.length > (x[5] & 0xffffffffL)) return 14;
      mem.put(x[4], service);
    }
    return 0;
  }

  /** The loopback interface, which is also all that Java's NetworkInterface could name inside this VM. */
  private long interfaces(long result) {
    List<Long> blocks = new ArrayList<>();
    long first = 0, last = 0;
    for (byte[] ip : new byte[][]{LOOPBACK, loop6()}) {
      long at = mem.allocate(56 + 64);
      blocks.add(at);
      mem.put(at, new byte[120]);
      byte[] mask = ip.length == 4 ? new byte[]{-1, 0, 0, 0} : new byte[16];
      if (mask.length == 16) Arrays.fill(mask, (byte) -1);
      int family = ip.length == 4 ? V4 : V6;
      mem.write(at + 8, 8, rt.libc.literal("lo"));
      mem.write(at + 16, 4, 0x10049); // up, loopback, running
      mem.write(at + 24, 8, at + 56);
      mem.write(at + 32, 8, at + 88);
      mem.put(at + 56, bytes(new Addr(ip, 0, null), family));
      byte[] raw = bytes(new Addr(ip, 0, null), family);
      System.arraycopy(mask, 0, raw, family == V4 ? 4 : 8, mask.length);
      mem.put(at + 88, raw);
      if (last != 0) mem.write(last, 8, at); else first = at;
      last = at;
    }
    synchronized (looper) { lists.put(first, blocks); }
    mem.write(result, 8, first);
    return 0;
  }
}
