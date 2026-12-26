package dev.apksim;

import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.lang.reflect.InvocationTargetException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.concurrent.TimeUnit;

import static java.nio.charset.StandardCharsets.US_ASCII;

/** scripts/check-adb-push.sh. Drive the real sync handler without opening a socket. */
public class AdbPushCheck {
  private static final Path ROOT = Path.of(System.getProperty("java.io.tmpdir"), "data-local-tmp");
  private static final int TIME = 0x80000001;
  private static int failures;

  private static void check(boolean ok, String what) {
    if (!ok) {
      System.err.println("FAIL: " + what);
      failures++;
    }
  }

  private static byte[] packet(String id, int word, String data) {
    return ByteBuffer.allocate(8 + data.length()).order(ByteOrder.LITTLE_ENDIAN)
        .put(id.getBytes(US_ASCII)).putInt(word).put(data.getBytes(US_ASCII)).array();
  }

  private static byte[] join(byte[]... packets) {
    var out = new ByteArrayOutputStream();
    for (byte[] packet : packets) out.writeBytes(packet);
    return out.toByteArray();
  }

  private static byte[] done(int time) {
    return join(packet("DONE", time, ""), packet("QUIT", 0, ""));
  }

  private interface Action { void run(AdbServer.Stream stream) throws Exception; }

  // The second transport acknowledgement is sent when sync asks for the next chunk. This lets a second
  // push finish while the first writer is still open, or a directory appear just before the rename.
  private static String push(String name, String first, byte[] rest, Action between) throws Exception {
    var type = Class.forName("dev.apksim.AdbServer$Connection");
    var connection = type.getDeclaredConstructor();
    connection.setAccessible(true);
    var c = connection.newInstance();
    var ctor = AdbServer.Stream.class.getDeclaredConstructor(type, int.class, int.class, String.class);
    ctor.setAccessible(true);
    var s = ctor.newInstance(c, 1, 1, "sync:");
    var reply = new ByteArrayOutputStream();
    var out = type.getDeclaredField("out");
    out.setAccessible(true);
    var transport = new ByteArrayOutputStream() {
      int acks;
      boolean ran;
      @Override public void flush() throws IOException {
        if (buf[0] == 'W') {  // WRTE, after its 24-byte transport header
          reply.write(buf, 24, count - 24);
          s.window.release();
        } else if (++acks == 2) {
          try {
            if (between != null) {
              between.run(s);
              ran = true;
            }
          } catch (Exception e) {
            throw new IOException(e);
          }
        }
        reset();
      }
    };
    out.set(c, transport);
    String arg = "/data/local/tmp/" + name + "/item," + 0100755;
    s.received(join(packet("SEND", arg.length(), arg), packet("DATA", first.length(), first)));
    s.received(rest);
    var sync = AdbServer.class.getDeclaredMethod("sync", AdbServer.Stream.class);
    sync.setAccessible(true);
    try {
      sync.invoke(null, s);
      s.out.flush();
    } catch (InvocationTargetException e) {
      if (e.getCause() instanceof EOFException) return "EOF";
      throw e;
    } finally {
      check(between == null || transport.ran, name + " skipped its mid-transfer check");
    }
    return reply.toString(US_ASCII);
  }

  private static boolean clean(Path dir) throws IOException {
    try (var entries = Files.list(dir)) {
      return entries.allMatch(p -> p.getFileName().toString().equals("item"));
    }
  }

