package dev.apksim.art;

import java.io.FilterOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.PushbackInputStream;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.zip.DataFormatException;
import java.util.zip.Deflater;
import java.util.zip.GZIPInputStream;
import java.util.zip.GZIPOutputStream;
import java.util.zip.Inflater;

/** libz over the JDK's own deflate. The guest sees zlib's z_stream; the state behind it stays in Java. */
final class ArmZlib {
  private static final int OK = 0, END = 1, NEED_DICT = 2, STREAM = -2, DATA = -3, MEM = -4, BUF = -5;
  private static final int CHUNK = 1 << 16;
  private static final int[] CRC = new int[256];
  static {
    for (int i = 0; i < 256; i++) {
      int c = i;
      for (int k = 0; k < 8; k++) c = c >>> 1 ^ ((c & 1) != 0 ? 0xedb88320 : 0);
      CRC[i] = c;
    }
  }

  private final ArmLibc libc;
  private final ArmMemory mem;
  private long table;

  private static final class Stream {
    Inflater in;
    Deflater out;
    boolean gzip, any, raw;
    // A gzip header being read, or the header and trailer being written.
    byte[] pending = {};
    int at, header, extra, flags;
    boolean body, finished, finishing;
    int crc;
    long total;
  }
  private final Map<Long, Stream> streams = new HashMap<>();
  private long next = 1;

  ArmZlib(ArmLibc libc, ArmMemory mem) { this.libc = libc; this.mem = mem; }

  static int crc(int crc, byte[] b, int n) {
    crc = ~crc;
    for (int i = 0; i < n; i++) crc = crc >>> 8 ^ CRC[(crc ^ b[i]) & 255];
    return ~crc;
  }
  static int adler(int adler, byte[] b, int n) {
    int low = adler & 0xffff, high = adler >>> 16;
    for (int i = 0; i < n;) {
      int stop = Math.min(n, i + 5552);
      while (i < stop) { low += b[i++] & 255; high += low; }
      low %= 65521;
      high %= 65521;
    }
    return high << 16 | low;
  }

  private long sum(boolean crc, long from, long buffer, long size) {
    if (buffer == 0) return crc ? 0 : 1;
    int value = (int) from;
    byte[] part = new byte[(int) Math.min(CHUNK, size)];
    for (long done = 0; done < size; ) {
      int n = (int) Math.min(part.length, size - done);
      mem.get(buffer + done, part, 0, n);
      value = crc ? crc(value, part, n) : adler(value, part, n);
      done += n;
    }
    return value & 0xffffffffL;
  }

