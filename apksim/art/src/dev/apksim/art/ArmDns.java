package dev.apksim.art;

import java.io.IOException;
import java.net.InetAddress;
import java.nio.ByteBuffer;
import java.util.Arrays;
import java.util.Locale;
import java.util.concurrent.*;

/** libandroid's asynchronous resolver. The guest polls one end of a local socket pair. Only the
 * worker sees host addresses, with the same network policy and routing as guest name lookups. */
final class ArmDns {
  private static final int IN = 1, A = 1, AAAA = 28, ANY = 255;
  private static final int EINVAL = -22, ENETUNREACH = -101, EBADF = -9, EIO = -5;
  private final ExecutorService workers = new ThreadPoolExecutor(0, 16, 30, TimeUnit.SECONDS,
      new SynchronousQueue<>(), task -> {
        Thread t = new Thread(null, task, "apksim-arm-dns", 0, false);
        t.setDaemon(true);
        return t;
      });

  private ArmDns(Vm vm) { vm.threads.track(workers); }

  private static final class Reply extends ArmLooper.Pipe {
    Reply() {
      super(2, false, true);
      peer = new ArmLooper.Pipe(2, false);
      peer.peer = this;
    }

    void finish(ArmLooper looper, byte[] packet) {
      synchronized (looper) {
        if (refs == 0) return; // cancelled, even if the number already names something else
        if (packet != null) put(packet, 0, packet.length);
        peer.refs = 0;
        looper.changed(null);
      }
    }
  }

  static long call(ArmRuntime rt, String name, long[] x) {
    ArmLooper looper = rt.libc.looper;
    if (name.equals("android_res_nresult")) return result(rt, (int) x[0], x[1], x[2], x[3]);
    if (name.equals("android_res_cancel")) {
      synchronized (looper) {
        if (looper.pipe((int) x[0]) instanceof Reply) looper.close((int) x[0]);
      }
      return 0;
    }

    if (x[1] == 0) return EINVAL;
    Question q = name.equals("android_res_nsend") ? raw(rt.mem, x[1], x[2]) : query(rt.mem, x[1], (int) x[2], (int) x[3]);
    if (q == null) return EINVAL;
    Vm vm = rt.vm;
    boolean loopback = q.host.equals("localhost") || q.host.equals("ip6-localhost") || q.host.endsWith(".localhost");
    boolean invalid = (q.host.equals("invalid") || q.host.endsWith(".invalid")) && vm.net.routeForHost(q.host) == null;
    if (!loopback && !invalid) {
      if (!vm.network) return ENETUNREACH; // includes replay and --no-network
      if (vm.framework.manifest != null && vm.framework.context.permission("android.permission.INTERNET") != 0) return -13;
    }
    Reply reply = new Reply();
    int fd = looper.addPipe(reply);
    if (fd < 0) return fd;
    if (invalid) reply.finish(looper, q.answer(3));
    else if (q.cls != IN) reply.finish(looper, null);
    else if (loopback) {
      byte[] v6 = new byte[16];
      v6[15] = 1;
      reply.finish(looper, q.answer(0, new byte[]{127, 0, 0, 1}, v6));
    } else if (q.type != A && q.type != AAAA && q.type != ANY) reply.finish(looper, null);
    else try {
      vm.state(ArmDns.class, ArmDns::new).workers.execute(() -> resolve(vm, looper, reply, q));
    } catch (RejectedExecutionException e) {
      synchronized (looper) {
        if (looper.pipe(fd) == reply) looper.close(fd);
      }
      return -11; // EAGAIN
    }
    return fd;
  }

  private static void resolve(Vm vm, ArmLooper looper, Reply reply, Question q) {
    synchronized (looper) { if (reply.refs == 0) return; }
    byte[] packet = null;
    try {
      if (!vm.network || vm.threads.closed) return;
      InetAddress[] addresses = GuestNet.addresses(vm, q.host);
      if (!vm.network || vm.threads.closed) return;
      // Match ArmSockets.lookup for an IPv6-only client of --network-host.
      if (q.type == AAAA && vm.net.routeForHost(q.host) != null) {
        byte[] mapped = new byte[16];
        mapped[10] = mapped[11] = -1;
        System.arraycopy(addresses[0].getAddress(), 0, mapped, 12, 4);
        packet = q.answer(0, mapped);
      } else packet = q.answer(0, Arrays.stream(addresses).map(InetAddress::getAddress).toArray(byte[][]::new));
    } catch (IOException | SecurityException ignored) {
      // UnknownHostException also covers transient failures. Never cache one as NXDOMAIN.
    } finally { reply.finish(looper, packet); }
  }