  public static void main(String[] args) throws Exception {
    Path item = Files.createDirectories(ROOT.resolve("success")).resolve("item");
    Files.writeString(item, "old");
    var mode = Files.getPosixFilePermissions(item);
    String okay = "OKAY\0\0\0\0";
    check(push("success", "one", join(packet("DATA", 3, "two"), done(TIME)), stream -> {
      check(Files.readString(item).equals("old"), "destination changed before DONE");
      try (var entries = Files.list(item.getParent())) {
        var names = entries.filter(p -> !p.equals(item)).map(p -> p.getFileName().toString()).toList();
        check(names.size() == 1 && names.getFirst().startsWith(".") && names.getFirst().endsWith(".adbpush"),
            "MediaStore must skip the file in progress");
      }
    }).equals(okay), "success reply");
    check(Files.readString(item).equals("onetwo") && clean(item.getParent()), "complete replacement");
    check(Files.getPosixFilePermissions(item).equals(mode), "ordinary creation mode");
    check(Files.getLastModifiedTime(item).to(TimeUnit.SECONDS) == Integer.toUnsignedLong(TIME), "unsigned mtime");

    Path sibling = Files.createDirectories(ROOT.resolve("sibling")).resolve(".item.adbpush");
    Files.writeString(sibling, "keep");
    check(push("sibling", "new", done(TIME), null).equals(okay), "push beside unrelated file");
    check(Files.exists(sibling) && Files.readString(sibling).equals("keep"), "unrelated sibling lost");

    for (String name : new String[] {"header", "body", "bad"}) {
      Path target = Files.createDirectories(ROOT.resolve(name)).resolve("item");
      Files.writeString(target, "old");
      byte[] rest = switch (name) {
        case "header" -> new byte[] {'D'};
        case "body" -> packet("DATA", 4, "ab");
        default -> packet("DATA", 65537, "");
      };
      String result = push(name, "partial", rest, name.equals("bad") ? null : AdbServer.Stream::remoteClosed);
      check(name.equals("bad") ? result.startsWith("FAIL") : result.equals("EOF"), name + " response");
      check(Files.readString(target).equals("old"), name + " replaced destination");
      check(clean(target.getParent()), name + " leaked staging");
    }

    Path folder = ROOT.resolve("move/item");
    check(push("move", "partial", done(TIME), stream -> Files.writeString(Files.createDirectory(folder).resolve("child"), "keep"))
        .startsWith("FAIL"), "move failure reply");
    check(Files.readString(folder.resolve("child")).equals("keep") && clean(folder.getParent()), "failed move cleanup");

    // Moving the parent away and putting a file there makes both timestamp and cleanup fail.
    for (String name : new String[] {"finish", "disconnect", "malformed"}) {
      Path parent = Files.createDirectory(ROOT.resolve(name));
      Path moved = ROOT.resolve(name + "-moved");
      Files.writeString(parent.resolve("item"), "old");
      byte[] rest = switch (name) {
        case "finish" -> done(TIME);
        case "disconnect" -> new byte[] {'D'};
        default -> packet("DATA", 65537, "");
      };
      String result = push(name, "partial", rest, stream -> {
        Files.move(parent, moved);
        Files.writeString(parent, "keep");
        if (name.equals("disconnect")) stream.remoteClosed();
      });
      boolean expected = switch (name) {
        case "finish" -> result.startsWith("FAIL") && result.contains("/data/local/tmp/finish/item: ")
            && !result.contains(".adbpush") && !result.contains(ROOT.toString());
        case "disconnect" -> result.equals("EOF");
        default -> result.startsWith("FAIL") && result.endsWith("bad sync packet DATA");
      };
      check(expected, name + " cleanup masked the transfer result");
      check(Files.readString(parent).equals("keep") && Files.readString(moved.resolve("item")).equals("old"),
          name + " cleanup changed existing data");
    }

    Files.createDirectories(ROOT.resolve("refused/item"));
    String retry = "/data/local/tmp/retry/item," + 0100644;
    String replies = push("refused", "drop", join(packet("DONE", 0, ""), packet("SEND", retry.length(), retry),
        packet("DATA", 2, "ok"), done(TIME)), null);
    check(replies.startsWith("FAIL") && replies.endsWith(okay) && Files.readString(ROOT.resolve("retry/item")).equals("ok"),
        "drain a refused SEND and accept the next one");

    Path shared = ROOT.resolve("overlap/item");
    Path published = ROOT.resolve("published");
    String result = push("overlap", "a", join(packet("DATA", 2, "bc"), done(TIME)), stream -> {
      check(push("overlap", "winner", done(123), null).equals(okay), "inner push");
      Files.createLink(published, shared);
    });
    check(Files.readString(published).equals("winner") && Files.getLastModifiedTime(published).to(TimeUnit.SECONDS) == 123,
        "later writes changed a published file");
    check(result.equals(okay) && Files.readString(shared).equals("abc") && clean(shared.getParent()), "last push wins intact");
    if (failures != 0) throw new AssertionError(failures + " adb push checks failed");
    System.out.println("adb push checks passed");
  }
}
