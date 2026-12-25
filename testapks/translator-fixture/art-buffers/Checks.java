package fixture;

import java.io.RandomAccessFile;
import java.nio.Buffer;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.IntBuffer;
import java.nio.MappedByteBuffer;
import java.nio.ReadOnlyBufferException;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.Path;

public class Checks {
  private static String errTag(Runnable r) {
    try {
      r.run();
      return "NONE";
    } catch (ReadOnlyBufferException e) {
      return "ROBE";
    } catch (UnsupportedOperationException e) {
      return "UOE";
    } catch (Throwable t) {
      return t.getClass().getSimpleName();
    }
  }

  public static String run() throws Exception {
    StringBuilder out = new StringBuilder();

    ByteBuffer db = ByteBuffer.allocateDirect(32).order(ByteOrder.LITTLE_ENDIAN);
    db.putInt(0x13572468).putInt(0x24681357).putInt(0x55aa33cc).flip();
    if (!db.isDirect() || !db.hasArray()) out.append("allocateDirect hasArray=").append(db.hasArray()).append('\n');
    int off = db.arrayOffset();
    byte[] arr = db.array();
    if (off != 0 || arr.length != 32) out.append("allocateDirect off=").append(off).append(" len=").append(arr.length).append('\n');
    int le0 = (arr[off] & 0xff) | ((arr[off + 1] & 0xff) << 8) | ((arr[off + 2] & 0xff) << 16) | ((arr[off + 3] & 0xff) << 24);
    if (le0 != 0x13572468) out.append("backing array mismatch: ").append(Integer.toHexString(le0)).append('\n');

    ByteBuffer zero = ByteBuffer.allocateDirect(0);
    if (!zero.hasArray() || zero.arrayOffset() != 0 || zero.array().length != 0) {
      out.append("allocateDirect(0) mismatch\n");
    }

    ByteBuffer dup = db.duplicate();
    dup.position(8).limit(12);
    ByteBuffer sl = dup.slice();
    if (!sl.hasArray() || sl.array() != arr || sl.arrayOffset() != 8) {
      out.append("slice has=").append(sl.hasArray()).append(" off=").append(sl.arrayOffset()).append('\n');
    }
    ByteBuffer sl2 = db.slice(8, 4);
    if (!sl2.hasArray() || sl2.array() != arr || sl2.arrayOffset() != 8) {
      out.append("slice(8,4) mismatch\n");
    }
    Buffer asBuf = sl;
    if (!asBuf.hasArray() || asBuf.array() != arr || asBuf.arrayOffset() != 8) {
      out.append("Buffer dispatch mismatch\n");
    }
    arr[4] = 0x5a;
    if ((db.get(4) & 0xff) != 0x5a) out.append("array write not visible to get(4)\n");
    arr[5] = 0x3c;
    db.position(2).limit(10);
    if (db.array() != arr) out.append("position/content change lost backing array identity\n");
    db.position(0).limit(12);
    ByteBuffer copy = ByteBuffer.allocate(32);
    copy.put(db.duplicate());
    if ((copy.get(5) & 0xff) != 0x3c) out.append("array write not visible to put(ByteBuffer)\n");

    ByteBuffer ro = db.asReadOnlyBuffer();
    if (ro.hasArray() || !"ROBE".equals(errTag(ro::array)) || !"ROBE".equals(errTag(ro::arrayOffset))) {
      out.append("read-only direct buffer mismatch\n");
    }
    ByteBuffer roSlice = ro.slice();
    if (roSlice.hasArray() || !"ROBE".equals(errTag(roSlice::array)) || !"ROBE".equals(errTag(roSlice::arrayOffset))) {
      out.append("read-only direct slice mismatch\n");
    }

    if (db.asIntBuffer().hasArray()) out.append("asIntBuffer should not report hasArray\n");
    ByteBuffer heap = ByteBuffer.wrap(new byte[] {1, 2, 3, 4});
    if (!heap.hasArray() || heap.arrayOffset() != 0 || heap.array()[2] != 3) out.append("heap buffer mismatch\n");
    IntBuffer ib = IntBuffer.allocate(4);
    Buffer ibBuf = ib;
    if (!ibBuf.hasArray() || ibBuf.arrayOffset() != 0) out.append("IntBuffer mismatch\n");

    Path tmp = Files.createTempFile("art-buf-", ".bin");
    try (RandomAccessFile raf = new RandomAccessFile(tmp.toFile(), "rw")) {
      raf.write(new byte[32]);
      MappedByteBuffer mb = raf.getChannel().map(FileChannel.MapMode.READ_WRITE, 0, 32);
      if (mb.hasArray() || !"UOE".equals(errTag(mb::array)) || !"UOE".equals(errTag(mb::arrayOffset))) {
        out.append("FileChannel.map buffer mismatch\n");
      }
    } finally {
      Files.deleteIfExists(tmp);
    }

    return out.toString();
  }
}