  private static int result(ArmRuntime rt, int fd, long rcode, long answer, long size) {
    ArmLooper looper = rt.libc.looper;
    synchronized (looper) {
      if (!(looper.pipe(fd) instanceof Reply reply)) return EBADF;
      try {
        if (answer == 0 && size != 0) return -14; // EFAULT
        while (reply.peer.refs != 0) {
          if (reply.nonblocking) return -11;
          if (!looper.pause(Long.MAX_VALUE)) return -4;
          if (looper.pipe(fd) != reply) return EBADF;
        }
        int n = reply.count;
        if (n < 12) return EIO;
        if (rcode != 0) rt.mem.write(rcode, 4, reply.queue[3] & 15);
        reply.count = 0; // duplicates share the consumed reply
        if (Long.compareUnsigned(size, n) < 0) return -90; // EMSGSIZE
        rt.mem.put(answer, Arrays.copyOf(reply.queue, n));
        return n;
      } finally {
        if (looper.pipe(fd) == reply) looper.close(fd);
      }
    }
  }

  private record Question(String host, int cls, int type, byte[] question) {
    byte[] answer(int rcode, byte[]... addresses) {
      ByteBuffer b = ByteBuffer.allocate(Math.min(65535, question.length + 28 * addresses.length));
      b.put(question);
      b.putShort(2, (short) (0x8080 | (b.getShort(2) & 0x110) | rcode)); // QR, RA, echoed RD and CD
      b.putInt(8, 0); // omit authority and additional records
      int count = 0;
      for (byte[] ip : addresses) {
        int kind = ip.length == 4 ? A : AAAA;
        if (type != ANY && type != kind) continue;
        if (b.remaining() < 12 + ip.length) {
          b.put(2, (byte) (b.get(2) | 2)); // TC
          break;
        }
        // Owner name points to the question. TTL zero, since radio and routing controls may change.
        b.putShort((short) 0xc00c).putShort((short) kind).putShort((short) IN).putInt(0).putShort((short) ip.length).put(ip);
        count++;
      }
      b.putShort(6, (short) count);
      return Arrays.copyOf(b.array(), b.position());
    }
  }

  private static Question query(ArmMemory mem, long at, int cls, int type) {
    int length = (int) mem.find(at, 0, 256);
    if (length == 0 || length == 256 || cls <= 0 || cls > 65535 || type <= 0 || type > 65535) return null;
    byte[] name = mem.get(at, length);
    if (name[length - 1] == '.') length--;
    if (length < 1 || length > 253) return null;
    ByteBuffer b = ByteBuffer.allocate(12 + length + 2 + 4);
    b.putShort((short) ThreadLocalRandom.current().nextInt()).putShort((short) 0x0100).putShort((short) 1);
    b.position(12);
    for (int start = 0, i = 0; i <= length; i++) {
      if (i != length && name[i] != '.') continue;
      int n = i - start;
      if (n < 1 || n > 63) return null;
      b.put((byte) n).put(name, start, n);
      start = i + 1;
    }
    b.put((byte) 0).putShort((short) type).putShort((short) cls);
    return parse(b.array());
  }

  private static Question raw(ArmMemory mem, long at, long size) {
    if (size < 17 || size > 65535) return null;
    return parse(mem.get(at, (int) Math.min(size, 12 + 255 + 4)));
  }

  // One ordinary question. Its first name cannot point back to any previous name in the message.
  private static Question parse(byte[] message) {
    ByteBuffer b = ByteBuffer.wrap(message);
    if ((b.get(2) & 0xf8) != 0 || b.getShort(4) != 1) return null;
    b.position(12);
    StringBuilder host = new StringBuilder();
    while (true) {
      if (b.remaining() < 5) return null;
      int n = b.get() & 255;
      if (n == 0) break;
      if (n > 63 || n > b.remaining()) return null;
      if (!host.isEmpty()) host.append('.');
      for (int i = 0; i < n; i++) {
        int c = b.get() & 255;
        if (c <= 32 || c >= 127 || c == '.') return null;
        host.append((char) c);
      }
    }
    int type = Short.toUnsignedInt(b.getShort()), cls = Short.toUnsignedInt(b.getShort());
    if (host.isEmpty() || type == 0 || cls == 0) return null;
    return new Question(host.toString().toLowerCase(Locale.ROOT), cls, type, Arrays.copyOf(message, b.position()));
  }
}