  ArmImport bind(String name) {
    return switch (name) {
      case "crc32" -> (cpu, s) -> sum(true, cpu.x[0], cpu.x[1], cpu.x[2] & 0xffffffffL);
      case "crc32_z" -> (cpu, s) -> sum(true, cpu.x[0], cpu.x[1], cpu.x[2]);
      case "adler32" -> (cpu, s) -> sum(false, cpu.x[0], cpu.x[1], cpu.x[2] & 0xffffffffL);
      case "adler32_z" -> (cpu, s) -> sum(false, cpu.x[0], cpu.x[1], cpu.x[2]);
      case "get_crc_table" -> (cpu, s) -> {
        synchronized (this) {
          if (table == 0) {
            table = mem.allocate(1024);
            for (int i = 0; i < 256; i++) mem.write(table + 4 * i, 4, CRC[i]);
          }
          return table;
        }
      };
      case "zlibVersion" -> (cpu, s) -> libc.literal("1.3.1");
      case "zError" -> (cpu, s) -> libc.literal(message((int) cpu.x[0]));
      case "compressBound" -> (cpu, s) -> bound(cpu.x[0]);
      case "deflateBound" -> (cpu, s) -> bound(cpu.x[1]) + 12;
      case "inflateInit_" -> (cpu, s) -> open(cpu.x[0], new Stream(), 15, true, 0, 0);
      case "inflateInit2_" -> (cpu, s) -> open(cpu.x[0], new Stream(), (int) cpu.x[1], true, 0, 0);
      case "deflateInit_" -> (cpu, s) -> open(cpu.x[0], new Stream(), 15, false, (int) cpu.x[1], 0);
      case "deflateInit2_" -> (cpu, s) -> (int) cpu.x[2] != 8 ? STREAM
          : open(cpu.x[0], new Stream(), (int) cpu.x[3], false, (int) cpu.x[1], (int) cpu.x[5]);
      case "inflate", "deflate" -> (cpu, s) -> {
        Stream z = stream(cpu.x[0]);
        if (z == null || (z.in != null) != name.equals("inflate")) return STREAM;
        return z.in != null ? inflate(cpu.x[0], z, (int) cpu.x[1]) : deflate(cpu.x[0], z, (int) cpu.x[1]);
      };
      case "inflateEnd", "deflateEnd" -> (cpu, s) -> {
        Stream z = stream(cpu.x[0]);
        if (z == null) return STREAM;
        synchronized (this) { streams.remove(mem.read(cpu.x[0] + 56, 8)); }
        if (z.in != null) z.in.end(); else z.out.end();
        mem.write(cpu.x[0] + 56, 8, 0);
        return z.out != null && !z.finished && z.total != 0 ? DATA : OK;
      };
      case "inflateReset", "deflateReset", "inflateReset2" -> (cpu, s) -> {
        Stream z = stream(cpu.x[0]);
        if (z == null) return STREAM;
        if (name.equals("inflateReset2")) {
          synchronized (this) { streams.remove(mem.read(cpu.x[0] + 56, 8)); }
          z.in.end();
          return open(cpu.x[0], new Stream(), (int) cpu.x[1], true, 0, 0);
        }
        if (z.any) { z.in.end(); z.in = new Inflater(false); z.gzip = false; }
        else if (z.in != null) z.in.reset();
        else z.out.reset();
        z.pending = new byte[0];
        z.at = z.header = z.extra = z.crc = 0;
        z.total = 0;
        z.finished = z.finishing = false;
        begin(z);
        counters(cpu.x[0], z);
        return OK;
      };
      case "deflateParams" -> (cpu, s) -> {
        Stream z = stream(cpu.x[0]);
        if (z == null) return STREAM;
        z.out.setLevel((int) cpu.x[1]);
        z.out.setStrategy(Math.min(2, (int) cpu.x[2]));
        return OK;
      };
      case "inflateSetDictionary", "deflateSetDictionary" -> (cpu, s) -> {
        Stream z = stream(cpu.x[0]);
        if (z == null) return STREAM;
        byte[] words = mem.get(cpu.x[1], (int) cpu.x[2]);
        try { if (z.in != null) z.in.setDictionary(words); else z.out.setDictionary(words); }
        catch (IllegalArgumentException wrong) { return DATA; }
        return OK;
      };
      case "uncompress", "uncompress2", "compress", "compress2" -> (cpu, s) -> once(name, cpu);
      default -> null;
    };
  }

  // File calls must stay out of ArmLibc.pure: even a native library needs the VM's descriptors.
  private final Map<Long, Gzip> files = new ConcurrentHashMap<>();

  private static final class Compressed extends GZIPOutputStream {
    Compressed(OutputStream sink, String mode) throws IOException {
      super(sink, 8192);
      for (char c : mode.toCharArray()) if (c >= '0' && c <= '9') def.setLevel(c - '0');
    }
  }

  private static final class Gzip {
    final int fd;
    final GuestFiles.Cursor cursor;
    InputStream input;
    OutputStream output;
    boolean eof, failed;
    long position;

    Gzip(int fd, GuestFiles.Cursor cursor) { this.fd = fd; this.cursor = cursor; }

    // zlib also reads plain files. Probe only on first read, when a corrupt header is a read error.
    InputStream reader() throws IOException {
      if (input == null) {
        var source = new PushbackInputStream(cursor.input, 2) {
          @Override public void close() {} // the descriptor owns the cursor, including duplicates
        };
        byte[] head = source.readNBytes(2);
        source.unread(head);
        input = head.length == 2 && head[0] == 31 && head[1] == (byte) 139 ? new GZIPInputStream(source) : source;
      }
      return input;
    }

    void writer(String mode) throws IOException {
      OutputStream sink = new FilterOutputStream(cursor.output) {
        @Override public void write(byte[] bytes, int off, int n) throws IOException { out.write(bytes, off, n); }
        @Override public void close() {} // as for reader()
      };
      output = mode.contains("T") ? sink : new Compressed(sink, mode);
    }
  }

  private long gzopen(ArmCpu cpu) {
    String mode = mem.string(cpu.x[1], 64);
    int flags = ArmStreams.flags(mode);
    if (flags < 0 || mode.contains("+") || mode.startsWith("r") && mode.contains("T")) {
      libc.errno(cpu, 22);
      return 0;
    }
    int fd = (int) libc.open(cpu, cpu.x[0], flags);
    if (fd < 0) return 0;
    long handle = 0;
    try {
      Vm.Obj file = libc.files.descriptor(fd);
      if (file == null || !(file.data instanceof GuestFiles.Cursor cursor)) { libc.errno(cpu, 22); return 0; }
      Gzip gz = new Gzip(fd, cursor);
      if (!mode.startsWith("r")) gz.writer(mode);
      handle = mem.allocate(24); // gzFile_s: have, next, pos. No bytes are exposed for the getc macro.
      mem.fill(handle, 24, 0);
      files.put(handle, gz);
      return handle;
    } catch (IOException e) { libc.errno(cpu, 5); return 0; }
    finally { if (handle == 0) libc.closeQuietly(fd); }
  }

  ArmImport bindFile(String name) {
    return switch (name) {
      case "gzopen", "gzopen64" -> (cpu, s) -> gzopen(cpu);
      case "gzread", "gzwrite", "gzprintf", "gzvprintf", "gzclose", "gzclose_r", "gzclose_w",
          "gzeof", "gztell", "gztell64", "gzgetc", "gzgetc_", "gzputc" -> (cpu, s) -> gzip(cpu, name);
      default -> null;
    };
  }

  private long gzip(ArmCpu cpu, String name) {
    long handle = cpu.x[0];
    Gzip gz = files.get(handle);
    int error = switch (name) {
      case "gzread", "gzgetc", "gzgetc_", "gzputc", "gztell", "gztell64" -> -1;
      case "gzwrite", "gzeof" -> 0;
      default -> STREAM;
    };
    if (gz == null) return error;
    synchronized (gz) {
      if (files.get(handle) != gz) return error;
      boolean read = gz.output == null;
      try {
        switch (name) {
          case "gzclose", "gzclose_r", "gzclose_w" -> {
            if (!name.equals("gzclose") && name.endsWith("_r") != read) return STREAM;
            files.remove(handle);
            try {
              if (gz.output != null) gz.output.close();
              if (gz.input != null) gz.input.close();
            } finally {
              Vm.Obj file = libc.files.descriptor(gz.fd);
              if (file != null && file.data == gz.cursor) libc.closeQuietly(gz.fd);
              mem.free(handle);
            }
            return OK;
          }
          case "gzeof" -> { return gz.eof ? 1 : 0; }
          case "gztell", "gztell64" -> { return gz.position; }
        }
        if (gz.failed || read != (name.equals("gzread") || name.startsWith("gzgetc"))) return error;
        int done = 0;
        if (name.startsWith("gzgetc") || name.equals("gzputc")) {
          int value = read ? gz.reader().read() : (int) cpu.x[1] & 255;
          if (value < 0) { gz.eof = true; return -1; }
          if (!read) gz.output.write(value);
          mem.write(handle + 16, 8, ++gz.position);
          return value;
        } else if (name.equals("gzprintf") || name.equals("gzvprintf")) {
          ArmArgs args = name.equals("gzprintf") ? new ArmArgs(cpu, 2) : new ArmArgs(mem, cpu.x[2]);
          byte[] bytes = ArmFormat.print(mem, cpu.x[1], args, (int) mem.read(cpu.tls + 96, 4));
          if (bytes.length >= 8192) return BUF;
          gz.output.write(bytes);
          done = bytes.length;
        } else {
          int length = (int) cpu.x[2];
          if (length < 0) return error;
          byte[] part = new byte[Math.min(CHUNK, length)];
          while (done < length) {
            int n = Math.min(part.length, length - done);
            if (read) {
              n = gz.reader().read(part, 0, n);
              if (n < 0) { gz.eof = true; break; }
              mem.put(cpu.x[1] + done, part, 0, n);
            } else {
              mem.get(cpu.x[1] + done, part, 0, n);
              gz.output.write(part, 0, n);
            }
            done += n;
          }
        }
        gz.position += done;
        mem.write(handle + 16, 8, gz.position);
        return done;
      } catch (IOException e) {
        gz.failed = true;
        libc.errno(cpu, 5);
        return name.equals("gzwrite") ? 0 : -1;
      }
    }
  }

  private static long bound(long size) { return size + (size >> 12) + (size >> 14) + (size >> 25) + 13; }

  private static String message(int code) {
    return switch (code) {
      case NEED_DICT -> "need dictionary";
      case END -> "stream end";
      case OK -> "";
      case -1 -> "file error";
      case STREAM -> "stream error";
      case DATA -> "data error";
      case MEM -> "insufficient memory";
      case BUF -> "buffer error";
      default -> "incompatible version";
    };
  }

  private synchronized Stream stream(long at) { return at == 0 ? null : streams.get(mem.read(at + 56, 8)); }

  private long open(long at, Stream z, int bits, boolean inflate, int level, int strategy) {
    if (at == 0) return STREAM;
    z.raw = bits < 0;
    z.gzip = bits > 15;
    z.any = bits > 31 || inflate && bits == 0;
    int window = z.raw ? -bits : bits & 15;
    if (window != 0 && window < 8 || bits < -15 || bits > 47 || !inflate && (bits > 31 || level < -1 || level > 9 || strategy < 0 || strategy > 4))
      return STREAM;
    if (inflate) z.in = new Inflater(z.raw || z.gzip && !z.any);
    else {
      z.out = new Deflater(level, z.raw || z.gzip);
      z.out.setStrategy(Math.min(2, strategy)); // RLE and FIXED are only faster ways to write the same format
    }
    begin(z);
    synchronized (this) {
      streams.put(next, z);
      mem.write(at + 56, 8, next++);
    }
    counters(at, z);
    return OK;
  }

  private void begin(Stream z) {
    z.body = z.out != null || !z.gzip && !z.any;
    if (z.out != null && z.gzip) z.pending = new byte[] {31, (byte) 139, 8, 0, 0, 0, 0, 0, 0, 3};
  }

  private void counters(long at, Stream z) {
    mem.write(at + 16, 8, 0);
    mem.write(at + 40, 8, 0);
    mem.write(at + 48, 8, 0);
    mem.write(at + 96, 8, z.raw || z.gzip ? 0 : 1);
  }

  private long error(long at, String why) {
    mem.write(at + 48, 8, libc.literal(why));
    return DATA;
  }

  private void took(long at, int count) {
    mem.write(at, 8, mem.read(at, 8) + count);
    mem.write(at + 8, 4, mem.read(at + 8, 4) - count);
    mem.write(at + 16, 8, mem.read(at + 16, 8) + count);
  }
  private void gave(long at, byte[] bytes, int from, int count) {
    long to = mem.read(at + 24, 8);
    mem.put(to, bytes, from, count);
    mem.write(at + 24, 8, to + count);
    mem.write(at + 32, 4, mem.read(at + 32, 4) - count);
    mem.write(at + 40, 8, mem.read(at + 40, 8) + count);
  }

  /** Eat the gzip header a byte at a time. Returns DATA for a bad one, OK when more input is needed or it is done. */
  private int header(long at, Stream z) {
    while (!z.body && (int) mem.read(at + 8, 4) != 0) {
      int b = (int) mem.read(mem.read(at, 8), 1) & 255;
      if (z.any && z.header == 0 && b != 31) { z.gzip = false; z.body = true; return OK; } // a zlib stream after all
      took(at, 1);
      int step = z.header;
      if (step < 10) {
        if (step == 0 && b != 31 || step == 1 && b != 139 || step == 2 && b != 8) return DATA;
        if (step == 0) z.gzip = true;
        if (step == 3) z.flags = b;
        z.header = step + 1;
      } else if (step == 10) { z.extra = b; z.header = 11; }
      else if (step == 11) { z.extra |= b << 8; z.header = z.extra == 0 ? 13 : 12; }
      else if (step == 12) { if (--z.extra == 0) z.header = 13; }
      else if (step == 13 || step == 14) { if (b == 0) z.header++; }
      else z.header++;
      // Skip the parts the flags do not announce: extra field, name, comment, header checksum.
      if (z.header == 10 && (z.flags & 4) == 0) z.header = 13;
      if (z.header == 13 && (z.flags & 8) == 0) z.header = 14;
      if (z.header == 14 && (z.flags & 16) == 0) z.header = 15;
      if (z.header == 15 && (z.flags & 2) == 0) z.header = 17;
      if (z.header == 17) {
        z.body = true;
        if (z.any) { z.in.end(); z.in = new Inflater(true); }
      }
    }
    return OK;
  }

  private long inflate(long at, Stream z, int flush) {
    boolean moved = false;
    if (!z.body) {
      long before = mem.read(at + 16, 8);
      if (header(at, z) != OK) return error(at, "incorrect header check");
      moved = mem.read(at + 16, 8) != before;
      if (!z.body) return moved ? OK : BUF;
    }
    byte[] in = new byte[0], out = null;
    while (!z.in.finished()) {
      int left = (int) mem.read(at + 8, 4), room = (int) mem.read(at + 32, 4);
      if (room == 0) return moved ? OK : BUF;
      if (out == null) out = new byte[(int) Math.min(CHUNK, room & 0xffffffffL)];
      int feed = (int) Math.min(CHUNK, left & 0xffffffffL);
      if (in.length < feed) in = new byte[feed];
      mem.get(mem.read(at, 8), in, 0, feed);
      z.in.setInput(in, 0, feed);
      int made;
      try { made = z.in.inflate(out, 0, (int) Math.min(out.length, room & 0xffffffffL)); }
      catch (DataFormatException bad) {
        took(at, feed - z.in.getRemaining());
        return error(at, bad.getMessage() == null ? "invalid data" : bad.getMessage());
      }
      int used = feed - z.in.getRemaining();
      took(at, used);
      gave(at, out, 0, made);
      if (z.gzip) z.crc = crc(z.crc, out, made);
      z.total += made;
      moved |= used + made > 0;
      if (!z.raw && !z.gzip) mem.write(at + 96, 8, z.in.getAdler() & 0xffffffffL);
      if (z.in.needsDictionary()) return NEED_DICT;
      if (used + made == 0) return moved ? OK : BUF;
    }
    if (z.gzip) { // checksum and length
      byte[] tail = z.pending.length == 8 ? z.pending : (z.pending = new byte[8]);
      while (z.at < 8) {
        if ((int) mem.read(at + 8, 4) == 0) return moved ? OK : BUF;
        tail[z.at++] = (byte) mem.read(mem.read(at, 8), 1);
        took(at, 1);
        moved = true;
      }
      var words = java.nio.ByteBuffer.wrap(tail).order(java.nio.ByteOrder.LITTLE_ENDIAN);
      if (words.getInt() != z.crc) return error(at, "incorrect data check");
      if (words.getInt() != (int) z.total) return error(at, "incorrect length check");
      mem.write(at + 96, 8, z.crc & 0xffffffffL);
    }
    return END;
  }

  private boolean drain(long at, Stream z) { // whether all of it fitted
    int n = Math.min(z.pending.length - z.at, (int) Math.min(CHUNK, mem.read(at + 32, 4) & 0xffffffffL));
    if (n > 0) { gave(at, z.pending, z.at, n); z.at += n; }
    return z.at == z.pending.length;
  }

  private long deflate(long at, Stream z, int flush) {
    if (z.finishing && flush != 4) return STREAM;
    long before = mem.read(at + 40, 8), had = mem.read(at + 16, 8);
    if ((int) mem.read(at + 32, 4) == 0) return BUF;
    if (!drain(at, z)) return OK;
    int mode = flush == 0 || flush == 4 ? Deflater.NO_FLUSH : flush == 3 ? Deflater.FULL_FLUSH : Deflater.SYNC_FLUSH;
    byte[] out = new byte[CHUNK], in = new byte[0];
    while (!z.out.finished()) {
      long left = mem.read(at + 8, 4) & 0xffffffffL, room = mem.read(at + 32, 4) & 0xffffffffL;
      if (room == 0) break;
      int feed = (int) Math.min(CHUNK, left);
      if (in.length < feed) in = new byte[feed];
      if (feed > 0) mem.get(mem.read(at, 8), in, 0, feed);
      boolean last = feed == left;
      long read = z.out.getBytesRead();
      if (feed > 0 || !z.finishing) z.out.setInput(in, 0, feed);
      if (last && flush == 4 && !z.finishing) { z.out.finish(); z.finishing = true; }
      int limit = (int) Math.min(CHUNK, room), made = z.out.deflate(out, 0, limit, last ? mode : Deflater.NO_FLUSH);
      int used = (int) (z.out.getBytesRead() - read);
      if (z.gzip) z.crc = crc(z.crc, in, used);
      z.total += used;
      took(at, used);
      gave(at, out, 0, made);
      if (last && flush != 4 && used == feed && made < limit) break; // all of it is in, and flushed as asked
      if (used + made == 0) break;
    }
    if (!z.raw && !z.gzip) mem.write(at + 96, 8, z.out.getAdler() & 0xffffffffL);
    if (z.out.finished()) {
      if (!z.finished) {
        z.finished = true;
        z.at = 0;
        z.pending = z.gzip ? java.nio.ByteBuffer.allocate(8).order(java.nio.ByteOrder.LITTLE_ENDIAN).putInt(z.crc).putInt((int) z.total).array()
            : new byte[0];
      }
      return drain(at, z) ? END : OK;
    }
    return mem.read(at + 40, 8) == before && mem.read(at + 16, 8) == had && flush != 4 && flush != 0 ? BUF : OK;
  }

  private long once(String name, ArmCpu cpu) {
    long to = cpu.x[0], size = cpu.x[1], from = cpu.x[2], room = mem.read(size, 8);
    boolean two = name.endsWith("compress2") && name.startsWith("un");
    long length = two ? mem.read(cpu.x[3], 8) : cpu.x[3];
    if (length > ArmMemory.LIMIT || length < 0) return MEM;
    byte[] in = mem.get(from, (int) length), out = new byte[CHUNK];
    long made = 0;
    if (name.startsWith("un")) {
      Inflater z = new Inflater();
      try {
        z.setInput(in);
        while (!z.finished()) {
          int n = z.inflate(out, 0, (int) Math.min(CHUNK, Math.max(1, room - made)));
          if (n == 0) return z.needsDictionary() ? NEED_DICT : z.finished() ? OK : DATA;
          if (n > room - made) return BUF;
          mem.put(to + made, out, 0, n);
          made += n;
        }
        if (two) mem.write(cpu.x[3], 8, z.getBytesRead());
      } catch (DataFormatException bad) { return DATA; }
      finally { z.end(); }
    } else {
      Deflater z = new Deflater(name.equals("compress2") ? (int) cpu.x[4] : -1);
      try {
        z.setInput(in);
        z.finish();
        while (!z.finished()) {
          int n = z.deflate(out);
          if (n > room - made) return BUF;
          mem.put(to + made, out, 0, n);
          made += n;
        }
      } finally { z.end(); }
    }
    mem.write(size, 8, made);
    return OK;
  }
}
